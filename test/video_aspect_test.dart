import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kimbox_tv/core/app_controller.dart';
import 'package:kimbox_tv/core/mpv_player_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const nativeChannel = MethodChannel('kimbox/native_mpv');

  group('Video aspect mode normalization & labels', () {
    test('supports all 5 preset modes and falls back to fit', () {
      expect(
        AppState.videoAspectModes,
        equals(const ['fit', 'fill', 'crop', '16:9', '4:3']),
      );
      expect(AppState.normalizeVideoAspect('fit'), 'fit');
      expect(AppState.normalizeVideoAspect('fill'), 'fill');
      expect(AppState.normalizeVideoAspect('crop'), 'crop');
      expect(AppState.normalizeVideoAspect('16:9'), '16:9');
      expect(AppState.normalizeVideoAspect('4:3'), '4:3');
      expect(AppState.normalizeVideoAspect(null), 'fit');
      expect(AppState.normalizeVideoAspect(''), 'fit');
      expect(AppState.normalizeVideoAspect('21:9'), 'fit');
    });

    test('returns expected Chinese/ratio labels', () {
      expect(AppState.videoAspectLabel('fit'), '适应窗口');
      expect(AppState.videoAspectLabel('fill'), '填充');
      expect(AppState.videoAspectLabel('crop'), '裁剪');
      expect(AppState.videoAspectLabel('16:9'), '16:9');
      expect(AppState.videoAspectLabel('4:3'), '4:3');
      expect(AppState.videoAspectLabel('invalid'), '适应窗口');
    });
  });

  group('MpvPlayerService aspect mode channel integration', () {
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
        calls.add(call);
        if (call.method == 'open') return true;
        return true;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, null);
    });

    test('setAspectMode normalizes value and invokes native channel', () async {
      final svc = MpvPlayerService();
      expect(svc.aspectMode, 'fit');

      await svc.setAspectMode('crop');
      expect(svc.aspectMode, 'crop');
      expect(calls.last.method, 'setAspectMode');
      expect(calls.last.arguments, {'mode': 'crop'});

      await svc.setAspectMode('unknown');
      expect(svc.aspectMode, 'fit');
      expect(calls.last.arguments, {'mode': 'fit'});
    });

    test('setControlsState includes aspectMode and updates signature on change',
        () async {
      final svc = MpvPlayerService();

      Future<void> push(String mode) => svc.setControlsState(
            position: 10,
            duration: 100,
            cacheDuration: 20,
            paused: false,
            volume: 80,
            muted: false,
            speed: 1.0,
            aspectMode: mode,
            canPrev: false,
            canNext: true,
            introSec: -1,
            outroSec: -1,
            favorited: false,
            osdVisible: false,
            adDebugVisible: false,
            isFullscreen: false,
            playbackStarted: true,
          );

      await push('fit');
      expect(calls.length, 1);
      expect((calls.last.arguments as Map)['aspectMode'], 'fit');

      // Same state should be deduplicated
      await push('fit');
      expect(calls.length, 1);

      // Changing aspectMode must push updated controls state
      await push('16:9');
      expect(calls.length, 2);
      expect((calls.last.arguments as Map)['aspectMode'], '16:9');
    });

    test('open re-applies remembered non-default aspect mode', () async {
      final svc = MpvPlayerService();
      await svc.setAspectMode('fill');
      calls.clear();

      await svc.open(url: 'https://example.com/video.mp4', title: 'Test');

      final aspectCalls =
          calls.where((c) => c.method == 'setAspectMode').toList();
      expect(aspectCalls, hasLength(1));
      expect(aspectCalls.first.arguments, {'mode': 'fill'});
    });
  });
}
