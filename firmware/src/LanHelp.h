// Helping the phone on the network it is on: which hardware address answers at
// an IP, and the Wake-on-LAN packet (controls 0x10 and 0x11, answers 0x27 and
// 0x28). This header has the byte layouts and the arithmetic, so that they can
// be tested on a computer; the radio work is in main.cpp.

#pragma once

#include <stddef.h>
#include <stdint.h>
#include <string.h>

#include "Protocol.h"

// The lwIP ARP table holds ten entries (CONFIG_LWIP_ARP_TABLE_SIZE), one of them
// the router's. Asking about more at once would push out answers not yet read.
inline constexpr size_t kLanAskAtOnce = 8;

// Six bytes of FF and the address sixteen times.
inline constexpr size_t kWakePacketSize = 102;
inline constexpr uint16_t kWakePort = 9;

struct LanRequest {
  uint8_t command;  // kCmdFindMacs or kCmdWake
  uint8_t id;       // the phone's number for the request, repeated in the answer
  char ssid[33];    // the network to join when on none; empty: do not join
  uint8_t count;    // kCmdFindMacs: addresses asked about
  uint8_t ips[kFindMacsMax][4];
  uint8_t mac[6];   // kCmdWake: whom to wake
  uint8_t last[4];  // kCmdWake: where it was last seen, zeros when unknown
};

struct LanPlace {
  uint8_t ip[4];
  uint8_t prefix;
  uint8_t gateway[4];
};

struct LanFound {
  uint8_t ip[4];
  uint8_t mac[6];
};

// The lowest bit of the first byte marks a group of cards; zeros mean none.
inline bool isOneCard(const uint8_t *mac) {
  static const uint8_t none[6] = {0, 0, 0, 0, 0, 0};
  return (mac[0] & 0x01) == 0 && memcmp(mac, none, 6) != 0;
}

inline bool isZeroIp(const uint8_t *ip) { return (ip[0] | ip[1] | ip[2] | ip[3]) == 0; }

inline uint32_t ipValue(const uint8_t *ip) {
  return (static_cast<uint32_t>(ip[0]) << 24) | (static_cast<uint32_t>(ip[1]) << 16) |
         (static_cast<uint32_t>(ip[2]) << 8) | static_cast<uint32_t>(ip[3]);
}

inline uint8_t prefixOf(const uint8_t *mask) {
  uint8_t bits = 0;
  for (uint32_t value = ipValue(mask); value & 0x80000000u; value <<= 1) {
    ++bits;
  }
  return bits;
}

inline uint32_t maskValue(uint8_t prefix) {
  return prefix == 0 ? 0 : prefix >= 32 ? 0xFFFFFFFFu : ~(0xFFFFFFFFu >> prefix);
}

inline bool inSubnet(const uint8_t *ip, const LanPlace &place) {
  const uint32_t mask = maskValue(place.prefix);
  return (ipValue(ip) & mask) == (ipValue(place.ip) & mask);
}

inline void broadcastOf(const LanPlace &place, uint8_t *out) {
  const uint32_t value = ipValue(place.ip) | ~maskValue(place.prefix);
  for (int i = 0; i < 4; ++i) {
    out[i] = static_cast<uint8_t>(value >> (24 - 8 * i));
  }
}

// False for anything malformed: the write is then ignored, as an unknown command is.
inline bool parseLanRequest(const uint8_t *data, size_t length, LanRequest &out) {
  if (data == nullptr || length < 3 || (data[0] != kCmdFindMacs && data[0] != kCmdWake)) {
    return false;
  }
  memset(&out, 0, sizeof(out));
  out.command = data[0];
  out.id = data[1];
  const size_t ssidLen = data[2];
  size_t at = 3;
  if (ssidLen > 32 || length < at + ssidLen) {
    return false;
  }
  memcpy(out.ssid, data + at, ssidLen);
  at += ssidLen;
  if (out.command == kCmdWake) {
    if (length < at + 10) {
      return false;
    }
    memcpy(out.mac, data + at, 6);
    memcpy(out.last, data + at + 6, 4);
    return isOneCard(out.mac);
  }
  if (length < at + 1) {
    return false;
  }
  out.count = data[at++];
  if (out.count == 0 || out.count > kFindMacsMax || length < at + out.count * 4u) {
    return false;
  }
  memcpy(out.ips, data + at, out.count * 4u);
  return true;
}

inline void wakePacket(const uint8_t *mac, uint8_t *out) {
  memset(out, 0xFF, 6);
  for (int copy = 0; copy < 16; ++copy) {
    memcpy(out + 6 + copy * 6, mac, 6);
  }
}

// Type, request id, status and where the sensor is: the start of both answers,
// and the whole of 0x28.
inline constexpr size_t kLanAnswerHead = 12;

inline size_t putLanAnswer(uint8_t *out, uint8_t type, uint8_t id, uint8_t status, const LanPlace &place) {
  out[0] = type;
  out[1] = id;
  out[2] = status;
  memcpy(out + 3, place.ip, 4);
  out[7] = place.prefix;
  memcpy(out + 8, place.gateway, 4);
  return kLanAnswerHead;
}

// Head, part, parts, count, then the pairs.
inline constexpr size_t kMacsHead = kLanAnswerHead + 3;
inline constexpr size_t kMacsRow = 10;

// How many pairs fit one notification of `payload` bytes.
inline size_t macsPerPart(size_t payload) {
  if (payload < kMacsHead + kMacsRow) {
    return 1;
  }
  const size_t rows = (payload - kMacsHead) / kMacsRow;
  return rows > kFindMacsMax ? kFindMacsMax : rows;
}

// At least one part: an empty answer is an answer too.
inline uint8_t macsParts(size_t found, size_t perPart) {
  return found == 0 ? 1 : static_cast<uint8_t>((found + perPart - 1) / perPart);
}

// Writes part `part` into `out` (kMacsHead + perPart * kMacsRow bytes) and returns its length.
inline size_t putMacsPart(uint8_t *out, uint8_t id, uint8_t status, const LanPlace &place, const LanFound *found,
                          size_t count, uint8_t part, size_t perPart) {
  size_t at = putLanAnswer(out, kMsgMacs, id, status, place);
  const size_t first = part * perPart;
  size_t rows = first < count ? count - first : 0;
  if (rows > perPart) {
    rows = perPart;
  }
  out[at++] = part;
  out[at++] = macsParts(count, perPart);
  out[at++] = static_cast<uint8_t>(rows);
  for (size_t i = 0; i < rows; ++i) {
    memcpy(out + at, found[first + i].ip, 4);
    memcpy(out + at + 4, found[first + i].mac, 6);
    at += kMacsRow;
  }
  return at;
}
