import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:dispatch_tracking/features/auth/presentation/auth_provider.dart';
import 'package:dispatch_tracking/features/tasks/presentation/task_provider.dart';
import 'package:dispatch_tracking/features/drivers/presentation/driver_provider.dart';
import 'package:dispatch_tracking/features/history/presentation/history_provider.dart';
import 'package:dispatch_tracking/features/history/domain/task_history_model.dart';
import 'package:dispatch_tracking/features/tasks/domain/task_model.dart';
import 'package:dispatch_tracking/features/tracking/presentation/tracking_provider.dart';
import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/core/utils/vehicle_icons.dart';
import 'package:dispatch_tracking/core/utils/widgets.dart';
import 'package:dispatch_tracking/app/theme/app_theme.dart';

/// Task detail screen — shared between Admin and Driver with role-based actions.
class TaskDetailScreen extends StatefulWidget {
  final String taskId;
  final bool isAdmin;

  const TaskDetailScreen({
    super.key,
    required this.taskId,
    required this.isAdmin,
  });

  @override
  State<TaskDetailScreen> createState() => _TaskDetailScreenState();
}

class _TaskDetailScreenState extends State<TaskDetailScreen> {
  @override
  void initState() {
    super.initState();
    context.read<TaskProvider>().listenToTask(widget.taskId);
    context.read<HistoryProvider>().listenToTaskHistory(widget.taskId);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Detail Tugas')),
      body: Consumer2<TaskProvider, HistoryProvider>(
        builder: (context, taskProvider, historyProvider, _) {
          final task = taskProvider.selectedTask;

          if (task == null) {
            return const LoadingWidget(message: 'Memuat detail tugas...');
          }

          return SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Status card
                _StatusCard(task: task),
                const SizedBox(height: 16),

                // Task info card
                _TaskInfoCard(task: task),
                const SizedBox(height: 16),

                // Rejection info (if any)
                if (task.hasRejection) ...[
                  _RejectionCard(task: task),
                  const SizedBox(height: 16),
                ],

                // Admin actions
                if (widget.isAdmin && task.hasRejection && task.isPending)
                  _AdminActionsCard(task: task),

                // Driver actions
                if (!widget.isAdmin) _DriverActionsCard(task: task),

                const SizedBox(height: 16),

                // History timeline
                _HistorySection(entries: historyProvider.historyEntries),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  final Task task;
  const _StatusCard({required this.task});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: AppTheme.statusColor(task.status.name)
                    .withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                _statusIcon(task),
                color: AppTheme.statusColor(task.status.name),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Status', style: Theme.of(context).textTheme.bodySmall),
                  Text(
                    task.status.displayName,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: AppTheme.statusColor(task.status.name),
                    ),
                  ),
                ],
              ),
            ),
            StatusBadge(
              label: task.status.displayName,
              color: AppTheme.statusColor(task.status.name),
            ),
          ],
        ),
      ),
    );
  }

  IconData _statusIcon(Task task) {
    switch (task.status) {
      case TaskStatus.PENDING:
        return Icons.hourglass_empty;
      case TaskStatus.ACCEPTED:
        return Icons.check_circle;
      case TaskStatus.ON_THE_WAY:
        return vehicleIconFor(task.vehicleRequired);
      case TaskStatus.PICKED_UP:
        return Icons.inventory;
      case TaskStatus.COMPLETED:
        return Icons.done_all;
    }
  }
}

class _TaskInfoCard extends StatelessWidget {
  final Task task;
  const _TaskInfoCard({required this.task});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Informasi Tugas',
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const Divider(),
            _InfoRow(
              label: 'Nama Barang',
              value: (task.itemName?.trim().isNotEmpty ?? false)
                  ? task.itemName!.trim()
                  : '-',
            ),
            _InfoRow(label: 'Jenis', value: task.displayTaskType),
            _InfoRow(
              label: 'Kendaraan',
              value: task.vehicleRequired,
              icon: vehicleIconFor(task.vehicleRequired),
            ),
            _InfoRow(
              label: 'Plat Nomor',
              value: task.displayLicensePlate,
              icon: Icons.confirmation_number_outlined,
            ),
            _InfoRow(label: 'Ukuran Barang', value: task.itemSize),
            if (task.formattedDimensions != null)
              _InfoRow(
                label: 'Dimensi',
                value: task.formattedDimensions!,
                icon: Icons.straighten,
              ),
            _InfoRow(
              label: 'Pengambilan',
              value: task.pickupLocation,
              icon: Icons.location_on,
            ),
            _InfoRow(
              label: 'Tujuan',
              value: task.destinationLocation,
              icon: Icons.flag,
            ),
            _InfoRow(
              label: 'Dibuat',
              value: DateFormat('dd MMM yyyy, HH:mm').format(task.createdAt),
            ),
            if (task.completedAt != null)
              _InfoRow(
                label: 'Selesai',
                value: DateFormat('dd MMM yyyy, HH:mm')
                    .format(task.completedAt!),
              ),
            if (task.pickupEvidenceUrl != null)
              _EvidenceRow(
                label: 'Bukti Pengambilan',
                storagePath: task.pickupEvidenceUrl!,
              ),
            if (task.deliveryEvidenceUrl != null)
              _EvidenceRow(
                label: 'Bukti Pengiriman',
                storagePath: task.deliveryEvidenceUrl!,
              ),
          ],
        ),
      ),
    );
  }
}

/// Renders a photo stored in the PRIVATE `task_evidence` bucket.
///
/// The database stores a storage path, not a URL, so the URL has to be signed
/// on demand and expires. When the object is missing, or storage RLS denies
/// this user (a driver looking at another driver's task), we show a neutral
/// placeholder rather than a broken image.
class _EvidenceRow extends StatefulWidget {
  final String label;
  final String storagePath;

  const _EvidenceRow({required this.label, required this.storagePath});

  @override
  State<_EvidenceRow> createState() => _EvidenceRowState();
}

class _EvidenceRowState extends State<_EvidenceRow> {
  late Future<String?> _urlFuture;

  @override
  void initState() {
    super.initState();
    _urlFuture = context.read<TaskProvider>().evidenceUrl(widget.storagePath);
  }

  @override
  void didUpdateWidget(_EvidenceRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.storagePath != widget.storagePath) {
      _urlFuture = context.read<TaskProvider>().evidenceUrl(widget.storagePath);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.label,
            style: TextStyle(color: Colors.grey[600], fontSize: 13),
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: FutureBuilder<String?>(
              future: _urlFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const SizedBox(
                    height: 150,
                    width: double.infinity,
                    child: Center(child: CircularProgressIndicator()),
                  );
                }

                final url = snapshot.data;
                if (url == null || url.isEmpty) {
                  return _placeholder();
                }

                return Image.network(
                  url,
                  height: 150,
                  width: double.infinity,
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stackTrace) => _placeholder(),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _placeholder() {
    return Container(
      height: 150,
      width: double.infinity,
      color: Colors.grey[200],
      child: const Center(child: Icon(Icons.broken_image, color: Colors.grey)),
    );
  }
}

/// Full-screen preview of the photo the driver is about to upload, with an
/// explicit confirm step before the status change is submitted.
class _EvidencePreviewDialog extends StatelessWidget {
  final XFile photo;
  final EvidenceType type;

  const _EvidencePreviewDialog({required this.photo, required this.type});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(type.displayName),
      content: SizedBox(
        width: double.maxFinite,
        child: FutureBuilder<Uint8List>(
          future: photo.readAsBytes(),
          builder: (context, snapshot) {
            if (!snapshot.hasData) {
              return const SizedBox(
                height: 220,
                child: Center(child: CircularProgressIndicator()),
              );
            }
            return ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.memory(
                snapshot.data!,
                height: 220,
                fit: BoxFit.contain,
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Ambil Ulang'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Gunakan Foto Ini'),
        ),
      ],
    );
  }
}

/// Bottom sheet asking camera vs gallery.
Future<ImageSource?> _pickEvidenceSource(BuildContext context) {
  return showModalBottomSheet<ImageSource>(
    context: context,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(Icons.photo_camera),
            title: const Text('Ambil dari Kamera'),
            onTap: () => Navigator.of(sheetContext).pop(ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library),
            title: const Text('Pilih dari Galeri'),
            onTap: () => Navigator.of(sheetContext).pop(ImageSource.gallery),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  final IconData? icon;

  const _InfoRow({required this.label, required this.value, this.icon});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 16, color: Colors.grey),
            const SizedBox(width: 4),
          ],
          SizedBox(
            width: 100,
            child: Text(
              label,
              style: TextStyle(color: Colors.grey[600], fontSize: 13),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}

class _RejectionCard extends StatelessWidget {
  final Task task;
  const _RejectionCard({required this.task});

  @override
  Widget build(BuildContext context) {
    return Card(
      color: Colors.orange.shade50,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.warning_amber, color: AppTheme.warningColor),
                const SizedBox(width: 8),
                Text(
                  'Tugas Ditolak',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: AppTheme.warningColor,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text('Alasan: ${task.rejectionReason ?? "-"}'),
            if (task.hasSuggestedDriver)
              Text('Driver Pengganti Disarankan: ${task.suggestedDriverId}'),
          ],
        ),
      ),
    );
  }
}

/// Admin actions for rejected tasks.
class _AdminActionsCard extends StatelessWidget {
  final Task task;
  const _AdminActionsCard({required this.task});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Aksi Admin',
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),

            // Approve suggested driver
            if (task.hasSuggestedDriver)
              ElevatedButton.icon(
                onPressed: () => _approveSuggested(context),
                icon: const Icon(Icons.check),
                label: const Text('Setuju Driver Pengganti'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.successColor,
                  foregroundColor: Colors.white,
                ),
              ),

            const SizedBox(height: 8),

            // Manual reassign
            OutlinedButton.icon(
              onPressed: () => _showManualReassignDialog(context),
              icon: const Icon(Icons.swap_horiz),
              label: const Text('Pilih Driver Lain'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _approveSuggested(BuildContext context) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Setujui Pengganti',
      message: 'Setuju menugaskan driver pengganti yang disarankan?',
    );

    if (!confirmed || !context.mounted) return;

    final taskProvider = context.read<TaskProvider>();

    final success = await taskProvider.assignTask(
      taskId: task.taskId,
      newDriverId: task.suggestedDriverId!,
    );

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            success
                ? 'Tugas dialihkan ke driver pengganti.'
                : taskProvider.actionError ?? 'Gagal mengalihkan tugas.',
          ),
          backgroundColor: success ? Colors.green : Colors.red,
        ),
      );
    }
  }

  Future<void> _showManualReassignDialog(BuildContext context) async {
    final driverProvider = context.read<DriverProvider>();
    await driverProvider.loadDrivers();

    if (!context.mounted) return;

    String? selectedDriverId;

    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: const Text('Pilih Driver'),
              content: SizedBox(
                width: double.maxFinite,
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: driverProvider.drivers.length,
                  itemBuilder: (context, index) {
                    final driver = driverProvider.drivers[index];
                    return RadioListTile<String>(
                      title: Text(driver.name ?? driver.id),
                      subtitle: Text(driver.vehicleType),
                      value: driver.id,
                      groupValue: selectedDriverId,
                      onChanged: (v) => setState(() => selectedDriverId = v),
                    );
                  },
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Batal'),
                ),
                ElevatedButton(
                  onPressed: selectedDriverId != null
                      ? () => Navigator.of(dialogContext).pop(selectedDriverId)
                      : null,
                  child: const Text('Tugaskan'),
                ),
              ],
            );
          },
        );
      },
    );

    if (result == null || !context.mounted) return;

    final taskProvider = context.read<TaskProvider>();

    final success = await taskProvider.assignTask(
      taskId: task.taskId,
      newDriverId: result,
    );

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            success
                ? 'Tugas berhasil dialihkan.'
                : taskProvider.actionError ?? 'Gagal mengalihkan tugas.',
          ),
          backgroundColor: success ? Colors.green : Colors.red,
        ),
      );
    }
  }
}

/// Driver actions based on task state.
class _DriverActionsCard extends StatelessWidget {
  final Task task;
  const _DriverActionsCard({required this.task});

  @override
  Widget build(BuildContext context) {
    final auth = context.read<AuthProvider>();

    // Only show actions if this driver is assigned
    if (task.assignedDriverId != auth.userId) {
      return const SizedBox.shrink();
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Aksi',
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),

            // PENDING: Accept or Reject
            if (task.status == TaskStatus.PENDING) ...[
              ElevatedButton.icon(
                onPressed: () => _acceptTask(context),
                icon: const Icon(Icons.check),
                label: const Text('Terima Tugas'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.successColor,
                  foregroundColor: Colors.white,
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => _showRejectDialog(context),
                icon: const Icon(Icons.close, color: Colors.red),
                label: const Text(
                  'Tolak Tugas',
                  style: TextStyle(color: Colors.red),
                ),
              ),
            ],

            // Status progression
            if (task.status.nextStatus != null &&
                task.status != TaskStatus.PENDING) ...[
              ElevatedButton.icon(
                onPressed: () =>
                    _updateStatus(context, task.status.nextStatus!),
                icon: Icon(_nextStatusIcon(task.status.nextStatus!)),
                label: Text('Ubah ke ${task.status.nextStatus!.displayName}'),
              ),
            ],

            if (task.status == TaskStatus.COMPLETED)
              const Padding(
                padding: EdgeInsets.all(8.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.done_all, color: Colors.green),
                    SizedBox(width: 8),
                    Text(
                      'Tugas telah selesai',
                      style: TextStyle(
                        color: Colors.green,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  IconData _nextStatusIcon(TaskStatus status) {
    switch (status) {
      case TaskStatus.ON_THE_WAY:
        return vehicleIconFor(task.vehicleRequired);
      case TaskStatus.PICKED_UP:
        return Icons.inventory;
      case TaskStatus.COMPLETED:
        return Icons.done_all;
      default:
        return Icons.arrow_forward;
    }
  }

  Future<void> _acceptTask(BuildContext context) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Terima Tugas',
      message: 'Apakah Anda yakin ingin menerima tugas ini?',
    );

    if (!confirmed || !context.mounted) return;

    final auth = context.read<AuthProvider>();
    final taskProvider = context.read<TaskProvider>();

    final success = await taskProvider.acceptTask(taskId: task.taskId);

    if (context.mounted) {
      if (success) {
        context.read<TrackingProvider>().startTracking(auth.userId);
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            success
                ? 'Tugas diterima.'
                : taskProvider.actionError ?? 'Gagal menerima tugas.',
          ),
          backgroundColor: success ? Colors.green : Colors.red,
        ),
      );
    }
  }

  Future<void> _showRejectDialog(BuildContext context) async {
    final reasonController = TextEditingController();
    String? selectedSuggestedDriverId;
    final driverProvider = context.read<DriverProvider>();

    final result = await showDialog<Map<String, String?>>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: const Text('Tolak Tugas'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: reasonController,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Alasan Penolakan *',
                        hintText: 'Jelaskan alasan Anda menolak tugas ini',
                      ),
                    ),
                    const SizedBox(height: 16),
                    DropdownButtonFormField<String>(
                      decoration: const InputDecoration(
                        labelText: 'Sarankan Driver Pengganti (opsional)',
                      ),
                      items: driverProvider.drivers
                          .where((d) => d.id != task.assignedDriverId)
                          .map(
                            (d) => DropdownMenuItem(
                              value: d.id,
                              child: Text(d.name ?? d.id),
                            ),
                          )
                          .toList(),
                      onChanged: (v) =>
                          setState(() => selectedSuggestedDriverId = v),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Batal'),
                ),
                ElevatedButton(
                  onPressed: () {
                    if (reasonController.text.trim().isEmpty) {
                      ScaffoldMessenger.of(dialogContext).showSnackBar(
                        const SnackBar(
                          content: Text('Alasan penolakan wajib diisi.'),
                        ),
                      );
                      return;
                    }
                    Navigator.of(dialogContext).pop({
                      'reason': reasonController.text.trim(),
                      'suggestedDriverId': selectedSuggestedDriverId,
                    });
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red,
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('Tolak'),
                ),
              ],
            );
          },
        );
      },
    );

    if (result == null || !context.mounted) return;

    final taskProvider = context.read<TaskProvider>();

    final success = await taskProvider.rejectTask(
      taskId: task.taskId,
      reason: result['reason']!,
      suggestedDriverId: result['suggestedDriverId'],
    );

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            success
                ? 'Tugas ditolak.'
                : taskProvider.actionError ?? 'Gagal menolak tugas.',
          ),
          backgroundColor: success ? Colors.orange : Colors.red,
        ),
      );
    }
  }

  Future<void> _updateStatus(BuildContext context, TaskStatus newStatus) async {
    final requiredEvidence = EvidenceType.requiredForStatus(newStatus);

    final confirmed = await showConfirmDialog(
      context,
      title: 'Ubah Status',
      message: requiredEvidence == null
          ? 'Ubah status ke ${newStatus.displayName}?'
          : 'Ubah status ke ${newStatus.displayName}?\n\n'
                'Foto ${requiredEvidence.displayName.toLowerCase()} wajib '
                'diunggah sebagai bukti.',
    );

    if (!confirmed || !context.mounted) return;

    // Capture and confirm the evidence BEFORE touching the database. Backing
    // out here leaves the task untouched.
    XFile? evidence;
    if (requiredEvidence != null) {
      evidence = await _captureEvidence(context, requiredEvidence);
      if (evidence == null) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Foto ${requiredEvidence.displayName.toLowerCase()} wajib '
                'diunggah. Status tidak diubah.',
              ),
              backgroundColor: Colors.red,
            ),
          );
        }
        return;
      }
    }

    if (!context.mounted) return;

    final taskProvider = context.read<TaskProvider>();

    final success = await taskProvider.updateTaskStatus(
      taskId: task.taskId,
      newStatus: newStatus,
      evidence: evidence,
    );

    if (!context.mounted) return;

    if (success && newStatus == TaskStatus.COMPLETED) {
      context.read<TrackingProvider>().stopTracking();
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          success
              ? 'Status diperbarui ke ${newStatus.displayName}.'
              : taskProvider.actionError ?? 'Gagal memperbarui status.',
        ),
        backgroundColor: success ? Colors.green : Colors.red,
      ),
    );
  }

  /// Source pick → capture → preview/confirm.
  /// Returns null when the driver cancels at any step.
  Future<XFile?> _captureEvidence(
    BuildContext context,
    EvidenceType type,
  ) async {
    final source = await _pickEvidenceSource(context);
    if (source == null || !context.mounted) return null;

    XFile? photo;
    try {
      photo = await ImagePicker().pickImage(
        source: source,
        imageQuality: 70,
        maxWidth: 1600,
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Tidak dapat mengakses kamera/galeri.'),
            backgroundColor: Colors.red,
          ),
        );
      }
      return null;
    }

    if (photo == null || !context.mounted) return null;
    final captured = photo;

    final useIt = await showDialog<bool>(
      context: context,
      builder: (_) => _EvidencePreviewDialog(photo: captured, type: type),
    );

    return useIt == true ? captured : null;
  }
}

/// History timeline section.
class _HistorySection extends StatelessWidget {
  final List<TaskHistory> entries;
  const _HistorySection({required this.entries});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Riwayat',
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const Divider(),
            if (entries.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('Belum ada riwayat.'),
              )
            else
              ...entries.map((entry) => _HistoryTile(entry: entry)),
          ],
        ),
      ),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  final TaskHistory entry;
  const _HistoryTile({required this.entry});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 8,
            height: 8,
            margin: const EdgeInsets.only(top: 6, right: 12),
            decoration: BoxDecoration(
              color: AppTheme.primaryColor,
              shape: BoxShape.circle,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.action.displayName,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                if (entry.reason != null)
                  Text(
                    entry.reason!,
                    style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                  ),
                Text(
                  DateFormat('dd MMM yyyy, HH:mm:ss').format(entry.createdAt),
                  style: TextStyle(fontSize: 11, color: Colors.grey[500]),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
