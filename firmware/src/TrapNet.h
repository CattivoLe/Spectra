// The sockets of the trap, on lwIP's own TCP interface.
//
// Not BSD sockets: a scanner connects and resets at once, and accept() then
// gives an error without the address of the one who knocked. lwIP itself tells
// about every finished handshake, with the address.

#pragma once

#include <stddef.h>
#include <stdint.h>

#include <string>

#include "Trap.h"

inline constexpr int kTrapLinks = 6;

// What happened on one connection since the last look.
struct TrapNews {
  bool opened = false;
  bool closed = false;  // the guest hung up or the connection broke
  uint8_t ip[4] = {};
  uint8_t mac[6] = {};
  uint8_t portIndex = 0;
  std::string data;
};

// A knock no connection was free for: it is counted, and was hung up on.
struct TrapKnock {
  uint8_t ip[4];
  uint8_t mac[6];
  uint8_t portIndex;
};

// All of these are called from the loop task.

// Listens at the mask's ports. Returns the ones that opened, a bit each.
uint16_t trapNetOpen(uint8_t mask);
void trapNetClose();
bool trapNetIsOpen();

// Fills `news` (kTrapLinks of them) and `knocks`, and returns how many knocks there are.
size_t trapNetLook(TrapNews *news, TrapKnock *knocks, size_t knocksMax);

// Sends `text` on a connection and, when asked, hangs up after it.
void trapNetAnswer(int link, const std::string &text, bool hangUp);
