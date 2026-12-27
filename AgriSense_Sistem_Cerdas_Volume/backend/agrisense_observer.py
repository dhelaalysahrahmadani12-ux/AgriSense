#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
AgriSense Real-Time Observer
Mengambil /agrisense/latest dari Firebase dan menyimpan CSV lokal.
Tidak mengirim perintah ke ESP32 dan tidak mengendalikan pompa.
Data CSV dipakai untuk kalibrasi dan pelatihan ulang (train_model.py / notebook Colab).
"""

from __future__ import annotations

import argparse
import csv
import sys
import time
from datetime import datetime
from pathlib import Path
from zoneinfo import ZoneInfo

from agrisense_common import DB_URL_DEFAULT, FirebaseREST, get_credentials, is_number

WITA = ZoneInfo("Asia/Makassar")

CSV_COLUMNS = [
    "waktu_wita",
    "timestamp_ms",
    "fase",
    "plant_id",
    "plant_name",
    "soil1_adc",
    "soil2_adc",
    "soil1_percent",
    "soil2_percent",
    "temperature_c",
    "humidity_percent",
    "air_humidity_percent",
    "light_adc",
    "calibration_valid",
    "calibration_status",
    "sensor_valid",
    "pump_mode",
    "pump_command",
    "pump_status_state",
]


def safe_float(value):
    return float(value) if is_number(value) else None


def normalize_existing_csv(csv_path: Path):
    """Load existing rows and rewrite to the current compatible column layout."""
    if not csv_path.exists():
        return [], set()

    with csv_path.open("r", newline="", encoding="utf-8-sig") as file:
        reader = csv.DictReader(file)
        old_rows = list(reader)

    normalized = []
    seen = set()
    for old in old_rows:
        ts = old.get("timestamp_ms")
        try:
            ts_int = int(float(ts))
        except (TypeError, ValueError):
            continue
        row = {column: old.get(column, "") for column in CSV_COLUMNS}
        row["timestamp_ms"] = ts_int
        # Compatibility with older CSVs that only had humidity_percent.
        if not row["air_humidity_percent"]:
            row["air_humidity_percent"] = row["humidity_percent"]
        if not row["humidity_percent"]:
            row["humidity_percent"] = row["air_humidity_percent"]
        normalized.append(row)
        seen.add(ts_int)

    with csv_path.open("w", newline="", encoding="utf-8-sig") as file:
        writer = csv.DictWriter(file, fieldnames=CSV_COLUMNS)
        writer.writeheader()
        writer.writerows(normalized)
    return normalized, seen


def append_csv(csv_path: Path, row: dict, write_header: bool):
    csv_path.parent.mkdir(parents=True, exist_ok=True)
    with csv_path.open("a", newline="", encoding="utf-8-sig") as file:
        writer = csv.DictWriter(file, fieldnames=CSV_COLUMNS)
        if write_header:
            writer.writeheader()
        writer.writerow(row)


def validate_safe_state(latest: dict, pump: dict):
    """Fail closed: stop unless both Firebase records report MANUAL and OFF."""
    latest_mode = str(latest.get("pump_mode", "")).upper()
    latest_command = str(latest.get("pump_command", "")).upper()
    pump_mode = str(pump.get("mode", "")).upper() if isinstance(pump, dict) else ""
    pump_state = str(pump.get("state", "")).upper() if isinstance(pump, dict) else ""

    if latest_mode != "MANUAL" or latest_command != "OFF":
        raise RuntimeError(
            "Observasi dihentikan demi keamanan. Data /latest harus "
            "menunjukkan pump_mode=MANUAL dan pump_command=OFF."
        )
    if pump_mode != "MANUAL" or pump_state != "OFF":
        raise RuntimeError(
            "Observasi dihentikan demi keamanan. Data /pump_status harus "
            "menunjukkan mode=MANUAL dan state=OFF."
        )


def make_row(latest: dict, active_plant, phase: str, pump: dict):
    timestamp_ms = int(float(latest["updated_at_ms"]))
    soil1_adc = safe_float(latest.get("soil1_adc"))
    soil2_adc = safe_float(latest.get("soil2_adc"))
    temperature = safe_float(latest.get("temperature_c"))
    humidity = safe_float(latest.get("air_humidity_percent"))
    light_adc = safe_float(latest.get("light_adc"))

    adc_valid = (
        soil1_adc is not None and soil2_adc is not None
        and 0 <= soil1_adc <= 4095 and 0 <= soil2_adc <= 4095
    )
    env_valid = (
        temperature is not None and -20 <= temperature <= 80
        and humidity is not None and 0 <= humidity <= 100
        and light_adc is not None and 0 <= light_adc <= 4095
    )
    computed_sensor_valid = bool(adc_valid and env_valid)

    upstream_sensor_valid = latest.get("sensor_valid")
    if isinstance(upstream_sensor_valid, bool):
        sensor_valid = upstream_sensor_valid and computed_sensor_valid
    else:
        sensor_valid = computed_sensor_valid

    calibration_flag = latest.get("soil_calibration_valid")
    if not isinstance(calibration_flag, bool):
        calibration_flag = ""

    plant_id = ""
    plant_name = ""
    if isinstance(active_plant, dict):
        plant_id = active_plant.get("plant_id", "")
        plant_name = active_plant.get("plant_name", active_plant.get("name", ""))

    humidity_value = humidity if humidity is not None else ""
    return {
        "waktu_wita": datetime.fromtimestamp(
            timestamp_ms / 1000, WITA
        ).strftime("%Y-%m-%d %H:%M:%S"),
        "timestamp_ms": timestamp_ms,
        "fase": phase,
        "plant_id": plant_id,
        "plant_name": plant_name,
        "soil1_adc": soil1_adc if soil1_adc is not None else "",
        "soil2_adc": soil2_adc if soil2_adc is not None else "",
        "soil1_percent": safe_float(latest.get("soil1_percent_estimate"))
            if is_number(latest.get("soil1_percent_estimate")) else "",
        "soil2_percent": safe_float(latest.get("soil2_percent_estimate"))
            if is_number(latest.get("soil2_percent_estimate")) else "",
        "temperature_c": temperature if temperature is not None else "",
        "humidity_percent": humidity_value,
        "air_humidity_percent": humidity_value,
        "light_adc": light_adc if light_adc is not None else "",
        "calibration_valid": calibration_flag,
        "calibration_status": latest.get("calibration_status", ""),
        "sensor_valid": sensor_valid,
        "pump_mode": latest.get("pump_mode", ""),
        "pump_command": latest.get("pump_command", ""),
        "pump_status_state": pump.get("state", "") if isinstance(pump, dict) else "",
    }


def main():
    parser = argparse.ArgumentParser(
        description="Observasi sensor AgriSense dari Firebase ke CSV lokal."
    )
    parser.add_argument(
        "--phase", choices=["kering", "dibasahi_manual", "basah"],
        required=True, help="Fase pengamatan yang sedang dilakukan."
    )
    parser.add_argument(
        "--samples", type=int, default=180,
        help="Target total data unik pada CSV fase ini (default: 180)."
    )
    parser.add_argument(
        "--interval", type=float, default=10,
        help="Jeda antar pemeriksaan Firebase dalam detik (default: 10)."
    )
    parser.add_argument(
        "--max-age", type=float, default=30,
        help="Umur maksimum data Firebase agar diterima (default: 30 detik)."
    )
    parser.add_argument(
        "--max-runtime-minutes", type=float, default=90,
        help="Batas waktu proses untuk mencegah program berjalan tanpa akhir."
    )
    parser.add_argument(
        "--fresh", action="store_true",
        help="Mulai CSV fase ini dari nol (menghapus data lama setelah konfirmasi)."
    )
    parser.add_argument(
        "--output", default="hasil_observasi",
        help="Folder penyimpanan CSV (default: hasil_observasi)."
    )
    args = parser.parse_args()

    if args.samples < 1 or args.interval <= 0 or args.max_age <= 0:
        parser.error("samples, interval, dan max-age harus lebih dari nol.")

    out_dir = Path(args.output)
    out_dir.mkdir(parents=True, exist_ok=True)
    csv_path = out_dir / f"observasi_agrisense_{args.phase}.csv"

    if args.fresh and csv_path.exists():
        answer = input(f"Yakin menghapus dan memulai ulang {csv_path}? ketik HAPUS: ")
        if answer.strip().upper() != "HAPUS":
            print("Dibatalkan; file lama tidak diubah.")
            return

    rows, seen = normalize_existing_csv(csv_path)
    if args.fresh:
        rows, seen = [], set()
        with csv_path.open("w", newline="", encoding="utf-8-sig") as file:
            csv.DictWriter(file, fieldnames=CSV_COLUMNS).writeheader()

    if len(rows) >= args.samples:
        print(f"CSV sudah memiliki {len(rows)} data unik (target {args.samples}).")
        print("Gunakan --fresh jika memang ingin mengulang dari awal.")
        print("File:", csv_path.resolve())
        return

    api_key, email, password, db_url = get_credentials()
    firebase = FirebaseREST(api_key, email, password, db_url)

    active_plant = firebase.get("active_plant")
    print("Tanaman aktif:", active_plant)
    print("Fase:", args.phase)
    print("Target data unik:", args.samples)
    print("Interval:", args.interval, "detik")
    print("File autosave:", csv_path.resolve())
    print("POMPA WAJIB OFF | MODE WAJIB MANUAL")
    print("Tekan Ctrl+C untuk berhenti; data yang sudah masuk tetap tersimpan.\n")

    start_time = time.monotonic()
    last_timestamp = None
    new_samples = 0
    skipped_stale = 0
    skipped_duplicate = 0
    header_needed = not csv_path.exists() or csv_path.stat().st_size == 0

    try:
        while len(seen) < args.samples:
            if (time.monotonic() - start_time) > args.max_runtime_minutes * 60:
                print("\nBatas waktu tercapai. CSV parsial sudah tersimpan.")
                break

            cycle_start = time.monotonic()
            latest = firebase.get("latest")
            pump = firebase.get("pump_status")

            if not isinstance(latest, dict):
                print("SKIP: /latest kosong atau bukan objek.")
            else:
                validate_safe_state(latest, pump)

                ts = latest.get("updated_at_ms")
                if not is_number(ts):
                    print("SKIP: updated_at_ms tidak valid.")
                else:
                    ts = int(float(ts))
                    age = (time.time() * 1000 - ts) / 1000

                    if age < -5 or age > args.max_age:
                        skipped_stale += 1
                        print(
                            f"SKIP data basi/jam tidak sinkron | "
                            f"umur {age:.1f} detik | basi dilewati {skipped_stale}"
                        )
                    elif ts in seen or ts == last_timestamp:
                        skipped_duplicate += 1
                        print(
                            f"Menunggu data baru | duplikat dilewati {skipped_duplicate} "
                            f"| umur {age:.1f} detik"
                        )
                    else:
                        row = make_row(latest, active_plant, args.phase, pump)
                        append_csv(csv_path, row, header_needed)
                        header_needed = False
                        seen.add(ts)
                        last_timestamp = ts
                        new_samples += 1
                        print(
                            f"[{len(seen)}/{args.samples}] "
                            f"{row['waktu_wita']} | "
                            f"ADC {row['soil1_adc']} / {row['soil2_adc']} | "
                            f"sensor_valid={row['sensor_valid']} | "
                            f"kalibrasi_flag="
                            f"{row['calibration_valid'] if row['calibration_valid'] != '' else 'tidak dikirim ESP32'} "
                            f"| pompa OFF / MANUAL"
                        )

            elapsed = time.monotonic() - cycle_start
            time.sleep(max(0.0, args.interval - elapsed))

    except KeyboardInterrupt:
        print("\nObservasi dihentikan dengan Ctrl+C.")
    except Exception as exc:
        print(f"\nOBSERVASI DIHENTIKAN: {type(exc).__name__}: {exc}")
        print("Data yang telah tersimpan tetap ada.")
    finally:
        print("\nSelesai.")
        print("Total data unik di CSV:", len(seen))
        print("Data baru pada sesi ini:", new_samples)
        print("Data basi dilewati:", skipped_stale)
        print("Timestamp duplikat dilewati:", skipped_duplicate)
        print("Lokasi CSV:", csv_path.resolve())


if __name__ == "__main__":
    main()
