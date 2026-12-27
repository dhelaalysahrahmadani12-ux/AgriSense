import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'firebase_service.dart';

// ==========================================
// HISTORY SERVICE AGRISENSE
// PENANDAAN TANAMAN YANG SUDAH DIKONFIRMASI
// ==========================================

class HistoryService {
  HistoryService._();

  static final HistoryService instance = HistoryService._();

  final SharedPreferencesAsync prefs = SharedPreferencesAsync();

  StreamSubscription<DatabaseEvent>? subscription;

  bool saving = false;
  int? lastSavedTimestamp;

  // ==========================================
  // MULAI MONITORING RIWAYAT
  // ==========================================

  void start() {
    if (subscription != null) return;

    subscription = FirebaseDatabase.instance
        .ref('agrisense/latest')
        .onValue
        .listen(
          (event) {
            saveReading(event.snapshot.value);
          },
          onError: (Object error) {
            debugPrint('History listener error: $error');
          },
        );

    debugPrint('AgriSense History Service aktif');
  }

  // ==========================================
  // SIMPAN PEMBACAAN
  // ==========================================

  Future<void> saveReading(dynamic raw) async {
    if (saving || raw is! Map) return;

    final user = FirebaseAuth.instance.currentUser;

    if (user == null) return;

    final data = <String, dynamic>{};

    raw.forEach((key, value) {
      data[key.toString()] = value;
    });

    final reading = SensorReading.fromMap(data);

    final timestamp = reading.updatedAtMs;

    if (timestamp == null || timestamp <= 0) {
      return;
    }

    if (timestamp == lastSavedTimestamp) {
      return;
    }

    final now = DateTime.now().millisecondsSinceEpoch;

    final age = now - timestamp;

    // Abaikan data yang terlalu lama.
    if (age > 45000 || age < -10000) {
      return;
    }

    saving = true;

    try {
      // ====================================
      // BACA TANAMAN AKTIF DI HP
      // ====================================

      final plantId = await prefs.getInt('agrisense_active_id') ?? 1;

      String plantName = 'Tanaman Utama';

      final savedPlants = await prefs.getString('agrisense_plants');

      if (savedPlants != null) {
        final decoded = jsonDecode(savedPlants) as List;

        for (final item in decoded) {
          final plant = Map<String, dynamic>.from(item as Map);

          if (plant['id'] == plantId) {
            plantName = plant['name'].toString();
            break;
          }
        }
      }

      // ====================================
      // PERIKSA STATUS TANAMAN FIREBASE
      // ====================================

      final activeSnapshot = await FirebaseDatabase.instance
          .ref('agrisense/active_plant')
          .get();

      if (activeSnapshot.value is! Map) {
        debugPrint('Riwayat ditunda: tanaman belum disinkronkan');
        return;
      }

      final activeData = Map<Object?, Object?>.from(
        activeSnapshot.value as Map,
      );

      final remoteId = activeData['plant_id'];
      final ready = activeData['ready'] == true;

      final confirmedAt = (activeData['confirmed_at_ms'] as num?)?.toInt();

      // Jangan catat sebelum pemasangan
      // tanaman dikonfirmasi.
      if (!ready || remoteId != plantId) {
        debugPrint(
          'Riwayat ditunda: alat belum '
          'dikonfirmasi pada tanaman aktif',
        );
        return;
      }

      // Abaikan pembacaan yang dibuat sebelum
      // konfirmasi pemasangan.
      if (confirmedAt == null || timestamp <= confirmedAt) {
        debugPrint(
          'Menunggu pembacaan sensor baru '
          'setelah konfirmasi pemasangan',
        );
        return;
      }

      // ====================================
      // SIMPAN RIWAYAT BERDASARKAN ID
      // ====================================

      final reference = FirebaseDatabase.instance.ref(
        'agrisense/history/'
        '${user.uid}/$plantId/$timestamp',
      );

      await reference.set({
        'plant_id': plantId,
        'plant_name': plantName,
        'timestamp_ms': timestamp,
        'device_id': reading.deviceId,
        'soil1_adc': reading.soil1Adc,
        'soil2_adc': reading.soil2Adc,
        'soil1_percent_estimate': reading.soil1Percent,
        'soil2_percent_estimate': reading.soil2Percent,
        'temperature_c': reading.temperature,
        'air_humidity_percent': reading.airHumidity,
        'light_adc': reading.lightAdc,
        'light_available': reading.lightAvailable,
        'pump_command': reading.pumpCommand,
        'pump_mode': reading.pumpMode,
      });

      lastSavedTimestamp = timestamp;

      debugPrint(
        'Riwayat tersimpan: '
        '$plantName - $timestamp',
      );
    } catch (e) {
      debugPrint('Gagal mencatat riwayat: $e');
    } finally {
      saving = false;
    }
  }

  Future<void> stop() async {
    await subscription?.cancel();
    subscription = null;
  }
}
