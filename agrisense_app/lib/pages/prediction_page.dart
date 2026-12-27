
import 'dart:async';

import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';

import '../config/app_colors.dart';
import '../widgets/sensor_card.dart';
import '../widgets/section_title.dart';
import '../widgets/app_card_decoration.dart';
import '../services/auth_service.dart';

// =======================================
// HALAMAN PREDIKSI AI AGRISENSE
// Membaca:
// agrisense/ai_prediction
// agrisense/latest
// =======================================

class PredictionPage extends StatefulWidget {
  const PredictionPage({super.key});

  @override
  State<PredictionPage> createState() => _PredictionPageState();
}

class _PredictionPageState extends State<PredictionPage> {
  final Stream<DatabaseEvent> _predictionStream = FirebaseDatabase.instance
      .ref('agrisense/ai_prediction')
      .onValue;

  final Stream<DatabaseEvent> _latestStream = FirebaseDatabase.instance
      .ref('agrisense/latest')
      .onValue;

  Timer? _ticker;
  bool _requestBusy = false;

  // =======================================
  // HAK AKSES ADMIN DAN VIEWER
  // =======================================

  bool get _isAdmin => AuthService.isAdmin;

  Future<void> _requestPrediction() async {
    if (_requestBusy) return;

    // Hanya Admin yang dapat meminta prediksi manual.
    if (!_isAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Prediksi manual hanya tersedia untuk Admin.',
          ),
        ),
      );
      return;
    }

    setState(() => _requestBusy = true);

    try {
      final db = FirebaseDatabase.instance;
      final request = db.ref('agrisense/prediction_request').push();
      final id = request.key!;

      await db.ref('agrisense/prediction_request').set({
        'request_id': id,
        'created_at_ms': ServerValue.timestamp,
      }).timeout(const Duration(seconds: 10));

      String message =
          'Belum ada balasan AI. Periksa backend dan sensor ESP32.';

      final deadline = DateTime.now().add(
        const Duration(seconds: 45),
      );

      while (mounted && DateTime.now().isBefore(deadline)) {
        final event = await db
            .ref('agrisense/prediction_response')
            .get()
            .timeout(const Duration(seconds: 5));

        final data = _asMap(event.value);

        if (data != null &&
            data['request_id'] == id &&
            _isFresh(_ageMs(data['updated_at_ms']))) {
          message =
              'Hasil prediksi: ${_decisionTitle(data['decision']?.toString() ?? '-')}';
          break;
        }

        await Future<void>.delayed(
          const Duration(seconds: 2),
        );
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message)),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Permintaan belum terkonfirmasi: $error',
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _requestBusy = false);
      }
    }
  }

  @override
  void initState() {
    super.initState();

    // Rebuild tiap 2 detik agar status tidak aktual muncul
    // walau tidak ada data baru dari Firebase.

    _ticker = Timer.periodic(
      const Duration(seconds: 2),
      (_) {
        if (mounted) {
          setState(() {});
        }
      },
    );
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  // =======================================
  // FUNGSI BANTU
  // =======================================

  Map<String, dynamic>? _asMap(Object? raw) {
    if (raw is! Map) return null;

    return raw.map<String, dynamic>(
      (key, value) => MapEntry(key.toString(), value),
    );
  }

  double? _toDouble(Object? value) {
    if (value is num) return value.toDouble();
    return null;
  }

  String _fmt(double? value, [int digits = 1]) {
    if (value == null) return '--';
    return value.toStringAsFixed(digits);
  }

  int? _ageMs(Object? updatedAt) {
    final ms = _toDouble(updatedAt);

    if (ms == null) return null;

    return DateTime.now().millisecondsSinceEpoch - ms.toInt();
  }

  bool _isFresh(int? ageMs) {
    return ageMs != null && ageMs >= -5000 && ageMs <= 30000;
  }

  String _ageText(int? ageMs) {
    if (ageMs == null) return '-';

    final seconds = (ageMs / 1000).round();

    if (seconds < 5) return 'baru saja';

    if (seconds < 60) {
      return '$seconds detik lalu';
    }

    if (seconds < 3600) {
      return '${seconds ~/ 60} menit lalu';
    }

    return '${seconds ~/ 3600} jam lalu';
  }

  String _decisionTitle(String decision) {
    switch (decision) {
      case 'PERLU_SIRAM':
        return 'Perlu disiram';

      case 'TIDAK_PERLU_SIRAM':
        return 'Tidak perlu disiram';

      case 'DATA_TIDAK_VALID':
        return 'Data sensor tidak valid';

      case 'TANAMAN_BELUM_SIAP':
        return 'Tanaman aktif belum siap';

      case 'MODEL_BUKAN_UNTUK_TANAMAN_INI':
        return 'Model bukan untuk tanaman ini';

      default:
        return decision;
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DatabaseEvent>(
      stream: _predictionStream,
      builder: (context, predictionSnapshot) {
        return StreamBuilder<DatabaseEvent>(
          stream: _latestStream,
          builder: (context, latestSnapshot) {
            final prediction = _asMap(
              predictionSnapshot.data?.snapshot.value,
            );

            final latest = _asMap(
              latestSnapshot.data?.snapshot.value,
            );

            return _buildContent(prediction, latest);
          },
        );
      },
    );
  }

  Widget _buildContent(
    Map<String, dynamic>? prediction,
    Map<String, dynamic>? latest,
  ) {
    // ===================================
    // DATA PREDIKSI
    // ===================================

    final decision = prediction?['decision']?.toString();

    final confidence = _toDouble(prediction?['confidence']);

    final model = prediction?['model_version']?.toString() ?? '-';

    final reason = prediction?['reason']?.toString();

    final predAge = _ageMs(prediction?['updated_at_ms']);

    final hasPrediction = decision != null;

    final predFresh = hasPrediction && _isFresh(predAge);

    final volume = _toDouble(prediction?['predicted_water_ml']);

    final volumeAvailable =
        predFresh &&
        _isFresh(_ageMs(prediction?['sensor_timestamp_ms'])) &&
        prediction?['volume_status'] == 'ESTIMASI_RULE_BASED' &&
        (decision == 'PERLU_SIRAM' ||
            decision == 'TIDAK_PERLU_SIRAM') &&
        volume != null &&
        volume.isFinite &&
        volume >= 0 &&
        volume <= 200;

    // ===================================
    // DATA SENSOR
    // ===================================

    final latestAge = _ageMs(latest?['updated_at_ms']);

    final latestFresh = latest != null && _isFresh(latestAge);

    final sensorNote = latest == null
        ? 'Belum ada data'
        : (latestFresh ? 'Dari ESP32' : 'Data lama');

    final soil1 = _toDouble(latest?['soil1_percent_estimate']);

    final soil2 = _toDouble(latest?['soil2_percent_estimate']);

    final temp = _toDouble(latest?['temperature_c']);

    final humidity = _toDouble(latest?['air_humidity_percent']);

    final light = _toDouble(latest?['light_adc']);

    // ===================================
    // TEKS STATUS
    // ===================================

    final String headerTitle;
    final String headerStatus;
    final Color headerDot;

    final String statusLabel;
    final String decisionText;
    final String decisionDetail;

    final String recTitle;
    final String recText;

    if (!hasPrediction) {
      headerTitle = 'Model belum terhubung';
      headerStatus = 'Menunggu program prediksi AI';
      headerDot = const Color(0xFFAA792D);

      statusLabel = 'Belum tersedia';
      decisionText = 'Menunggu hasil analisis';

      decisionDetail =
          'Jalankan agrisense_predictor.py di komputer agar '
          'hasil prediksi Random Forest tampil di sini.';

      recTitle = 'Rekomendasi belum tersedia';

      recText =
          'Rekomendasi muncul setelah program prediksi AI '
          'berjalan dan data sensor terbaru diterima.';
    } else if (!predFresh) {
      headerTitle = 'Model tidak aktif';

      headerStatus = 'Prediksi terakhir ${_ageText(predAge)}';

      headerDot = const Color(0xFFBC505E);

      statusLabel = 'Tidak aktual';
      decisionText = 'Data AI sudah lama';

      decisionDetail =
          'Prediksi terakhir ${_ageText(predAge)}. Pastikan '
          'program prediksi AI masih berjalan dan ESP32 '
          'mengirim data.';

      recTitle = 'Rekomendasi tidak aktual';

      recText =
          'Penyiraman otomatis berhenti selama prediksi AI '
          'tidak diperbarui. Jalankan kembali program prediksi.';
    } else {
      headerTitle = 'Model terhubung';

      headerStatus = 'Diperbarui ${_ageText(predAge)}';

      headerDot = const Color(0xFF37865D);

      statusLabel = 'Tersedia';

      decisionText = _decisionTitle(decision);

      final confText = confidence == null
          ? ''
          : 'Confidence ${(confidence * 100).toStringAsFixed(1)}%. ';

      final reasonText =
          (reason != null && reason.isNotEmpty && reason != 'ok')
          ? '\nAlasan: $reason'
          : '';

      decisionDetail = '${confText}Model: $model.$reasonText';

      if (decision == 'PERLU_SIRAM') {
        recTitle = 'Disarankan menyiram tanaman';

        recText =
            'Model memprediksi tanah kering. Pada mode Otomatis, '
            'ESP32 tetap memeriksa kelembapan kedua sensor dan '
            'pengaman lain sebelum pompa menyala.';
      } else if (decision == 'TIDAK_PERLU_SIRAM') {
        recTitle = 'Belum perlu menyiram';

        recText =
            'Kelembapan tanah masih cukup. Pantau kembali '
            'beberapa saat lagi.';
      } else {
        recTitle = 'Periksa sistem';

        recText = (reason != null && reason.isNotEmpty)
            ? 'Prediksi diblokir: $reason'
            : 'Prediksi tidak dapat dipakai untuk penyiraman.';
      }
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 12),

          // JUDUL HALAMAN

          const Text(
            'Prediksi AI',
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.bold,
              color: darkGreen,
            ),
          ),

          const SizedBox(height: 8),

          const Text(
            'Analisis kebutuhan penyiraman tanaman '
            'menggunakan Machine Learning.',
            style: TextStyle(
              color: softText,
              fontSize: 13,
              height: 1.5,
            ),
          ),

          const SizedBox(height: 24),

          // ===================================
          // KARTU UTAMA RANDOM FOREST
          // ===================================

          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(23),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [lilac, blossom],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(25),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(
                      Icons.auto_awesome_rounded,
                      color: darkPlum,
                    ),

                    SizedBox(width: 10),

                    Expanded(
                      child: Text(
                        'AgriSense Intelligence',
                        style: TextStyle(
                          color: darkPlum,
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 25),

                const Icon(
                  Icons.psychology_rounded,
                  size: 49,
                  color: darkPlum,
                ),

                const SizedBox(height: 14),

                Text(
                  headerTitle,
                  style: const TextStyle(
                    color: darkPlum,
                    fontWeight: FontWeight.bold,
                    fontSize: 22,
                  ),
                ),

                const SizedBox(height: 9),

                const Text(
                  'AgriSense menggunakan algoritma '
                  'Random Forest untuk menganalisis '
                  'kondisi lingkungan dan memberikan '
                  'rekomendasi kebutuhan air tanaman.',
                  style: TextStyle(
                    color: softText,
                    fontSize: 13,
                    height: 1.6,
                  ),
                ),

                const SizedBox(height: 20),

                Row(
                  children: [
                    Icon(
                      Icons.circle,
                      size: 10,
                      color: headerDot,
                    ),

                    const SizedBox(width: 8),

                    Expanded(
                      child: Text(
                        headerStatus,
                        style: const TextStyle(
                          color: darkPlum,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 28),

          // ===================================
          // PARAMETER SENSOR
          // ===================================

          const SectionTitle(
            title: 'Parameter Analisis',
            subtitle: 'Data sensor terbaru dari ESP32',
          ),

          const SizedBox(height: 15),

          Row(
            children: [
              Expanded(
                child: PremiumSensorCard(
                  title: 'Tanah 1',
                  value: _fmt(soil1),
                  unit: '%',
                  description: sensorNote,
                  icon: Icons.grass_rounded,
                ),
              ),

              const SizedBox(width: 12),

              Expanded(
                child: PremiumSensorCard(
                  title: 'Tanah 2',
                  value: _fmt(soil2),
                  unit: '%',
                  description: sensorNote,
                  icon: Icons.grass_rounded,
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),

          Row(
            children: [
              Expanded(
                child: PremiumSensorCard(
                  title: 'Suhu Udara',
                  value: _fmt(temp),
                  unit: '°C',
                  description: 'Sensor DHT22',
                  icon: Icons.thermostat_rounded,
                ),
              ),

              const SizedBox(width: 12),

              Expanded(
                child: PremiumSensorCard(
                  title: 'Kelembapan',
                  value: _fmt(humidity),
                  unit: '%',
                  description: 'Udara DHT22',
                  icon: Icons.water_drop_rounded,
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),

          // SENSOR CAHAYA

          Container(
            padding: const EdgeInsets.all(19),
            decoration: cardDecoration(),
            child: Row(
              children: [
                const CircleAvatar(
                  radius: 26,
                  backgroundColor: softPink,
                  child: Icon(
                    Icons.wb_sunny_rounded,
                    color: Color(0xFFB76B9B),
                    size: 27,
                  ),
                ),

                const SizedBox(width: 15),

                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Cahaya Fotodioda',
                        style: TextStyle(
                          color: darkGreen,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),

                      SizedBox(height: 5),

                      Text(
                        'Nilai sensor ESP32',
                        style: TextStyle(
                          color: softText,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),

                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      _fmt(light, 0),
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                        color: darkGreen,
                      ),
                    ),

                    const Text(
                      'ADC',
                      style: TextStyle(
                        color: softText,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 28),

          // ===================================
          // HASIL PREDIKSI
          // ===================================

          const SectionTitle(
            title: 'Hasil Prediksi',
            subtitle: 'Keputusan dari model Machine Learning',
          ),

          const SizedBox(height: 14),

          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(21),
            decoration: cardDecoration(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const CircleAvatar(
                      radius: 23,
                      backgroundColor: lightGreen,
                      child: Icon(
                        Icons.analytics_outlined,
                        color: primary,
                      ),
                    ),

                    const SizedBox(width: 13),

                    Expanded(
                      child: Column(
                        crossAxisAlignment:
                            CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Status Prediksi',
                            style: TextStyle(
                              color: softText,
                              fontSize: 12,
                            ),
                          ),

                          const SizedBox(height: 4),

                          Text(
                            statusLabel,
                            style: const TextStyle(
                              color: darkGreen,
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 19),

                const Divider(color: softBorder),

                const SizedBox(height: 14),

                const Text(
                  'Keputusan Penyiraman',
                  style: TextStyle(
                    color: softText,
                    fontSize: 12,
                  ),
                ),

                const SizedBox(height: 7),

                Text(
                  decisionText,
                  style: const TextStyle(
                    color: darkGreen,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),

                const SizedBox(height: 10),

                Text(
                  decisionDetail,
                  style: const TextStyle(
                    color: softText,
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),

                const SizedBox(height: 16),

                const Divider(color: softBorder),

                const SizedBox(height: 12),

                const Text(
                  'Estimasi Volume Air',
                  style: TextStyle(
                    color: softText,
                    fontSize: 12,
                  ),
                ),

                const SizedBox(height: 6),

                Text(
                  volumeAvailable
                      ? '${volume.toStringAsFixed(2)} mL'
                      : 'Belum tersedia',
                  style: const TextStyle(
                    color: deepPurple,
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),

                if (volumeAvailable) ...[
                  const SizedBox(height: 10),

                  LinearProgressIndicator(
                    value: volume / 200.0,
                    color: primary,
                    backgroundColor: lightGreen,
                  ),

                  const SizedBox(height: 8),

                  const Text(
                    'Batas 200 mL • Estimasi Rule-Based, belum tervalidasi',
                    style: TextStyle(
                      color: softText,
                      fontSize: 11,
                    ),
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 28),

          // ===================================
          // REKOMENDASI
          // ===================================

          const SectionTitle(
            title: 'Rekomendasi Penyiraman',
            subtitle: 'Saran tindakan untuk tanaman',
          ),

          const SizedBox(height: 14),

          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: lightGreen,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.tips_and_updates_outlined,
                  color: primary,
                  size: 29,
                ),

                const SizedBox(width: 13),

                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        recTitle,
                        style: const TextStyle(
                          color: darkGreen,
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                        ),
                      ),

                      const SizedBox(height: 8),

                      Text(
                        recText,
                        style: const TextStyle(
                          color: deepPurple,
                          fontSize: 12,
                          height: 1.6,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 26),

          // ===================================
          // TOMBOL PREDIKSI
          // Prediksi berjalan otomatis di komputer.
          // Tombol meminta hasil siklus sensor berikutnya.
          // Hanya Admin yang dapat menekan tombol.
          // ===================================

          SizedBox(
            width: double.infinity,
            height: 55,
            child: FilledButton.icon(
              onPressed: _requestBusy || !_isAdmin
                  ? null
                  : _requestPrediction,

              icon: const Icon(Icons.auto_awesome_rounded),

              label: Text(
                _requestBusy
                    ? 'Menunggu hasil AI...'
                    : 'Jalankan Prediksi',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                ),
              ),
            ),
          ),

          const SizedBox(height: 12),

          Center(
            child: Text(
              hasPrediction
                  ? 'Prediksi otomatis tetap berjalan di backend. Tombol meminta hasil dari data sensor berikutnya.'
                  : 'Menunggu program prediksi AI berjalan',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: softText,
                fontSize: 11,
              ),
            ),
          ),

          const SizedBox(height: 25),
        ],
      ),
    );
  }
}
