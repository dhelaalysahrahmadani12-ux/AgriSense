
import 'package:firebase_auth/firebase_auth.dart';

// ==========================================
// AGRISENSE AUTHENTICATION SERVICE
// ADMIN DAN VIEWER
// ==========================================

class AuthService {
  static final FirebaseAuth _auth = FirebaseAuth.instance;

  // UID ADMIN AGRISENSE
  static const String adminUid =
      'JJm13HGIjMcquWk9Dc70Q2bRzCD3';

  // ==========================================
  // PENGGUNA AKTIF
  // ==========================================

  static User? get currentUser => _auth.currentUser;

  // ==========================================
  // PEMERIKSAAN ADMIN
  // ==========================================

  static bool get isAdmin {
    final user = _auth.currentUser;

    return user != null &&
        !user.isAnonymous &&
        user.uid == adminUid;
  }

  // ==========================================
  // PEMERIKSAAN VIEWER
  // ==========================================

  static bool get isViewer {
    return !isAdmin;
  }

  // ==========================================
  // NAMA PERAN PENGGUNA
  // ==========================================

  static String get role {
    return isAdmin ? 'ADMIN' : 'VIEWER';
  }

  // ==========================================
  // MONITORING PERUBAHAN AUTENTIKASI
  // ==========================================

  static Stream<User?> get authChanges {
    return _auth.authStateChanges();
  }

  // ==========================================
  // LOGIN ADMIN
  // ==========================================

  static Future<void> loginAdmin({
    required String email,
    required String password,
  }) async {
    final credential =
        await _auth.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );

    if (credential.user?.uid != adminUid) {
      await _auth.signOut();
      await _auth.signInAnonymously();

      throw FirebaseAuthException(
        code: 'not-admin',
        message: 'Akun ini tidak memiliki akses admin.',
      );
    }
  }

  // ==========================================
  // LOGIN VIEWER
  // ==========================================

  static Future<void> loginViewer() async {
    if (_auth.currentUser?.isAnonymous == true) {
      return;
    }

    await _auth.signOut();
    await _auth.signInAnonymously();
  }

  // ==========================================
  // LOGOUT ADMIN DAN KEMBALI KE VIEWER
  // ==========================================

  static Future<void> logoutAdmin() async {
    await loginViewer();
  }
}
