// Whose the sensor is (v14). The first phone that pairs with it becomes its owner,
// and from then on it talks to paired phones only. The rules are here, so that they
// can be tested on a computer; the Bluetooth work is in main.cpp.

#pragma once

#include <stddef.h>
#include <stdint.h>
#include <string.h>

#include "Protocol.h"

// NimBLE keeps this many; see CONFIG_BT_NIMBLE_MAX_BONDS in platformio.ini.
inline constexpr int kPhonesMax = 6;

// How long a link may stay without trust. Pairing asks the person, a stranger has
// nothing to wait for, and the sensor holds one link at a time.
inline constexpr uint32_t kStrangerLinkMs = 10000;
inline constexpr uint32_t kPairingLinkMs = 60000;

// How long a new phone has to read Info and leave before it is asked to pair.
inline constexpr uint32_t kPairDelayMs = 1000;

// Whether a phone the sensor does not know may pair now.
inline constexpr bool mayPair(int phones, bool isOpen) {
  return phones == 0 || (isOpen && phones < kPhonesMax);
}

// What the sensor says about itself to the phone that reads Info.
inline constexpr uint8_t ownState(bool isTrusted, int phones, bool isOpen) {
  return isTrusted ? kOwnYours : phones == 0 ? kOwnNobody : mayPair(phones, isOpen) ? kOwnOpen : kOwnOther;
}

struct LinkSecurity {
  bool isEncrypted;
  bool isBonded;
  bool isAuthenticated;  // the code from the screen was typed in
  bool wasRefused;       // it paired just now, though pairing was closed
};

// Whether to obey this link. A board with a screen shows a code, and a phone that
// did not type it in is not let in.
inline constexpr bool isTrustedLink(const LinkSecurity &link, bool showsCode) {
  return link.isEncrypted && link.isBonded && !link.wasRefused && (link.isAuthenticated || !showsCode);
}

// The pairings are kept in a part of the flash that all firmware of a board shares, and
// Launcher lets a Cardputer have many. A phone paired with something else is not an
// owner here, so the sensor keeps a list of its own: 7 bytes a phone, address and type.
inline constexpr size_t kPhoneIdLength = 7;
inline bool isListedPhone(const uint8_t *list, size_t length, const uint8_t *phone) {
  for (size_t i = 0; i + kPhoneIdLength <= length; i += kPhoneIdLength) {
    if (memcmp(list + i, phone, kPhoneIdLength) == 0) {
      return true;
    }
  }
  return false;
}

// Whether the key a phone paired with is worth keeping. The older pairing gives its
// key away to whoever listens.
inline constexpr bool isGoodKey(bool isSecureConnections, uint8_t size) { return isSecureConnections && size == 16; }

// 0x15: seconds to take another phone for; 0 closes. False when malformed.
inline bool parseAcceptPhone(const uint8_t *data, size_t length, uint32_t &seconds) {
  if (data == nullptr || length < 2 || data[0] != kCmdAcceptPhone) {
    return false;
  }
  seconds = data[1];
  return true;
}

// 0x2B: own, phones, how many fit, seconds left to take another phone.
inline constexpr size_t kOwnerStateLength = 5;
inline void encodeOwnerState(uint8_t *out, int phones, uint32_t secondsLeft) {
  out[0] = kMsgOwner;
  out[1] = kOwnYours;
  out[2] = static_cast<uint8_t>(phones);
  out[3] = kPhonesMax;
  out[4] = static_cast<uint8_t>(secondsLeft > 255 ? 255 : secondsLeft);
}

// The button held 5 to 15 seconds and let go erases the sensor. Longer means that
// something else holds the pin: on a board with a USB-UART chip a serial program
// can. So does a gap between two looks: a scan stops the loop, and what the button
// did meanwhile is not known.
class HoldToErase {
 public:
  static constexpr uint32_t kFromMs = 5000;
  static constexpr uint32_t kToMs = 15000;
  static constexpr uint32_t kGapMs = 500;

  // True once: the button was let go in time.
  bool look(bool isDown, uint32_t now) {
    const bool isBroken = isDown_ && now - lookedAt_ > kGapMs;
    const bool wasReady = isReady(lookedAt_);
    lookedAt_ = now;
    if (isDown) {
      if (!isDown_ || isBroken) {
        isDown_ = true;
        since_ = now;
      }
      return false;
    }
    const bool isErase = isDown_ && !isBroken && wasReady;
    isDown_ = false;
    return isErase;
  }

  // Letting go now would erase.
  bool isReady(uint32_t now) const { return isDown_ && now - since_ >= kFromMs && now - since_ <= kToMs; }

 private:
  bool isDown_ = false;
  uint32_t since_ = 0;
  uint32_t lookedAt_ = 0;
};
