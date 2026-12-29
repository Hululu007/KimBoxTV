import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kimbox_tv/core/app_controller.dart';
import 'package:kimbox_tv/core/db/tvbox_db.dart';
import 'package:kimbox_tv/core/models.dart';
import 'package:kimbox_tv/core/paths.dart';
import 'package:kimbox_tv/core/remote_input_service.dart';
import 'package:kimbox_tv/ui/home_view.dart';
import 'package:kimbox_tv/ui/theme.dart';
import 'package:kimbox_tv/ui/widgets/window_title_bar.dart';
import 'package:path/path.dart' as p;

void main() {
  const fullscreenChannel = MethodChannel('kimbox/window_fullscreen');
  final fullscreenCalls = <bool>[];

  setUp(() {
    fullscreenCalls.clear();
    RemoteInputService.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fullscreenChannel, (call) async {
      if (call.method == 'setFullScreen') {
        final on = (call.arguments as Map?)?['isFullScreen'] == true;
        fullscreenCalls.add(on);
        return on;
      }
      if (call.method == 'isFullScreen') {
        return fullscreenCalls.isEmpty ? false : fullscreenCalls.last;
      }
      return null;
    });
  });

  tearDown(() {
    RemoteInputService.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fullscreenChannel, null);
  });

  testWidgets('KimWindowTitleBar renders fullscreen toggle button and fires callback',
      (tester) async {
    var toggled = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: KimTheme.buildTheme(),
        home: Scaffold(
          body: KimWindowTitleBar(
            title: 'KimBoxTV',
            isFullscreen: false,
            onToggleAlwaysOnTop: () {},
            onToggleFullscreen: () => toggled++,
          ),
        ),
      ),
    );

    final fsBtn = find.byTooltip('全屏显示 (F11)');
    expect(fsBtn, findsOneWidget);
    await tester.tap(fsBtn);
    await tester.pump();
    expect(toggled, 1);
  });

  testWidgets(
      'HomeView toggles fullscreen via F11, RemoteAction.fullscreen, and exits via Back or focusable button',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ctrl = AppController();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appControllerProvider.overrideWith((_) => ctrl)],
        child: MaterialApp(
          theme: KimTheme.buildTheme(),
          builder: (context, child) => RemoteInputShell(
            child: child ?? const SizedBox.shrink(),
          ),
          home: const HomeView(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Windowed initially: titlebar visible with fullscreen icon, no '退出全屏' topbar button.
    expect(find.byType(KimWindowTitleBar), findsOneWidget);
    expect(find.text('退出全屏'), findsNothing);

    // Press F11 -> enters fullscreen, hides titlebar, shows '退出全屏' button.
    await tester.sendKeyEvent(LogicalKeyboardKey.f11);
    await tester.pumpAndSettle();
    expect(ctrl.currentState.isFullscreen, isTrue);
    expect(find.byType(KimWindowTitleBar), findsNothing);
    expect(find.text('退出全屏'), findsOneWidget);

    // Tap '退出全屏' button -> exits fullscreen.
    await tester.tap(find.text('退出全屏'));
    await tester.pumpAndSettle();
    expect(ctrl.currentState.isFullscreen, isFalse);
    expect(find.byType(KimWindowTitleBar), findsOneWidget);

    // RemoteAction.fullscreen (gamepad Start) -> enters fullscreen.
    expect(
      RemoteInputService.instance.dispatchAction(RemoteAction.fullscreen),
      isTrue,
    );
    await tester.pumpAndSettle();
    expect(ctrl.currentState.isFullscreen, isTrue);

    // RemoteAction.back -> exits fullscreen cleanly.
    expect(
      RemoteInputService.instance.dispatchAction(RemoteAction.back),
      isTrue,
    );
    await tester.pumpAndSettle();
    expect(ctrl.currentState.isFullscreen, isFalse);
  });

  test(
      'AppController preserves home fullscreen across playback and exits fullscreen when entered from windowed home',
      () async {
    final tmp = Directory.systemTemp.createTempSync('kimbox_home_fs_test_');
    AppPaths.dbPath = p.join(tmp.path, 'tvbox.db');
    addTearDown(() {
      TvboxDb.close();
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    final ctrl = AppController();
    addTearDown(ctrl.dispose);

    final dummyDetail = VideoDetail(
      siteKey: 'test_site',
      vodId: 'v1',
      vodName: 'Test Show',
      vodPic: '',
      playSources: const [],
    );

    // Case 1: Enter playback from fullscreen Home -> closePlayer keeps fullscreen.
    await ctrl.setFullscreen(true);
    expect(ctrl.currentState.isFullscreen, isTrue);

    await ctrl.playFromPreloadedDetail(dummyDetail, sourceIdx: 0, epIdx: 0);
    expect(ctrl.currentState.playerOpen, isTrue);
    expect(ctrl.currentState.isFullscreen, isTrue);

    await ctrl.closePlayer();
    expect(ctrl.currentState.playerOpen, isFalse);
    expect(ctrl.currentState.isFullscreen, isTrue);

    // Case 2: Enter playback from windowed Home, toggle fullscreen inside player -> closePlayer exits fullscreen.
    await ctrl.setFullscreen(false);
    expect(ctrl.currentState.isFullscreen, isFalse);

    await ctrl.playFromPreloadedDetail(dummyDetail, sourceIdx: 0, epIdx: 0);
    await ctrl.setFullscreen(true);
    expect(ctrl.currentState.isFullscreen, isTrue);

    await ctrl.closePlayer();
    expect(ctrl.currentState.playerOpen, isFalse);
    expect(ctrl.currentState.isFullscreen, isFalse);
  });

  test('setLaunchFullscreen toggles state and updates toast', () {
    final ctrl = AppController();
    addTearDown(ctrl.dispose);

    expect(ctrl.currentState.launchFullscreen, isFalse);
    ctrl.setLaunchFullscreen(true);
    expect(ctrl.currentState.launchFullscreen, isTrue);
    expect(ctrl.currentState.toastText, contains('程序启动全屏'));

    ctrl.setLaunchFullscreen(false);
    expect(ctrl.currentState.launchFullscreen, isFalse);
  });
}
