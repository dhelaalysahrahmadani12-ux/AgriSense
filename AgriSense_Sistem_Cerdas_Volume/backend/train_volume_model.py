
from pathlib import Path
import pandas as pd
import numpy as np
import joblib

from sklearn.ensemble import RandomForestRegressor
from sklearn.metrics import (
    mean_absolute_error,
    mean_squared_error,
    r2_score
)

# ==========================================
# 1. KONFIGURASI
# ==========================================

HERE = Path(__file__).resolve().parent

DATASET_PATH = (
    HERE / "data" / "watering_dataset_field.csv"
)

MODEL_PATH = (
    HERE / "models" / "agrisense_volume_field_rf.joblib"
)

MODEL_VERSION = "RF_VOLUME_FIELD_V1"

MAX_WATER_ML = 200.0

FEATURES = [
    "soil_moisture_percent",
    "interval_minutes"
]

TARGET = "water_applied_ml"


# ==========================================
# 2. MEMBACA DATASET NYATA
# ==========================================

def load_dataset():

    if not DATASET_PATH.exists():
        raise SystemExit(
            f"Dataset tidak ditemukan: {DATASET_PATH}"
        )

    df = pd.read_csv(DATASET_PATH)

    required_columns = FEATURES + [
        TARGET,
        "moisture_timestamp_utc"
    ]

    missing = [
        col for col in required_columns
        if col not in df.columns
    ]

    if missing:
        raise SystemExit(
            f"Kolom dataset tidak tersedia: {missing}"
        )

    print("Jumlah data awal:", len(df))

    numeric_columns = FEATURES + [TARGET]

    df[numeric_columns] = df[numeric_columns].apply(
        pd.to_numeric,
        errors="coerce"
    )

    df = df.dropna(
        subset=required_columns
    ).copy()

    df = df[
        np.isfinite(
            df[numeric_columns].to_numpy(dtype=float)
        ).all(axis=1)
    ]

    # Validasi data

    df = df[
        df["soil_moisture_percent"].between(0, 100)
        & (df["interval_minutes"] > 0)
        & (df[TARGET] >= 0)
    ].copy()

    df["timestamp"] = pd.to_datetime(
        df["moisture_timestamp_utc"],
        errors="coerce",
        utc=True
    )

    df = df.dropna(subset=["timestamp"])

    df = df.sort_values(
        "timestamp"
    ).reset_index(drop=True)

    if len(df) < 20:
        raise SystemExit(
            "Jumlah dataset valid belum mencukupi."
        )

    print("Jumlah data valid:", len(df))

    return df


# ==========================================
# 3. TRAINING RANDOM FOREST REGRESSOR
# ==========================================

def train_model(df):

    split = int(len(df) * 0.8)

    train = df.iloc[:split]
    test = df.iloc[split:]

    X_train = train[FEATURES]
    y_train = train[TARGET]

    X_test = test[FEATURES]
    y_test = test[TARGET]

    model = RandomForestRegressor(
        n_estimators=200,
        max_depth=12,
        min_samples_split=4,
        min_samples_leaf=3,
        random_state=42,
        n_jobs=-1
    )

    print("\nTraining model volume air...")

    model.fit(X_train, y_train)

    predictions = model.predict(X_test)

    # ======================================
    # 4. EVALUASI MODEL
    # ======================================

    mae = mean_absolute_error(
        y_test,
        predictions
    )

    rmse = np.sqrt(
        mean_squared_error(
            y_test,
            predictions
        )
    )

    r2 = r2_score(
        y_test,
        predictions
    )

    print("\n===================================")
    print("HASIL TRAINING MODEL VOLUME AIR")
    print("===================================")

    print("Model       : Random Forest Regressor")
    print("Versi       :", MODEL_VERSION)
    print("Sumber      : Dataset penelitian nyata")
    print("Total data  :", len(df))
    print("Data latih  :", len(train))
    print("Data uji    :", len(test))
    print(f"MAE         : {mae:.2f} mL")
    print(f"RMSE        : {rmse:.2f} mL")
    print(f"R2 Score    : {r2:.4f}")

    print(
        f"Batas sistem: {MAX_WATER_ML:.0f} mL"
    )

    # ======================================
    # 5. TRAINING AKHIR
    # ======================================

    X = df[FEATURES]
    y = df[TARGET]

    model.fit(X, y)

    # ======================================
    # 6. SIMPAN MODEL
    # ======================================

    bundle = {

        "model": model,

        "features": FEATURES,

        "model_version": MODEL_VERSION,

        "target": TARGET,

        "max_water_ml": MAX_WATER_ML,

        "synthetic": False,

        "source_doi": "10.17632/cjb4vy4mzj.1",

        "scope": "FIELD_IRRIGATION_ONLY",

        "allow_auto_control": False,

        "training_samples": len(df),

        "feature_ranges": {

            feature: [
                float(df[feature].min()),
                float(df[feature].max())
            ]

            for feature in FEATURES
        },

        "metrics": {

            "mae": float(mae),

            "rmse": float(rmse),

            "r2": float(r2)
        }
    }

    MODEL_PATH.parent.mkdir(
        parents=True,
        exist_ok=True
    )

    joblib.dump(bundle, MODEL_PATH)

    print("\n===================================")
    print("MODEL VOLUME BERHASIL DISIMPAN")
    print("===================================")
    print(MODEL_PATH)

    return model


# ==========================================
# 7. UJI PREDIKSI VOLUME AIR
# ==========================================

def test_prediction(model, df):

    sample = df[FEATURES].iloc[[0]]

    predicted_field_ml = float(
        model.predict(sample)[0]
    )

    predicted_field_ml = max(
        0.0,
        predicted_field_ml
    )

    # Pembatasan volume sistem.
    # Bukan konversi kebutuhan lahan ke pot.

    limited_volume_ml = min(
        predicted_field_ml,
        MAX_WATER_ML
    )

    print("\n===================================")
    print("UJI PREDIKSI VOLUME")
    print("===================================")

    print(
        "Kelembapan tanah:",
        sample.iloc[0]["soil_moisture_percent"],
        "%"
    )

    print(
        "Interval:",
        sample.iloc[0]["interval_minutes"],
        "menit"
    )

    print(
        f"Prediksi irigasi lahan: "
        f"{predicted_field_ml:.2f} mL"
    )

    print(
        f"Volume dibatasi: "
        f"{limited_volume_ml:.2f} mL"
    )

    print(
        f"Batas maksimal: "
        f"{MAX_WATER_ML:.0f} mL"
    )

    print(
        "Status: REFERENSI PENELITIAN"
    )

    print(
        "Kontrol AUTO berdasarkan volume: NONAKTIF"
    )


# ==========================================
# 8. PROGRAM UTAMA
# ==========================================

def main():

    print("===================================")
    print("AGRISENSE SMART WATER VOLUME AI")
    print("===================================")

    print("Dataset:", DATASET_PATH)

    df = load_dataset()

    model = train_model(df)

    test_prediction(model, df)


if __name__ == "__main__":

    main()
