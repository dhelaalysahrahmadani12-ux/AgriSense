import 'package:firebase_database/firebase_database.dart';

// =======================================
// MODEL DATA SENSOR AGRISENSE
// =======================================

class SensorReading {
  final int? soil1Adc;
  final int? soil2Adc;
  final double? soil1Percent;
  final double? soil2Percent;
  final double? temperature;
  final double? airHumidity;
  final int? lightAdc;
  final bool lightAvailable;
  final String pumpCommand;
  final String pumpMode;
  final String calibrationStatus;
  final String deviceId;
  final int? updatedAtMs;

  const SensorReading({
    required this.soil1Adc,
    required this.soil2Adc,
    required this.soil1Percent,
    required this.soil2Percent,
    required this.temperature,
    required this.airHumidity,
    required this.lightAdc,
    required this.lightAvailable,
    required this.pumpCommand,
    required this.pumpMode,
    required this.calibrationStatus,
    required this.deviceId,
    required this.updatedAtMs,
  });

  static double? _toDouble(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString());
  }

  static int? _toInt(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toInt();
    return int.tryParse(value.toString());
  }

  factory SensorReading.fromMap(Map<String, dynamic> data) {
    return SensorReading(
      soil1Adc: _toInt(data['soil1_adc']),
      soil2Adc: _toInt(data['soil2_adc']),
      soil1Percent: _toDouble(data['soil1_percent_estimate']),
      soil2Percent: _toDouble(data['soil2_percent_estimate']),
      temperature: _toDouble(data['temperature_c']),
      airHumidity: _toDouble(data['air_humidity_percent']),
      lightAdc: _toInt(data['light_adc']),
      lightAvailable: data['light_available'] == true,
      pumpCommand: data['pump_command']?.toString() ?? 'UNKNOWN',
      pumpMode: data['pump_mode']?.toString() ?? 'UNKNOWN',
      calibrationStatus: data['calibration_status']?.toString() ?? 'UNKNOWN',
      deviceId: data['device_id']?.toString() ?? 'agrisense_01',
      updatedAtMs: _toInt(data['updated_at_ms']),
    );
  }

  bool get isRecent {
    if (updatedAtMs == null) return false;

    final now = DateTime.now().millisecondsSinceEpoch;
    final difference = now - updatedAtMs!;

    // Data dianggap terbaru jika berumur
    // maksimal 30 detik dan waktunya valid.
    return difference >= 0 && difference <= 30000;
  }

  String get lastUpdateText {
    if (updatedAtMs == null) {
      return 'Waktu belum tersedia';
    }

    final date = DateTime.fromMillisecondsSinceEpoch(updatedAtMs!);

    final hour = date.hour.toString().padLeft(2, '0');
    final minute = date.minute.toString().padLeft(2, '0');
    final second = date.second.toString().padLeft(2, '0');

    return '$hour:$minute:$second';
  }
}

// =======================================
// FIREBASE SERVICE
// =======================================

class FirebaseService {
  FirebaseService._();

  static final FirebaseService instance = FirebaseService._();

  final DatabaseReference _latestReference = FirebaseDatabase.instance.ref(
    'agrisense/latest',
  );

  // Firebase mengirim pembaruan setiap kali
  // nilai pada agrisense/latest berubah.
  Stream<SensorReading?> watchLatestSensors() {
    return _latestReference.onValue.map((event) {
      final rawData = event.snapshot.value;

      if (rawData == null) {
        return null;
      }

      if (rawData is! Map) {
        throw const FormatException(
          'Format data sensor Firebase tidak sesuai.',
        );
      }

      final data = <String, dynamic>{};

      rawData.forEach((key, value) {
        data[key.toString()] = value;
      });

      return SensorReading.fromMap(data);
    });
  }
}
