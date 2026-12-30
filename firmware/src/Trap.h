// The trap: the sensor sits on a network, looks like a storage, a camera or a
// Linux server, and remembers who came. This header has the fake services, the
// journal of guests and the byte layouts (control 0x12-0x14, messages 0x29 and
// 0x2A), so that they can be tested on a computer. The sockets are in
// TrapNet.cpp, the network and the phone in main.cpp.
//
// Nothing a guest sends is executed. The passwords guests try are kept for the
// owner, who may find their own among them, until the phone has them.

#pragma once

#include <stddef.h>
#include <stdint.h>
#include <string.h>

#include <algorithm>
#include <string>
#include <vector>

#include "Bytes.h"
#include "Protocol.h"

enum class TrapKind : uint8_t { Ssh, Telnet, Ftp, Http, Smb, Afp, Rtsp, Mysql, Vnc };

struct TrapPort {
  uint16_t port;
  TrapKind kind;
};

struct TrapMaskPorts {
  const TrapPort *ports;
  uint8_t count;
};

// The order is on the wire: bit i of the open ports in 0x2A is the i-th here.
inline constexpr TrapPort kTrapNas[] = {{21, TrapKind::Ftp},  {22, TrapKind::Ssh},  {80, TrapKind::Http},
                                        {445, TrapKind::Smb}, {548, TrapKind::Afp}, {5000, TrapKind::Http}};
inline constexpr TrapPort kTrapCamera[] = {
    {23, TrapKind::Telnet}, {80, TrapKind::Http}, {554, TrapKind::Rtsp}, {8080, TrapKind::Http}};
inline constexpr TrapPort kTrapLinux[] = {{22, TrapKind::Ssh},
                                          {80, TrapKind::Http},
                                          {3306, TrapKind::Mysql},
                                          {5900, TrapKind::Vnc},
                                          {8080, TrapKind::Http}};
inline constexpr uint8_t kTrapPortsMax = 6;

inline TrapMaskPorts trapPorts(uint8_t mask) {
  switch (mask) {
    case kMaskNas: return {kTrapNas, 6};
    case kMaskCamera: return {kTrapCamera, 4};
    default: return {kTrapLinux, 5};
  }
}

// ---------------------------------------------------------------------------
// Settings (control 0x12)
// ---------------------------------------------------------------------------

inline constexpr size_t kTrapNameMax = 24;

struct TrapConfig {
  uint8_t role = kRoleScanner;
  uint8_t mask = kMaskCamera;
  char name[kTrapNameMax + 1] = "";
  char ssid[33] = "";
  char pass[65] = "";
};

inline const char *trapDefaultName(uint8_t mask) {
  return mask == kMaskNas ? "NAS-Backup" : mask == kMaskCamera ? "IPCamera-02" : "srv-files";
}

// Applies a 0x12 write to `config`. False for anything malformed, and `config`
// is then untouched. An empty SSID keeps the network and its password, an empty
// name takes the mask's usual one.
inline bool parseTrapConfig(const uint8_t *data, size_t length, TrapConfig &config) {
  if (data == nullptr || length < 2 || data[0] != kCmdSetRole || data[1] > kRoleTrap) {
    return false;
  }
  TrapConfig next = config;
  next.role = data[1];
  if (next.role == kRoleScanner) {
    config = next;
    return true;
  }
  size_t at = 2;
  if (length < at + 1 || data[at] > kMaskLinux) {
    return false;
  }
  next.mask = data[at++];
  auto field = [&](char *out, size_t max) {
    if (length < at + 1 || data[at] > max || length < at + 1 + data[at]) {
      return false;
    }
    const size_t n = data[at++];
    size_t kept = 0;
    for (size_t i = 0; i < n; ++i) {
      // A control character in a name would end up in replies and on the screen.
      if (data[at + i] >= 0x20 && data[at + i] != 0x7F) {
        out[kept++] = static_cast<char>(data[at + i]);
      }
    }
    out[kept] = '\0';
    at += n;
    return true;
  };
  char ssid[33];
  char pass[65];
  if (!field(next.name, kTrapNameMax) || !field(ssid, 32) || !field(pass, 64)) {
    return false;
  }
  if (ssid[0] != '\0') {
    memcpy(next.ssid, ssid, sizeof(ssid));
    memcpy(next.pass, pass, sizeof(pass));
  }
  if (next.ssid[0] == '\0') {
    return false;
  }
  if (next.name[0] == '\0') {
    strncpy(next.name, trapDefaultName(next.mask), kTrapNameMax);
  }
  config = next;
  return true;
}

// The name as a host name: letters, digits and single dashes.
inline std::string trapHost(const char *name) {
  std::string host;
  for (const char *c = name; *c != '\0' && host.size() < 31; ++c) {
    const bool plain = (*c >= '0' && *c <= '9') || (*c >= 'a' && *c <= 'z') || (*c >= 'A' && *c <= 'Z');
    if (plain) {
      host += *c;
    } else if (!host.empty() && host.back() != '-') {
      host += '-';
    }
  }
  while (!host.empty() && host.back() == '-') {
    host.pop_back();
  }
  return host.empty() ? "device" : host;
}

// ---------------------------------------------------------------------------
// The guests
// ---------------------------------------------------------------------------

inline constexpr size_t kTrapUserMax = 32;
inline constexpr size_t kTrapTextMax = 48;
inline constexpr size_t kTrapSecretMax = 64;
// How many sign-in attempts one record holds until the phone has them, and how many bytes of them a message carries.
inline constexpr size_t kTrapTriesKept = 12;
inline constexpr size_t kTrapTriesMax = 200;

// What one conversation has learned since it was last asked.
struct TrapNotes {
  uint8_t level = kGuestTouch;
  uint16_t logins = 0;
  bool password = false;
  std::string user;
  std::string client;
  std::string request;
  std::vector<std::string> tries;  // a name, a tab and a password each
};

inline void addTry(std::vector<std::string> &tries, const std::string &more) {
  if (tries.size() < kTrapTriesKept && std::find(tries.begin(), tries.end(), more) == tries.end()) {
    tries.push_back(more);
  }
}

// A password as it was typed, spaces and other alphabets included, without control characters: a tab and a line feed
// part the attempts. Cut between letters.
inline std::string trapSecret(const std::string &text) {
  std::string out;
  for (const char c : text) {
    const uint8_t byte = static_cast<uint8_t>(c);
    if (byte < 0x20 || byte == 0x7F) {
      continue;
    }
    if (out.size() == kTrapSecretMax) {
      if ((byte & 0xC0) == 0x80) {
        while (!out.empty() && (static_cast<uint8_t>(out.back()) & 0xC0) == 0x80) {
          out.pop_back();
        }
        out.pop_back();
      }
      break;
    }
    out += c;
  }
  return out;
}

// Printable ASCII, cut to `max`.
inline std::string trapClean(const char *text, size_t length, size_t max) {
  std::string out;
  for (size_t i = 0; i < length && out.size() < max; ++i) {
    if (text[i] >= 32 && text[i] < 127 && (text[i] != ' ' || !out.empty())) {
      out += text[i];
    }
  }
  while (!out.empty() && out.back() == ' ') {
    out.pop_back();
  }
  return out;
}

inline std::string trapClean(const std::string &text, size_t max) { return trapClean(text.data(), text.size(), max); }

// ---------------------------------------------------------------------------
// The fake side of one connection
// ---------------------------------------------------------------------------

class TrapTalk {
 public:
  TrapTalk(TrapKind kind, uint8_t mask, const char *name) : kind_(kind), mask_(mask), name_(name) {}

  // What the service says first; empty when it waits for the client.
  std::string greeting() const {
    switch (kind_) {
      case TrapKind::Ssh: return "SSH-2.0-OpenSSH_8.9p1 Ubuntu-3ubuntu0.6\r\n";
      case TrapKind::Telnet: return prompt();
      case TrapKind::Ftp: return "220 FTP server ready.\r\n";
      case TrapKind::Mysql: return mysqlHello();
      case TrapKind::Vnc: return "RFB 003.008\n";
      default: return "";
    }
  }

  // Appends the answer to `out`. True: hang up once it is sent.
  bool receive(const uint8_t *data, size_t length, std::string &out, TrapNotes &notes) {
    if (length == 0) {
      return false;
    }
    notes.level = std::max(notes.level, kGuestTalk);
    switch (kind_) {
      case TrapKind::Ssh: return ssh(data, length, notes);
      case TrapKind::Telnet: return telnet(data, length, out, notes);
      case TrapKind::Ftp: return ftp(data, length, out, notes);
      case TrapKind::Http: return http(data, length, out, notes);
      case TrapKind::Rtsp: return rtsp(data, length, out, notes);
      case TrapKind::Mysql: return mysql(data, length, out, notes);
      case TrapKind::Smb: notes.request = smb(data, length); return true;
      case TrapKind::Afp: notes.request = "AFP"; return true;
      case TrapKind::Vnc:
        notes.client = trapClean(reinterpret_cast<const char *>(data), length, kTrapTextMax);
        return true;
    }
    return true;
  }

 private:
  static constexpr size_t kLineMax = 512;
  static constexpr size_t kHeadMax = 3072;
  static constexpr size_t kBodyMax = 1024;

  TrapKind kind_;
  uint8_t mask_;
  std::string name_;
  std::string buffer_;
  std::string user_;
  bool haveUser_ = false;
  uint8_t skip_ = 0;
  uint8_t tries_ = 0;

  std::string prompt() const { return name_ + " login: "; }

  static void login(TrapNotes &notes, const std::string &user, const std::string &password) {
    notes.level = kGuestLogin;
    notes.password = notes.password || !password.empty();
    ++notes.logins;
    const std::string name = trapClean(user, kTrapUserMax);
    const std::string secret = trapSecret(password);
    if (!secret.empty()) {
      addTry(notes.tries, name + "\t" + secret);
    }
    if (name.empty()) {
      return;
    }
    if (notes.user.empty()) {
      notes.user = name;
    } else if ((", " + notes.user + ", ").find(", " + name + ", ") == std::string::npos &&
               notes.user.size() + 2 + name.size() <= kTrapUserMax) {
      notes.user += ", " + name;
    }
  }

  // Complete lines out of what has come so far, without Telnet option bytes.
  std::vector<std::string> lines(const uint8_t *data, size_t length) {
    std::vector<std::string> found;
    for (size_t i = 0; i < length; ++i) {
      const uint8_t byte = data[i];
      if (skip_ > 0) {
        --skip_;
      } else if (byte == 0xFF) {
        skip_ = 2;
      } else if (byte == '\n') {
        found.push_back(buffer_);
        buffer_.clear();
      } else if (byte != '\r' && byte != 0 && buffer_.size() < kLineMax) {
        buffer_ += static_cast<char>(byte);
      }
    }
    return found;
  }

  // The key exchange is not implemented: the client's name is learned, then the line drops.
  bool ssh(const uint8_t *data, size_t length, TrapNotes &notes) {
    const auto got = lines(data, length);
    if (got.empty()) {
      return buffer_.size() >= kLineMax;
    }
    const std::string text = trapClean(got[0], kTrapTextMax);
    (text.rfind("SSH-", 0) == 0 ? notes.client : notes.request) = text;
    return true;
  }

  bool telnet(const uint8_t *data, size_t length, std::string &out, TrapNotes &notes) {
    for (const std::string &line : lines(data, length)) {
      if (tries_ >= 3) {
        break;
      }
      if (haveUser_) {
        login(notes, user_, line);
        haveUser_ = false;
        ++tries_;
        out += "\r\nLogin incorrect\r\n";
        if (tries_ < 3) {
          out += prompt();
        }
      } else if (trapClean(line, kTrapUserMax).empty()) {
        out += prompt();
      } else {
        user_ = trapClean(line, kTrapUserMax);
        haveUser_ = true;
        out += "Password: ";
      }
    }
    return tries_ >= 3;
  }

  bool ftp(const uint8_t *data, size_t length, std::string &out, TrapNotes &notes) {
    for (const std::string &line : lines(data, length)) {
      if (out.size() > 1024) {
        return true;
      }
      const size_t space = line.find(' ');
      std::string verb = line.substr(0, space);
      std::transform(verb.begin(), verb.end(), verb.begin(), upper);
      const std::string argument = space == std::string::npos ? "" : line.substr(space + 1);
      if (verb == "USER") {
        user_ = argument;
        out += "331 Password required.\r\n";
      } else if (verb == "PASS") {
        login(notes, user_, argument);
        out += "530 Login incorrect.\r\n";
      } else if (verb == "QUIT") {
        out += "221 Goodbye.\r\n";
        return true;
      } else if (!verb.empty()) {
        notes.request = trapClean(verb, 16);
        out += "530 Please login with USER and PASS.\r\n";
      }
    }
    return false;
  }

  static char upper(char c) { return c >= 'a' && c <= 'z' ? static_cast<char>(c - 32) : c; }
  static char lower(char c) { return c >= 'A' && c <= 'Z' ? static_cast<char>(c + 32) : c; }

  struct Head {
    std::string method, path, agent, basic, cseq;
    size_t bodyStart = 0;
    size_t bodyLength = 0;
  };

  static bool parseHead(const std::string &text, Head &head) {
    const size_t end = text.find("\r\n\r\n");
    if (end == std::string::npos) {
      return false;
    }
    head.bodyStart = end + 4;
    size_t at = text.find("\r\n");
    const std::string first = text.substr(0, at);
    const size_t one = first.find(' ');
    const size_t two = one == std::string::npos ? one : first.find(' ', one + 1);
    head.method = trapClean(first.substr(0, one), 10);
    if (one != std::string::npos) {
      const std::string path = first.substr(one + 1, two == std::string::npos ? two : two - one - 1);
      // The query is dropped: it may carry somebody's secret.
      head.path = trapClean(path.substr(0, path.find('?')), kTrapTextMax);
    }
    while (at < end) {
      const size_t start = at + 2;
      at = std::min(text.find("\r\n", start), end);
      const size_t colon = text.find(':', start);
      if (colon == std::string::npos || colon >= at) {
        continue;
      }
      std::string key = text.substr(start, colon - start);
      std::transform(key.begin(), key.end(), key.begin(), lower);
      size_t from = colon + 1;
      while (from < at && text[from] == ' ') {
        ++from;
      }
      const std::string value = text.substr(from, at - from);
      if (key == "user-agent") {
        head.agent = trapClean(value, kTrapTextMax);
      } else if (key == "cseq") {
        head.cseq = trapClean(value, 10);
      } else if (key == "content-length") {
        size_t n = 0;
        for (size_t i = 0; i < value.size() && value[i] >= '0' && value[i] <= '9' && n < 100000; ++i) {
          n = n * 10 + static_cast<size_t>(value[i] - '0');
        }
        head.bodyLength = std::min(n, kBodyMax);
      } else if (key == "authorization" && value.size() > 6) {
        std::string scheme = value.substr(0, 6);
        std::transform(scheme.begin(), scheme.end(), scheme.begin(), lower);
        if (scheme == "basic ") {
          head.basic = base64(value.substr(6));
          if (head.basic.empty()) {
            head.basic = ":";
          }
        }
      }
    }
    return true;
  }

  static std::string base64(const std::string &text) {
    std::string out;
    uint32_t bits = 0;
    int have = 0;
    for (const char c : text) {
      int value;
      if (c >= 'A' && c <= 'Z') value = c - 'A';
      else if (c >= 'a' && c <= 'z') value = c - 'a' + 26;
      else if (c >= '0' && c <= '9') value = c - '0' + 52;
      else if (c == '+') value = 62;
      else if (c == '/') value = 63;
      else break;
      bits = (bits << 6) | static_cast<uint32_t>(value);
      have += 6;
      if (have >= 8) {
        have -= 8;
        out += static_cast<char>((bits >> have) & 0xFF);
      }
    }
    return out;
  }

  static void basicLogin(const Head &head, TrapNotes &notes) {
    if (!head.basic.empty()) {
      const size_t colon = head.basic.find(':');
      login(notes, head.basic.substr(0, colon), colon == std::string::npos ? "" : head.basic.substr(colon + 1));
    }
  }

  // One field of an application/x-www-form-urlencoded body.
  static bool formField(const std::string &body, const char *name, std::string &value) {
    const std::string key = std::string(name) + "=";
    size_t at = 0;
    while (at < body.size()) {
      const size_t end = std::min(body.find('&', at), body.size());
      if (body.compare(at, key.size(), key) == 0) {
        value.clear();
        for (size_t i = at + key.size(); i < end; ++i) {
          if (body[i] == '%' && i + 2 < end && hex(body[i + 1]) >= 0 && hex(body[i + 2]) >= 0) {
            value += static_cast<char>(hex(body[i + 1]) * 16 + hex(body[i + 2]));
            i += 2;
          } else {
            value += body[i] == '+' ? ' ' : body[i];
          }
        }
        return true;
      }
      at = end + 1;
    }
    return false;
  }

  static int hex(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    c = lower(c);
    return c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1;
  }

  bool http(const uint8_t *data, size_t length, std::string &out, TrapNotes &notes) {
    buffer_.append(reinterpret_cast<const char *>(data), std::min(length, kHeadMax + kBodyMax - std::min(buffer_.size(), kHeadMax + kBodyMax)));
    Head head;
    if (!parseHead(buffer_, head)) {
      const bool text = buffer_[0] >= 'A' && buffer_[0] <= 'Z';
      if (text && buffer_.size() < kHeadMax) {
        return false;
      }
      notes.request = buffer_[0] == 0x16 ? "TLS" : "?";
      return true;
    }
    if (buffer_.size() < head.bodyStart + head.bodyLength) {
      return false;
    }
    notes.request = trapClean(head.method + " " + head.path, kTrapTextMax);
    if (!head.agent.empty()) {
      notes.client = head.agent;
    }
    basicLogin(head, notes);
    bool failed = false;
    if (head.method == "POST") {
      const std::string body = buffer_.substr(head.bodyStart, head.bodyLength);
      std::string user, pass;
      if (formField(body, "user", user)) {
        formField(body, "pass", pass);
        login(notes, user, pass);
        failed = true;
      }
    }
    page(out, failed, head.method == "HEAD");
    return true;
  }

  void page(std::string &out, bool failed, bool headOnly) const {
    std::string title;
    for (const char c : mask_ == kMaskCamera ? std::string("IP Camera") : name_) {
      if (c == '&') title += "&amp;";
      else if (c == '<') title += "&lt;";
      else title += c;
    }
    std::string body =
        "<!doctype html><html><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width\"><title>" +
        title +
        "</title><style>body{font:15px sans-serif;background:#e8ebef;display:grid;place-items:center;height:90vh}"
        "form{background:#fff;padding:32px;width:260px;border-radius:6px}input,button{width:100%;box-sizing:border-box;"
        "padding:9px;margin:6px 0}p{color:#b00}</style></head><body><form method=\"post\" action=\"/login\"><h3>" +
        title + "</h3>" + (failed ? "<p>Invalid user name or password</p>" : "") +
        "<input name=\"user\" placeholder=\"User name\" autocomplete=\"off\"><input name=\"pass\" type=\"password\" "
        "placeholder=\"Password\" autocomplete=\"off\"><button>Sign in</button></form></body></html>\n";
    out += "HTTP/1.1 200 OK\r\nServer: ";
    out += mask_ == kMaskLinux ? "nginx/1.18.0 (Ubuntu)" : "nginx";
    out += "\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: " + std::to_string(body.size()) +
           "\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n";
    if (!headOnly) {
      out += body;
    }
  }

  bool rtsp(const uint8_t *data, size_t length, std::string &out, TrapNotes &notes) {
    buffer_.append(reinterpret_cast<const char *>(data), length);
    Head head;
    if (!parseHead(buffer_, head)) {
      return buffer_.size() > kHeadMax;
    }
    buffer_.clear();
    notes.request = trapClean(head.method + " " + head.path, kTrapTextMax);
    if (!head.agent.empty()) {
      notes.client = head.agent;
    }
    basicLogin(head, notes);
    const std::string seq = head.cseq.empty() ? "1" : head.cseq;
    if (head.method == "OPTIONS") {
      out += "RTSP/1.0 200 OK\r\nCSeq: " + seq + "\r\nPublic: OPTIONS, DESCRIBE, SETUP, PLAY, TEARDOWN\r\n\r\n";
    } else {
      out += "RTSP/1.0 401 Unauthorized\r\nCSeq: " + seq + "\r\nWWW-Authenticate: Basic realm=\"IP Camera\"\r\n\r\n";
    }
    return false;
  }

  // Finder and Windows start in the old format too, but offer the new dialects in it.
  static std::string smb(const uint8_t *data, size_t length) {
    if (length < 8 || memcmp(data + 5, "SMB", 3) != 0) {
      return "?";
    }
    if (data[4] == 0xFE) {
      return "SMB2";
    }
    const std::string text(reinterpret_cast<const char *>(data), length);
    return text.find("SMB 2.") != std::string::npos ? "SMB2" : "SMB1";
  }

  // A protocol 10 greeting: version string, thread id, auth data.
  static std::string mysqlHello() {
    std::string p("\x0A" "8.0.36-0ubuntu0.22.04.1", 24);
    p += std::string("\0\x1C\0\0\0" "k7Qz1fRw", 13) + '\0';
    p += std::string("\xFF\xF7\xFF\x02\x00\xFF\xDF\x15", 8) + std::string(10, '\0');
    p += std::string("pX3vN8sLd2Ty") + '\0' + "mysql_native_password" + '\0';
    return std::string{static_cast<char>(p.size() & 0xFF), static_cast<char>(p.size() >> 8), 0, 0} + p;
  }

  // The client's answer: capabilities, sizes, 23 reserved bytes, then the user name.
  bool mysql(const uint8_t *data, size_t length, std::string &out, TrapNotes &notes) {
    constexpr size_t kUserAt = 36;
    if (length <= kUserAt) {
      notes.request = "MySQL";
      return true;
    }
    const char *user = reinterpret_cast<const char *>(data) + kUserAt;
    const size_t n = strnlen(user, length - kUserAt);
    const size_t after = kUserAt + n + 1;
    login(notes, std::string(user, n), "");
    // Only a digest of the password comes.
    notes.password = after < length && data[after] != 0;
    std::string p("\xFF\x15\x04#28000Access denied", 22);
    out += std::string{static_cast<char>(p.size()), 0, 0, 2} + p;
    return true;
  }
};

// ---------------------------------------------------------------------------
// The journal
// ---------------------------------------------------------------------------

// How a time is known: by this boot's clock, by the calendar, or not at all.
enum class TrapClock : uint8_t { Uptime, Unix, Unknown };

// One guest at one port. Knocks less than a minute apart are one record.
struct TrapVisit {
  uint32_t seq = 0;
  uint8_t rev = 0;  // grows with every change, so that an old ack does not hide news
  uint8_t ip[4] = {};
  uint8_t mac[6] = {};
  uint16_t port = 0;
  uint8_t kind = 0;
  uint8_t level = kGuestTouch;
  bool password = false;
  uint16_t hits = 1;
  uint16_t logins = 0;
  std::string user, client, request;
  std::vector<std::string> tries;  // those the phone does not have yet
  uint8_t triesSent = 0;           // how many of them the last message had
  uint32_t first = 0, last = 0;  // seconds, by `clock`
  TrapClock clock = TrapClock::Uptime;
  bool delivered = false;
  bool sent = false;
  uint32_t sentMs = 0;
  uint32_t newsMs = 0;  // when the oldest change not yet sent happened
  // For ntfy: a phone has confirmed this revision, the server has taken it, and since when neither was so.
  bool confirmed = false;
  bool relayed = false;
  uint32_t changedMs = 0;
};

inline constexpr size_t kGuestHead = 33;
inline constexpr size_t kGuestMax = kGuestHead + 4 + kTrapUserMax + 2 * kTrapTextMax + kTrapTriesMax;
inline constexpr uint32_t kAgeUnknown = 0xFFFFFFFFu;

// Writes a 0x29 message of at most `cap` bytes (64 or more): the last texts give way first. Attempts to sign in are never
// cut, half a password is another one: `tries` tells how many went in, and the rest follow in the next message.
inline size_t putGuest(uint8_t *out, size_t cap, const TrapVisit &v, uint32_t first, uint32_t last, uint8_t *tries = nullptr) {
  out[0] = kMsgGuest;
  putU32(out + 1, v.seq);
  out[5] = v.rev;
  putU32(out + 6, first);
  putU32(out + 10, last);
  memcpy(out + 14, v.ip, 4);
  memcpy(out + 18, v.mac, 6);
  putU16(out + 24, v.port);
  out[26] = v.kind;
  out[27] = v.level;
  out[28] = static_cast<uint8_t>((v.password ? 0x01 : 0x00) | (v.relayed ? 0x02 : 0x00));
  putU16(out + 29, v.hits);
  putU16(out + 31, v.logins);
  size_t at = kGuestHead;
  size_t room = cap - kGuestHead - 4;
  const size_t texts = v.user.size() + v.request.size() + v.client.size();
  std::string attempts;
  uint8_t count = 0;
  for (const std::string &attempt : v.tries) {
    // The first one is worth more than what the guest asked for and calls itself.
    const size_t others = count == 0 ? std::min(v.user.size(), room) : std::min(texts, room);
    const size_t size = attempts.size() + (count == 0 ? 0 : 1) + attempt.size();
    if (size > std::min(kTrapTriesMax, room - others)) {
      break;
    }
    attempts += (count == 0 ? "" : "\n") + attempt;
    ++count;
  }
  if (tries != nullptr) {
    *tries = count;
  }
  room -= attempts.size();
  for (const std::string *text : {&v.user, &v.request, &v.client}) {
    const size_t n = std::min(text->size(), room);
    out[at++] = static_cast<uint8_t>(n);
    memcpy(out + at, text->data(), n);
    at += n;
    room -= n;
  }
  out[at++] = static_cast<uint8_t>(attempts.size());
  memcpy(out + at, attempts.data(), attempts.size());
  return at + attempts.size();
}

// Reads what putGuest wrote; the times are as they were given to it.
inline bool readGuest(const uint8_t *data, size_t length, TrapVisit &v) {
  if (length < kGuestHead + 4 || data[0] != kMsgGuest) {
    return false;
  }
  v.seq = getU32(data + 1);
  v.rev = data[5];
  v.first = getU32(data + 6);
  v.last = getU32(data + 10);
  memcpy(v.ip, data + 14, 4);
  memcpy(v.mac, data + 18, 6);
  v.port = readU16(data + 24);
  v.kind = data[26];
  v.level = data[27];
  v.password = (data[28] & 0x01) != 0;
  v.relayed = (data[28] & 0x02) != 0;
  v.hits = readU16(data + 29);
  v.logins = readU16(data + 31);
  size_t at = kGuestHead;
  std::string attempts;
  for (std::string *text : {&v.user, &v.request, &v.client, &attempts}) {
    if (length < at + 1 || length < at + 1 + data[at]) {
      return false;
    }
    text->assign(reinterpret_cast<const char *>(data) + at + 1, data[at]);
    at += 1 + data[at];
  }
  v.tries.clear();
  for (size_t from = 0; from < attempts.size();) {
    const size_t end = std::min(attempts.find('\n', from), attempts.size());
    v.tries.push_back(attempts.substr(from, end - from));
    from = end + 1;
  }
  return true;
}

class TrapJournal {
 public:
  static constexpr size_t kMax = 48;
  static constexpr uint32_t kMergeSec = 60;
  static constexpr uint32_t kScanSec = 10;
  static constexpr size_t kScanPorts = 3;
  // A moment for the rest of a scan or the client's first words.
  static constexpr uint32_t kGatherMs = 1000;
  static constexpr uint32_t kResendMs = 5000;

  explicit TrapJournal(uint32_t firstSeq = 1) : nextSeq_(firstSeq) {}

  // A knock at a port. Returns the record's number for `note`.
  uint32_t knock(const uint8_t *ip, const uint8_t *mac, uint16_t port, TrapKind kind, uint32_t nowSec, uint32_t nowMs) {
    TrapVisit *found = nullptr;
    for (TrapVisit &v : visits_) {
      if (v.clock == TrapClock::Uptime && v.port == port && memcmp(v.ip, ip, 4) == 0 && nowSec - v.last <= kMergeSec) {
        found = &v;
      }
    }
    if (found == nullptr) {
      makeRoom();
      TrapVisit v;
      v.seq = nextSeq_++;
      memcpy(v.ip, ip, 4);
      v.port = port;
      v.kind = static_cast<uint8_t>(kind);
      v.first = nowSec;
      visits_.push_back(v);
      found = &visits_.back();
    } else if (found->hits < 0xFFFF) {
      ++found->hits;
    }
    found->last = nowSec;
    if (mac != nullptr) {
      memcpy(found->mac, mac, 6);
    }
    change(*found, nowMs);
    if (portsLately(ip, nowSec) >= kScanPorts) {
      raise(*found, kGuestScan);
    }
    raise(*found, kGuestTouch);
    return found->seq;
  }

  void note(uint32_t seq, const TrapNotes &notes, uint32_t nowSec, uint32_t nowMs) {
    TrapVisit *v = find(seq);
    if (v == nullptr) {
      return;
    }
    v->last = nowSec;
    v->password = v->password || notes.password;
    v->logins = static_cast<uint16_t>(std::min<uint32_t>(0xFFFF, v->logins + notes.logins));
    addName(v->user, notes.user);
    for (const std::string &attempt : notes.tries) addTry(v->tries, attempt);
    if (!notes.client.empty()) v->client = notes.client;
    if (!notes.request.empty()) v->request = notes.request;
    change(*v, nowMs);
    raise(*v, notes.level);
  }

  // The next record the phone has not confirmed, or null. The caller sends it and calls `sent`.
  const TrapVisit *due(uint32_t nowMs) const {
    for (const TrapVisit &v : visits_) {
      if (v.delivered) {
        continue;
      }
      if (v.sent ? nowMs - v.sentMs >= kResendMs : nowMs - v.newsMs >= kGatherMs) {
        return &v;
      }
    }
    return nullptr;
  }

  // `tries`: how many attempts the message had, as putGuest told.
  void sent(uint32_t seq, uint32_t nowMs, uint8_t tries = 0) {
    if (TrapVisit *v = find(seq)) {
      v->sent = true;
      v->triesSent = tries;
      v->sentMs = nowMs;
    }
  }

  void ack(uint32_t seq, uint8_t rev) {
    TrapVisit *v = find(seq);
    if (v == nullptr || v->rev != rev || v->delivered) {
      return;
    }
    v->delivered = true;
    v->confirmed = true;
    // The phone has these passwords, so they do not stay here.
    const size_t had = std::min<size_t>(v->triesSent, v->tries.size());
    v->tries.erase(v->tries.begin(), v->tries.begin() + static_cast<std::ptrdiff_t>(had));
    v->triesSent = 0;
    if (had > 0 && !v->tries.empty()) {
      change(*v, v->sentMs);
    }
  }

  // An ntfy server has taken this revision.
  void relayed(uint32_t seq, uint8_t rev) {
    TrapVisit *v = find(seq);
    if (v != nullptr && v->rev == rev) {
      v->relayed = true;
    }
  }

  // Nobody asked to be told about those so far.
  void relayedAll() {
    for (TrapVisit &v : visits_) {
      v.relayed = true;
    }
  }

  // A phone has connected: it gets everything again, and keeps what it lacks. Another phone may have confirmed the rest.
  void offerAll() {
    for (TrapVisit &v : visits_) {
      v.delivered = false;
      v.sent = false;
    }
  }

  // Seconds since `at`, for the phone, which has a calendar.
  static uint32_t age(uint32_t at, TrapClock clock, uint32_t uptime, uint32_t unix) {
    if (clock == TrapClock::Unknown || (clock == TrapClock::Unix && unix == 0)) {
      return kAgeUnknown;
    }
    const uint32_t now = clock == TrapClock::Unix ? unix : uptime;
    return now > at ? now - at : 0;
  }

  // How far the most alarming news since the last call went, or -1: the sensor's own light and sound.
  int takeLoudest() {
    const int level = loudest_;
    loudest_ = -1;
    return level;
  }

  size_t waiting() const {
    return static_cast<size_t>(std::count_if(visits_.begin(), visits_.end(), [](const TrapVisit &v) { return !v.delivered; }));
  }
  uint16_t dropped() const { return dropped_; }
  const std::vector<TrapVisit> &visits() const { return visits_; }

  // The unconfirmed records for flash, the most alarming and newest first: a length and a 0x29 message each, with
  // calendar times in place of ages, zero when unknown.
  std::vector<uint8_t> save(size_t cap, uint32_t uptime, uint32_t unix) const {
    std::vector<const TrapVisit *> order;
    for (const TrapVisit &v : visits_) {
      if (!v.delivered) {
        order.push_back(&v);
      }
    }
    std::stable_sort(order.begin(), order.end(), [](const TrapVisit *a, const TrapVisit *b) {
      return a->level != b->level ? a->level > b->level : a->seq > b->seq;
    });
    std::vector<uint8_t> blob;
    for (const TrapVisit *v : order) {
      uint8_t row[kGuestMax];
      const size_t n = putGuest(row, sizeof(row), *v, calendar(*v, v->first, uptime, unix), calendar(*v, v->last, uptime, unix));
      if (blob.size() + 2 + n > cap) {
        break;
      }
      blob.push_back(static_cast<uint8_t>(n & 0xFF));
      blob.push_back(static_cast<uint8_t>(n >> 8));
      blob.insert(blob.end(), row, row + n);
    }
    return blob;
  }

  void load(const uint8_t *blob, size_t length) {
    size_t at = 0;
    while (at + 2 <= length && visits_.size() < kMax && at + 2 + readU16(blob + at) <= length) {
      TrapVisit v;
      if (!readGuest(blob + at + 2, readU16(blob + at), v)) {
        break;
      }
      v.clock = v.last == 0 ? TrapClock::Unknown : TrapClock::Unix;
      visits_.push_back(v);
      at += 2 + readU16(blob + at);
    }
  }

  void clear() {
    visits_.clear();
    dropped_ = 0;
    loudest_ = -1;
  }

 private:
  std::vector<TrapVisit> visits_;
  uint32_t nextSeq_;
  uint16_t dropped_ = 0;
  int loudest_ = -1;

  TrapVisit *find(uint32_t seq) {
    for (TrapVisit &v : visits_) {
      if (v.seq == seq) {
        return &v;
      }
    }
    return nullptr;
  }

  static uint32_t calendar(const TrapVisit &v, uint32_t at, uint32_t uptime, uint32_t unix) {
    if (v.clock == TrapClock::Unix) {
      return at;
    }
    return v.clock == TrapClock::Unknown || unix == 0 || uptime < at ? 0 : unix - (uptime - at);
  }

  static void change(TrapVisit &v, uint32_t nowMs) {
    if (v.rev == 0 || v.sent || v.delivered) {
      v.newsMs = nowMs;
    }
    if (v.rev == 0 || v.confirmed || v.relayed) {
      v.changedMs = nowMs;
    }
    ++v.rev;
    v.delivered = false;
    v.sent = false;
    v.confirmed = false;
    v.relayed = false;
  }

  void raise(TrapVisit &v, uint8_t level) {
    if (level > v.level || (v.rev == 1 && v.hits == 1 && level == v.level)) {
      loudest_ = std::max<int>(loudest_, level);
    }
    v.level = std::max(v.level, level);
  }

  static void addName(std::string &names, const std::string &more) {
    if (names.empty()) {
      names = more;
    } else if (!more.empty() && (", " + names + ", ").find(", " + more + ", ") == std::string::npos &&
               names.size() + 2 + more.size() <= kTrapUserMax) {
      names += ", " + more;
    }
  }

  // Three different ports within ten seconds is not something a person does by hand.
  size_t portsLately(const uint8_t *ip, uint32_t nowSec) const {
    return static_cast<size_t>(std::count_if(visits_.begin(), visits_.end(), [&](const TrapVisit &v) {
      return v.clock == TrapClock::Uptime && memcmp(v.ip, ip, 4) == 0 && nowSec - v.last <= kScanSec;
    }));
  }

  // Confirmed records go first, then the least alarming, then the oldest: a flood of empty knocks must not push out a
  // login attempt nobody has seen.
  void makeRoom() {
    if (visits_.size() < kMax) {
      return;
    }
    auto worth = [](const TrapVisit &v) { return v.delivered ? -1 : static_cast<int>(v.level); };
    auto least = std::min_element(visits_.begin(), visits_.end(),
                                  [&](const TrapVisit &a, const TrapVisit &b) { return worth(a) < worth(b); });
    if (!least->delivered && dropped_ < 0xFFFF) {
      ++dropped_;
    }
    visits_.erase(least);
  }
};

// ---------------------------------------------------------------------------
// The state for the phone (0x2A)
// ---------------------------------------------------------------------------

struct TrapStatus {
  uint8_t state = kTrapOff;
  uint8_t ip[4] = {};
  uint16_t openPorts = 0;
  uint16_t dropped = 0;
};

inline constexpr size_t kTrapStateMax = 12 + 1 + kTrapNameMax + 1 + 32;

// `out` holds kTrapStateMax bytes. The password never leaves the sensor.
inline size_t putTrapState(uint8_t *out, const TrapConfig &config, const TrapStatus &status) {
  out[0] = kMsgTrapState;
  out[1] = config.role;
  out[2] = config.mask;
  out[3] = status.state;
  memcpy(out + 4, status.ip, 4);
  putU16(out + 8, status.openPorts);
  putU16(out + 10, status.dropped);
  size_t at = 12;
  for (const char *text : {static_cast<const char *>(config.name), static_cast<const char *>(config.ssid)}) {
    const size_t n = strlen(text);
    out[at++] = static_cast<uint8_t>(n);
    memcpy(out + at, text, n);
    at += n;
  }
  return at;
}
