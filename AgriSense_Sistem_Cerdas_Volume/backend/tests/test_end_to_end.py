# -*- coding: utf-8 -*-
"""Uji ujung-ke-ujung predictor terhadap Firebase palsu.
Jalankan dari folder backend:  python tests/test_end_to_end.py"""
import os, sys, time, subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT)); sys.path.insert(0, str(ROOT / "tests"))
import fake_firebase as fb

MODEL = ROOT / "models" / "_test_model.joblib"
subprocess.run([sys.executable, str(ROOT / "train_model.py"), "--out", str(MODEL)], check=True, capture_output=True)

srv = fb.start()
port = srv.server_address[1]
env = dict(os.environ, FIREBASE_API_KEY="k", FIREBASE_EMAIL="e@x", FIREBASE_PASSWORD="p",
           FIREBASE_DB_URL=f"http://127.0.0.1:{port}",
           FIREBASE_AUTH_URL=f"http://127.0.0.1:{port}/signInWithPassword",
           FIREBASE_REFRESH_URL=f"http://127.0.0.1:{port}/token")


def run_case(name, latest, plant, expect_decision, min_conf=None, extra=None):
    fb.DB.clear()
    latest = dict(latest, updated_at_ms=int(time.time() * 1000))
    fb.DB["agrisense"] = {"latest": latest, "active_plant": plant}
    r = subprocess.run([sys.executable, str(ROOT / "agrisense_predictor.py"), "--model", str(MODEL), "--once"],
                       env=env, capture_output=True, text=True, cwd=ROOT, timeout=60)
    pred = fb.DB["agrisense"].get("ai_prediction")
    ok = pred is not None and pred["decision"] == expect_decision
    if ok and min_conf is not None:
        ok = pred["confidence"] >= min_conf
    if ok:  # kontrak dengan firmware ESP32
        ok = (pred["model_version"] == "RF_AGRISENSE_V1" and isinstance(pred["plant_id"], int)
              and isinstance(pred["confidence"], (int, float)) and 0 <= pred["confidence"] <= 1
              and pred["sensor_timestamp_ms"] == latest["updated_at_ms"]
              and isinstance(pred["updated_at_ms"], int) and abs(pred["updated_at_ms"] - time.time() * 1000) < 5000)
    print(("LULUS " if ok else "GAGAL ") + name, "->", pred and (pred["decision"], pred["confidence"], pred.get("reason")))
    if not ok:
        print(r.stdout, r.stderr)
    return ok


PLANT2 = {"plant_id": 2, "plant_name": "Cabai Pot 1", "ready": True}
results = [
    run_case("tanah kering (ADC tinggi)", {"soil1_adc": 1750, "soil2_adc": 1880}, PLANT2, "PERLU_SIRAM", 0.9),
    run_case("tanah basah (ADC rendah)", {"soil1_adc": 750, "soil2_adc": 880}, PLANT2, "TIDAK_PERLU_SIRAM", 0.9),
    run_case("ADC di luar rentang latih (sensor lepas)", {"soil1_adc": 4095, "soil2_adc": 4095}, PLANT2, "DATA_TIDAK_VALID"),
    run_case("kalibrasi tidak valid dari ESP32", {"soil1_adc": 1750, "soil2_adc": 1880, "soil_calibration_valid": False}, PLANT2, "DATA_TIDAK_VALID"),
    run_case("fitur kosong", {"soil1_adc": 1750}, PLANT2, "DATA_TIDAK_VALID"),
    run_case("tanaman aktif beda dengan model", {"soil1_adc": 1750, "soil2_adc": 1880}, {"plant_id": 1, "ready": True}, "MODEL_BUKAN_UNTUK_TANAMAN_INI"),
    run_case("tanaman belum ready", {"soil1_adc": 1750, "soil2_adc": 1880}, {"plant_id": 2, "ready": False}, "TANAMAN_BELUM_SIAP"),
]
MODEL.unlink(missing_ok=True)
print(f"\n{sum(results)}/{len(results)} uji lulus")
sys.exit(0 if all(results) else 1)
