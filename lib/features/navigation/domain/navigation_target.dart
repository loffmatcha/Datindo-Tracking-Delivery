import 'package:dispatch_tracking/features/tasks/domain/task_model.dart';

/// Which task endpoint the driver is currently navigating to.
enum NavigationTarget {
  pickup('Pengambilan'),
  destination('Tujuan');

  const NavigationTarget(this.label);

  final String label;

  String addressFor(Task task) {
    switch (this) {
      case NavigationTarget.pickup:
        return task.pickupLocation;
      case NavigationTarget.destination:
        return task.destinationLocation;
    }
  }
}
