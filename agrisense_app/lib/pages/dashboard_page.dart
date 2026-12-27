import 'package:flutter/material.dart';

import '../config/app_colors.dart';
import '../models/active_plant.dart';
import '../services/firebase_service.dart';
import '../widgets/sensor_card.dart';
import '../widgets/section_title.dart';
import '../widgets/app_card_decoration.dart';

// =======================================
// BERANDA AGRISENSE PREMIUM + FIREBASE
// =======================================

class PremiumDashboard extends StatefulWidget {
  const PremiumDashboard({super.key});

  @override
  State<PremiumDashboard> createState() => _PremiumDashboardState();
}

class _PremiumDashboardState extends State<PremiumDashboard> {
  late final Stream<SensorReading?> sensorStream;

  @override
  void initState() {
    super.initState();

    sensorStream = FirebaseService.instance.watchLatestSensors();
  }

  String formatNumber(double? value, {int decimals = 1}) {
    if (value == null) return '--';
    return value.toStringAsFixed(decimals);
  }

  // =======================================
  // KARTU STATUS KONEKSI
  // =======================================

  Widget buildConnectionStatus({
    required SensorReading? reading,
    required bool isLoading,
    required bool hasError,
  }) {
    String status;
    IconData statusIcon;
    Color indicatorColor;

    if (hasError) {
      status = 'Gagal membaca Firebase';
      statusIcon = Icons.error_outline_rounded;
      indicatorColor = const Color(0xFFBC505E);
    } else if (isLoading) {
      status = 'Menghubungkan Firebase...';
      statusIcon = Icons.sync_rounded;
      indicatorColor = const Color(0xFFAA792D);
    } else if (reading == null) {
      status = 'Belum ada data sensor';
      statusIcon = Icons.cloud_off_rounded;
      indicatorColor = const Color(0xFFAA792D);
    } else if (reading.isRecent) {
      status = 'Data ESP32 terbaru tersedia';
      statusIcon = Icons.wifi_rounded;
      indicatorColor = const Color(0xFF37865D);
    } else {
      status = 'Data ESP32 belum diperbarui';
      statusIcon = Icons.history_rounded;
      indicatorColor = const Color(0xFFAA792D);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(15),
      ),
      child: Row(
        children: [
          Icon(statusIcon, color: darkPlum, size: 21),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              status,
              style: const TextStyle(
                color: darkPlum,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Icon(Icons.circle, size: 9, color: indicatorColor),
        ],
      ),
    );
  }

  // =======================================
  // HEADER PREMIUM
  // =======================================

  Widget buildHeader({
    required SensorReading? reading,
    required bool isLoading,
    required bool hasError,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(22, 24, 22, 30),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [lilac, blossom],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.only(
          bottomLeft: Radius.circular(30),
          bottomRight: Radius.circular(30),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: const Icon(Icons.spa_rounded, color: darkPlum, size: 26),
              ),

              const SizedBox(width: 12),

              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'AgriSense',
                      style: TextStyle(
                        color: darkPlum,
                        fontSize: 25,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      'Smart Irrigation System',
                      style: TextStyle(color: softText, fontSize: 12),
                    ),
                  ],
                ),
              ),

              const Icon(
                Icons.notifications_none_rounded,
                color: darkPlum,
                size: 27,
              ),
            ],
          ),

          const SizedBox(height: 30),

          const Text(
            'Selamat Datang!',
            style: TextStyle(
              color: darkPlum,
              fontSize: 26,
              fontWeight: FontWeight.bold,
            ),
          ),

          const SizedBox(height: 6),

          const Text(
            'Pantau kondisi tanaman dan kebutuhan '
            'air secara lebih mudah.',
            style: TextStyle(color: softText, fontSize: 13, height: 1.5),
          ),

          const SizedBox(height: 22),

          buildConnectionStatus(
            reading: reading,
            isLoading: isLoading,
            hasError: hasError,
          ),
        ],
      ),
    );
  }

  // =======================================
  // TANAMAN AKTIF
  // =======================================

  Widget buildActivePlant() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: cardDecoration(),
      child: Row(
        children: [
          const CircleAvatar(
            backgroundColor: lightGreen,
            radius: 29,
            child: Icon(Icons.local_florist_rounded, color: primary, size: 32),
          ),

          const SizedBox(width: 15),

          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ValueListenableBuilder<String>(
                  valueListenable: activePlantName,
                  builder: (context, plantName, child) {
                    return Text(
                      plantName,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: darkGreen,
                      ),
                    );
                  },
                ),

                const SizedBox(height: 5),

                const Text(
                  'Perangkat AgriSense 01',
                  style: TextStyle(color: softText, fontSize: 12),
                ),
              ],
            ),
          ),

          const Icon(Icons.chevron_right_rounded, color: primary),
        ],
      ),
    );
  }

  // =======================================
  // MONITORING SENSOR ASLI
  // =======================================

  Widget buildMonitoring(SensorReading? data) {
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: PremiumSensorCard(
                title: 'Tanah 1',
                value: formatNumber(data?.soil1Percent),
                unit: '%',
                icon: Icons.grass_rounded,
                description: 'Estimasi kelembapan',
              ),
            ),

            const SizedBox(width: 12),

            Expanded(
              child: PremiumSensorCard(
                title: 'Tanah 2',
                value: formatNumber(data?.soil2Percent),
                unit: '%',
                icon: Icons.grass_rounded,
                description: 'Estimasi kelembapan',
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
                value: formatNumber(data?.temperature),
                unit: '°C',
                icon: Icons.thermostat_rounded,
                description: 'Sensor DHT22',
              ),
            ),

            const SizedBox(width: 12),

            Expanded(
              child: PremiumSensorCard(
                title: 'Kelembapan',
                value: formatNumber(data?.airHumidity),
                unit: '%',
                icon: Icons.water_drop_rounded,
                description: 'Udara DHT22',
              ),
            ),
          ],
        ),

        const SizedBox(height: 12),

        // ===================================
        // SENSOR LDR OPSIONAL
        // ===================================
        Container(
          padding: const EdgeInsets.all(19),
          decoration: cardDecoration(),
          child: Row(
            children: [
              const CircleAvatar(
                radius: 27,
                backgroundColor: softPink,
                child: Icon(
                  Icons.wb_sunny_rounded,
                  color: Color(0xFFB76B9B),
                  size: 27,
                ),
              ),

              const SizedBox(width: 16),

              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Sensor Cahaya LDR',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: darkGreen,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Pembacaan analog',
                      style: TextStyle(fontSize: 12, color: softText),
                    ),
                  ],
                ),
              ),

              const SizedBox(width: 8),

              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      data == null
                          ? '--'
                          : !data.lightAvailable
                          ? 'Belum ada'
                          : data.lightAdc?.toString() ?? '--',
                      textAlign: TextAlign.end,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                        color: darkGreen,
                      ),
                    ),

                    const SizedBox(height: 3),

                    Text(
                      data != null && !data.lightAvailable
                          ? 'Belum terpasang'
                          : 'ADC',
                      textAlign: TextAlign.end,
                      style: const TextStyle(fontSize: 10, color: softText),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // =======================================
  // STATUS PENYIRAMAN
  // =======================================

  Widget buildPumpStatus(SensorReading? data) {
    final mode = data?.pumpMode ?? 'UNKNOWN';
    final command = data?.pumpCommand ?? 'UNKNOWN';

    return Container(
      padding: const EdgeInsets.all(19),
      decoration: cardDecoration(),
      child: Row(
        children: [
          const CircleAvatar(
            radius: 26,
            backgroundColor: lightGreen,
            child: Icon(Icons.water_drop_rounded, color: primary, size: 27),
          ),

          const SizedBox(width: 15),

          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Pompa Air',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: darkGreen,
                  ),
                ),

                const SizedBox(height: 4),

                Text(
                  mode == 'MONITOR_ONLY' ? 'Mode monitoring' : 'Mode: $mode',
                  style: const TextStyle(fontSize: 12, color: softText),
                ),

                const SizedBox(height: 4),

                Text(
                  'Perintah terakhir: $command',
                  style: const TextStyle(fontSize: 11, color: softText),
                ),
              ],
            ),
          ),

          const Chip(
            label: Text('Belum dikontrol'),
            labelStyle: TextStyle(fontSize: 10, color: Color(0xFF98640F)),
            backgroundColor: Color(0xFFFFF3DC),
            side: BorderSide.none,
          ),
        ],
      ),
    );
  }

  // =======================================
  // RINGKASAN AI
  // =======================================

  Widget buildAiSummary() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(21),
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [blossom, lilac]),
        borderRadius: BorderRadius.circular(22),
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, color: darkPlum),
              SizedBox(width: 9),
              Text(
                'Random Forest',
                style: TextStyle(
                  color: darkPlum,
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),

          SizedBox(height: 13),

          Text(
            'Prediksi belum tersedia',
            style: TextStyle(
              color: darkPlum,
              fontSize: 19,
              fontWeight: FontWeight.bold,
            ),
          ),

          SizedBox(height: 6),

          Text(
            'Data sensor sudah dapat dibaca '
            'dari Firebase. Model Machine Learning '
            'akan diintegrasikan pada tahap berikutnya.',
            style: TextStyle(color: softText, fontSize: 12, height: 1.5),
          ),
        ],
      ),
    );
  }

  // =======================================
  // TAMPILAN UTAMA
  // =======================================

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<SensorReading?>(
      stream: sensorStream,
      builder: (context, snapshot) {
        final reading = snapshot.data;
        final hasError = snapshot.hasError;
        final isLoading =
            snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData &&
            !hasError;

        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              buildHeader(
                reading: reading,
                isLoading: isLoading,
                hasError: hasError,
              ),

              Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SectionTitle(
                      title: 'Tanaman Aktif',
                      subtitle: 'Monitoring tanaman AgriSense',
                    ),

                    const SizedBox(height: 14),

                    buildActivePlant(),

                    const SizedBox(height: 27),

                    const SectionTitle(
                      title: 'Monitoring Sensor',
                      subtitle: 'Data dari Firebase Realtime Database',
                    ),

                    const SizedBox(height: 15),

                    buildMonitoring(hasError ? null : reading),

                    const SizedBox(height: 13),

                    // INFORMASI UPDATE SENSOR
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: lightGreen,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.update_rounded,
                            color: primary,
                            size: 21,
                          ),

                          const SizedBox(width: 10),

                          Expanded(
                            child: Text(
                              reading == null
                                  ? 'Menunggu pembacaan ESP32'
                                  : 'Pembaruan terakhir: '
                                        '${reading.lastUpdateText}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: darkGreen,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 27),

                    const SectionTitle(
                      title: 'Status Penyiraman',
                      subtitle: 'Informasi perintah pompa dari ESP32',
                    ),

                    const SizedBox(height: 14),

                    buildPumpStatus(hasError ? null : reading),

                    const SizedBox(height: 27),

                    const SectionTitle(
                      title: 'AgriSense AI',
                      subtitle: 'Analisis kebutuhan penyiraman',
                    ),

                    const SizedBox(height: 14),

                    buildAiSummary(),

                    const SizedBox(height: 20),

                    const Text(
                      'Persentase tanah belum dikalibrasi. '
                      'Pemilihan tanaman aktif masih '
                      'tersimpan di HP dan belum '
                      'menandai data sensor di Firebase.',
                      style: TextStyle(
                        color: softText,
                        fontSize: 11,
                        height: 1.5,
                      ),
                    ),

                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
