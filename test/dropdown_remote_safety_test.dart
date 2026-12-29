import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kimbox_tv/core/remote_input_service.dart';
import 'package:kimbox_tv/ui/theme.dart';
import 'package:kimbox_tv/ui/widgets/common_widgets.dart';

void main() {
  setUp(() {
    RemoteInputService.instance.resetForTest();
  });

  tearDown(() {
    RemoteInputService.instance.resetForTest();
  });

  Widget buildHarness({
    required ValueChanged<int?> onChanged,
    int initialValue = 120,
  }) {
    var current = initialValue;
    return MaterialApp(
      theme: KimTheme.buildTheme(),
      builder: (context, child) => RemoteInputShell(
        child: child ?? const SizedBox.shrink(),
      ),
      home: StatefulBuilder(
        builder: (context, setState) {
          return Scaffold(
            body: Center(
              child: KimDropdown<int>(
                value: current,
                items: const [
                  KimSelectItem(value: 120, label: '2 分钟（120 秒，默认）'),
                  KimSelectItem(value: 240, label: '4 分钟（240 秒）'),
                  KimSelectItem(value: 600, label: '10 分钟（600 秒）'),
                ],
                onChanged: (v) {
                  if (v != null) {
                    setState(() => current = v);
                    onChanged(v);
                  }
                },
              ),
            ),
          );
        },
      ),
    );
  }

  testWidgets(
      'rapid double confirm on KimDropdown menu item does not pop root route',
      (tester) async {
    final selected = <int?>[];
    await tester.pumpWidget(buildHarness(onChanged: selected.add));
    await tester.pumpAndSettle();

    // Focus the dropdown via Tab/ArrowDown and open it with Enter.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.text('10 分钟（600 秒）'), findsOneWidget);

    // Move to the 3rd option (600s).
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();

    // Simulate remote double-press / key bounce during the popup menu's 200ms
    // reverse fade-out transition.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 30));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 30));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    // Value updated and root page is STILL mounted (never popped to black).
    expect(selected, isNotEmpty);
    expect(find.byType(Scaffold), findsOneWidget);
    expect(find.byType(KimDropdown<int>), findsOneWidget);
  });

  testWidgets(
      'rapid double confirm on KimDropdown trigger does not stack two menus',
      (tester) async {
    await tester.pumpWidget(buildHarness(onChanged: (_) {}));
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    // Press Escape once: should close the single menu route cleanly.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.byType(Scaffold), findsOneWidget);
    expect(find.text('4 分钟（240 秒）'), findsNothing);
  });

  testWidgets(
      'back key closes open KimDropdown menu without popping root route',
      (tester) async {
    await tester.pumpWidget(buildHarness(onChanged: (_) {}));
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('10 分钟（600 秒）'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.byType(Scaffold), findsOneWidget);
    expect(find.text('10 分钟（600 秒）'), findsNothing);
  });
}
