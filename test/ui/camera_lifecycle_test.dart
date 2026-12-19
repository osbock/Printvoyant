import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/ui/camera_view.dart';

void main() {
  test('a desktop window that loses focus keeps its cameras going', () {
    expect(keepsStreaming(AppLifecycleState.resumed, desktop: true), isTrue);
    expect(keepsStreaming(AppLifecycleState.inactive, desktop: true), isTrue);
    expect(keepsStreaming(AppLifecycleState.hidden, desktop: true), isFalse);
    expect(keepsStreaming(AppLifecycleState.paused, desktop: true), isFalse);
  });

  test('a phone pauses its cameras as soon as something covers the app', () {
    expect(keepsStreaming(AppLifecycleState.resumed, desktop: false), isTrue);
    expect(keepsStreaming(AppLifecycleState.inactive, desktop: false), isFalse);
    expect(keepsStreaming(AppLifecycleState.hidden, desktop: false), isFalse);
  });
}
