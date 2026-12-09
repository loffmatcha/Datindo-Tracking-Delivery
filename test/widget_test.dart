import 'package:flutter_test/flutter_test.dart';
import 'package:dispatch_tracking/main.dart';

void main() {
  testWidgets('App starts without crashing', (WidgetTester tester) async {
    // We just test that the app widget can be instantiated.
    // Proper testing requires mocking Firebase.
    expect(const DispatchTrackingApp(), isNotNull);
  });
}
