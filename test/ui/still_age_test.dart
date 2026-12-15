import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/ui/camera_view.dart';

void main() {
  test("a still's age comes from the server's Date and Last-Modified", () {
    expect(
      stillAge('Tue, 15 Dec 2026 02:30:00 GMT', 'Tue, 15 Dec 2026 02:00:00 GMT'),
      const Duration(minutes: 30),
    );
    // Fresh (written every ~2 s), missing or unreadable: no age.
    expect(stillAge('Tue, 15 Dec 2026 02:00:02 GMT', 'Tue, 15 Dec 2026 02:00:00 GMT'), isNull);
    expect(stillAge(null, 'Tue, 15 Dec 2026 02:00:00 GMT'), isNull);
    expect(stillAge('nonsense', 'Tue, 15 Dec 2026 02:00:00 GMT'), isNull);
  });

  test('age labels', () {
    expect(ageLabel(const Duration(seconds: 1)), 'just now');
    expect(ageLabel(const Duration(seconds: 42)), '42s ago');
    expect(ageLabel(const Duration(minutes: 30)), '30 min ago');
    expect(ageLabel(const Duration(hours: 5)), '5 h ago');
    expect(ageLabel(const Duration(days: 2)), '2 d ago');
  });
}
