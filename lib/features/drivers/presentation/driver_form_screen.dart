import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:dispatch_tracking/features/auth/data/auth_repository.dart';
import 'package:dispatch_tracking/features/auth/presentation/auth_provider.dart';
import 'package:dispatch_tracking/features/drivers/presentation/driver_provider.dart';
import 'package:dispatch_tracking/features/drivers/domain/driver_model.dart';
import 'package:dispatch_tracking/core/constants/app_constants.dart';
import 'package:dispatch_tracking/core/utils/vehicle_icons.dart';
import 'package:dispatch_tracking/core/utils/widgets.dart';
import 'package:dispatch_tracking/core/utils/responsive.dart';
import 'package:dispatch_tracking/app/theme/app_theme.dart';

/// Driver create/edit form (Admin).
class DriverFormScreen extends StatefulWidget {
  final Driver? driver;
  const DriverFormScreen({super.key, this.driver});

  @override
  State<DriverFormScreen> createState() => _DriverFormScreenState();
}

class _DriverFormScreenState extends State<DriverFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _phoneController = TextEditingController();
  final _passwordController = TextEditingController();
  String? _selectedVehicleType;

  bool get isEditing => widget.driver != null;

  @override
  void initState() {
    super.initState();
    if (widget.driver != null) {
      _nameController.text = widget.driver!.name ?? '';
      _phoneController.text = widget.driver!.phone ?? '';
      _selectedVehicleType = widget.driver!.vehicleType;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _handleSave() async {
    if (!context.read<AuthProvider>().isAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Hanya Admin yang dapat mengelola akun driver.'),
          backgroundColor: AppTheme.errorColor,
        ),
      );
      return;
    }

    if (!_formKey.currentState!.validate()) return;

    final driverProvider = context.read<DriverProvider>();
    bool success;

    if (isEditing) {
      // Update existing driver
      final updatedDriver = widget.driver!.copyWith(
        name: _nameController.text.trim(),
        phone: _phoneController.text.trim(),
        vehicleType: _selectedVehicleType,
      );
      success = await driverProvider.updateDriver(updatedDriver);
    } else {
      // Create new driver securely via Cloud Function (prevents Admin session swap)
      final authRepo = context.read<AuthRepository>();
      final result = await authRepo.registerDriverSecurely(
        email: _emailController.text.trim(),
        password: _passwordController.text,
        name: _nameController.text.trim(),
        phone: _phoneController.text.trim(),
        vehicleType: _selectedVehicleType!,
      );

      if (result.isFailure) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(result.error ?? 'Gagal membuat akun driver.'),
              backgroundColor: AppTheme.errorColor,
            ),
          );
        }
        return;
      }

      // Driver Provider only needs to refresh the list, we don't need to create local doc anymore
      await driverProvider.loadDrivers();
      success = true;
    }

    if (mounted) {
      if (success) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isEditing
                  ? 'Data driver diperbarui.'
                  : 'Driver baru berhasil ditambahkan.',
            ),
            backgroundColor: AppTheme.successColor,
          ),
        );
        Navigator.of(context).pop();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(driverProvider.error ?? 'Gagal menyimpan.'),
            backgroundColor: AppTheme.errorColor,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!context.watch<AuthProvider>().isAdmin) {
      return Scaffold(
        appBar: AppBar(title: const Text('Akses Ditolak')),
        body: const ErrorStateWidget(
          message: 'Hanya Admin yang dapat menambah atau mengubah akun driver.',
        ),
      );
    }

    return Scaffold(
      bottomNavigationBar: BottomActionBar(
        child: Consumer<DriverProvider>(
          builder: (context, dp, _) {
            return ElevatedButton(
              onPressed: dp.isLoading ? null : _handleSave,
              child: dp.isLoading
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(isEditing ? 'Simpan Perubahan' : 'Tambah Driver'),
            );
          },
        ),
      ),
      appBar: AppBar(
        title: Text(isEditing ? 'Edit Driver' : 'Tambah Driver'),
        actions: [
          if (isEditing)
            IconButton(
              icon: const Icon(Icons.delete, color: AppTheme.errorColor),
              onPressed: () async {
                final confirmed = await showConfirmDialog(
                  context,
                  title: 'Hapus Driver',
                  message: 'Yakin hapus driver ini? Akun login driver akan dihapus permanen.',
                  confirmText: 'Hapus',
                  isDanger: true,
                );
                if (!confirmed || !context.mounted) return;
                final provider = context.read<DriverProvider>();
                final success = await provider.deleteDriver(widget.driver!.id);
                if (!context.mounted) return;
                if (success) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Driver berhasil dihapus.'),
                      backgroundColor: AppTheme.successColor,
                    ),
                  );
                  Navigator.of(context).pop();
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(provider.error ?? 'Gagal menghapus driver.'),
                      backgroundColor: AppTheme.errorColor,
                    ),
                  );
                }
              },
            ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'Nama',
                  prefixIcon: Icon(Icons.person),
                ),
                validator: (v) =>
                    v == null || v.trim().isEmpty ? 'Nama wajib diisi.' : null,
              ),
              const SizedBox(height: 16),

              // Email (only for new driver)
              if (!isEditing) ...[
                TextFormField(
                  controller: _emailController,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'Email',
                    prefixIcon: Icon(Icons.email),
                  ),
                  validator: (v) {
                    if (v == null || v.trim().isEmpty)
                      return 'Email wajib diisi.';
                    if (!v.contains('@')) return 'Format email tidak valid.';
                    return null;
                  },
                ),
                const SizedBox(height: 16),

                TextFormField(
                  controller: _passwordController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Password',
                    prefixIcon: Icon(Icons.lock),
                  ),
                  validator: (v) {
                    if (v == null || v.isEmpty) return 'Password wajib diisi.';
                    if (v.length < 6) return 'Password minimal 6 karakter.';
                    return null;
                  },
                ),
                const SizedBox(height: 16),
              ],

              TextFormField(
                controller: _phoneController,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Telepon',
                  prefixIcon: Icon(Icons.phone),
                ),
                validator: (v) => v == null || v.trim().isEmpty
                    ? 'Telepon wajib diisi.'
                    : null,
              ),
              const SizedBox(height: 16),

              DropdownButtonFormField<String>(
                value: _selectedVehicleType,
                decoration: InputDecoration(
                  labelText: 'Jenis Kendaraan',
                  prefixIcon: Icon(vehicleIconFor(_selectedVehicleType)),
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
                onChanged: (v) => setState(() => _selectedVehicleType = v),
                validator: (v) => v == null ? 'Pilih jenis kendaraan.' : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
