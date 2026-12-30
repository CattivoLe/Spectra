// One request to an ntfy server at a time, in a task of its own: a handshake takes
// seconds, and the trap must go on answering meanwhile.

#pragma once

#include <stdint.h>

#include <string>

// Posts `body` to `url`. False when the task could not start or one is under way.
bool ntfyNetSend(const std::string &url, const std::string &token, const std::string &body);

// True once per request, when it ended. `http` is the server's answer, 0 when there was none.
bool ntfyNetEnded(uint16_t &http);

bool ntfyNetIsBusy();
