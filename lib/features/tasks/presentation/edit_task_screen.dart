import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:dispatch_tracking/core/constants/app_constants.dart';
import 'package:dispatch_tracking/core/utils/task_input_rules.dart';
import 'package:dispatch_tracking/core/utils/vehicle_icons.dart';
import 'package:dispatch_tracking/core/utils/widgets.dart';
import 'package:dispatch_tracking/core/utils/responsive.dart';
import 'package:dispatch_tracking/features/tasks/domain/task_model.dart';
import 'package:dispatch_tracking/features/tasks/presentation/map_location_picker_screen.dart';
import 'package:dispatch_tracking/features/tasks/presentation/task_provider.dart';
import 'package:dispatch_tracking/features/vehicles/presentation/vehicle_plate_provider.dart';
import 'package:dispatch_tracking/app/theme/app_theme.dart';

/// Edit task screen (Admin only).
///
/// Only reachable while the task is still PENDING (the driver has not taken
/// it yet). The server enforces the same rule, so a task that was accepted a
/// moment ago is rejected with a clear message instead of being overwritten.
class EditTaskScreen extends StatefulWidget {
  final Task task;
  const EditTaskScreen({super.key, required this.task});

  @override
  State<EditTaskScreen> createState() => _EditTaskScreenState();
}

class _EditTaskScreenState extends State<EditTaskScreen> {
  final _formKey = GlobalKey<FormState>();
  late String _taskType;
  late String _vehicle;
  late String _itemSize;
  late final TextEditingController _itemName;
  String? _selectedPlate;
  late final TextEditingController _length;
  late final TextEditingController _width;
  late final TextEditingController _height;
  late final TextEditingController _pickup;
  late final TextEditingController _destination;
  late final TextEditingController _notes;
  late final Map<String, String> _initial;
  double? _pickupLat;
  double? _pickupLng;
  double? _destinationLat;
  double? _destinationLng;
  bool _updatingFromMap = false;

  static String _num(double? v) {
    if (v == null) return '';
    return v == v.roundToDouble() ? v.toInt().toString() : v.toString();
  }

  @override
  void initState() {
    super.initState();
    final t = widget.task;
    _taskType = t.taskType;
    _vehicle = t.vehicleRequired;
    _itemSize = t.itemSize;
    _itemName = TextEditingController(text: t.itemName ?? '');
    _length = TextEditingController(text: _num(t.itemLengthCm));
    _width = TextEditingController(text: _num(t.itemWidthCm));
    _height = TextEditingController(text: _num(t.itemHeightCm));
    _pickup = TextEditingController(text: t.pickupLocation);
    _destination = TextEditingController(text: t.destinationLocation);
    _notes = TextEditingController(text: t.notes ?? '');
    _pickupLat = t.pickupLat;
    _pickupLng = t.pickupLng;
    _destinationLat = t.destinationLat;
    _destinationLng = t.destinationLng;
    _initial = _snapshot();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadPlates();
    });
  }

  Future<void> _loadPlates() async {
    final provider = context.read<VehiclePlateProvider>();
    await provider.listenToPlates();
    if (!mounted) return;
    final current = TaskInputRules.normalizePlate(
      widget.task.licensePlate ?? '',
    );
    final exists = current.isNotEmpty &&
        provider.activePlates.any((p) => p.plateNumber == current);
    if (exists) {
      setState(() {
        _selectedPlate = current;
        _initial['plate'] = current;
      });
    }
  }

  @override
  void dispose() {
    _itemName.dispose();
    _length.dispose();
    _width.dispose();
    _height.dispose();
    _pickup.dispose();
    _destination.dispose();
    _notes.dispose();
    super.dispose();
  }

  Map<String, String> _snapshot() => {
    'type': _taskType,
    'vehicle': _vehicle,
    'size': _itemSize,
    'name': _itemName.text.trim(),
    'plate': TaskInputRules.normalizePlate(_selectedPlate ?? ''),
    'l': _length.text.trim(),
    'w': _width.text.trim(),
    'h': _height.text.trim(),
    'pickup': _pickup.text.trim(),
    'dest': _destination.text.trim(),
    'notes': _notes.text.trim(),
  };

  bool get _isDirty {
    final now = _snapshot();
    return _initial.keys.any((k) => _initial[k] != now[k]) ||
        _pickupLat != widget.task.pickupLat ||
        _pickupLng != widget.task.pickupLng ||
        _destinationLat != widget.task.destinationLat ||
        _destinationLng != widget.task.destinationLng;
  }

  Future<void> _pickMapLocation({required bool pickup}) async {
    final picked = await Navigator.of(context).push<PickedMapLocation>(
      MaterialPageRoute(
        builder: (_) => MapLocationPickerScreen(
          title: pickup ? 'Pilih Lokasi Pengambilan' : 'Pilih Lokasi Tujuan',
          initialAddress: pickup ? _pickup.text : _destination.text,
          initialLatitude: pickup ? _pickupLat : _destinationLat,
          initialLongitude: pickup ? _pickupLng : _destinationLng,
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _updatingFromMap = true;
      if (pickup) {
        _pickup.text = picked.address;
        _pickupLat = picked.latitude;
        _pickupLng = picked.longitude;
      } else {
        _destination.text = picked.address;
        _destinationLat = picked.latitude;
        _destinationLng = picked.longitude;
      }
      _updatingFromMap = false;
    });
  }

  Widget _addressField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    required String emptyMessage,
    required bool pickup,
    required double? lat,
    required double? lng,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextFormField(
          controller: controller,
          onChanged: (_) {
            if (_updatingFromMap) return;
            if (pickup && (_pickupLat != null || _pickupLng != null)) {
              setState(() {
                _pickupLat = null;
                _pickupLng = null;
              });
            } else if (!pickup &&
                (_destinationLat != null || _destinationLng != null)) {
              setState(() {
                _destinationLat = null;
                _destinationLng = null;
              });
            }
          },
          decoration: InputDecoration(
            labelText: label,
            helperText: 'Tulis manual atau pilih titik di peta',
            prefixIcon: Icon(icon),
          ),
          validator: (v) =>
              v == null || v.trim().isEmpty ? emptyMessage : null,
        ),
        if (lat != null && lng != null)
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 12),
            child: Text(
              'Titik peta: ${lat.toStringAsFixed(6)}, ${lng.toStringAsFixed(6)}',
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: () => _pickMapLocation(pickup: pickup),
            icon: const Icon(Icons.map_outlined, size: 18),
            label: const Text('Pilih di Peta'),
          ),
        ),
      ],
    );
  }

  bool get _hasAnyDimension => TaskInputRules.hasAnyDimension([
    _length.text,
    _width.text,
    _height.text,
  ]);

  String? _validateDimension(String? value) =>
      TaskInputRules.validateDimension(value, anyDimension: _hasAnyDimension);

  /// Keeps a stored value selectable even if it is not in the current list
  /// (old records), so the dropdown never asserts on an unknown value.
  List<String> _options(List<String> base, String current) =>
      base.contains(current) || current.isEmpty ? base : [...base, current];

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (!_isDirty) {
      Navigator.of(context).pop();
      return;
    }
    final provider = context.read<TaskProvider>();
    final ok = await provider.updateTaskDetails(
      taskId: widget.task.taskId,
      taskType: _taskType,
      itemName: _itemName.text.trim(),
      vehicleRequired: _vehicle,
      itemSize: _itemSize,
      pickupLocation: _pickup.text.trim(),
      destinationLocation: _destination.text.trim(),
      licensePlate: TaskInputRules.normalizePlate(_selectedPlate ?? ''),
      itemLengthCm: TaskInputRules.parseDimensionCm(_length.text),
      itemWidthCm: TaskInputRules.parseDimensionCm(_width.text),
      itemHeightCm: TaskInputRules.parseDimensionCm(_height.text),
      notes: _notes.text.trim(),
      pickupLat: _pickupLat,
      pickupLng: _pickupLng,
      destinationLat: _destinationLat,
      destinationLng: _destinationLng,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Perubahan tugas disimpan.'
              : provider.actionError ?? 'Gagal menyimpan perubahan tugas.',
        ),
        backgroundColor: ok ? AppTheme.successColor : AppTheme.errorColor,
      ),
    );
    if (ok) Navigator.of(context).pop(true);
  }

  Widget _section(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.only(bottom: 12, top: 4),
    child: Text(
      title,
      style: Theme.of(
        context,
      ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isDirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final leave = await showConfirmDialog(
          context,
          title: 'Buang perubahan?',
          message: 'Perubahan yang belum disimpan akan hilang.',
          confirmText: 'Buang',
          cancelText: 'Lanjut Mengedit',
          isDanger: true,
        );
        if (leave && context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Edit Tugas')),
        bottomNavigationBar: BottomActionBar(
          child: Consumer<TaskProvider>(
            builder: (context, taskProvider, _) {
              return ElevatedButton(
                onPressed: taskProvider.isActionLoading ? null : _save,
                child: taskProvider.isActionLoading
                    ? const SizedBox(
                        height: 22,
                        width: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      )
                    : const Text('Simpan Perubahan'),
              );
            },
          ),
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _section(context, 'Barang yang dikirim'),
                DropdownButtonFormField<String>(
                  value: _taskType.isEmpty ? null : _taskType,
                  decoration: const InputDecoration(
                    labelText: 'Jenis Tugas',
                    prefixIcon: Icon(Icons.category),
                  ),
                  items: _options(AppConstants.taskTypes, _taskType)
                      .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                      .toList(),
                  onChanged: (v) => setState(() => _taskType = v ?? _taskType),
                  validator: (v) => v == null ? 'Pilih jenis tugas.' : null,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _itemName,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Nama Barang',
                    prefixIcon: Icon(Icons.inventory_2_outlined),
                  ),
                  validator: TaskInputRules.validateItemName,
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  value: _vehicle.isEmpty ? null : _vehicle,
                  decoration: InputDecoration(
                    labelText: 'Kendaraan Dibutuhkan',
                    prefixIcon: Icon(vehicleIconFor(_vehicle)),
                  ),
                  items: _options(AppConstants.vehicleTypes, _vehicle)
                      .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                      .toList(),
                  onChanged: (v) => setState(() => _vehicle = v ?? _vehicle),
                  validator: (v) => v == null ? 'Pilih jenis kendaraan.' : null,
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  value: _itemSize.isEmpty ? null : _itemSize,
                  decoration: const InputDecoration(
                    labelText: 'Ukuran Barang',
                    prefixIcon: Icon(Icons.straighten),
                  ),
                  items: _options(AppConstants.itemSizes, _itemSize)
                      .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                      .toList(),
                  onChanged: (v) => setState(() => _itemSize = v ?? _itemSize),
                  validator: (v) => v == null ? 'Pilih ukuran barang.' : null,
                ),
                const SizedBox(height: 16),
                Text(
                  'Ukuran detail (boleh dikosongkan). Jika diisi, isi panjang, lebar, dan tinggi sekaligus.',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final entry in [
                      ('Panjang', _length),
                      ('Lebar', _width),
                      ('Tinggi', _height),
                    ]) ...[
                      Expanded(
                        child: TextFormField(
                          controller: entry.$2,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText: entry.$1,
                            suffixText: 'cm',
                          ),
                          validator: _validateDimension,
                        ),
                      ),
                      if (entry.$1 != 'Tinggi') const SizedBox(width: 8),
                    ],
                  ],
                ),
                const SizedBox(height: 16),
                Consumer<VehiclePlateProvider>(
                  builder: (context, plateProvider, _) {
                    if (plateProvider.isLoading &&
                        plateProvider.plates.isEmpty) {
                      return const LinearProgressIndicator();
                    }
                    final plates = plateProvider.activePlates;
                    final selected = plates.any(
                      (p) => p.plateNumber == _selectedPlate,
                    )
                        ? _selectedPlate
                        : null;
                    return DropdownButtonFormField<String>(
                      value: selected,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: 'Plat Nomor Kendaraan',
                        helperText: plates.isEmpty
                            ? 'Belum ada plat aktif. Tambahkan di Master Plat Nomor.'
                            : 'Pilih dari master plat nomor',
                        prefixIcon: const Icon(
                          Icons.confirmation_number_outlined,
                        ),
                      ),
                      items: plates
                          .map(
                            (p) => DropdownMenuItem(
                              value: p.plateNumber,
                              child: Text(
                                '${p.plateNumber} • ${p.vehicleType ?? '-'}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => setState(() => _selectedPlate = v),
                      validator: (v) => v == null ? 'Pilih plat nomor.' : null,
                    );
                  },
                ),
                const SizedBox(height: 16),
                _section(context, 'Lokasi'),
                _addressField(
                  controller: _pickup,
                  label: 'Alamat Ambil Barang',
                  icon: Icons.location_on,
                  emptyMessage: 'Lokasi pengambilan wajib diisi.',
                  pickup: true,
                  lat: _pickupLat,
                  lng: _pickupLng,
                ),
                const SizedBox(height: 8),
                _addressField(
                  controller: _destination,
                  label: 'Alamat Tujuan',
                  icon: Icons.flag,
                  emptyMessage: 'Lokasi tujuan wajib diisi.',
                  pickup: false,
                  lat: _destinationLat,
                  lng: _destinationLng,
                ),
                const SizedBox(height: 16),

                // Admin note for the driver. Shown only on the driver's task
                // detail; it is never used for navigation or geocoding.
                TextFormField(
                  controller: _notes,
                  maxLines: 3,
                  minLines: 2,
                  maxLength: 300,
                  textCapitalization: TextCapitalization.sentences,
                  keyboardType: TextInputType.multiline,
                  decoration: const InputDecoration(
                    labelText: 'Catatan untuk Driver (opsional)',
                    helperText:
                        'Contoh: hubungi PIC di alamat tujuan untuk detail pengantaran',
                    helperMaxLines: 2,
                    alignLabelWithHint: true,
                    prefixIcon: Icon(Icons.sticky_note_2_outlined),
                  ),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
