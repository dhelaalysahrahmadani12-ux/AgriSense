import 'package:flutter/material.dart';

import '../config/app_colors.dart';

// ==========================================
// DEKORASI KARTU AGRISENSE PREMIUM
// BLOSSOM & LILAC THEME
// ==========================================

BoxDecoration cardDecoration() {
  return BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(21),
    boxShadow: [
      BoxShadow(
        color: lilac.withValues(alpha: 0.20),
        blurRadius: 16,
        offset: const Offset(0, 5),
      ),
    ],
  );
}
