import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:image_picker/image_picker.dart';
import 'package:dispatch_tracking/core/utils/app_time.dart';
import 'package:dispatch_tracking/features/auth/presentation/auth_provider.dart';
import 'package:dispatch_tracking/features/evidence/domain/evidence_failure.dart';
import 'package:dispatch_tracking/features/evidence/domain/evidence_models.dart';
import 'package:dispatch_tracking/features/evidence/presentation/evidence_queue_controller.dart';
import 'package:dispatch_tracking/features/tasks/presentation/task_provider.dart';
import 'package:dispatch_tracking/features/tasks/presentation/edit_task_screen.dart';
import 'package:dispatch_tracking/features/drivers/presentation/driver_provider.dart';
import 'package:dispatch_tracking/features/history/presentation/history_provider.dart';
import 'package:dispatch_tracking/features/history/domain/task_history_model.dart';
import 'package:dispatch_tracking/features/tasks/domain/task_model.dart';
import 'package:dispatch_tracking/features/navigation/domain/external_navigation.dart';
import 'package:dispatch_tracking/core/constants/enums.dart';
import 'package:dispatch_tracking/core/services/location_service.dart';
import 'package:dispatch_tracking/features/evidence/presentation/evidence_camera_screen.dart';
import 'package:dispatch_tracking/features/evidence/presentation/evidence_viewer.dart';
import 'package:dispatch_tracking/core/utils/vehicle_icons.dart';
import 'package:dispatch_tracking/core/utils/widgets.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:dispatch_tracking/app/theme/app_theme.dart';

/// Accept / reject flows reused by the driver home list.
Future<void> acceptTaskFlow(BuildContext context, Task task) =>
    _DriverActionsCard(task: task)._acceptTask(context);

Future<void> rejectTaskFlow(BuildContext context, Task task) =>
    _DriverActionsCard(task: task)._showRejectDialog(context);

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
  StreamSubscription<Task>? _committedSubscription;
  late final HistoryProvider _historyForDispose;

  @override
  void initState() {
    super.initState();
    _historyForDispose = context.read<HistoryProvider>();
    context.read<TaskProvider>().listenToTask(widget.taskId);
    context.read<HistoryProvider>().listenToTaskHistory(widget.taskId);

    // Refresh the task once a queued evidence transition is confirmed by the
    // server. Realtime may also echo the change, but the RPC result is the
    // authority that triggered this refresh.
    _committedSubscription = context
        .read<EvidenceQueueController>()
        .committedTasks
        .listen((task) {
          if (!mounted || task.taskId != widget.taskId) return;
          context.read<TaskProvider>().applyCommitted(task);
          context.read<TaskProvider>().listenToTask(widget.taskId);
          context.read<HistoryProvider>().listenToTaskHistory(widget.taskId);
        });
  }

  @override
  void dispose() {
    _committedSubscription?.cancel();
    _historyForDispose.reset(notify: false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Detail Tugas')),
      bottomNavigationBar:
          (widget.isAdmin ||
              MediaQuery.of(context).orientation == Orientation.landscape)
          ? null
          : Consumer<TaskProvider>(
              builder: (context, tp, _) {
                final task = tp.selectedTask;
                if (task == null ||
                    task.assignedDriverId !=
                        context.read<AuthProvider>().userId) {
                  return const SizedBox.shrink();
                }
                return Material(
                  elevation: 12,
                  color: Theme.of(context).colorScheme.surface,
                  child: SafeArea(
                    top: false,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: MediaQuery.of(context).size.height * 0.42,
                      ),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                        child: _DriverActionsCard(task: task),
                      ),
                    ),
                  ),
                );
              },
            ),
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
                // Step progress (where am I, what is left)
                _StepProgress(status: task.status),
                const SizedBox(height: 12),

                // Status card (animated when the status changes)
                AnimatedSwitcher(
                  duration: AppTheme.motionNormal,
                  switchInCurve: Curves.easeOut,
                  switchOutCurve: Curves.easeIn,
                  child: _StatusCard(
                    key: ValueKey<String>(
                      '${task.taskId}:${task.status.name}',
                    ),
                    task: task,
                  ),
                ),
                const SizedBox(height: 16),

                // Task info card. Admin and finished tasks see everything;
                // the driver sees only what matters for the current step.
                if (widget.isAdmin || task.isCompleted)
                  _TaskInfoCard(task: task)
                else if (task.status == TaskStatus.ON_THE_WAY ||
                    task.status == TaskStatus.PICKED_UP)
                  _ActiveTripCard(task: task)
                else
                  _AcceptedInfoCard(task: task),
                const SizedBox(height: 16),

                // Rejection info (if any)
                if (task.hasRejection) ...[
                  _RejectionCard(task: task, isAdmin: widget.isAdmin),
                  const SizedBox(height: 16),
                ],

                // Admin actions
                if (widget.isAdmin && !task.isCompleted)
                  _AdminActionsCard(task: task),

                // Driver actions
                // Landscape: the action buttons scroll with the content so the
                // short screen is not half covered by a fixed bar.
                if (!widget.isAdmin &&
                    MediaQuery.of(context).orientation ==
                        Orientation.landscape &&
                    task.assignedDriverId ==
                        context.read<AuthProvider>().userId) ...[
                  _DriverActionsCard(task: task),
                  const SizedBox(height: 12),
                ],
                if (!widget.isAdmin) ...[
                  _EvidenceQueueCard(taskId: task.taskId),
                ],

                const SizedBox(height: 16),

                // History timeline (admin / finished tasks only; the driver
                // has a separate Riwayat tab).
                if (widget.isAdmin || task.isCompleted)
                  _HistorySection(entries: historyProvider.historyEntries),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Horizontal 4-step progress: Terima → Jalan → Ambil → Antar.
class _StepProgress extends StatelessWidget {
  final TaskStatus status;
  const _StepProgress({required this.status});

  static const _labels = ['Terima', 'Jalan', 'Ambil', 'Antar'];

  @override
  Widget build(BuildContext context) {
    // Number of completed steps: PENDING 0 ... COMPLETED 4.
    final done = status.index;
    final color = AppTheme.primaryColor;
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        child: Row(
          children: [
            for (var i = 0; i < _labels.length; i++) ...[
              Expanded(
                child: Column(
                  children: [
                    CircleAvatar(
                      radius: 14,
                      backgroundColor: i < done
                          ? AppTheme.completedText
                          : i == done
                              ? color
                              : Colors.grey.shade300,
                      child: i < done
                          ? const Icon(Icons.check, size: 16, color: Colors.white)
                          : Text(
                              '${i + 1}',
                              style: TextStyle(
                                fontSize: AppTheme.typeMeta,
                                fontWeight: FontWeight.bold,
                                color: i == done ? Colors.white : AppTheme.textMuted,
                              ),
                            ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _labels[i],
                      style: TextStyle(
                        fontSize: AppTheme.typeMeta,
                        fontWeight: i == done ? FontWeight.bold : FontWeight.normal,
                        color: i <= done ? Colors.black87 : AppTheme.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  final Task task;
  const _StatusCard({super.key, required this.task});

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
                  Text(
                    'Status Tugas',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  Text(
                    task.status.displayName,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: AppTheme.statusColor(task.status.name),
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
              icon: Icons.inventory_2_outlined,
            ),
            _InfoRow(
              label: 'Driver',
              value: (task.assignedDriverName?.trim().isNotEmpty ?? false)
                  ? task.assignedDriverName!.trim()
                  : driverNameFor(context, task.assignedDriverId),
              icon: Icons.person_outline,
            ),
            _InfoRow(
              label: 'Jenis',
              value: task.displayTaskType,
              icon: Icons.category_outlined,
            ),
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
            _InfoRow(
              label: 'Ukuran Barang',
              value: task.itemSize,
              icon: Icons.aspect_ratio,
            ),
            if (task.formattedDimensions != null)
              _InfoRow(
                label: 'Dimensi',
                value: task.formattedDimensions!,
                icon: Icons.square_foot,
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
            if (task.displayNotes != null)
              _InfoRow(
                label: 'Catatan',
                value: task.displayNotes!,
                icon: Icons.sticky_note_2_outlined,
              ),
            _InfoRow(
              label: 'Dibuat',
              value: AppTime.format(task.createdAt, 'dd MMM yyyy, HH:mm'),
              icon: Icons.schedule,
            ),
            if (task.completedAt != null)
              _InfoRow(
                label: 'Selesai',
                value: AppTime.format(task.completedAt!, 'dd MMM yyyy, HH:mm'),
                icon: Icons.event_available,
              ),
            if (task.pickupEvidenceUrl != null)
              _EvidenceRow(
                label: 'Bukti Pengambilan',
                storagePath: task.pickupEvidenceUrl!,
                taskId: task.taskId,
                evidenceType: EvidenceType.PICKUP,
              ),
            if (task.deliveryEvidenceUrl != null)
              _EvidenceRow(
                label: 'Bukti Pengiriman',
                storagePath: task.deliveryEvidenceUrl!,
                taskId: task.taskId,
                evidenceType: EvidenceType.DELIVERY,
              ),
          ],
        ),
      ),
    );
  }
}

/// Highlighted admin note. Display only; never fed to navigation.
class _NoteBox extends StatelessWidget {
  final String text;
  const _NoteBox({required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.highlightSoft,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.logoOlive),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.sticky_note_2_outlined,
            size: 22,
            color: AppTheme.ink,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Catatan dari Admin',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(text, style: const TextStyle(fontSize: 16)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Driver view while the task is waiting to start (PENDING / ACCEPTED):
/// just what is needed to prepare for the pickup.
class _AcceptedInfoCard extends StatelessWidget {
  final Task task;
  const _AcceptedInfoCard({required this.task});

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
              icon: Icons.inventory_2_outlined,
            ),
            _InfoRow(
              label: 'Jenis',
              value: task.displayTaskType,
              icon: Icons.category_outlined,
            ),
            _InfoRow(
              label: 'Ukuran Barang',
              value: task.itemSize.isEmpty ? '-' : task.itemSize,
              icon: Icons.aspect_ratio,
            ),
            _InfoRow(
              label: 'Dimensi',
              value: task.formattedDimensions ?? '-',
              icon: Icons.square_foot,
            ),
            _InfoRow(
              label: 'Pengambilan',
              value: task.pickupLocation,
              icon: Icons.location_on,
            ),
            if (task.displayNotes != null) ...[
              const SizedBox(height: 12),
              _NoteBox(text: task.displayNotes!),
            ],
          ],
        ),
      ),
    );
  }
}

/// Driver view once the trip has started (ON_THE_WAY / PICKED_UP), laid out
/// like a ride-hailing order card: one route timeline with the current stop
/// highlighted, then the item and vehicle as compact chips.
class _ActiveTripCard extends StatelessWidget {
  final Task task;
  const _ActiveTripCard({required this.task});

  @override
  Widget build(BuildContext context) {
    final toPickup = task.status == TaskStatus.ON_THE_WAY;
    final color = AppTheme.primaryColor;
    final dims = task.formattedDimensions;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header: what to do right now.
          Container(
            color: color.withValues(alpha: 0.1),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Row(
              children: [
                Icon(
                  toPickup ? Icons.storefront : Icons.flag,
                  color: color,
                  size: 22,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    toPickup
                        ? 'Menuju lokasi pengambilan'
                        : 'Antar ke tujuan',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: color,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Item title
                Row(
                  children: [
                    Icon(vehicleIconFor(task.vehicleRequired), size: 26),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        task.displayTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleLarge
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Route timeline
                _RouteStop(
                  icon: Icons.circle,
                  color: toPickup ? color : AppTheme.completedText,
                  label: 'Pengambilan',
                  address: task.pickupLocation,
                  active: toPickup,
                  done: !toPickup,
                  isLast: false,
                ),
                _RouteStop(
                  icon: Icons.location_on,
                  color: toPickup ? AppTheme.textMuted : AppTheme.dangerFg,
                  label: 'Tujuan',
                  address: task.destinationLocation,
                  active: !toPickup,
                  done: false,
                  isLast: true,
                ),
                const SizedBox(height: 12),
                const Divider(height: 1),
                const SizedBox(height: 12),

                // Item / vehicle chips
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _InfoChip(
                      icon: Icons.category_outlined,
                      text: task.displayTaskType,
                    ),
                    if (task.itemSize.isNotEmpty)
                      _InfoChip(icon: Icons.aspect_ratio, text: task.itemSize),
                    if (dims != null)
                      _InfoChip(icon: Icons.square_foot, text: dims),
                    _InfoChip(
                      icon: vehicleIconFor(task.vehicleRequired),
                      text: task.vehicleRequired,
                    ),
                    _InfoChip(
                      icon: Icons.confirmation_number_outlined,
                      text: task.displayLicensePlate,
                    ),
                  ],
                ),
                if (task.displayNotes != null) ...[
                  const SizedBox(height: 12),
                  _NoteBox(text: task.displayNotes!),
                ],
                if (task.pickupEvidenceUrl != null) ...[
                  const SizedBox(height: 12),
                  _EvidenceRow(
                    label: 'Bukti Pengambilan',
                    storagePath: task.pickupEvidenceUrl!,
                    taskId: task.taskId,
                    evidenceType: EvidenceType.PICKUP,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One stop on the route timeline (dot, connecting line, label, address).
class _RouteStop extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String address;
  final bool active;
  final bool done;
  final bool isLast;

  const _RouteStop({
    required this.icon,
    required this.color,
    required this.label,
    required this.address,
    required this.active,
    required this.done,
    required this.isLast,
  });

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 28,
            child: Column(
              children: [
                const SizedBox(height: 4),
                Icon(done ? Icons.check_circle : icon, size: 20, color: color),
                if (!isLast)
                  Expanded(
                    child: Container(
                      width: 2,
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      color: Colors.grey.shade400,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 0 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: AppTheme.typeMeta,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textMuted,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    address,
                    style: TextStyle(
                      fontSize: active ? 16 : 14,
                      fontWeight: active ? FontWeight.bold : FontWeight.normal,
                      color: active ? Colors.black87 : AppTheme.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  final IconData icon;
  final String text;
  const _InfoChip({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.grey.shade100,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: AppTheme.textMuted),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              text,
              style: const TextStyle(fontSize: AppTheme.typeMeta, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// Renders a photo stored in the PRIVATE `task_evidence` bucket.
///
/// Renders a thumbnail for a photo stored in the PRIVATE `task_evidence`
/// bucket. The signed URL is resolved on demand through the authenticated
/// Supabase client; tapping opens a full-screen, zoomable viewer.
class _EvidenceRow extends StatelessWidget {
  final String label;
  final String storagePath;
  final String taskId;
  final EvidenceType evidenceType;

  const _EvidenceRow({
    required this.label,
    required this.storagePath,
    required this.taskId,
    required this.evidenceType,
  });

  @override
  Widget build(BuildContext context) {
    return EvidenceThumbnail(
      label: label,
      taskId: taskId,
      evidenceType: evidenceType.displayName,
      storagePath: storagePath,
      resolveUrl: () => context.read<TaskProvider>().evidenceUrl(storagePath),
    );
  }
}

/// Full-screen preview of the photo the driver is about to upload, with an
/// explicit confirm step before the status change is submitted.
class _EvidencePreviewDialog extends StatelessWidget {
  final XFile photo;
  final EvidenceType type;
  final EvidenceSource source;

  const _EvidencePreviewDialog({
    required this.photo,
    required this.type,
    required this.source,
  });

  @override
  Widget build(BuildContext context) {
    final isGallery = source == EvidenceSource.gallery;
    return AlertDialog(
      title: Text('${type.displayName} • ${source.label}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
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
            const SizedBox(height: 12),
            Text(
              isGallery
                  ? 'Waktu dan lokasi asli diambil dari EXIF bila tersedia. '
                        'Jika tidak ada, watermark akan menyatakannya tidak '
                        'tersedia — tidak diganti dengan waktu/lokasi sekarang. '
                        'Lokasi perangkat saat ini ditandai sebagai lokasi unggah.'
                  : 'Waktu dan lokasi GPS dicatat saat foto diambil dan dicetak '
                        'di foto. Jika GPS tidak tersedia, hal itu juga '
                        'dicatat di foto.',
              style: TextStyle(fontSize: 14, color: AppTheme.textMuted),
            ),
            const SizedBox(height: 4),
            Text(
              'Watermark permanen akan ditambahkan ke gambar sebelum diunggah.',
              style: TextStyle(fontSize: AppTheme.typeMeta, color: AppTheme.textMuted),
            ),
          ],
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

/// Evidence that is captured locally, uploading, or waiting for the server's
/// confirmation. A local file is never presented as uploaded evidence.
class _EvidenceQueueCard extends StatelessWidget {
  final String taskId;

  const _EvidenceQueueCard({required this.taskId});

  @override
  Widget build(BuildContext context) {
    return Consumer<EvidenceQueueController>(
      builder: (context, queue, _) {
        final items = queue.itemsForTask(taskId);
        if (items.isEmpty) return const SizedBox.shrink();

        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.cloud_upload_outlined, size: 20),
                    const SizedBox(width: 8),
                    Text(
                      'Status Pengiriman Foto',
                      style: Theme.of(context).textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
                const Divider(),
                ...items.map(
                  (item) => _EvidenceQueueTile(item: item, queue: queue),
                ),
                const SizedBox(height: 4),
                Text(
                  'Foto yang belum terkirim aman di HP Anda dan dikirim '
                  'otomatis saat ada sinyal. Anda tidak perlu mengambil ulang.',
                  style: TextStyle(fontSize: AppTheme.typeMeta, color: AppTheme.textMuted),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _EvidenceQueueTile extends StatelessWidget {
  final QueuedEvidence item;
  final EvidenceQueueController queue;

  const _EvidenceQueueTile({required this.item, required this.queue});

  @override
  Widget build(BuildContext context) {
    final color = _queueColor(item.status);
    final canRetry =
        item.status == EvidenceQueueStatus.retryableError ||
        item.status == EvidenceQueueStatus.conflict ||
        item.status == EvidenceQueueStatus.pendingUpload;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(_queueIcon(item.status), size: 18, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${item.evidenceType.displayName} • ${item.source.label}',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  item.status.label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            _metadataSummary(item),
            style: TextStyle(fontSize: AppTheme.typeMeta, color: AppTheme.textMuted),
          ),
          if (item.lastError != null && item.lastError!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(item.lastError!, style: TextStyle(fontSize: AppTheme.typeMeta, color: color)),
          ],
          const SizedBox(height: 4),
          Row(
            children: [
              Text(
                'Foto diambil ${AppTime.format(item.createdAt, 'dd MMM HH:mm')}',
                style: TextStyle(fontSize: 14, color: AppTheme.textMuted),
              ),
              const Spacer(),
              if (canRetry)
                TextButton.icon(
                  onPressed: () => queue.retry(item.id),
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Coba Lagi'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  String _metadataSummary(QueuedEvidence item) {
    final metadata = item.metadata;
    final captureTime = metadata.capturedAt == null
        ? 'tidak tersedia'
        : '${AppTime.format(metadata.capturedAt!, 'yyyy-MM-dd HH:mm:ss')} '
              '(${metadata.captureTimeSource.label})';
    final captureGps = metadata.captureGps;
    final buffer = StringBuffer(
      'Waktu foto: $captureTime • Lokasi GPS: '
      '${captureGps == null ? 'tidak tersedia' : 'tersedia'}',
    );
    if (item.source == EvidenceSource.gallery) {
      final uploadGps = metadata.uploadGps;
      buffer.write(
        uploadGps == null
            ? ' • Lokasi saat kirim: tidak tersedia'
            : ' • Lokasi saat kirim: tersedia',
      );
    }
    return buffer.toString();
  }
}

Color _queueColor(EvidenceQueueStatus status) {
  switch (status) {
    case EvidenceQueueStatus.completed:
      return AppTheme.successFg;
    case EvidenceQueueStatus.conflict:
    case EvidenceQueueStatus.permanentError:
      return AppTheme.dangerFg;
    case EvidenceQueueStatus.retryableError:
      return AppTheme.warningFg;
    case EvidenceQueueStatus.uploading:
    case EvidenceQueueStatus.verifying:
      return AppTheme.infoFg;
    case EvidenceQueueStatus.uploaded:
    case EvidenceQueueStatus.pendingCommit:
      return Colors.teal.shade700;
    case EvidenceQueueStatus.captured:
    case EvidenceQueueStatus.pendingUpload:
      return Colors.blueGrey.shade700;
  }
}

IconData _queueIcon(EvidenceQueueStatus status) {
  switch (status) {
    case EvidenceQueueStatus.completed:
      return Icons.check_circle;
    case EvidenceQueueStatus.conflict:
      return Icons.warning_amber_rounded;
    case EvidenceQueueStatus.permanentError:
      return Icons.error_outline;
    case EvidenceQueueStatus.retryableError:
      return Icons.sync_problem;
    case EvidenceQueueStatus.uploading:
    case EvidenceQueueStatus.verifying:
      return Icons.cloud_upload;
    case EvidenceQueueStatus.uploaded:
    case EvidenceQueueStatus.pendingCommit:
      return Icons.cloud_done_outlined;
    case EvidenceQueueStatus.captured:
    case EvidenceQueueStatus.pendingUpload:
      return Icons.photo_camera_back_outlined;
  }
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
          // Icon slot is always reserved so every value starts at the same x.
          SizedBox(
            width: 22,
            child: icon != null
                ? Icon(icon, size: 16, color: AppTheme.textMuted)
                : null,
          ),
          SizedBox(
            width: 104,
            child: Text(
              label,
              style: TextStyle(color: AppTheme.textMuted, fontSize: 14),
            ),
          ),
          Expanded(
            child: Text(
              value,
              softWrap: true,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _RejectionCard extends StatelessWidget {
  final Task task;
  final bool isAdmin;
  const _RejectionCard({required this.task, this.isAdmin = false});

  @override
  Widget build(BuildContext context) {
    return Card(
      color: AppTheme.warningSoft,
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
            Text(
              'Alasan driver menolak: ${task.rejectionReason ?? "-"}',
              style: const TextStyle(fontSize: AppTheme.typeBody),
            ),
            if (isAdmin && task.hasSuggestedDriver)
              Text(
                'Driver pengganti yang diusulkan: '
                '${driverNameFor(context, task.suggestedDriverId)}',
              ),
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
    final drivers = context.watch<DriverProvider>().drivers;
    final driver =
        drivers.where((d) => d.id == task.assignedDriverId).firstOrNull;
    final phone = (driver?.phone ?? '').trim();

    final canApprove = task.hasRejection && task.isPending && task.hasSuggestedDriver;
    final canReassign = task.isPending;
    // Editable only until the driver accepts: after that the driver is
    // already working from these details.
    final canEdit = task.isPending;
    final canCall = phone.isNotEmpty;
    if (!canApprove && !canReassign && !canEdit && !canCall) {
      return const SizedBox.shrink();
    }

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
            if (canApprove) ...[
              ElevatedButton.icon(
                onPressed: () => _approveSuggested(context),
                icon: const Icon(Icons.check),
                label: const Text('Setuju Driver Pengganti'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.completedText,
                  foregroundColor: Colors.white,
                ),
              ),
              const SizedBox(height: 8),
            ],
            if (canEdit) ...[
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => EditTaskScreen(task: task),
                  ),
                ),
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Edit Detail Tugas'),
              ),
              const SizedBox(height: 8),
            ],
            if (canReassign) ...[
              OutlinedButton.icon(
                onPressed: () => _showManualReassignDialog(context),
                icon: const Icon(Icons.swap_horiz),
                label: Text(task.hasRejection ? 'Pilih Driver Lain' : 'Ganti Driver'),
              ),
              const SizedBox(height: 8),
            ],
            if (canCall)
              OutlinedButton.icon(
                onPressed: () async {
                  final ok = await launchUrl(Uri(scheme: 'tel', path: phone));
                  if (!ok && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Tidak dapat membuka aplikasi telepon.'),
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.call),
                label: Text('Hubungi ${driver?.name ?? 'Driver'} ($phone)'),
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
          backgroundColor: success ? AppTheme.successColor : AppTheme.errorColor,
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
          backgroundColor: success ? AppTheme.successColor : AppTheme.errorColor,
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
    final actionLoading = context.select<TaskProvider, bool>(
      (tp) => tp.isActionLoading,
    );

    // Only show actions if this driver is assigned
    if (task.assignedDriverId != auth.userId) {
      return const SizedBox.shrink();
    }

    return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // PENDING: Accept or Reject
            if (task.status == TaskStatus.PENDING) ...[
              ElevatedButton.icon(
                onPressed: actionLoading
                    ? null
                    : () {
                        HapticFeedback.lightImpact();
                        _acceptTask(context);
                      },
                icon: actionLoading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.check),
                label: Text(actionLoading ? 'Memproses...' : 'Terima Tugas'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryColor,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(56),
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed:
                    actionLoading
                        ? null
                        : () {
                            HapticFeedback.selectionClick();
                            _showRejectDialog(context);
                          },
                icon: const Icon(Icons.close, color: AppTheme.errorColor),
                label: const Text(
                  'Tolak Tugas',
                  style: TextStyle(color: AppTheme.errorColor),
                ),
              ),
            ],

            // Foto sedang dikirim / diproses: tombol berubah jadi progres.
            if (task.status.nextStatus != null &&
                task.status != TaskStatus.PENDING &&
                _pendingEvidence(context) != null) ...[
              _evidenceProgressButton(context, _pendingEvidence(context)!),
            ] else if (task.status.nextStatus != null &&
                task.status != TaskStatus.PENDING) ...[
              ElevatedButton.icon(
                onPressed: actionLoading
                    ? null
                    : () {
                        HapticFeedback.lightImpact();
                        _updateStatus(context, task.status.nextStatus!);
                      },
                icon: actionLoading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      )
                    : Icon(_nextStatusIcon(task.status.nextStatus!)),
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size.fromHeight(56),
                  backgroundColor: AppTheme.primaryColor,
                  foregroundColor: Colors.white,
                ),
                label: Text(
                  actionLoading
                      ? 'Memproses...'
                      : _nextActionLabel(task.status.nextStatus!),
                ),
              ),
            ],

            // External Google Maps navigation while the driver has to move.
            if (isExternalNavigationEligible(task.status)) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => _openExternalNavigation(context),
                icon: const Icon(Icons.navigation),
                label: const Text('Navigasi Google Maps'),
              ),
            ],

            if (task.status == TaskStatus.COMPLETED)
              const Padding(
                padding: EdgeInsets.all(8.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.done_all, color: AppTheme.successColor),
                    SizedBox(width: 8),
                    Text(
                      'Tugas selesai. Terima kasih!',
                      style: TextStyle(
                        color: AppTheme.successColor,
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                  ],
                ),
              ),
          ],
    );
  }

  QueuedEvidence? _pendingEvidence(BuildContext context) {
    final q = context.watch<EvidenceQueueController>().latestForTask(
      task.taskId,
    );
    if (q == null || !q.status.isPending) return null;
    if (q.targetStatus != task.status.nextStatus) return null;
    return q;
  }

  Widget _evidenceProgressButton(BuildContext context, QueuedEvidence q) {
    if (q.status.isRetryable) {
      return ElevatedButton.icon(
        onPressed: () => context.read<EvidenceQueueController>().retry(q.id),
        icon: const Icon(Icons.refresh),
        label: const Text('Foto belum terkirim - Kirim Ulang'),
        style: ElevatedButton.styleFrom(
          minimumSize: const Size.fromHeight(56),
          backgroundColor: AppTheme.warningFg,
          foregroundColor: Colors.white,
        ),
      );
    }
    return ElevatedButton.icon(
      onPressed: null,
      icon: const SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(strokeWidth: 2.5),
      ),
      label: Text(q.status.label),
      style: ElevatedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
    );
  }

  String _nextActionLabel(TaskStatus next) {
    switch (next) {
      case TaskStatus.ON_THE_WAY:
        return 'Mulai Jalan';
      case TaskStatus.PICKED_UP:
        return 'Sudah Ambil Barang (Foto)';
      case TaskStatus.COMPLETED:
        return 'Selesai & Serahkan (Foto)';
      default:
        return 'Lanjut: ${next.displayName}';
    }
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
    final taskProvider = context.read<TaskProvider>();
    if (taskProvider.isActionLoading) return;

    final confirmed = await showConfirmDialog(
      context,
      title: 'Terima Tugas',
      message: 'Apakah Anda yakin ingin menerima tugas ini?',
    );

    if (!confirmed || !context.mounted) return;

    // Confirm against the server before mutating: a late realtime row or a
    // quick second tap could leave the widget showing PENDING while the
    // server already moved on.
    final fresh = await taskProvider.refreshTask(task.taskId);
    if (!context.mounted) return;
    if (fresh != null && fresh.status != TaskStatus.PENDING) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Status tugas: ${fresh.status.displayName}.'),
          backgroundColor: AppTheme.warningColor,
        ),
      );
      return;
    }

    final success = await taskProvider.acceptTask(taskId: task.taskId);

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            success
                ? 'Tugas diterima.'
                : taskProvider.actionError ?? 'Gagal menerima tugas.',
          ),
          backgroundColor: success ? AppTheme.successColor : AppTheme.errorColor,
        ),
      );
    }
  }

  Future<void> _showRejectDialog(BuildContext context) async {
    final taskProvider = context.read<TaskProvider>();
    if (taskProvider.isActionLoading) return;

    // Confirm against the server first: a stale card or a late realtime row
    // can still show PENDING while the server already moved on.
    final fresh = await taskProvider.refreshTask(task.taskId);
    if (!context.mounted) return;
    if (fresh != null && fresh.status != TaskStatus.PENDING) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Status tugas: ${fresh.status.displayName}.'),
          backgroundColor: AppTheme.warningColor,
        ),
      );
      return;
    }

    final reasonController = TextEditingController();

    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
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
                final reason = reasonController.text.trim();
                if (reason.isEmpty) {
                  ScaffoldMessenger.of(dialogContext).showSnackBar(
                    const SnackBar(
                      content: Text('Alasan penolakan wajib diisi.'),
                    ),
                  );
                  return;
                }
                Navigator.of(dialogContext).pop(reason);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.errorColor,
                foregroundColor: Colors.white,
              ),
              child: const Text('Tolak'),
            ),
          ],
        );
      },
    );

    if (result == null || !context.mounted) return;

    final success = await taskProvider.rejectTask(
      taskId: task.taskId,
      reason: result,
    );

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            success
                ? 'Tugas ditolak.'
                : taskProvider.actionError ?? 'Gagal menolak tugas.',
          ),
          backgroundColor: success ? AppTheme.warningColor : AppTheme.errorColor,
        ),
      );
    }
  }

  Future<void> _updateStatus(BuildContext context, TaskStatus newStatus) async {
    final taskProvider = context.read<TaskProvider>();
    if (taskProvider.isActionLoading) return;

    // The button was drawn from local state, which can lag behind the
    // server (admin change, another screen, a late realtime echo). Check
    // the real status first so the driver never hits "Transisi status
    // tidak diizinkan" for a step that is already done.
    final fresh = await taskProvider.refreshTask(task.taskId);
    if (!context.mounted) return;
    if (fresh != null && fresh.status != task.status) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Status tugas: ${fresh.status.displayName}.'),
          backgroundColor: AppTheme.warningColor,
        ),
      );
      return;
    }

    final currentTask = fresh ?? task;
    final targetStatus = currentTask.status.nextStatus;
    if (targetStatus == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Tugas sudah selesai.'),
          backgroundColor: AppTheme.warningColor,
        ),
      );
      return;
    }
    newStatus = targetStatus;

    final requiredEvidence = EvidenceType.requiredForStatus(newStatus);

    // Non-evidence steps keep the original direct mutation path.
    if (requiredEvidence == null) {
      final success = await taskProvider.updateTaskStatus(
        taskId: task.taskId,
        newStatus: newStatus,
      );
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            success
                ? 'Status diperbarui ke ${newStatus.displayName}.'
                : taskProvider.actionError ?? 'Gagal memperbarui status.',
          ),
          backgroundColor: success ? AppTheme.successColor : AppTheme.errorColor,
        ),
      );
      return;
    }

    final queue = context.read<EvidenceQueueController>();
    final existing = queue.existingFor(task.taskId, requiredEvidence);
    if (existing != null) {
      final label = requiredEvidence.displayName.toLowerCase();
      final message = existing.status == EvidenceQueueStatus.completed
          ? 'Bukti $label sudah diterima server.'
          : existing.status.isPending
          ? 'Bukti $label sedang menunggu unggah. Tunggu hingga selesai.'
          : existing.lastError ?? 'Bukti $label belum dapat diselesaikan.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), backgroundColor: AppTheme.warningColor),
      );
      return;
    }

    final confirmed = await showConfirmDialog(
      context,
      title: 'Ambil Foto Bukti',
      message:
          'Untuk lanjut ke "${newStatus.displayName}", Anda perlu mengambil '
          '${requiredEvidence.displayName.toLowerCase()}.\n\n'
          'Jika sinyal buruk, foto aman di HP dan dikirim otomatis nanti.',
      confirmText: 'Buka Kamera',
    );
    if (!confirmed || !context.mounted) return;

    // Capture first; nothing touches the database until the queued evidence is
    // uploaded, verified, and committed by the server.
    final auth = context.read<AuthProvider>();
    // Camera opens directly: fewer taps and a stronger proof of presence.
    if (!context.mounted) return;
    const source = ImageSource.camera;

    Uint8List bytes;
    String sourceExtension;
    CaptureMetadata? cameraMetadata;
    final EvidenceSource evidenceSource;

    if (source == ImageSource.camera) {
      final result = await Navigator.of(context).push<CameraCaptureResult>(
        MaterialPageRoute<CameraCaptureResult>(
          fullscreenDialog: true,
          builder: (_) => EvidenceCameraScreen(
            taskId: task.taskId,
            evidenceType: requiredEvidence,
            driverId: auth.userId,
            driverName: auth.currentUser?.name ?? '',
            latestPosition: context.read<LocationService>().latestPosition,
          ),
        ),
      );
      if (result == null || !context.mounted) return;
      bytes = result.bytes;
      cameraMetadata = result.metadata;
      sourceExtension = 'jpg';
      evidenceSource = EvidenceSource.camera;
    } else {
      XFile? photo;
      try {
        photo = await ImagePicker().pickImage(
          source: ImageSource.gallery,
          imageQuality: 95,
          maxWidth: 2400,
        );
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Tidak dapat mengakses galeri.'),
              backgroundColor: AppTheme.errorColor,
            ),
          );
        }
        return;
      }
      if (photo == null || !context.mounted) return;
      final captured = photo;

      final useIt = await showDialog<bool>(
        context: context,
        builder: (_) => _EvidencePreviewDialog(
          photo: captured,
          type: requiredEvidence,
          source: EvidenceSource.gallery,
        ),
      );
      if (useIt != true || !context.mounted) return;

      try {
        bytes = await captured.readAsBytes();
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Gagal membaca berkas foto.'),
              backgroundColor: AppTheme.errorColor,
            ),
          );
        }
        return;
      }
      sourceExtension = _extensionFor(captured.path);
      evidenceSource = EvidenceSource.gallery;
    }

    try {
      final item = await queue.enqueue(
        taskId: task.taskId,
        evidenceType: requiredEvidence,
        expectedStatus: task.status,
        targetStatus: newStatus,
        sourceBytes: bytes,
        sourceExtension: sourceExtension,
        source: evidenceSource,
        driverId: auth.userId,
        driverName: auth.currentUser?.name ?? '',
        cameraMetadata: cameraMetadata,
      );
      if (!context.mounted) return;
      final failed =
          item.status == EvidenceQueueStatus.conflict ||
          item.status == EvidenceQueueStatus.permanentError;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_queueMessage(item)),
          backgroundColor: item.status == EvidenceQueueStatus.completed
              ? AppTheme.successColor
              : failed
              ? AppTheme.errorColor
              : AppTheme.warningColor,
        ),
      );
    } on EvidenceException catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message), backgroundColor: AppTheme.errorColor),
      );
    }
  }

  String _queueMessage(QueuedEvidence item) {
    switch (item.status) {
      case EvidenceQueueStatus.completed:
        return 'Foto terkirim dan status tugas sudah diperbarui.';
      case EvidenceQueueStatus.pendingUpload:
        return 'Tidak ada sinyal? Foto aman di HP dan akan dikirim otomatis.';
      case EvidenceQueueStatus.uploading:
        return 'Sedang mengirim foto...';
      case EvidenceQueueStatus.uploaded:
      case EvidenceQueueStatus.verifying:
      case EvidenceQueueStatus.pendingCommit:
        return 'Foto terkirim. Sedang memperbarui status tugas...';
      case EvidenceQueueStatus.retryableError:
        return item.lastError ?? 'Foto belum terkirim. Akan dicoba lagi otomatis.';
      case EvidenceQueueStatus.conflict:
        return item.lastError ?? 'Status tugas sudah berubah (mungkin oleh admin). Tarik layar ke bawah untuk memuat ulang.';
      case EvidenceQueueStatus.permanentError:
        return item.lastError ?? 'Foto tidak dapat diproses. Silakan ambil ulang atau hubungi admin.';
      case EvidenceQueueStatus.captured:
        return 'Bukti diambil.';
    }
  }

  String _extensionFor(String path) {
    final name = path.split(RegExp(r'[/\\]')).last;
    final dot = name.lastIndexOf('.');
    return dot >= 0 && dot < name.length - 1 ? name.substring(dot + 1) : 'jpg';
  }

  /// Opens the official Google Maps URL for the task's actual location.
  ///
  /// PICKED_UP defaults to the destination. ACCEPTED/ON_THE_WAY keep the
  /// existing target choice (pickup default, destination selectable). Admin
  /// never uses this path and continues using the MapLibre tracking map.
  Future<void> _openExternalNavigation(BuildContext context) async {
    final launcher = ExternalNavigationLauncher();
    var target = externalNavigationTargetFor(task.status);

    if (task.status != TaskStatus.PICKED_UP) {
      final selected = await showModalBottomSheet<ExternalNavigationTarget>(
        context: context,
        builder: (sheetContext) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 8),
              ListTile(
                leading: const Icon(Icons.storefront),
                title: const Text('Lokasi Pengambilan'),
                subtitle: Text(
                  task.pickupLocation,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () =>
                    Navigator.of(sheetContext)
                        .pop(ExternalNavigationTarget.pickup),
              ),
              ListTile(
                leading: const Icon(Icons.flag),
                title: const Text('Lokasi Tujuan'),
                subtitle: Text(
                  task.destinationLocation,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () =>
                    Navigator.of(sheetContext)
                        .pop(ExternalNavigationTarget.destination),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      );
      if (selected == null || !context.mounted) return;
      target = selected;
    }

    final outcome = await launcher.open(task: task, target: target);
    if (!context.mounted) return;

    final targetLabel = target == ExternalNavigationTarget.pickup
        ? 'pengambilan'
        : 'tujuan';
    final message = switch (outcome) {
      ExternalNavigationOutcome.opened => 'Membuka Google Maps...',
      ExternalNavigationOutcome.emptyDestination =>
        'Alamat $targetLabel tidak tersedia. Navigasi tidak dibuka.',
      ExternalNavigationOutcome.failed =>
        'Google Maps tidak dapat dibuka. Periksa browser/perangkat.',
      ExternalNavigationOutcome.ineligible =>
        'Navigasi tidak tersedia untuk status tugas ini.',
    };
    final isError =
        outcome == ExternalNavigationOutcome.emptyDestination ||
        outcome == ExternalNavigationOutcome.failed;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError
            ? AppTheme.errorColor
            : outcome == ExternalNavigationOutcome.ineligible
            ? AppTheme.warningColor
            : AppTheme.successColor,
      ),
    );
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
                    fontSize: AppTheme.typeMeta,
                  ),
                ),
                if (entry.reason != null)
                  Text(
                    entry.reason!,
                    style: TextStyle(fontSize: 14, color: Colors.grey[7]),
                  ),
                Text(
                  AppTime.format(entry.createdAt, 'dd MMM yyyy, HH:mm:ss'),
                  style: TextStyle(fontSize: AppTheme.typeMeta, color: AppTheme.textMuted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
