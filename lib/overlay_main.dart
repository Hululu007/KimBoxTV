import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/app_controller.dart';
import 'core/modal_actions.dart';
import 'core/models.dart';
import 'core/overlay_bridge.dart';
import 'core/remote_input_service.dart';
import 'ui/theme.dart';
import 'ui/widgets/ad_debug_card.dart';
import 'ui/widgets/common_widgets.dart';
import 'ui/widgets/player_settings_dialog.dart';
import 'ui/widgets/update_dialog.dart';
import 'ui/widgets/vod_detail_dialog.dart';

final overlayProxyProvider =
    StateNotifierProvider<OverlayAppControllerProxy, AppState>(
  (_) => OverlayAppControllerProxy(),
);

void runOverlayApp() {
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

final GlobalKey<NavigatorState> _overlayNavigatorKey =
    GlobalKey<NavigatorState>();

class _OverlayApp extends StatelessWidget {
  const _OverlayApp();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _overlayNavigatorKey,
      title: 'KimBoxTV Overlay',
      debugShowCheckedModeBanner: false,
      theme: KimTheme.buildTheme(),
      builder: (context, child) => RemoteInputShell(
        child: child ?? const SizedBox.shrink(),
      ),
      home: const OverlayHostPage(),
    );
  }
}

class OverlayHostPage extends ConsumerStatefulWidget {
  const OverlayHostPage({super.key});

  @override
  ConsumerState<OverlayHostPage> createState() => _OverlayHostPageState();
}

class _OverlayHostPageState extends ConsumerState<OverlayHostPage> {
  final FocusScopeNode _rootFocus = FocusScopeNode(debugLabel: 'OverlayRoot');
  final GlobalKey _measureKey = GlobalKey();
  String _kind = '';
  int _sessionId = 0;
  VideoItem? _episodeItem;
  VideoDetail? _episodeDetail;
  double? _lastReportedW;
  double? _lastReportedH;
  bool _modalReadySent = false;

  @override
  void initState() {
    super.initState();
    RemoteInputService.instance.pushHandler(_handleRemoteAction);
    ref.read(overlayProxyProvider.notifier).attachBridge(
          onOpen: _handleOpen,
          onClose: _handleClose,
        );
  }

  @override
  void dispose() {
    RemoteInputService.instance.popHandler(_handleRemoteAction);
    _rootFocus.dispose();
    super.dispose();
  }

  void _popChildRoutes() {
    final nav = _overlayNavigatorKey.currentState;
    if (nav != null && nav.canPop()) {
      nav.popUntil((route) => route.isFirst);
    }
  }

  bool _handleRemoteAction(RemoteAction action, bool isRepeat) {
    if (isRepeat) return false;
    if (_kind.isEmpty) return false;
    if (action == RemoteAction.back) {
      final nav = _overlayNavigatorKey.currentState ??
          (FocusManager.instance.primaryFocus?.context != null
              ? Navigator.maybeOf(FocusManager.instance.primaryFocus!.context!)
              : null);
      if (nav != null && nav.canPop()) {
        nav.maybePop();
        return true;
      }
      _dismiss();
      return true;
    }
    if (_kind == 'episodes' &&
        (action == RemoteAction.episodes || action == RemoteAction.menu)) {
      _popChildRoutes();
      _dismiss();
      return true;
    }
    if (_kind == 'settings' && action == RemoteAction.settings) {
      _popChildRoutes();
      _dismiss();
      return true;
    }
    return false;
  }

  void _handleOpen(String kind, Map<String, dynamic> payload) {
    _popChildRoutes();
    setState(() {
      _kind = kind;
      ++_sessionId;
      _lastReportedW = null;
      _lastReportedH = null;
      _modalReadySent = false;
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
    _popChildRoutes();
    setState(() {
      _kind = '';
      _episodeItem = null;
      _episodeDetail = null;
      _lastReportedW = null;
      _lastReportedH = null;
      _modalReadySent = false;
    });
  }

  void _dismiss() {
    unawaited(ref.read(overlayProxyProvider.notifier).dismissModal());
  }

  void _scheduleMeasureResize() {
    if (_kind != 'settings' && _kind != 'update' && _kind != 'adDebug') return;
    final session = _sessionId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || session != _sessionId) return;
      final ctx = _measureKey.currentContext;
      final box = ctx?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      final w = _kind == 'update'
          ? 520.0
          : (_kind == 'adDebug' ? 450.0 : 700.0);
      final h = box.size.height.clamp(200.0, 680.0);
      final proxy = ref.read(overlayProxyProvider.notifier);
      if (!_modalReadySent) {
        _modalReadySent = true;
        _lastReportedW = w;
        _lastReportedH = h;
        unawaited(proxy.modalReady(width: w, height: h));
      } else if (_lastReportedW == null ||
          (_lastReportedW! - w).abs() > 2 ||
          (_lastReportedH! - h).abs() > 2) {
        _lastReportedW = w;
        _lastReportedH = h;
        unawaited(proxy.resizeSelf(w, h));
      }
    });
  }

  void _scheduleEpisodesReady() {
    if (_modalReadySent) return;
    final session = _sessionId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || session != _sessionId || _modalReadySent) return;
      _modalReadySent = true;
      unawaited(ref.read(overlayProxyProvider.notifier).modalReady());
    });
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final hw = HardwareKeyboard.instance;
    if (hw.isControlPressed || hw.isAltPressed || hw.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    if (RemoteInputService.isBackKey(event.logicalKey)) {
      if (RemoteInputService.instance.consumeBackGuard()) {
        _dismiss();
      }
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
    if (_kind == 'adDebug' && event.logicalKey == LogicalKeyboardKey.keyD) {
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
      _scheduleEpisodesReady();
    } else if (_kind == 'settings') {
      content = OverflowBox(
        minWidth: 0,
        maxWidth: 700,
        minHeight: 0,
        maxHeight: 720,
        alignment: Alignment.topCenter,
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
      content = OverflowBox(
        minWidth: 0,
        maxWidth: 520,
        minHeight: 0,
        maxHeight: 720,
        alignment: Alignment.topCenter,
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
    } else if (_kind == 'adDebug') {
      content = OverflowBox(
        minWidth: 0,
        maxWidth: 450,
        minHeight: 0,
        maxHeight: 680,
        alignment: Alignment.topLeft,
        child: NotificationListener<SizeChangedLayoutNotification>(
          onNotification: (_) {
            _scheduleMeasureResize();
            return true;
          },
          child: SizeChangedLayoutNotifier(
            child: SizedBox(
              key: _measureKey,
              width: 450,
              child: AdDebugCard(
                key: ValueKey('adDebug_$_sessionId'),
                onClose: _dismiss,
              ),
            ),
          ),
        ),
      );
      _scheduleMeasureResize();
    } else {
      content = const ColoredBox(color: KimTheme.toolbarBg);
    }

    return FocusScope(
      node: _rootFocus,
      autofocus: true,
      onKeyEvent: _handleKey,
      child: Scaffold(
        backgroundColor: KimTheme.toolbarBg,
        body: Stack(
          fit: StackFit.expand,
          children: [
            content,
            if (_kind.isNotEmpty)
              Positioned.fill(
                child: Consumer(
                  builder: (context, ref, _) {
                    final toastText = ref.watch(
                      overlayProxyProvider.select((s) => s.toastText),
                    );
                    return GlobalToastOverlay(
                      text: toastText,
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      maxWidth: 660,
                      borderColor: Colors.white.withValues(alpha: 0.28),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
