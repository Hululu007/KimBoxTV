import 'dart:convert';
import 'dart:io';
import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:kimbox_tv/core/boss_key_service.dart';
import 'package:kimbox_tv/core/paths.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kimbox_winstate_test_');
    AppPaths.windowStateFile = p.join(tmp.path, 'window-state.json');
    WindowStateService.resetForTest();
  });

  tearDown(() {
    WindowStateService.resetForTest();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('maximizing preserves normal bounds in window-state.json instead of overwriting with maximized size', () {
    // 1. Save normal windowed bounds.
    WindowStateService.writeStateSnapshot(
      bounds: const Rect.fromLTWH(120, 80, 1460, 920),
      maximized: false,
    );

    // 2. Maximize window (even if maximized bounds were passed, normal bounds must be preserved).
    WindowStateService.writeStateSnapshot(
      bounds: const Rect.fromLTWH(-8, -8, 3456, 1408),
      maximized: true,
    );

    final loaded = WindowStateService.load();
    expect(loaded.maximized, isTrue);
    expect(loaded.width, 1460);
    expect(loaded.height, 920);
    expect(loaded.x, 120);
    expect(loaded.y, 80);

    // 3. Unmaximize to a resized normal window -> updates bounds and clears maximized.
    WindowStateService.writeStateSnapshot(
      bounds: const Rect.fromLTWH(200, 100, 1280, 800),
      maximized: false,
    );
    final loaded2 = WindowStateService.load();
    expect(loaded2.maximized, isFalse);
    expect(loaded2.width, 1280);
    expect(loaded2.height, 800);
    expect(loaded2.x, 200);
    expect(loaded2.y, 100);
  });

  test('load self-heals previously poisoned window-state.json with maximized negative border coordinates', () {
    File(AppPaths.windowStateFile).writeAsStringSync(jsonEncode({
      'x': -8,
      'y': -8,
      'width': 3456,
      'height': 1408,
      'maximized': true,
    }));

    final loaded = WindowStateService.load();
    expect(loaded.maximized, isTrue);
    expect(loaded.width, WindowStateService.defaultWidth);
    expect(loaded.height, WindowStateService.defaultHeight);
    expect(loaded.x, isNull);
    expect(loaded.y, isNull);
  });

  test('multi-monitor negative coordinates far from origin are preserved as valid normal bounds', () {
    WindowStateService.writeStateSnapshot(
      bounds: const Rect.fromLTWH(-1600, -120, 1460, 920),
      maximized: false,
    );

    final loaded = WindowStateService.load();
    expect(loaded.maximized, isFalse);
    expect(loaded.x, -1600);
    expect(loaded.y, -120);
    expect(loaded.width, 1460);
    expect(loaded.height, 920);
  });
}
