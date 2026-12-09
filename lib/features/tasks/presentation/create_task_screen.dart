import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:dispatch_tracking/features/tasks/presentation/task_provider.dart';
import 'package:dispatch_tracking/features/drivers/presentation/driver_provider.dart';
import 'package:dispatch_tracking/core/constants/app_constants.dart';
import 'package:dispatch_tracking/core/utils/vehicle_icons.dart';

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
    super.dispose();
  }

  bool get _hasAnyDimension =>
      _lengthController.text.trim().isNotEmpty ||
      _widthController.text.trim().isNotEmpty ||
      _heightController.text.trim().isNotEmpty;

  double? _parseDimension(String value) {
    final normalized = value.trim().replaceAll(',', '.');
    if (normalized.isEmpty) return null;
    return double.tryParse(normalized);
  }

  String? _validateDimension(String? value) {
    if (value == null || value.trim().isEmpty) {
      return _hasAnyDimension ? 'Wajib diisi.' : null;
    }
    final parsed = _parseDimension(value);
    if (parsed == null || !parsed.isFinite || parsed <= 0) {
      return 'Harus > 0.';
    }
    return null;
  }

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
      licensePlate: _licensePlateController.text.trim().toUpperCase(),
      assignedDriverId: _selectedDriverId,
      itemLengthCm: _parseDimension(_lengthController.text),
      itemWidthCm: _parseDimension(_widthController.text),
      itemHeightCm: _parseDimension(_heightController.text),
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Buat Tugas Baru')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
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
                validator: (v) => v == null || v.trim().isEmpty
                    ? 'Nama barang wajib diisi.'
                    : null,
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
                      (t) => DropdownMenuItem(
                        value: t,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(vehicleIconFor(t), size: 20),
                            const SizedBox(width: 8),
                            Text(t),
                          ],
                        ),
                      ),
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
                'Dimensi Barang (opsional)',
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
                  prefixIcon: Icon(Icons.confirmation_number_outlined),
                ),
                validator: (v) => v == null || v.trim().isEmpty
                    ? 'Plat nomor wajib diisi.'
                    : null,
              ),
              const SizedBox(height: 16),

              // Pickup location
              TextFormField(
                controller: _pickupController,
                decoration: const InputDecoration(
                  labelText: 'Lokasi Pengambilan',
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
                  labelText: 'Lokasi Tujuan',
                  prefixIcon: Icon(Icons.flag),
                ),
                validator: (v) => v == null || v.trim().isEmpty
                    ? 'Lokasi tujuan wajib diisi.'
                    : null,
              ),
              const SizedBox(height: 16),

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
                        child: Text('${d.name ?? d.id} (${d.vehicleType})'),
                      );
                    }).toList(),
                    onChanged: (v) => setState(() => _selectedDriverId = v),
                    validator: (v) => v == null ? 'Pilih driver.' : null,
                  );
                },
              ),
              const SizedBox(height: 32),

              // Submit button
              Consumer<TaskProvider>(
                builder: (context, taskProvider, _) {
                  return ElevatedButton(
                    onPressed: taskProvider.isActionLoading
                        ? null
                        : _handleCreate,
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    child: taskProvider.isActionLoading
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text(
                            'Buat Tugas',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
