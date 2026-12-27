import 'package:flutter/material.dart';

// ==========================================
// BLOSSOM & LILAC - AGRISENSE THEME
// ==========================================

const Color primary = Color(0xFF9368BA);
const Color darkGreen = Color(0xFF30243D);
const Color lightGreen = Color(0xFFEDE4F8);
const Color background = Color(0xFFFAF7FC);
const Color softText = Color(0xFF756A82);

// WARNA TAMBAHAN

const Color blossom = Color(0xFFF8CADC);
const Color lilac = Color(0xFFC7ADE8);
const Color lavender = Color(0xFFEDE4F8);
const Color babyBlue = Color(0xFFBCD8F6);
const Color softPink = Color(0xFFFCE6EF);
const Color deepPurple = Color(0xFF7953A0);
const Color darkPlum = Color(0xFF30243D);
const Color softBorder = Color(0xFFE5D9F0);

// GRADIENT UTAMA

const LinearGradient blossomGradient = LinearGradient(
  colors: [lilac, blossom, babyBlue],
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
);

// GRADIENT POMPA AKTIF

const LinearGradient activePumpGradient = LinearGradient(
  colors: [Color(0xFFE69BC8), Color(0xFFC0A8E8), Color(0xFFA8C9F7)],
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
);

// GRADIENT TOMBOL

const LinearGradient buttonGradient = LinearGradient(
  colors: [blossom, lilac],
  begin: Alignment.centerLeft,
  end: Alignment.centerRight,
);
