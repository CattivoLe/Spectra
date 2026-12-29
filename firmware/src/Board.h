#pragma once

// Which board this firmware is built for. The Cardputer is the default.
// SPECTRA_BOARD_C5 and SPECTRA_BOARD_WROOM32 come from platformio.ini.
//
// The dev boards have no screen, keyboard, battery gauge or LoRa cap. The
// phone drives them over BLE. The C5 hears 5 GHz as well as 2.4 GHz.
// SPECTRA_BOARD_S3 is a bare ESP32-S3 board with 8 MB of flash and the chip's
// own USB port. The one it is made for is the Waveshare ESP32-S3-Zero N8R8,
// with a WS2812 on GPIO21 that takes red first, not green. On another board
// that pin is still driven, and the board just has no light.
//
// SPECTRA_ALERT_OUTPUTS is what the board can alert with, in the bits of the
// alert flags (kAlertSound, kAlertLed): the Cardputer has a speaker and an RGB
// LED, the ESP32-C5-DevKitC-1 an addressable RGB LED (WS2812 on GPIO27), the
// ESP32-S3 board its own, the WROOM-32 board nothing the firmware drives.
//
// SPECTRA_POWER_LIGHT: the board has no power LED, so its RGB LED glows faintly
// while nothing blinks. Without it a plugged-in board looks dead.

//
// SPECTRA_ERASE_PIN is the BOOT button, low while pressed. Held, it makes the
// sensor nobody's again (HoldToErase in Owner.h). On the Cardputer it is G0.

#if defined(SPECTRA_BOARD_C5)
#define SPECTRA_ERASE_PIN 28
#define SPECTRA_SENSOR_NAME "ESP32-C5"
#define SPECTRA_CHIP_NAME "ESP32-C5"
#define SPECTRA_BANDS_JSON "\"2.4\",\"5\""
#define SPECTRA_HAS_UI 0
#define SPECTRA_HAS_LORA 0
#define SPECTRA_HAS_BATTERY 0
#define SPECTRA_WIFI_5G 1
#define SPECTRA_RGB_LED_PIN 27
#define SPECTRA_RGB_LED_ORDER LED_COLOR_ORDER_GRB
#define SPECTRA_ALERT_OUTPUTS 0x02
#elif defined(SPECTRA_BOARD_WROOM32)
#define SPECTRA_SENSOR_NAME "WROOM32"
#define SPECTRA_CHIP_NAME "ESP32"
#define SPECTRA_BANDS_JSON "\"2.4\""
#define SPECTRA_HAS_UI 0
#define SPECTRA_HAS_LORA 0
#define SPECTRA_HAS_BATTERY 0
#define SPECTRA_WIFI_5G 0
#define SPECTRA_ALERT_OUTPUTS 0x00
#elif defined(SPECTRA_BOARD_S3)
#define SPECTRA_SENSOR_NAME "ESP32-S3"
#define SPECTRA_CHIP_NAME "ESP32-S3"
#define SPECTRA_BANDS_JSON "\"2.4\""
#define SPECTRA_HAS_UI 0
#define SPECTRA_HAS_LORA 0
#define SPECTRA_HAS_BATTERY 0
#define SPECTRA_WIFI_5G 0
#define SPECTRA_RGB_LED_PIN 21
#define SPECTRA_RGB_LED_ORDER LED_COLOR_ORDER_RGB
#define SPECTRA_POWER_LIGHT 1
#define SPECTRA_ALERT_OUTPUTS 0x02
#else
#define SPECTRA_SENSOR_NAME "M5Cardputer"
#define SPECTRA_CHIP_NAME "ESP32-S3"
#define SPECTRA_BANDS_JSON "\"2.4\""
#define SPECTRA_HAS_UI 1
#define SPECTRA_HAS_LORA 1
#define SPECTRA_HAS_BATTERY 1
#define SPECTRA_WIFI_5G 0
#define SPECTRA_ALERT_OUTPUTS 0x03
#endif

#ifndef SPECTRA_ERASE_PIN
#define SPECTRA_ERASE_PIN 0
#endif

#ifndef SPECTRA_POWER_LIGHT
#define SPECTRA_POWER_LIGHT 0
#endif
