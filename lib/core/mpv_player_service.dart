import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show VoidCallback, visibleForTesting;
import 'package:flutter/services.dart';
import 'playback_network.dart';

class MpvTrackItem {
  final String type; // 'sub' | 'audio' | 'video'
  final String id;
  final String title;
  final String lang;
  final String codec;
  final bool external;

  const MpvTrackItem({
    required this.type,
    required this.id,
    required this.title,
    required this.lang,
    required this.codec,
    required this.external,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MpvTrackItem &&
          type == other.type &&
          id == other.id &&
          title == other.title &&
          lang == other.lang &&
          codec == other.codec &&
          external == other.external;

  @override
  int get hashCode => Object.hash(type, id, title, lang, codec, external);
}

class MpvMetaSnapshot {
  final bool running;
  final String hwdecCurrent;
  final int width;
  final int height;
  final int renderWidth;
  final int renderHeight;
  final String renderBackend;
  final String angleFailure;
  final String format;
  final int dropped;
  final int cacheSecs;
  final double speed;
  final double cacheSpeed;
  final double cacheDuration;

  const MpvMetaSnapshot({
    this.running = false,
    this.hwdecCurrent = '',
    this.width = 0,
    this.height = 0,
    this.renderWidth = 0,
    this.renderHeight = 0,
    this.renderBackend = 'native_gpu',
    this.angleFailure = '',
    this.format = '',
    this.dropped = 0,
    this.cacheSecs = 0,
    this.speed = 1.0,
    this.cacheSpeed = 0,
    this.cacheDuration = 0,
  });

  String get renderBackendLabel => switch (renderBackend) {
        'native_d3d11' => '原生直出 (vo=gpu / D3D11)',
        'native_gl' => '原生直出 (vo=gpu / OpenGL)',
        'native_gpu' => '原生直出 (vo=gpu)',
        'native_d3d' => '原生直出 (Direct3D)',
        _ => '原生直出',
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MpvMetaSnapshot &&
          running == other.running &&
          hwdecCurrent == other.hwdecCurrent &&
          width == other.width &&
          height == other.height &&
          renderWidth == other.renderWidth &&
          renderHeight == other.renderHeight &&
          renderBackend == other.renderBackend &&
          angleFailure == other.angleFailure &&
          format == other.format &&
          dropped == other.dropped &&
          cacheSecs == other.cacheSecs &&
          speed == other.speed &&
          cacheSpeed == other.cacheSpeed &&
          cacheDuration == other.cacheDuration;

  @override
  int get hashCode => Object.hash(
        running,
        hwdecCurrent,
        width,
        height,
        renderWidth,
        renderHeight,
        renderBackend,
        angleFailure,
        format,
        dropped,
        cacheSecs,
        speed,
        cacheSpeed,
        cacheDuration,
      );
}

class MpvStateSnapshot {
  final bool running;
  final double position;
  final double rawPosition;
  final double duration;
  final bool paused;
  final double volume;
  final bool muted;
  final bool ended;
  final bool idle;
  final bool eof;
  final int width;
  final int height;
  final double cacheSpeed;
  final double cacheDuration;
  final double speed;
  final int? endReason;
  final String errorMessage;

  const MpvStateSnapshot({
    this.running = false,
    this.position = 0,
    this.rawPosition = 0,
    this.duration = 0,
    this.paused = true,
    this.volume = 100,
    this.muted = false,
    this.ended = false,
    this.idle = false,
    this.eof = false,
    this.width = 0,
    this.height = 0,
    this.cacheSpeed = 0,
    this.cacheDuration = 0,
    this.speed = 1.0,
    this.endReason,
    this.errorMessage = '',
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MpvStateSnapshot &&
          running == other.running &&
          position == other.position &&
          rawPosition == other.rawPosition &&
          duration == other.duration &&
          paused == other.paused &&
          volume == other.volume &&
          muted == other.muted &&
          ended == other.ended &&
          idle == other.idle &&
          eof == other.eof &&
          width == other.width &&
          height == other.height &&
          cacheSpeed == other.cacheSpeed &&
          cacheDuration == other.cacheDuration &&
          speed == other.speed &&
          endReason == other.endReason &&
          errorMessage == other.errorMessage;

  @override
  int get hashCode => Object.hash(
        running,
        position,
        rawPosition,
        duration,
        paused,
        volume,
        muted,
        ended,
        idle,
        eof,
        width,
        height,
        cacheSpeed,
        cacheDuration,
        speed,
        endReason,
        errorMessage,
      );
}

class MpvPlayerService {
  MpvPlayerService();

  static const MethodChannel _nativeChannel =
      MethodChannel('kimbox/native_mpv');

  bool _nativeChannelBound = false;
  bool _nativeEndSignaled = false;
  int? _nativeEndReason;
  Rect? _lastViewportRect;
  bool? _lastViewportVisible;
  bool? _lastViewportHideCursor;
  final Map<int, String> _lastOsdData = {};
  String? _lastNativeTooltipText;
  bool _nativeMenuVisible = false;
  Completer<int?>? _nativeMenuCompleter;
  String? _lastControlsLayoutSig;
  String? _lastControlsStateSig;

  double _lastKnownDuration = 0;
  double _lastKnownPosition = 0;
  double _timeOffset = 0;
  double _lastRawPos = 0;
  DateTime _selfSeekUntil = DateTime.fromMillisecondsSinceEpoch(0);
  bool _playbackStarted = false;
  bool _videoReady = false;
  bool _lastPaused = false;
  int _opSeq = 0;
  bool _muted = false;
  double _volumeBeforeMute = 100;
  double _nativeVolume = 100;
  double _nativeRate = 1.0;
  String _aspectMode = 'fit';
  String _renderBackend = 'native_gpu';

  VoidCallback? onNativeTap;
  VoidCallback? onNativeDoubleTap;
  VoidCallback? onNativeMouseMove;
  VoidCallback? onVideoReady;
  void Function(String action, double value)? onControlAction;

  bool get isPlaybackStarted => _playbackStarted;
  bool get isVideoReady => _videoReady;
  bool get isNativeMenuVisible => _nativeMenuVisible;
  String get aspectMode => _aspectMode;

  @visibleForTesting
  void debugSetPlaybackStarted(bool started) {
    _playbackStarted = started;
    _videoReady = started;
  }

  void _completeNativeMenu(int? pickedIndex) {
    _nativeMenuVisible = false;
    final comp = _nativeMenuCompleter;
    _nativeMenuCompleter = null;
    if (comp != null && !comp.isCompleted) {
      comp.complete(pickedIndex);
    }
  }

  /// Escapes user/stream text for mpv `ass-events` overlay strings.
  static String escapeAssText(String text) {
    return text
        .replaceAll('\\', '\\\\')
        .replaceAll('{', '\\{')
        .replaceAll('}', '\\}')
        .replaceAll('\r\n', r'\N')
        .replaceAll('\n', r'\N');
  }

  static String buildNativeOsdAss({
    required String topLeft,
    required String topRight,
    required String bottomLeft,
    required String bottomRight,
  }) {
    const baseTag =
        r'\fnMicrosoft YaHei UI\fs14\b0\bord1\shad0\1c&HFFFFFF&\3c&H000000&';
    final lines = <String>[
      if (topLeft.isNotEmpty)
        '{\\an7\\pos(18,12)$baseTag}${escapeAssText(topLeft)}',
      if (topRight.isNotEmpty)
        '{\\an9\\pos(1262,12)$baseTag}${escapeAssText(topRight)}',
      if (bottomLeft.isNotEmpty)
        '{\\an1\\pos(18,700)$baseTag}${escapeAssText(bottomLeft)}',
      if (bottomRight.isNotEmpty)
        '{\\an3\\pos(1262,700)$baseTag}${escapeAssText(bottomRight)}',
    ];
    return lines.join('\n');
  }

  static String buildNativeToastAss(String text) {
    if (text.trim().isEmpty) return '';
    return '{\\an5\\pos(640,360)\\fnMicrosoft YaHei UI\\fs14\\b0\\bord1.2\\shad0\\1c&HFFFFFF&\\3c&H000000&}${escapeAssText(text.trim())}';
  }

  static String buildNativeAdDebugAss(List<String> lines) {
    if (lines.isEmpty) return '';
    final body = lines.map(escapeAssText).join(r'\N');
    return '{\\an9\\pos(1262,40)\\fnMicrosoft YaHei UI\\fs11\\b0\\bord1\\shad0\\1c&HFFFFFF&\\3c&H000000&}$body';
  }

  void _ensureNativeHandler() {
    if (_nativeChannelBound || _disposed) return;
    _nativeChannelBound = true;
    _nativeChannel.setMethodCallHandler((call) async {
      if (_disposed) return null;
      try {
        switch (call.method) {
          case 'onTap':
            onNativeTap?.call();
          case 'onDoubleTap':
            onNativeDoubleTap?.call();
          case 'onMouseMove':
            onNativeMouseMove?.call();
          case 'onVideoReady':
            _videoReady = true;
            onVideoReady?.call();
          case 'onControlAction':
            if (call.arguments is Map) {
              final args = Map<String, dynamic>.from(call.arguments as Map);
              final action = (args['action'] ?? '').toString();
              final value = (args['value'] as num?)?.toDouble() ?? 0.0;
              onControlAction?.call(action, value);
            }
          case 'onEndFile':
            _nativeEndSignaled = true;
            _nativeEndReason = (call.arguments as num?)?.toInt();
          case 'onMenuSelected':
            final args = call.arguments;
            final idx = args is Map ? args['index'] : null;
            _completeNativeMenu(idx is num ? idx.toInt() : null);
          case 'onMenuDismissed':
            _completeNativeMenu(null);
        }
      } catch (_) {}
      return null;
    });
  }

  void ensureInitialized() {
    _ensureNativeHandler();
  }

  Future<void> setNativeViewport({
    Rect? physicalRect,
    required bool visible,
    bool hideCursor = false,
  }) async {
    _ensureNativeHandler();
    final r = physicalRect ?? Rect.zero;
    final x = r.left.round();
    final y = r.top.round();
    final w = math.max(1, r.width.round());
    final h = math.max(1, r.height.round());
    final norm =
        Rect.fromLTWH(x.toDouble(), y.toDouble(), w.toDouble(), h.toDouble());
    if (_lastViewportRect == norm &&
        _lastViewportVisible == visible &&
        _lastViewportHideCursor == hideCursor) {
      return;
    }
    _lastViewportRect = norm;
    _lastViewportVisible = visible;
    _lastViewportHideCursor = hideCursor;
    if (!visible) {
      _lastNativeTooltipText = null;
      _completeNativeMenu(null);
    }
    try {
      await _nativeChannel.invokeMethod('setViewport', {
        'x': x,
        'y': y,
        'w': w,
        'h': h,
        'visible': visible,
        'hideCursor': hideCursor,
      });
    } catch (_) {}
  }

  Future<void> setControlsLayout({
    required Rect physicalRect,
    required double dpr,
    required bool visible,
    required bool fullscreenFloating,
  }) async {
    _ensureNativeHandler();
    final x = physicalRect.left.round();
    final y = physicalRect.top.round();
    final w = math.max(1, physicalRect.width.round());
    final h = math.max(1, physicalRect.height.round());
    final sig = '$x,$y,$w,$h,${dpr.toStringAsFixed(2)},$visible,$fullscreenFloating';
    if (_lastControlsLayoutSig == sig) return;
    _lastControlsLayoutSig = sig;
    try {
      await _nativeChannel.invokeMethod('setControlsLayout', {
        'x': x,
        'y': y,
        'w': w,
        'h': h,
        'dpr': dpr,
        'visible': visible,
        'fullscreenFloating': fullscreenFloating,
      });
    } catch (_) {}
  }

  Future<void> setControlsState({
    required double position,
    required double duration,
    required double cacheDuration,
    required bool paused,
    required double volume,
    required bool muted,
    required double speed,
    String aspectMode = 'fit',
    required bool canPrev,
    required bool canNext,
    required double introSec,
    required double outroSec,
    required bool favorited,
    required bool osdVisible,
    required bool adDebugVisible,
    required bool isFullscreen,
    required bool playbackStarted,
  }) async {
    _ensureNativeHandler();
    final posT = position.round();
    final durT = duration.round();
    final bufT = cacheDuration.round();
    final volT = volume.round();
    final introT = introSec.round();
    final outroT = outroSec.round();
    final sig =
        '$posT|$durT|$bufT|$paused|$volT|$muted|${speed.toStringAsFixed(2)}|$aspectMode|$canPrev|$canNext|$introT|$outroT|$favorited|$osdVisible|$adDebugVisible|$isFullscreen|$playbackStarted';
    if (_lastControlsStateSig == sig) return;
    _lastControlsStateSig = sig;
    try {
      await _nativeChannel.invokeMethod('setControlsState', {
        'position': position,
        'duration': duration,
        'cacheDuration': cacheDuration,
        'paused': paused,
        'volume': volume,
        'muted': muted,
        'speed': speed,
        'aspectMode': aspectMode,
        'canPrev': canPrev,
        'canNext': canNext,
        'introSec': introSec,
        'outroSec': outroSec,
        'favorited': favorited,
        'osdVisible': osdVisible,
        'adDebugVisible': adDebugVisible,
        'isFullscreen': isFullscreen,
        'playbackStarted': playbackStarted,
      });
    } catch (_) {}
  }

  Future<void> hideControls() async {
    invalidateControlsCache();
    try {
      await _nativeChannel.invokeMethod('hideControls');
    } catch (_) {}
  }

  Future<bool> focusControlsEnter() async {
    try {
      final res = await _nativeChannel.invokeMethod('focusControlsEnter');
      return res == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> focusControlsMove(int delta) async {
    try {
      final res = await _nativeChannel.invokeMethod('focusControlsMove', {
        'delta': delta,
      });
      return res == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> focusControlsActivate() async {
    try {
      final res = await _nativeChannel.invokeMethod('focusControlsActivate');
      return res == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> focusControlsClear() async {
    try {
      await _nativeChannel.invokeMethod('focusControlsClear');
    } catch (_) {}
  }

  void invalidateControlsCache() {
    _lastControlsLayoutSig = null;
    _lastControlsStateSig = null;
  }

  Future<void> setNativeOsdOverlay(
    int id,
    String assData, {
    int resX = 1280,
    int resY = 720,
  }) async {
    final prev = _lastOsdData[id];
    if (prev == assData) return;
    _lastOsdData[id] = assData;
    try {
      await _nativeChannel.invokeMethod('setOsdOverlay', {
        'id': id,
        'data': assData,
        'resX': resX,
        'resY': resY,
      });
    } catch (_) {}
  }

  Future<void> clearNativeOverlays() async {
    _lastNativeTooltipText = null;
    _completeNativeMenu(null);
    for (final id in const [1, 2, 3]) {
      await setNativeOsdOverlay(id, '');
    }
    try {
      await _nativeChannel.invokeMethod('hideTooltip');
      await _nativeChannel.invokeMethod('hideMenu');
    } catch (_) {}
  }

  Future<int?> showNativeMenu({
    required List<({String label, bool enabled, bool selected})> items,
    required Rect physicalRect,
    required double dpr,
    double minWidth = 0,
  }) async {
    _completeNativeMenu(null);
    if (items.isEmpty) return null;
    _ensureNativeHandler();
    _lastNativeTooltipText = null;
    final comp = Completer<int?>();
    _nativeMenuCompleter = comp;
    _nativeMenuVisible = true;
    try {
      final res = await _nativeChannel.invokeMethod<dynamic>('showMenu', {
        'items': items
            .map((e) => {
                  'label': e.label,
                  'enabled': e.enabled,
                  'selected': e.selected,
                })
            .toList(),
        'x': physicalRect.left.round(),
        'y': physicalRect.top.round(),
        'w': math.max(1, physicalRect.width.round()),
        'h': math.max(1, physicalRect.height.round()),
        'dpr': dpr,
        'minWidth': minWidth,
      });
      if (res == false && identical(_nativeMenuCompleter, comp)) {
        _completeNativeMenu(null);
      }
    } catch (_) {
      if (identical(_nativeMenuCompleter, comp)) {
        _completeNativeMenu(null);
      }
    }
    return comp.future;
  }

  Future<void> hideNativeMenu() async {
    final hadMenu = _nativeMenuVisible || _nativeMenuCompleter != null;
    _completeNativeMenu(null);
    if (!hadMenu) return;
    try {
      await _nativeChannel.invokeMethod('hideMenu');
    } catch (_) {}
  }

  Future<void> showNativeTooltip({
    required String text,
    required Rect physicalRect,
    required double dpr,
  }) async {
    if (text.isEmpty) return;
    _lastNativeTooltipText = text;
    try {
      await _nativeChannel.invokeMethod('showTooltip', {
        'text': text,
        'x': physicalRect.left.round(),
        'y': physicalRect.top.round(),
        'w': math.max(1, physicalRect.width.round()),
        'h': math.max(1, physicalRect.height.round()),
        'dpr': dpr,
      });
    } catch (_) {}
  }

  Future<void> hideNativeTooltip() async {
    if (_lastNativeTooltipText == null) return;
    _lastNativeTooltipText = null;
    try {
      await _nativeChannel.invokeMethod('hideTooltip');
    } catch (_) {}
  }

  Future<void> setHwdecMode(String mode) async {
    if (!['auto', 'hw', 'sw'].contains(mode)) return;
    try {
      await _nativeChannel.invokeMethod('setHwdecMode', {'mode': mode});
    } catch (_) {}
  }

  Future<void> open({
    required String url,
    required String title,
    double start = 0,
    int cacheSecs = 120,
    Map<String, String>? headers,
    String? headerOriginUrl,
    String hwdecMode = 'auto',
  }) async {
    ensureInitialized();
    final op = ++_opSeq;

    final clampedStart = start.clamp(0.0, 864000.0);
    final startPos = clampedStart > 0.5 ? clampedStart : 0.0;
    _lastKnownDuration = 0;
    _lastKnownPosition = startPos;
    _timeOffset = 0;
    _lastRawPos = startPos;
    _selfSeekUntil =
        DateTime.now().add(Duration(seconds: startPos > 0 ? 6 : 3));
    _playbackStarted = true;
    _videoReady = false;
    _lastPaused = false;
    _nativeEndSignaled = false;
    _nativeEndReason = null;
    _lastControlsLayoutSig = null;
    _lastControlsStateSig = null;

    final effectiveHeaders = PlaybackNetwork.withBrowserHeaderFallbacks(
      headers,
      headerOriginUrl ?? url,
    );
    final httpProxy = PlaybackNetwork.resolvePlaybackHttpProxy(
      playUrl: url,
      systemProxy: PlaybackNetwork.systemProxy(),
    );

    final headerList = <String>[
      for (final e in effectiveHeaders.entries)
        if (e.key.trim().isNotEmpty && e.value.trim().isNotEmpty)
          '${e.key.trim()}: ${e.value.trim()}',
    ];
    final payload = <String, dynamic>{
      'url': url,
      'title': title,
      'start': startPos,
      'cacheSecs': cacheSecs,
      'headers': headerList,
      'hwdecMode': hwdecMode,
      'httpProxy': httpProxy ?? '',
    };
    final ok =
        await _nativeChannel.invokeMethod<bool>('open', payload) ?? false;
    if (op != _opSeq) {
      if (!_playbackStarted) {
        try {
          await _nativeChannel.invokeMethod('stop');
        } catch (_) {}
      }
      return;
    }
    if (!ok) {
      _playbackStarted = false;
      _videoReady = false;
      try {
        await _nativeChannel.invokeMethod('stop');
      } catch (_) {}
      throw Exception('原生 libmpv 初始化或打开流失败');
    }
    if (_muted) {
      await _nativeChannel.invokeMethod('setMute', {'muted': true});
    } else if (_nativeVolume != 100) {
      await _nativeChannel.invokeMethod('setVolume', {'volume': _nativeVolume});
    }
    if ((_nativeRate - 1.0).abs() > 0.01) {
      await _nativeChannel.invokeMethod('setRate', {'rate': _nativeRate});
    }
    if (_aspectMode != 'fit') {
      await _nativeChannel.invokeMethod('setAspectMode', {'mode': _aspectMode});
    }
  }

  Future<void> seekAbsolute(double seconds) async {
    final target = seconds < 0 ? 0.0 : seconds;
    _timeOffset = 0;
    _selfSeekUntil = DateTime.now().add(const Duration(seconds: 6));
    _lastRawPos = target;
    _lastKnownPosition = target;
    try {
      await _nativeChannel.invokeMethod('seekAbsolute', {'seconds': target});
    } catch (_) {}
  }

  Future<void> pause() async {
    _lastPaused = true;
    try {
      await _nativeChannel.invokeMethod('pause');
    } catch (_) {}
  }

  Future<void> play() async {
    _lastPaused = false;
    try {
      await _nativeChannel.invokeMethod('play');
    } catch (_) {}
  }

  Future<void> playOrPause() async {
    try {
      await _nativeChannel.invokeMethod('playOrPause');
    } catch (_) {}
  }

  Future<void> stop() async {
    final op = ++_opSeq;
    _playbackStarted = false;
    _videoReady = false;
    _lastPaused = false;
    _nativeEndSignaled = false;
    _nativeEndReason = null;
    _lastControlsLayoutSig = null;
    _lastControlsStateSig = null;
    try {
      await _nativeChannel.invokeMethod('stop');
    } catch (_) {}
    _lastControlsLayoutSig = null;
    _lastControlsStateSig = null;
    if (op != _opSeq) return;
    await setNativeViewport(visible: false);
    if (op != _opSeq) return;
    await clearNativeOverlays();
  }

  Future<void> setVolume(double volume0To100) async {
    final v = volume0To100.clamp(0.0, 100.0);
    _muted = v == 0;
    if (v > 0) _volumeBeforeMute = v;
    _nativeVolume = v;
    try {
      await _nativeChannel.invokeMethod('setVolume', {'volume': v});
      await _nativeChannel.invokeMethod('setMute', {'muted': _muted});
    } catch (_) {}
  }

  Future<void> toggleMute() async {
    if (_muted || _nativeVolume == 0) {
      _muted = false;
      final restore = _volumeBeforeMute > 0 ? _volumeBeforeMute : 100.0;
      _nativeVolume = restore;
      try {
        await _nativeChannel.invokeMethod('setMute', {'muted': false});
        await _nativeChannel.invokeMethod('setVolume', {'volume': restore});
      } catch (_) {}
    } else {
      if (_nativeVolume > 0) _volumeBeforeMute = _nativeVolume;
      _muted = true;
      try {
        await _nativeChannel.invokeMethod('setMute', {'muted': true});
      } catch (_) {}
    }
  }

  Future<void> setRate(double rate) async {
    _nativeRate = rate.clamp(0.25, 4.0);
    try {
      await _nativeChannel.invokeMethod('setRate', {'rate': _nativeRate});
    } catch (_) {}
  }

  Future<void> setAspectMode(String mode) async {
    const valid = {'fit', 'fill', 'crop', '16:9', '4:3'};
    _aspectMode = valid.contains(mode) ? mode : 'fit';
    try {
      await _nativeChannel.invokeMethod('setAspectMode', {'mode': _aspectMode});
    } catch (_) {}
  }

  MpvStateSnapshot _buildStateSnapshot({
    required double? rawVal,
    required double durProp,
    required bool paused,
    required double volume,
    required bool mutedProp,
    required bool idleNow,
    required bool eofNow,
    required int width,
    required int height,
    required double cacheSpeed,
    required double cacheDur,
    required double speed,
    int? endReason,
    String errorMessage = '',
  }) {
    if (durProp > 0) _lastKnownDuration = durProp;

    if (rawVal == null || !rawVal.isFinite) {
      final nearEnd = _lastKnownDuration > 0 &&
          _lastKnownPosition >= _lastKnownDuration - 30;
      final ended = (eofNow || idleNow) && _playbackStarted && nearEnd;
      return MpvStateSnapshot(
        running: _playbackStarted,
        position: _lastKnownPosition,
        rawPosition: _lastRawPos,
        duration: _lastKnownDuration,
        paused: paused,
        volume: mutedProp ? 0 : volume,
        muted: mutedProp || volume == 0,
        ended: ended,
        idle: idleNow,
        eof: eofNow,
        width: width,
        height: height,
        cacheSpeed: cacheSpeed,
        cacheDuration: cacheDur,
        speed: speed,
        endReason: endReason,
        errorMessage: errorMessage,
      );
    }

    final inSelfSeek = DateTime.now().isBefore(_selfSeekUntil);
    if (!inSelfSeek && rawVal < 20 && (_lastRawPos - rawVal) > 15) {
      final lastAbs = _lastRawPos + _timeOffset;
      _timeOffset = lastAbs - rawVal;
    }
    if (!inSelfSeek || (rawVal - _lastRawPos).abs() <= 5) {
      _lastRawPos = rawVal;
    }
    final posNow = (inSelfSeek && (rawVal - _lastRawPos).abs() > 5)
        ? _lastRawPos
        : () {
            var p = (rawVal + _timeOffset).clamp(0.0, double.infinity);
            if (_lastKnownDuration > 0 && p > _lastKnownDuration && !eofNow) {
              p = _lastKnownDuration;
            }
            return p;
          }();
    if (posNow > 0 || !inSelfSeek) {
      _lastKnownPosition = posNow;
    }

    final nearEnd = _lastKnownDuration > 0 &&
        _lastKnownPosition >= _lastKnownDuration - 30;
    final ended = (eofNow || idleNow) && _playbackStarted && nearEnd;

    return MpvStateSnapshot(
      running: _playbackStarted,
      position: posNow,
      rawPosition: rawVal,
      duration: _lastKnownDuration > 0 ? _lastKnownDuration : durProp,
      paused: paused,
      volume: mutedProp ? 0 : volume,
      muted: mutedProp || volume == 0,
      ended: ended,
      idle: idleNow,
      eof: eofNow,
      width: width,
      height: height,
      cacheSpeed: cacheSpeed,
      cacheDuration: cacheDur,
      speed: speed,
      endReason: endReason,
      errorMessage: errorMessage,
    );
  }

  Future<MpvStateSnapshot> pollState() async {
    if (!_playbackStarted) return const MpvStateSnapshot();
    MpvStateSnapshot preservedSnapshot() => MpvStateSnapshot(
          running: _playbackStarted,
          position: _lastKnownPosition,
          duration: _lastKnownDuration,
          paused: _lastPaused,
          volume: _muted ? 0 : _nativeVolume,
          muted: _muted || _nativeVolume == 0,
          speed: _nativeRate,
        );
    try {
      final raw =
          await _nativeChannel.invokeMapMethod<String, dynamic>('pollState');
      if (raw == null) return preservedSnapshot();
      final hasPos = raw['hasPosition'] == true;
      final rawPos = hasPos ? (raw['position'] as num?)?.toDouble() : null;
      final durProp = (raw['duration'] as num?)?.toDouble() ?? 0.0;
      final paused = raw['paused'] == true;
      _lastPaused = paused;
      final vol = (raw['volume'] as num?)?.toDouble() ?? _nativeVolume;
      final mutedProp = raw['muted'] == true;
      final idle = raw['idle'] == true;
      final eof = raw['eof'] == true || _nativeEndSignaled;
      final w = (raw['width'] as num?)?.toInt() ?? 0;
      final h = (raw['height'] as num?)?.toInt() ?? 0;
      final cacheSpeed = (raw['cacheSpeed'] as num?)?.toDouble() ?? 0.0;
      final cacheDur = (raw['cacheDuration'] as num?)?.toDouble() ?? 0.0;
      final speed = (raw['speed'] as num?)?.toDouble() ?? _nativeRate;
      _nativeVolume = vol;
      _muted = mutedProp || vol == 0;
      _nativeRate = speed;
      return _buildStateSnapshot(
        rawVal: rawPos,
        durProp: durProp,
        paused: paused,
        volume: vol,
        mutedProp: _muted,
        idleNow: idle,
        eofNow: eof,
        width: w,
        height: h,
        cacheSpeed: cacheSpeed,
        cacheDur: cacheDur,
        speed: speed,
        endReason: _nativeEndReason,
        errorMessage: _nativeEndReason == 4 ? 'libmpv 加载失败' : '',
      );
    } catch (_) {
      return preservedSnapshot();
    }
  }

  Future<MpvMetaSnapshot> readProps() async {
    try {
      final raw =
          await _nativeChannel.invokeMapMethod<String, dynamic>('readProps');
      if (raw == null) {
        return MpvMetaSnapshot(running: false, renderBackend: _renderBackend);
      }
      final backend = (raw['renderBackend'] ?? 'native_gpu').toString();
      _renderBackend = backend;
      if (raw['running'] != true) {
        return MpvMetaSnapshot(running: false, renderBackend: backend);
      }
      return MpvMetaSnapshot(
        running: true,
        hwdecCurrent: (raw['hwdecCurrent'] ?? '').toString(),
        width: (raw['width'] as num?)?.toInt() ?? 0,
        height: (raw['height'] as num?)?.toInt() ?? 0,
        renderWidth: (raw['renderWidth'] as num?)?.toInt() ?? 0,
        renderHeight: (raw['renderHeight'] as num?)?.toInt() ?? 0,
        renderBackend: backend,
        format: (raw['format'] ?? '').toString(),
        dropped: (raw['dropped'] as num?)?.toInt() ?? 0,
        cacheSecs: (raw['cacheSecs'] as num?)?.toInt() ?? 0,
        speed: (raw['speed'] as num?)?.toDouble() ?? _nativeRate,
        cacheSpeed: (raw['cacheSpeed'] as num?)?.toDouble() ?? 0,
        cacheDuration: (raw['cacheDuration'] as num?)?.toDouble() ?? 0,
      );
    } catch (_) {
      return MpvMetaSnapshot(running: false, renderBackend: _renderBackend);
    }
  }

  Future<({List<MpvTrackItem> list, String sid, String aid})> getTracks() async {
    try {
      final raw =
          await _nativeChannel.invokeMapMethod<String, dynamic>('getTracks');
      if (raw == null) {
        return (list: const <MpvTrackItem>[], sid: 'no', aid: '');
      }
      final listJson = (raw['trackListJson'] ?? '[]').toString();
      final decoded = jsonDecode(listJson);
      final tracks = <MpvTrackItem>[];
      if (decoded is List) {
        for (final entry in decoded.whereType<Map>()) {
          final type = (entry['type'] ?? '').toString();
          if (type != 'sub' && type != 'audio') continue;
          final id = (entry['id'] ?? '').toString();
          if (id.isEmpty || id == 'auto' || id == 'no') continue;
          tracks.add(MpvTrackItem(
            type: type,
            id: id,
            title: (entry['title'] ?? '').toString(),
            lang: (entry['lang'] ?? '').toString(),
            codec: (entry['codec'] ?? '').toString(),
            external: entry['external'] == true,
          ));
        }
      }
      final sidRaw = (raw['sid'] ?? 'no').toString();
      final aidRaw = (raw['aid'] ?? '').toString();
      return (
        list: tracks,
        sid: sidRaw.isEmpty ? 'no' : sidRaw,
        aid: aidRaw,
      );
    } catch (_) {
      return (list: const <MpvTrackItem>[], sid: 'no', aid: '');
    }
  }

  Future<void> setSubtitleTrack(String id) async {
    try {
      await _nativeChannel.invokeMethod('setSubTrack', {'id': id});
    } catch (_) {}
  }

  Future<void> setAudioTrack(String id) async {
    if (id.isEmpty) return;
    try {
      await _nativeChannel.invokeMethod('setAudioTrack', {'id': id});
    } catch (_) {}
  }

  Future<void> addExternalSubtitle(String path) async {
    if (path.isEmpty) return;
    try {
      await _nativeChannel.invokeMethod('addExternalSubtitle', {'path': path});
    } catch (_) {}
  }

  bool _disposed = false;

  Future<void> dispose() async {
    _disposed = true;
    _completeNativeMenu(null);
    await hideControls();
    await setNativeViewport(visible: false);
    if (_nativeChannelBound) {
      _nativeChannel.setMethodCallHandler(null);
      _nativeChannelBound = false;
    }
    try {
      await _nativeChannel.invokeMethod('disposeEngine');
    } catch (_) {}
  }
}
