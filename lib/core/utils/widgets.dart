import 'package:dispatch_tracking/app/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:dispatch_tracking/features/drivers/presentation/driver_provider.dart';

/// Reusable loading indicator widget.
class LoadingWidget extends StatelessWidget {
  final String? message;

  const LoadingWidget({super.key, this.message});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          if (message != null) ...[
            const SizedBox(height: 16),
            Text(message!, style: Theme.of(context).textTheme.bodyMedium),
          ],
        ],
      ),
    );
  }
}

/// Reusable empty state widget.
class EmptyStateWidget extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;

  const EmptyStateWidget({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 96,
              height: 96,
              decoration: const BoxDecoration(
                color: AppTheme.primarySoft,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 48, color: AppTheme.primaryColor),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              style: Theme.of(context).textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 8),
              Text(
                subtitle!,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: AppTheme.textMuted,
                    ),
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Reusable error state widget.
class ErrorStateWidget extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;

  const ErrorStateWidget({
    super.key,
    required this.message,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 64, color: Colors.red[300]),
            const SizedBox(height: 16),
            Text(
              message,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Colors.red[700],
                  ),
              textAlign: TextAlign.center,
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: const Text('Coba Lagi'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Status badge chip. Pass [icon] so the status is not conveyed by color
/// alone (important for color-blind users and bright sunlight).
class StatusBadge extends StatelessWidget {
  final String label;
  final Color color;
  final IconData? icon;

  const StatusBadge({
    super.key,
    required this.label,
    required this.color,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 14,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Confirmation dialog helper.
Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmText = 'Ya',
  String cancelText = 'Batal',
  bool isDanger = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(cancelText),
        ),
        ElevatedButton(
          onPressed: () => Navigator.of(context).pop(true),
          style: isDanger
              ? ElevatedButton.styleFrom(backgroundColor: AppTheme.errorColor)
              : null,
          child: Text(confirmText),
        ),
      ],
    ),
  );
  return result ?? false;
}


/// Human-readable driver name for an id (never shows the raw id).
String driverNameFor(BuildContext context, String? id) {
  if (id == null || id.isEmpty) return 'Belum ditentukan';
  final drivers = context.watch<DriverProvider>().drivers;
  for (final d in drivers) {
    if (d.id == id) {
      final n = d.name?.trim() ?? '';
      return n.isEmpty ? 'Driver' : n;
    }
  }
  return 'Driver';
}

/// "Diperbarui 03:31:20" label so users can see data is fresh.
String syncLabel(DateTime? t) {
  if (t == null) return 'Memuat data...';
  String two(int n) => n.toString().padLeft(2, '0');
  return 'Diperbarui ${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

/// Quick date presets + custom range. The parent keeps [preset]/[custom].
class DateFilterBar extends StatelessWidget {
  final String preset; // ALL, TODAY, WEEK, MONTH, CUSTOM
  final DateTimeRange? custom;
  final void Function(String preset, DateTimeRange? custom) onChanged;

  /// true = chips wrap onto several lines (use inside a bottom sheet);
  /// false = single horizontally scrolling row.
  final bool wrap;

  const DateFilterBar({
    super.key,
    required this.preset,
    required this.custom,
    required this.onChanged,
    this.wrap = false,
  });

  /// Resolves a preset to an inclusive local date range (null = no filter).
  static DateTimeRange? rangeFor(String preset, DateTimeRange? custom) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    switch (preset) {
      case 'TODAY':
        return DateTimeRange(start: today, end: today);
      case 'WEEK':
        return DateTimeRange(
          start: today.subtract(const Duration(days: 6)),
          end: today,
        );
      case 'MONTH':
        return DateTimeRange(start: DateTime(now.year, now.month, 1), end: today);
      case 'CUSTOM':
        return custom;
      default:
        return null;
    }
  }

  /// True when [t] falls on a day inside [range] (null range = always true).
  static bool inRange(DateTime t, DateTimeRange? range) {
    if (range == null) return true;
    final local = t.toLocal();
    final day = DateTime(local.year, local.month, local.day);
    return !day.isBefore(range.start) && !day.isAfter(range.end);
  }

  static String _fmt(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  @override
  Widget build(BuildContext context) {
    Widget chip(String key, String label) => Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(
          label,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: AppTheme.ink,
          ),
        ),
        selected: preset == key,
        onSelected: (_) => onChanged(key, null),
      ),
    );

    final chips = <Widget>[
          chip('ALL', 'Semua tanggal'),
          chip('TODAY', 'Hari ini'),
          chip('WEEK', '7 hari terakhir'),
          chip('MONTH', 'Bulan ini'),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              avatar: const Icon(Icons.date_range, size: 18),
              label: Text(
                preset == 'CUSTOM' && custom != null
                    ? '${_fmt(custom!.start)} - ${_fmt(custom!.end)}'
                    : 'Pilih tanggal',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.ink,
                ),
              ),
              selected: preset == 'CUSTOM',
              onSelected: (_) async {
                final now = DateTime.now();
                final picked = await showDateRangePicker(
                  context: context,
                  firstDate: DateTime(now.year - 3),
                  lastDate: DateTime(now.year + 1, 12, 31),
                  initialDateRange: custom,
                  helpText: 'Pilih rentang tanggal',
                  saveText: 'Terapkan',
                );
                if (picked != null) onChanged('CUSTOM', picked);
              },
            ),
          ),
        ];

    if (wrap) {
      return Wrap(runSpacing: 8, children: chips);
    }
    // Height follows the text size, so large system fonts never clip chips.
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(children: chips),
    );
  }
}

/// Compact "Filter (2)" button that shows how many filters are active.
class FilterButton extends StatelessWidget {
  final int count;
  final VoidCallback onPressed;
  const FilterButton({super.key, required this.count, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: const Icon(Icons.filter_list),
      label: Text(count > 0 ? 'Filter ($count)' : 'Filter'),
      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
    );
  }
}

/// Bottom sheet for filters. [builder] gets a setState for the sheet itself;
/// call the screen's own setState as well so the list behind updates live.
Future<void> showFilterSheet(
  BuildContext context, {
  required Widget Function(BuildContext, StateSetter) builder,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          16 + MediaQuery.of(sheetContext).viewInsets.bottom,
        ),
        child: SingleChildScrollView(
          child: StatefulBuilder(
            builder: (ctx, setSheet) => builder(ctx, setSheet),
          ),
        ),
      ),
    ),
  );
}
