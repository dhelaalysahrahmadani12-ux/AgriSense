
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:agrisense_app/main.dart';

void main() {
  // ==========================================
  // TEST APLIKASI AGRISENSE
  // ==========================================

  testWidgets('AgriSense berhasil dijalankan', (
    WidgetTester tester,
  ) async {
    // Menjalankan aplikasi AgriSense
    await tester.pumpWidget(const AgriSenseApp());

    // Memastikan nama aplikasi muncul
    expect(find.text('AgriSense'), findsWidgets);

    // Memastikan halaman Beranda ditampilkan
    expect(find.text('Selamat Datang!'), findsOneWidget);

    // Memastikan menu navigasi tersedia
    expect(find.text('Beranda'), findsOneWidget);
    expect(find.text('Prediksi AI'), findsOneWidget);
  });

  testWidgets('Navigasi ke halaman Prediksi AI', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const AgriSenseApp());

    // Menekan menu Prediksi AI
    await tester.tap(
      find.byIcon(Icons.psychology_rounded),
    );

    await tester.pumpAndSettle();

    // Memastikan halaman Prediksi AI terbuka
    expect(
      find.text('AgriSense Intelligence'),
      findsOneWidget,
    );
  });
}
