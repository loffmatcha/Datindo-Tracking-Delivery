import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:dispatch_tracking/features/auth/presentation/auth_provider.dart';
import 'package:dispatch_tracking/features/drivers/presentation/driver_provider.dart';
import 'package:dispatch_tracking/features/drivers/domain/driver_model.dart';
import 'package:dispatch_tracking/features/drivers/presentation/driver_form_screen.dart';
import 'package:dispatch_tracking/core/utils/vehicle_icons.dart';
import 'package:dispatch_tracking/core/utils/widgets.dart';
import 'package:dispatch_tracking/app/theme/app_theme.dart';

/// Driver list screen (Admin view).
class DriverListScreen extends StatelessWidget {
  const DriverListScreen({super.key});

  @override
  Widget build(BuildContext context) {
    if (!context.watch<AuthProvider>().isAdmin) {
      return const Scaffold(
        body: ErrorStateWidget(
          message: 'Akses ditolak. Hanya Admin yang dapat mengelola driver.',
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Daftar Driver'),
        automaticallyImplyLeading: false,
      ),
      body: Consumer<DriverProvider>(
        builder: (context, driverProvider, _) {
          if (driverProvider.isLoading) {
            return const LoadingWidget(message: 'Memuat daftar driver...');
          }

          if (driverProvider.error != null) {
            return ErrorStateWidget(
              message: driverProvider.error!,
              onRetry: () => driverProvider.listenToDrivers(),
            );
          }

          if (driverProvider.drivers.isEmpty) {
            return const EmptyStateWidget(
              icon: Icons.people_outlined,
              title: 'Belum ada driver',
              subtitle: 'Tekan tombol "Driver Baru" untuk menambah driver',
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
            itemCount: driverProvider.drivers.length,
            itemBuilder: (context, index) {
              final driver = driverProvider.drivers[index];
              return _DriverCard(driver: driver);
            },
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {
          Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const DriverFormScreen()));
        },
        icon: const Icon(Icons.add),
        label: const Text('Driver Baru'),
      ),
    );
  }
}

class _DriverCard extends StatelessWidget {
  final Driver driver;
  const _DriverCard({required this.driver});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => DriverFormScreen(driver: driver)),
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              CircleAvatar(
                backgroundColor: driver.isOnline
                    ? AppTheme.successColor
                    : Colors.grey[400],
                child: Icon(
                  vehicleIconFor(driver.vehicleType),
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      driver.name ?? driver.id,
                      style: Theme.of(context).textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    Text(
                      driver.vehicleType,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (driver.phone != null)
                      Text(
                        driver.phone!,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: AppTheme.textMuted),
                      ),
                  ],
                ),
              ),
              StatusBadge(
                label: driver.isOnline ? 'Siap' : 'Tidak siap',
                color: driver.isOnline ? AppTheme.successColor : Colors.grey,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
