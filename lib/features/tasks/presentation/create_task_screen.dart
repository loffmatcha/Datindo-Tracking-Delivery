import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:dispatch_tracking/features/tasks/presentation/task_provider.dart';
import 'package:dispatch_tracking/features/tasks/presentation/map_location_picker_screen.dart';
import 'package:dispatch_tracking/features/drivers/presentation/driver_provider.dart';
import 'package:dispatch_tracking/features/vehicles/presentation/vehicle_plate_provider.dart';
import 'package:dispatch_tracking/core/constants/app_constants.dart';
import 'package:dispatch_tracking/core/utils/task_input_rules.dart';
import 'package:dispatch_tracking/core/utils/vehicle_icons.dart';
import 'package:dispatch_tracking/core/utils/widgets.dart';
import 'package:dispatch_tracking/core/utils/responsive.dart';
import 'package:dispatch_tracking/app/theme/app_theme.dart';

/// Create task screen (Admin only).
class CreateTaskScreen extends StatefulWidget {
  const CreateTaskScreen({super.key});

  @override
  State<CreateTaskScreen> createState() => _CreateTaskScreenState();
}

class _CreateTaskScreenState extends State<CreateTaskScreen> {
  final _formKey = GlobalKey<FormState>();
  String? _selectedTaskType;
  String? _selectedVehicleRequired;
  String? _selectedItemSize;
  String? _selectedDriverId;
  String? _selectedPlate;
  double? _pickupLat;
  double? _pickupLng;
  double? _destinationLat;
  double? _destinationLng;
  final _itemNameController = TextEditingController();
  final _lengthController = TextEditingController();
  final _widthController = TextEditingController();
  final _heightController = TextEditingController();
  final _pickupController = TextEditingController();
  final _destinationController = TextEditingController();
  final _notesController = TextEditingController();

  @override
  void initState() {
    super.initState();
    // Ensure drivers and master plates are loaded after the first frame so
    // providers do not notify during this widget's build phase.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<DriverProvider>().loadDrivers();
      context.read<VehiclePlateProvider>().listenToPlates();
    });
  }

  @override
  void dispose() {
    _itemNameController.dispose();
    _lengthController.dispose();
    _widthController.dispose();
    _heightController.dispose();
    _pickupController.dispose();
    _destinationController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  bool get _hasAnyDimension => TaskInputRules.hasAnyDimension([
    _lengthController.text,
    _widthController.text,
    _heightController.text,
  ]);

  String? _validateDimension(String? value) =>
      TaskInputRules.validateDimension(value, anyDimension: _hasAnyDimension);

  Future<void> _handleCreate() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedDriverId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pilih driver terlebih dahulu.')),
      );
      return;
    }
    if (_selectedPlate == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pilih plat nomor kendaraan.')),
      );
      return;
    }

    final taskProvider = context.read<TaskProvider>();

    final created = await taskProvider.createTask(
      taskType: _selectedTaskType!,
      itemName: _itemNameController.text.trim(),
      vehicleRequired: _selectedVehicleRequired!,
      itemSize: _selectedItemSize!,
      pickupLocation: _pickupController.text.trim(),
      destinationLocation: _destinationController.text.trim(),
      licensePlate: TaskInputRules.normalizePlate(_selectedPlate!),
      assignedDriverId: _selectedDriverId,
      itemLengthCm: TaskInputRules.parseDimensionCm(_lengthController.text),
      itemWidthCm: TaskInputRules.parseDimensionCm(_widthController.text),
      itemHeightCm: TaskInputRules.parseDimensionCm(_heightController.text),
      notes: _notesController.text.trim(),
      pickupLat: _pickupLat,
      pickupLng: _pickupLng,
      destinationLat: _destinationLat,
      destinationLng: _destinationLng,
    );

    if (mounted) {
      if (created != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Tugas berhasil dibuat.'),
            backgroundColor: AppTheme.successColor,
          ),
        );
        Navigator.of(context).pop();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(taskProvider.actionError ?? 'Gagal membuat tugas.'),
            backgroundColor: AppTheme.errorColor,
          ),
        );
      }
    }
  }

  bool get _isDirty =>
      _itemNameController.text.isNotEmpty ||
      _pickupController.text.isNotEmpty ||
      _destinationController.text.isNotEmpty ||
      _notesController.text.isNotEmpty ||
      _selectedPlate != null ||
      _selectedDriverId != null ||
      _pickupLat != null ||
      _destinationLat != null;

  Future<void> _pickMapLocation({required bool pickup}) async {
    final picked = await Navigator.of(context).push<PickedMapLocation>(
      MaterialPageRoute(
        builder: (_) => MapLocationPickerScreen(
          title: pickup ? 'Pilih Lokasi Pengambilan' : 'Pilih Lokasi Tujuan',
          initialAddress: pickup
              ? _pickupController.text
              : _destinationController.text,
          initialLatitude: pickup ? _pickupLat : _destinationLat,
          initialLongitude: pickup ? _pickupLng : _destinationLng,
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (pickup) {
        _pickupController.text = picked.address;
        _pickupLat = picked.latitude;
        _pickupLng = picked.longitude;
      } else {
        _destinationController.text = picked.address;
        _destinationLat = picked.latitude;
        _destinationLng = picked.longitude;
      }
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

  Widget _section(BuildContext context, String number, String title) => Padding(
        padding: const EdgeInsets.only(bottom: 12, top: 4),
        child: Text(
          '$number  $title',
          style: Theme.of(context)
              .textTheme
              .titleMedium
              ?.copyWith(fontWeight: FontWeight.bold),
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
          title: 'Keluar dari form?',
          message: 'Isian yang sudah diketik akan hilang.',
          confirmText: 'Keluar',
          cancelText: 'Lanjut Mengisi',
          isDanger: true,
        );
        if (leave && context.mounted) Navigator.of(context).pop();
      },
      child: _buildScaffold(context),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Buat Tugas Baru')),
      bottomNavigationBar: BottomActionBar(
        child: Consumer<TaskProvider>(
          builder: (context, taskProvider, _) {
            return ElevatedButton(
              onPressed: taskProvider.isActionLoading ? null : _handleCreate,
              child: taskProvider.isActionLoading
                  ? const SizedBox(
                      height: 22,
                      width: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  : const Text('Buat Tugas'),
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
              _section(context, '1.', 'Barang yang dikirim'),
              // Task type
              DropdownButtonFormField<String>(
                value: _selectedTaskType,
                decoration: const InputDecoration(
                  labelText: 'Jenis Tugas',
                  prefixIcon: Icon(Icons.category),
                ),
                items: AppConstants.taskTypes
                    .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                    .toList(),
                onChanged: (v) => setState(() => _selectedTaskType = v),
                validator: (v) => v == null ? 'Pilih jenis tugas.' : null,
              ),
              const SizedBox(height: 16),

              // Item name
              TextFormField(
                controller: _itemNameController,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Nama Barang',
                  prefixIcon: Icon(Icons.inventory_2_outlined),
                ),
                validator: TaskInputRules.validateItemName,
              ),
              const SizedBox(height: 16),

              // Vehicle required
              DropdownButtonFormField<String>(
                value: _selectedVehicleRequired,
                decoration: InputDecoration(
                  labelText: 'Kendaraan Dibutuhkan',
                  prefixIcon: Icon(vehicleIconFor(_selectedVehicleRequired)),
                ),
                items: AppConstants.vehicleTypes
                    .map(
                      (t) => DropdownMenuItem(value: t, child: Text(t)),
                    )
                    .toList(),
                onChanged: (v) => setState(() => _selectedVehicleRequired = v),
                validator: (v) => v == null ? 'Pilih jenis kendaraan.' : null,
              ),
              const SizedBox(height: 16),

              // Item size
              DropdownButtonFormField<String>(
                value: _selectedItemSize,
                decoration: const InputDecoration(
                  labelText: 'Ukuran Barang',
                  prefixIcon: Icon(Icons.straighten),
                ),
                items: AppConstants.itemSizes
                    .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                    .toList(),
                onChanged: (v) => setState(() => _selectedItemSize = v),
                validator: (v) => v == null ? 'Pilih ukuran barang.' : null,
              ),
              const SizedBox(height: 16),

              // Optional item dimensions
              Text(
                'Ukuran detail (boleh dikosongkan). Jika diisi, isi panjang, lebar, dan tinggi sekaligus.',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _lengthController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Panjang',
                        suffixText: 'cm',
                      ),
                      validator: _validateDimension,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      controller: _widthController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Lebar',
                        suffixText: 'cm',
                      ),
                      validator: _validateDimension,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      controller: _heightController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Tinggi',
                        suffixText: 'cm',
                      ),
                      validator: _validateDimension,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Task-level license plate (master dropdown)
              Consumer<VehiclePlateProvider>(
                builder: (context, plateProvider, _) {
                  if (plateProvider.isLoading && plateProvider.plates.isEmpty) {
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

              _section(context, '2.', 'Lokasi'),
              // Pickup location
              _addressField(
                controller: _pickupController,
                label: 'Alamat Ambil Barang',
                icon: Icons.location_on,
                emptyMessage: 'Lokasi pengambilan wajib diisi.',
                pickup: true,
                lat: _pickupLat,
                lng: _pickupLng,
              ),
              const SizedBox(height: 8),

              // Destination
              _addressField(
                controller: _destinationController,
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
                controller: _notesController,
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

              _section(context, '3.', 'Siapa yang mengerjakan'),
              // Driver selection
              Consumer<DriverProvider>(
                builder: (context, driverProvider, _) {
                  if (driverProvider.isLoading) {
                    return const LinearProgressIndicator();
                  }

                  return DropdownButtonFormField<String>(
                    value: _selectedDriverId,
                    decoration: const InputDecoration(
                      labelText: 'Pilih Driver',
                      prefixIcon: Icon(Icons.person),
                    ),
                    items: driverProvider.drivers.map((d) {
                      return DropdownMenuItem(
                        value: d.id,
                        child: Text(
                          '${d.name ?? 'Driver'} • ${d.vehicleType} • ${d.isOnline ? 'siap' : 'tidak siap'}',
                        ),
                      );
                    }).toList(),
                    onChanged: (v) => setState(() => _selectedDriverId = v),
                    validator: (v) => v == null ? 'Pilih driver.' : null,
                  );
                },
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}
