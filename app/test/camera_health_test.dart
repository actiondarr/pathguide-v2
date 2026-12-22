import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/vision/camera_health.dart';

void main() {
  test('transient shake discards old and bad evidence; requires settled new frames', () {
    final gate = CameraHealthGate();
    expect(gate.accept(CameraViewIssue.clear, 100), isTrue);
    expect(gate.accept(CameraViewIssue.shake, 200), isFalse);
    expect(gate.persistent, isFalse);
    expect(gate.accept(CameraViewIssue.clear, 100), isFalse);
    expect(gate.accept(CameraViewIssue.clear, 250), isFalse);
    expect(gate.accept(CameraViewIssue.clear, 650), isTrue);
    expect(gate.blocked, isFalse);
  });

  for (final cause in [
    CameraViewIssue.deviation,
    CameraViewIssue.lowLight,
    CameraViewIssue.lowDetail,
    CameraViewIssue.unavailable,
  ]) {
    test('persistent ${cause.name}: missing/stale samples cannot recover', () {
      final gate = CameraHealthGate();
      expect(gate.accept(cause, 100), isFalse);
      expect(gate.accept(cause, 800), isFalse);
      expect(gate.persistent, isTrue);
      expect(gate.accept(null, 900), isFalse);
      expect(gate.accept(CameraViewIssue.clear, 1000), isFalse);
      expect(gate.accept(CameraViewIssue.clear, 1000), isFalse);
      expect(gate.accept(CameraViewIssue.clear, 3100), isFalse);
      expect(gate.accept(CameraViewIssue.clear, 3500), isTrue);
      expect(gate.blocked, isFalse);
    });
  }
  test('a new bad frame resets the settling window', () {
    final gate = CameraHealthGate();
    gate.accept(CameraViewIssue.lowLight, 100);
    gate.accept(CameraViewIssue.clear, 350);
    gate.accept(CameraViewIssue.shake, 500);
    expect(gate.accept(CameraViewIssue.clear, 800), isFalse);
    expect(gate.accept(CameraViewIssue.clear, 1000), isFalse);
    expect(gate.accept(CameraViewIssue.clear, 1200), isTrue);
  });
}
