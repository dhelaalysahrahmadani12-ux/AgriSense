#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
AgriSense Predictor - penghubung antara model Random Forest dan ESP32.

Siklus: baca /agrisense/latest -> prediksi -> tulis /agrisense/ai_prediction.
ESP32 (mode AUTO) hanya mau menyiram bila node ai_prediction SEGAR (<=30 detik),
berasal dari sensor_timestamp_ms yang baru, plant_id cocok, model_version cocok,
decision=PERLU_SIRAM, dan confidence >= 0.90. Tanpa program ini, AUTO tidak akan
pernah jalan.

Program ini TIDAK mengirim perintah pompa. Keputusan akhir tetap di ESP32.

Jalankan (biarkan terus berjalan selama AUTO dipakai):
    python agrisense_predictor.py
    python agrisense_predictor.py --model models/agrisense_rf.joblib --interval 3
"""
from __future__ import annotations

import argparse
import math
import os
import sys
import time
from datetime import datetime
from pathlib import Path
from zoneinfo import ZoneInfo

import joblib
import pandas as pd

from agrisense_common import AUTH_URL, REFRESH_URL, FirebaseREST, get_credentials, is_number

HERE = Path(__file__).resolve().parent
WITA = ZoneInfo("Asia/Makassar")
PREDICTOR_VERSION = "agrisense_predictor_v1"

DECISION_WATER = "PERLU_SIRAM"
DECISION_OK = "TIDAK_PERLU_SIRAM"


def load_bundle(path: Path) -> dict:
    bundle = joblib.load(path)
    for key in ("model", "features", "plant_id", "model_version"):
        if key not in bundle:
            raise ValueError(f"Berkas model tidak lengkap, kunci '{key}' hilang. Latih ulang dengan train_model.py.")
    classes = list(bundle["model"].classes_)
    if 1 not in classes or 0 not in classes:
        raise ValueError("Model harus punya kelas 0 dan 1.")
    return bundle


def evaluate_features(latest: dict, bundle: dict, ood_margin: float):
    """Kembalikan (vektor_fitur | None, alasan_gagal | None)."""
    values = {}
    for f in bundle["features"]:
        v = latest.get(f)
        if not is_number(v):
            return None, f"FITUR_KOSONG:{f}"
        values[f] = float(v)
    if latest.get("soil_calibration_valid") is False:
        return None, "KALIBRASI_TANAH_TIDAK_VALID"
    ranges = bundle.get("feature_ranges") or {}
    for f, v in values.items():
        if f in ranges:
            lo, hi = ranges[f]
            pad = max(ood_margin * (hi - lo), 100.0 if f.endswith("_adc") else 2.0)
            if v < lo - pad or v > hi + pad:
                return values, f"DI_LUAR_RENTANG_LATIH:{f}={v:g} (latih {lo:g}-{hi:g})"
    return values, None


def build_payload(latest, active_plant, bundle, args):
    ts = int(float(latest["updated_at_ms"]))
    base = {
        "model_version": bundle["model_version"],
        "predictor": PREDICTOR_VERSION,
        "sensor_timestamp_ms": ts,
        "updated_at_ms": {".sv": "timestamp"},
    }
    plant_ok = (
        isinstance(active_plant, dict)
        and active_plant.get("ready") is True
        and isinstance(active_plant.get("plant_id"), (int, float))
        and int(active_plant["plant_id"]) > 0
    )
    plant_id = int(active_plant["plant_id"]) if plant_ok else 0
    base["plant_id"] = plant_id

    def blocked(decision, reason):
        base.update(decision=decision, confidence=0.0, reason=reason)
        return base

    if not plant_ok:
        return blocked("TANAMAN_BELUM_SIAP", "active_plant belum ready")
    if plant_id != int(bundle["plant_id"]) and not args.allow_plant_mismatch:
        return blocked("MODEL_BUKAN_UNTUK_TANAMAN_INI",
                       f"model plant_id={bundle['plant_id']}, tanaman aktif={plant_id}")

    values, problem = evaluate_features(latest, bundle, args.ood_margin)
    if problem:
        return blocked("DATA_TIDAK_VALID", problem)

    x = pd.DataFrame([values], columns=bundle["features"])
    proba = bundle["model"].predict_proba(x)[0]
    p_water = float(proba[list(bundle["model"].classes_).index(1)])
    decision = DECISION_WATER if p_water >= 0.5 else DECISION_OK
    confidence = p_water if decision == DECISION_WATER else 1.0 - p_water
    base.update(
        decision=decision,
        confidence=round(float(confidence), 4),
        probability_perlu_siram=round(p_water, 4),
        features=values,
        reason="ok",
    )
    return base


def add_volume(payload, latest, volume_bundle):
    payload.update(max_water_ml=200.0, predicted_water_ml=None,
                   allow_volume_auto_control=False,
                   volume_model_version="RULE_BASED_VOLUME_V1",
                   volume_method="ESTIMASI_BERDASARKAN_KELEMBAPAN")
    soil1 = latest.get("soil1_percent_estimate")
    soil2 = latest.get("soil2_percent_estimate")
    if not is_number(soil1) or not is_number(soil2):
        payload["volume_status"] = "SENSOR_TIDAK_VALID"
        return
    soil1, soil2 = float(soil1), float(soil2)
    if not (0 <= soil1 <= 100 and 0 <= soil2 <= 100):
        payload["volume_status"] = "SENSOR_TIDAK_VALID"
        return
    soil = (soil1 + soil2) / 2
    payload["average_soil_moisture"] = round(soil, 2)
    decision = payload.get("decision")
    if decision not in (DECISION_WATER, DECISION_OK):
        payload["volume_status"] = "KEPUTUSAN_AI_TIDAK_VALID"
        return
    ml = min(200.0, max(0.0, (60.0 - soil) / 60.0 * 200.0)) if decision == DECISION_WATER else 0.0
    payload.update(predicted_water_ml=round(ml, 2), volume_status="ESTIMASI_RULE_BASED")



def respond_to_request(fb, payload, last_request_id):

    try:

        request = fb.get("prediction_request")

        if not isinstance(request, dict):
            return last_request_id

        request_id = request.get("request_id")
        created_at = request.get("created_at_ms")

        if not isinstance(request_id, str):
            return last_request_id

        if not request_id:
            return last_request_id

        if request_id == last_request_id:
            return last_request_id

        if not is_number(created_at):
            return last_request_id

        request_age = (
            time.time() - float(created_at) / 1000.0
        )

        if not -5 <= request_age <= 45:
            print("Permintaan Flutter kedaluwarsa.")
            return last_request_id

        print("\nPermintaan prediksi Flutter diterima.")
        print("Request ID:", request_id)

        sensor_ts = payload["sensor_timestamp_ms"]

        if sensor_ts < float(created_at):
            print("Menunggu data sensor terbaru...")
            return last_request_id

        if payload["decision"] not in (
            "PERLU_SIRAM",
            "TIDAK_PERLU_SIRAM"
        ):
            print("Keputusan AI belum valid.")
            return last_request_id

        response = {
            "request_id": request_id,

            "decision": payload["decision"],

            "confidence": float(
                payload["confidence"]
            ),

            "predicted_water_ml": payload.get(
                "predicted_water_ml"
            ),

            "volume_status": payload.get(
                "volume_status"
            ),

            "sensor_timestamp_ms": sensor_ts,

            "updated_at_ms": {
                ".sv": "timestamp"
            }
        }

        fb.put("prediction_response", response)

        print("================================")
        print("PREDIKSI FLUTTER BERHASIL")
        print("================================")
        print("Keputusan:", response["decision"])
        print("Confidence:", response["confidence"])
        print("Volume:", response["predicted_water_ml"])
        print("Respons dikirim ke Firebase.")
        print("================================\n")

        return request_id

    except Exception as error:

        print("GAGAL MERESPONS FLUTTER:", error)

        return last_request_id



def main():
    ap = argparse.ArgumentParser(description="Layanan prediksi AgriSense -> Firebase")
    ap.add_argument("--model", default=str(HERE / "models" / "agrisense_rf.joblib"))
    ap.add_argument("--interval", type=float, default=3.0, help="Jeda pemeriksaan /latest (detik)")
    ap.add_argument("--max-age", type=float, default=25.0, help="Umur maksimum data sensor yang diprediksi (detik)")
    ap.add_argument("--ood-margin", type=float, default=0.10, help="Toleransi di luar rentang data latih (fraksi rentang)")
    ap.add_argument("--allow-plant-mismatch", action="store_true",
                    help="Izinkan model dipakai pada tanaman lain (TIDAK disarankan)")
    ap.add_argument("--dry-run", action="store_true", help="Hitung dan tampilkan, tanpa menulis ke Firebase")
    ap.add_argument("--once", action="store_true", help="Satu siklus lalu berhenti (untuk uji)")
    args = ap.parse_args()

    model_path = Path(args.model)
    if not model_path.exists():
        sys.exit(f"Model tidak ditemukan: {model_path}\nLatih dulu: python train_model.py")
    bundle = load_bundle(model_path)
    volume_bundle = None  # Volume rule-based; model lahan tidak digunakan.
    print(f"Model      : {bundle['model_version']} | tanaman id={bundle['plant_id']} {bundle.get('plant_name','')}")
    print(f"Fitur      : {bundle['features']} | data latih: {bundle.get('training_rows','?')} baris, {bundle.get('training_days','?')} hari")
    print("PASTIKAN ACCEPTED_MODEL_VERSION di firmware =", bundle["model_version"])
    if args.dry_run:
        print("MODE DRY-RUN: tidak menulis ke Firebase.")

    api_key, email, password, db_url = get_credentials()
    fb = FirebaseREST(api_key, email, password, db_url,
                      auth_url=os.getenv("FIREBASE_AUTH_URL", AUTH_URL),
                      refresh_url=os.getenv("FIREBASE_REFRESH_URL", REFRESH_URL))

    last_ts = None
    last_request_id = None
    plant, plant_at = None, 0.0
    fails = 0
    print("Berjalan. Tekan Ctrl+C untuk berhenti.\n")
    try:
        while True:
            t0 = time.monotonic()
            try:
                latest = fb.get("latest")
                if time.monotonic() - plant_at > 15 or plant is None:
                    plant, plant_at = fb.get("active_plant"), time.monotonic()
                fails = 0

                if not isinstance(latest, dict) or not is_number(latest.get("updated_at_ms")):
                    print("Menunggu data /latest dari ESP32...")
                else:
                    ts = int(float(latest["updated_at_ms"]))
                    age = time.time() - ts / 1000.0
                    if ts == last_ts:
                        pass
                    elif age > args.max_age or age < -5:
                        print(f"SKIP data tidak aktual (umur {age:.1f} dtk). ESP32 mati / jam laptop tidak sinkron?")
                    else:
                        payload = build_payload(latest, plant, bundle, args)
                        add_volume(payload, latest, volume_bundle)
                        print("Volume AI:", payload.get("predicted_water_ml", "belum tersedia"), payload["volume_status"])
                        if not args.dry_run:
                            fb.put("ai_prediction", payload)
                        last_ts = ts
                        if not args.dry_run:
                            last_request_id = respond_to_request(fb, payload, last_request_id)
                        stamp = datetime.now(WITA).strftime("%H:%M:%S")
                        print(f"[{stamp}] {payload['decision']:<30} conf={payload['confidence']:.2f} "
                              f"| {payload.get('reason')} | umur sensor {age:.1f} dtk")
            except KeyboardInterrupt:
                raise
            except Exception as exc:  # jaringan putus, dll: coba lagi
                fails += 1
                print(f"GANGGUAN ({type(exc).__name__}): {exc}")
                time.sleep(min(30, 2 * fails))
            if args.once:
                break
            time.sleep(max(0.0, args.interval - (time.monotonic() - t0)))
    except KeyboardInterrupt:
        print("\nDihentikan. Data AI akan menjadi basi; AUTO tidak memulai sesi baru dari prediksi basi.")


if __name__ == "__main__":
    main()