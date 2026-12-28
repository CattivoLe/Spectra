#include "TrapNet.h"

#include <esp_netif.h>
#include <lwip/etharp.h>
#include <lwip/ip.h>
#include <lwip/tcp.h>

#include <cstring>

// Everything below is touched only in lwIP's own task: its callbacks run
// there, and the loop task gets in through esp_netif_tcpip_exec, which waits.
namespace {

// What a guest may have sent between two looks. More is dropped.
constexpr size_t kInboxMax = 4096;
constexpr size_t kKnocksMax = 16;

struct Link {
  tcp_pcb *pcb = nullptr;
  bool used = false;  // until the loop has seen it closed
  bool opened = false;
  bool closed = false;
  uint8_t ip[4];
  uint8_t mac[6];
  uint8_t portIndex;
  std::string inbox;
};

Link links[kTrapLinks];
TrapKnock knocks[kKnocksMax];
size_t knockCount = 0;
tcp_pcb *listeners[kTrapPortsMax];
bool open_ = false;

void detach(tcp_pcb *pcb) {
  tcp_arg(pcb, nullptr);
  tcp_recv(pcb, nullptr);
  tcp_err(pcb, nullptr);
}

// True when the connection had to be aborted: a callback must then say so.
bool hangUp(Link &link) {
  tcp_pcb *pcb = link.pcb;
  link.pcb = nullptr;
  if (pcb == nullptr) {
    return false;
  }
  detach(pcb);
  if (tcp_close(pcb) != ERR_OK) {
    tcp_abort(pcb);
    return true;
  }
  return false;
}

err_t onReceive(void *arg, tcp_pcb *pcb, pbuf *p, err_t) {
  Link &link = *static_cast<Link *>(arg);
  if (p == nullptr) {
    link.closed = true;
    return hangUp(link) ? ERR_ABRT : ERR_OK;
  }
  for (const pbuf *part = p; part != nullptr; part = part->next) {
    const size_t room = kInboxMax - std::min(kInboxMax, link.inbox.size());
    link.inbox.append(static_cast<const char *>(part->payload), std::min<size_t>(part->len, room));
  }
  tcp_recved(pcb, p->tot_len);
  pbuf_free(p);
  return ERR_OK;
}

// lwIP has already freed the connection.
void onError(void *arg, err_t) {
  if (arg != nullptr) {
    Link &link = *static_cast<Link *>(arg);
    link.pcb = nullptr;
    link.closed = true;
  }
}

void whoIs(const tcp_pcb *pcb, uint8_t *ip, uint8_t *mac) {
  const ip4_addr_t *address = ip_2_ip4(&pcb->remote_ip);
  memcpy(ip, &address->addr, 4);
  memset(mac, 0, 6);
  struct eth_addr *found = nullptr;
  const ip4_addr_t *entry = nullptr;
  netif *card = ip_current_netif();
  if (card != nullptr && etharp_find_addr(card, address, &found, &entry) >= 0 && found != nullptr) {
    memcpy(mac, found->addr, 6);
  }
}

err_t onAccept(void *arg, tcp_pcb *pcb, err_t error) {
  if (error != ERR_OK || pcb == nullptr) {
    return ERR_VAL;
  }
  const uint8_t portIndex = static_cast<uint8_t>(reinterpret_cast<uintptr_t>(arg));
  for (Link &link : links) {
    if (link.used) {
      continue;
    }
    link.used = true;
    link.opened = true;
    link.closed = false;
    link.pcb = pcb;
    link.portIndex = portIndex;
    link.inbox.clear();
    whoIs(pcb, link.ip, link.mac);
    tcp_arg(pcb, &link);
    tcp_recv(pcb, onReceive);
    tcp_err(pcb, onError);
    return ERR_OK;
  }
  if (knockCount < kKnocksMax) {
    TrapKnock &knock = knocks[knockCount++];
    whoIs(pcb, knock.ip, knock.mac);
    knock.portIndex = portIndex;
  }
  tcp_abort(pcb);
  return ERR_ABRT;
}

void closeAll() {
  for (tcp_pcb *&listener : listeners) {
    if (listener != nullptr) {
      tcp_close(listener);
      listener = nullptr;
    }
  }
  for (Link &link : links) {
    hangUp(link);
    link.used = false;
    link.inbox = std::string();
  }
  knockCount = 0;
}

struct OpenCall {
  uint8_t mask;
  uint16_t opened;
};

esp_err_t openIn(void *context) {
  OpenCall &call = *static_cast<OpenCall *>(context);
  closeAll();
  const TrapMaskPorts wanted = trapPorts(call.mask);
  for (uint8_t i = 0; i < wanted.count; ++i) {
    tcp_pcb *pcb = tcp_new_ip_type(IPADDR_TYPE_V4);
    if (pcb == nullptr) {
      continue;
    }
    ip_set_option(pcb, SOF_REUSEADDR);
    if (tcp_bind(pcb, IP4_ADDR_ANY, wanted.ports[i].port) != ERR_OK) {
      tcp_close(pcb);
      continue;
    }
    tcp_pcb *listener = tcp_listen_with_backlog(pcb, 4);
    if (listener == nullptr) {
      tcp_close(pcb);
      continue;
    }
    tcp_arg(listener, reinterpret_cast<void *>(static_cast<uintptr_t>(i)));
    tcp_accept(listener, onAccept);
    listeners[i] = listener;
    call.opened |= static_cast<uint16_t>(1u << i);
  }
  return ESP_OK;
}

esp_err_t closeIn(void *) {
  closeAll();
  return ESP_OK;
}

struct LookCall {
  TrapNews *news;
  TrapKnock *knocks;
  size_t knocksMax;
  size_t knockCount;
};

esp_err_t lookIn(void *context) {
  LookCall &call = *static_cast<LookCall *>(context);
  for (int i = 0; i < kTrapLinks; ++i) {
    Link &link = links[i];
    TrapNews &news = call.news[i];
    news.opened = link.used && link.opened;
    news.closed = link.used && link.closed;
    news.data.clear();
    if (!link.used) {
      continue;
    }
    memcpy(news.ip, link.ip, 4);
    memcpy(news.mac, link.mac, 6);
    news.portIndex = link.portIndex;
    news.data.swap(link.inbox);
    link.opened = false;
    if (link.closed) {
      link.used = false;
    }
  }
  call.knockCount = std::min(call.knocksMax, knockCount);
  memcpy(call.knocks, knocks, call.knockCount * sizeof(TrapKnock));
  knockCount = 0;
  return ESP_OK;
}

struct AnswerCall {
  int link;
  const std::string *text;
  bool hangUp;
};

esp_err_t answerIn(void *context) {
  const AnswerCall &call = *static_cast<AnswerCall *>(context);
  Link &link = links[call.link];
  // Without a connection there is a `closed` for the next look to tell about.
  if (!link.used || link.pcb == nullptr) {
    return ESP_OK;
  }
  if (!call.text->empty()) {
    const size_t length = std::min<size_t>(call.text->size(), tcp_sndbuf(link.pcb));
    if (tcp_write(link.pcb, call.text->data(), static_cast<u16_t>(length), TCP_WRITE_FLAG_COPY) == ERR_OK) {
      tcp_output(link.pcb);
    }
  }
  if (call.hangUp) {
    hangUp(link);
    link.used = false;
    link.inbox = std::string();
  }
  return ESP_OK;
}

}  // namespace

uint16_t trapNetOpen(uint8_t mask) {
  OpenCall call{mask, 0};
  esp_netif_tcpip_exec(openIn, &call);
  open_ = true;
  return call.opened;
}

void trapNetClose() {
  if (open_) {
    esp_netif_tcpip_exec(closeIn, nullptr);
    open_ = false;
  }
}

bool trapNetIsOpen() { return open_; }

size_t trapNetLook(TrapNews *news, TrapKnock *out, size_t knocksMax) {
  LookCall call{news, out, knocksMax, 0};
  esp_netif_tcpip_exec(lookIn, &call);
  return call.knockCount;
}

void trapNetAnswer(int link, const std::string &text, bool hangUpAfter) {
  AnswerCall call{link, &text, hangUpAfter};
  esp_netif_tcpip_exec(answerIn, &call);
}
