// Host-side unit tests for the firmware's hardware-independent modules.
// Run with: pio test -e native

#include <unity.h>

#include "Bytes.h"
#include "Crc32.h"
#include "LanHelp.h"
#include "Protocol.h"
#include "Stream.h"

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

int main() {
  UNITY_BEGIN();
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
