// Notices of the trap through an ntfy server (v15), for the time no phone of the
// owner is near. This header has the settings, what to tell and when, the message
// and the byte layouts (control 0x19-0x1C, message 0x2E), so that they can be
// tested on a computer. The request itself is in NtfyNet.cpp.
//
// The server can read what it is sent. So it gets how far a guest went, its
// address and the ports, and never a password, a name tried or the network's name.

#pragma once

#include <stddef.h>
#include <stdint.h>
#include <string.h>

#include <algorithm>
#include <string>
#include <vector>

#include "Bytes.h"
#include "Protocol.h"
#include "Trap.h"

// ---------------------------------------------------------------------------
// Settings (controls 0x19-0x1B)
// ---------------------------------------------------------------------------

inline constexpr size_t kNtfyTextMax = 64;   // server, topic, token
inline constexpr size_t kNtfyWordsMax = 80;  // one text of the phone's
inline constexpr size_t kNtfyQuietMax = 32;

struct NtfyConfig {
  bool isOn = false;
  bool isAlways = false;  // also when a phone has confirmed the guest
  std::string server, topic, token;
};

// What the notices say, in the language of the phone that set them up.
enum NtfyWord { kWordTouch, kWordTalk, kWordScan, kWordLogin, kWordTest, kWordLate, kWordCount };
struct NtfyWords {
  std::string text[kWordCount] = {"Knocked at a port", "Talked to a service",    "Scans the ports",
                                  "Tries to sign in",  "Test: notices get here", "This was a while ago"};
};

// A guest the person does not want to hear of: by hardware address, or by IPv4 when it has none.
struct NtfyQuiet {
  bool isMac;
  uint8_t address[6];
};

// Texts one after another, each a length and that many bytes. False when one is cut or longer than `max`.
inline bool readNtfyTexts(const uint8_t *data, size_t length, size_t at, size_t max, std::string *out, size_t count) {
  for (size_t i = 0; i < count; ++i) {
    if (at >= length || data[at] > max || at + 1 + data[at] > length) {
      return false;
    }
    out[i].assign(reinterpret_cast<const char *>(data) + at + 1, data[at]);
    at += 1 + data[at];
  }
  return true;
}

inline bool isNtfyTopic(const std::string &topic) {
  return !topic.empty() && topic.find_first_not_of("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_") == std::string::npos;
}

// Goes into a line of the request: a line break in it would be another header.
inline bool isPlain(const std::string &text) {
  return std::all_of(text.begin(), text.end(), [](char c) { return c > 0x20 && c < 0x7F; });
}

// Applies a 0x19 write. False for anything malformed, and `config` is then untouched.
inline bool parseNtfyConfig(const uint8_t *data, size_t length, NtfyConfig &config) {
  std::string texts[3];
  if (data == nullptr || length < 2 || data[0] != kCmdSetNtfy || !readNtfyTexts(data, length, 2, kNtfyTextMax, texts, 3)) {
    return false;
  }
  const bool isWeb = texts[0].rfind("https://", 0) == 0 || texts[0].rfind("http://", 0) == 0;
  if (!isWeb || !isNtfyTopic(texts[1]) || !isPlain(texts[0]) || !isPlain(texts[2])) {
    return false;
  }
  const bool isSameServer = texts[0] == config.server;
  config.isOn = (data[1] & kNtfyOn) != 0;
  config.isAlways = (data[1] & kNtfyAlways) != 0;
  config.server = texts[0];
  config.topic = texts[1];
  // The phone is never told the token, so it cannot repeat it. Another server does not get it.
  if ((data[1] & kNtfyKeepToken) == 0 || !isSameServer) {
    config.token = texts[2];
  }
  return true;
}

inline bool parseNtfyWords(const uint8_t *data, size_t length, NtfyWords &words) {
  NtfyWords read;
  if (data == nullptr || length < 1 || data[0] != kCmdSetNtfyWords || !readNtfyTexts(data, length, 1, kNtfyWordsMax, read.text, kWordCount)) {
    return false;
  }
  words = read;
  return true;
}

inline bool parseNtfyQuiet(const uint8_t *data, size_t length, std::vector<NtfyQuiet> &quiet) {
  constexpr size_t kRow = 7;
  if (data == nullptr || length < 2 || data[0] != kCmdSetNtfyQuiet || data[1] > kNtfyQuietMax || length < 2 + data[1] * kRow) {
    return false;
  }
  quiet.clear();
  for (size_t i = 0; i < data[1]; ++i) {
    NtfyQuiet row{};
    row.isMac = data[2 + i * kRow] == 1;
    memcpy(row.address, data + 3 + i * kRow, 6);
    quiet.push_back(row);
  }
  return true;
}

// ---------------------------------------------------------------------------
// What to tell, and when
// ---------------------------------------------------------------------------

// One notice: everything one address did that nobody was told about.
struct NtfyNews {
  uint8_t ip[4] = {};
  uint8_t level = kGuestTouch;
  uint8_t kind = 0;
  std::vector<uint16_t> ports;
  bool isLate = false;
  struct Part {
    uint32_t seq;
    uint8_t rev;
  };
  std::vector<Part> parts;
};

class NtfyPlanner {
 public:
  // For the rest of a scan or the client's first words.
  static constexpr uint32_t kGatherMs = 3000;
  // For the phone to confirm the guest: it knows its own address and whom not to report.
  static constexpr uint32_t kPhoneMs = 15000;
  // About one guest that goes no further than before.
  static constexpr uint32_t kAgainMs = 3600000;
  // The free ntfy.sh takes 250 messages a day.
  static constexpr uint32_t kRefillMs = 600000;
  static constexpr int kBurst = 10;
  static constexpr uint32_t kRetryMs = 30000;
  static constexpr uint32_t kRetryMaxMs = 1800000;
  static constexpr uint32_t kLateSec = 120;
  static constexpr size_t kToldMax = 32;

  // The next notice to send now. The caller sends it and calls `done`.
  bool next(TrapJournal &journal, const std::vector<NtfyQuiet> &quiet, bool isPhoneHere, bool isAlways, uint32_t nowSec,
            uint32_t nowMs, NtfyNews &news) {
    refill(nowMs);
    const TrapVisit *lead = nullptr;
    std::vector<NtfyNews::Part> hushed;
    for (const TrapVisit &v : journal.visits()) {
      if (!isNews(v, isAlways)) {
        continue;
      }
      if (isQuiet(quiet, v)) {
        // Not kept for the day the person wants to hear of it again.
        hushed.push_back({v.seq, v.rev});
        continue;
      }
      const uint32_t wait = isPhoneHere && !isAlways ? kPhoneMs : kGatherMs;
      if (nowMs - v.changedMs < wait || !mayTell(v, nowMs)) {
        continue;
      }
      if (lead == nullptr || v.level > lead->level) {
        lead = &v;
      }
    }
    if (lead != nullptr && tokens_ > 0 && (failures_ == 0 || static_cast<int32_t>(nowMs - retryAt_) >= 0)) {
      gather(journal, *lead, isAlways, nowSec, news);
    } else {
      lead = nullptr;
    }
    for (const NtfyNews::Part &part : hushed) {
      journal.relayed(part.seq, part.rev);
    }
    return lead != nullptr;
  }

  void done(TrapJournal &journal, const NtfyNews &news, bool isSent, uint32_t nowMs) {
    if (!isSent) {
      failed(nowMs);
      return;
    }
    reached();
    --tokens_;
    for (const NtfyNews::Part &part : news.parts) {
      journal.relayed(part.seq, part.rev);
    }
    told_.erase(std::remove_if(told_.begin(), told_.end(), [&](const Told &t) { return memcmp(t.ip, news.ip, 4) == 0; }), told_.end());
    if (told_.size() >= kToldMax) {
      told_.erase(told_.begin());
    }
    Told told{};
    memcpy(told.ip, news.ip, 4);
    told.level = news.level;
    told.atMs = nowMs;
    told_.push_back(told);
  }

  // The server was reached or the settings are new: what waits goes out at once.
  void reached() { failures_ = 0; }

  static size_t waiting(const TrapJournal &journal, bool isAlways) {
    return static_cast<size_t>(std::count_if(journal.visits().begin(), journal.visits().end(),
                                             [&](const TrapVisit &v) { return isNews(v, isAlways); }));
  }

 private:
  struct Told {
    uint8_t ip[4];
    uint8_t level;
    uint32_t atMs;
  };
  std::vector<Told> told_;
  int tokens_ = kBurst;
  uint32_t refilledAt_ = 0;
  int failures_ = 0;
  uint32_t retryAt_ = 0;

  static bool isNews(const TrapVisit &v, bool isAlways) { return !v.relayed && (isAlways || !v.confirmed); }

  static bool isQuiet(const std::vector<NtfyQuiet> &quiet, const TrapVisit &v) {
    static constexpr uint8_t kNone[6] = {};
    const bool hasMac = memcmp(v.mac, kNone, 6) != 0;
    return std::any_of(quiet.begin(), quiet.end(), [&](const NtfyQuiet &q) {
      return q.isMac == hasMac && memcmp(q.address, hasMac ? v.mac : v.ip, hasMac ? 6 : 4) == 0;
    });
  }

  bool mayTell(const TrapVisit &v, uint32_t nowMs) const {
    return std::none_of(told_.begin(), told_.end(), [&](const Told &t) {
      return memcmp(t.ip, v.ip, 4) == 0 && v.level <= t.level && nowMs - t.atMs < kAgainMs;
    });
  }

  static void gather(const TrapJournal &journal, const TrapVisit &lead, bool isAlways, uint32_t nowSec, NtfyNews &news) {
    news = NtfyNews();
    memcpy(news.ip, lead.ip, 4);
    news.level = lead.level;
    news.kind = lead.kind;
    uint32_t last = 0;
    bool isDated = false;
    for (const TrapVisit &v : journal.visits()) {
      if (memcmp(v.ip, lead.ip, 4) != 0 || !isNews(v, isAlways)) {
        continue;
      }
      news.parts.push_back({v.seq, v.rev});
      news.ports.push_back(v.port);
      if (v.clock == TrapClock::Uptime) {
        isDated = true;
        last = std::max(last, v.last);
      }
    }
    std::sort(news.ports.begin(), news.ports.end());
    news.ports.erase(std::unique(news.ports.begin(), news.ports.end()), news.ports.end());
    // One from before a restart has no time on this clock.
    news.isLate = !isDated || nowSec - last > kLateSec;
  }

  void failed(uint32_t nowMs) {
    retryAt_ = nowMs + std::min(kRetryMaxMs, kRetryMs << std::min(failures_, 6));
    ++failures_;
  }

  void refill(uint32_t nowMs) {
    const uint32_t more = (nowMs - refilledAt_) / kRefillMs;
    refilledAt_ += more * kRefillMs;
    tokens_ = static_cast<int>(std::min<uint32_t>(kBurst, static_cast<uint32_t>(tokens_) + more));
  }
};

// ---------------------------------------------------------------------------
// The message: ntfy's JSON, posted to the root of the server
// ---------------------------------------------------------------------------

inline std::string jsonText(const std::string &text) {
  std::string out = "\"";
  for (const char c : text) {
    if (c == '"' || c == '\\') {
      out += '\\';
      out += c;
    } else if (c == '\n') {
      out += "\\n";
    } else if (static_cast<unsigned char>(c) >= 0x20) {
      out += c;
    }
  }
  return out + "\"";
}

inline std::string ntfyBody(const std::string &topic, const std::string &title, const std::string &message, bool isUrgent) {
  return "{\"topic\":" + jsonText(topic) + ",\"title\":" + jsonText(title) + ",\"message\":" + jsonText(message) +
         ",\"priority\":" + (isUrgent ? "4" : "3") + "}";
}

inline const char *trapKindName(uint8_t kind) {
  static constexpr const char *kNames[] = {"SSH", "Telnet", "FTP", "HTTP", "SMB", "AFP", "RTSP", "MySQL", "VNC"};
  return kind < sizeof(kNames) / sizeof(kNames[0]) ? kNames[kind] : "TCP";
}

// "IPCamera-02: Tries to sign in", then "192.168.1.50 · Telnet, 23".
inline std::string ntfyNotice(const NtfyConfig &config, const NtfyWords &words, const char *trap, const NtfyNews &news) {
  std::string message;
  for (int i = 0; i < 4; ++i) {
    message += (i == 0 ? "" : ".") + std::to_string(news.ip[i]);
  }
  message += " \xC2\xB7 ";
  if (news.ports.size() == 1) {
    message += std::string(trapKindName(news.kind)) + ", ";
  }
  for (size_t i = 0; i < news.ports.size(); ++i) {
    message += (i == 0 ? "" : ", ") + std::to_string(news.ports[i]);
  }
  if (news.isLate) {
    message += "\n" + words.text[kWordLate];
  }
  const std::string &title = words.text[std::min<int>(news.level, kWordLogin)];
  return ntfyBody(config.topic, std::string(trap) + ": " + title, message, news.level >= kGuestScan);
}

inline std::string ntfyTest(const NtfyConfig &config, const NtfyWords &words, const char *trap) {
  return ntfyBody(config.topic, trap, words.text[kWordTest], false);
}

// ---------------------------------------------------------------------------
// The state for the phone (0x2E)
// ---------------------------------------------------------------------------

struct NtfyStatus {
  uint8_t result = kNtfyNever;
  uint16_t http = 0;               // what the server answered, 0 when nothing
  uint32_t sentAge = 0xFFFFFFFFu;  // seconds since the last message it took
  uint8_t waiting = 0;             // guests not told about yet
};

inline constexpr size_t kNtfyStateMax = 10 + 2 * (1 + kNtfyTextMax);

// `out` holds kNtfyStateMax bytes. The token never leaves the sensor.
inline size_t putNtfyState(uint8_t *out, const NtfyConfig &config, const NtfyStatus &status) {
  out[0] = kMsgNtfyState;
  out[1] = static_cast<uint8_t>((config.isOn ? kNtfyOn : 0) | (config.isAlways ? kNtfyAlways : 0) | (config.token.empty() ? 0 : kNtfyKeepToken));
  out[2] = status.result;
  putU16(out + 3, status.http);
  putU32(out + 5, status.sentAge);
  out[9] = status.waiting;
  size_t at = 10;
  for (const std::string *text : {&config.server, &config.topic}) {
    out[at++] = static_cast<uint8_t>(text->size());
    memcpy(out + at, text->data(), text->size());
    at += text->size();
  }
  return at;
}
