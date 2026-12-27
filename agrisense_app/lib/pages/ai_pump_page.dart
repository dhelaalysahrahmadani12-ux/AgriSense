import 'package:flutter/material.dart';
import 'package:firebase_database/firebase_database.dart';

import '../config/app_colors.dart';

// ==========================================
// AI PUMP PAGE AGRISENSE
// BLOSSOM & LILAC THEME
// ==========================================

class AiPumpPage extends StatelessWidget {
  const AiPumpPage({super.key});

  // ==========================================
  // REFERENSI FIREBASE ASLI
  // ==========================================

  DatabaseReference get predictionRef =>
      FirebaseDatabase.instance.ref('agrisense/ai_prediction');

  DatabaseReference get controlRef =>
      FirebaseDatabase.instance.ref('agrisense/control');

  // ==========================================
  // FUNGSI PENGATURAN MODE ASLI
  // ==========================================

  Future<void> setMode(String mode) async {
    await controlRef.set({
      'mode': mode,
      'command': 'OFF',
      'request_id': DateTime.now().microsecondsSinceEpoch.toString(),
      'duration_ms': 0,
      'created_at_ms': ServerValue.timestamp,
    });
  }

  // ==========================================
  // TAMPILAN HALAMAN
  // ==========================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: background,

      appBar: AppBar(
        backgroundColor: lilac,
        foregroundColor: darkPlum,
        surfaceTintColor: Colors.transparent,

        title: const Text(
          'Prediksi AI AgriSense',
          style: TextStyle(color: darkPlum),
        ),
      ),

      body: StreamBuilder<DatabaseEvent>(
        stream: predictionRef.onValue,

        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(
              child: Text(
                'Gagal membaca prediksi AI',
                style: TextStyle(color: Color(0xFFBC505E)),
              ),
            );
          }

          if (!snapshot.hasData) {
            return const Center(
              child: CircularProgressIndicator(color: primary),
            );
          }

          final raw = snapshot.data!.snapshot.value;

          if (raw is! Map) {
            return const Center(
              child: Text(
                'Belum ada prediksi AI',
                style: TextStyle(color: softText),
              ),
            );
          }

          // ======================================
          // PEMBACAAN DATA FIREBASE ASLI
          // ======================================

          final data = Map<String, dynamic>.from(raw);

          final decision = data['decision']?.toString() ?? '-';

          final confidence = (data['confidence'] as num?)?.toDouble() ?? 0.0;

          final updated = (data['updated_at_ms'] as num?)?.toInt() ?? 0;

          final ageMs = DateTime.now().millisecondsSinceEpoch - updated;

          final fresh = ageMs >= -5000 && ageMs <= 30000;

          // ======================================
          // HASIL PREDIKSI RANDOM FOREST
          // ======================================

          return Padding(
            padding: const EdgeInsets.all(20),

            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,

              children: [
                const Text(
                  'Hasil Prediksi Random Forest',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: darkPlum,
                  ),
                ),

                const SizedBox(height: 24),

                Text(
                  fresh ? decision : 'DATA AI TIDAK AKTUAL',

                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                    color: deepPurple,
                  ),
                ),

                const SizedBox(height: 12),

                Text(
                  'Confidence model: '
                  '${(confidence * 100).toStringAsFixed(1)}%',

                  style: const TextStyle(color: darkPlum),
                ),

                const SizedBox(height: 12),

                Text(
                  'Model: ${data['model_version'] ?? '-'}',

                  style: const TextStyle(color: softText),
                ),

                const SizedBox(height: 30),

                // ==================================
                // TOMBOL MODE OTOMATIS
                // ==================================
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: lilac,
                    foregroundColor: darkPlum,
                    surfaceTintColor: Colors.transparent,
                    shadowColor: lilac,
                  ),

                  onPressed: () async {
                    try {
                      await setMode('AUTO');

                      if (!context.mounted) return;

                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          backgroundColor: deepPurple,

                          content: Text(
                            'Mode AUTO diminta. '
                            'Eksekusi pompa tetap '
                            'mengikuti pengaman ESP32.',

                            style: TextStyle(color: Colors.white),
                          ),
                        ),
                      );
                    } catch (e) {
                      if (!context.mounted) return;

                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          backgroundColor: const Color(0xFFBC505E),

                          content: Text(
                            'Gagal: $e',

                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                      );
                    }
                  },

                  child: const Text('Pilih Mode Otomatis'),
                ),

                const SizedBox(height: 12),

                // ==================================
                // TOMBOL MODE MANUAL
                // ==================================
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    backgroundColor: softPink,
                    foregroundColor: darkPlum,

                    side: const BorderSide(color: Color(0xFFEBC9DC)),
                  ),

                  onPressed: () async {
                    try {
                      await setMode('MANUAL');
                    } catch (e) {
                      if (!context.mounted) return;

                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          backgroundColor: const Color(0xFFBC505E),

                          content: Text(
                            'Gagal: $e',

                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                      );
                    }
                  },

                  child: const Text('Kembali ke Manual'),
                ),

                const SizedBox(height: 20),

                // ==================================
                // CATATAN PENGAMAN ASLI
                // ==================================
                const Text(
                  'Catatan: hasil AI hanya boleh '
                  'mengendalikan pompa setelah '
                  'pengujian model dan perangkat '
                  'dinyatakan aman.',

                  textAlign: TextAlign.center,

                  style: TextStyle(color: softText),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
