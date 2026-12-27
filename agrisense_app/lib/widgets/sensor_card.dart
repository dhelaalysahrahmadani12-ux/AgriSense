import 'package:flutter/material.dart';

import '../config/app_colors.dart';
import 'app_card_decoration.dart';

// ==========================================
// KARTU MONITORING SENSOR AGRISENSE
// BLOSSOM & LILAC THEME
// ==========================================

class PremiumSensorCard extends StatelessWidget {
  final String title;
  final String value;
  final String unit;
  final String description;
  final IconData icon;

  const PremiumSensorCard({
    super.key,
    required this.title,
    required this.value,
    required this.unit,
    required this.description,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(17),
      decoration: cardDecoration(),

      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,

        children: [
          // ======================================
          // IKON SENSOR
          // ======================================

          Container(
            padding: const EdgeInsets.all(9),

            decoration: BoxDecoration(
              color: lavender,
              borderRadius: BorderRadius.circular(12),
            ),

            child: Icon(icon, color: deepPurple, size: 23),
          ),

          const SizedBox(height: 17),

          // ======================================
          // JUDUL SENSOR
          // ======================================
          Text(title, style: const TextStyle(fontSize: 13, color: softText)),

          const SizedBox(height: 6),

          // ======================================
          // NILAI SENSOR ASLI
          // ======================================
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,

            child: Row(
              children: [
                Text(
                  value,
                  style: const TextStyle(
                    fontSize: 27,
                    fontWeight: FontWeight.bold,
                    color: darkPlum,
                  ),
                ),

                Text(
                  unit,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: primary,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 7),

          // ======================================
          // DESKRIPSI SENSOR
          // ======================================
          Text(
            description,
            style: const TextStyle(fontSize: 10, color: softText),
          ),
        ],
      ),
    );
  }
}
