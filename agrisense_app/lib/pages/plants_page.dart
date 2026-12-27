
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_colors.dart';
import '../models/active_plant.dart';
import '../services/auth_service.dart';

// ==========================================
// MODEL TANAMAN AGRISENSE
// ==========================================

class PlantProfile {
  final int id;
  String name;
  String type;

  PlantProfile({
    required this.id,
    required this.name,
    required this.type,
  });

  Map<String, dynamic> toJson() {
    return {'id': id, 'name': name, 'type': type};
  }

  factory PlantProfile.fromJson(Map<String, dynamic> data) {
    return PlantProfile(
      id: (data['id'] as num).toInt(),
      name: data['name'].toString(),
      type: data['type'].toString(),
    );
  }
}

// ==========================================
// HALAMAN TANAMAN PREMIUM
// BLOSSOM & LILAC THEME
// ==========================================

class PlantsPage extends StatefulWidget {
  const PlantsPage({super.key});

  @override
  State<PlantsPage> createState() => _PlantsPageState();
}

class _PlantsPageState extends State<PlantsPage> {
  final SharedPreferencesAsync prefs = SharedPreferencesAsync();

  final DatabaseReference activeRef = FirebaseDatabase.instance.ref(
    'agrisense/active_plant',
  );

  static const plantsKey = 'agrisense_plants';
  static const activeKey = 'agrisense_active_id';
  static const nextIdKey = 'agrisense_next_id';

  List<PlantProfile> plants = [
    PlantProfile(
      id: 1,
      name: 'Tanaman Utama',
      type: 'Belum ditentukan',
    ),
  ];

  int activePlantId = 1;
  int nextPlantId = 2;

  bool isLoading = true;
  bool busy = false;

  // ==========================================
  // HAK AKSES ADMIN DAN VIEWER
  // ==========================================

  bool get _isAdmin => AuthService.isAdmin;

  PlantProfile? get activePlant {
    for (final plant in plants) {
      if (plant.id == activePlantId) {
        return plant;
      }
    }

    return null;
  }

  @override
  void initState() {
    super.initState();
    loadPlants();
  }

  // ==========================================
  // PENYIMPANAN LOKAL
  // ==========================================

  Future<void> loadPlants() async {
    try {
      final saved = await prefs.getString(plantsKey);

      final storedId = await prefs.getInt(activeKey);

      final storedNext = await prefs.getInt(nextIdKey);

      var loaded = <PlantProfile>[
        PlantProfile(
          id: 1,
          name: 'Tanaman Utama',
          type: 'Belum ditentukan',
        ),
      ];

      if (saved != null) {
        final decoded = jsonDecode(saved) as List<dynamic>;

        final parsed = decoded.map((item) {
          return PlantProfile.fromJson(
            Map<String, dynamic>.from(item as Map),
          );
        }).toList();

        if (parsed.isNotEmpty) {
          loaded = parsed;
        }
      }

      if (!mounted) return;

      int maxId = 0;

      for (final plant in loaded) {
        if (plant.id > maxId) {
          maxId = plant.id;
        }
      }

      final exists = loaded.any(
        (plant) => plant.id == storedId,
      );

      setState(() {
        plants = loaded;

        activePlantId = exists ? storedId! : loaded.first.id;

        nextPlantId = storedNext != null && storedNext > maxId
            ? storedNext
            : maxId + 1;

        isLoading = false;
      });

      activePlantName.value =
          activePlant?.name ?? 'Tanaman Utama';
    } catch (e) {
      if (!mounted) return;

      setState(() => isLoading = false);

      message('Gagal membaca tanaman: $e');
    }
  }

  Future<void> savePlants() async {
    if (!_isAdmin) {
      throw Exception(
        'Penyimpanan tanaman hanya tersedia untuk Admin.',
      );
    }

    await prefs.setString(
      plantsKey,
      jsonEncode(
        plants.map((plant) => plant.toJson()).toList(),
      ),
    );

    await prefs.setInt(activeKey, activePlantId);

    await prefs.setInt(nextIdKey, nextPlantId);
  }

  void message(String text) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> runBusy(
    Future<void> Function() operation,
  ) async {
    if (busy) return;

    // Hanya Admin yang dapat menjalankan operasi tanaman.
    if (!_isAdmin) {
      message(
        'Pengelolaan tanaman hanya tersedia untuk Admin.',
      );
      return;
    }

    setState(() => busy = true);

    try {
      await operation();
    } catch (e) {
      message('Operasi gagal: $e');
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  // ==========================================
  // FIREBASE TANAMAN AKTIF
  // ==========================================

  Future<void> writeActivePlant({
    required PlantProfile plant,
    required bool ready,
  }) async {
    if (FirebaseAuth.instance.currentUser == null) {
      throw Exception('Firebase belum login.');
    }

    // Viewer tidak dapat mengubah tanaman aktif Firebase.
    if (!_isAdmin) {
      throw Exception(
        'Hanya Admin yang dapat mengubah tanaman aktif.',
      );
    }

    await activeRef.set({
      'plant_id': plant.id,
      'plant_name': plant.name,
      'ready': ready,
      'device_id': 'agrisense_01',
      'confirmed_at_ms': ready ? {'.sv': 'timestamp'} : null,
    });
  }

  // ==========================================
  // KIRIM PROFIL AKTIF PERTAMA KALI
  // ==========================================

  Future<void> prepareCurrentPlant() async {
    if (!_isAdmin) return;

    final plant = activePlant;

    if (plant == null) return;

    await runBusy(() async {
      await writeActivePlant(
        plant: plant,
        ready: false,
      );

      message(
        'Profil dikirim. Pasang alat lalu '
        'konfirmasi pemasangan.',
      );
    });
  }

  // ==========================================
  // PILIH TANAMAN AKTIF BARU
  // ==========================================

  Future<void> selectActivePlant(PlantProfile plant) async {
    if (!_isAdmin) return;

    if (plant.id == activePlantId || busy) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Pindah Tanaman?'),

        content: Text(
          'Pastikan pompa benar-benar mati.\n\n'
          'Pilih "${plant.name}", kemudian '
          'pindahkan sensor tanah dan jalur air '
          'ke tanaman tersebut.\n\n'
          'Pencatatan untuk tanaman baru '
          'akan ditunda sampai pemasangan '
          'dikonfirmasi.',
        ),

        actions: [
          TextButton(
            onPressed: () =>
                Navigator.pop(dialogContext, false),
            child: const Text('Batal'),
          ),

          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, true),
            child: const Text('Lanjut'),
          ),
        ],
      ),
    );

    if (!mounted || confirmed != true) return;

    await runBusy(() async {
      // Nonaktifkan kesiapan di Firebase
      // sebelum mengganti profil lokal.

      await writeActivePlant(
        plant: plant,
        ready: false,
      );

      if (!mounted) return;

      setState(() {
        activePlantId = plant.id;
      });

      activePlantName.value = plant.name;

      await savePlants();

      message(
        '${plant.name} dipilih. '
        'Konfirmasi setelah alat dipasang.',
      );
    });
  }

  // ==========================================
  // KONFIRMASI PEMASANGAN
  // ==========================================

  Future<void> confirmInstallation() async {
    if (!_isAdmin) return;

    final plant = activePlant;

    if (plant == null || busy) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Konfirmasi Pemasangan'),

        content: Text(
          'Apakah sensor tanah dan jalur '
          'air sudah benar-benar dipasang '
          'pada "${plant.name}"?\n\n'
          'Pastikan pompa tetap mati '
          'selama pemindahan.',
        ),

        actions: [
          TextButton(
            onPressed: () =>
                Navigator.pop(dialogContext, false),
            child: const Text('Belum'),
          ),

          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, true),
            child: const Text('Sudah Dipasang'),
          ),
        ],
      ),
    );

    if (!mounted || confirmed != true) return;

    await runBusy(() async {
      // Periksa kembali identitas pada Firebase.

      final remote = await activeRef.get();

      if (remote.value is! Map) {
        throw Exception(
          'Profil tanaman belum dikirim ke Firebase.',
        );
      }

      final data = Map<Object?, Object?>.from(
        remote.value as Map,
      );

      if (data['plant_id'] != plant.id) {
        throw Exception(
          'Tanaman Firebase berbeda. '
          'Sinkronkan ulang terlebih dahulu.',
        );
      }

      await writeActivePlant(
        plant: plant,
        ready: true,
      );

      message(
        'Pemasangan ${plant.name} '
        'berhasil dikonfirmasi.',
      );
    });
  }

  // ==========================================
  // TAMBAH / EDIT TANAMAN
  // ==========================================

  Future<void> showPlantForm({
    PlantProfile? plant,
  }) async {
    if (!_isAdmin) return;

    if (busy) return;

    final editing = plant != null;

    final nameController = TextEditingController(
      text: plant?.name ?? '',
    );

    final typeController = TextEditingController(
      text: plant?.type == 'Belum ditentukan'
          ? ''
          : plant?.type ?? '',
    );

    final formKey = GlobalKey<FormState>();

    final result =
        await showDialog<({String name, String type})>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          editing ? 'Edit Tanaman' : 'Tambah Tanaman',
          style: const TextStyle(
            color: darkGreen,
            fontWeight: FontWeight.bold,
          ),
        ),

        content: Form(
          key: formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: nameController,
                  maxLength: 40,
                  decoration: const InputDecoration(
                    labelText: 'Nama Tanaman',
                    hintText: 'Cabai Pot 1',
                    prefixIcon: Icon(Icons.eco_rounded),
                    border: OutlineInputBorder(),
                  ),

                  validator: (value) {
                    if (value == null ||
                        value.trim().isEmpty) {
                      return 'Nama wajib diisi';
                    }

                    return null;
                  },
                ),

                const SizedBox(height: 12),

                TextFormField(
                  controller: typeController,
                  maxLength: 40,
                  decoration: const InputDecoration(
                    labelText: 'Jenis Tanaman',
                    hintText: 'Cabai',
                    prefixIcon: Icon(
                      Icons.local_florist_outlined,
                    ),
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
        ),

        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Batal'),
          ),

          FilledButton(
            onPressed: () {
              if (!formKey.currentState!.validate()) {
                return;
              }

              Navigator.pop(dialogContext, (
                name: nameController.text.trim(),

                type: typeController.text.trim().isEmpty
                    ? 'Belum ditentukan'
                    : typeController.text.trim(),
              ));
            },

            child: Text(editing ? 'Simpan' : 'Tambah'),
          ),
        ],
      ),
    );

    if (!mounted || result == null) return;

    await runBusy(() async {
      if (editing) {
        // Jika nama tanaman aktif berubah,
        // sinkronkan dan minta konfirmasi ulang.

        if (plant.id == activePlantId) {
          final updated = PlantProfile(
            id: plant.id,
            name: result.name,
            type: result.type,
          );

          await writeActivePlant(
            plant: updated,
            ready: false,
          );
        }

        if (!mounted) return;

        setState(() {
          plant.name = result.name;
          plant.type = result.type;
        });

        if (plant.id == activePlantId) {
          activePlantName.value = plant.name;
        }
      } else {
        if (!mounted) return;

        setState(() {
          plants.add(
            PlantProfile(
              id: nextPlantId++,
              name: result.name,
              type: result.type,
            ),
          );
        });
      }

      await savePlants();

      message('Profil tanaman berhasil disimpan.');
    });
  }

  // ==========================================
  // HAPUS TANAMAN
  // ==========================================

  Future<void> deletePlant(PlantProfile plant) async {
    if (!_isAdmin) return;

    if (plant.id == activePlantId) {
      message(
        'Tanaman aktif tidak dapat dihapus. '
        'Pilih tanaman lain dahulu.',
      );

      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Hapus Tanaman?'),

        content: Text(
          'Hapus profil "${plant.name}" '
          'dari aplikasi?',
        ),

        actions: [
          TextButton(
            onPressed: () =>
                Navigator.pop(dialogContext, false),
            child: const Text('Batal'),
          ),

          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );

    if (!mounted || confirmed != true) return;

    await runBusy(() async {
      setState(() {
        plants.removeWhere(
          (item) => item.id == plant.id,
        );
      });

      await savePlants();

      message('Tanaman berhasil dihapus.');
    });
  }

  // ==========================================
  // KARTU DAFTAR TANAMAN
  // BLOSSOM & LILAC
  // ==========================================

  Widget buildPlantCard(PlantProfile plant) {
    final selected = plant.id == activePlantId;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),

      padding: const EdgeInsets.all(17),

      decoration: BoxDecoration(
        color: Colors.white,

        borderRadius: BorderRadius.circular(20),

        border: Border.all(
          color: selected
              ? const Color(0xFFD3BCEB)
              : softBorder,
        ),
      ),

      child: Column(
        children: [
          Row(
            children: [
              const CircleAvatar(
                radius: 26,
                backgroundColor: lightGreen,
                child: Icon(
                  Icons.eco_rounded,
                  color: primary,
                ),
              ),

              const SizedBox(width: 13),

              Expanded(
                child: Column(
                  crossAxisAlignment:
                      CrossAxisAlignment.start,
                  children: [
                    Text(
                      plant.name,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: darkGreen,
                      ),
                    ),

                    const SizedBox(height: 4),

                    Text(
                      plant.type,
                      style: const TextStyle(
                        fontSize: 12,
                        color: softText,
                      ),
                    ),
                  ],
                ),
              ),

              if (selected)
                const Chip(
                  label: Text('Dipilih'),
                  backgroundColor: lightGreen,
                  side: BorderSide.none,
                ),
            ],
          ),

          const SizedBox(height: 12),

          const Divider(height: 1),

          Row(
            children: [
              Expanded(
                child: selected
                    ? const Text(
                        'Tanaman aktif',
                        style: TextStyle(
                          color: primary,
                          fontWeight: FontWeight.bold,
                        ),
                      )
                    : TextButton.icon(
                        // Hanya Admin dapat memilih tanaman.
                        onPressed: busy || !_isAdmin
                            ? null
                            : () => selectActivePlant(plant),

                        icon: const Icon(
                          Icons.check_circle_outline,
                          size: 17,
                        ),

                        label: const Text('Jadikan Aktif'),
                      ),
              ),

              IconButton(
                tooltip: 'Edit',

                // Hanya Admin dapat mengedit tanaman.
                onPressed: busy || !_isAdmin
                    ? null
                    : () => showPlantForm(plant: plant),

                icon: const Icon(
                  Icons.edit_outlined,
                  color: primary,
                ),
              ),

              IconButton(
                tooltip: 'Hapus',

                // Hanya Admin dapat menghapus tanaman.
                onPressed: selected || busy || !_isAdmin
                    ? null
                    : () => deletePlant(plant),

                icon: const Icon(
                  Icons.delete_outline_rounded,
                  color: Colors.redAccent,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ==========================================
  // STATUS FIREBASE TANAMAN AKTIF
  // ==========================================

  Widget buildFirebaseStatus() {
    return StreamBuilder<DatabaseEvent>(
      stream: activeRef.onValue,

      builder: (context, snapshot) {
        Map<Object?, Object?> remote = {};

        if (snapshot.data?.snapshot.value is Map) {
          remote = Map<Object?, Object?>.from(
            snapshot.data!.snapshot.value as Map,
          );
        }

        final synced = remote['plant_id'] == activePlantId;

        final ready = synced && remote['ready'] == true;

        final status = snapshot.hasError
            ? 'Gagal membaca status Firebase'
            : !synced
            ? 'Profil belum disinkronkan'
            : ready
            ? 'Alat dikonfirmasi terpasang'
            : 'Menunggu konfirmasi pemasangan';

        return Container(
          padding: const EdgeInsets.all(20),

          decoration: BoxDecoration(
            color: lightGreen,
            borderRadius: BorderRadius.circular(20),
          ),

          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,

            children: [
              const Row(
                children: [
                  Icon(
                    Icons.memory_rounded,
                    color: primary,
                  ),

                  SizedBox(width: 10),

                  Expanded(
                    child: Text(
                      'Status Perangkat AgriSense 01',
                      style: TextStyle(
                        color: darkGreen,
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 12),

              Text(
                status,
                style: const TextStyle(
                  color: darkGreen,
                  fontSize: 13,
                ),
              ),

              const SizedBox(height: 14),

              SizedBox(
                width: double.infinity,

                child: FilledButton.icon(
                  // Sinkronisasi dan konfirmasi
                  // hanya tersedia untuk Admin.

                  onPressed:
                      !_isAdmin ||
                          busy ||
                          snapshot.hasError ||
                          snapshot.connectionState ==
                              ConnectionState.waiting
                      ? null
                      : !synced
                      ? prepareCurrentPlant
                      : ready
                      ? null
                      : confirmInstallation,

                  icon: Icon(
                    !synced
                        ? Icons.cloud_upload_outlined
                        : Icons.check_circle_outline,
                  ),

                  label: Text(
                    !synced
                        ? 'Sinkronkan Tanaman Aktif'
                        : ready
                        ? 'Pemasangan Terkonfirmasi'
                        : 'Konfirmasi Alat Sudah Dipasang',
                  ),
                ),
              ),

              const SizedBox(height: 8),

              const Text(
                'Konfirmasi tidak menyalakan pompa. '
                'Ini hanya menandai tanaman yang '
                'sedang dipasangi sensor.',
                style: TextStyle(
                  color: softText,
                  fontSize: 11,
                  height: 1.5,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // ==========================================
  // TAMPILAN HALAMAN TANAMAN
  // ==========================================

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: AuthService.authChanges,
      initialData: AuthService.currentUser,

      builder: (context, authSnapshot) {
        if (isLoading) {
          return const Center(
            child: CircularProgressIndicator(
              color: primary,
            ),
          );
        }

        return ListView(
          padding: const EdgeInsets.all(20),

          children: [
            const SizedBox(height: 12),

            // ======================================
            // HEADER HALAMAN
            // ======================================

            const Text(
              'MANAJEMEN TANAMAN',
              style: TextStyle(
                color: primary,
                fontSize: 11,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.3,
              ),
            ),

            const SizedBox(height: 6),

            const Text(
              'Tanaman Saya',
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.bold,
                color: darkGreen,
              ),
            ),

            const SizedBox(height: 7),

            const Text(
              'Satu perangkat untuk memantau '
              'beberapa tanaman secara bergantian.',
              style: TextStyle(
                color: softText,
                fontSize: 13,
                height: 1.5,
              ),
            ),

            const SizedBox(height: 24),

            // ======================================
            // KARTU TANAMAN AKTIF
            // BLOSSOM & LILAC GRADIENT
            // ======================================

            Container(
              padding: const EdgeInsets.all(22),

              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [lilac, blossom],
                ),

                borderRadius: BorderRadius.circular(24),
              ),

              child: Column(
                crossAxisAlignment:
                    CrossAxisAlignment.start,

                children: [
                  const Text(
                    'TANAMAN AKTIF',
                    style: TextStyle(
                      color: softText,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),

                  const SizedBox(height: 18),

                  Row(
                    children: [
                      const Icon(
                        Icons.local_florist_rounded,
                        size: 42,
                        color: darkPlum,
                      ),

                      const SizedBox(width: 16),

                      Expanded(
                        child: Column(
                          crossAxisAlignment:
                              CrossAxisAlignment.start,

                          children: [
                            Text(
                              activePlant?.name ?? '-',
                              style: const TextStyle(
                                color: darkPlum,
                                fontSize: 21,
                                fontWeight: FontWeight.bold,
                              ),
                            ),

                            const SizedBox(height: 5),

                            Text(
                              activePlant?.type ?? '-',
                              style: const TextStyle(
                                color: softText,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 18),

                  const Divider(color: softBorder),

                  const Row(
                    children: [
                      Icon(
                        Icons.memory_rounded,
                        color: softText,
                        size: 19,
                      ),

                      SizedBox(width: 9),

                      Text(
                        'Perangkat AgriSense 01',
                        style: TextStyle(
                          color: softText,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            const SizedBox(height: 22),

            // ======================================
            // STATUS PERANGKAT FIREBASE
            // ======================================

            buildFirebaseStatus(),

            const SizedBox(height: 27),

            // ======================================
            // DAFTAR TANAMAN
            // ======================================

            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Daftar Tanaman',
                    style: TextStyle(
                      color: darkGreen,
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),

                Text(
                  '${plants.length} tanaman',
                  style: const TextStyle(
                    color: softText,
                    fontSize: 12,
                  ),
                ),
              ],
            ),

            const SizedBox(height: 14),

            ...plants.map(buildPlantCard),

            const SizedBox(height: 10),

            // ======================================
            // TOMBOL TAMBAH TANAMAN
            // ======================================

            SizedBox(
              width: double.infinity,
              height: 54,

              child: FilledButton.icon(
                // Viewer tidak dapat menambah tanaman.
                onPressed: busy || !_isAdmin
                    ? null
                    : () => showPlantForm(),

                icon: const Icon(Icons.add_rounded),

                label: const Text('Tambah Tanaman'),
              ),
            ),

            const SizedBox(height: 24),

            // ======================================
            // INFORMASI KEAMANAN PEMINDAHAN SENSOR
            // ======================================

            Container(
              padding: const EdgeInsets.all(18),

              decoration: BoxDecoration(
                color: lightGreen,
                borderRadius: BorderRadius.circular(18),
              ),

              child: const Row(
                crossAxisAlignment:
                    CrossAxisAlignment.start,

                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    color: primary,
                  ),

                  SizedBox(width: 12),

                  Expanded(
                    child: Text(
                      'Matikan pompa sebelum memindahkan '
                      'sensor dan selang. Pilih tanaman '
                      'baru, lalu konfirmasi hanya setelah '
                      'alat terpasang dengan benar.',
                      style: TextStyle(
                        color: darkGreen,
                        fontSize: 12,
                        height: 1.6,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 25),
          ],
        );
      },
    );
  }
}
