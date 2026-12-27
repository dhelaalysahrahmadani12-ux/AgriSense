#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Melatih Random Forest AgriSense dari CSV berlabel dan menyimpan model.

Contoh:
    python train_model.py
    python train_model.py --labeled hasil_observasi/template_label_observasi_terisi.csv
    python train_model.py --features soil1_adc soil2_adc temperature_c air_humidity_percent light_adc

Format model (.joblib) sama dengan notebook Colab, sehingga agrisense_predictor.py
dapat memakai model dari keduanya.

CATATAN FITUR: default hanya memakai ADC tanah. Pada dataset satu hari, suhu,
kelembapan udara, dan cahaya hanya berubah mengikuti jam pengamatan, sehingga
model mudah belajar korelasi palsu (mis. "cahaya rendah = tanah basah").
"""
from __future__ import annotations

import argparse
import sys
from datetime import datetime, timezone
from pathlib import Path

import joblib
import numpy as np
import pandas as pd
from sklearn.ensemble import RandomForestClassifier
from sklearn.metrics import balanced_accuracy_score, classification_report, confusion_matrix
from sklearn.model_selection import GroupKFold, cross_val_predict

HERE = Path(__file__).resolve().parent
MODEL_VERSION_DEFAULT = "RF_AGRISENSE_V1"   # HARUS sama dengan ACCEPTED_MODEL_VERSION di firmware
DEFAULT_FEATURES = ["soil1_adc", "soil2_adc"]
ALL_FEATURES = ["soil1_adc", "soil2_adc", "temperature_c", "air_humidity_percent", "light_adc"]


def load_frames(paths):
    frames = []
    for p in paths:
        df = pd.read_csv(p)
        if "air_humidity_percent" not in df and "humidity_percent" in df:
            df["air_humidity_percent"] = df["humidity_percent"]
        frames.append(df)
        print(f"Dibaca {p}: {len(df)} baris")
    return pd.concat(frames, ignore_index=True, sort=False)


def clean(df, features):
    required = list(dict.fromkeys(features + ["plant_id", "timestamp_ms", "label"]))
    missing = [c for c in required if c not in df.columns]
    if missing:
        raise SystemExit(f"Kolom wajib tidak ada: {missing}")
    for c in required:
        df[c] = pd.to_numeric(df[c], errors="coerce")
    df = df.dropna(subset=required)
    df = df[df["label"].isin([0, 1])]
    for c in ("soil1_adc", "soil2_adc", "light_adc"):
        if c in features:
            df = df[df[c].between(0, 4095)]
    if "temperature_c" in features:
        df = df[df["temperature_c"].between(-20, 80)]
    if "air_humidity_percent" in features:
        df = df[df["air_humidity_percent"].between(0, 100)]
    return df.drop_duplicates(["plant_id", "timestamp_ms"]).sort_values("timestamp_ms").reset_index(drop=True)


def evaluate(df, features, make_model, block=15):
    """Validasi silang berbasis BLOK WAKTU (bukan acak) agar sampel berurutan
    yang mirip tidak bocor antara data latih dan uji."""
    groups = (np.arange(len(df)) // block)
    n_splits = min(5, len(np.unique(groups)))
    if n_splits < 2:
        return None
    pred = cross_val_predict(make_model(), df[features], df["label"].astype(int),
                             groups=groups, cv=GroupKFold(n_splits=n_splits))
    y = df["label"].astype(int)
    return {
        "balanced_accuracy": float(balanced_accuracy_score(y, pred)),
        "confusion_matrix_[0,1]": confusion_matrix(y, pred, labels=[0, 1]).tolist(),
        "report": classification_report(y, pred, zero_division=0),
    }


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--data", nargs="+", default=[str(HERE / "data" / "observations_historis_105.csv")])
    ap.add_argument("--labeled", nargs="*", default=[], help="CSV observasi baru yang sudah diberi label 0/1")
    ap.add_argument("--features", nargs="+", default=DEFAULT_FEATURES, choices=ALL_FEATURES)
    ap.add_argument("--plant-id", type=int, default=None, help="Latih hanya untuk plant_id ini")
    ap.add_argument("--model-version", default=MODEL_VERSION_DEFAULT)
    ap.add_argument("--out", default=str(HERE / "models" / "agrisense_rf.joblib"))
    args = ap.parse_args()

    df = clean(load_frames(args.data + args.labeled), args.features)
    if args.plant_id is not None:
        df = df[df["plant_id"] == args.plant_id]
    if df["plant_id"].nunique() != 1:
        raise SystemExit("Satu model = satu tanaman. Gunakan --plant-id untuk memilih salah satu: "
                         f"{sorted(df['plant_id'].unique().tolist())}")
    counts = df["label"].value_counts()
    print("Data berlabel:", len(df), "| distribusi:", counts.to_dict())
    if len(df) < 30 or df["label"].nunique() != 2 or counts.min() < 5:
        raise SystemExit("Data belum cukup: minimal 30 baris dan 5 contoh tiap kelas.")

    days = pd.to_datetime(df["timestamp_ms"], unit="ms").dt.date.nunique()
    if days < 2:
        print("PERINGATAN: data hanya dari 1 hari. Skor validasi cenderung optimistis; "
              "kumpulkan data beberapa hari dan kondisi sebelum mengandalkan AUTO.")

    def make_model():
        return RandomForestClassifier(n_estimators=300, max_depth=6, min_samples_leaf=3,
                                      class_weight="balanced", random_state=42, n_jobs=-1)

    metrics = evaluate(df, args.features, make_model)
    if metrics:
        print("Balanced accuracy (CV blok waktu):", round(metrics["balanced_accuracy"], 4))
        print("Confusion matrix [0,1]:", metrics["confusion_matrix_[0,1]"])
        print(metrics["report"])

    model = make_model().fit(df[args.features], df["label"].astype(int))
    print("Pentingnya fitur:", dict(zip(args.features, np.round(model.feature_importances_, 3))))

    ranges = {f: [float(df[f].min()), float(df[f].max())] for f in args.features}
    bundle = {
        "model": model,
        "features": args.features,
        "plant_id": int(df["plant_id"].iloc[0]),
        "plant_name": str(df["plant_name"].iloc[0]) if "plant_name" in df and df["plant_name"].notna().any() else "",
        "model_version": args.model_version,
        "training_rows": int(len(df)),
        "training_days": int(days),
        "trained_at": datetime.now(timezone.utc).isoformat(),
        "feature_ranges": ranges,
        "metrics": {k: v for k, v in (metrics or {}).items() if k != "report"},
    }
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    joblib.dump(bundle, out)
    print(f"\nModel tersimpan: {out}")
    print(f"model_version = {args.model_version}  (samakan dengan ACCEPTED_MODEL_VERSION di firmware)")
    print(f"plant_id      = {bundle['plant_id']}  (harus sama dengan tanaman aktif di aplikasi)")
    print("Rentang data latih:", ranges)


if __name__ == "__main__":
    sys.exit(main())
