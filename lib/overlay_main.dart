import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/app_controller.dart';
import 'core/modal_actions.dart';
import 'core/models.dart';
import 'core/overlay_bridge.dart';
import 'ui/theme.dart';
import 'ui/widgets/player_settings_dialog.dart';
import 'ui/widgets/update_dialog.dart';
import 'ui/widgets/vod_detail_dialog.dart';

final overlayProxyProvider =
    StateNotifierProvider<OverlayAppControllerProxy, AppState>(
  (_) => OverlayAppControllerProxy(),
);

@pragma('vm:entry-point')
void overlayMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    ProviderScope(
      overrides: [
        modalStateProvider.overrideWith((ref) => ref.watch(overlayProxyProvider)),
        modalActionsProvider
            .overrideWith((ref) => ref.read(overlayProxyProvider.notifier)),
      ],
      child: const _OverlayApp(),
    ),
  );
}

class _OverlayApp extends StatelessWidget {
  const _OverlayApp();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'KimBoxTV Overlay',
      debugShowCheckedModeBanner: false,
      theme: KimTheme.buildTheme(),
      home: const _OverlayHostPage(),
    );
  }
}

class _OverlayHostPage extends ConsumerStatefulWidget {
  const _OverlayHostPage();

  @override
  ConsumerState<_OverlayHostPage> createState() => _OverlayHostPageState();
}

class _OverlayHostPageState extends ConsumerState<_OverlayHostPage> {
  final FocusNode _rootFocus = FocusNode();
  final GlobalKey _measureKey = GlobalKey();
  String _kind = '';
  int _sessionId = 0;
  VideoItem? _episodeItem;
  VideoDetail? _episodeDetail;
  double? _lastReportedW;
  double? _lastReportedH;

  @override
  void initState() {
    super.initState();
    ref.read(overlayProxyProvider.notifier).attachBridge(
          onOpen: _handleOpen,
          onClose: _handleClose,
        );
  }

  @override
  void dispose() {
    _rootFocus.dispose();
    super.dispose();
  }

  void _handleOpen(String kind, Map<String, dynamic> payload) {
    setState(() {
      _kind = kind;
      ++_sessionId;
      _lastReportedW = null;
      _lastReportedH = null;
      if (kind == 'episodes') {
        _episodeItem = payload['item'] is Map
            ? OverlayBridgeCodec.decodeVideoItem(
                Map<String, dynamic>.from(payload['item'] as Map))
            : null;
        _episodeDetail = payload['detail'] is Map
            ? OverlayBridgeCodec.decodeDetail(
                Map<String, dynamic>.from(payload['detail'] as Map))
            : null;
      } else {
        _episodeItem = null;
        _episodeDetail = null;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _rootFocus.requestFocus();
    });
  }

  void _handleClose() {
    if (!mounted) return;
    setState(() {
      _kind = '';
      _episodeItem = null;
      _episodeDetail = null;
      _lastReportedW = null;
      _lastReportedH = null;
    });
  }

  void _dismiss() {
    unawaited(ref.read(overlayProxyProvider.notifier).dismissModal());
  }

  void _scheduleMeasureResize() {
    if (_kind != 'settings' && _kind != 'update') return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _measureKey.currentContext;
      final box = ctx?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      final w = _kind == 'update' ? 520.0 : 700.0;
      final h = box.size.height.clamp(220.0, 720.0);
      if (_lastReportedW == null ||
          (_lastReportedW! - w).abs() > 2 ||
          (_lastReportedH! - h).abs() > 2) {
        _lastReportedW = w;
        _lastReportedH = h;
        unawaited(ref.read(overlayProxyProvider.notifier).resizeSelf(w, h));
      }
    });
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final hw = HardwareKeyboard.instance;
    if (hw.isControlPressed || hw.isAltPressed || hw.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _dismiss();
      return KeyEventResult.handled;
    }
    if (_kind == 'episodes' && event.logicalKey == LogicalKeyboardKey.keyE) {
      _dismiss();
      return KeyEventResult.handled;
    }
    if (_kind == 'settings' && event.logicalKey == LogicalKeyboardKey.keyS) {
      _dismiss();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    Widget content;
    if (_kind == 'episodes' && _episodeItem != null) {
      content = VodDetailCard(
        key: ValueKey('episodes_$_sessionId'),
        item: _episodeItem!,
        preloadedDetail: _episodeDetail,
        playbackMode: true,
        embeddedInWindow: true,
        onClose: _dismiss,
      );
    } else if (_kind == 'settings') {
      content = SingleChildScrollView(
        child: Container(
          key: _measureKey,
          child: PlayerSettingsCard(
            key: ValueKey('settings_$_sessionId'),
            embeddedInWindow: true,
            onClose: _dismiss,
          ),
        ),
      );
      _scheduleMeasureResize();
    } else if (_kind == 'update') {
      content = SingleChildScrollView(
        child: Container(
          key: _measureKey,
          child: UpdateAvailableCard(
            key: ValueKey('update_$_sessionId'),
            embeddedInWindow: true,
            onClose: _dismiss,
          ),
        ),
      );
      _scheduleMeasureResize();
    } else {
      content = const ColoredBox(color: KimTheme.toolbarBg);
    }

    return Focus(
      focusNode: _rootFocus,
      autofocus: true,
      onKeyEvent: _handleKey,
      child: Scaffold(
        backgroundColor: KimTheme.toolbarBg,
        body: content,
      ),
    );
  }
}
