
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';

import '../config/app_colors.dart';
import '../services/auth_service.dart';

// ==========================================
// KONTROL POMPA AGRISENSE
// BLOSSOM & LILAC DESIGN
// ==========================================

class PumpPage extends StatefulWidget {
  const PumpPage({super.key});

  @override
  State<PumpPage> createState() => _PumpPageState();
}

class _PumpPageState extends State<PumpPage> {
  // ==========================================
  // KONEKSI FIREBASE ASLI
  // ==========================================

  final DatabaseReference _controlRef = FirebaseDatabase.instance.ref(
    'agrisense/control',
  );

  final DatabaseReference _statusRef = FirebaseDatabase.instance.ref(
    'agrisense/pump_status',
  );

  String _selectedMode = 'MANUAL';
  bool _busy = false;

  // ==========================================
  // HAK AKSES ADMIN DAN VIEWER
  // ==========================================

  bool get _isAdmin => AuthService.isAdmin;

  Map<String, dynamic> _asMap(Object? value) {
    if (value is! Map) return {};

    return value.map((key, data) => MapEntry(key.toString(), data));
  }

  // ==========================================
  // PENGIRIMAN PERINTAH POMPA ASLI
  // ==========================================

  Future<void> _sendCommand(String command, {String? mode}) async {
    if (_busy) return;

    if (FirebaseAuth.instance.currentUser == null) {
      _showMessage('Firebase belum login.');
      return;
    }

    // PEMBATASAN AKSES VIEWER
    if (!_isAdmin) {
      _showMessage('Kontrol pompa hanya tersedia untuk Admin.');
      return;
    }

    final nextMode = mode ?? _selectedMode;

    setState(() => _busy = true);

    try {
      await _controlRef.set({
        'mode': nextMode,
        'command': command,
        'duration_ms': 0,
        'request_id': DateTime.now().microsecondsSinceEpoch.toString(),
        'created_at_ms': ServerValue.timestamp,
      });

      if (!mounted) return;

      setState(() => _selectedMode = nextMode);

      _showMessage('Perintah dikirim. Periksa status balasan ESP32.');
    } catch (error) {
      _showMessage('Gagal mengirim perintah: $error');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  // ==========================================
  // FORMAT WAKTU ASLI
  // ==========================================

  String _formatTime(Object? timestamp) {
    if (timestamp is! num) return '-';

    final dt = DateTime.fromMillisecondsSinceEpoch(timestamp.toInt());

    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');

    return '$h:$m:$s';
  }

  // ==========================================
  // DESAIN STATUS LIVE
  // ==========================================

  Widget buildLiveStatus({required bool isRecent}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.90),
        borderRadius: BorderRadius.circular(30),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isRecent
                  ? const Color(0xFF76A98B)
                  : const Color(0xFFAE91CD),
            ),
          ),

          const SizedBox(width: 7),

          Text(
            isRecent ? 'STATUS LIVE • AKTIF' : 'STATUS LIVE • MENUNGGU',
            style: const TextStyle(
              color: darkPlum,
              fontSize: 10,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.4,
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // DESAIN LINGKARAN POWER
  // ==========================================

  Widget buildPowerCircle({
    required String state,
    required bool isOn,
  }) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 350),
      width: 184,
      height: 184,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withValues(alpha: isOn ? 0.20 : 0.13),
        boxShadow: [
          BoxShadow(
            color: Colors.white.withValues(alpha: isOn ? 0.25 : 0.12),
            blurRadius: 25,
            spreadRadius: 6,
          ),
        ],
      ),

      child: AnimatedContainer(
        duration: const Duration(milliseconds: 350),
        width: 162,
        height: 162,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withValues(alpha: 0.25),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.25),
            width: 2,
          ),
        ),

        child: AnimatedContainer(
          duration: const Duration(milliseconds: 350),
          width: 140,
          height: 140,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              colors: isOn
                  ? [const Color(0xFFF7EFFF), const Color(0xFFECE5FC)]
                  : [const Color(0xFFFFF6FA), const Color(0xFFFCE8F3)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.90),
              width: 4,
            ),

            boxShadow: [
              BoxShadow(
                color: Colors.white.withValues(alpha: 0.65),
                blurRadius: 20,
                spreadRadius: 3,
              ),

              BoxShadow(
                color: deepPurple.withValues(alpha: 0.12),
                blurRadius: 15,
                offset: const Offset(0, 5),
              ),
            ],
          ),

          child: Container(
            width: 126,
            height: 126,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: isOn
                    ? const Color(0xFFC9B5E5)
                    : const Color(0xFFE9CDDE),
                width: 1.4,
              ),
            ),

            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.power_settings_new_rounded,
                  size: 43,
                  color: darkPlum,
                ),

                const SizedBox(height: 7),

                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    state,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    style: TextStyle(
                      color: darkPlum,
                      fontSize: state.length > 8 ? 12 : 24,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ==========================================
  // KARTU STATUS POMPA
  // ==========================================

  Widget buildPumpStatusCard({
    required String state,
    required String mode,
    required String note,
    required bool enabled,
    required bool isRecent,
    required Object? updated,
  }) {
    // Hanya untuk menentukan warna tampilan.
    // Tidak mengubah status maupun kontrol pompa.

    final isOn = isRecent && state.toUpperCase() == 'ON';

    return AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      decoration: BoxDecoration(
        gradient: isOn ? activePumpGradient : blossomGradient,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.40),
        ),
        boxShadow: [
          BoxShadow(
            color: lilac.withValues(alpha: 0.30),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),

      child: Column(
        children: [
          // STATUS LIVE ESP32

          buildLiveStatus(isRecent: isRecent),

          const SizedBox(height: 24),

          // LINGKARAN POWER ON/OFF

          buildPowerCircle(state: state, isOn: isOn),

          const SizedBox(height: 24),

          // MODE PERANGKAT

          Text(
            'Mode perangkat: $mode',
            style: const TextStyle(
              color: darkPlum,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),

          const SizedBox(height: 8),

          // STATUS PEMBARUAN ESP32

          Text(
            isRecent
                ? 'Status terbaru • ${_formatTime(updated)}'
                : 'Status belum diperbarui / perangkat offline',
            style: const TextStyle(
              color: darkPlum,
              fontSize: 12,
            ),
            textAlign: TextAlign.center,
          ),

          const SizedBox(height: 12),

          // CATATAN DARI FIREBASE

          Text(
            note,
            style: const TextStyle(
              color: darkPlum,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
            textAlign: TextAlign.center,
          ),

          const SizedBox(height: 9),

          // STATUS PENGAMAN FIRMWARE

          Text(
            enabled
                ? 'Uji manual diizinkan oleh firmware'
                : 'Pompa masih dikunci di firmware (aman)',
            style: const TextStyle(
              color: darkPlum,
              fontSize: 12,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  // ==========================================
  // TOMBOL PILIHAN MODE
  // ==========================================

  Widget buildModeOption({
    required String label,
    required String mode,
  }) {
    final selected = _selectedMode == mode;

    return Expanded(
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        decoration: BoxDecoration(
          gradient: selected ? buttonGradient : null,
          color: selected ? null : const Color(0xFFF7F3FA),
          borderRadius: BorderRadius.circular(10),
        ),

        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(10),

          child: InkWell(
            borderRadius: BorderRadius.circular(10),

            // PERINTAH ASLI TETAP DIPERTAHANKAN
            // HANYA ADMIN YANG DAPAT MENGUBAH MODE

            onTap: _busy || !_isAdmin
                ? null
                : () => _sendCommand('OFF', mode: mode),

            child: Padding(
              padding: const EdgeInsets.symmetric(
                vertical: 13,
                horizontal: 5,
              ),

              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: _busy ? softText : darkPlum,
                  fontSize: 12,
                  fontWeight:
                      selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ==========================================
  // KARTU MODE OPERASI
  // ==========================================

  Widget buildModeCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(19),
        border: Border.all(color: softBorder, width: 0.8),
        boxShadow: [
          BoxShadow(
            color: lilac.withValues(alpha: 0.13),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),

      child: Column(
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Mode Operasi',
                  style: TextStyle(
                    color: darkPlum,
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),

              Text(
                _selectedMode == 'MANUAL'
                    ? 'Mode manual dipilih'
                    : 'Mode AUTO dipilih',
                style: const TextStyle(
                  color: softText,
                  fontSize: 10,
                ),
              ),
            ],
          ),

          const SizedBox(height: 13),

          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0xFFF7F3FA),
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: softBorder),
            ),

            child: Row(
              children: [
                buildModeOption(
                  label: 'Manual',
                  mode: 'MANUAL',
                ),

                const SizedBox(width: 4),

                buildModeOption(
                  label: 'Otomatis (saran)',
                  mode: 'AUTO',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // TOMBOL NYALAKAN POMPA
  // ==========================================

  Widget buildOnButton() {
    // Kondisi tombol asli dengan tambahan akses Admin.

    final canTurnOn =
        _isAdmin && !_busy && _selectedMode == 'MANUAL';

    return Expanded(
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        decoration: BoxDecoration(
          gradient: canTurnOn ? buttonGradient : null,
          color: canTurnOn ? null : const Color(0xFFECE7F1),
          borderRadius: BorderRadius.circular(15),
          boxShadow: canTurnOn
              ? [
                  BoxShadow(
                    color: lilac.withValues(alpha: 0.20),
                    blurRadius: 9,
                    offset: const Offset(0, 4),
                  ),
                ]
              : [],
        ),

        child: FilledButton.icon(
          // FUNGSI NYALAKAN ASLI
          // HANYA ADMIN YANG DAPAT MENGIRIM PERINTAH

          onPressed: canTurnOn
              ? () => _sendCommand('ON')
              : null,

          style: FilledButton.styleFrom(
            backgroundColor: Colors.transparent,
            disabledBackgroundColor: Colors.transparent,
            foregroundColor: darkPlum,
            disabledForegroundColor: softText,
            shadowColor: Colors.transparent,
            elevation: 0,
            padding: const EdgeInsets.symmetric(
              vertical: 16,
              horizontal: 5,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(15),
            ),
          ),

          icon: const Icon(
            Icons.power_settings_new_rounded,
            size: 19,
          ),

          label: const Text(
            'NYALAKAN',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ),
    );
  }

  // ==========================================
  // TOMBOL MATIKAN POMPA
  // ==========================================

  Widget buildOffButton() {
    return Expanded(
      child: OutlinedButton.icon(
        // FUNGSI MATIKAN ASLI
        // HANYA ADMIN YANG DAPAT MENGIRIM PERINTAH

        onPressed: _busy || !_isAdmin
            ? null
            : () => _sendCommand('MATIKAN'),

        style: OutlinedButton.styleFrom(
          backgroundColor: softPink,
          foregroundColor: darkPlum,
          disabledForegroundColor: softText,
          side: const BorderSide(
            color: Color(0xFFEBC9DC),
            width: 1,
          ),
          padding: const EdgeInsets.symmetric(
            vertical: 16,
            horizontal: 5,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
          ),
        ),

        icon: const Icon(
          Icons.power_off_rounded,
          size: 19,
        ),

        label: const Text(
          'MATIKAN',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }

  // ==========================================
  // KARTU INFORMASI PENGAMAN
  // ==========================================

  Widget buildSafetyCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [softPink, lavender],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: softBorder, width: 1),
      ),

      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(12),
            ),

            child: const Icon(
              Icons.shield_outlined,
              color: darkPlum,
              size: 24,
            ),
          ),

          const SizedBox(width: 12),

          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Pengaman aktif di firmware',
                  style: TextStyle(
                    color: darkPlum,
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
                ),

                SizedBox(height: 5),

                // INFORMASI PENGAMAN ASLI

                Text(
                  'Mode AUTO belum menyalakan pompa karena Random Forest dan kalibrasi belum selesai. '
                  'Tombol manual mengirim perintah, tetapi firmware tetap menolak ON sampai pengaman '
                  'ALLOW_MANUAL_PUMP diaktifkan setelah pengujian fisik.',
                  style: TextStyle(
                    color: darkGreen,
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // TAMPILAN UTAMA HALAMAN POMPA
  // ==========================================

  @override
  Widget build(BuildContext context) {
    // Memperbarui hak akses secara otomatis
    // ketika Admin login atau logout.

    return StreamBuilder<User?>(
      stream: AuthService.authChanges,
      initialData: AuthService.currentUser,

      builder: (context, authSnapshot) {
        return ListView(
          padding: const EdgeInsets.all(20),

          children: [
            const SizedBox(height: 12),

            // HEADER

            const Text(
              'KONTROL IRIGASI',
              style: TextStyle(
                color: deepPurple,
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.8,
              ),
            ),

            const SizedBox(height: 6),

            const Text(
              'Kontrol Pompa',
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.bold,
                color: darkGreen,
              ),
            ),

            const SizedBox(height: 6),

            const Text(
              'Perintah nirkabel melalui Firebase ke ESP32.',
              style: TextStyle(
                color: softText,
                fontSize: 13,
              ),
            ),

            const SizedBox(height: 22),

            // ======================================
            // PEMBACAAN STATUS FIREBASE ASLI
            // ======================================

            StreamBuilder<DatabaseEvent>(
              stream: _statusRef.onValue,

              builder: (context, snapshot) {
                final data = _asMap(
                  snapshot.data?.snapshot.value,
                );

                final state =
                    data['state']?.toString() ?? 'TIDAK TERSEDIA';

                final mode =
                    data['mode']?.toString() ?? '-';

                final note =
                    data['note']?.toString() ?? 'Menunggu ESP32...';

                final enabled =
                    data['manual_enabled'] == true;

                final updated = data['updated_at_ms'];

                final ageMs = updated is num
                    ? DateTime.now().millisecondsSinceEpoch -
                        updated.toInt()
                    : null;

                final isRecent =
                    ageMs != null && ageMs >= 0 && ageMs <= 30000;

                return buildPumpStatusCard(
                  state: state,
                  mode: mode,
                  note: note,
                  enabled: enabled,
                  isRecent: isRecent,
                  updated: updated,
                );
              },
            ),

            const SizedBox(height: 18),

            // ======================================
            // MODE OPERASI
            // ======================================

            buildModeCard(),

            const SizedBox(height: 22),

            // ======================================
            // KONTROL MANUAL
            // ======================================

            const Text(
              'Kontrol Manual',
              style: TextStyle(
                color: darkGreen,
                fontSize: 15,
                fontWeight: FontWeight.bold,
              ),
            ),

            const SizedBox(height: 12),

            Row(
              children: [
                buildOnButton(),

                const SizedBox(width: 10),

                buildOffButton(),
              ],
            ),

            const SizedBox(height: 20),

            // ======================================
            // INFORMASI PENGAMAN FIRMWARE
            // ======================================

            buildSafetyCard(),

            const SizedBox(height: 24),
          ],
        );
      },
    );
  }
}
