// Host-side unit tests for the firmware's hardware-independent modules.
// Run with: pio test -e native

#include <unity.h>

#include "Bytes.h"
#include "Crc32.h"
#include "LanHelp.h"
#include "Ntfy.h"
#include "Owner.h"
#include "Protocol.h"
#include "Stream.h"
#include "Trap.h"

void setUp() {}
void tearDown() {}

// The known CRC-32 test vector from docs/protocol.md.
static void test_crc_known_vector() {
  const uint8_t sample[] = {'1', '2', '3', '4', '5', '6', '7', '8', '9'};
  TEST_ASSERT_EQUAL_HEX32(0xCBF43926u, crc32Update(0, sample, sizeof(sample)));
  TEST_ASSERT_TRUE(otaCrcSelfCheck());
}

// OTA feeds the image in chunks, continuing the CRC across writes. Splitting
// the vector must give the same result as one pass.
static void test_crc_incremental() {
  const uint8_t sample[] = {'1', '2', '3', '4', '5', '6', '7', '8', '9'};
  uint32_t crc = crc32Update(0, sample, 4);
  crc = crc32Update(crc, sample + 4, 5);
  TEST_ASSERT_EQUAL_HEX32(0xCBF43926u, crc);
}

static void test_bytes_little_endian() {
  uint8_t buf[4];

  putU16(buf, 0xBEEF);
  TEST_ASSERT_EQUAL_HEX8(0xEF, buf[0]);
  TEST_ASSERT_EQUAL_HEX8(0xBE, buf[1]);
  TEST_ASSERT_EQUAL_UINT16(0xBEEF, readU16(buf));

  putU32(buf, 0xDEADBEEFu);
  TEST_ASSERT_EQUAL_HEX8(0xEF, buf[0]);
  TEST_ASSERT_EQUAL_HEX8(0xAD, buf[2]);
  TEST_ASSERT_EQUAL_HEX8(0xDE, buf[3]);
  TEST_ASSERT_EQUAL_HEX32(0xDEADBEEFu, getU32(buf));
}

// A capture on a 5 GHz network must reach a 5 GHz board; a 2.4 GHz-only board
// keeps ignoring channels it cannot tune to.
static void test_raw_capture_channels() {
  TEST_ASSERT_TRUE(rawCaptureChannelAllowed(0, false));
  TEST_ASSERT_TRUE(rawCaptureChannelAllowed(6, false));
  TEST_ASSERT_TRUE(rawCaptureChannelAllowed(14, false));
  TEST_ASSERT_FALSE(rawCaptureChannelAllowed(36, false));
  TEST_ASSERT_TRUE(rawCaptureChannelAllowed(36, true));
  TEST_ASSERT_TRUE(rawCaptureChannelAllowed(149, true));
  TEST_ASSERT_TRUE(rawCaptureChannelAllowed(177, true));
  TEST_ASSERT_FALSE(rawCaptureChannelAllowed(20, true));
  TEST_ASSERT_FALSE(rawCaptureChannelAllowed(200, true));
}

// ---------------------------------------------------------------------------
// Per-client traffic and the streaming rule
// ---------------------------------------------------------------------------

static const uint8_t kCam[6] = {0x44, 0x47, 0xCC, 0x01, 0x02, 0x03};
static const uint8_t kPhone[6] = {0xF0, 0x18, 0x98, 0x0A, 0x0B, 0x0C};
static const uint8_t kAp[6] = {0x50, 0xC7, 0xBF, 0x1E, 0x00, 0xA0};

// The sweep stays bounded however many channels are in use.
static void test_dwell_budget() {
  TEST_ASSERT_EQUAL_UINT32(0, sniffExtraMs(0));
  TEST_ASSERT_EQUAL_UINT32(1000, sniffExtraMs(1));
  TEST_ASSERT_EQUAL_UINT32(1000, sniffExtraMs(4));
  TEST_ASSERT_EQUAL_UINT32(500, sniffExtraMs(8));
  for (size_t n = 1; n <= 40; ++n) {
    TEST_ASSERT_TRUE(sniffExtraMs(n) * n <= kSniffExtraBudgetMs);
  }
}

// 0x17 keeps meaning "bytes in a quarter of a second" however long the listen.
static void test_traffic_is_scaled_to_the_old_window() {
  TEST_ASSERT_EQUAL_UINT32(10000, scaleToWindow(10000, 250));
  TEST_ASSERT_EQUAL_UINT32(10000, scaleToWindow(50000, 1250));
  TEST_ASSERT_EQUAL_UINT32(1, scaleToWindow(1, 1250));  // something heard stays something
  TEST_ASSERT_EQUAL_UINT32(0, scaleToWindow(0, 1250));
  TEST_ASSERT_EQUAL_UINT32(0, scaleToWindow(500, 0));
  TEST_ASSERT_EQUAL_UINT32(858993459u, scaleToWindow(0xFFFFFFFFu, 1250));  // no overflow
}

static void test_client_counts_by_direction() {
  static ClientPass<2> pass;
  pass.count = 0;
  pass.downlink(kCam, kAp, 900);  // downlink alone opens nothing
  TEST_ASSERT_EQUAL_UINT32(0, pass.count);
  pass.uplink(kCam, kAp, 1400, -60, 10);
  pass.uplink(kCam, kAp, 1400, -55, 80);
  pass.uplink(kCam, kAp, 700, -58, 420);
  pass.downlink(kCam, kAp, 100);
  TEST_ASSERT_EQUAL_UINT32(1, pass.count);
  const ClientTraffic &c = pass.rows[0];
  TEST_ASSERT_EQUAL_UINT32(3500, c.upBytes);
  TEST_ASSERT_EQUAL_UINT16(3, c.upFrames);
  TEST_ASSERT_EQUAL_UINT32(100, c.downBytes);
  TEST_ASSERT_EQUAL_UINT16(1, c.downFrames);
  TEST_ASSERT_EQUAL_INT8(-55, c.rssi);
  TEST_ASSERT_EQUAL_UINT8(2, busySlots(c));
  // A full table drops newcomers and keeps counting the ones it has.
  const uint8_t other[6] = {1, 1, 1, 1, 1, 1}, third[6] = {2, 2, 2, 2, 2, 2};
  pass.uplink(other, kAp, 10, -70, 0);
  pass.uplink(third, kAp, 10, -70, 0);
  TEST_ASSERT_EQUAL_UINT32(2, pass.count);
  TEST_ASSERT_TRUE(pass.anySending());
}

static void test_null_frames_are_not_data() {
  TEST_ASSERT_TRUE(dataSubtypeCarriesData(0));    // Data
  TEST_ASSERT_FALSE(dataSubtypeCarriesData(4));   // Null
  TEST_ASSERT_TRUE(dataSubtypeCarriesData(8));    // QoS Data
  TEST_ASSERT_FALSE(dataSubtypeCarriesData(12));  // QoS Null
}

static ClientTraffic client(const uint8_t *mac, uint16_t listenMs, uint32_t up, uint16_t upFrames,
                            uint32_t down, uint8_t busy) {
  ClientTraffic c{};
  memcpy(c.mac, mac, 6);
  memcpy(c.bssid, kAp, 6);
  c.channel = 6;
  c.rssi = -50;
  c.listenMs = listenMs;
  c.upBytes = up;
  c.upFrames = upFrames;
  c.downBytes = down;
  c.downFrames = 1;
  c.slots = (1u << busy) - 1;
  return c;
}

// The channel it is heard best on wins; nothing is added up across channels.
static void test_sweep_keeps_the_best_channel() {
  static ClientSweep<2> sweep;
  sweep.count = 0;
  ClientTraffic leak = client(kCam, 0, 2000, 2, 0, 1);
  sweep.fold(&leak, 1, 5, 250);
  ClientTraffic home = client(kCam, 0, 120000, 100, 4000, 12);
  sweep.fold(&home, 1, 6, 1250);
  sweep.fold(&leak, 1, 7, 250);
  TEST_ASSERT_EQUAL_UINT32(1, sweep.count);
  TEST_ASSERT_EQUAL_UINT8(6, sweep.rows[0].channel);
  TEST_ASSERT_EQUAL_UINT16(1250, sweep.rows[0].listenMs);
  TEST_ASSERT_EQUAL_UINT32(120000, sweep.rows[0].upBytes);
  // A full sweep gives up its quietest row for a busier one.
  ClientTraffic quiet = client(kPhone, 0, 100, 1, 0, 1);
  const uint8_t loud[6] = {9, 9, 9, 9, 9, 9};
  ClientTraffic busy = client(loud, 0, 500000, 400, 0, 12);
  sweep.fold(&quiet, 1, 6, 1250);
  sweep.fold(&busy, 1, 6, 1250);
  sweep.sort();
  TEST_ASSERT_EQUAL_UINT32(2, sweep.count);
  TEST_ASSERT_EQUAL_MEMORY(loud, sweep.rows[0].mac, 6);
  TEST_ASSERT_EQUAL_MEMORY(kCam, sweep.rows[1].mac, 6);
}

static void test_streaming_rule() {
  // A camera at 1 Mbit/s with half its frames heard, TCP acks coming back.
  TEST_ASSERT_TRUE(looksLikeStream(client(kCam, 1250, 78000, 60, 4000, 13)));
  // A G.711 microphone: small frames, never pausing.
  TEST_ASSERT_TRUE(looksLikeStream(client(kCam, 1250, 15000, 60, 0, 13)));
  // Just under the bar.
  TEST_ASSERT_FALSE(looksLikeStream(client(kCam, 1250, 9900, 12, 0, 13)));
  // A download whose own frames are in a format the sensor cannot decode:
  // only its acknowledgements are heard.
  TEST_ASSERT_FALSE(looksLikeStream(client(kPhone, 1250, 100000, 1000, 0, 13)));
  // A video call goes both ways.
  TEST_ASSERT_FALSE(looksLikeStream(client(kPhone, 1250, 150000, 150, 140000, 13)));
  // One photo going up: a burst, then silence.
  TEST_ASSERT_FALSE(looksLikeStream(client(kPhone, 1250, 300000, 220, 2000, 4)));
  // As many packets down as up, whatever their size.
  ClientTraffic call = client(kPhone, 1250, 150000, 150, 60000, 13);
  call.downFrames = 150;
  TEST_ASSERT_FALSE(looksLikeStream(call));
  call.downFrames = 100;
  TEST_ASSERT_TRUE(looksLikeStream(call));
  TEST_ASSERT_FALSE(looksLikeStream(ClientTraffic{}));
}

// An RTS a PiCam sent for one packet, and for two: about 1200 and 2600 bytes.
static void test_rts_tells_the_size() {
  TEST_ASSERT_EQUAL_UINT32(1216, rtsPayloadBytes(292, 9));
  TEST_ASSERT_EQUAL_UINT32(2592, rtsPayloadBytes(464, 9));
  TEST_ASSERT_EQUAL_UINT32(736, rtsPayloadBytes(292, 11));  // 6 Mbit/s: slower answers
  TEST_ASSERT_EQUAL_UINT32(0, rtsPayloadBytes(292, 3));     // 802.11b
  TEST_ASSERT_EQUAL_UINT32(0, rtsPayloadBytes(140, 9));
  TEST_ASSERT_EQUAL_UINT32(0, rtsPayloadBytes(0x8001, 9));  // not a duration
}

static void blockAck(uint8_t out[56], uint8_t tid, uint16_t start, uint8_t received) {
  memset(out, 0, 56);
  out[0] = 0x94;
  out[16] = 0x05;  // compressed
  out[17] = static_cast<uint8_t>(tid << 4);
  out[18] = static_cast<uint8_t>(start << 4);
  out[19] = static_cast<uint8_t>(start >> 4);
  for (uint8_t i = 0; i < received; ++i) out[20 + i / 8] |= 1u << (i % 8);
}

static void test_block_ack_is_read() {
  uint8_t f[56];
  BlockAck ack{};
  blockAck(f, 5, 4090, 10);
  TEST_ASSERT_TRUE(parseBlockAck(f, 32, ack));
  TEST_ASSERT_EQUAL_UINT8(5, ack.tid);
  TEST_ASSERT_EQUAL_UINT16(3, ack.newest);  // past the end of the numbers
  blockAck(f, 0, 100, 200);
  TEST_ASSERT_TRUE(parseBlockAck(f, 56, ack));
  TEST_ASSERT_EQUAL_UINT16(299, ack.newest);
  blockAck(f, 0, 100, 0);
  TEST_ASSERT_FALSE(parseBlockAck(f, 32, ack));  // nothing arrived
  blockAck(f, 0, 100, 1);
  TEST_ASSERT_FALSE(parseBlockAck(f, 28, ack));
  f[16] = 0x17;  // for several stations at once
  TEST_ASSERT_FALSE(parseBlockAck(f, 32, ack));
}

static void test_packets_are_counted_by_their_numbers() {
  AckCount c{};
  c.acknowledge({0, 4000});
  TEST_ASSERT_EQUAL_UINT32(0, c.packets);  // where it started
  c.acknowledge({0, 4010});
  c.acknowledge({0, 4010});  // repeated
  c.acknowledge({0, 4005});  // an old one
  TEST_ASSERT_EQUAL_UINT32(10, c.packets);
  c.acknowledge({0, 4});     // round the corner, with acknowledgements missed
  TEST_ASSERT_EQUAL_UINT32(100, c.packets);
  c.acknowledge({6, 900});   // another stream has its own numbers
  c.acknowledge({6, 901});
  TEST_ASSERT_EQUAL_UINT32(101, c.packets);
  c.acknowledge({0, 2000});  // too far to be true
  c.acknowledge({0, 2001});
  TEST_ASSERT_EQUAL_UINT32(102, c.packets);
}

// One second of a client whose data frames are not heard: `up` and `down`
// packets, acknowledged ten times; an RTS of `upUs` or `downUs` before each.
static ClientTraffic unheard(uint16_t up, uint16_t upUs, uint16_t down, uint16_t downUs) {
  static ClientPass<4> pass;
  pass.count = 0;
  const auto newest = [](uint16_t n, int i) { return static_cast<uint16_t>(n * i / 10); };
  for (int i = 0; i <= 10; ++i) {
    const uint32_t at = i * 99;
    if (up) pass.uplinkAck(kCam, kAp, {0, newest(up, i)}, at);
    if (down) pass.downlinkAck(kCam, kAp, {0, newest(down, i)}, -50);
    if (i == 0) continue;
    if (upUs) pass.uplinkRts(kCam, kAp, rtsPayloadBytes(upUs, 9), -50, at);
    if (downUs) pass.downlinkRts(kCam, kAp, rtsPayloadBytes(downUs, 9));
  }
  pass.settle();
  if (pass.count == 0) return ClientTraffic{};
  pass.rows[0].listenMs = 1000;
  return pass.rows[0];
}

static void test_streaming_rule_without_data_frames() {
  // A PiCam: 231 packets of 1427 bytes, 63 answers of 60.
  const ClientTraffic cam = unheard(231, 4260, 63, 210);
  TEST_ASSERT_EQUAL_UINT16(231, cam.upFrames);
  TEST_ASSERT_UINT32_WITHIN(33000, 329653, cam.upBytes);
  TEST_ASSERT_EQUAL_UINT16(63, cam.downFrames);
  TEST_ASSERT_TRUE(looksLikeStream(cam));
  // The same without RTS, and with the access point out of earshot.
  TEST_ASSERT_TRUE(looksLikeStream(unheard(231, 0, 63, 0)));
  TEST_ASSERT_TRUE(looksLikeStream(unheard(0, 4260, 0, 0)));
  // Of unknown size it takes 40 a second. A phone in use: 33, few coming back.
  TEST_ASSERT_TRUE(looksLikeStream(unheard(40, 0, 10, 0)));
  TEST_ASSERT_FALSE(looksLikeStream(unheard(33, 0, 10, 0)));
  // Neither the size nor the other direction is known: it may be a phone that
  // watches a video, and nothing can be said.
  TEST_ASSERT_EQUAL_UINT16(0, unheard(110, 0, 0, 0).upFrames);
  TEST_ASSERT_FALSE(looksLikeStream(unheard(110, 0, 0, 0)));
  // A download: 400 packets down, 200 acknowledgements up.
  TEST_ASSERT_FALSE(looksLikeStream(unheard(200, 400, 400, 6500)));
  TEST_ASSERT_FALSE(looksLikeStream(unheard(200, 0, 400, 0)));
  TEST_ASSERT_FALSE(looksLikeStream(unheard(0, 400, 400, 0)));
  // A video call, also when the access point sends twice as fast, on two
  // antennas, and its packets look half the size.
  TEST_ASSERT_FALSE(looksLikeStream(unheard(150, 2400, 150, 2400)));
  TEST_ASSERT_FALSE(looksLikeStream(unheard(150, 2400, 150, 1200)));
  TEST_ASSERT_FALSE(looksLikeStream(unheard(150, 2400, 150, 0)));
  TEST_ASSERT_FALSE(looksLikeStream(unheard(150, 0, 150, 0)));
}

static void test_settling_a_channel() {
  static ClientPass<4> pass;
  pass.count = 0;
  // Only receives: no record.
  pass.downlinkAck(kPhone, kAp, {0, 1}, -40);
  pass.downlinkAck(kPhone, kAp, {0, 90}, -40);
  // Decoded frames and acknowledged ones are not added up.
  pass.uplink(kCam, kAp, 1400, -60, 0);
  pass.uplink(kCam, kAp, 1400, -60, 100);
  pass.uplinkAck(kCam, kAp, {0, 10}, 200);
  pass.uplinkAck(kCam, kAp, {0, 11}, 300);
  pass.settle();
  TEST_ASSERT_EQUAL_UINT32(1, pass.count);
  TEST_ASSERT_EQUAL_MEMORY(kCam, pass.rows[0].mac, 6);
  TEST_ASSERT_EQUAL_UINT32(2800, pass.rows[0].upBytes);
  TEST_ASSERT_EQUAL_UINT16(2, pass.rows[0].upFrames);
  TEST_ASSERT_EQUAL_UINT8(4, busySlots(pass.rows[0]));
  TEST_ASSERT_EQUAL_INT8(-60, pass.rows[0].rssi);
}

static void test_stream_is_announced_once_it_keeps_up() {
  static StreamWatch<4> watch;
  watch.count = 0;
  ClientTraffic cam = client(kCam, 1250, 78000, 60, 4000, 13);
  TEST_ASSERT_FALSE(watch.note(&cam, 1));
  TEST_ASSERT_FALSE(watch.note(&cam, 1));
  TEST_ASSERT_TRUE(watch.note(&cam, 1));
  TEST_ASSERT_FALSE(watch.note(&cam, 1));  // said already
  TEST_ASSERT_FALSE(watch.note(nullptr, 0));
  TEST_ASSERT_TRUE(watch.steady(kCam));  // one missed sweep changes nothing
  TEST_ASSERT_FALSE(watch.note(nullptr, 0));
  TEST_ASSERT_FALSE(watch.steady(kCam));
  TEST_ASSERT_FALSE(watch.note(nullptr, 0));
  TEST_ASSERT_FALSE(watch.note(nullptr, 0));
  TEST_ASSERT_EQUAL_UINT32(0, watch.count);
  // Gone and back: announced again.
  watch.note(&cam, 1);
  watch.note(&cam, 1);
  TEST_ASSERT_TRUE(watch.note(&cam, 1));
}

static void test_stream_under_two_access_points_counts_once() {
  static StreamWatch<4> watch;
  watch.count = 0;
  ClientTraffic both[2] = {client(kCam, 1250, 78000, 60, 4000, 13), client(kCam, 1250, 78000, 60, 4000, 13)};
  both[1].bssid[5] = 0xA1;
  TEST_ASSERT_FALSE(watch.note(both, 2));
  TEST_ASSERT_FALSE(watch.note(both, 2));
  TEST_ASSERT_TRUE(watch.note(both, 2));
}

// The bytes SensorProtocol tests expect on both phones.
static void test_client_traffic_layout() {
  ClientTraffic c = client(kCam, 1250, 78000, 60, 4000, 13);
  c.downFrames = 40;
  uint8_t out[kClientTrafficLength];
  encodeClientTraffic(out, 0x0201, c);
  const uint8_t want[kClientTrafficLength] = {
      0x25, 0x01, 0x02,                          // type, scan id
      0x44, 0x47, 0xCC, 0x01, 0x02, 0x03,        // client
      0x50, 0xC7, 0xBF, 0x1E, 0x00, 0xA0,        // BSSID
      0x06, 0xCE,                                // channel, -50 dBm
      0xE2, 0x04,                                // 1250 ms
      0xB0, 0x30, 0x01, 0x00, 0x3C, 0x00,        // 78000 bytes, 60 frames up
      0xA0, 0x0F, 0x00, 0x00, 0x28, 0x00,        // 4000 bytes, 40 frames down
      0x0D,                                      // busy slots
  };
  TEST_ASSERT_EQUAL_HEX8_ARRAY(want, out, kClientTrafficLength);
}

// ---------------------------------------------------------------------------
// Hardware addresses and Wake-on-LAN for the phone
// ---------------------------------------------------------------------------

static void test_find_macs_request() {
  const uint8_t bytes[] = {0x10, 7, 4, 'H', 'o', 'm', 'e', 2, 192, 168, 1, 10, 192, 168, 1, 70};
  LanRequest request;
  TEST_ASSERT_TRUE(parseLanRequest(bytes, sizeof(bytes), request));
  TEST_ASSERT_EQUAL_UINT8(7, request.id);
  TEST_ASSERT_EQUAL_STRING("Home", request.ssid);
  TEST_ASSERT_EQUAL_UINT8(2, request.count);
  TEST_ASSERT_EQUAL_HEX8_ARRAY(bytes + 12, request.ips[1], 4);
  // Every shorter write is refused whole.
  for (size_t n = 0; n < sizeof(bytes); ++n) {
    TEST_ASSERT_FALSE(parseLanRequest(bytes, n, request));
  }
  uint8_t many[4 + 33 * 4] = {0x10, 1, 0, 33};
  TEST_ASSERT_FALSE(parseLanRequest(many, sizeof(many), request));
  many[3] = 0;
  TEST_ASSERT_FALSE(parseLanRequest(many, sizeof(many), request));
}

static void test_wake_request() {
  uint8_t bytes[] = {0x11, 9, 0, 0x8C, 0xEC, 0x4B, 0x21, 0x32, 0x43, 192, 168, 1, 70};
  LanRequest request;
  TEST_ASSERT_TRUE(parseLanRequest(bytes, sizeof(bytes), request));
  TEST_ASSERT_EQUAL_STRING("", request.ssid);
  TEST_ASSERT_EQUAL_HEX8_ARRAY(bytes + 3, request.mac, 6);
  TEST_ASSERT_EQUAL_HEX8_ARRAY(bytes + 9, request.last, 4);
  TEST_ASSERT_FALSE(parseLanRequest(bytes, sizeof(bytes) - 1, request));
  bytes[3] = 0xFF;  // a group address wakes nobody
  TEST_ASSERT_FALSE(parseLanRequest(bytes, sizeof(bytes), request));
  bytes[3] = 0x8C;
  bytes[2] = 33;  // an SSID is at most 32 bytes
  TEST_ASSERT_FALSE(parseLanRequest(bytes, sizeof(bytes), request));
}

static void test_subnet_arithmetic() {
  const uint8_t mask[4] = {255, 255, 254, 0};
  TEST_ASSERT_EQUAL_UINT8(23, prefixOf(mask));
  const LanPlace place = {{192, 168, 4, 20}, 23, {192, 168, 4, 1}};
  const uint8_t inside[4] = {192, 168, 5, 200};
  const uint8_t outside[4] = {192, 168, 6, 1};
  TEST_ASSERT_TRUE(inSubnet(inside, place));
  TEST_ASSERT_FALSE(inSubnet(outside, place));
  uint8_t all[4];
  broadcastOf(place, all);
  const uint8_t want[4] = {192, 168, 5, 255};
  TEST_ASSERT_EQUAL_HEX8_ARRAY(want, all, 4);
}

static void test_wake_packet() {
  const uint8_t mac[6] = {0x8C, 0xEC, 0x4B, 0x21, 0x32, 0x43};
  uint8_t packet[kWakePacketSize];
  wakePacket(mac, packet);
  for (int i = 0; i < 6; ++i) {
    TEST_ASSERT_EQUAL_HEX8(0xFF, packet[i]);
  }
  TEST_ASSERT_EQUAL_HEX8_ARRAY(mac, packet + 6, 6);
  TEST_ASSERT_EQUAL_HEX8_ARRAY(mac, packet + 96, 6);
}

// The bytes SensorProtocol tests expect on both phones.
static void test_macs_answer_layout() {
  const LanPlace place = {{192, 168, 1, 77}, 24, {192, 168, 1, 1}};
  const LanFound found[2] = {{{192, 168, 1, 10}, {0x3C, 0x22, 0xFB, 0x11, 0x22, 0x33}},
                             {{192, 168, 1, 70}, {0x8C, 0xEC, 0x4B, 0x21, 0x32, 0x43}}};
  uint8_t out[kMacsHead + 2 * kMacsRow];
  const uint8_t want[] = {
      0x27, 0x07, 0x00,                          // type, request, status
      0xC0, 0xA8, 0x01, 0x4D, 0x18,              // the sensor's address, /24
      0xC0, 0xA8, 0x01, 0x01,                    // router
      0x00, 0x01, 0x02,                          // part 0 of 1, two pairs
      0xC0, 0xA8, 0x01, 0x0A, 0x3C, 0x22, 0xFB, 0x11, 0x22, 0x33,
      0xC0, 0xA8, 0x01, 0x46, 0x8C, 0xEC, 0x4B, 0x21, 0x32, 0x43,
  };
  TEST_ASSERT_EQUAL_size_t(sizeof(want), putMacsPart(out, 7, kLanOk, place, found, 2, 0, 2));
  TEST_ASSERT_EQUAL_HEX8_ARRAY(want, out, sizeof(want));
  // One pair a part: the second part carries the second pair.
  TEST_ASSERT_EQUAL_size_t(kMacsHead + kMacsRow, putMacsPart(out, 7, kLanOk, place, found, 2, 1, 1));
  TEST_ASSERT_EQUAL_UINT8(1, out[12]);
  TEST_ASSERT_EQUAL_UINT8(2, out[13]);
  TEST_ASSERT_EQUAL_UINT8(70, out[18]);
  // Nothing found is still one part.
  TEST_ASSERT_EQUAL_size_t(kMacsHead, putMacsPart(out, 7, kLanNotJoined, LanPlace{}, nullptr, 0, 0, 1));
  TEST_ASSERT_EQUAL_UINT8(1, out[13]);
  TEST_ASSERT_EQUAL_size_t(16, macsPerPart(182));
  TEST_ASSERT_EQUAL_size_t(1, macsPerPart(20));
  TEST_ASSERT_EQUAL_size_t(32, macsPerPart(514));
}

// ---------------------------------------------------------------------------
// The trap
// ---------------------------------------------------------------------------

struct Talked {
  std::string sent;
  TrapNotes notes;
  bool closed = false;
};

// Plays a guest's side piece by piece, as it would come from the network.
static Talked talk(TrapKind kind, std::initializer_list<std::string> pieces, uint8_t mask = kMaskCamera) {
  TrapTalk side(kind, mask, "srv");
  Talked result;
  result.sent = side.greeting();
  for (const std::string &piece : pieces) {
    result.closed = side.receive(reinterpret_cast<const uint8_t *>(piece.data()), piece.size(), result.sent, result.notes);
    if (result.closed) {
      break;
    }
  }
  return result;
}

static bool has(const std::string &text, const char *part) { return text.find(part) != std::string::npos; }

static void test_trap_ssh_names_the_client() {
  const Talked t = talk(TrapKind::Ssh, {"SSH-2.0-Open", "SSH_9.8\r\n"});
  TEST_ASSERT_TRUE(has(t.sent, "SSH-2.0-OpenSSH"));
  TEST_ASSERT_EQUAL_STRING("SSH-2.0-OpenSSH_9.8", t.notes.client.c_str());
  TEST_ASSERT_EQUAL_UINT8(kGuestTalk, t.notes.level);
  TEST_ASSERT_TRUE(t.closed);
}

static void test_trap_telnet_login_in_pieces() {
  const Talked t = talk(TrapKind::Telnet, {"\xFF\xFD\x01ro", "ot\r\n", "secret-1\r\n"});
  TEST_ASSERT_TRUE(has(t.sent, "srv login: "));
  TEST_ASSERT_TRUE(has(t.sent, "Login incorrect"));
  TEST_ASSERT_EQUAL_UINT8(kGuestLogin, t.notes.level);
  TEST_ASSERT_EQUAL_STRING("root", t.notes.user.c_str());
  TEST_ASSERT_TRUE(t.notes.password);
  TEST_ASSERT_EQUAL_size_t(1, t.notes.tries.size());
  TEST_ASSERT_EQUAL_STRING("root\tsecret-1", t.notes.tries[0].c_str());
  TEST_ASSERT_FALSE(t.closed);
  const Talked bot = talk(TrapKind::Telnet, {"root\na\nadmin\nb\nroot\nc\nguest\nd\n"});
  TEST_ASSERT_EQUAL_STRING("root, admin", bot.notes.user.c_str());
  TEST_ASSERT_EQUAL_UINT16(3, bot.notes.logins);
  TEST_ASSERT_TRUE(bot.closed);
}

static void test_trap_ftp_login() {
  const Talked t = talk(TrapKind::Ftp, {"USER admin\r\n", "PASS secret-1\r\n", "SYST\r\n"});
  TEST_ASSERT_TRUE(has(t.sent, "530 Login incorrect"));
  TEST_ASSERT_EQUAL_STRING("admin", t.notes.user.c_str());
  TEST_ASSERT_EQUAL_STRING("SYST", t.notes.request.c_str());
  // Control characters of a terminal do not reach the journal.
  TEST_ASSERT_EQUAL_STRING("a[31m<b>", talk(TrapKind::Ftp, {"USER a\x1b[31m<b>\r\nPASS x\r\n"}).notes.user.c_str());
}

static void test_trap_http() {
  const Talked page = talk(TrapKind::Http, {"GET /admin?token=secret-1 HTTP/1.1\r\nUser-Agent: curl/8\r\n\r\n"});
  TEST_ASSERT_TRUE(has(page.sent, "HTTP/1.1 200 OK"));
  TEST_ASSERT_EQUAL_STRING("GET /admin", page.notes.request.c_str());
  TEST_ASSERT_EQUAL_STRING("curl/8", page.notes.client.c_str());
  TEST_ASSERT_EQUAL_UINT8(kGuestTalk, page.notes.level);
  TEST_ASSERT_TRUE(page.closed);
  const size_t body = page.sent.find("\r\n\r\n") + 4;
  TEST_ASSERT_TRUE(has(page.sent, ("Content-Length: " + std::to_string(page.sent.size() - body)).c_str()));

  const Talked form = talk(TrapKind::Http, {"POST /login HTTP/1.1\r\nContent-Length: 26\r\n\r\nuser=ad%6D", "in&pass=secret-1"});
  TEST_ASSERT_TRUE(has(form.sent, "Invalid user name"));
  TEST_ASSERT_EQUAL_STRING("admin", form.notes.user.c_str());
  TEST_ASSERT_TRUE(form.notes.password);

  const Talked basic = talk(TrapKind::Http, {"GET / HTTP/1.1\r\nAuthorization: Basic YWRtaW46c2VjcmV0LTE=\r\n\r\n"});
  TEST_ASSERT_EQUAL_STRING("admin", basic.notes.user.c_str());
  TEST_ASSERT_EQUAL_UINT8(kGuestLogin, basic.notes.level);

  TEST_ASSERT_EQUAL_STRING("TLS", talk(TrapKind::Http, {std::string("\x16\x03\x01\x02", 4)}).notes.request.c_str());
  TEST_ASSERT_TRUE(talk(TrapKind::Http, {"GET / HTTP/1.1\r\nX: " + std::string(5000, 'a')}).closed);
  // The storage's name is text, not markup.
  TrapTalk nas(TrapKind::Http, kMaskNas, "<b>&");
  std::string out;
  TrapNotes notes;
  const std::string get = "GET / HTTP/1.0\r\n\r\n";
  nas.receive(reinterpret_cast<const uint8_t *>(get.data()), get.size(), out, notes);
  TEST_ASSERT_TRUE(has(out, "&lt;b>&amp;"));
}

static void test_trap_rtsp() {
  const Talked t = talk(TrapKind::Rtsp, {"DESCRIBE rtsp://cam/live RTSP/1.0\r\nCSeq: 2\r\n\r\n",
                                         "DESCRIBE rtsp://cam/live RTSP/1.0\r\nCSeq: 3\r\nAuthorization: Basic Og==\r\n\r\n"});
  TEST_ASSERT_TRUE(has(t.sent, "401 Unauthorized\r\nCSeq: 2"));
  TEST_ASSERT_EQUAL_STRING("DESCRIBE rtsp://cam/live", t.notes.request.c_str());
  // As VLC does: a login without a name.
  TEST_ASSERT_EQUAL_UINT8(kGuestLogin, t.notes.level);
  TEST_ASSERT_EQUAL_STRING("", t.notes.user.c_str());
  TEST_ASSERT_FALSE(t.notes.password);
  TEST_ASSERT_FALSE(t.closed);
}

static void test_trap_binary_services() {
  std::string smb("\0\0\0\x40\xFFSMBr\0\0\0", 12);
  TEST_ASSERT_EQUAL_STRING("SMB1", talk(TrapKind::Smb, {smb}).notes.request.c_str());
  TEST_ASSERT_EQUAL_STRING("SMB2", talk(TrapKind::Smb, {smb + "SMB 2.???"}).notes.request.c_str());
  TEST_ASSERT_EQUAL_STRING("SMB2", talk(TrapKind::Smb, {std::string("\0\0\0\x40\xFESMB", 8)}).notes.request.c_str());
  TEST_ASSERT_EQUAL_STRING("RFB 003.008", talk(TrapKind::Vnc, {"RFB 003.008\n"}).notes.client.c_str());

  const std::string hello = TrapTalk(TrapKind::Mysql, kMaskLinux, "srv").greeting();
  TEST_ASSERT_EQUAL_UINT8(hello.size() - 4, static_cast<uint8_t>(hello[0]));
  TEST_ASSERT_EQUAL_UINT8(10, hello[4]);
  // Thread id, eight bytes of salt and the zero after the version string.
  TEST_ASSERT_EQUAL_UINT8(0x1C, hello[4 + 24 + 1]);
  std::string login(36, '\x01');
  login += std::string("root\0\x14", 6) + std::string(20, 'x');
  const Talked sql = talk(TrapKind::Mysql, {login});
  TEST_ASSERT_EQUAL_STRING("root", sql.notes.user.c_str());
  TEST_ASSERT_TRUE(sql.notes.password);
  TEST_ASSERT_TRUE(sql.notes.tries.empty());  // a digest is not a password
}

static void test_trap_settings() {
  TrapConfig config;
  const uint8_t trap[] = {kCmdSetRole, kRoleTrap, kMaskNas, 3, 'N', 'A', 'S', 4, 'h', 'o', 'm', 'e', 8, 's', 'e', 'c', 'r', 'e', 't', '-', '1'};
  for (size_t cut = 2; cut < sizeof(trap); ++cut) {
    TEST_ASSERT_FALSE(parseTrapConfig(trap, cut, config));
  }
  TEST_ASSERT_EQUAL_UINT8(kRoleScanner, config.role);
  TEST_ASSERT_TRUE(parseTrapConfig(trap, sizeof(trap), config));
  TEST_ASSERT_EQUAL_UINT8(kRoleTrap, config.role);
  TEST_ASSERT_EQUAL_STRING("NAS", config.name);
  TEST_ASSERT_EQUAL_STRING("home", config.ssid);
  TEST_ASSERT_EQUAL_STRING("secret-1", config.pass);
  // Another mask on the same network: no need to send the password again.
  const uint8_t again[] = {kCmdSetRole, kRoleTrap, kMaskCamera, 0, 0, 0};
  TEST_ASSERT_TRUE(parseTrapConfig(again, sizeof(again), config));
  TEST_ASSERT_EQUAL_STRING("IPCamera-02", config.name);
  TEST_ASSERT_EQUAL_STRING("home", config.ssid);
  TEST_ASSERT_EQUAL_STRING("secret-1", config.pass);
  const uint8_t scanner[] = {kCmdSetRole, kRoleScanner};
  TEST_ASSERT_TRUE(parseTrapConfig(scanner, sizeof(scanner), config));
  TEST_ASSERT_EQUAL_UINT8(kRoleScanner, config.role);
  TEST_ASSERT_EQUAL_STRING("home", config.ssid);
  TrapConfig empty;
  TEST_ASSERT_FALSE(parseTrapConfig(again, sizeof(again), empty));
  TEST_ASSERT_EQUAL_STRING("NAS-Backup-2", trapHost("NAS Backup (2)").c_str());
  TEST_ASSERT_EQUAL_STRING("device", trapHost("\xD0\x94").c_str());
}

static const uint8_t kGuestIp[4] = {192, 168, 1, 50};
static const uint8_t kGuestMac[6] = {0x3C, 0x22, 0xFB, 0x11, 0x22, 0x33};

static void test_guests_are_joined_and_scans_seen() {
  TrapJournal journal(100);
  const uint32_t a = journal.knock(kGuestIp, kGuestMac, 80, TrapKind::Http, 10, 10000);
  TEST_ASSERT_EQUAL_UINT32(100, a);
  TEST_ASSERT_EQUAL_INT(kGuestTouch, journal.takeLoudest());
  TEST_ASSERT_EQUAL_INT(-1, journal.takeLoudest());
  // The same port within a minute is the same record, and no news for the LED.
  TEST_ASSERT_EQUAL_UINT32(a, journal.knock(kGuestIp, nullptr, 80, TrapKind::Http, 40, 40000));
  TEST_ASSERT_EQUAL_UINT16(2, journal.visits()[0].hits);
  TEST_ASSERT_EQUAL_INT(-1, journal.takeLoudest());
  TEST_ASSERT_EQUAL_UINT32(101, journal.knock(kGuestIp, kGuestMac, 80, TrapKind::Http, 101, 101000));
  journal.knock(kGuestIp, kGuestMac, 23, TrapKind::Telnet, 102, 102000);
  TEST_ASSERT_EQUAL_INT(kGuestTouch, journal.takeLoudest());
  journal.knock(kGuestIp, kGuestMac, 554, TrapKind::Rtsp, 103, 103000);
  TEST_ASSERT_EQUAL_INT(kGuestScan, journal.takeLoudest());
  // Two guests at three ports are not a scan.
  TrapJournal calm;
  const uint8_t other[4] = {192, 168, 1, 51};
  calm.knock(kGuestIp, nullptr, 23, TrapKind::Telnet, 1, 1000);
  calm.knock(kGuestIp, nullptr, 80, TrapKind::Http, 1, 1000);
  calm.knock(other, nullptr, 554, TrapKind::Rtsp, 1, 1000);
  TEST_ASSERT_EQUAL_INT(kGuestTouch, calm.takeLoudest());
}

static void test_guests_are_sent_until_confirmed() {
  TrapJournal journal;
  const uint32_t seq = journal.knock(kGuestIp, kGuestMac, 80, TrapKind::Http, 10, 10000);
  TEST_ASSERT_NULL(journal.due(10500));
  const TrapVisit *due = journal.due(11000);
  TEST_ASSERT_NOT_NULL(due);
  const uint8_t rev = due->rev;
  journal.sent(seq, 11000);
  TEST_ASSERT_NULL(journal.due(12000));
  TEST_ASSERT_NOT_NULL(journal.due(16000));  // no answer: again
  // News that came after the message is not lost with the old confirmation.
  TrapNotes notes;
  notes.level = kGuestLogin;
  notes.user = "admin";
  notes.logins = 1;
  journal.note(seq, notes, 12, 12000);
  journal.ack(seq, rev);
  TEST_ASSERT_EQUAL_size_t(1, journal.waiting());
  TEST_ASSERT_NOT_NULL(journal.due(13000));
  journal.sent(seq, 13000);
  journal.ack(seq, journal.visits()[0].rev);
  TEST_ASSERT_EQUAL_size_t(0, journal.waiting());
  TEST_ASSERT_NULL(journal.due(60000));
  // A guest who never stops does not put the message off for ever.
  for (uint32_t ms = 20000; ms < 21000; ms += 100) {
    journal.knock(kGuestIp, kGuestMac, 80, TrapKind::Http, ms / 1000, ms);
  }
  TEST_ASSERT_NOT_NULL(journal.due(21000));
  journal.sent(seq, 21000);
  journal.ack(seq, journal.visits()[0].rev);
  // A phone that has just connected is told again: it may be another one.
  journal.offerAll();
  TEST_ASSERT_NOT_NULL(journal.due(60001));
}

static void test_flood_does_not_push_out_a_login() {
  TrapJournal journal;
  TrapNotes login;
  login.level = kGuestLogin;
  login.logins = 1;
  journal.note(journal.knock(kGuestIp, nullptr, 23, TrapKind::Telnet, 1, 1000), login, 1, 1000);
  for (uint32_t i = 0; i < 200; ++i) {
    const uint8_t ip[4] = {10, 0, static_cast<uint8_t>(i), 1};
    journal.knock(ip, nullptr, 80, TrapKind::Http, 2 + i * 20, 2000 + i * 20000);
  }
  TEST_ASSERT_EQUAL_size_t(TrapJournal::kMax, journal.visits().size());
  TEST_ASSERT_EQUAL_UINT8(kGuestLogin, journal.visits()[0].level);
  TEST_ASSERT_EQUAL_UINT16(201 - TrapJournal::kMax, journal.dropped());
}

static void test_guest_layout() {
  TrapVisit v;
  v.seq = 0x01020304;
  v.rev = 5;
  memcpy(v.ip, kGuestIp, 4);
  memcpy(v.mac, kGuestMac, 6);
  v.port = 8080;
  v.kind = static_cast<uint8_t>(TrapKind::Http);
  v.level = kGuestLogin;
  v.password = true;
  v.hits = 2;
  v.logins = 1;
  v.user = "admin";
  v.request = "GET /";
  v.client = "curl/8";
  v.tries = {"admin\tsecret-1"};
  uint8_t out[kGuestMax];
  const uint8_t want[] = {0x29, 0x04, 0x03, 0x02, 0x01, 0x05, 0x3C, 0x00, 0x00, 0x00, 0x0A, 0x00, 0x00, 0x00,
                          0xC0, 0xA8, 0x01, 0x32, 0x3C, 0x22, 0xFB, 0x11, 0x22, 0x33, 0x90, 0x1F, 0x03, 0x03,
                          0x01, 0x02, 0x00, 0x01, 0x00, 0x05, 'a',  'd',  'm',  'i',  'n',  0x05, 'G',  'E',
                          'T',  ' ',  '/',  0x06, 'c',  'u',  'r',  'l',  '/',  '8',  0x0E,
                          'a',  'd',  'm',  'i',  'n',  0x09, 's',  'e',  'c',  'r',  'e',  't',  '-',  '1'};
  TEST_ASSERT_EQUAL_size_t(sizeof(want), putGuest(out, sizeof(out), v, 60, 10));
  TEST_ASSERT_EQUAL_HEX8_ARRAY(want, out, sizeof(want));
  // On a short link the last text is cut, and the message still reads. A password is never cut.
  uint8_t tries = 9;
  TEST_ASSERT_EQUAL_size_t(51, putGuest(out, 51, v, 60, 10, &tries));
  TEST_ASSERT_EQUAL_UINT8(0, tries);
  TrapVisit back;
  TEST_ASSERT_TRUE(readGuest(out, 51, back));
  TEST_ASSERT_EQUAL_STRING("curl", back.client.c_str());
  TEST_ASSERT_TRUE(back.tries.empty());
  TEST_ASSERT_EQUAL_size_t(58, putGuest(out, 58, v, 60, 10, &tries));
  TEST_ASSERT_EQUAL_UINT8(1, tries);
  TEST_ASSERT_TRUE(readGuest(out, 58, back));
  TEST_ASSERT_EQUAL_STRING("GE", back.request.c_str());
  TEST_ASSERT_EQUAL_STRING("admin\tsecret-1", back.tries[0].c_str());
  putGuest(out, 51, v, 60, 10);
  TEST_ASSERT_FALSE(readGuest(out, 50, back));
}

static void test_passwords_leave_with_the_confirmation() {
  TEST_ASSERT_EQUAL_STRING("p w\xD0\x94", trapSecret("p\t w\xD0\x94\n").c_str());
  TEST_ASSERT_EQUAL_size_t(63, trapSecret(std::string(63, 'x') + "\xD0\x94").size());
  TEST_ASSERT_EQUAL_size_t(64, trapSecret(std::string(80, 'x')).size());
  // Everything a form allows.
  const std::string body = "user=admin&pass=a%26b+%D0%94";
  const Talked form = talk(TrapKind::Http, {"POST /login HTTP/1.1\r\nContent-Length: " + std::to_string(body.size()) + "\r\n\r\n" + body});
  TEST_ASSERT_EQUAL_STRING("admin\ta&b \xD0\x94", form.notes.tries[0].c_str());

  TrapJournal journal;
  const uint32_t seq = journal.knock(kGuestIp, kGuestMac, 23, TrapKind::Telnet, 1, 1000);
  TrapNotes notes;
  notes.level = kGuestLogin;
  for (int i = 0; i < 20; ++i) {
    notes.tries = {"root\t" + std::string(60, static_cast<char>('a' + i))};
    journal.note(seq, notes, 1, 1000);
    journal.note(seq, notes, 1, 1000);
  }
  TEST_ASSERT_EQUAL_size_t(kTrapTriesKept, journal.visits()[0].tries.size());
  // What an iPhone's link holds; they come in parts, each once.
  std::vector<std::string> got;
  uint32_t ms = 2000;
  while (const TrapVisit *due = journal.due(ms)) {
    uint8_t out[kGuestMax];
    uint8_t tries = 0;
    const size_t n = putGuest(out, 182, *due, 0, 0, &tries);
    TrapVisit read;
    TEST_ASSERT_TRUE(readGuest(out, n, read));
    TEST_ASSERT_EQUAL_size_t(tries, read.tries.size());
    got.insert(got.end(), read.tries.begin(), read.tries.end());
    const uint8_t rev = due->rev;
    journal.sent(seq, ms, tries);
    journal.ack(seq, rev);
    journal.ack(seq, rev);
    ms += 2000;
    TEST_ASSERT_TRUE(ms < 60000);
  }
  TEST_ASSERT_EQUAL_size_t(kTrapTriesKept, got.size());
  TEST_ASSERT_TRUE(journal.visits()[0].tries.empty());
  TEST_ASSERT_EQUAL_size_t(0, journal.waiting());
}

static void test_guests_survive_a_restart() {
  TrapJournal journal;
  TrapNotes login;
  login.level = kGuestLogin;
  login.tries = {"root\t" + std::string(64, 'x'), "root\t" + std::string(64, 'y'), "admin\tz"};
  journal.knock(kGuestIp, kGuestMac, 80, TrapKind::Http, 100, 100000);
  journal.note(journal.knock(kGuestIp, kGuestMac, 23, TrapKind::Telnet, 130, 130000), login, 130, 130000);
  // The calendar is known: 1700000200 is 200 seconds after the start.
  const std::vector<uint8_t> blob = journal.save(1900, 200, 1700000200);
  TrapJournal next;
  next.load(blob.data(), blob.size());
  TEST_ASSERT_EQUAL_size_t(2, next.visits().size());
  const TrapVisit &first = next.visits()[0];
  TEST_ASSERT_EQUAL_UINT16(23, first.port);  // the login leads
  TEST_ASSERT_EQUAL_size_t(3, first.tries.size());
  TEST_ASSERT_EQUAL_STRING("admin\tz", first.tries[2].c_str());
  TEST_ASSERT_EQUAL_UINT32(1700000130, first.last);
  TEST_ASSERT_EQUAL_UINT32(70, TrapJournal::age(first.last, first.clock, 5, 1700000200));
  TEST_ASSERT_EQUAL_UINT32(kAgeUnknown, TrapJournal::age(first.last, first.clock, 5, 0));
  // Without a calendar the time is honestly unknown.
  const std::vector<uint8_t> lost = journal.save(1900, 200, 0);
  TrapJournal later;
  later.load(lost.data(), lost.size());
  TEST_ASSERT_EQUAL_UINT32(kAgeUnknown, TrapJournal::age(later.visits()[0].last, later.visits()[0].clock, 5, 1700000200));
  // Only whole records fit, and a torn blob is not read past its end.
  TEST_ASSERT_TRUE(journal.save(60, 200, 0).size() <= 60);
  TrapJournal torn;
  torn.load(blob.data(), blob.size() - 1);
  TEST_ASSERT_EQUAL_size_t(1, torn.visits().size());
}

static void test_trap_state_layout() {
  TrapConfig config;
  config.role = kRoleTrap;
  config.mask = kMaskCamera;
  strcpy(config.name, "Cam");
  strcpy(config.ssid, "home");
  strcpy(config.pass, "secret-1");
  TrapStatus status;
  status.state = kTrapOnGuard;
  memcpy(status.ip, kGuestIp, 4);
  status.openPorts = 0x000F;
  status.dropped = 2;
  uint8_t out[kTrapStateMax];
  const uint8_t want[] = {0x2A, 0x01, 0x01, 0x02, 0xC0, 0xA8, 0x01, 0x32, 0x0F, 0x00, 0x02, 0x00, 0x03, 'C', 'a', 'm', 0x04, 'h', 'o', 'm', 'e'};
  TEST_ASSERT_EQUAL_size_t(sizeof(want), putTrapState(out, config, status));
  TEST_ASSERT_EQUAL_HEX8_ARRAY(want, out, sizeof(want));
}

// --- Owner.h ---

static void test_owner_who_may_pair() {
  TEST_ASSERT_TRUE(mayPair(0, false));
  TEST_ASSERT_FALSE(mayPair(1, false));
  TEST_ASSERT_TRUE(mayPair(1, true));
  TEST_ASSERT_FALSE(mayPair(kPhonesMax, true));
  TEST_ASSERT_EQUAL_UINT8(kOwnNobody, ownState(false, 0, false));
  TEST_ASSERT_EQUAL_UINT8(kOwnOther, ownState(false, 1, false));
  TEST_ASSERT_EQUAL_UINT8(kOwnOpen, ownState(false, 1, true));
  TEST_ASSERT_EQUAL_UINT8(kOwnOther, ownState(false, kPhonesMax, true));
  TEST_ASSERT_EQUAL_UINT8(kOwnYours, ownState(true, 1, false));
}

static void test_owner_trusted_link() {
  // The older pairing, and a shortened key.
  TEST_ASSERT_TRUE(isGoodKey(true, 16));
  TEST_ASSERT_FALSE(isGoodKey(false, 16));
  TEST_ASSERT_FALSE(isGoodKey(true, 7));
  TEST_ASSERT_TRUE(isTrustedLink({true, true, false, false}, false));
  TEST_ASSERT_FALSE(isTrustedLink({true, true, false, false}, true));  // no code typed in
  TEST_ASSERT_TRUE(isTrustedLink({true, true, true, false}, true));
  TEST_ASSERT_FALSE(isTrustedLink({true, false, true, false}, false));  // encrypted by a stranger
  TEST_ASSERT_FALSE(isTrustedLink({false, true, true, false}, false));
  TEST_ASSERT_FALSE(isTrustedLink({true, true, true, true}, false));  // paired while closed
}

static void test_owner_phones_of_other_firmware() {
  const uint8_t list[] = {1, 2, 3, 4, 5, 6, 0, 1, 2, 3, 4, 5, 7, 1};
  const uint8_t second[] = {1, 2, 3, 4, 5, 7, 1};
  const uint8_t otherType[] = {1, 2, 3, 4, 5, 7, 0};
  const uint8_t across[] = {2, 3, 4, 5, 6, 0, 1};
  TEST_ASSERT_TRUE(isListedPhone(list, sizeof(list), list));
  TEST_ASSERT_TRUE(isListedPhone(list, sizeof(list), second));
  TEST_ASSERT_FALSE(isListedPhone(list, sizeof(list), otherType));
  TEST_ASSERT_FALSE(isListedPhone(list, sizeof(list), across));
  TEST_ASSERT_FALSE(isListedPhone(list, 13, second));
  TEST_ASSERT_FALSE(isListedPhone(list, 0, list));
}

static void test_owner_commands() {
  uint32_t seconds = 7;
  const uint8_t open[] = {kCmdAcceptPhone, 120};
  TEST_ASSERT_TRUE(parseAcceptPhone(open, sizeof(open), seconds));
  TEST_ASSERT_EQUAL_UINT32(120, seconds);
  TEST_ASSERT_FALSE(parseAcceptPhone(open, 1, seconds));
  uint8_t msg[kOwnerStateLength];
  encodeOwnerState(msg, 2, 300);
  const uint8_t expected[] = {0x2B, kOwnYours, 2, kPhonesMax, 255};
  TEST_ASSERT_EQUAL_UINT8_ARRAY(expected, msg, sizeof(expected));
}

static bool holdFor(uint32_t ms, uint32_t gapAt = 0) {
  HoldToErase hold;
  uint32_t now = 1000;
  for (uint32_t at = 0; at < ms; at += 10) {
    if (gapAt != 0 && at == gapAt) {
      now += 4000;
    }
    TEST_ASSERT_FALSE(hold.look(true, now));
    now += 10;
  }
  const bool isErase = hold.look(false, now);
  TEST_ASSERT_FALSE(hold.look(false, now + 10));
  return isErase;
}

static void test_owner_hold_to_erase() {
  TEST_ASSERT_FALSE(holdFor(200));
  TEST_ASSERT_FALSE(holdFor(4900));
  TEST_ASSERT_TRUE(holdFor(6000));
  TEST_ASSERT_FALSE(holdFor(20000));       // held by a serial program
  TEST_ASSERT_FALSE(holdFor(3000, 1000));  // a scan in the middle is not five seconds of holding
}

// ntfy

static std::vector<uint8_t> ntfyCommand(std::vector<uint8_t> head, std::initializer_list<std::string> texts) {
  for (const std::string &text : texts) {
    head.push_back(static_cast<uint8_t>(text.size()));
    head.insert(head.end(), text.begin(), text.end());
  }
  return head;
}

static bool setNtfy(NtfyConfig &config, uint8_t flags, const std::string &server, const std::string &topic, const std::string &token) {
  const std::vector<uint8_t> command = ntfyCommand({kCmdSetNtfy, flags}, {server, topic, token});
  return parseNtfyConfig(command.data(), command.size(), config);
}

static void test_ntfy_settings() {
  NtfyConfig config;
  TEST_ASSERT_TRUE(setNtfy(config, kNtfyOn, "https://ntfy.sh", "spectra-a1", "tk_1"));
  TEST_ASSERT_TRUE(config.isOn);
  TEST_ASSERT_FALSE(config.isAlways);
  TEST_ASSERT_TRUE(setNtfy(config, kNtfyOn | kNtfyAlways | kNtfyKeepToken, "https://ntfy.sh", "spectra-a2", ""));
  TEST_ASSERT_TRUE(config.isAlways);
  TEST_ASSERT_EQUAL_STRING("tk_1", config.token.c_str());
  // The token is for the server it was given for.
  TEST_ASSERT_TRUE(setNtfy(config, kNtfyOn | kNtfyKeepToken, "https://other.example", "spectra-a2", ""));
  TEST_ASSERT_EQUAL_STRING("", config.token.c_str());
  for (const char *server : {"", "ntfy.sh", "ftp://ntfy.sh", "https://a b"}) {
    TEST_ASSERT_FALSE(setNtfy(config, 0, server, "topic", ""));
  }
  TEST_ASSERT_FALSE(setNtfy(config, 0, "https://ntfy.sh", "", ""));
  TEST_ASSERT_FALSE(setNtfy(config, 0, "https://ntfy.sh", "a/b", ""));
  TEST_ASSERT_FALSE(setNtfy(config, 0, "https://ntfy.sh", "topic", "tk\r\nX: 1"));
  TEST_ASSERT_FALSE(setNtfy(config, 0, "https://ntfy.sh", std::string(65, 'a'), ""));
  TEST_ASSERT_EQUAL_STRING("https://other.example", config.server.c_str());
  TEST_ASSERT_TRUE(config.isOn);
  const std::vector<uint8_t> whole = ntfyCommand({kCmdSetNtfy, 1}, {"https://ntfy.sh", "t", "k"});
  for (size_t cut = 0; cut < whole.size(); ++cut) {
    TEST_ASSERT_FALSE(parseNtfyConfig(whole.data(), cut, config));
  }

  NtfyWords words;
  const std::vector<uint8_t> said = ntfyCommand({kCmdSetNtfyWords}, {"a", "b", "c", "d", "e", "f"});
  TEST_ASSERT_FALSE(parseNtfyWords(said.data(), said.size() - 1, words));
  TEST_ASSERT_EQUAL_STRING("Tries to sign in", words.text[kWordLogin].c_str());
  TEST_ASSERT_TRUE(parseNtfyWords(said.data(), said.size(), words));
  TEST_ASSERT_EQUAL_STRING("f", words.text[kWordLate].c_str());
}

static const std::vector<NtfyQuiet> kNobody;

static void test_ntfy_leaves_a_guest_to_the_phone() {
  TrapJournal journal(1);
  NtfyPlanner planner;
  NtfyNews news;
  const uint32_t seq = journal.knock(kGuestIp, kGuestMac, 23, TrapKind::Telnet, 10, 10000);
  TEST_ASSERT_FALSE(planner.next(journal, kNobody, true, false, 24, 24000, news));
  const uint8_t rev = journal.visits()[0].rev;
  journal.ack(seq, rev);
  TEST_ASSERT_FALSE(planner.next(journal, kNobody, true, false, 60, 60000, news));
  // Another phone connects and is offered the guest again: still nothing to tell.
  journal.offerAll();
  TEST_ASSERT_FALSE(planner.next(journal, kNobody, false, false, 61, 61000, news));
  // Unless it was asked for in any case.
  TEST_ASSERT_TRUE(planner.next(journal, kNobody, true, true, 61, 61000, news));

  // A phone that is here but does not answer.
  TrapJournal other(1);
  other.knock(kGuestIp, kGuestMac, 23, TrapKind::Telnet, 10, 10000);
  TEST_ASSERT_TRUE(planner.next(other, kNobody, true, false, 25, 25000, news));
}

static void test_ntfy_tells_once_an_hour_unless_it_gets_worse() {
  TrapJournal journal(1);
  NtfyPlanner planner;
  NtfyNews news;
  journal.knock(kGuestIp, kGuestMac, 23, TrapKind::Telnet, 10, 10000);
  TEST_ASSERT_FALSE(planner.next(journal, kNobody, false, false, 12, 12000, news));
  TEST_ASSERT_TRUE(planner.next(journal, kNobody, false, false, 13, 13000, news));
  // It goes on while the notice is on its way: that is not told yet.
  journal.knock(kGuestIp, kGuestMac, 80, TrapKind::Http, 13, 13500);
  planner.done(journal, news, true, 14000);
  TEST_ASSERT_EQUAL_size_t(1, NtfyPlanner::waiting(journal, false));
  TEST_ASSERT_FALSE(planner.next(journal, kNobody, false, false, 100, 100000, news));
  TrapNotes login;
  login.level = kGuestLogin;
  login.logins = 1;
  journal.note(journal.knock(kGuestIp, kGuestMac, 80, TrapKind::Http, 200, 200000), login, 200, 200000);
  TEST_ASSERT_TRUE(planner.next(journal, kNobody, false, false, 204, 204000, news));
  TEST_ASSERT_EQUAL_UINT8(kGuestLogin, news.level);
  planner.done(journal, news, true, 204000);
  TEST_ASSERT_EQUAL_size_t(0, NtfyPlanner::waiting(journal, false));
  journal.knock(kGuestIp, kGuestMac, 80, TrapKind::Http, 1000, 1000000);
  TEST_ASSERT_FALSE(planner.next(journal, kNobody, false, false, 1010, 1010000, news));
  TEST_ASSERT_TRUE(planner.next(journal, kNobody, false, false, 3805, 3805000, news));
  TEST_ASSERT_TRUE(news.isLate);
}

static void test_ntfy_retries_and_keeps_to_the_limit() {
  TrapJournal journal(1);
  NtfyPlanner planner;
  NtfyNews news;
  journal.knock(kGuestIp, kGuestMac, 23, TrapKind::Telnet, 1, 1000);
  TEST_ASSERT_TRUE(planner.next(journal, kNobody, false, false, 5, 5000, news));
  planner.done(journal, news, false, 5000);
  TEST_ASSERT_FALSE(planner.next(journal, kNobody, false, false, 34, 34000, news));
  TEST_ASSERT_TRUE(planner.next(journal, kNobody, false, false, 35, 35000, news));
  planner.done(journal, news, false, 35000);
  TEST_ASSERT_FALSE(planner.next(journal, kNobody, false, false, 94, 94000, news));
  TEST_ASSERT_TRUE(planner.next(journal, kNobody, false, false, 95, 95000, news));
  for (int i = 0; i < 20; ++i) planner.done(journal, news, false, 100000);
  TEST_ASSERT_TRUE(planner.next(journal, kNobody, false, false, 1901, 1901000, news));

  // A crowd: ten at once, the next one ten minutes later.
  TrapJournal crowd(1);
  NtfyPlanner fresh;
  int sent = 0;
  for (uint8_t i = 1; i <= 30; ++i) {
    const uint8_t ip[] = {192, 168, 1, i};
    crowd.knock(ip, nullptr, 23, TrapKind::Telnet, 1, 1000);
  }
  for (uint32_t ms = 5000; ms < 500000; ms += 1000) {
    if (fresh.next(crowd, kNobody, false, false, ms / 1000, ms, news)) {
      fresh.done(crowd, news, true, ms);
      ++sent;
    }
  }
  TEST_ASSERT_EQUAL_INT(10, sent);
  TEST_ASSERT_TRUE(fresh.next(crowd, kNobody, false, false, 601, 601000, news));
}

static void test_ntfy_quiet_devices() {
  std::vector<uint8_t> command = {kCmdSetNtfyQuiet, 2, 1};
  command.insert(command.end(), kGuestMac, kGuestMac + 6);
  command.insert(command.end(), {0, 10, 0, 0, 9, 0, 0});
  std::vector<NtfyQuiet> quiet;
  TEST_ASSERT_FALSE(parseNtfyQuiet(command.data(), command.size() - 1, quiet));
  TEST_ASSERT_TRUE(parseNtfyQuiet(command.data(), command.size(), quiet));
  TrapJournal journal(1);
  NtfyPlanner planner;
  NtfyNews news;
  const uint8_t behindRouter[] = {10, 0, 0, 9};
  journal.knock(kGuestIp, kGuestMac, 23, TrapKind::Telnet, 1, 1000);
  journal.knock(behindRouter, nullptr, 23, TrapKind::Telnet, 1, 1000);
  TEST_ASSERT_FALSE(planner.next(journal, quiet, false, false, 9, 9000, news));
  // Asked to hear of them again: from now on, not of what was.
  TEST_ASSERT_FALSE(planner.next(journal, kNobody, false, false, 10, 10000, news));
  journal.knock(kGuestIp, kGuestMac, 23, TrapKind::Telnet, 11, 11000);
  TEST_ASSERT_TRUE(planner.next(journal, kNobody, false, false, 15, 15000, news));
}

static void test_ntfy_message() {
  NtfyConfig config;
  setNtfy(config, kNtfyOn, "https://ntfy.sh", "spectra-a1", "");
  NtfyWords words;
  words.text[kWordLogin] = "Пробует \"войти\"";
  TrapJournal journal(1);
  TrapNotes notes;
  notes.level = kGuestLogin;
  notes.user = "admin";
  notes.tries = {"admin\tsecret-1"};
  notes.request = "GET /secret-2";
  journal.note(journal.knock(kGuestIp, kGuestMac, 23, TrapKind::Telnet, 1, 1000), notes, 1, 1000);
  NtfyPlanner planner;
  NtfyNews news;
  TEST_ASSERT_TRUE(planner.next(journal, kNobody, false, false, 5, 5000, news));
  // Neither the name nor the password nor what it asked for.
  char expected[200];
  snprintf(expected, sizeof(expected),
           "{\"topic\":\"spectra-a1\",\"title\":\"cam\\\\1: Пробует \\\"войти\\\"\",\"message\":\"%u.%u.%u.%u · Telnet, 23\",\"priority\":4}",
           kGuestIp[0], kGuestIp[1], kGuestIp[2], kGuestIp[3]);
  TEST_ASSERT_EQUAL_STRING(expected, ntfyNotice(config, words, "cam\\1", news).c_str());
  news.ports = {23, 80};
  news.isLate = true;
  TEST_ASSERT_TRUE(ntfyNotice(config, words, "cam", news).find(" · 23, 80\\nThis was a while ago") != std::string::npos);
  TEST_ASSERT_EQUAL_STRING("{\"topic\":\"spectra-a1\",\"title\":\"cam\",\"message\":\"Test: notices get here\",\"priority\":3}",
                           ntfyTest(config, words, "cam").c_str());
}

static void test_ntfy_survives_a_restart() {
  TrapJournal journal(1);
  const uint8_t second[] = {192, 168, 1, 99};
  const uint32_t told = journal.knock(kGuestIp, kGuestMac, 23, TrapKind::Telnet, 1, 1000);
  journal.knock(second, nullptr, 23, TrapKind::Telnet, 1, 1000);
  journal.relayed(told, journal.visits()[0].rev);
  const std::vector<uint8_t> blob = journal.save(1900, 100, 1800000000);
  TrapJournal back(500);
  back.load(blob.data(), blob.size());
  NtfyPlanner planner;
  NtfyNews news;
  TEST_ASSERT_TRUE(planner.next(back, kNobody, false, false, 20, 20000, news));
  TEST_ASSERT_EQUAL_UINT8_ARRAY(second, news.ip, 4);
  TEST_ASSERT_TRUE(news.isLate);
  planner.done(back, news, true, 20000);
  TEST_ASSERT_FALSE(planner.next(back, kNobody, false, false, 30, 30000, news));
}

static void test_ntfy_state_layout() {
  NtfyConfig config;
  setNtfy(config, kNtfyOn, "http://a", "t1", "tk_1");
  NtfyStatus status;
  status.result = kNtfyRefused;
  status.http = 429;
  status.sentAge = 61;
  status.waiting = 3;
  uint8_t msg[kNtfyStateMax];
  const uint8_t expected[] = {0x2E, kNtfyOn | kNtfyKeepToken, 4, 0xAD, 0x01, 61, 0, 0, 0, 3, 8, 'h', 't', 't', 'p', ':', '/', '/', 'a', 2, 't', '1'};
  TEST_ASSERT_EQUAL_size_t(sizeof(expected), putNtfyState(msg, config, status));
  TEST_ASSERT_EQUAL_UINT8_ARRAY(expected, msg, sizeof(expected));
}

int main() {
  UNITY_BEGIN();
  RUN_TEST(test_ntfy_settings);
  RUN_TEST(test_ntfy_leaves_a_guest_to_the_phone);
  RUN_TEST(test_ntfy_tells_once_an_hour_unless_it_gets_worse);
  RUN_TEST(test_ntfy_retries_and_keeps_to_the_limit);
  RUN_TEST(test_ntfy_quiet_devices);
  RUN_TEST(test_ntfy_message);
  RUN_TEST(test_ntfy_survives_a_restart);
  RUN_TEST(test_ntfy_state_layout);
  RUN_TEST(test_owner_who_may_pair);
  RUN_TEST(test_owner_trusted_link);
  RUN_TEST(test_owner_phones_of_other_firmware);
  RUN_TEST(test_owner_commands);
  RUN_TEST(test_owner_hold_to_erase);
  RUN_TEST(test_trap_ssh_names_the_client);
  RUN_TEST(test_trap_telnet_login_in_pieces);
  RUN_TEST(test_trap_ftp_login);
  RUN_TEST(test_trap_http);
  RUN_TEST(test_trap_rtsp);
  RUN_TEST(test_trap_binary_services);
  RUN_TEST(test_trap_settings);
  RUN_TEST(test_guests_are_joined_and_scans_seen);
  RUN_TEST(test_guests_are_sent_until_confirmed);
  RUN_TEST(test_flood_does_not_push_out_a_login);
  RUN_TEST(test_guest_layout);
  RUN_TEST(test_passwords_leave_with_the_confirmation);
  RUN_TEST(test_guests_survive_a_restart);
  RUN_TEST(test_trap_state_layout);
  RUN_TEST(test_find_macs_request);
  RUN_TEST(test_wake_request);
  RUN_TEST(test_subnet_arithmetic);
  RUN_TEST(test_wake_packet);
  RUN_TEST(test_macs_answer_layout);
  RUN_TEST(test_dwell_budget);
  RUN_TEST(test_traffic_is_scaled_to_the_old_window);
  RUN_TEST(test_client_counts_by_direction);
  RUN_TEST(test_null_frames_are_not_data);
  RUN_TEST(test_sweep_keeps_the_best_channel);
  RUN_TEST(test_streaming_rule);
  RUN_TEST(test_rts_tells_the_size);
  RUN_TEST(test_block_ack_is_read);
  RUN_TEST(test_packets_are_counted_by_their_numbers);
  RUN_TEST(test_streaming_rule_without_data_frames);
  RUN_TEST(test_settling_a_channel);
  RUN_TEST(test_stream_is_announced_once_it_keeps_up);
  RUN_TEST(test_stream_under_two_access_points_counts_once);
  RUN_TEST(test_client_traffic_layout);
  RUN_TEST(test_crc_known_vector);
  RUN_TEST(test_crc_incremental);
  RUN_TEST(test_bytes_little_endian);
  RUN_TEST(test_raw_capture_channels);
  return UNITY_END();
}
