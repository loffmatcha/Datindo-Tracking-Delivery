import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:dispatch_tracking/app/theme/app_theme.dart';
import 'package:dispatch_tracking/core/constants/app_constants.dart';
import 'package:dispatch_tracking/core/utils/task_input_rules.dart';
import 'package:dispatch_tracking/core/utils/widgets.dart';
import 'package:dispatch_tracking/features/auth/presentation/auth_provider.dart';
import 'package:dispatch_tracking/features/vehicles/domain/vehicle_plate.dart';
import 'package:dispatch_tracking/features/vehicles/presentation/vehicle_plate_provider.dart';

/// Admin master data screen for vehicle license plates.
class VehiclePlateListScreen extends StatefulWidget {
  const VehiclePlateListScreen({super.key});

  @override
  State<VehiclePlateListScreen> createState() => _VehiclePlateListScreenState();
}

class _VehiclePlateListScreenState extends State<VehiclePlateListScreen> {
  final GlobalKey<AnimatedListState> _listKey = GlobalKey<AnimatedListState>();
  List<VehiclePlate> _items = [];
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<VehiclePlateProvider>().listenToPlates();
      }
    });
  }

  Future<void> _openForm([VehiclePlate? plate]) async {
    final plateController = TextEditingController(text: plate?.plateNumber ?? '');
    var vehicleType = plate?.vehicleType;
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: Text(plate == null ? 'Plat Nomor Baru' : 'Edit Plat Nomor'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: plateController,
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(
                        labelText: 'Plat Nomor *',
                        hintText: 'Contoh: B 1234 XYZ',
                        prefixIcon: Icon(Icons.confirmation_number_outlined),
                      ),
                    ),
                    const SizedBox(height: 16),
                    DropdownButtonFormField<String>(
                      value: vehicleType,
                      decoration: const InputDecoration(
                        labelText: 'Jenis Kendaraan *',
                        prefixIcon: Icon(Icons.local_shipping_outlined),
                      ),
                      items: AppConstants.vehicleTypes
                          .map(
                            (t) => DropdownMenuItem(value: t, child: Text(t)),
                          )
                          .toList(),
                      onChanged: (v) => setState(() => vehicleType = v),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('Batal'),
                ),
                ElevatedButton(
                  onPressed: () async {
                    final normalized =
                        TaskInputRules.normalizePlate(plateController.text);
                    if (TaskInputRules.validatePlate(normalized) != null) {
                      ScaffoldMessenger.of(dialogContext).showSnackBar(
                        const SnackBar(
                          content: Text('Plat nomor wajib diisi.'),
                        ),
                      );
                      return;
                    }
                    if (vehicleType == null || vehicleType!.trim().isEmpty) {
                      ScaffoldMessenger.of(dialogContext).showSnackBar(
                        const SnackBar(
                          content: Text('Jenis kendaraan wajib dipilih.'),
                        ),
                      );
                      return;
                    }
                    final provider = dialogContext.read<VehiclePlateProvider>();
                    final ok = plate == null
                        ? await provider.createPlate(
                            plateNumber: normalized,
                            vehicleType: vehicleType!,
                          )
                        : await provider.updatePlate(
                            id: plate.id,
                            plateNumber: normalized,
                            vehicleType: vehicleType!,
                          );
                    if (dialogContext.mounted) {
                      Navigator.of(dialogContext).pop(ok);
                    }
                  },
                  child: const Text('Simpan'),
                ),
              ],
            );
          },
        );
      },
    );
    plateController.dispose();
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            plate == null
                ? 'Plat nomor berhasil ditambahkan.'
                : 'Plat nomor berhasil diperbarui.',
          ),
          backgroundColor: AppTheme.successColor,
        ),
      );
    } else if (saved == false && mounted) {
      final error = context.read<VehiclePlateProvider>().error;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error ?? 'Gagal menyimpan plat nomor.'),
          backgroundColor: AppTheme.errorColor,
        ),
      );
    }
  }

  bool _sameList(List<VehiclePlate> a, List<VehiclePlate> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].plateNumber != b[i].plateNumber ||
          a[i].vehicleType != b[i].vehicleType ||
          a[i].isActive != b[i].isActive) {
        return false;
      }
    }
    return true;
  }

  void _syncItems(List<VehiclePlate> next) {
    if (!_initialized) {
      _items = List.of(next);
      _initialized = true;
      return;
    }
    if (_sameList(_items, next)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _applyDiff(next);
    });
  }

  void _applyDiff(List<VehiclePlate> next) {
    final nextById = {for (final p in next) p.id: p};
    final oldById = {for (final p in _items) p.id: p};
    final listState = _listKey.currentState;

    // Remove items that disappeared (animate out).
    for (var i = _items.length - 1; i >= 0; i--) {
      final plate = _items[i];
      if (!nextById.containsKey(plate.id)) {
        _items.removeAt(i);
        listState?.removeItem(
          i,
          (context, animation) => SizeTransition(
            sizeFactor: CurvedAnimation(parent: animation, curve: Curves.easeIn),
            child: FadeTransition(
              opacity: animation,
              child: _buildPlateCard(null, plate),
            ),
          ),
          duration: AppTheme.motionNormal,
        );
      }
    }

    // Update remaining items in place.
    for (var i = 0; i < _items.length; i++) {
      final fresh = nextById[_items[i].id];
      if (fresh != null) _items[i] = fresh;
    }

    // Insert new items (animate in).
    for (var i = 0; i < next.length; i++) {
      final plate = next[i];
      if (!oldById.containsKey(plate.id)) {
        final at = i.clamp(0, _items.length);
        _items.insert(at, plate);
        listState?.insertItem(at, duration: AppTheme.motionNormal);
      }
    }
    if (mounted) setState(() {});
  }

  Widget _buildPlateCard(VehiclePlateProvider? provider, VehiclePlate plate) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: () => _openForm(plate),
        leading: Icon(
          Icons.confirmation_number_outlined,
          color: plate.isActive ? AppTheme.primaryColor : AppTheme.textMuted,
        ),
        title: Text(
          plate.plateNumber,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(plate.vehicleType ?? '-'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Switch(
              value: plate.isActive,
              thumbColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.selected)
                    ? AppTheme.successColor
                    : AppTheme.textMuted,
              ),
              trackColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.selected)
                    ? AppTheme.successSoft
                    : AppTheme.outline,
              ),
              onChanged: provider == null
                  ? null
                  : (value) async {
                      final ok = await provider.setActive(plate.id, value);
                      if (!ok && mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              provider.error ??
                                  'Gagal memperbarui status plat nomor.',
                            ),
                            backgroundColor: AppTheme.errorColor,
                          ),
                        );
                      }
                    },
            ),
            IconButton(
              tooltip: 'Hapus plat nomor',
              icon: const Icon(Icons.delete_outline, color: AppTheme.errorColor),
              onPressed: provider == null
                  ? null
                  : () async {
                      final confirmed = await showConfirmDialog(
                        context,
                        title: 'Hapus Plat Nomor',
                        message:
                            'Yakin hapus plat ${plate.plateNumber}? Tugas lama yang memakai plat ini tidak terpengaruh.',
                        confirmText: 'Hapus',
                        isDanger: true,
                      );
                      if (!confirmed || !mounted) return;
                      final ok = await provider.deletePlate(plate.id);
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            ok
                                ? 'Plat nomor berhasil dihapus.'
                                : provider.error ??
                                      'Gagal menghapus plat nomor.',
                          ),
                          backgroundColor: ok
                              ? AppTheme.successColor
                              : AppTheme.errorColor,
                        ),
                      );
                    },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!context.watch<AuthProvider>().isAdmin) {
      return const Scaffold(
        body: ErrorStateWidget(
          message: 'Akses ditolak. Hanya Admin yang dapat mengelola plat nomor.',
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Master Plat Nomor')),
      body: Consumer<VehiclePlateProvider>(
        builder: (context, provider, _) {
          if (provider.isLoading && provider.plates.isEmpty) {
            return const LoadingWidget(message: 'Memuat plat nomor...');
          }
          if (provider.error != null && provider.plates.isEmpty) {
            return ErrorStateWidget(
              message: provider.error!,
              onRetry: () => provider.listenToPlates(),
            );
          }
          if (provider.plates.isEmpty) {
            return const EmptyStateWidget(
              icon: Icons.confirmation_number_outlined,
              title: 'Belum ada plat nomor',
              subtitle: 'Tekan tombol "Plat Baru" untuk menambah plat nomor',
            );
          }
          _syncItems(provider.plates);
          if (_items.isEmpty) {
            return const EmptyStateWidget(
              icon: Icons.confirmation_number_outlined,
              title: 'Belum ada plat nomor',
              subtitle: 'Tekan tombol "Plat Baru" untuk menambah plat nomor',
            );
          }
          return AnimatedList(
            key: _listKey,
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
            initialItemCount: _items.length,
            itemBuilder: (context, index, animation) {
              final plate = _items[index];
              return SizeTransition(
                sizeFactor: CurvedAnimation(
                  parent: animation,
                  curve: Curves.easeOut,
                ),
                child: FadeTransition(
                  opacity: animation,
                  child: _buildPlateCard(provider, plate),
                ),
              );
            },
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openForm(),
        icon: const Icon(Icons.add),
        label: const Text('Plat Baru'),
      ),
    );
  }
}
