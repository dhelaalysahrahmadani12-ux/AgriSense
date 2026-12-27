/*
====================================================
 AGRISENSE SMART FARMING  (versi perbaikan)
 ESP32 38 PIN + FIREBASE + FLUTTER + RANDOM FOREST
====================================================
 Soil 1 GPIO34 | Soil 2 GPIO35 | DHT22 GPIO4 | LDR GPIO32 | Relay GPIO26 (aktif LOW)

 Prediksi AI ditulis ke /agrisense/ai_prediction oleh backend/agrisense_predictor.py.
 AUTO menyiram hanya bila SEMUA terpenuhi:
  - mode AUTO dipilih dari Flutter
  - ai_prediction segar (<=30 dtk), model_version & plant_id cocok
  - decision PERLU_SIRAM, confidence >= 90%, 2 konfirmasi dari sensor_timestamp berbeda
  - KEDUA sensor tanah terbaca kering, kalibrasi/ADC masuk akal
  - jeda >= 2 menit, pompa maks 3 detik, maks 2 siklus per boot

 Library: ArduinoJson v7+, DHT sensor library (Adafruit) + Adafruit Unified Sensor.
 Board: ESP32 Arduino core 2.x / 3.x.
====================================================
*/

#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <HTTPClient.h>
#include <ArduinoJson.h>
#include <DHT.h>
#include <Preferences.h>
#include <time.h>
#include <math.h>
#include "secrets.h"   // salin dari secrets.example.h

// ================= 1. WIFI DAN FIREBASE =================
const char* WIFI_SSID         = SECRET_WIFI_SSID;
const char* WIFI_PASSWORD     = SECRET_WIFI_PASSWORD;
const char* FIREBASE_EMAIL    = SECRET_FIREBASE_EMAIL;
const char* FIREBASE_PASSWORD = SECRET_FIREBASE_PASSWORD;
const char* API_KEY           = SECRET_FIREBASE_API_KEY;

const char* DB_URL =
  "https://agrisense-iot-d8342-default-rtdb."
  "asia-southeast1.firebasedatabase.app";

// ================= 2. PIN =================
#define SOIL1_PIN 34
#define SOIL2_PIN 35
#define DHT_PIN 4
#define LDR_PIN 32
#define RELAY_PIN 26
#define DHT_TYPE DHT22
#define RELAY_ON LOW
#define RELAY_OFF HIGH

// ================= 3. KALIBRASI TANAH =================
// Ukur ulang di media tanam asli (lihat README). Nilai ADC kering > basah.
const int SOIL1_DRY_ADC = 2000;
const int SOIL1_WET_ADC = 931;
const int SOIL2_DRY_ADC = 2035;
const int SOIL2_WET_ADC = 859;

// Batas kewajaran ADC 12-bit. Di luar ini = sensor lepas/korslet.
// (Pembacaan lebih kering dari titik kalibrasi tetap SAH: itu berarti sangat kering.)
const int SOIL_ADC_MIN_PLAUSIBLE = 50;
const int SOIL_ADC_MAX_PLAUSIBLE = 4050;

// ================= 4. KONFIGURASI AI / AUTO =================
// HARUS sama dengan model_version di model (.joblib) / ai_prediction.
const char* ACCEPTED_MODEL_VERSION = "RF_AGRISENSE_V1";

const bool ALLOW_MANUAL_PUMP = true;
const bool ALLOW_AUTO_PUMP = true;   // false = AUTO hanya simulasi (pompa tetap OFF)

const float AI_MIN_CONFIDENCE = 0.90f;
const uint8_t AUTO_CONFIRMATIONS_REQUIRED = 2;
const uint8_t AUTO_MAX_CYCLES_PER_BOOT = 2;

const float SOIL_DRY_THRESHOLD = 30.0f;   // kedua sensor < ini = kering
const float SOIL_WET_THRESHOLD = 60.0f;   // salah satu >= ini = blokir AUTO

const uint32_t MAX_PUMP_ON_MS = 3000;        // batas MANUAL
// --- AUTO: pompa menyala sampai tanah basah, dengan batas waktu keras ---
const uint32_t AUTO_PUMP_MAX_MS = 20000;     // batas keras AUTO (pengaman bila sensor tidak merespons)
const uint32_t PUMP_HARD_LIMIT_MS = 20000;   // tidak boleh dilampaui oleh perintah apa pun
const float SOIL_STOP_WET_PERCENT = 60.0f;   // pompa berhenti bila SALAH SATU sensor >= nilai ini
const uint32_t WET_CHECK_MS = 300;           // interval cek tanah saat pompa menyala
const uint8_t WET_HITS_REQUIRED = 3;         // harus basah 3 kali berturut-turut (anti noise)
const uint32_t PUMP_COOLDOWN_MS = 30000;
const uint32_t AUTO_INTERVAL_SEC = 120;

const int64_t DATA_MAX_AGE_MS = 30000;    // umur maks sensor & prediksi

// ================= 5. INTERVAL =================
const uint32_t LATEST_MS = 10000;
const uint32_t HISTORY_MS = 60000;
const uint32_t CONTROL_MS = 2000;
const uint32_t STATUS_MS = 10000;
const uint32_t AI_POLL_MS = 5000;
const uint32_t SCHEDULE_MS = 10000;

// ================= 6. VARIABEL GLOBAL =================
DHT dht(DHT_PIN, DHT_TYPE);
Preferences preferences;

String idToken = "";
String lastRequestId = "";
String currentMode = "MANUAL";
String statusNote = "AgriSense siap";

volatile bool pumpOn = false;
volatile bool pumpStoppedByGuard = false;
volatile bool pumpStopWhenWet = false;
volatile bool pumpStoppedByWet = false;
volatile uint32_t pumpStartMs = 0;
volatile uint32_t pumpDurationMs = MAX_PUMP_ON_MS;
volatile uint32_t lastPumpStopMs = 0;

uint32_t lastLatestMs = 0, lastHistoryMs = 0, lastControlMs = 0;
uint32_t lastStatusMs = 0, lastAiPollMs = 0, lastScheduleMs = 0;
uint32_t lastWifiTryMs = 0, lastNtpTryMs = 0, lastAuthTryMs = 0, lastAuthMs = 0;
uint32_t lastAutoWaterEpoch = 0;
uint32_t lastLatestSuccessMs = 0;
bool wifiConnecting = false;

int soil1ADC = 0, soil2ADC = 0, lightADC = 0;
float soil1Percent = 0, soil2Percent = 0;
float tempC = NAN, humidity = NAN;

bool sensorReady = false;            // DHT + LDR + tanah (dilaporkan ke Firebase)
bool soilCalibrationValid = false;   // hanya tanah (dipakai untuk keputusan siram)

int activePlantId = 0;
String activePlantName = "";
bool activePlantReady = false;

String aiDecision = "BELUM_TERSEDIA";
String aiModelVersion = "";
String aiReason = "";
float aiConfidence = 0;
int64_t lastAiSensorTimestamp = 0;

int autoNeedWaterCount = 0;
uint8_t autoCyclesThisBoot = 0;

// ================= 7. SENSOR TANAH =================
int readAdcAvg(int pin) {            // rata-rata 8 sampel meredam noise ADC ESP32
  long sum = 0;
  for (int i = 0; i < 8; i++) {
    sum += analogRead(pin);
    delayMicroseconds(200);
  }
  return (int)(sum / 8);
}

float soilPercent(int adc, int dry, int wet) {
  if (dry == wet) return 0.0f;
  float r = (float)(dry - adc) * 100.0f / (float)(dry - wet);
  return constrain(r, 0.0f, 100.0f);
}

bool soilAdcValid(int adc, int dry, int wet) {
  if (dry <= wet) return false;
  return adc >= SOIL_ADC_MIN_PLAUSIBLE && adc <= SOIL_ADC_MAX_PLAUSIBLE;
}

// Baca tanah saja (cepat). Dipanggil juga tepat sebelum keputusan AUTO.
void readSoil() {
  soil1ADC = readAdcAvg(SOIL1_PIN);
  soil2ADC = readAdcAvg(SOIL2_PIN);
  soil1Percent = soilPercent(soil1ADC, SOIL1_DRY_ADC, SOIL1_WET_ADC);
  soil2Percent = soilPercent(soil2ADC, SOIL2_DRY_ADC, SOIL2_WET_ADC);
  soilCalibrationValid =
    soilAdcValid(soil1ADC, SOIL1_DRY_ADC, SOIL1_WET_ADC) &&
    soilAdcValid(soil2ADC, SOIL2_DRY_ADC, SOIL2_WET_ADC);
}

void readSensors() {
  readSoil();
  lightADC = analogRead(LDR_PIN);
  tempC = dht.readTemperature();
  humidity = dht.readHumidity();

  sensorReady =
    soilCalibrationValid &&
    isfinite(tempC) && isfinite(humidity) &&
    tempC >= -20 && tempC <= 80 &&
    humidity >= 0 && humidity <= 100 &&
    lightADC >= 0 && lightADC <= 4095;

  if (!soilCalibrationValid) Serial.println("PERINGATAN: ADC TANAH TIDAK WAJAR (sensor lepas/korslet?)");
}

// Kedua sensor valid dan kering. DHT TIDAK dibutuhkan untuk keputusan siram.
bool soilNeedsWater() {
  if (!soilCalibrationValid) return false;
  return soil1Percent < SOIL_DRY_THRESHOLD && soil2Percent < SOIL_DRY_THRESHOLD;
}

bool soilMoistEnough() {
  return soil1Percent >= SOIL_WET_THRESHOLD || soil2Percent >= SOIL_WET_THRESHOLD;
}

// ================= 8. JAM WITA =================
bool clockReady() { return time(nullptr) >= 1700000000; }

String formatWita(time_t epoch) {
  if (epoch < 1700000000) return "BELUM SINKRON";
  struct tm waktu;
  localtime_r(&epoch, &waktu);
  char hasil[25];
  strftime(hasil, sizeof(hasil), "%d-%m-%Y %H:%M:%S", &waktu);
  return String(hasil);
}

void syncNtpIfNeeded() {
  if (WiFi.status() != WL_CONNECTED || clockReady()) return;
  uint32_t nowMs = millis();
  if (lastNtpTryMs != 0 && nowMs - lastNtpTryMs < 30000UL) return;
  lastNtpTryMs = nowMs;
  // configTzTime menjaga zona WITA (configTime(0,0,..) akan menimpa TZ ke UTC).
  configTzTime("WITA-8", "pool.ntp.org", "time.google.com");
  Serial.println("NTP: sinkronisasi waktu");
}

// ================= 9. COOLDOWN =================
uint32_t cooldownRemainingMs() {
  if (lastPumpStopMs == 0) return 0;
  uint32_t elapsed = millis() - lastPumpStopMs;
  return elapsed >= PUMP_COOLDOWN_MS ? 0 : PUMP_COOLDOWN_MS - elapsed;
}

uint32_t autoRemainingSeconds() {
  if (!clockReady()) return AUTO_INTERVAL_SEC;
  if (lastAutoWaterEpoch == 0) return 0;
  uint32_t nowEpoch = (uint32_t)time(nullptr);
  if (nowEpoch < lastAutoWaterEpoch) return AUTO_INTERVAL_SEC;
  uint32_t elapsed = nowEpoch - lastAutoWaterEpoch;
  return elapsed >= AUTO_INTERVAL_SEC ? 0 : AUTO_INTERVAL_SEC - elapsed;
}

// ================= 10. JADWAL AUTO (Serial) =================
void printAutoSchedule() {
  if (currentMode != "AUTO") return;
  Serial.println();
  Serial.println("====== JADWAL AUTO AGRISENSE ======");
  if (!clockReady()) {
    Serial.println("NTP BELUM SINKRON - AUTO MENUNGGU JAM VALID");
    return;
  }
  time_t now = time(nullptr);
  Serial.print("JAM WITA: "); Serial.println(formatWita(now));
  if (lastAutoWaterEpoch == 0) {
    Serial.println("Belum ada penyiraman AUTO tercatat");
  } else {
    uint32_t remaining = autoRemainingSeconds();
    Serial.print("AUTO TERAKHIR: "); Serial.println(formatWita((time_t)lastAutoWaterEpoch));
    Serial.print("PALING CEPAT AUTO: "); Serial.println(formatWita((time_t)(lastAutoWaterEpoch + AUTO_INTERVAL_SEC)));
    Serial.printf("SISA JEDA: %02lu:%02lu\n", (unsigned long)(remaining / 60), (unsigned long)(remaining % 60));
  }
  Serial.printf("SOIL 1: %.1f%% | SOIL 2: %.1f%%\n", soil1Percent, soil2Percent);
  Serial.printf("AI TERAKHIR: %s (%.0f%%) %s\n", aiDecision.c_str(), aiConfidence * 100.0f, aiReason.c_str());
  if (!soilCalibrationValid) Serial.println("STATUS: PERIKSA SENSOR TANAH");
  else if (!ALLOW_AUTO_PUMP) Serial.println("STATUS: AUTO SIMULASI, RELAY TERKUNCI");
  else Serial.println("STATUS: menunggu syarat penyiraman");
  Serial.println("==================================");
}

// ================= 11. KONTROL POMPA =================
void stopPump(const String& reason) {
  bool wasOn = pumpOn;
  digitalWrite(RELAY_PIN, RELAY_OFF);
  pumpOn = false;
  if (wasOn) lastPumpStopMs = millis();
  statusNote = reason;
  if (wasOn) {
    Serial.println("RELAY OFF");
    Serial.println(reason);
  }
}

bool startPump(uint32_t durationMs, bool stopWhenWet = false) {
  if (pumpOn) return false;
  if (WiFi.status() != WL_CONNECTED) {
    stopPump("Wi-Fi tidak terhubung");
    return false;
  }
  if (durationMs == 0) return false;
  if (durationMs > PUMP_HARD_LIMIT_MS) durationMs = PUMP_HARD_LIMIT_MS;

  pumpDurationMs = durationMs;
  pumpStartMs = millis();
  pumpStoppedByGuard = false;
  pumpStoppedByWet = false;
  pumpStopWhenWet = stopWhenWet;
  digitalWrite(RELAY_PIN, RELAY_ON);
  pumpOn = true;
  statusNote = "Pompa ON";

  Serial.println("======================");
  Serial.println("RELAY ON");
  Serial.printf("DURASI MAKS: %lu ms%s\n", (unsigned long)durationMs, stopWhenWet ? " (berhenti otomatis saat tanah basah)" : "");
  Serial.println("======================");
  return true;
}

// Task pengaman: berjalan tiap 20 ms, jadi tetap mematikan relay tepat waktu
// walau loop() sedang menunggu HTTP. Juga memantau tanah saat pompa AUTO menyala.
void pumpGuardTask(void* parameter) {
  uint32_t lastWetCheckMs = 0;
  uint8_t wetHits = 0;
  for (;;) {
    if (pumpOn) {
      bool timeout = millis() - pumpStartMs >= pumpDurationMs;
      bool wifiLost = WiFi.status() != WL_CONNECTED;
      bool wet = false;
      bool sensorBad = false;

      if (pumpStopWhenWet && millis() - lastWetCheckMs >= WET_CHECK_MS) {
        lastWetCheckMs = millis();
        int a1 = readAdcAvg(SOIL1_PIN);
        int a2 = readAdcAvg(SOIL2_PIN);
        sensorBad = !soilAdcValid(a1, SOIL1_DRY_ADC, SOIL1_WET_ADC) ||
                    !soilAdcValid(a2, SOIL2_DRY_ADC, SOIL2_WET_ADC);
        float p1 = soilPercent(a1, SOIL1_DRY_ADC, SOIL1_WET_ADC);
        float p2 = soilPercent(a2, SOIL2_DRY_ADC, SOIL2_WET_ADC);
        if (p1 >= SOIL_STOP_WET_PERCENT || p2 >= SOIL_STOP_WET_PERCENT) wetHits++;
        else wetHits = 0;
        wet = wetHits >= WET_HITS_REQUIRED;
      }

      if (timeout || wifiLost || wet || sensorBad) {
        digitalWrite(RELAY_PIN, RELAY_OFF);
        pumpOn = false;
        lastPumpStopMs = millis();
        pumpStoppedByGuard = true;
        if (wet) pumpStoppedByWet = true;
        wetHits = 0;
        if (wet) Serial.println("RELAY OFF - TANAH SUDAH BASAH");
        else if (sensorBad) Serial.println("RELAY OFF - SENSOR TANAH TIDAK WAJAR");
        else if (wifiLost) Serial.println("RELAY OFF - WIFI TERPUTUS");
        else Serial.println("RELAY OFF - BATAS WAKTU HABIS");
      }
    } else {
      wetHits = 0;
    }
    vTaskDelay(pdMS_TO_TICKS(20));
  }
}

// ================= 12. WIFI =================
void connectWifiIfNeeded() {
  if (WiFi.status() == WL_CONNECTED) {
    if (wifiConnecting) {
      Serial.println("WIFI TERHUBUNG");
      wifiConnecting = false;
    }
    return;
  }
  if (wifiConnecting && millis() - lastWifiTryMs < 20000UL) return;
  if (wifiConnecting) {
    WiFi.disconnect(false, false);
    wifiConnecting = false;
  }
  if (pumpOn) stopPump("Wi-Fi terputus");

  lastWifiTryMs = millis();
  wifiConnecting = true;
  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
  Serial.println("Menghubungkan Wi-Fi...");
}

// ================= 13. FIREBASE REST =================
bool requestFirebase(const String& path, const char* method, const String& payload,
                     String& response, int& code) {
  response = "";
  code = -1;
  if (WiFi.status() != WL_CONNECTED || idToken.isEmpty()) return false;

  WiFiClientSecure client;
  client.setInsecure();   // prototipe; produksi: validasi sertifikat TLS

  HTTPClient http;
  http.setConnectTimeout(6000);
  http.setTimeout(12000);

  String url = String(DB_URL) + "/agrisense/" + path + ".json?auth=" + idToken;
  if (!http.begin(client, url)) return false;
  http.addHeader("Content-Type", "application/json");

  if (strcmp(method, "GET") == 0) code = http.GET();
  else if (strcmp(method, "PUT") == 0) code = http.PUT(payload);
  else if (strcmp(method, "POST") == 0) code = http.POST(payload);
  else { http.end(); return false; }

  response = http.getString();
  http.end();
  if (code == 401) idToken = "";
  return code >= 200 && code < 300;
}

bool loginFirebase() {
  if (WiFi.status() != WL_CONNECTED) return false;
  lastAuthTryMs = millis();

  WiFiClientSecure client;
  client.setInsecure();
  HTTPClient http;
  http.setConnectTimeout(8000);
  http.setTimeout(16000);

  String url = String("https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=") + API_KEY;
  if (!http.begin(client, url)) return false;
  http.addHeader("Content-Type", "application/json");

  JsonDocument doc;
  doc["email"] = FIREBASE_EMAIL;
  doc["password"] = FIREBASE_PASSWORD;
  doc["returnSecureToken"] = true;
  String payload;
  serializeJson(doc, payload);

  int code = http.POST(payload);
  String response = http.getString();
  http.end();

  if (code != 200) {
    Serial.printf("LOGIN GAGAL HTTP %d\n", code);
    return false;
  }
  JsonDocument result;
  if (deserializeJson(result, response)) return false;
  idToken = result["idToken"].as<String>();
  if (idToken.isEmpty()) return false;
  lastAuthMs = millis();
  Serial.println("LOGIN FIREBASE BERHASIL");
  return true;
}

// ================= 14. JSON SENSOR =================
void fillSensors(JsonDocument& doc) {
  doc["device_id"] = "agrisense_01";
  doc["source"] = "ESP32";
  doc["soil1_adc"] = soil1ADC;
  doc["soil2_adc"] = soil2ADC;
  doc["soil1_percent_estimate"] = soil1Percent;
  doc["soil2_percent_estimate"] = soil2Percent;
  if (isnan(tempC)) doc["temperature_c"] = nullptr; else doc["temperature_c"] = tempC;
  if (isnan(humidity)) doc["air_humidity_percent"] = nullptr; else doc["air_humidity_percent"] = humidity;
  doc["light_adc"] = lightADC;
  doc["light_available"] = true;
  doc["light_sensor"] = "ldr_4pin_analog";
  doc["light_unit"] = "ADC";
  doc["calibration_status"] = soilCalibrationValid ? "TWO_POINT_RELATIVE_CALIBRATION" : "CALIBRATION_CHECK_REQUIRED";
  doc["sensor_valid"] = sensorReady;
  doc["soil_calibration_valid"] = soilCalibrationValid;
  doc["pump_command"] = pumpOn ? "ON" : "OFF";
  doc["pump_mode"] = currentMode;
}

String recommendation() {
  if (!soilCalibrationValid) return "PERIKSA_SENSOR";
  if (soilNeedsWater()) return "PERIKSA_KEBUTUHAN_AIR";
  return "PANTAU_TANAMAN";
}

void sendLatest() {
  readSensors();
  JsonDocument doc;
  fillSensors(doc);
  doc["recommendation"] = recommendation();
  doc["model_type"] = "RULE_BASED_PREVIEW; AI di /ai_prediction";
  doc["updated_at_ms"][".sv"] = "timestamp";

  String payload, response;
  int code;
  serializeJson(doc, payload);
  bool ok = requestFirebase("latest", "PUT", payload, response, code);
  if (ok) lastLatestSuccessMs = millis();

  Serial.printf("LATEST %s | ADC: %d %d | Tanah: %.1f%% %.1f%% | Suhu: %.1f | LDR: %d | HTTP: %d\n",
                ok ? "OK" : "GAGAL", soil1ADC, soil2ADC, soil1Percent, soil2Percent, tempC, lightADC, code);
}

// ================= 15. TANAMAN AKTIF & RIWAYAT =================
bool readActivePlant() {
  activePlantReady = false;
  activePlantId = 0;
  activePlantName = "";

  String response;
  int code;
  if (!requestFirebase("active_plant", "GET", "", response, code)) return false;

  JsonDocument doc;
  if (deserializeJson(doc, response)) return false;
  if (!doc["plant_id"].is<int>() || !doc["ready"].is<bool>()) return false;

  activePlantId = doc["plant_id"].as<int>();
  activePlantName = doc["plant_name"].as<String>();
  activePlantReady = doc["ready"].as<bool>() && activePlantId > 0;
  return true;
}

void sendHistory() {
  if (!readActivePlant() || !activePlantReady) {
    Serial.println("RIWAYAT: TANAMAN BELUM SIAP");
    return;
  }
  readSensors();
  JsonDocument doc;
  fillSensors(doc);
  doc["plant_id"] = activePlantId;
  doc["plant_name"] = activePlantName;
  doc["timestamp_ms"][".sv"] = "timestamp";
  doc["recommendation"] = recommendation();

  String payload, response;
  int code;
  serializeJson(doc, payload);
  bool ok = requestFirebase("device_history/" + String(activePlantId), "POST", payload, response, code);
  Serial.printf("RIWAYAT %s | %s | HTTP %d\n", ok ? "TERSIMPAN" : "GAGAL", activePlantName.c_str(), code);
}

// ================= 16. STATUS POMPA =================
void sendPumpStatus() {
  JsonDocument doc;
  doc["state"] = pumpOn ? "ON" : "OFF";
  doc["mode"] = currentMode;
  doc["note"] = statusNote;
  doc["manual_enabled"] = ALLOW_MANUAL_PUMP;
  doc["auto_enabled"] = ALLOW_AUTO_PUMP;
  doc["auto_confirmation_count"] = autoNeedWaterCount;
  doc["auto_cycles_this_boot"] = autoCyclesThisBoot;
  doc["recommendation"] = recommendation();
  doc["cooldown_remaining_ms"] = cooldownRemainingMs();
  doc["soil_calibration_valid"] = soilCalibrationValid;
  doc["clock_valid"] = clockReady();

  time_t now = time(nullptr);
  doc["clock_wita"] = formatWita(now);
  doc["auto_interval_sec"] = AUTO_INTERVAL_SEC;
  doc["auto_wait_remaining_sec"] = autoRemainingSeconds();
  doc["auto_last_watering_epoch_sec"] = lastAutoWaterEpoch;

  doc["ai_last_decision"] = aiDecision;
  doc["ai_last_confidence"] = aiConfidence;
  doc["ai_last_reason"] = aiReason;

  if (clockReady() && lastAutoWaterEpoch != 0 && (uint32_t)now >= lastAutoWaterEpoch) {
    uint32_t earliest = lastAutoWaterEpoch + AUTO_INTERVAL_SEC;
    doc["auto_earliest_next_epoch_sec"] = earliest;
    doc["auto_earliest_next_wita"] = formatWita((time_t)earliest);
  } else {
    doc["auto_earliest_next_epoch_sec"] = nullptr;
    doc["auto_earliest_next_wita"] = nullptr;
  }
  doc["updated_at_ms"][".sv"] = "timestamp";

  String payload, response;
  int code;
  serializeJson(doc, payload);
  bool ok = requestFirebase("pump_status", "PUT", payload, response, code);
  if (!ok) Serial.printf("PUMP_STATUS GAGAL HTTP %d\n", code);
}

// ================= 17. PERINTAH FLUTTER =================
bool freshCommand(int64_t createdAtMs) {
  time_t epoch = time(nullptr);
  if (epoch < 1700000000 || createdAtMs <= 0) return false;
  int64_t age = (int64_t)epoch * 1000LL - createdAtMs;
  return age >= -5000 && age <= 12000;
}

void pollControl() {
  String response;
  int code;
  if (!requestFirebase("control", "GET", "", response, code)) return;

  JsonDocument doc;
  if (deserializeJson(doc, response)) return;
  if (!doc["request_id"].is<const char*>()) return;

  String requestId = doc["request_id"].as<String>();
  if (requestId.isEmpty() || requestId == lastRequestId) return;

  String mode = doc["mode"].as<String>();
  String command = doc["command"].as<String>();
  int duration = doc["duration_ms"] | 0;
  int64_t createdAt = doc["created_at_ms"].as<int64_t>();

  lastRequestId = requestId;
  preferences.putString("lastreq", lastRequestId);

  Serial.println();
  Serial.println("====== CONTROL FLUTTER ======");
  Serial.println("MODE: " + mode);
  Serial.println("COMMAND: " + command);

  // OFF selalu boleh mematikan pompa.
  if (command == "OFF") {
    stopPump("Pompa OFF dari Flutter");
    if ((mode == "MANUAL" || mode == "AUTO") && freshCommand(createdAt)) {
      if (currentMode != mode) autoNeedWaterCount = 0;
      currentMode = mode;
      statusNote = "Pompa OFF; mode " + mode + " aktif";
      Serial.println("MODE BERHASIL: " + currentMode);
    } else if (mode == "MANUAL" || mode == "AUTO") {
      Serial.println("MODE DITOLAK: perintah kedaluwarsa / jam ESP32 belum sinkron (cek NTP)");
    }
    sendPumpStatus();
    return;
  }

  if (!freshCommand(createdAt)) {
    stopPump("Perintah kedaluwarsa");
    sendPumpStatus();
    return;
  }
  if (mode != "MANUAL" && mode != "AUTO") {
    stopPump("Mode tidak valid");
    sendPumpStatus();
    return;
  }
  if (command != "ON") {
    stopPump("Perintah tidak dikenal");
    sendPumpStatus();
    return;
  }

  if (mode == "AUTO") {
    currentMode = "AUTO";
    autoNeedWaterCount = 0;
    stopPump("AUTO dipilih; menunggu AI");
    sendPumpStatus();
    return;
  }

  currentMode = "MANUAL";
  if (!ALLOW_MANUAL_PUMP) statusNote = "MANUAL terkunci";
  else if (pumpOn) statusNote = "Pompa sedang ON";
  else if (duration < 1 || duration > (int)MAX_PUMP_ON_MS) statusNote = "Durasi tidak valid";
  else if (!readActivePlant() || !activePlantReady) statusNote = "Tanaman belum siap";
  else if (cooldownRemainingMs() > 0) statusNote = "Cooldown belum selesai";
  else startPump((uint32_t)duration);
  sendPumpStatus();
}

// ================= 18. PREDIKSI RANDOM FOREST =================
void pollAiPrediction() {
  if (currentMode != "AUTO" || pumpOn) return;

  if (WiFi.status() != WL_CONNECTED || idToken.isEmpty()) {
    autoNeedWaterCount = 0;
    return;
  }
  if (lastLatestSuccessMs == 0 || millis() - lastLatestSuccessMs > 30000UL) {
    autoNeedWaterCount = 0;
    Serial.println("AUTO: SENSOR TIDAK AKTUAL (kirim /latest gagal)");
    return;
  }

  String response;
  int code;
  if (!requestFirebase("ai_prediction", "GET", "", response, code)) {
    autoNeedWaterCount = 0;
    Serial.printf("AUTO: GAGAL BACA AI HTTP %d\n", code);
    return;
  }

  JsonDocument doc;
  if (deserializeJson(doc, response)) {
    autoNeedWaterCount = 0;
    return;
  }
  if (doc.isNull()) {
    autoNeedWaterCount = 0;
    Serial.println("AUTO: /ai_prediction KOSONG - jalankan agrisense_predictor.py");
    return;
  }

  String decision = doc["decision"].as<String>();
  String version = doc["model_version"].as<String>();
  String reason = doc["reason"].as<String>();
  int plantId = doc["plant_id"] | 0;
  float confidence = doc["confidence"] | 0.0f;
  int64_t sensorTs = doc["sensor_timestamp_ms"].as<int64_t>();
  int64_t predictionTs = doc["updated_at_ms"].as<int64_t>();

  // --- validasi waktu ---
  if (!clockReady()) {
    autoNeedWaterCount = 0;
    Serial.println("AUTO: JAM NTP BELUM VALID");
    return;
  }
  int64_t nowMs = (int64_t)time(nullptr) * 1000LL;
  int64_t sensorAge = nowMs - sensorTs;
  int64_t predAge = nowMs - predictionTs;
  if (sensorTs <= 0 || predictionTs <= 0 ||
      sensorAge < -5000 || sensorAge > DATA_MAX_AGE_MS ||
      predAge < -5000 || predAge > DATA_MAX_AGE_MS) {
    autoNeedWaterCount = 0;
    Serial.printf("AUTO: PREDIKSI/SENSOR KEDALUWARSA (umur sensor %lld ms, prediksi %lld ms)\n",
                  (long long)sensorAge, (long long)predAge);
    return;
  }

  // --- validasi tanaman ---
  if (!readActivePlant() || !activePlantReady || plantId != activePlantId) {
    autoNeedWaterCount = 0;
    Serial.printf("AUTO: TANAMAN TIDAK SESUAI (AI=%d, aktif=%d)\n", plantId, activePlantId);
    return;
  }

  // --- validasi model ---
  if (version != ACCEPTED_MODEL_VERSION) {
    autoNeedWaterCount = 0;
    Serial.println("AUTO: MODEL TIDAK COCOK");
    Serial.print("FIREBASE: "); Serial.println(version);
    Serial.print("ESP32: "); Serial.println(ACCEPTED_MODEL_VERSION);
    return;
  }

  // Satu sensor_timestamp hanya dihitung sekali.
  if (sensorTs <= lastAiSensorTimestamp) return;
  lastAiSensorTimestamp = sensorTs;

  aiDecision = decision;
  aiConfidence = confidence;
  aiModelVersion = version;
  aiReason = reason;

  Serial.println();
  Serial.println("====== PREDIKSI RANDOM FOREST ======");
  Serial.print("MODEL: "); Serial.println(version);
  Serial.print("HASIL: "); Serial.println(decision);
  Serial.printf("CONFIDENCE: %.2f%%\n", confidence * 100.0f);
  if (reason.length() && reason != "ok") { Serial.print("ALASAN: "); Serial.println(reason); }

  if (decision != "PERLU_SIRAM" || !isfinite(confidence) ||
      confidence < AI_MIN_CONFIDENCE || confidence > 1.0f) {
    autoNeedWaterCount = 0;
    Serial.println("AUTO: AI TIDAK MENGIZINKAN SIRAM");
    return;
  }

  if (autoNeedWaterCount < AUTO_CONFIRMATIONS_REQUIRED) autoNeedWaterCount++;
  Serial.printf("AUTO: KONFIRMASI %d/%d\n", autoNeedWaterCount, AUTO_CONFIRMATIONS_REQUIRED);
  if (autoNeedWaterCount < AUTO_CONFIRMATIONS_REQUIRED) return;

  // --- baca ulang tanah SEKARANG agar keputusan memakai data terbaru ---
  readSoil();

  if (!soilCalibrationValid) {
    autoNeedWaterCount = 0;
    statusNote = "AUTO: sensor tanah tidak valid";
    Serial.println("AUTO: DIBLOKIR - PERIKSA SENSOR TANAH");
    return;
  }
  if (soilMoistEnough()) {
    autoNeedWaterCount = 0;
    statusNote = "AUTO: tanah cukup lembap";
    Serial.println("AUTO: POMPA OFF - TANAH LEMBAP");
    return;
  }
  if (!soilNeedsWater()) {
    autoNeedWaterCount = 0;
    statusNote = "AUTO: kelembapan belum memenuhi syarat";
    Serial.printf("AUTO: POMPA OFF - TANAH BELUM KERING (%.1f%% / %.1f%%, perlu < %.0f%% keduanya)\n",
                  soil1Percent, soil2Percent, SOIL_DRY_THRESHOLD);
    return;
  }
  if (!ALLOW_AUTO_PUMP) {
    statusNote = "AUTO: AI valid, pompa dikunci untuk uji";
    Serial.println("AUTO: AI MENDETEKSI TANAH KERING");
    Serial.println("AUTO: POMPA TETAP OFF (MODE UJI)");
    return;
  }
  if (autoCyclesThisBoot >= AUTO_MAX_CYCLES_PER_BOOT) {
    statusNote = "AUTO: batas siklus per boot tercapai";
    Serial.println("AUTO: BATAS SIKLUS TERCAPAI (restart ESP32 untuk reset)");
    return;
  }
  if (cooldownRemainingMs() > 0) {
    Serial.println("AUTO: COOLDOWN BELUM SELESAI");
    return;
  }

  uint32_t nowEpoch = (uint32_t)time(nullptr);
  if (lastAutoWaterEpoch != 0 && nowEpoch < lastAutoWaterEpoch) {
    Serial.println("AUTO: JAM LEBIH AWAL DARI RIWAYAT");
    return;
  }
  uint32_t remaining = autoRemainingSeconds();
  if (remaining > 0) {
    Serial.printf("AUTO: SISA JEDA %02lu:%02lu\n", (unsigned long)(remaining / 60), (unsigned long)(remaining % 60));
    return;
  }

  // --- aktuasi fisik ---
  autoNeedWaterCount = 0;
  if (startPump(AUTO_PUMP_MAX_MS, true)) {
    lastAutoWaterEpoch = nowEpoch;
    preferences.putUInt("autoLast", lastAutoWaterEpoch);
    autoCyclesThisBoot++;
    statusNote = "AUTO: pompa dinyalakan";
    Serial.println("AUTO: POMPA DIAKTIFKAN");
    sendPumpStatus();
  }
}

// ================= 19. SETUP =================
void setup() {
  // Urutan penting: set pin OUTPUT dulu, baru tulis level (relay aktif LOW).
  pinMode(RELAY_PIN, OUTPUT);
  digitalWrite(RELAY_PIN, RELAY_OFF);

  Serial.begin(115200);
  delay(500);

  preferences.begin("agrisense", false);
  lastRequestId = preferences.getString("lastreq", "");
  lastAutoWaterEpoch = preferences.getUInt("autoLast", 0);

  pinMode(SOIL1_PIN, INPUT);
  pinMode(SOIL2_PIN, INPUT);
  pinMode(LDR_PIN, INPUT);
  analogReadResolution(12);
  dht.begin();

  xTaskCreatePinnedToCore(pumpGuardTask, "PumpGuard", 4096, nullptr, 3, nullptr, 1);

  setenv("TZ", "WITA-8", 1);
  tzset();

  WiFi.mode(WIFI_STA);
  connectWifiIfNeeded();

  Serial.println();
  Serial.println("==================================");
  Serial.println("AGRISENSE SMART FARMING");
  Serial.println("ESP32 + FIREBASE + FLUTTER + AI");
  Serial.println("==================================");
  Serial.print("MODEL: "); Serial.println(ACCEPTED_MODEL_VERSION);
  Serial.print("MANUAL: "); Serial.println(ALLOW_MANUAL_PUMP ? "DIIZINKAN" : "TERKUNCI");
  Serial.print("AUTO: "); Serial.println(ALLOW_AUTO_PUMP ? "DIIZINKAN" : "TERKUNCI");
  Serial.printf("AMBANG KERING: <%.0f%% (kedua sensor) | LEMBAP: >=%.0f%%\n", SOIL_DRY_THRESHOLD, SOIL_WET_THRESHOLD);
  Serial.printf("JEDA AUTO: 2 MENIT | POMPA AUTO: sampai basah (maks %lu dtk) | MANUAL maks 3 dtk | MAX 2 SIKLUS/BOOT\n", (unsigned long)(AUTO_PUMP_MAX_MS / 1000));
  Serial.println("RELAY DEFAULT: OFF | MODE AWAL: MANUAL (pilih AUTO dari Flutter)");
  Serial.println("==================================");
}

// ================= 20. LOOP =================
void loop() {
  if (pumpStoppedByGuard) {
    pumpStoppedByGuard = false;
    statusNote = "Pompa OFF otomatis oleh pengaman";
  }
  if (pumpStoppedByWet) {
    pumpStoppedByWet = false;
    statusNote = "Pompa OFF: tanah sudah basah";
    sendPumpStatus();
  }

  connectWifiIfNeeded();
  syncNtpIfNeeded();

  if (WiFi.status() == WL_CONNECTED) {
    bool needLogin = idToken.isEmpty() || millis() - lastAuthMs > 45UL * 60UL * 1000UL;
    bool mayRetry = lastAuthTryMs == 0 || millis() - lastAuthTryMs > 15000UL;
    if (needLogin && mayRetry) {
      if (lastAuthMs != 0 && millis() - lastAuthMs > 45UL * 60UL * 1000UL) idToken = "";
      loginFirebase();
    }
  }

  if (millis() - lastScheduleMs >= SCHEDULE_MS) {
    lastScheduleMs = millis();
    printAutoSchedule();
  }

  if (WiFi.status() == WL_CONNECTED && !idToken.isEmpty()) {
    if (millis() - lastControlMs >= CONTROL_MS) { lastControlMs = millis(); pollControl(); }
    if (millis() - lastLatestMs >= LATEST_MS)   { lastLatestMs = millis(); sendLatest(); }
    if (millis() - lastHistoryMs >= HISTORY_MS) { lastHistoryMs = millis(); sendHistory(); }
    if (millis() - lastStatusMs >= STATUS_MS)   { lastStatusMs = millis(); sendPumpStatus(); }
    if (millis() - lastAiPollMs >= AI_POLL_MS) {
      lastAiPollMs = millis();
      if (currentMode == "AUTO") pollAiPrediction();
    }
  }
  delay(40);
}
