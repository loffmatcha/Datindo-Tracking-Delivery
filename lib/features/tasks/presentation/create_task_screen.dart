import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:dispatch_tracking/features/tasks/presentation/task_provider.dart';
import 'package:dispatch_tracking/features/drivers/presentation/driver_provider.dart';
import 'package:dispatch_tracking/core/constants/app_constants.dart';
import 'package:dispatch_tracking/core/utils/task_input_rules.dart';
import 'package:dispatch_tracking/core/utils/vehicle_icons.dart';
import 'package:dispatch_tracking/core/utils/widgets.dart';
import 'package:dispatch_tracking/core/utils/responsive.dart';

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
  final _itemNameController = TextEditingController();
  final _licensePlateController = TextEditingController();
  final _lengthController = TextEditingController();
  final _widthController = TextEditingController();
  final _heightController = TextEditingController();
  final _pickupController = TextEditingController();
  final _destinationController = TextEditingController();
  final _notesController = TextEditingController();

  @override
  void initState() {
    super.initState();
    // Ensure drivers are loaded
    context.read<DriverProvider>().loadDrivers();
  }

  @override
  void dispose() {
    _itemNameController.dispose();
    _licensePlateController.dispose();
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

    final taskProvider = context.read<TaskProvider>();

    final created = await taskProvider.createTask(
      taskType: _selectedTaskType!,
      itemName: _itemNameController.text.trim(),
      vehicleRequired: _selectedVehicleRequired!,
      itemSize: _selectedItemSize!,
      pickupLocation: _pickupController.text.trim(),
      destinationLocation: _destinationController.text.trim(),
      licensePlate: TaskInputRules.normalizePlate(_licensePlateController.text),
      assignedDriverId: _selectedDriverId,
      itemLengthCm: TaskInputRules.parseDimensionCm(_lengthController.text),
      itemWidthCm: TaskInputRules.parseDimensionCm(_widthController.text),
      itemHeightCm: TaskInputRules.parseDimensionCm(_heightController.text),
      notes: _notesController.text.trim(),
    );

    if (mounted) {
      if (created != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Tugas berhasil dibuat.'),
            backgroundColor: Colors.green,
          ),
        );
        Navigator.of(context).pop();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(taskProvider.actionError ?? 'Gagal membuat tugas.'),
            backgroundColor: Colors.red,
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
      _licensePlateController.text.isNotEmpty ||
      _selectedDriverId != null;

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

              // Task-level license plate
              TextFormField(
                controller: _licensePlateController,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'Plat Nomor Kendaraan',
                  helperText: 'Contoh: B 1234 XYZ',
                  prefixIcon: Icon(Icons.confirmation_number_outlined),
                ),
                validator: TaskInputRules.validatePlate,
              ),
              const SizedBox(height: 16),

              _section(context, '2.', 'Lokasi'),
              // Pickup location
              TextFormField(
                controller: _pickupController,
                decoration: const InputDecoration(
                  labelText: 'Alamat Ambil Barang',
                  helperText: 'Tulis lengkap: jalan, nomor, kota',
                  prefixIcon: Icon(Icons.location_on),
                ),
                validator: (v) => v == null || v.trim().isEmpty
                    ? 'Lokasi pengambilan wajib diisi.'
                    : null,
              ),
              const SizedBox(height: 16),

              // Destination
              TextFormField(
                controller: _destinationController,
                decoration: const InputDecoration(
                  labelText: 'Alamat Tujuan',
                  helperText: 'Tulis lengkap: jalan, nomor, kota',
                  prefixIcon: Icon(Icons.flag),
                ),
                validator: (v) => v == null || v.trim().isEmpty
                    ? 'Lokasi tujuan wajib diisi.'
                    : null,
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
