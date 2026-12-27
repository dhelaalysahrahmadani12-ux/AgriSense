/*
====================================================
 AGRISENSE SMART FARMING
 ESP32 38 PIN + FIREBASE + FLUTTER + RANDOM FOREST
====================================================
 Soil 1 GPIO34 | Soil 2 GPIO35 | DHT22 GPIO4 | LDR GPIO32 | Relay GPIO26 (aktif LOW)

 POMPA MANUAL:
  - ON dari Flutter  -> pompa menyala TERUS (tanpa batas waktu) sampai tombol OFF ditekan.
  - Tidak peduli tanah kering/basah, tidak ada cooldown, tidak butuh AI.
  - Pengaman: Wi-Fi putus, atau /control tidak terbaca MANUAL_CONTROL_WATCHDOG_MS -> pompa mati.

 POMPA AUTO (mode AUTO dipilih dari Flutter):
  - MULAI bila tanah KERING (kedua sensor < SOIL_DRY_THRESHOLD) dan AI mengizinkan
    (PERLU_SIRAM, confidence >= 90%, 2 konfirmasi). AUTO_REQUIRE_AI=false -> tanpa syarat AI.
  - Setelah mulai: pompa NYALA terus selama tanah belum basah.
  - BERHENTI saat tanah BASAH (>= SOIL_STOP_WET_PERCENT), atau batas keselamatan AUTO_PUMP_MAX_MS,
    sensor tidak wajar, Wi-Fi putus, atau OFF dari Flutter.
  - Setelah berhenti, AUTO ISTIRAHAT AUTO_INTERVAL_SEC (2 menit), lalu menyala lagi bila tanah kering lagi.
  - Mode terakhir disimpan di flash: bila ESP32 restart, AUTO tetap aktif (RESTORE_MODE_AFTER_BOOT).
  - Perintah AUTO yang dikirim ulang oleh Flutter saat sudah AUTO diabaikan.

 PREDIKSI AI -> FLUTTER:
  - ESP32 membaca /agrisense/ai_prediction (ditulis agrisense_predictor.py) di SEMUA mode
    dan menyalinnya ke /agrisense/pump_status (field ai_*), jadi Flutter cukup membaca pump_status.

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
#include "secrets.h"   // berisi SECRET_WIFI_SSID, dst.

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
// Ukur ulang di media tanam asli. Nilai ADC kering > basah.
const int SOIL1_DRY_ADC = 2150;
const int SOIL1_WET_ADC = 931;
const int SOIL2_DRY_ADC = 2035;
const int SOIL2_WET_ADC = 859;

// Batas kewajaran ADC 12-bit. Di luar ini = sensor lepas/korslet.
const int SOIL_ADC_MIN_PLAUSIBLE = 50;
const int SOIL_ADC_MAX_PLAUSIBLE = 4050;

// ================= 4. KONFIGURASI AI / AUTO =================
// HARUS sama dengan model_version di model (.joblib) / ai_prediction.
const char* ACCEPTED_MODEL_VERSION = "RF_AGRISENSE_V1";

const bool ALLOW_MANUAL_PUMP = true;
const bool ALLOW_AUTO_PUMP = true;      // false = AUTO hanya simulasi (pompa tetap OFF)

const bool AUTO_REQUIRE_AI = true;      // true = AUTO butuh izin AI; false = cukup tanah kering
const float AI_MIN_CONFIDENCE = 0.90f;
const uint8_t AUTO_CONFIRMATIONS_REQUIRED = 2;
const bool RESTORE_MODE_AFTER_BOOT = true;   // true = mode terakhir (MANUAL/AUTO) dipulihkan setelah ESP32 restart
const uint8_t AUTO_MAX_CYCLES_PER_BOOT = 0;   // 0 = tanpa batas siklus

const float SOIL_DRY_THRESHOLD = 30.0f;   // kedua sensor < ini = kering (syarat MULAI AUTO)
const float SOIL_WET_THRESHOLD = 60.0f;   // salah satu >= ini = blokir MULAI AUTO

// ---- POMPA MANUAL: nyala sampai OFF ----
const uint32_t MANUAL_MAX_ON_MS = 0;               // 0 = TANPA batas waktu
const uint32_t MANUAL_CONTROL_WATCHDOG_MS = 30000; // pompa mati bila /control tidak terbaca selama ini (0 = nonaktif, tidak disarankan)

// ---- POMPA AUTO: nyala selama kering, berhenti saat basah ----
const uint32_t AUTO_PUMP_MAX_MS = 600000;    // batas keselamatan 1 sesi AUTO (2 menit)
const float SOIL_STOP_WET_PERCENT = 60.0f;   // AUTO berhenti bila tanah mencapai nilai ini
const bool WET_REQUIRES_BOTH_SENSORS = true; // true = KEDUA sensor harus basah; false = salah satu cukup
const uint32_t WET_CHECK_MS = 300;           // interval cek tanah saat AUTO menyala
const uint8_t WET_HITS_REQUIRED = 3;         // harus basah 3 kali berturut-turut (anti noise)
const uint32_t AUTO_MIN_ON_MS = 3000;        // cek "basah" baru berlaku setelah pompa AUTO menyala sekian ms

// ---- Estimasi volume (opsional, hanya informasi) ----
const float PUMP_ML_PER_SEC = 0.0f;          // hasil kalibrasi gelas ukur (mL/detik); 0 = belum dikalibrasi
const bool AUTO_USE_VOLUME_LIMIT = true;     // true = AUTO juga berhenti di TARGET_WATER_ML (perlu PUMP_ML_PER_SEC > 0)
const float TARGET_WATER_ML = 200.0f;

const uint32_t PUMP_COOLDOWN_MS = 30000;     // jeda setelah pompa mati (hanya berlaku untuk AUTO)
const uint32_t AUTO_INTERVAL_SEC = 60;      // jeda ISTIRAHAT setelah pompa AUTO BERHENTI sebelum boleh menyala lagi

const int64_t DATA_MAX_AGE_MS = 30000;       // umur maks sensor & prediksi
const int64_t COMMAND_MAX_AGE_MS = 15000;    // umur maks perintah Flutter

// ================= 5. INTERVAL =================
const uint32_t LATEST_MS = 10000;
const uint32_t HISTORY_MS = 60000;
const uint32_t CONTROL_MS = 1500;
const uint32_t STATUS_IDLE_MS = 5000;     // pump_status saat pompa OFF
const uint32_t STATUS_PUMP_MS = 2000;     // pump_status saat pompa ON
const uint32_t AI_POLL_MS = 5000;
const uint32_t SCHEDULE_MS = 10000;
const uint32_t PLANT_CACHE_MS = 15000;

// ================= 6. KODE ALASAN BERHENTI (dari task pengaman) =================
const uint8_t STOP_NONE = 0, STOP_WET = 1, STOP_SENSOR = 2, STOP_WIFI = 3,
              STOP_WATCHDOG = 4, STOP_VOLUME = 5, STOP_AUTO_LIMIT = 6, STOP_MANUAL_LIMIT = 7;

// ================= 7. VARIABEL GLOBAL =================
DHT dht(DHT_PIN, DHT_TYPE);
Preferences preferences;

String idToken = "";
String lastRequestId = "";
String currentMode = "MANUAL";
String statusNote = "AgriSense siap";

volatile bool pumpOn = false;
volatile bool pumpStoppedByGuard = false;
volatile uint8_t guardReason = STOP_NONE;
volatile bool pumpStopWhenWet = true;       // true = sesi AUTO
volatile bool pumpManualContinuous = true;  // true = sesi MANUAL kontinu
volatile uint32_t pumpStartMs = 0;
volatile uint32_t pumpDurationMs = 0;        // 0 = tanpa batas waktu
volatile uint32_t lastPumpStopMs = 0;
volatile uint32_t lastWateringDurationMs = 0;
volatile bool wateringRecorded = false;
volatile float sessionTargetMl = 0.0f;
volatile bool volumeLimited = false;
volatile uint32_t lastControlReadOkMs = 0;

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
uint32_t lastPlantReadMs = 0;

// ---- Hasil prediksi AI (ditampilkan ke Flutter lewat pump_status) ----
String aiDecision = "BELUM_TERSEDIA";
String aiModelVersion = "";
String aiReason = "";
String aiStatus = "BELUM_ADA";   // OK / KOSONG / KEDALUWARSA / TANAMAN_TIDAK_SESUAI / MODEL_TIDAK_COCOK / ...
float aiConfidence = 0;
float aiProbability = -1;        // probabilitas PERLU_SIRAM, -1 = tidak ada
int aiPlantId = 0;
int64_t aiSensorTs = 0;
int64_t aiAgeSec = -1;
bool aiUsable = false;           // lolos semua validasi untuk dipakai AUTO
int64_t lastAiSensorTimestamp = 0;

int autoNeedWaterCount = 0;
uint8_t autoCyclesThisBoot = 0;

// ================= 8. SENSOR TANAH =================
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

// ================= 9. JAM WITA =================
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

// ================= 10. COOLDOWN =================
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

// ================= 11. JADWAL AUTO (Serial) =================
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
  Serial.printf("AI: %s (%.0f%%) status=%s %s\n", aiDecision.c_str(), aiConfidence * 100.0f, aiStatus.c_str(), aiReason.c_str());
  if (!soilCalibrationValid) Serial.println("STATUS: PERIKSA SENSOR TANAH");
  else if (!ALLOW_AUTO_PUMP) Serial.println("STATUS: AUTO SIMULASI, RELAY TERKUNCI");
  else Serial.println("STATUS: menunggu syarat penyiraman");
  Serial.println("==================================");
}

// ================= 12. KONTROL POMPA =================
// Jeda AUTO dihitung dari saat sesi AUTO BERAKHIR (dan disimpan di flash,
// jadi tetap berlaku bila ESP32 restart).
void markAutoEnded() {
  if (!clockReady()) return;
  lastAutoWaterEpoch = (uint32_t)time(nullptr);
  preferences.putUInt("autoLast", lastAutoWaterEpoch);
}

void stopPump(const String& reason) {
  bool wasOn = pumpOn;
  digitalWrite(RELAY_PIN, RELAY_OFF);
  if (wasOn) {
    lastPumpStopMs = millis();
    lastWateringDurationMs = lastPumpStopMs - pumpStartMs;
    if (pumpStopWhenWet) markAutoEnded();
  }
  pumpOn = false;
  pumpManualContinuous = false;
  statusNote = reason;
  if (wasOn) {
    Serial.println("RELAY OFF");
    Serial.println(reason);
  }
}

// durationMs == 0  -> MANUAL kontinu (sampai OFF), hanya untuk mode MANUAL.
// durationMs  > 0  -> sesi AUTO dengan batas keselamatan; stopWhenWet = berhenti saat tanah basah.
bool startPump(uint32_t durationMs, bool stopWhenWet = false, float targetMl = 0.0f) {
  if (pumpOn) return false;
  if (WiFi.status() != WL_CONNECTED) {
    stopPump("Wi-Fi tidak terhubung");
    return false;
  }
  bool manualContinuous = (durationMs == 0);
  if (manualContinuous && (currentMode != "MANUAL" || stopWhenWet || targetMl != 0.0f)) return false;
  if (durationMs > AUTO_PUMP_MAX_MS) durationMs = AUTO_PUMP_MAX_MS;

  sessionTargetMl = 0.0f;
  volumeLimited = false;
  if (targetMl > 0.0f) {
    if (!isfinite(PUMP_ML_PER_SEC) || PUMP_ML_PER_SEC <= 0.0f || !isfinite(targetMl)) {
      statusNote = "Target/debit belum valid";
      return false;
    }
    float targetMs = 1000.0f * targetMl / PUMP_ML_PER_SEC;
    if (!isfinite(targetMs) || targetMs < 1.0f) return false;
    sessionTargetMl = targetMl;
    if (targetMs <= (float)durationMs) {
      durationMs = (uint32_t)targetMs;
      volumeLimited = true;
    }
  }

  pumpManualContinuous = manualContinuous;
  pumpDurationMs = manualContinuous ? MANUAL_MAX_ON_MS : durationMs;
  lastControlReadOkMs = millis();
  pumpStartMs = millis();
  lastWateringDurationMs = 0;
  wateringRecorded = true;
  pumpStoppedByGuard = false;
  guardReason = STOP_NONE;
  pumpStopWhenWet = stopWhenWet;
  digitalWrite(RELAY_PIN, RELAY_ON);
  pumpOn = true;
  statusNote = manualContinuous ? "Pompa ON (MANUAL, sampai OFF)" : "Pompa ON (AUTO)";

  Serial.println("======================");
  Serial.println("RELAY ON");
  if (manualContinuous) Serial.println("MANUAL KONTINU: nyala sampai tombol OFF ditekan");
  else Serial.printf("AUTO: nyala sampai tanah basah (batas keselamatan %lu ms)\n", (unsigned long)durationMs);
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
      bool timeout = pumpDurationMs > 0 && millis() - pumpStartMs >= pumpDurationMs;
      bool controlLost = pumpManualContinuous && MANUAL_CONTROL_WATCHDOG_MS > 0 &&
                         millis() - lastControlReadOkMs >= MANUAL_CONTROL_WATCHDOG_MS;
      bool wifiLost = WiFi.status() != WL_CONNECTED;
      bool wet = false;
      bool sensorBad = false;

      // Pemantauan tanah hanya untuk sesi AUTO.
      if (pumpStopWhenWet && millis() - pumpStartMs >= AUTO_MIN_ON_MS &&
          millis() - lastWetCheckMs >= WET_CHECK_MS) {
        lastWetCheckMs = millis();
        int a1 = readAdcAvg(SOIL1_PIN);
        int a2 = readAdcAvg(SOIL2_PIN);
        sensorBad = !soilAdcValid(a1, SOIL1_DRY_ADC, SOIL1_WET_ADC) ||
                    !soilAdcValid(a2, SOIL2_DRY_ADC, SOIL2_WET_ADC);
        float p1 = soilPercent(a1, SOIL1_DRY_ADC, SOIL1_WET_ADC);
        float p2 = soilPercent(a2, SOIL2_DRY_ADC, SOIL2_WET_ADC);
        bool wetNow = WET_REQUIRES_BOTH_SENSORS
                        ? (p1 >= SOIL_STOP_WET_PERCENT && p2 >= SOIL_STOP_WET_PERCENT)
                        : (p1 >= SOIL_STOP_WET_PERCENT || p2 >= SOIL_STOP_WET_PERCENT);
        if (wetNow) wetHits++;
        else wetHits = 0;
        wet = wetHits >= WET_HITS_REQUIRED;
      }

      if (timeout || wifiLost || controlLost || wet || sensorBad) {
        uint8_t reason = STOP_NONE;
        if (sensorBad) reason = STOP_SENSOR;
        else if (wifiLost) reason = STOP_WIFI;
        else if (controlLost) reason = STOP_WATCHDOG;
        else if (wet) reason = STOP_WET;
        else if (volumeLimited) reason = STOP_VOLUME;
        else if (pumpStopWhenWet) reason = STOP_AUTO_LIMIT;
        else reason = STOP_MANUAL_LIMIT;

        digitalWrite(RELAY_PIN, RELAY_OFF);
        lastPumpStopMs = millis();
        lastWateringDurationMs = lastPumpStopMs - pumpStartMs;
        guardReason = reason;
        pumpOn = false;
        pumpManualContinuous = false;
        pumpStoppedByGuard = true;
        wetHits = 0;
      }
    } else {
      wetHits = 0;
    }
    vTaskDelay(pdMS_TO_TICKS(20));
  }
}

const char* stopReasonText(uint8_t r) {
  switch (r) {
    case STOP_WET:          return "Pompa OFF: tanah sudah basah";
    case STOP_SENSOR:       return "Pompa OFF: sensor tanah tidak wajar";
    case STOP_WIFI:         return "Pompa OFF: Wi-Fi terputus";
    case STOP_WATCHDOG:     return "Pompa OFF: komunikasi Firebase terputus";
    case STOP_VOLUME:       return "Pompa OFF: target volume tercapai";
    case STOP_AUTO_LIMIT:   return "Pompa OFF: batas keselamatan AUTO tercapai";
    case STOP_MANUAL_LIMIT: return "Pompa OFF: batas waktu MANUAL habis";
    default:                return "Pompa OFF otomatis oleh pengaman";
  }
}

// ================= 13. WIFI =================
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

// ================= 14. FIREBASE REST =================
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

// ================= 15. JSON SENSOR =================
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

// ================= 16. TANAMAN AKTIF & RIWAYAT =================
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
  lastPlantReadMs = millis();
  return true;
}

// Versi cache: mengurangi permintaan HTTPS agar loop tetap cepat merespons tombol OFF.
bool readActivePlantCached() {
  if (lastPlantReadMs != 0 && millis() - lastPlantReadMs < PLANT_CACHE_MS) return activePlantReady;
  readActivePlant();
  return activePlantReady;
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

// ================= 17. STATUS POMPA + PREDIKSI AI (dibaca Flutter) =================
void sendPumpStatus() {
  JsonDocument doc;
  doc["state"] = pumpOn ? "ON" : "OFF";
  doc["mode"] = currentMode;
  doc["note"] = statusNote;
  const uint32_t elapsedMs = pumpOn ? millis() - pumpStartMs : lastWateringDurationMs;
  doc["watering_duration_ms"] = elapsedMs;
  doc["manual_continuous"] = pumpOn && pumpManualContinuous;
  doc["target_water_ml"] = nullptr;
  doc["remaining_water_ml"] = nullptr;
  if (wateringRecorded && sessionTargetMl > 0.0f && PUMP_ML_PER_SEC > 0.0f) {
    doc["target_water_ml"] = sessionTargetMl;
    doc["remaining_water_ml"] = fmaxf(0.0f, sessionTargetMl - PUMP_ML_PER_SEC * elapsedMs / 1000.0f);
  }
  doc["volume_method"] = "ESTIMASI_DEBIT_KALIBRASI";
  doc["volume_calibrated"] = PUMP_ML_PER_SEC > 0.0f;
  if (PUMP_ML_PER_SEC > 0.0f && wateringRecorded) {
    doc["estimated_water_ml"] = PUMP_ML_PER_SEC * elapsedMs / 1000.0f;
    doc["calibrated_flow_ml_per_sec"] = PUMP_ML_PER_SEC;
  } else {
    doc["estimated_water_ml"] = nullptr;
    doc["calibrated_flow_ml_per_sec"] = nullptr;
  }
  doc["manual_enabled"] = ALLOW_MANUAL_PUMP;
  doc["auto_enabled"] = ALLOW_AUTO_PUMP;
  doc["auto_confirmation_count"] = autoNeedWaterCount;
  doc["auto_cycles_this_boot"] = autoCyclesThisBoot;
  doc["recommendation"] = recommendation();
  doc["cooldown_remaining_ms"] = cooldownRemainingMs();
  doc["soil_calibration_valid"] = soilCalibrationValid;
  doc["soil1_percent"] = soil1Percent;
  doc["soil2_percent"] = soil2Percent;
  doc["soil_dry_threshold"] = SOIL_DRY_THRESHOLD;
  doc["soil_stop_wet_percent"] = SOIL_STOP_WET_PERCENT;
  doc["clock_valid"] = clockReady();

  time_t now = time(nullptr);
  doc["clock_wita"] = formatWita(now);
  doc["auto_interval_sec"] = AUTO_INTERVAL_SEC;
  doc["auto_wait_remaining_sec"] = autoRemainingSeconds();
  doc["auto_last_watering_epoch_sec"] = lastAutoWaterEpoch;

  // ---- Prediksi AI untuk Flutter ----
  doc["ai_last_decision"] = aiDecision;
  doc["ai_last_confidence"] = aiConfidence;
  doc["ai_last_reason"] = aiReason;
  doc["ai_status"] = aiStatus;                 // OK = prediksi valid & segar
  doc["ai_usable_for_auto"] = aiUsable;
  doc["ai_required_for_auto"] = AUTO_REQUIRE_AI;
  doc["ai_model_version"] = aiModelVersion;
  doc["ai_plant_id"] = aiPlantId;
  doc["ai_sensor_timestamp_ms"] = (int64_t)aiSensorTs;
  if (aiProbability >= 0.0f) doc["ai_probability_perlu_siram"] = aiProbability;
  else doc["ai_probability_perlu_siram"] = nullptr;
  if (aiAgeSec >= 0) doc["ai_age_sec"] = (int64_t)aiAgeSec;
  else doc["ai_age_sec"] = nullptr;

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
  lastStatusMs = millis();
}

// ================= 18. PERINTAH FLUTTER =================
bool freshCommand(int64_t createdAtMs) {
  time_t epoch = time(nullptr);
  if (epoch < 1700000000 || createdAtMs <= 0) return false;
  int64_t age = (int64_t)epoch * 1000LL - createdAtMs;
  return age >= -5000 && age <= COMMAND_MAX_AGE_MS;
}

void setMode(const String& m) {
  currentMode = m;
  preferences.putString("mode", m);
}

void pollControl() {
  String response;
  int code;
  if (!requestFirebase("control", "GET", "", response, code)) return;

  JsonDocument doc;
  if (deserializeJson(doc, response)) return;
  if (!doc["request_id"].is<const char*>()) return;

  String requestId = doc["request_id"].as<String>();
  if (requestId.isEmpty()) return;

  // Watchdog MANUAL: diperbarui setiap /control berhasil dibaca dan masih MANUAL + ON.
  if (doc["mode"].as<String>() == "MANUAL" && doc["command"].as<String>() == "ON") {
    lastControlReadOkMs = millis();
  }
  if (requestId == lastRequestId) return;

  String mode = doc["mode"].as<String>();
  String command = doc["command"].as<String>();
  int64_t createdAt = doc["created_at_ms"].as<int64_t>();

  lastRequestId = requestId;
  preferences.putString("lastreq", lastRequestId);

  Serial.println();
  Serial.println("====== CONTROL FLUTTER ======");
  Serial.println("MODE: " + mode);
  Serial.println("COMMAND: " + command);

  // OFF selalu mematikan pompa, tanpa syarat apa pun.
  if (command == "OFF") {
    stopPump("Pompa OFF dari Flutter");
    if ((mode == "MANUAL" || mode == "AUTO") && freshCommand(createdAt)) {
      if (currentMode != mode) autoNeedWaterCount = 0;
      setMode(mode);
      statusNote = "Pompa OFF; mode " + mode + " aktif";
      Serial.println("MODE BERHASIL: " + currentMode);
    } else if (mode == "MANUAL" || mode == "AUTO") {
      Serial.println("MODE DITOLAK: perintah kedaluwarsa / jam ESP32 belum sinkron (cek NTP)");
    }
    sendPumpStatus();
    return;
  }

  if (!freshCommand(createdAt)) {
    stopPump("Perintah kedaluwarsa / jam belum sinkron");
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
    // Perintah AUTO yang dikirim ulang saat sudah AUTO diabaikan, agar tidak
    // mematikan pompa yang sedang menyiram atau mengulang hitungan konfirmasi.
    if (currentMode == "AUTO") {
      statusNote = pumpOn ? "AUTO: pompa sedang menyiram" : "AUTO aktif; menunggu tanah kering";
      Serial.println("AUTO sudah aktif - perintah diabaikan");
      sendPumpStatus();
      return;
    }
    setMode("AUTO");
    autoNeedWaterCount = 0;
    stopPump("AUTO aktif; menunggu tanah kering");
    sendPumpStatus();
    return;
  }

  // MANUAL + ON: nyala terus sampai OFF. duration_ms dari Flutter diabaikan.
  // Tidak ada cooldown dan tidak butuh tanaman/AI untuk MANUAL.
  setMode("MANUAL");
  if (!ALLOW_MANUAL_PUMP) statusNote = "MANUAL terkunci";
  else if (pumpOn) statusNote = "Pompa sedang ON";
  else startPump(0, false, 0.0f);
  sendPumpStatus();
}

// ================= 19. PREDIKSI RANDOM FOREST =================
// Membaca /ai_prediction di SEMUA mode (untuk ditampilkan di Flutter).
// newSample = true bila sensor_timestamp lebih baru dari yang pernah dihitung.
void refreshAiPrediction(bool& newSample) {
  newSample = false;
  aiUsable = false;

  String response;
  int code;
  if (!requestFirebase("ai_prediction", "GET", "", response, code)) {
    aiStatus = "GAGAL_BACA";
    aiAgeSec = -1;
    Serial.printf("AI: GAGAL BACA HTTP %d\n", code);
    return;
  }

  JsonDocument doc;
  if (deserializeJson(doc, response)) {
    aiStatus = "JSON_RUSAK";
    return;
  }
  if (doc.isNull()) {
    aiDecision = "BELUM_TERSEDIA";
    aiConfidence = 0;
    aiProbability = -1;
    aiReason = "Predictor belum berjalan";
    aiStatus = "KOSONG";
    aiAgeSec = -1;
    Serial.println("AI: /ai_prediction KOSONG - jalankan agrisense_predictor.py");
    return;
  }

  String decision = doc["decision"].as<String>();
  String version = doc["model_version"].as<String>();
  String reason = doc["reason"].as<String>();
  int plantId = doc["plant_id"] | 0;
  float confidence = doc["confidence"] | 0.0f;
  float probability = doc["probability_perlu_siram"] | -1.0f;
  int64_t sensorTs = doc["sensor_timestamp_ms"].as<int64_t>();
  int64_t predictionTs = doc["updated_at_ms"].as<int64_t>();

  aiDecision = decision;
  aiConfidence = confidence;
  aiProbability = probability;
  aiReason = reason;
  aiModelVersion = version;
  aiPlantId = plantId;
  aiSensorTs = sensorTs;

  if (!clockReady()) {
    aiStatus = "JAM_BELUM_SINKRON";
    aiAgeSec = -1;
    return;
  }
  int64_t nowMs = (int64_t)time(nullptr) * 1000LL;
  int64_t sensorAge = nowMs - sensorTs;
  int64_t predAge = nowMs - predictionTs;
  aiAgeSec = predAge > 0 ? predAge / 1000 : 0;

  if (sensorTs <= 0 || predictionTs <= 0 ||
      sensorAge < -5000 || sensorAge > DATA_MAX_AGE_MS ||
      predAge < -5000 || predAge > DATA_MAX_AGE_MS) {
    aiStatus = "KEDALUWARSA";
    Serial.printf("AI: KEDALUWARSA (umur sensor %lld ms, prediksi %lld ms)\n", (long long)sensorAge, (long long)predAge);
    return;
  }
  readActivePlantCached();
  if (!activePlantReady || plantId != activePlantId) {
    aiStatus = "TANAMAN_TIDAK_SESUAI";
    Serial.printf("AI: TANAMAN TIDAK SESUAI (AI=%d, aktif=%d)\n", plantId, activePlantId);
    return;
  }
  if (version != ACCEPTED_MODEL_VERSION) {
    aiStatus = "MODEL_TIDAK_COCOK";
    Serial.printf("AI: MODEL TIDAK COCOK (Firebase=%s, ESP32=%s)\n", version.c_str(), ACCEPTED_MODEL_VERSION);
    return;
  }

  aiStatus = "OK";
  aiUsable = true;
  if (sensorTs > lastAiSensorTimestamp) {
    lastAiSensorTimestamp = sensorTs;
    newSample = true;
    Serial.printf("AI: %s | conf %.0f%% | alasan: %s\n", decision.c_str(), confidence * 100.0f, reason.c_str());
  }
}

// ================= 20. KEPUTUSAN AUTO =================
void autoTick(bool newSample) {
  if (lastLatestSuccessMs == 0 || millis() - lastLatestSuccessMs > 30000UL) {
    autoNeedWaterCount = 0;
    Serial.println("AUTO: SENSOR TIDAK AKTUAL (kirim /latest gagal)");
    return;
  }

  if (AUTO_REQUIRE_AI) {
    if (!aiUsable) {
      autoNeedWaterCount = 0;
      statusNote = "AUTO: AI tidak dapat dipakai (" + aiStatus + ")";
      return;
    }
    if (!newSample) return;   // satu sensor_timestamp hanya dihitung sekali
    if (aiDecision != "PERLU_SIRAM" || !isfinite(aiConfidence) ||
        aiConfidence < AI_MIN_CONFIDENCE || aiConfidence > 1.0f) {
      autoNeedWaterCount = 0;
      statusNote = "AUTO: AI menilai tidak perlu siram";
      return;
    }
  } else {
    readSoil();
    if (!soilNeedsWater()) {
      autoNeedWaterCount = 0;
      return;
    }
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
    statusNote = "AUTO: tanah belum cukup kering";
    Serial.printf("AUTO: POMPA OFF - TANAH BELUM KERING (%.1f%% / %.1f%%, perlu < %.0f%% keduanya)\n",
                  soil1Percent, soil2Percent, SOIL_DRY_THRESHOLD);
    return;
  }
  if (!ALLOW_AUTO_PUMP) {
    statusNote = "AUTO: tanah kering, pompa dikunci untuk uji";
    Serial.println("AUTO: TANAH KERING - POMPA TETAP OFF (MODE UJI)");
    return;
  }
  if (AUTO_MAX_CYCLES_PER_BOOT > 0 && autoCyclesThisBoot >= AUTO_MAX_CYCLES_PER_BOOT) {
    statusNote = "AUTO: batas siklus per boot tercapai";
    Serial.println("AUTO: BATAS SIKLUS TERCAPAI (restart ESP32 untuk reset)");
    return;
  }
  if (cooldownRemainingMs() > 0) {
    Serial.println("AUTO: COOLDOWN BELUM SELESAI");
    return;
  }

  uint32_t nowEpoch = (uint32_t)time(nullptr);
  if (!clockReady()) {
    Serial.println("AUTO: JAM NTP BELUM VALID");
    return;
  }
  if (lastAutoWaterEpoch != 0 && nowEpoch < lastAutoWaterEpoch) {
    Serial.println("AUTO: JAM LEBIH AWAL DARI RIWAYAT");
    return;
  }
  uint32_t remaining = autoRemainingSeconds();
  if (remaining > 0) {
    statusNote = "AUTO: istirahat setelah penyiraman";
    Serial.printf("AUTO: SISA JEDA %02lu:%02lu\n", (unsigned long)(remaining / 60), (unsigned long)(remaining % 60));
    return;
  }

  // --- aktuasi fisik: nyala sampai tanah basah (batas keselamatan AUTO_PUMP_MAX_MS) ---
  float targetMl = (AUTO_USE_VOLUME_LIMIT && PUMP_ML_PER_SEC > 0.0f) ? TARGET_WATER_ML : 0.0f;
  autoNeedWaterCount = 0;
  if (startPump(AUTO_PUMP_MAX_MS, true, targetMl)) {
    lastAutoWaterEpoch = nowEpoch;
    preferences.putUInt("autoLast", lastAutoWaterEpoch);
    if (autoCyclesThisBoot < 255) autoCyclesThisBoot++;
    statusNote = "AUTO: tanah kering, pompa dinyalakan";
    Serial.println("AUTO: POMPA DIAKTIFKAN");
    sendPumpStatus();
  }
}

void aiAndAutoTick() {
  if (WiFi.status() != WL_CONNECTED || idToken.isEmpty()) {
    autoNeedWaterCount = 0;
    return;
  }
  bool newSample = false;
  refreshAiPrediction(newSample);            // selalu, agar Flutter melihat prediksi di semua mode
  if (currentMode == "AUTO" && !pumpOn) autoTick(newSample);
}

// ================= 21. SETUP =================
void setup() {
  // Urutan penting: set pin OUTPUT dulu, baru tulis level (relay aktif LOW).
  pinMode(RELAY_PIN, OUTPUT);
  digitalWrite(RELAY_PIN, RELAY_OFF);

  Serial.begin(115200);
  delay(500);

  preferences.begin("agrisense", false);
  lastRequestId = preferences.getString("lastreq", "");
  lastAutoWaterEpoch = preferences.getUInt("autoLast", 0);
  if (RESTORE_MODE_AFTER_BOOT && preferences.getString("mode", "MANUAL") == "AUTO") {
    currentMode = "AUTO";
  }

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
  esp_reset_reason_t rr = esp_reset_reason();
  Serial.printf("ALASAN RESET: %d %s\n", (int)rr,
                rr == ESP_RST_BROWNOUT ? "(BROWNOUT: tegangan turun, pisahkan catu daya pompa!)" :
                rr == ESP_RST_POWERON ? "(power on)" : "");
  Serial.print("MODE AWAL: "); Serial.println(currentMode);
  Serial.print("MANUAL: "); Serial.println(ALLOW_MANUAL_PUMP ? "DIIZINKAN (nyala sampai OFF)" : "TERKUNCI");
  Serial.print("AUTO: "); Serial.println(ALLOW_AUTO_PUMP ? "DIIZINKAN" : "TERKUNCI");
  Serial.printf("AUTO MULAI: kedua sensor <%.0f%% | AUTO BERHENTI: >=%.0f%% (%s)\n",
                SOIL_DRY_THRESHOLD, SOIL_STOP_WET_PERCENT, WET_REQUIRES_BOTH_SENSORS ? "kedua sensor" : "salah satu");
  Serial.printf("AUTO butuh AI: %s | batas keselamatan %lu dtk/sesi | jeda antar-sesi %lu dtk\n",
                AUTO_REQUIRE_AI ? "YA" : "TIDAK", (unsigned long)(AUTO_PUMP_MAX_MS / 1000), (unsigned long)AUTO_INTERVAL_SEC);
  Serial.println("RELAY DEFAULT: OFF saat boot");
  Serial.println("==================================");
}

// ================= 22. LOOP =================
void loop() {
  if (pumpStoppedByGuard) {
    pumpStoppedByGuard = false;
    const char* text = stopReasonText(guardReason);
    statusNote = text;
    if (pumpStopWhenWet) markAutoEnded();
    Serial.print("RELAY OFF - "); Serial.println(text);
    if (WiFi.status() == WL_CONNECTED && !idToken.isEmpty()) sendPumpStatus();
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
    // /control paling prioritas agar tombol OFF cepat direspons.
    if (millis() - lastControlMs >= CONTROL_MS) { lastControlMs = millis(); pollControl(); }
    if (millis() - lastStatusMs >= (pumpOn ? STATUS_PUMP_MS : STATUS_IDLE_MS)) sendPumpStatus();
    if (millis() - lastLatestMs >= LATEST_MS)   { lastLatestMs = millis(); sendLatest(); }
    if (!pumpOn && millis() - lastHistoryMs >= HISTORY_MS) { lastHistoryMs = millis(); sendHistory(); }
    if (millis() - lastAiPollMs >= AI_POLL_MS)  { lastAiPollMs = millis(); aiAndAutoTick(); }
  }
  delay(40);
}