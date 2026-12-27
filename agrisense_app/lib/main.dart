import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'firebase_options.dart';
import 'config/app_colors.dart';
import 'pages/main_screen.dart';

// ==========================================
// INISIALISASI FIREBASE AGRISENSE
// KODE ASLI TETAP DIPERTAHANKAN
// ==========================================

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Menghubungkan aplikasi ke Firebase AgriSense.

  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  // Login anonim untuk membaca monitoring
  // dan riwayat ESP32.

  try {
    final auth = FirebaseAuth.instance;

    if (auth.currentUser == null) {
      await auth.signInAnonymously();
    }

    debugPrint('Firebase Authentication berhasil');
  } on FirebaseAuthException catch (e) {
    debugPrint('Firebase Auth gagal: ${e.code}');
  }

  // Riwayat tidak lagi dicatat oleh Flutter.
  // ESP32 sekarang mencatat langsung ke
  // agrisense/device_history.

  runApp(const AgriSenseApp());
}

// ==========================================
// TEMA UTAMA APLIKASI AGRISENSE
// BLOSSOM & LILAC
// ==========================================

class AgriSenseApp extends StatelessWidget {
  const AgriSenseApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AgriSense',

      debugShowCheckedModeBanner: false,

      theme: ThemeData(
        useMaterial3: true,

        // ======================================
        // PALET WARNA UTAMA
        // ======================================
        colorScheme:
            ColorScheme.fromSeed(
              seedColor: primary,
              brightness: Brightness.light,
            ).copyWith(
              primary: primary,
              onPrimary: Colors.white,

              primaryContainer: lavender,
              onPrimaryContainer: darkPlum,

              secondary: deepPurple,
              onSecondary: Colors.white,

              secondaryContainer: blossom,
              onSecondaryContainer: darkPlum,

              tertiary: babyBlue,
              onTertiary: darkPlum,

              surface: Colors.white,
              onSurface: darkPlum,
              onSurfaceVariant: softText,

              outline: softBorder,

              error: const Color(0xFFBC505E),
              onError: Colors.white,
            ),

        // ======================================
        // BACKGROUND APLIKASI
        // ======================================
        scaffoldBackgroundColor: background,

        // ======================================
        // WARNA APPBAR
        // ======================================
        appBarTheme: const AppBarTheme(
          backgroundColor: background,
          foregroundColor: darkPlum,
          surfaceTintColor: Colors.transparent,
        ),

        // ======================================
        // WARNA FILLED BUTTON
        // ======================================
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: primary,
            foregroundColor: Colors.white,

            disabledBackgroundColor: const Color(0xFFE9E1F1),

            disabledForegroundColor: softText,
          ),
        ),

        // ======================================
        // WARNA ELEVATED BUTTON
        // ======================================
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: lilac,
            foregroundColor: darkPlum,
          ),
        ),

        // ======================================
        // WARNA OUTLINED BUTTON
        // ======================================
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: deepPurple,
            side: const BorderSide(color: lilac),
          ),
        ),

        // ======================================
        // WARNA TEXT BUTTON
        // ======================================
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(foregroundColor: deepPurple),
        ),

        // ======================================
        // WARNA INPUT FORM
        // ======================================
        inputDecorationTheme: const InputDecorationTheme(
          labelStyle: TextStyle(color: softText),

          hintStyle: TextStyle(color: softText),

          prefixIconColor: primary,

          enabledBorder: OutlineInputBorder(
            borderSide: BorderSide(color: softBorder),
          ),

          focusedBorder: OutlineInputBorder(
            borderSide: BorderSide(color: primary, width: 2),
          ),
        ),

        // ======================================
        // WARNA CHIP
        // ======================================
        chipTheme: const ChipThemeData(
          backgroundColor: Colors.white,
          selectedColor: lavender,
          checkmarkColor: deepPurple,

          labelStyle: TextStyle(color: darkPlum),
        ),

        // ======================================
        // WARNA DIVIDER
        // ======================================
        dividerTheme: const DividerThemeData(color: softBorder),

        // ======================================
        // WARNA LOADING INDICATOR
        // ======================================
        progressIndicatorTheme: const ProgressIndicatorThemeData(
          color: primary,
          linearTrackColor: lavender,
        ),

        // ======================================
        // WARNA SNACKBAR
        // ======================================
        snackBarTheme: const SnackBarThemeData(
          backgroundColor: darkPlum,

          contentTextStyle: TextStyle(color: Colors.white),

          actionTextColor: blossom,
        ),
      ),

      // HALAMAN UTAMA ASLI
      home: const MainScreen(),
    );
  }
}
