import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class PlantStorage {
  static final SharedPreferencesAsync _prefs = SharedPreferencesAsync();

  static const String _plantsKey = 'agrisense_plants';
  static const String _activeKey = 'agrisense_active_plant';
  static const String _nextIdKey = 'agrisense_next_plant_id';

  // Menyimpan seluruh profil tanaman
  static Future<void> save({
    required List<Map<String, dynamic>> plants,
    required int activePlantId,
    required int nextPlantId,
  }) async {
    await _prefs.setString(_plantsKey, jsonEncode(plants));

    await _prefs.setInt(_activeKey, activePlantId);

    await _prefs.setInt(_nextIdKey, nextPlantId);
  }

  // Membaca daftar tanaman yang tersimpan
  static Future<List<Map<String, dynamic>>> loadPlants() async {
    final saved = await _prefs.getString(_plantsKey);

    if (saved == null) {
      return [];
    }

    final decoded = jsonDecode(saved) as List<dynamic>;

    return decoded
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList();
  }

  // Membaca ID tanaman aktif
  static Future<int?> loadActivePlantId() {
    return _prefs.getInt(_activeKey);
  }

  // Membaca nomor ID berikutnya
  static Future<int?> loadNextPlantId() {
    return _prefs.getInt(_nextIdKey);
  }
}
