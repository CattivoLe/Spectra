// Who is sending, and how long the sensor listened: per-client traffic counted
// during the promiscuous sweep, and the rule that tells a camera's or a
// microphone's feed from ordinary use. No hardware in here, so the host tests
// can drive it. The rule is in docs/protocol.md (0x25) and is mirrored by both
// phone apps; change the three together.

#pragma once

#include <stddef.h>
#include <stdint.h>
#include <string.h>

#include "Bytes.h"
#include "Protocol.h"

// ---------------------------------------------------------------------------
// How long to listen
// ---------------------------------------------------------------------------

// Every channel gets this much.
inline constexpr uint32_t kSniffBaseMs = 250;
// Channels with an access point on them share an extra budget, so one sweep
// stays bounded however crowded the band is: four channels or fewer get the
// full extra, thirteen get about a third of a second each.
inline constexpr uint32_t kSniffExtraBudgetMs = 4000;
inline constexpr uint32_t kSniffExtraMaxMs = 1000;
// A channel where no access point was heard but a client is sending: the
// access point is too far away, the camera is not.
inline constexpr uint32_t kSniffSurpriseMs = 750;
inline constexpr uint8_t kSniffSurprisesMax = 2;

inline constexpr uint32_t sniffExtraMs(size_t audibleChannels) {
  if (audibleChannels == 0) return 0;
  const uint32_t share = kSniffExtraBudgetMs / static_cast<uint32_t>(audibleChannels);
  return share < kSniffExtraMaxMs ? share : kSniffExtraMaxMs;
}

// The 0x17 record predates this and means "bytes in a quarter of a second":
// phones compare it with a fixed bar. Counts from a longer listen are scaled
// back to that window.
inline constexpr uint32_t kTrafficWindowMs = 250;

inline constexpr uint32_t scaleToWindow(uint32_t counted, uint32_t listenMs) {
  return listenMs == 0 ? 0
                       : static_cast<uint32_t>((static_cast<uint64_t>(counted) * kTrafficWindowMs +
                                                listenMs - 1) / listenMs);
}

// ---------------------------------------------------------------------------
// Per-client counts
// ---------------------------------------------------------------------------

inline constexpr uint32_t kSlotMs = 100;

struct ClientTraffic {
  uint8_t mac[6];
  uint8_t bssid[6];
  uint8_t channel;
  int8_t rssi;         // strongest uplink frame
  uint16_t listenMs;   // time really spent on `channel`
  uint32_t upBytes;    // client -> access point
  uint32_t downBytes;  // access point -> client, from the first uplink frame on
  uint16_t upFrames;
  uint16_t downFrames;
  uint32_t slots;      // bit n: uplink data heard in the n-th 100 ms
};

inline uint8_t busySlots(const ClientTraffic &c) {
  uint8_t n = 0;
  for (uint32_t bits = c.slots; bits != 0; bits &= bits - 1) ++n;
  return n;
}

inline uint8_t totalSlots(uint16_t listenMs) {
  const uint32_t n = (listenMs + kSlotMs - 1) / kSlotMs;
  return n > 32 ? 32 : static_cast<uint8_t>(n);
}

// A data frame that carries no data (Null, QoS Null, CF-Ack...): clients send
// those to announce power saving, they are not traffic.
inline constexpr bool dataSubtypeCarriesData(uint8_t subtype) { return (subtype & 0x04) == 0; }

// ---------------------------------------------------------------------------
// Counting data that is not heard
// ---------------------------------------------------------------------------

// The radio does not hand over a fast client's 802.11n data frames, but it
// does hear the short frames around them, sent at old, slow rates. An RTS says
// how long the exchange it opens will take, a Block Ack which packets arrived.
// Measured next to a camera on the ESP32-S3: docs/protocol.md (0x25).

// An RTS reserves time for the CTS, the Block Ack, the gaps and the preamble
// too. That part, for responses at 24 Mbit/s and for slower ones.
inline constexpr uint32_t kRtsOverheadUs = 140;
inline constexpr uint32_t kRtsOverheadSlowUs = 200;
// 65 Mbit/s, the top rate of one antenna at 20 MHz with the long guard
// interval. A slower client is taken to send more than it does.
inline constexpr uint32_t kAirBytesPerUs = 8;
inline constexpr uint32_t kFullFrameBytes = 1500;
// Acknowledged packets of a client that sends no RTS: their size is unknown.
// They count only when something is heard of the other direction as well: the
// answers of a phone that watches a video look like a feed otherwise.
// The least the streaming rule takes for media, so such a client has to send
// 40 packets a second. A phone in use was seen to send 33 without a pause.
inline constexpr uint32_t kUnknownFrameBytes = 200;

// Bytes the exchange opened by an RTS has room for, 0 when it cannot be told.
// `rate` is the driver's code: below 8 is 802.11b, where the answers take most
// of the time.
inline uint32_t rtsPayloadBytes(uint16_t durationUs, uint8_t rate) {
  if (rate < 8) return 0;
  const bool fast = rate == 8 || rate == 9 || rate == 12 || rate == 13;  // 48, 24, 54, 36 Mbit/s
  const uint32_t overhead = fast ? kRtsOverheadUs : kRtsOverheadSlowUs;
  // Bit 15 set is not a duration.
  if (durationUs <= overhead || durationUs > 0x7FFF) return 0;
  return (durationUs - overhead) * kAirBytesPerUs;
}

// What a compressed Block Ack says: how far the receiver got.
struct BlockAck {
  uint8_t tid;
  uint16_t newest;  // sequence number of the last packet received
};

// `length` is the whole frame with its FCS: 32 bytes with a 64-packet bitmap,
// 56 with a 256-packet one (802.11ax).
inline bool parseBlockAck(const uint8_t *frame, uint16_t length, BlockAck &out) {
  if (length != 32 && length != 56) return false;
  if (((frame[16] >> 1) & 0x0F) != 2) return false;  // several clients or streams in one
  out.tid = frame[17] >> 4;
  if (out.tid > 7) return false;
  const uint16_t start = static_cast<uint16_t>((frame[18] | (frame[19] << 8)) >> 4);
  for (int bit = (length == 56 ? 256 : 64) - 1; bit >= 0; --bit) {
    if ((frame[20 + bit / 8] >> (bit % 8)) & 1) {
      out.newest = (start + bit) & 0x0FFF;
      return true;
    }
  }
  return false;
}

// One direction of one client.
struct AckCount {
  uint32_t rtsBytes;
  uint16_t rts;      // the ones a size was read from
  uint16_t acks;
  uint32_t packets;
  uint16_t newest[8];
  uint8_t started;   // bit per TID: `newest` is set

  void reserve(uint32_t bytes) {
    if (bytes == 0 || rts == 0xFFFF) return;
    ++rts;
    rtsBytes += bytes;
  }

  // Counts by how far the sequence numbers moved, so an acknowledgement that
  // was missed costs nothing. The first one only sets the start.
  void acknowledge(const BlockAck &ack) {
    if (acks < 0xFFFF) ++acks;
    const uint8_t bit = static_cast<uint8_t>(1u << ack.tid);
    const uint16_t moved = (ack.newest - newest[ack.tid]) & 0x0FFF;
    if ((started & bit) != 0) {
      if (moved == 0 || moved > 2048) return;  // the same again, or an old one
      // Further than any window: the count started over.
      if (moved <= 1024) packets += moved;
    }
    started |= bit;
    newest[ack.tid] = ack.newest;
  }

  // `size` is what a packet is taken to be when no RTS tells.
  void total(uint32_t size, uint32_t &bytes, uint32_t &frames) const {
    if (packets == 0) {
      // The access point is out of earshot: only the client's RTS were heard.
      bytes = rtsBytes;
      frames = (rtsBytes + kFullFrameBytes - 1) / kFullFrameBytes;
      return;
    }
    frames = packets;
    if (rts == 0) {
      bytes = packets * size;
      return;
    }
    // Not every exchange opens with an RTS, and not every RTS is heard.
    const uint64_t scaled = acks > rts ? static_cast<uint64_t>(rtsBytes) * acks / rts : rtsBytes;
    const uint32_t most = packets * kFullFrameBytes;
    bytes = scaled < most ? static_cast<uint32_t>(scaled) : most;
  }
};

// Counts for the channel being listened to.
template <size_t N>
struct ClientPass {
  ClientTraffic rows[N];
  AckCount up[N];
  AckCount down[N];
  size_t count = 0;

  ClientTraffic *find(const uint8_t *mac, const uint8_t *bssid) {
    for (size_t i = 0; i < count; ++i) {
      if (memcmp(rows[i].mac, mac, 6) == 0 && memcmp(rows[i].bssid, bssid, 6) == 0) return &rows[i];
    }
    return nullptr;
  }

  void uplink(const uint8_t *mac, const uint8_t *bssid, uint16_t length, int8_t rssi,
              uint32_t elapsedMs) {
    ClientTraffic *row = open(mac, bssid);
    if (row == nullptr) return;
    row->upBytes += length;
    if (row->upFrames < 0xFFFF) row->upFrames++;
    heard(*row, rssi);
    mark(*row, elapsedMs);
  }

  void downlink(const uint8_t *mac, const uint8_t *bssid, uint16_t length) {
    ClientTraffic *row = find(mac, bssid);
    if (row == nullptr) return;
    row->downBytes += length;
    if (row->downFrames < 0xFFFF) row->downFrames++;
  }

  // The client asks for the air to send in.
  void uplinkRts(const uint8_t *mac, const uint8_t *bssid, uint32_t bytes, int8_t rssi,
                 uint32_t elapsedMs) {
    ClientTraffic *row = open(mac, bssid);
    if (row == nullptr) return;
    up[row - rows].reserve(bytes);
    heard(*row, rssi);
    mark(*row, elapsedMs);
  }

  void downlinkRts(const uint8_t *mac, const uint8_t *bssid, uint32_t bytes) {
    ClientTraffic *row = open(mac, bssid);
    if (row != nullptr) down[row - rows].reserve(bytes);
  }

  // The access point says what it got from the client.
  void uplinkAck(const uint8_t *mac, const uint8_t *bssid, const BlockAck &ack,
                 uint32_t elapsedMs) {
    ClientTraffic *row = open(mac, bssid);
    if (row == nullptr) return;
    up[row - rows].acknowledge(ack);
    mark(*row, elapsedMs);
  }

  // The client says what it got.
  void downlinkAck(const uint8_t *mac, const uint8_t *bssid, const BlockAck &ack, int8_t rssi) {
    ClientTraffic *row = open(mac, bssid);
    if (row == nullptr) return;
    down[row - rows].acknowledge(ack);
    heard(*row, rssi);
  }

  // Once the channel is done: what was decoded or what was acknowledged,
  // whichever is more. Not the sum, a frame can be in both. Clients that sent
  // no data are dropped.
  void settle() {
    size_t kept = 0;
    for (size_t i = 0; i < count; ++i) {
      ClientTraffic row = rows[i];
      uint32_t bytes = 0;
      uint32_t frames = 0;
      const bool answered = row.downFrames != 0 || down[i].packets != 0 || down[i].rtsBytes != 0;
      if (up[i].rts != 0 || answered) {
        up[i].total(kUnknownFrameBytes, bytes, frames);
        take(bytes, frames, row.upBytes, row.upFrames);
      }
      if (row.upFrames == 0) continue;
      if (row.rssi == kNotHeard) row.rssi = kFaintest;
      down[i].total(row.upBytes / row.upFrames, bytes, frames);
      take(bytes, frames, row.downBytes, row.downFrames);
      rows[kept++] = row;
    }
    count = kept;
  }

  // A client that keeps sending, on a channel nothing was expected on.
  bool anySending() const {
    for (size_t i = 0; i < count; ++i) {
      if (busySlots(rows[i]) >= 2) return true;
    }
    return false;
  }

 private:
  static constexpr int8_t kNotHeard = -128;
  // Only its access point's answers were heard.
  static constexpr int8_t kFaintest = -100;

  ClientTraffic *open(const uint8_t *mac, const uint8_t *bssid) {
    ClientTraffic *row = find(mac, bssid);
    if (row != nullptr || count >= N) return row;
    memset(&up[count], 0, sizeof(up[count]));
    memset(&down[count], 0, sizeof(down[count]));
    row = &rows[count++];
    memset(row, 0, sizeof(*row));
    memcpy(row->mac, mac, 6);
    memcpy(row->bssid, bssid, 6);
    row->rssi = kNotHeard;
    return row;
  }

  static void heard(ClientTraffic &row, int8_t rssi) {
    if (rssi > row.rssi) row.rssi = rssi;
  }

  static void mark(ClientTraffic &row, uint32_t elapsedMs) {
    const uint32_t slot = elapsedMs / kSlotMs;
    row.slots |= 1u << (slot > 31 ? 31 : slot);
  }

  static void take(uint32_t bytes, uint32_t frames, uint32_t &haveBytes, uint16_t &haveFrames) {
    if (frames == 0 || bytes <= haveBytes) return;
    haveBytes = bytes;
    haveFrames = frames > 0xFFFF ? 0xFFFF : static_cast<uint16_t>(frames);
  }
};

inline uint32_t uplinkBytesPerSecond(const ClientTraffic &c) {
  return c.listenMs == 0 ? 0 : static_cast<uint32_t>(static_cast<uint64_t>(c.upBytes) * 1000 / c.listenMs);
}

// The sweep's result: for each client the channel it was heard best on. A
// frame leaks onto neighbouring channels, so the same client can turn up on
// several; adding those up would count it twice and stretch its time.
template <size_t N>
struct ClientSweep {
  ClientTraffic rows[N];
  size_t count = 0;

  void fold(const ClientTraffic *pass, size_t passCount, uint8_t channel, uint16_t listenMs) {
    for (size_t i = 0; i < passCount; ++i) {
      ClientTraffic row = pass[i];
      row.channel = channel;
      row.listenMs = listenMs;
      put(row);
    }
  }

 private:
  void put(const ClientTraffic &row) {
    const uint32_t rate = uplinkBytesPerSecond(row);
    size_t weakest = 0;
    for (size_t i = 0; i < count; ++i) {
      if (memcmp(rows[i].mac, row.mac, 6) == 0 && memcmp(rows[i].bssid, row.bssid, 6) == 0) {
        if (rate > uplinkBytesPerSecond(rows[i])) rows[i] = row;
        return;
      }
      if (uplinkBytesPerSecond(rows[i]) < uplinkBytesPerSecond(rows[weakest])) weakest = i;
    }
    if (count < N) {
      rows[count++] = row;
    } else if (rate > uplinkBytesPerSecond(rows[weakest])) {
      rows[weakest] = row;
    }
  }

 public:
  // Busiest senders first, so that what a slow link cuts off is the rest.
  void sort() {
    for (size_t i = 1; i < count; ++i) {
      const ClientTraffic row = rows[i];
      const uint32_t rate = uplinkBytesPerSecond(row);
      size_t j = i;
      for (; j > 0 && uplinkBytesPerSecond(rows[j - 1]) < rate; --j) rows[j] = rows[j - 1];
      rows[j] = row;
    }
  }
};

// ---------------------------------------------------------------------------
// The streaming rule
// ---------------------------------------------------------------------------

// 64 kbit/s heard. A camera sends several times that, but the sensor does not
// hear every frame.
inline constexpr uint32_t kStreamMinBytesPerSecond = 8000;
// Media goes out in large frames. TCP acknowledgements of a download are about
// 100 bytes, and their download may be in frames the sensor cannot decode.
inline constexpr uint32_t kStreamMinFrameBytes = 200;
// Sends at least this many times what it receives: a call is symmetrical.
inline constexpr uint32_t kStreamUpOverDown = 2;
// And this many times the packets, in halves (1.5): a call has as many both
// ways whatever their size, a feed over TCP gets one answer for two packets.
inline constexpr uint32_t kStreamFrameHalvesOverDown = 3;
// Share of the 100 ms slots with uplink in them. A feed does not pause.
inline constexpr uint32_t kStreamBusyPercent = 60;
// Sweeps in a row it has to keep up, and how many are remembered.
inline constexpr uint8_t kStreamSweeps = 3;
inline constexpr uint8_t kStreamSweepsKept = 4;

inline bool looksLikeStream(const ClientTraffic &c) {
  if (c.upFrames == 0 || c.listenMs == 0) return false;
  return uplinkBytesPerSecond(c) >= kStreamMinBytesPerSecond &&
         c.upBytes >= kStreamMinFrameBytes * c.upFrames &&
         c.upBytes / kStreamUpOverDown >= c.downBytes &&
         2u * c.upFrames >= kStreamFrameHalvesOverDown * c.downFrames &&
         busySlots(c) * 100u >= kStreamBusyPercent * totalSlots(c.listenMs);
}

// Remembers across sweeps who keeps streaming. Each sweep that looks like a
// stream adds one, each that does not takes one off, so a single missed sweep
// changes nothing and a feed that stopped is dropped within two.
template <size_t N>
struct StreamWatch {
  struct Row {
    uint8_t mac[6];
    uint8_t score;
    bool seen;
    bool announced;
  };
  Row rows[N];
  size_t count = 0;

  // True when a client has just become a steady one. The sensor announces
  // that moment, not every sweep after it.
  bool note(const ClientTraffic *clients, size_t clientCount) {
    for (size_t i = 0; i < count; ++i) rows[i].seen = false;
    for (size_t i = 0; i < clientCount; ++i) {
      if (!looksLikeStream(clients[i])) continue;
      Row *row = find(clients[i].mac);
      if (row == nullptr) {
        if (count >= N) continue;
        row = &rows[count++];
        memcpy(row->mac, clients[i].mac, 6);
        row->score = 0;
        row->announced = false;
        row->seen = false;
      }
      // One device can be heard under two access points; it still counts once.
      if (row->seen) continue;
      row->seen = true;
      if (row->score < kStreamSweepsKept) row->score++;
    }
    bool fresh = false;
    size_t kept = 0;
    for (size_t i = 0; i < count; ++i) {
      Row row = rows[i];
      if (!row.seen) row.score--;
      if (row.score == 0) continue;
      if (row.score >= kStreamSweeps && !row.announced) {
        row.announced = true;
        fresh = true;
      }
      rows[kept++] = row;
    }
    count = kept;
    return fresh;
  }

  bool steady(const uint8_t *mac) {
    const Row *row = find(mac);
    return row != nullptr && row->score >= kStreamSweeps;
  }

 private:
  Row *find(const uint8_t *mac) {
    for (size_t i = 0; i < count; ++i) {
      if (memcmp(rows[i].mac, mac, 6) == 0) return &rows[i];
    }
    return nullptr;
  }
};

// ---------------------------------------------------------------------------
// The 0x25 record
// ---------------------------------------------------------------------------

inline constexpr size_t kClientTrafficLength = 32;

inline void encodeClientTraffic(uint8_t out[kClientTrafficLength], uint16_t scanId,
                                const ClientTraffic &c) {
  out[0] = kMsgClientTraffic;
  putU16(out + 1, scanId);
  memcpy(out + 3, c.mac, 6);
  memcpy(out + 9, c.bssid, 6);
  out[15] = c.channel;
  out[16] = static_cast<uint8_t>(c.rssi);
  putU16(out + 17, c.listenMs);
  putU32(out + 19, c.upBytes);
  putU16(out + 23, c.upFrames);
  putU32(out + 25, c.downBytes);
  putU16(out + 29, c.downFrames);
  out[31] = busySlots(c);
}
