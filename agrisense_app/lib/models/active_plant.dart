import 'package:flutter/foundation.dart';

// Nama tanaman yang sedang dipilih.
// Dapat dibaca dan diperbarui oleh halaman lain.
final ValueNotifier<String> activePlantName = ValueNotifier<String>(
  'Tanaman Utama',
);
