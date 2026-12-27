AGRISENSE - VOLUME AIR (SIMULASI)

1. Ekstrak ke folder baru. Salin .env lama dan secrets.h lama dari proyek sendiri. Jangan bagikan kredensial. Jika belum ada, gunakan file contoh.
2. PowerShell di folder ini:
   python -m venv .venv
   .venv\Scripts\Activate.ps1
   python -m pip install -r requirements.txt
   cd backend
   python train_model.py --plant-id 2
   python train_volume_model.py --plant-id 2
   python agrisense_predictor.py --dry-run --once
   python agrisense_predictor.py

ID tanaman data historis: 2. Pastikan active_plant di Firebase cocok. Jangan mengubah ID model untuk mengabaikan kecocokan tanaman.
Model dibuat pada komputer sendiri agar versi scikit-learn cocok.
Dataset volume 40 baris SINTETIS, bukan hasil observasi. Prediksi volume hanya tampilan; AUTO fisik terkunci.
Arduino: buka firmware/AgriSense_ESP32/AgriSense_ESP32.ino; gunakan secrets.h lama. Isi PUMP_ML_PER_SEC berdasarkan pengukuran gelas ukur. Verify sebelum upload. MANUAL tanpa timer; watchdog Firebase 30 detik. Gunakan pengawasan langsung, pemutus daya fisik, jangan biarkan pompa tanpa air.
AUTO target maksimum tetap 200 mL, batas keras 20 detik, berhenti saat basah. Jangan aktifkan AUTO berdasarkan data sintetis.
Flutter tidak disertakan (sumber tidak ada dalam ZIP awal); widget volume lama dapat membaca pump_status dan ai_prediction.
