import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kimbox_tv/core/remote_input_service.dart';
import 'package:kimbox_tv/core/search_suggest_service.dart';
import 'package:kimbox_tv/ui/widgets/kim_focusable.dart';
import 'package:kimbox_tv/ui/widgets/remote_keyboard_dialog.dart';

void main() {
  setUp(() {
    RemoteInputService.instance.resetForTest();
  });

  group('RemoteInputService', () {
    test('parseAction maps known native action strings', () {
      expect(RemoteInputService.parseAction('up'), RemoteAction.up);
      expect(RemoteInputService.parseAction('down'), RemoteAction.down);
      expect(RemoteInputService.parseAction('left'), RemoteAction.left);
      expect(RemoteInputService.parseAction('right'), RemoteAction.right);
      expect(RemoteInputService.parseAction('confirm'), RemoteAction.confirm);
      expect(RemoteInputService.parseAction('back'), RemoteAction.back);
      expect(RemoteInputService.parseAction('episodes'), RemoteAction.episodes);
      expect(RemoteInputService.parseAction('settings'), RemoteAction.settings);
      expect(RemoteInputService.parseAction('playPause'), RemoteAction.playPause);
      expect(RemoteInputService.parseAction('unknown'), isNull);
    });

    test('tvFocusActive auto-switches between remote/gamepad and real mouse move', () {
      final svc = RemoteInputService.instance;
      expect(svc.tvFocusActive.value, isFalse);

      svc.activateTvFocus();
      expect(svc.tvFocusActive.value, isTrue);

      // First hover records baseline position without hiding.
      svc.handlePointerEvent(
        const PointerHoverEvent(
          kind: PointerDeviceKind.mouse,
          position: Offset(100, 100),
        ),
      );
      expect(svc.tvFocusActive.value, isTrue);

      // Tiny jitter <= 4px should NOT hide focus ring.
      svc.handlePointerEvent(
        const PointerHoverEvent(
          kind: PointerDeviceKind.mouse,
          position: Offset(102, 101),
        ),
      );
      expect(svc.tvFocusActive.value, isTrue);

      // Real mouse movement > 4px hides focus ring seamlessly.
      svc.handlePointerEvent(
        const PointerHoverEvent(
          kind: PointerDeviceKind.mouse,
          position: Offset(120, 100),
        ),
      );
      expect(svc.tvFocusActive.value, isFalse);

      // Dispatching a remote action reactivates tvFocusActive.
      svc.dispatchAction(RemoteAction.down);
      expect(svc.tvFocusActive.value, isTrue);

      // Mouse click also hides focus ring.
      svc.handlePointerEvent(
        const PointerDownEvent(
          kind: PointerDeviceKind.mouse,
          position: Offset(120, 100),
        ),
      );
      expect(svc.tvFocusActive.value, isFalse);
    });

    test('stacked handlers intercept actions in LIFO order', () {
      final svc = RemoteInputService.instance;
      final log = <String>[];

      bool baseHandler(RemoteAction a, bool repeat) {
        log.add('base:$a');
        return a == RemoteAction.back;
      }

      bool topHandler(RemoteAction a, bool repeat) {
        log.add('top:$a');
        return a == RemoteAction.episodes;
      }

      svc.pushHandler(baseHandler);
      svc.pushHandler(topHandler);

      expect(svc.dispatchAction(RemoteAction.episodes), isTrue);
      expect(log, ['top:RemoteAction.episodes']);

      log.clear();
      expect(svc.dispatchAction(RemoteAction.back), isTrue);
      expect(log, ['top:RemoteAction.back', 'base:RemoteAction.back']);

      svc.popHandler(topHandler);
      svc.popHandler(baseHandler);
    });

    test('recognizes remote confirm, back, and directional keys', () {
      expect(RemoteInputService.isConfirmKey(LogicalKeyboardKey.enter), isTrue);
      expect(RemoteInputService.isConfirmKey(LogicalKeyboardKey.select), isTrue);
      expect(
        RemoteInputService.isConfirmKey(LogicalKeyboardKey.gameButtonA),
        isTrue,
      );
      expect(RemoteInputService.isBackKey(LogicalKeyboardKey.escape), isTrue);
      expect(
        RemoteInputService.isBackKey(LogicalKeyboardKey.browserBack),
        isTrue,
      );
      expect(RemoteInputService.isBackKey(LogicalKeyboardKey.goBack), isTrue);
      expect(
        RemoteInputService.isBackKey(LogicalKeyboardKey.gameButtonB),
        isTrue,
      );
      expect(
        RemoteInputService.isDirectionKey(LogicalKeyboardKey.arrowDown),
        isTrue,
      );
    });
  });

  group('KimFocusable widget', () {
    testWidgets('triggers onActivate via remote confirm action and Enter key',
        (tester) async {
      int activated = 0;
      final node = FocusNode();
      addTearDown(node.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: RemoteInputShell(
            child: Scaffold(
              body: Center(
                child: KimFocusable(
                  focusNode: node,
                  autofocus: true,
                  onActivate: () => activated++,
                  child: const SizedBox(width: 120, height: 40, child: Text('OK')),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(node.hasFocus, isTrue);

      // Gamepad A / remote confirm via RemoteInputService
      RemoteInputService.instance.dispatchAction(RemoteAction.confirm);
      await tester.pump();
      expect(activated, 1);
      expect(RemoteInputService.instance.tvFocusActive.value, isTrue);

      // Physical/remote Enter key
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(activated, 2);
    });

    testWidgets('supports directional spatial navigation between two KimFocusables',
        (tester) async {
      final node1 = FocusNode(debugLabel: 'btn1');
      final node2 = FocusNode(debugLabel: 'btn2');
      addTearDown(node1.dispose);
      addTearDown(node2.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: RemoteInputShell(
            child: Scaffold(
              body: Row(
                children: [
                  KimFocusable(
                    focusNode: node1,
                    autofocus: true,
                    onActivate: () {},
                    child: const SizedBox(width: 100, height: 40, child: Text('A')),
                  ),
                  const SizedBox(width: 20),
                  KimFocusable(
                    focusNode: node2,
                    onActivate: () {},
                    child: const SizedBox(width: 100, height: 40, child: Text('B')),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(node1.hasFocus, isTrue);

      RemoteInputService.instance.dispatchAction(RemoteAction.right);
      await tester.pump();
      expect(node2.hasFocus, isTrue);

      RemoteInputService.instance.dispatchAction(RemoteAction.left);
      await tester.pump();
      expect(node1.hasFocus, isTrue);
    });

    testWidgets('navigates and closes showDialog route wrapped by MaterialApp.builder',
        (tester) async {
      final ep1 = FocusNode(debugLabel: 'ep1');
      final ep2 = FocusNode(debugLabel: 'ep2');
      addTearDown(ep1.dispose);
      addTearDown(ep2.dispose);
      int picked = 0;

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => RemoteInputShell(
            child: child ?? const SizedBox.shrink(),
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () {
                    showDialog<void>(
                      context: context,
                      builder: (_) => FocusScope(
                        autofocus: true,
                        child: Dialog(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              KimFocusable(
                                focusNode: ep1,
                                onActivate: () => picked = 1,
                                child: const SizedBox(
                                  width: 80,
                                  height: 40,
                                  child: Text('第1集'),
                                ),
                              ),
                              KimFocusable(
                                focusNode: ep2,
                                onActivate: () => picked = 2,
                                child: const SizedBox(
                                  width: 80,
                                  height: 40,
                                  child: Text('第2集'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('第1集'), findsOneWidget);

      // First directional press descends into dialog's first KimFocusable
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(ep1.hasFocus, isTrue);

      // Right arrow moves to second episode inside dialog
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(ep2.hasFocus, isTrue);

      // Gamepad/remote confirm activates ep2
      RemoteInputService.instance.dispatchAction(RemoteAction.confirm);
      await tester.pump();
      expect(picked, 2);

      // Remote back closes the dialog
      RemoteInputService.instance.dispatchAction(RemoteAction.back);
      await tester.pumpAndSettle();
      expect(find.text('第1集'), findsNothing);
    });

    testWidgets('remote search keyboard inputs initials and submits suggestion',
        (tester) async {
      String? result;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => RemoteInputShell(
            child: child ?? const SizedBox.shrink(),
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    result = await showRemoteSearchKeyboardDialog(
                      context,
                      suggestLoader: (q) async => [
                        const SearchSuggestion(
                          title: '她们的罪名',
                          subtitle: '2026 · 国产剧',
                        ),
                      ],
                    );
                  },
                  child: const Text('Search'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Search'));
      await tester.pumpAndSettle();
      expect(find.text('遥控器搜索键盘'), findsOneWidget);

      // Autofocus is on 'A'; confirm appends 'A'
      RemoteInputService.instance.dispatchAction(RemoteAction.confirm);
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();
      expect(find.text('她们的罪名'), findsOneWidget);

      // Tapping suggestion returns the full movie title
      await tester.tap(find.text('她们的罪名'));
      await tester.pumpAndSettle();
      expect(result, '她们的罪名');
    });

    testWidgets('duplicate Back events within 180ms do not pop root route',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => RemoteInputShell(
            child: child ?? const SizedBox.shrink(),
          ),
          home: PopScope(
            canPop: false,
            child: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => showRemoteSearchKeyboardDialog(context),
                    child: const Text('HomeRoot'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('HomeRoot'));
      await tester.pumpAndSettle();
      expect(find.text('遥控器搜索键盘'), findsOneWidget);

      // Simulate WM_APPCOMMAND + Escape/BrowserBack key arriving together
      RemoteInputService.instance.dispatchAction(RemoteAction.back);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      // Dialog closes cleanly and HomeRoot remains intact (never black screen)
      expect(find.text('遥控器搜索键盘'), findsNothing);
      expect(find.text('HomeRoot'), findsOneWidget);
    });

    test('markBackConsumed suppresses cross-isolate bleed Back within guard window', () {
      var backHits = 0;
      bool handler(RemoteAction action, bool isRepeat) {
        if (action == RemoteAction.back) {
          backHits++;
          return true;
        }
        return false;
      }

      RemoteInputService.instance.pushHandler(handler);
      addTearDown(() => RemoteInputService.instance.popHandler(handler));

      RemoteInputService.instance.markBackConsumed();
      RemoteInputService.instance.dispatchAction(RemoteAction.back);
      expect(backHits, 0);
    });
  });
}
