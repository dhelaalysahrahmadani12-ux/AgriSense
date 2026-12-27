import 'package:flutter/material.dart';

import '../config/app_colors.dart';

// ==========================================
// JUDUL SETIAP BAGIAN HALAMAN
// BLOSSOM & LILAC THEME
// ==========================================

class SectionTitle extends StatelessWidget {
  final String title;
  final String subtitle;

  const SectionTitle({super.key, required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.bold,
            color: darkPlum,
          ),
        ),

        const SizedBox(height: 5),

        Text(subtitle, style: const TextStyle(fontSize: 12, color: softText)),
      ],
    );
  }
}
