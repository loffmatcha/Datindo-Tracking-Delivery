import 'package:flutter/foundation.dart';

/// Pencatat sumber pembaruan data (hanya aktif di mode debug).
///
/// Contoh keluaran di konsol `flutter run`:
///   [SYNC 14:03:21.532] stream  tugas-admin n=12
///   [SYNC 14:03:26.101] poll    driver BERUBAH n=4
///   [SYNC 14:03:27.870] push    TASK_ASSIGNED
///   [SYNC 14:03:28.004] lokal   commit foto 3fa2...
/// Sumber: stream (realtime), poll (polling), push (FCM), lokal (hasil aksi
/// sendiri), muat (fetch awal/refresh).
void syncLog(String source, String what) {
  if (!kDebugMode) return;
  final n = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  final ms = n.millisecond.toString().padLeft(3, '0');
  debugPrint(
    '[SYNC ${two(n.hour)}:${two(n.minute)}:${two(n.second)}.$ms] '
    '${source.padRight(6)} $what',
  );
}
