import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/app_controller.dart';
import '../core/models.dart';
import '../core/mpv_player_service.dart';
import '../core/overlay_bridge.dart';
import 'theme.dart';
import 'widgets/window_title_bar.dart';

class PlayerView extends ConsumerStatefulWidget {
  const PlayerView({super.key});

  /// 统一拼接当前播放片名与集数标题（用于无边框顶栏与 OSD 信息层）。
  static String formatPlayingTitle(AppState st) {
    final detail = st.currentDetail;
    final curSource = (detail != null &&
            detail.playSources.isNotEmpty &&
            st.currentSourceIdx < detail.playSources.length)
        ? detail.playSources[st.currentSourceIdx]
        : null;
    final curEp =
        (curSource != null && st.currentEpIdx < curSource.episodes.length)
            ? curSource.episodes[st.currentEpIdx]
            : null;
    final showTitle = detail?.vodName ?? '';
    final epTitle = curEp?.title ??
        (curSource != null && curSource.episodes.length > 1
            ? '第 ${st.currentEpIdx + 1} 集'
            : '');
    var displayTitle = showTitle;
    if (epTitle.isNotEmpty) {
      if (showTitle.isNotEmpty && epTitle.startsWith(showTitle)) {
        displayTitle = epTitle;
      } else if (showTitle.isNotEmpty) {
        displayTitle = '$showTitle - $epTitle';
      } else {
        displayTitle = epTitle;
      }
    }
    return displayTitle.isEmpty ? 'KimBoxTV' : displayTitle;
  }

  @visibleForTesting
  static Widget buildOsdLayer({
    required String topLeft,
    required String topRight,
    required String bottomLeft,
    required String bottomRight,
  }) {
    const osdStyle = TextStyle(
      color: Colors.white,
      fontFamily: 'Consolas',
      fontSize: 17,
      fontWeight: FontWeight.w500,
      height: 1.4,
      shadows: [
        Shadow(color: Color(0xF2000000), blurRadius: 2),
        Shadow(color: Color(0xD9000000), blurRadius: 5),
        Shadow(color: Color(0xE6000000), blurRadius: 3, offset: Offset(0, 1)),
      ],
    );

    return IgnorePointer(
      child: Stack(
        children: [
          Positioned(
            top: 14,
            left: 16,
            right: 110,
            child: Text(
              topLeft,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: osdStyle,
            ),
          ),
          Positioned(top: 14, right: 16, child: Text(topRight, style: osdStyle)),
          Positioned(bottom: 26, left: 16, child: Text(bottomLeft, style: osdStyle)),
          Positioned(bottom: 26, right: 16, child: Text(bottomRight, style: osdStyle)),
        ],
      ),
    );
  }

  @override
  ConsumerState<PlayerView> createState() => _PlayerViewState();
}

class _PlayerViewState extends ConsumerState<PlayerView> {
  final FocusNode _playerFocus = FocusNode();
  final GlobalKey _rootKey = GlobalKey();
  final GlobalKey _stageKey = GlobalKey();
  late final AppController _ctrl;
  late final MpvPlayerService _mpv;
  bool _barsVisible = true;
  bool _hideCursor = false;
  bool _modalOpen = false;
  bool _wasFullscreen = false;
  String? _lastModalHostBoundsSig;
  Timer? _barHideTimer;

  double? _optimisticSeekPos;
  DateTime _optimisticSeekUntil = DateTime.fromMillisecondsSinceEpoch(0);
  double? _optimisticVol;
  DateTime _optimisticVolUntil = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _clockTimer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _ctrl = ref.read(appControllerProvider.notifier);
    _mpv = _ctrl.mpvService;
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !context.mounted) return;
      if (ref.read(appControllerProvider).osdVisible) {
        setState(() => _now = DateTime.now());
      }
    });
    _mpv.onNativeTap = () {
      if (!mounted || !context.mounted) return;
      final cur = ref.read(appControllerProvider);
      if (!cur.playerOpen || _modalOpen) return;
      _playerFocus.requestFocus();
      final nextPaused = !cur.mpv.paused;
      _mpv.playOrPause();
      _showBars(assumePaused: nextPaused);
    };
    _mpv.onNativeDoubleTap = () {
      if (!mounted || !context.mounted) return;
      final cur = ref.read(appControllerProvider);
      if (!cur.playerOpen || _modalOpen) return;
      _ctrl.toggleFullscreen();
    };
    _mpv.onNativeMouseMove = () {
      if (!mounted || !context.mounted) return;
      if (!ref.read(appControllerProvider).playerOpen) return;
      _showBars();
    };
    _mpv.onVideoReady = () {
      if (!mounted || !context.mounted) return;
      setState(() {});
    };
    _mpv.onControlAction = _handleControlAction;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _playerFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _barHideTimer?.cancel();
    _clockTimer?.cancel();
    _mpv.onNativeTap = null;
    _mpv.onNativeDoubleTap = null;
    _mpv.onNativeMouseMove = null;
    _mpv.onVideoReady = null;
    _mpv.onControlAction = null;
    unawaited(_mpv.hideControls());
    unawaited(_mpv.clearNativeOverlays());
    unawaited(_mpv.setNativeViewport(visible: false));
    unawaited(_ctrl.closeNativeModal());
    _playerFocus.dispose();
    super.dispose();
  }

  void _handleControlAction(String action, double value) {
    if (!mounted || !context.mounted) return;
    switch (action) {
      case 'home':
        unawaited(_ctrl.closePlayer());
      case 'episodes':
        unawaited(_openEpisodesModal());
      case 'settings':
        unawaited(_openSettingsModal());
      case 'prev':
        _ctrl.playPrevEpisode();
      case 'next':
        _ctrl.playNextEpisode();
      case 'seekBy':
        unawaited(_ctrl.seekBy(value));
      case 'seek':
        _optimisticSeekPos = value;
        _optimisticSeekUntil =
            DateTime.now().add(const Duration(milliseconds: 900));
        _showBars();
      case 'togglePause':
        _showBars(assumePaused: value > 0.5);
      case 'toggleMute':
        unawaited(_mpv.toggleMute());
        _showBars();
      case 'volume':
        _optimisticVol = value;
        _optimisticVolUntil =
            DateTime.now().add(const Duration(milliseconds: 900));
        _showBars();
      case 'markIntro':
        _ctrl.markIntro();
      case 'clearIntro':
        _ctrl.clearShowMark('intro');
      case 'markOutro':
        _ctrl.markOutro();
      case 'clearOutro':
        _ctrl.clearShowMark('outro');
      case 'speed':
        _ctrl.showToast('倍速 ${value}x', 1200);
      case 'reload':
        unawaited(_ctrl.reloadCurrentEpisode());
      case 'toggleAdDebug':
        _ctrl.toggleAdDebug();
      case 'toggleFavorite':
        _ctrl.toggleCurrentFavorite();
      case 'toggleOsd':
        _ctrl.toggleOsd();
      case 'toggleFullscreen':
        unawaited(_ctrl.toggleFullscreen());
      case 'noDurationToast':
        _ctrl.showToast('该流未提供时长，暂不支持拖动进度', 3000);
    }
  }

  void _showBars({bool? assumePaused}) {
    _barHideTimer?.cancel();
    if (!_barsVisible || _hideCursor) {
      setState(() {
        _barsVisible = true;
        _hideCursor = false;
      });
    }
    if (!mounted || !context.mounted) return;
    final st = ref.read(appControllerProvider);
    final paused = assumePaused ?? st.mpv.paused;
    if (st.isFullscreen && !paused) {
      _barHideTimer = Timer(const Duration(milliseconds: 2500), () {
        if (!mounted || !context.mounted) return;
        final cur = ref.read(appControllerProvider);
        if (!cur.isFullscreen ||
            cur.mpv.paused ||
            _modalOpen ||
            _mpv.isNativeMenuVisible) {
          return;
        }
        setState(() {
          _barsVisible = false;
          _hideCursor = true;
        });
        unawaited(_mpv.hideNativeTooltip());
        unawaited(_mpv.hideNativeMenu());
      });
    }
  }

  void _resetBarsVisible() {
    _barHideTimer?.cancel();
    if (!_barsVisible || _hideCursor) {
      setState(() {
        _barsVisible = true;
        _hideCursor = false;
      });
    }
  }

  Future<void> _openEpisodesModal() async {
    if (_modalOpen || !mounted || !context.mounted) return;
    final st = ref.read(appControllerProvider);
    final detail = st.currentDetail;
    if (detail == null) {
      _ctrl.showToast('正在获取选集信息，请稍候…', 1800);
      return;
    }
    _modalOpen = true;
    _barHideTimer?.cancel();
    unawaited(_mpv.hideNativeTooltip());
    unawaited(_mpv.hideNativeMenu());
    try {
      final mq = MediaQuery.sizeOf(context);
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final width = math.min(
        mq.width - 48,
        math.max(1020.0, math.min(1640.0, mq.width * 0.84)),
      );
      final height = math.min(
        mq.height - 48,
        math.max(660.0, math.min(980.0, mq.height * 0.86)),
      );
      final item = VideoItem(
        vodId: detail.vodId,
        vodName: detail.vodName,
        vodPic: detail.vodPic,
        vodRemarks: detail.vodRemarks,
        siteKey: detail.siteKey,
        siteName: _ctrl.siteNameOf(detail.siteKey),
      );
      await _ctrl.openNativeModal(
        'episodes',
        payload: {
          'item': OverlayBridgeCodec.encodeVideoItem(item),
          'detail': OverlayBridgeCodec.encodeDetail(detail),
        },
        width: width,
        height: height,
        dpr: dpr,
      );
    } finally {
      _modalOpen = false;
      _lastModalHostBoundsSig = null;
      _mpv.invalidateControlsCache();
      if (mounted && context.mounted) {
        _playerFocus.requestFocus();
        _showBars();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && context.mounted) {
            _syncNativeStage(ref.read(appControllerProvider), _ctrl);
          }
        });
      }
    }
  }

  Future<void> _openSettingsModal() async {
    if (_modalOpen || !mounted || !context.mounted) return;
    _modalOpen = true;
    _barHideTimer?.cancel();
    unawaited(_mpv.hideNativeTooltip());
    unawaited(_mpv.hideNativeMenu());
    try {
      final mq = MediaQuery.sizeOf(context);
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final width = math.min(mq.width - 48, 700.0);
      final height = math.min(mq.height - 48, 380.0);
      await _ctrl.openNativeModal(
        'settings',
        width: width,
        height: height,
        dpr: dpr,
      );
    } finally {
      _modalOpen = false;
      _lastModalHostBoundsSig = null;
      _mpv.invalidateControlsCache();
      if (mounted && context.mounted) {
        _playerFocus.requestFocus();
        _showBars();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && context.mounted) {
            _syncNativeStage(ref.read(appControllerProvider), _ctrl);
          }
        });
      }
    }
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    final isDown = event is KeyDownEvent;
    final isRepeat = event is KeyRepeatEvent;
    if (!isDown && !isRepeat) return KeyEventResult.ignored;
    if (_modalOpen || ModalRoute.of(context)?.isCurrent == false) {
      return KeyEventResult.ignored;
    }

    final ctrl = ref.read(appControllerProvider.notifier);
    final st = ref.read(appControllerProvider);
    final k = event.logicalKey;

    if (k == LogicalKeyboardKey.arrowRight) {
      final dur = st.mpv.duration;
      final now = DateTime.now();
      final basePos =
          (_optimisticSeekPos != null && now.isBefore(_optimisticSeekUntil))
              ? _optimisticSeekPos!
              : st.mpv.position;
      var target = basePos + 10;
      if (dur > 0) target = target.clamp(0.0, dur);
      _optimisticSeekPos = target;
      _optimisticSeekUntil = now.add(const Duration(milliseconds: 1200));
      ctrl.mpvService.seekAbsolute(target);
      _showBars();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowLeft) {
      final now = DateTime.now();
      final basePos =
          (_optimisticSeekPos != null && now.isBefore(_optimisticSeekUntil))
              ? _optimisticSeekPos!
              : st.mpv.position;
      final target = (basePos - 10).clamp(0.0, double.infinity);
      _optimisticSeekPos = target;
      _optimisticSeekUntil = now.add(const Duration(milliseconds: 1200));
      ctrl.mpvService.seekAbsolute(target);
      _showBars();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp) {
      final now = DateTime.now();
      final baseVol =
          (_optimisticVol != null && now.isBefore(_optimisticVolUntil))
              ? _optimisticVol!
              : st.mpv.volume;
      final target = (baseVol + 5).clamp(0.0, 100.0);
      _optimisticVol = target;
      _optimisticVolUntil = now.add(const Duration(milliseconds: 1200));
      ctrl.mpvService.setVolume(target);
      _showBars();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowDown) {
      final now = DateTime.now();
      final baseVol =
          (_optimisticVol != null && now.isBefore(_optimisticVolUntil))
              ? _optimisticVol!
              : st.mpv.volume;
      final target = (baseVol - 5).clamp(0.0, 100.0);
      _optimisticVol = target;
      _optimisticVolUntil = now.add(const Duration(milliseconds: 1200));
      ctrl.mpvService.setVolume(target);
      _showBars();
      return KeyEventResult.handled;
    }

    if (!isDown) return KeyEventResult.ignored;

    if (k == LogicalKeyboardKey.space) {
      final nextPaused = !st.mpv.paused;
      ctrl.mpvService.playOrPause();
      _showBars(assumePaused: nextPaused);
      return KeyEventResult.handled;
    }
    final hw = HardwareKeyboard.instance;
    final hasModifier =
        hw.isControlPressed || hw.isAltPressed || hw.isMetaPressed;
    if (!hasModifier && k == LogicalKeyboardKey.keyE) {
      unawaited(_openEpisodesModal());
      return KeyEventResult.handled;
    }
    if (!hasModifier && k == LogicalKeyboardKey.keyS) {
      unawaited(_openSettingsModal());
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyF) {
      ctrl.toggleFullscreen();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyI) {
      ctrl.toggleOsd();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyD) {
      ctrl.toggleAdDebug();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.escape) {
      if (_mpv.isNativeMenuVisible) {
        unawaited(_mpv.hideNativeMenu());
        _showBars();
        return KeyEventResult.handled;
      }
      if (st.isFullscreen) {
        ctrl.setFullscreen(false);
      } else {
        ctrl.closePlayer();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(appControllerProvider);
    final ctrl = ref.read(appControllerProvider.notifier);

    final enteredFullscreen = !_wasFullscreen && st.isFullscreen;
    _wasFullscreen = st.isFullscreen;

    if (!st.isFullscreen && (!_barsVisible || _hideCursor)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _resetBarsVisible();
      });
    } else if (enteredFullscreen ||
        (st.isFullscreen &&
            !st.mpv.paused &&
            _barsVisible &&
            !_modalOpen &&
            (_barHideTimer == null || !_barHideTimer!.isActive))) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && context.mounted) _showBars();
      });
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && context.mounted) {
        _syncNativeStage(ref.read(appControllerProvider), ctrl);
      }
    });

    return Focus(
      focusNode: _playerFocus,
      autofocus: true,
      onKeyEvent: _handleKey,
      child: MouseRegion(
        cursor: (st.isFullscreen && _hideCursor)
            ? SystemMouseCursors.none
            : MouseCursor.defer,
        onHover: (_) => _showBars(),
        child: Container(
          key: _rootKey,
          color: Colors.black,
          child: Column(
            children: [
              if (!st.isFullscreen)
                KimWindowTitleBar(
                  title: PlayerView.formatPlayingTitle(st),
                  playerStyle: true,
                  alwaysOnTop: st.alwaysOnTop,
                  onToggleAlwaysOnTop: ctrl.toggleAlwaysOnTop,
                  onBack: ctrl.closePlayer,
                ),
              // 主舞台（视频由原生 host_hwnd_ 直出；加载期显示黑底与中心提示）
              Expanded(
                child: Stack(
                  key: _stageKey,
                  fit: StackFit.expand,
                  children: [
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        _playerFocus.requestFocus();
                        final nextPaused = !st.mpv.paused;
                        ctrl.mpvService.playOrPause();
                        _showBars(assumePaused: nextPaused);
                      },
                      onDoubleTap: () => ctrl.toggleFullscreen(),
                      child: const ColoredBox(color: Colors.black),
                    ),
                    if (st.toastText != null &&
                        st.toastText!.isNotEmpty &&
                        !ctrl.mpvService.isVideoReady)
                      IgnorePointer(
                        child: Center(
                          child: Container(
                            constraints: BoxConstraints(
                              maxWidth:
                                  MediaQuery.of(context).size.width * 0.7,
                            ),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 20, vertical: 12),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.78),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: KimTheme.border),
                            ),
                            child: Text(
                              st.toastText!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Color(0xFFE6EDF3),
                                fontSize: 14,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              // 非全屏态底部预留 54px 实底停靠槽位，由 controls_hwnd_ 原生独立分层渲染
              if (!st.isFullscreen) const SizedBox(height: 54),
            ],
          ),
        ),
      ),
    );
  }

  void _syncNativeStage(AppState st, AppController ctrl) {
    final mpv = ctrl.mpvService;
    final dpr = MediaQuery.devicePixelRatioOf(context);

    final rootBox = _rootKey.currentContext?.findRenderObject() as RenderBox?;
    if (st.playerOpen && rootBox != null && rootBox.hasSize) {
      final rootOrigin = rootBox.localToGlobal(Offset.zero);
      const barH = 54.0;
      final barRect = Rect.fromLTWH(
        rootOrigin.dx * dpr,
        (rootOrigin.dy + rootBox.size.height - barH) * dpr,
        rootBox.size.width * dpr,
        barH * dpr,
      );
      final showControls = st.isFullscreen ? _barsVisible : true;
      unawaited(mpv.setControlsLayout(
        physicalRect: barRect,
        dpr: dpr,
        visible: showControls,
        fullscreenFloating: st.isFullscreen,
      ));

      final detail = st.currentDetail;
      final totalEps = (detail != null &&
              detail.playSources.isNotEmpty &&
              st.currentSourceIdx < detail.playSources.length)
          ? detail.playSources[st.currentSourceIdx].episodes.length
          : 0;
      unawaited(mpv.setControlsState(
        position: st.mpv.position,
        duration: st.mpv.duration,
        cacheDuration: st.mpv.cacheDuration,
        paused: st.mpv.paused,
        volume: st.mpv.volume,
        muted: st.mpv.muted,
        speed: st.mpv.speed,
        canPrev: totalEps > 0 && st.currentEpIdx > 0,
        canNext: totalEps > 0 && st.currentEpIdx < totalEps - 1,
        introSec: st.showMark.intro,
        outroSec: st.showMark.outro,
        favorited: detail?.favorited ?? false,
        osdVisible: st.osdVisible,
        adDebugVisible: st.adDebugVisible,
        isFullscreen: st.isFullscreen,
        playbackStarted: mpv.isPlaybackStarted,
      ));
    } else {
      unawaited(mpv.hideControls());
    }

    if (_modalOpen && rootBox != null && rootBox.hasSize) {
      final rootOrigin = rootBox.localToGlobal(Offset.zero);
      final modalSig =
          '${rootOrigin.dx.round()},${rootOrigin.dy.round()},${rootBox.size.width.round()},${rootBox.size.height.round()},${dpr.toStringAsFixed(2)}';
      if (_lastModalHostBoundsSig != modalSig) {
        _lastModalHostBoundsSig = modalSig;
        unawaited(ctrl.modalBridge.updateHostBounds(dpr));
      }
    } else if (!_modalOpen) {
      _lastModalHostBoundsSig = null;
    }

    final stageBox = _stageKey.currentContext?.findRenderObject() as RenderBox?;
    final showNative = st.playerOpen &&
        mpv.isPlaybackStarted &&
        stageBox != null &&
        stageBox.hasSize &&
        stageBox.size.width > 1 &&
        stageBox.size.height > 1;

    if (!showNative) {
      unawaited(mpv.setNativeViewport(visible: false));
      return;
    }

    final origin = stageBox.localToGlobal(Offset.zero);
    final rect = Rect.fromLTWH(
      origin.dx * dpr,
      origin.dy * dpr,
      stageBox.size.width * dpr,
      stageBox.size.height * dpr,
    );
    unawaited(mpv.setNativeViewport(
      physicalRect: rect,
      visible: true,
      hideCursor: st.isFullscreen && _hideCursor,
    ));

    if (st.osdVisible) {
      final osd = _composeOsdStrings(st, ctrl);
      unawaited(mpv.setNativeOsdOverlay(
        1,
        MpvPlayerService.buildNativeOsdAss(
          topLeft: osd.topLeft,
          topRight: osd.topRight,
          bottomLeft: osd.bottomLeft,
          bottomRight: osd.bottomRight,
        ),
      ));
    } else {
      unawaited(mpv.setNativeOsdOverlay(1, ''));
    }

    final toast = st.toastText ?? '';
    unawaited(mpv.setNativeOsdOverlay(
      2,
      toast.isNotEmpty ? MpvPlayerService.buildNativeToastAss(toast) : '',
    ));

    if (st.adDebugVisible) {
      unawaited(mpv.setNativeOsdOverlay(
        3,
        MpvPlayerService.buildNativeAdDebugAss(_composeAdDebugLines(st)),
      ));
    } else {
      unawaited(mpv.setNativeOsdOverlay(3, ''));
    }
  }

  ({String topLeft, String topRight, String bottomLeft, String bottomRight})
      _composeOsdStrings(AppState st, AppController ctrl) {
    final detail = st.currentDetail;
    final curSource = (detail != null &&
            detail.playSources.isNotEmpty &&
            st.currentSourceIdx < detail.playSources.length)
        ? detail.playSources[st.currentSourceIdx]
        : null;
    final displayTitle = PlayerView.formatPlayingTitle(st);

    final siteLabel = ctrl.siteNameOf(st.playingSiteKey);
    final lineLabel = curSource?.sourceName ??
        ((detail?.playSources.length ?? 0) > 1
            ? '线路 ${st.currentSourceIdx + 1}'
            : '');
    final metaLine =
        [siteLabel, lineLabel].where((s) => s.isNotEmpty).join(' · ');
    final meta = st.mpvMeta;
    final srcRes = (st.mpv.width > 0 && st.mpv.height > 0)
        ? '${st.mpv.width} × ${st.mpv.height}'
        : '分辨率未知';
    final renderTag = meta.renderBackend != 'unknown'
        ? ' · ${meta.renderBackendLabel}'
        : '';
    final hwTag = (meta.hwdecCurrent.isNotEmpty && meta.hwdecCurrent != 'no')
        ? ' · ${meta.hwdecCurrent}'
        : '';
    final resLine = '$srcRes$renderTag$hwTag';
    final tlText =
        '$displayTitle\n${metaLine.isNotEmpty ? '$metaLine\n' : ''}$resLine';

    final t = _now.toLocal();
    final clock =
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';

    final durStr = st.mpv.duration > 0
        ? AppController.fmtTime(st.mpv.duration)
        : '--:--';
    final timeStr = '${AppController.fmtTime(st.mpv.position)} / $durStr';

    String fmtSpeed(double bps) {
      if (!(bps > 0)) return '';
      final mb = bps / 1024 / 1024;
      if (mb >= 1) return '${mb.toStringAsFixed(1)} MB/s';
      return '${(bps / 1024).round()} KB/s';
    }

    final brParts = [
      fmtSpeed(st.mpv.cacheSpeed),
      if (st.mpv.cacheDuration > 0)
        '缓冲 ${st.mpv.cacheDuration.toStringAsFixed(1)}s',
      if ((st.mpv.speed - 1).abs() > 0.01) '${st.mpv.speed.toStringAsFixed(2)}x',
    ].where((s) => s.isNotEmpty).join('  ');

    return (
      topLeft: tlText,
      topRight: clock,
      bottomLeft: timeStr,
      bottomRight: brParts,
    );
  }

  List<String> _composeAdDebugLines(AppState st) {
    final meta = st.mpvMeta;
    final hw = (meta.hwdecCurrent.isNotEmpty && meta.hwdecCurrent != 'no')
        ? meta.hwdecCurrent
        : '软解（CPU）';
    final sizeStr = (meta.width > 0 && meta.height > 0)
        ? '${meta.width}x${meta.height}'
        : '未加载';
    final lines = <String>[
      '🐞 广告调试（再按 D 关闭）',
      meta.running
          ? '渲染 ${meta.renderBackendLabel} ｜ 解码 $hw ｜ $sizeStr ｜ 丢帧 ${meta.dropped}'
          : '渲染 ${meta.renderBackendLabel} ｜ 尚未播放',
    ];
    final d = st.adDebug;
    if (d == null) {
      lines.add('（尚未播放）');
      return lines;
    }
    if (d.title.isNotEmpty) lines.add('剧集 ${d.title}');
    final modeDesc = d.cut
        ? '剪辑：剔除 ${d.cuts.length} 段 / ${d.removed.round()}s'
        : (!d.proxy
            ? '直连播放（未做广告处理）'
            : (d.wantCut ? '未改动列表（无广告）' : '跳过：播到自动跳走'));
    lines.add(
        '方式 $modeDesc ｜ 片长 ${d.duration > 0 ? AppController.fmtAd(d.duration) : '--'}');
    if (d.ranges.isNotEmpty) {
      for (var i = 0; i < d.ranges.length; i++) {
        final r = d.ranges[i];
        lines.add(
            '#${i + 1} ${AppController.fmtAd(r.start)}-${AppController.fmtAd(r.end)} -> ${r.isTail ? '结尾' : AppController.fmtAd(r.target)}');
      }
    } else if (d.cut) {
      for (var i = 0; i < d.cuts.length; i++) {
        final c = d.cuts[i];
        lines.add(
            '#${i + 1} 已删 ${AppController.fmtAd(c.start)}-${AppController.fmtAd(c.end)} (${(c.end - c.start).toStringAsFixed(1)}s)');
      }
    } else {
      lines.add('未检测到广告区间');
    }
    if (d.chunks.isNotEmpty) {
      final summary = List.generate(d.chunks.length, (i) {
        final c = d.chunks[i];
        return '$i:${c.d.toStringAsFixed(0)}s/${c.n}${c.ad ? '★' : ''}';
      }).take(14).join('  ');
      lines.add('分块 $summary${d.chunks.length > 14 ? ' ...' : ''}');
    }
    var foot = d.cut ? '剪辑模式：列表已无广告' : '不在广告区间';
    if (st.adHitIndex >= 0 && st.adHitIndex < d.ranges.length) {
      foot =
          '命中 #${st.adHitIndex + 1} -> ${AppController.fmtAd(d.ranges[st.adHitIndex].target)}';
    }
    if (st.adSkipLocked) foot += '（等待跳转生效）';
    lines.add('${AppController.fmtAd(st.mpv.position)} · $foot');
    return lines;
  }
}
