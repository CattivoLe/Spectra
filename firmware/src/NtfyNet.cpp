#include "NtfyNet.h"

#include <esp_crt_bundle.h>
#include <esp_http_client.h>
#include <freertos/FreeRTOS.h>
#include <freertos/task.h>

#include <atomic>

namespace {

// A TLS handshake with a check of the certificate needs about 6 KB.
constexpr uint32_t kStack = 9216;
constexpr int kTimeoutMs = 10000;

enum class Stage : uint8_t { Idle, Busy, Ended };

struct Job {
  std::string url, token, body;
  uint16_t http = 0;
};

// The task's while Busy, the loop's otherwise.
Job job;
std::atomic<Stage> stage{Stage::Idle};

uint16_t post() {
  esp_http_client_config_t config = {};
  config.url = job.url.c_str();
  config.method = HTTP_METHOD_POST;
  config.timeout_ms = kTimeoutMs;
  config.crt_bundle_attach = esp_crt_bundle_attach;
  // The token must not follow a redirect to another place.
  config.disable_auto_redirect = true;
  esp_http_client_handle_t client = esp_http_client_init(&config);
  if (client == nullptr) {
    return 0;
  }
  esp_http_client_set_header(client, "Content-Type", "application/json");
  if (!job.token.empty()) {
    esp_http_client_set_header(client, "Authorization", ("Bearer " + job.token).c_str());
  }
  esp_http_client_set_post_field(client, job.body.data(), static_cast<int>(job.body.size()));
  const bool isAnswered = esp_http_client_perform(client) == ESP_OK;
  const int status = isAnswered ? esp_http_client_get_status_code(client) : 0;
  esp_http_client_cleanup(client);
  return status > 0 ? static_cast<uint16_t>(status) : 0;
}

void run(void *) {
  job.http = post();
  stage = Stage::Ended;
  vTaskDelete(nullptr);
}

}  // namespace

bool ntfyNetSend(const std::string &url, const std::string &token, const std::string &body) {
  if (stage != Stage::Idle) {
    return false;
  }
  job = Job{url, token, body, 0};
  stage = Stage::Busy;
  if (xTaskCreate(run, "ntfy", kStack, nullptr, 1, nullptr) != pdPASS) {
    stage = Stage::Idle;
    return false;
  }
  return true;
}

bool ntfyNetEnded(uint16_t &http) {
  if (stage != Stage::Ended) {
    return false;
  }
  http = job.http;
  job = Job();
  stage = Stage::Idle;
  return true;
}

bool ntfyNetIsBusy() { return stage != Stage::Idle; }
