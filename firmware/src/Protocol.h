// Spectra BLE wire protocol constants. The byte layouts live in docs/protocol.md;
// this header is their single home in the firmware, mirrored by SensorProtocol
// on each phone app.

#pragma once

#include <stdint.h>

// 11 is taken by the movement watch on its own branch (feature/csi-motion),
// together with controls 0x0E and 0x0F and message 0x26.
inline constexpr uint8_t kProtocolVersion = 15;

// All UUIDs share one base; only the first group differs.
inline constexpr char kServiceUuid[] = "53500001-8F2D-4B6A-9C1E-737065637472";
inline constexpr char kInfoUuid[] = "53500002-8F2D-4B6A-9C1E-737065637472";
inline constexpr char kControlUuid[] = "53500003-8F2D-4B6A-9C1E-737065637472";
inline constexpr char kResultsUuid[] = "53500004-8F2D-4B6A-9C1E-737065637472";
inline constexpr char kFirmwareUuid[] = "53500005-8F2D-4B6A-9C1E-737065637472";

// Control characteristic commands (first byte of the write).
inline constexpr uint8_t kCmdScanOnce = 0x01;
inline constexpr uint8_t kCmdSetInterval = 0x02;
inline constexpr uint8_t kCmdAckSaved = 0x03;
inline constexpr uint8_t kCmdScanLora = 0x04;
// The phone's copy of a network. Shown on the sensor; not queued for upload.
inline constexpr uint8_t kCmdRememberWifi = 0x05;
inline constexpr uint8_t kCmdForgetWifi = 0x06;
// The peripheral cannot read the central's name, so the phone sends its own.
inline constexpr uint8_t kCmdSetPeer = 0x07;
// The phone stored the batch the sensor just uploaded. Clear that batch.
inline constexpr uint8_t kCmdAckKnown = 0x08;
// The phone is about to send its whole list. Drop the previous copy.
inline constexpr uint8_t kCmdResetKnown = 0x09;
// Start streaming raw Wi-Fi frames from a single channel (v8). Payload:
// channel (1–14, or a 5 GHz channel on a 5 GHz board; 0 = keep current),
// flags (bit0 = filter to the BSSID below), BSSID (6 bytes, zeros when the filter is off).
inline constexpr uint8_t kCmdStartRawCapture = 0x0A;

// Whether a raw capture may pin the radio to `channel`: 0 (keep the current
// one), 2.4 GHz 1–14, and on a board that hears 5 GHz the 5 GHz channel numbers
// 32–177. Firmware 0.10.0 and older accepted 1–14 only, so a capture asked for on
// a 5 GHz network was silently ignored.
inline constexpr bool rawCaptureChannelAllowed(uint8_t channel, bool has5GHz) {
  return channel <= 14 || (has5GHz && channel >= 32 && channel <= 177);
}
// Stop the raw-frame stream (v8). No payload.
inline constexpr uint8_t kCmdStopRawCapture = 0x0B;
// How the sensor announces findings on its own (v9). Payload: flags, see
// kAlertSound / kAlertLed. Zero is the silent mode.
inline constexpr uint8_t kCmdSetAlerts = 0x0C;
// Addresses the user watches (v9): count, then count × 6 bytes, first octet
// first, as the address is written. Replaces the previous list.
inline constexpr uint8_t kCmdSetWatch = 0x0D;

// Which hardware addresses answer at these IPs (v12). Layout in LanHelp.h.
inline constexpr uint8_t kCmdFindMacs = 0x10;
// Send the Wake-on-LAN packet for one hardware address (v12).
inline constexpr uint8_t kCmdWake = 0x11;
inline constexpr uint8_t kFindMacsMax = 32;

// What the sensor does (v13): it scans the air, or it is a trap on one network. One
// radio cannot do both. Layout in Trap.h.
inline constexpr uint8_t kCmdSetRole = 0x12;
// The phone stored a guest of the trap (v13): u32 number, u8 revision.
inline constexpr uint8_t kCmdAckGuest = 0x13;
// The phone's clock (v13): u32 seconds since 1970. It also asks for the state of
// the trap and its guests: only a phone that knows them sends it.
inline constexpr uint8_t kCmdSetClock = 0x14;

// Take another phone (v14): u8 seconds, 0 stops. Only a phone the sensor knows is obeyed.
inline constexpr uint8_t kCmdAcceptPhone = 0x15;
// Forget phones (v14): u8 whom, see kForgetOthers and kForgetAll.
inline constexpr uint8_t kCmdForgetPhones = 0x16;
inline constexpr uint8_t kForgetOthers = 0;
// Everybody, and with them everything the sensor was told or has found.
inline constexpr uint8_t kForgetAll = 1;
// A phone cannot see whether a link is encrypted, and a false sensor can say anything.
// So the sensor proves itself (v14): the phone sends 16 random bytes, and 0x2C brings
// their HMAC-SHA256 with the sensor's key.
inline constexpr uint8_t kCmdProve = 0x17;
// Give the key (v14); 0x2D brings it. For a phone that has just paired.
inline constexpr uint8_t kCmdGiveKey = 0x18;
inline constexpr uint8_t kSensorKeyLength = 16;

// Notices of the trap through an ntfy server (v15): the settings, the texts in the phone's
// language, whom not to report, and a test. Layout in Ntfy.h.
inline constexpr uint8_t kCmdSetNtfy = 0x19;
inline constexpr uint8_t kCmdSetNtfyWords = 0x1A;
inline constexpr uint8_t kCmdSetNtfyQuiet = 0x1B;
inline constexpr uint8_t kCmdTestNtfy = 0x1C;
inline constexpr uint8_t kNtfyOn = 0x01;
inline constexpr uint8_t kNtfyAlways = 0x02;     // also when a phone is near
inline constexpr uint8_t kNtfyKeepToken = 0x04;  // in 0x19: keep yours; in 0x2E: there is one
inline constexpr uint8_t kNtfyNever = 0;
inline constexpr uint8_t kNtfySending = 1;
inline constexpr uint8_t kNtfySent = 2;
inline constexpr uint8_t kNtfyNoServer = 3;  // no answer
inline constexpr uint8_t kNtfyRefused = 4;   // an answer that is not a yes

// "own" in Info and in 0x2B (v14): whose the sensor is for the phone that reads it.
inline constexpr uint8_t kOwnNobody = 0;  // the first phone to pair gets it
inline constexpr uint8_t kOwnOther = 1;
inline constexpr uint8_t kOwnOpen = 2;    // another phone's, and it takes one more now
inline constexpr uint8_t kOwnYours = 3;

inline constexpr uint8_t kRoleScanner = 0;
inline constexpr uint8_t kRoleTrap = 1;

// What the trap looks like.
inline constexpr uint8_t kMaskNas = 0;
inline constexpr uint8_t kMaskCamera = 1;
inline constexpr uint8_t kMaskLinux = 2;

// How far a guest went.
inline constexpr uint8_t kGuestTouch = 0;
inline constexpr uint8_t kGuestTalk = 1;
inline constexpr uint8_t kGuestScan = 2;
inline constexpr uint8_t kGuestLogin = 3;

inline constexpr uint8_t kTrapOff = 0;
inline constexpr uint8_t kTrapJoining = 1;
inline constexpr uint8_t kTrapOnGuard = 2;
inline constexpr uint8_t kTrapNoNetwork = 3;    // the network is not in the air
inline constexpr uint8_t kTrapBadPassword = 4;  // the network refuses the password

// How a 0x27 or 0x28 answer went.
inline constexpr uint8_t kLanOk = 0;
inline constexpr uint8_t kLanNotJoined = 1;     // on no network, and none was named
inline constexpr uint8_t kLanNoPassword = 2;    // the named network is not on the sensor's lists
inline constexpr uint8_t kLanJoinFailed = 3;
inline constexpr uint8_t kLanBusy = 4;          // an update, a capture, or someone at the keyboard
inline constexpr uint8_t kLanOtherNetwork = 5;  // the address is not in the sensor's subnet
inline constexpr uint8_t kLanFailed = 6;

inline constexpr uint8_t kAlertSound = 0x01;
inline constexpr uint8_t kAlertLed = 0x02;
inline constexpr uint8_t kWatchMax = 32;

// Results notification message types (first byte).
inline constexpr uint8_t kMsgScanStarted = 0x10;
inline constexpr uint8_t kMsgAccessPoint = 0x11;
inline constexpr uint8_t kMsgScanFinished = 0x12;
inline constexpr uint8_t kMsgStation = 0x13;
inline constexpr uint8_t kMsgProbeReq = 0x14;
inline constexpr uint8_t kMsgDeauth = 0x15;
inline constexpr uint8_t kMsgSSIDReveal = 0x16;
inline constexpr uint8_t kMsgTraffic = 0x17;
inline constexpr uint8_t kMsgVendorIE = 0x18;
inline constexpr uint8_t kMsgBattery = 0x19;
inline constexpr uint8_t kMsgSavedWifi = 0x1A;
inline constexpr uint8_t kMsgSavedBle = 0x1B;
inline constexpr uint8_t kMsgSavedLan = 0x1C;
inline constexpr uint8_t kMsgSavedGps = 0x1D;
inline constexpr uint8_t kMsgLoraDevice = 0x1E;
inline constexpr uint8_t kMsgLoraScan = 0x1F;
inline constexpr uint8_t kMsgLoraProgress = 0x22;
// A network the sensor joined, waiting for the phone to keep it.
inline constexpr uint8_t kMsgKnownWifi = 0x23;
// One captured raw Wi-Fi frame, possibly split across several notifications
// to fit the ATT MTU (v8).
inline constexpr uint8_t kMsgRawFrame = 0x24;
// What one client sent and received while the sensor was on its channel, and
// for how long it listened (v10). See Stream.h.
inline constexpr uint8_t kMsgClientTraffic = 0x25;
// The answers to kCmdFindMacs and kCmdWake (v12).
inline constexpr uint8_t kMsgMacs = 0x27;
inline constexpr uint8_t kMsgWake = 0x28;
// A guest of the trap, and the trap's own state (v13).
inline constexpr uint8_t kMsgGuest = 0x29;
inline constexpr uint8_t kMsgTrapState = 0x2A;
// Whose the sensor is (v14). Layout in Owner.h. It is also the sign that the link is
// trusted: before it no command is obeyed.
inline constexpr uint8_t kMsgOwner = 0x2B;
inline constexpr uint8_t kMsgProof = 0x2C;
inline constexpr uint8_t kMsgKey = 0x2D;
// How the notices through ntfy are set and doing (v15).
inline constexpr uint8_t kMsgNtfyState = 0x2E;
inline constexpr uint8_t kMsgSavedLora = 0x20;
inline constexpr uint8_t kMsgGps = 0x21;
inline constexpr uint8_t kMsgUpdate = 0x30;

// Raw capture limits. A frame is truncated to this many bytes on the wire;
// the full length is still reported so a reader can show it. A short snap
// length keeps per-frame RAM and the narrow BLE link manageable.
inline constexpr uint16_t kRawSnapLen = 256;

// Firmware characteristic commands (first byte of the write).
inline constexpr uint8_t kOtaBegin = 0x01;
inline constexpr uint8_t kOtaData = 0x02;
inline constexpr uint8_t kOtaFinish = 0x03;
inline constexpr uint8_t kOtaAbort = 0x04;

// Update status phases (0x30 message, byte 1).
inline constexpr uint8_t kOtaReady = 1;
inline constexpr uint8_t kOtaProgress = 2;
inline constexpr uint8_t kOtaDone = 3;
inline constexpr uint8_t kOtaFailed = 4;

// Update status error codes (0x30 message, byte 6).
inline constexpr uint8_t kOtaErrNone = 0;
inline constexpr uint8_t kOtaErrBusy = 1;
inline constexpr uint8_t kOtaErrTooLarge = 2;
inline constexpr uint8_t kOtaErrBegin = 3;
inline constexpr uint8_t kOtaErrOffset = 4;
inline constexpr uint8_t kOtaErrWrite = 5;
inline constexpr uint8_t kOtaErrCrc = 6;
inline constexpr uint8_t kOtaErrFinish = 7;
inline constexpr uint8_t kOtaErrAbort = 8;
inline constexpr uint8_t kOtaErrImage = 9;
