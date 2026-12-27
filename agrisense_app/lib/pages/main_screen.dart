
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../config/app_colors.dart';
import '../services/auth_service.dart';

import 'dashboard_page.dart';
import 'prediction_page.dart';
import 'pump_page.dart';
import 'history_page.dart';
import 'plants_page.dart';

// ==========================================
// MAIN SCREEN AGRISENSE
// BLOSSOM & LILAC THEME
// ADMIN DAN VIEWER
// ==========================================

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int selectedIndex = 0;

  bool _authBusy = false;

  // ==========================================
  // NAVIGASI ASLI
  // ==========================================

  final List<Widget> pages = const [
    PremiumDashboard(),
    PredictionPage(),
    PumpPage(),
    HistoryPage(),
    PlantsPage(),
  ];

  // ==========================================
  // NOTIFIKASI
  // ==========================================

  void showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  // ==========================================
  // DIALOG LOGIN ADMIN
  // ==========================================

  Future<void> showAdminLogin() async {
    if (_authBusy) return;

    setState(() => _authBusy = true);

    try {
      final success = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => const _AdminLoginDialog(),
      );

      if (!mounted) return;

      if (success == true) {
        setState(() {
          selectedIndex = 0;
        });

        showMessage('Login Admin berhasil');
      }
    } finally {
      if (mounted) {
        setState(() => _authBusy = false);
      }
    }
  }

  // ==========================================
  // LOGOUT ADMIN
  // ==========================================

  Future<void> logoutAdmin() async {
    if (_authBusy) return;

    setState(() => _authBusy = true);

    try {
      await AuthService.logoutAdmin();

      if (!mounted) return;

      setState(() {
        selectedIndex = 0;
      });

      showMessage('Anda sekarang masuk sebagai Viewer');
    } catch (e) {
      showMessage('Gagal kembali ke mode Viewer');
    } finally {
      if (mounted) {
        setState(() => _authBusy = false);
      }
    }
  }

  // ==========================================
  // STATUS PENGGUNA
  // ==========================================

  Widget buildAccessBar(User? user) {
    final isAdmin = AuthService.isAdmin;

    final roleName = user == null
        ? 'Belum terhubung'
        : isAdmin
            ? 'Admin'
            : 'Viewer';

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: 16,
        vertical: 10,
      ),
      decoration: const BoxDecoration(
        color: Color(0xFFFFFAFD),
        border: Border(
          bottom: BorderSide(color: softBorder),
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: lavender,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(
              isAdmin
                  ? Icons.admin_panel_settings_rounded
                  : Icons.visibility_rounded,
              color: deepPurple,
              size: 22,
            ),
          ),

          const SizedBox(width: 10),

          Expanded(
            child: Column(
              crossAxisAlignment:
                  CrossAxisAlignment.start,
              children: [
                Text(
                  roleName,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                    color: darkPlum,
                  ),
                ),
                Text(
                  user == null
                      ? 'Autentikasi belum tersedia'
                      : isAdmin
                          ? 'Akun operator'
                          : 'Akun pengunjung',
                  style: const TextStyle(
                    fontSize: 11,
                    color: softText,
                  ),
                ),
              ],
            ),
          ),

          if (_authBusy)
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2,
              ),
            )
          else
            OutlinedButton.icon(
              onPressed: isAdmin
                  ? logoutAdmin
                  : showAdminLogin,
              icon: Icon(
                isAdmin
                    ? Icons.logout_rounded
                    : Icons.login_rounded,
                size: 17,
              ),
              label: Text(
                isAdmin ? 'Logout' : 'Login Admin',
                style: const TextStyle(fontSize: 11),
              ),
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
    return StreamBuilder<User?>(
      stream: AuthService.authChanges,
      initialData: AuthService.currentUser,
      builder: (context, snapshot) {
        final user = snapshot.data;

        return Scaffold(
          backgroundColor: background,

          // ==================================
          // HALAMAN UTAMA
          // ==================================

          body: SafeArea(
            child: Column(
              children: [
                buildAccessBar(user),

                Expanded(
                  child: IndexedStack(
                    key: ValueKey(user?.uid),
                    index: selectedIndex,
                    children: pages,
                  ),
                ),
              ],
            ),
          ),

          // ==================================
          // BOTTOM NAVIGATION ASLI
          // ==================================

          bottomNavigationBar: NavigationBarTheme(
            data: NavigationBarThemeData(
              iconTheme:
                  WidgetStateProperty.resolveWith<
                      IconThemeData>((states) {
                final selected = states.contains(
                  WidgetState.selected,
                );

                return IconThemeData(
                  color: selected
                      ? deepPurple
                      : softText,
                );
              }),
            ),

            child: NavigationBar(
              backgroundColor:
                  const Color(0xFFFFFAFD),

              surfaceTintColor: Colors.transparent,

              shadowColor: lilac,

              indicatorColor: lilac,

              selectedIndex: selectedIndex,

              height: 76,

              labelTextStyle:
                  WidgetStateProperty.resolveWith<
                      TextStyle>((states) {
                final selected = states.contains(
                  WidgetState.selected,
                );

                return TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: selected
                      ? deepPurple
                      : softText,
                );
              }),

              onDestinationSelected: (index) {
                setState(() {
                  selectedIndex = index;
                });
              },

              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.home_rounded),
                  label: 'Beranda',
                ),

                NavigationDestination(
                  icon: Icon(Icons.psychology_rounded),
                  label: 'Prediksi AI',
                ),

                NavigationDestination(
                  icon: Icon(Icons.water_drop_rounded),
                  label: 'Pompa',
                ),

                NavigationDestination(
                  icon: Icon(Icons.history_rounded),
                  label: 'Riwayat',
                ),

                NavigationDestination(
                  icon: Icon(Icons.eco_rounded),
                  label: 'Tanaman',
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ==========================================
// FORM LOGIN ADMIN
// ==========================================

class _AdminLoginDialog extends StatefulWidget {
  const _AdminLoginDialog();

  @override
  State<_AdminLoginDialog> createState() =>
      _AdminLoginDialogState();
}

class _AdminLoginDialogState
    extends State<_AdminLoginDialog> {
  final emailController = TextEditingController();
  final passwordController = TextEditingController();

  final formKey = GlobalKey<FormState>();

  bool isLoading = false;
  bool obscurePassword = true;

  String? errorMessage;

  // ==========================================
  // PROSES LOGIN
  // ==========================================

  Future<void> login() async {
    if (isLoading) return;

    if (!formKey.currentState!.validate()) {
      return;
    }

    setState(() {
      isLoading = true;
      errorMessage = null;
    });

    try {
      await AuthService.loginAdmin(
        email: emailController.text.trim(),
        password: passwordController.text,
      );

      if (!mounted) return;

      Navigator.of(context).pop(true);
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;

      setState(() {
        errorMessage = e.code == 'not-admin'
            ? 'Akun ini tidak memiliki akses Admin.'
            : e.code == 'network-request-failed'
                ? 'Periksa koneksi internet.'
                : 'Login gagal. Periksa email dan password.';
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        errorMessage = 'Terjadi kesalahan saat login.';
      });
    } finally {
      if (mounted) {
        setState(() => isLoading = false);
      }
    }
  }

  @override
  void dispose() {
    emailController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !isLoading,
      child: AlertDialog(
        backgroundColor: Colors.white,

        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
        ),

        title: const Column(
          children: [
            CircleAvatar(
              radius: 30,
              backgroundColor: lavender,
              child: Icon(
                Icons.admin_panel_settings_rounded,
                color: deepPurple,
                size: 34,
              ),
            ),

            SizedBox(height: 14),

            Text(
              'Login Admin',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: darkPlum,
              ),
            ),
          ],
        ),

        content: SingleChildScrollView(
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Masuk sebagai operator AgriSense.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: softText,
                    fontSize: 13,
                  ),
                ),

                const SizedBox(height: 20),

                TextFormField(
                  controller: emailController,
                  enabled: !isLoading,
                  keyboardType:
                      TextInputType.emailAddress,
                  autocorrect: false,

                  decoration: InputDecoration(
                    labelText: 'Email Admin',
                    prefixIcon:
                        const Icon(Icons.email_outlined),
                    border: OutlineInputBorder(
                      borderRadius:
                          BorderRadius.circular(14),
                    ),
                  ),

                  validator: (value) {
                    if (value == null ||
                        value.trim().isEmpty) {
                      return 'Masukkan email';
                    }

                    if (!value.contains('@')) {
                      return 'Email tidak valid';
                    }

                    return null;
                  },
                ),

                const SizedBox(height: 14),

                TextFormField(
                  controller: passwordController,
                  enabled: !isLoading,
                  obscureText: obscurePassword,
                  autocorrect: false,
                  enableSuggestions: false,

                  decoration: InputDecoration(
                    labelText: 'Password',
                    prefixIcon:
                        const Icon(Icons.lock_outline),

                    suffixIcon: IconButton(
                      onPressed: () {
                        setState(() {
                          obscurePassword =
                              !obscurePassword;
                        });
                      },
                      icon: Icon(
                        obscurePassword
                            ? Icons.visibility_off
                            : Icons.visibility,
                      ),
                    ),

                    border: OutlineInputBorder(
                      borderRadius:
                          BorderRadius.circular(14),
                    ),
                  ),

                  validator: (value) {
                    if (value == null ||
                        value.isEmpty) {
                      return 'Masukkan password';
                    }

                    return null;
                  },
                ),

                if (errorMessage != null) ...[
                  const SizedBox(height: 12),

                  Text(
                    errorMessage!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.red,
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),

        actions: [
          TextButton(
            onPressed: isLoading
                ? null
                : () => Navigator.of(context).pop(false),
            child: const Text('Batal'),
          ),

          FilledButton(
            onPressed: isLoading ? null : login,
            child: isLoading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 2,
                    ),
                  )
                : const Text('Masuk'),
          ),
        ],
      ),
    );
  }
}
