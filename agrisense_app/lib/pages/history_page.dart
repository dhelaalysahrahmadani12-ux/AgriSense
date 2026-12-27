import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_colors.dart';
import '../widgets/app_card_decoration.dart';

// ==========================================
// JENIS GRAFIK
// ==========================================

enum ChartMetric { soil, temperature, humidity, light }

// ==========================================
// HALAMAN RIWAYAT AGRISENSE PREMIUM
// DATA LANGSUNG DARI ESP32
// ==========================================

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  final SharedPreferencesAsync prefs = SharedPreferencesAsync();

  List<Map<String, dynamic>> plants = [];

  int selectedPlantId = 1;
  bool isLoading = true;

  ChartMetric selectedMetric = ChartMetric.soil;

  @override
  void initState() {
    super.initState();
    loadPlants();
  }

  // ==========================================
  // MEMBACA TANAMAN TERSIMPAN DI HP
  // ==========================================

  Future<void> loadPlants() async {
    try {
      final saved = await prefs.getString('agrisense_plants');

      final activeId = await prefs.getInt('agrisense_active_id') ?? 1;

      List<Map<String, dynamic>> loaded = [];

      if (saved != null) {
        final decoded = jsonDecode(saved) as List;

        loaded = decoded.map((item) {
          return Map<String, dynamic>.from(item as Map);
        }).toList();
      }

      if (loaded.isEmpty) {
        loaded = [
          {'id': 1, 'name': 'Tanaman Utama', 'type': 'Belum ditentukan'},
        ];
      }

      if (!mounted) return;

      final exists = loaded.any((plant) => plant['id'] == activeId);

      setState(() {
        plants = loaded;

        selectedPlantId = exists
            ? activeId
            : (loaded.first['id'] as num).toInt();

        isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isLoading = false;
      });

      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Gagal membaca tanaman: $e')));
    }
  }

  String get selectedPlantName {
    for (final plant in plants) {
      if (plant['id'] == selectedPlantId) {
        return plant['name'].toString();
      }
    }

    return 'Tanaman';
  }

  // ==========================================
  // FORMAT WAKTU DAN NILAI
  // ==========================================

  String two(int value) {
    return value.toString().padLeft(2, '0');
  }

  String formatDate(int? timestamp) {
    if (timestamp == null || timestamp <= 0) {
      return 'Waktu tidak tersedia';
    }

    final date = DateTime.fromMillisecondsSinceEpoch(timestamp);

    return '${two(date.day)}/${two(date.month)}/'
        '${date.year}  '
        '${two(date.hour)}:${two(date.minute)}:'
        '${two(date.second)}';
  }

  String formatTime(int? timestamp) {
    if (timestamp == null || timestamp <= 0) {
      return '--:--';
    }

    final date = DateTime.fromMillisecondsSinceEpoch(timestamp);

    return '${two(date.hour)}:${two(date.minute)}';
  }

  double? toDouble(dynamic value) {
    if (value is num) return value.toDouble();
    if (value == null) return null;

    return double.tryParse(value.toString());
  }

  int? toInt(dynamic value) {
    if (value is num) return value.toInt();
    if (value == null) return null;

    return int.tryParse(value.toString());
  }

  String formatNumber(dynamic value) {
    final number = toDouble(value);

    if (number == null) return '--';

    return number.toStringAsFixed(1);
  }

  // ==========================================
  // DATA FIREBASE MENJADI DAFTAR
  // ==========================================

  List<Map<String, dynamic>> parseRecords(Object? raw) {
    if (raw is! Map) return [];

    final records = <Map<String, dynamic>>[];

    for (final entry in raw.entries) {
      if (entry.value is! Map) continue;

      final record = <String, dynamic>{};

      (entry.value as Map).forEach((key, value) {
        record[key.toString()] = value;
      });

      record['record_key'] = entry.key.toString();

      records.add(record);
    }

    // Terbaru ditampilkan paling atas.

    records.sort((a, b) {
      final aTime = toInt(a['timestamp_ms']) ?? 0;
      final bTime = toInt(b['timestamp_ms']) ?? 0;

      return bTime.compareTo(aTime);
    });

    return records;
  }

  // ==========================================
  // PILIHAN PARAMETER GRAFIK
  // ==========================================

  String metricTitle(ChartMetric metric) {
    switch (metric) {
      case ChartMetric.soil:
        return 'Kelembapan Tanah';

      case ChartMetric.temperature:
        return 'Suhu Udara';

      case ChartMetric.humidity:
        return 'Kelembapan Udara';

      case ChartMetric.light:
        return 'Cahaya LDR';
    }
  }

  String metricUnit(ChartMetric metric) {
    switch (metric) {
      case ChartMetric.soil:
        return '%';

      case ChartMetric.temperature:
        return '°C';

      case ChartMetric.humidity:
        return '%';

      case ChartMetric.light:
        return 'ADC';
    }
  }

  Widget metricButton(ChartMetric metric, IconData icon) {
    final selected = selectedMetric == metric;

    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        selected: selected,
        showCheckmark: false,
        selectedColor: lightGreen,
        backgroundColor: Colors.white,
        side: BorderSide(
          color: selected ? const Color(0xFFD3BCEB) : const Color(0xFFEDE4F8),
        ),
        avatar: Icon(icon, size: 18, color: primary),
        label: Text(
          metricTitle(metric),
          style: TextStyle(
            fontSize: 12,
            color: selected ? primary : darkGreen,
            fontWeight: selected ? FontWeight.bold : FontWeight.w500,
          ),
        ),
        onSelected: (_) {
          setState(() {
            selectedMetric = metric;
          });
        },
      ),
    );
  }

  // ==========================================
  // GRAFIK MONITORING PREMIUM
  // ==========================================

  Widget buildChart(List<Map<String, dynamic>> records) {
    final chronological = records.reversed.toList();

    List<double?> readField(String field) {
      return chronological.map((record) {
        return toDouble(record[field]);
      }).toList();
    }

    final List<List<double?>> series;
    final List<Color> colors;

    switch (selectedMetric) {
      case ChartMetric.soil:
        series = [
          readField('soil1_percent_estimate'),
          readField('soil2_percent_estimate'),
        ];

        colors = [const Color(0xFF9368BA), const Color(0xFFD477A5)];
        break;

      case ChartMetric.temperature:
        series = [readField('temperature_c')];

        colors = [const Color(0xFFCC7297)];
        break;

      case ChartMetric.humidity:
        series = [readField('air_humidity_percent')];

        colors = [const Color(0xFF709BD2)];
        break;

      case ChartMetric.light:
        series = [readField('light_adc')];

        colors = [const Color(0xFFB385BB)];
        break;
    }

    final hasValues = series.any(
      (line) => line.any((value) => value != null && value.isFinite),
    );

    final firstTime = chronological.isEmpty
        ? null
        : toInt(chronological.first['timestamp_ms']);

    final lastTime = chronological.isEmpty
        ? null
        : toInt(chronological.last['timestamp_ms']);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.show_chart_rounded, color: primary, size: 24),

              const SizedBox(width: 9),

              Expanded(
                child: Text(
                  metricTitle(selectedMetric),
                  style: const TextStyle(
                    color: darkGreen,
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),

              Text(
                metricUnit(selectedMetric),
                style: const TextStyle(color: softText, fontSize: 12),
              ),
            ],
          ),

          const SizedBox(height: 15),

          if (!hasValues)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 35),
              child: Center(
                child: Text(
                  'Belum ada data untuk grafik ini.',
                  style: TextStyle(color: softText),
                ),
              ),
            )
          else ...[
            if (selectedMetric == ChartMetric.soil)
              const Wrap(
                spacing: 16,
                runSpacing: 8,
                children: [
                  _ChartLegend(color: Color(0xFF9368BA), label: 'Tanah 1'),
                  _ChartLegend(color: Color(0xFFD477A5), label: 'Tanah 2'),
                ],
              ),

            const SizedBox(height: 15),

            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: math.max(310.0, chronological.length * 19.0 + 65),
                height: 210,
                child: CustomPaint(
                  painter: _SensorChartPainter(series: series, colors: colors),
                ),
              ),
            ),

            const SizedBox(height: 10),

            Row(
              children: [
                const Icon(
                  Icons.access_time_rounded,
                  size: 15,
                  color: softText,
                ),

                const SizedBox(width: 5),

                Text(
                  formatTime(firstTime),
                  style: const TextStyle(fontSize: 11, color: softText),
                ),

                const Spacer(),

                const Text(
                  'hingga',
                  style: TextStyle(fontSize: 11, color: softText),
                ),

                const Spacer(),

                Text(
                  formatTime(lastTime),
                  style: const TextStyle(fontSize: 11, color: softText),
                ),
              ],
            ),

            const SizedBox(height: 12),

            const Text(
              'Geser grafik ke samping untuk melihat '
              'pembacaan lainnya.',
              style: TextStyle(fontSize: 11, color: softText),
            ),
          ],
        ],
      ),
    );
  }

  // ==========================================
  // TAMPILAN NILAI SENSOR
  // ==========================================

  Widget buildReading({
    required String label,
    required String value,
    required IconData icon,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: primary, size: 19),

        const SizedBox(width: 8),

        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(color: softText, fontSize: 11),
              ),

              const SizedBox(height: 4),

              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  style: const TextStyle(
                    color: darkGreen,
                    fontWeight: FontWeight.bold,
                    fontSize: 17,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ==========================================
  // KARTU RIWAYAT SENSOR
  // ==========================================

  Widget buildHistoryCard(Map<String, dynamic> data) {
    final timestamp = toInt(data['timestamp_ms']);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(17),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.schedule_rounded, color: primary, size: 20),

              const SizedBox(width: 9),

              Expanded(
                child: Text(
                  formatDate(timestamp),
                  style: const TextStyle(
                    color: darkGreen,
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
              ),

              const Icon(
                Icons.check_circle_outline_rounded,
                color: primary,
                size: 18,
              ),
            ],
          ),

          const SizedBox(height: 14),

          const Divider(height: 1),

          const SizedBox(height: 13),

          Row(
            children: [
              Expanded(
                child: buildReading(
                  label: 'Tanah 1',
                  value: '${formatNumber(data['soil1_percent_estimate'])}%',
                  icon: Icons.grass_rounded,
                ),
              ),

              const SizedBox(width: 12),

              Expanded(
                child: buildReading(
                  label: 'Tanah 2',
                  value: '${formatNumber(data['soil2_percent_estimate'])}%',
                  icon: Icons.grass_rounded,
                ),
              ),
            ],
          ),

          const SizedBox(height: 16),

          Row(
            children: [
              Expanded(
                child: buildReading(
                  label: 'Suhu',
                  value: '${formatNumber(data['temperature_c'])}°C',
                  icon: Icons.thermostat_rounded,
                ),
              ),

              const SizedBox(width: 12),

              Expanded(
                child: buildReading(
                  label: 'Udara',
                  value: '${formatNumber(data['air_humidity_percent'])}%',
                  icon: Icons.water_drop_rounded,
                ),
              ),
            ],
          ),

          const SizedBox(height: 14),

          Text(
            data['light_available'] == true && data['light_adc'] != null
                ? 'Cahaya LDR: ${data['light_adc']} ADC'
                : 'Cahaya LDR: belum tersedia',
            style: const TextStyle(color: softText, fontSize: 12),
          ),

          const SizedBox(height: 8),

          const Text(
            'Sumber: ESP32 • Riwayat otomatis',
            style: TextStyle(color: softText, fontSize: 10),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // PEMILIH TANAMAN
  // ==========================================

  Widget buildPlantSelector() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Pilih Tanaman',
            style: TextStyle(
              color: darkGreen,
              fontWeight: FontWeight.bold,
              fontSize: 15,
            ),
          ),

          const SizedBox(height: 10),

          Row(
            children: [
              const Icon(Icons.eco_rounded, color: primary),

              const SizedBox(width: 12),

              Expanded(
                child: DropdownButton<int>(
                  isExpanded: true,
                  value: selectedPlantId,
                  underline: const SizedBox(),
                  items: plants.map((plant) {
                    return DropdownMenuItem<int>(
                      value: (plant['id'] as num).toInt(),
                      child: Text(
                        plant['name'].toString(),
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }).toList(),
                  onChanged: (value) {
                    if (value == null) return;

                    setState(() {
                      selectedPlantId = value;
                    });
                  },
                ),
              ),

              IconButton(
                tooltip: 'Perbarui daftar tanaman',
                onPressed: loadPlants,
                icon: const Icon(Icons.refresh_rounded, color: primary),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ==========================================
  // TAMPILAN UTAMA
  // ==========================================

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return const Center(child: CircularProgressIndicator(color: primary));
    }

    final user = FirebaseAuth.instance.currentUser;

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const SizedBox(height: 12),

        const Text(
          'DATA MONITORING',
          style: TextStyle(
            color: primary,
            fontSize: 11,
            fontWeight: FontWeight.bold,
            letterSpacing: 1.3,
          ),
        ),

        const SizedBox(height: 6),

        const Text(
          'Riwayat Sensor',
          style: TextStyle(
            color: darkGreen,
            fontSize: 28,
            fontWeight: FontWeight.bold,
          ),
        ),

        const SizedBox(height: 7),

        const Text(
          'Grafik monitoring otomatis '
          'berdasarkan tanaman yang dipilih.',
          style: TextStyle(color: softText, fontSize: 13, height: 1.5),
        ),

        const SizedBox(height: 24),

        buildPlantSelector(),

        const SizedBox(height: 24),

        if (user == null)
          const Card(
            child: ListTile(
              title: Text('Firebase belum login'),
              subtitle: Text('Periksa Firebase Authentication.'),
            ),
          )
        else
          StreamBuilder<DatabaseEvent>(
            key: ValueKey(selectedPlantId),

            // RIWAYAT LANGSUNG DARI ESP32
            stream: FirebaseDatabase.instance
                .ref(
                  'agrisense/device_history/'
                  '$selectedPlantId',
                )
                .orderByKey()
                .limitToLast(50)
                .onValue,

            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Container(
                  padding: const EdgeInsets.all(18),
                  decoration: cardDecoration(),
                  child: Text(
                    'Gagal membaca Firebase: '
                    '${snapshot.error}',
                    style: const TextStyle(color: Colors.redAccent),
                  ),
                );
              }

              if (!snapshot.hasData) {
                return const Padding(
                  padding: EdgeInsets.all(30),
                  child: Center(
                    child: CircularProgressIndicator(color: primary),
                  ),
                );
              }

              final records = parseRecords(snapshot.data!.snapshot.value);

              if (records.isEmpty) {
                return Container(
                  padding: const EdgeInsets.all(28),
                  decoration: cardDecoration(),
                  child: const Column(
                    children: [
                      Icon(Icons.history_rounded, color: primary, size: 45),

                      SizedBox(height: 12),

                      Text(
                        'Belum Ada Riwayat Otomatis',
                        style: TextStyle(
                          color: darkGreen,
                          fontWeight: FontWeight.bold,
                          fontSize: 17,
                        ),
                      ),

                      SizedBox(height: 9),

                      Text(
                        'ESP32 akan mencatat data ketika '
                        'tanaman aktif sudah dikonfirmasi '
                        'terpasang dan koneksi tersedia.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: softText,
                          fontSize: 12,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                );
              }

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Grafik Monitoring',
                    style: TextStyle(
                      color: darkGreen,
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),

                  const SizedBox(height: 6),

                  Text(
                    'Data otomatis $selectedPlantName',
                    style: const TextStyle(color: softText, fontSize: 12),
                  ),

                  const SizedBox(height: 14),

                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        metricButton(ChartMetric.soil, Icons.grass_rounded),

                        metricButton(
                          ChartMetric.temperature,
                          Icons.thermostat_rounded,
                        ),

                        metricButton(
                          ChartMetric.humidity,
                          Icons.water_drop_rounded,
                        ),

                        metricButton(ChartMetric.light, Icons.wb_sunny_rounded),
                      ],
                    ),
                  ),

                  const SizedBox(height: 15),

                  buildChart(records),

                  const SizedBox(height: 27),

                  Text(
                    'Riwayat $selectedPlantName',
                    style: const TextStyle(
                      color: darkGreen,
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),

                  const SizedBox(height: 13),

                  Container(
                    padding: const EdgeInsets.all(15),
                    decoration: BoxDecoration(
                      color: lightGreen,
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.analytics_outlined, color: primary),

                        const SizedBox(width: 12),

                        Expanded(
                          child: Text(
                            '${records.length} pembacaan '
                            'otomatis ditampilkan',
                            style: const TextStyle(
                              color: darkGreen,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 15),

                  ...records.map(buildHistoryCard),
                ],
              );
            },
          ),

        const SizedBox(height: 20),

        const Text(
          'Data dicatat oleh ESP32 setiap 60 detik '
          'ketika perangkat menyala, Wi-Fi terhubung, '
          'dan pemasangan tanaman sudah dikonfirmasi. '
          'Grafik menggunakan maksimal 50 catatan '
          'terakhir. Persentase tanah masih estimasi.',
          style: TextStyle(color: softText, fontSize: 11, height: 1.5),
        ),

        const SizedBox(height: 25),
      ],
    );
  }
}

// ==========================================
// LEGENDA GRAFIK
// ==========================================

class _ChartLegend extends StatelessWidget {
  final Color color;
  final String label;

  const _ChartLegend({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 17,
          height: 4,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(5),
          ),
        ),

        const SizedBox(width: 7),

        Text(label, style: const TextStyle(fontSize: 11, color: softText)),
      ],
    );
  }
}

// ==========================================
// PELUKIS GRAFIK SENSOR
// ==========================================

class _SensorChartPainter extends CustomPainter {
  final List<List<double?>> series;
  final List<Color> colors;

  _SensorChartPainter({required this.series, required this.colors});

  @override
  void paint(Canvas canvas, Size size) {
    const left = 48.0;
    const top = 18.0;
    const bottom = 20.0;
    const right = 15.0;

    final graphWidth = size.width - left - right;

    final graphHeight = size.height - top - bottom;

    if (graphWidth <= 0 || graphHeight <= 0) {
      return;
    }

    final values = <double>[];

    for (final line in series) {
      for (final value in line) {
        if (value != null && value.isFinite) {
          values.add(value);
        }
      }
    }

    if (values.isEmpty) return;

    double minY = values.reduce(math.min);
    double maxY = values.reduce(math.max);

    final originalRange = maxY - minY;

    final padding = originalRange == 0
        ? math.max(maxY.abs() * 0.05, 1.0)
        : originalRange * 0.15;

    minY -= padding;
    maxY += padding;

    final range = maxY - minY;

    double xFor(int index, int count) {
      if (count <= 1) {
        return left + graphWidth / 2;
      }

      return left + graphWidth * index / (count - 1);
    }

    double yFor(double value) {
      return top + graphHeight * (maxY - value) / range;
    }

    // ======================================
    // GARIS BANTU
    // ======================================

    final gridPaint = Paint()
      ..color = const Color(0xFFEAE0F2)
      ..strokeWidth = 1;

    for (int i = 0; i <= 4; i++) {
      final y = top + graphHeight * i / 4;

      canvas.drawLine(Offset(left, y), Offset(left + graphWidth, y), gridPaint);

      final labelValue = maxY - range * i / 4;

      final labelPainter = TextPainter(
        text: TextSpan(
          text: labelValue.toStringAsFixed(1),
          style: const TextStyle(color: Color(0xFF756A82), fontSize: 10),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      labelPainter.paint(canvas, Offset(2, y - labelPainter.height / 2));
    }

    // ======================================
    // GARIS SENSOR
    // ======================================

    for (int lineIndex = 0; lineIndex < series.length; lineIndex++) {
      final line = series[lineIndex];

      final color = colors[lineIndex];

      final linePaint = Paint()
        ..color = color
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;

      final pointPaint = Paint()
        ..color = color
        ..style = PaintingStyle.fill;

      final path = Path();

      bool hasPrevious = false;

      for (int i = 0; i < line.length; i++) {
        final value = line[i];

        if (value == null || !value.isFinite) {
          hasPrevious = false;
          continue;
        }

        final x = xFor(i, line.length);
        final y = yFor(value);

        if (!hasPrevious) {
          path.moveTo(x, y);
          hasPrevious = true;
        } else {
          path.lineTo(x, y);
        }

        canvas.drawCircle(Offset(x, y), 3, pointPaint);
      }

      canvas.drawPath(path, linePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _SensorChartPainter oldDelegate) {
    return true;
  }
}
