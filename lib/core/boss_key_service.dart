import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';
import 'paths.dart';

class BossKeyService {
  BossKeyService._();

  static const _channel = MethodChannel('kimbox/boss_key');
  static const _fullscreenChannel = MethodChannel('kimbox/window_fullscreen');

  static String currentShortcut = 'Alt+Q';
  static bool enabled = true;
  static bool isRegistered = false;
  static String? _registeredShortcut;
  static String? lastError;
  static bool isHidden = false;
  static bool keepAlwaysOnTop = false;
  static bool _wasFullscreenBeforeHide = false;
  static bool _toggling = false;

  static Future<void> Function()? onPauseForBossKey;
  static Future<void> Function()? onWakeFromBossKey;

  static String occupiedErrorMessage(String shortcut) =>
      '快捷键 "$shortcut" 已被系统或其他软件占用，当前暂未生效，请更换';

  static void initHandler() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onBossKeyPressed') {
        await toggle();
      }
    });
  }

  static Future<bool> loadAndRegister() async {
    try {
      final f = File(AppPaths.bossKeyFile);
      if (f.existsSync()) {
        final obj = jsonDecode(f.readAsStringSync());
        if (obj is Map) {
          final sc = (obj['shortcut'] ?? '').toString().trim();
          if (sc.isNotEmpty) currentShortcut = sc;
          enabled = obj['enabled'] != false;
        }
      }
    } catch (_) {}

    if (enabled) {
      return register(currentShortcut);
    }
    isRegistered = false;
    _registeredShortcut = null;
    lastError = null;
    return true;
  }

  static void _saveConfig() {
    try {
      File(AppPaths.bossKeyFile).parent.createSync(recursive: true);
      File(AppPaths.bossKeyFile).writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert({
          'shortcut': currentShortcut,
          'enabled': enabled,
        }),
      );
    } catch (_) {}
  }

  static ({int modifiers, int vkCode})? parseAccelerator(String acc) {
    final parts = acc
        .split('+')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (parts.isEmpty) return null;

    var modifiers = 0;
    for (var i = 0; i < parts.length - 1; i++) {
      final p = parts[i].toLowerCase();
      if (p == 'alt') {
        modifiers |= 0x0001; // MOD_ALT
      } else if (p == 'ctrl' || p == 'control' || p == 'commandorcontrol') {
        modifiers |= 0x0002; // MOD_CONTROL
      } else if (p == 'shift') {
        modifiers |= 0x0004; // MOD_SHIFT
      } else if (p == 'meta' || p == 'win') {
        modifiers |= 0x0008; // MOD_WIN
      }
    }

    final main = parts.last.toUpperCase();
    int? vk;
    if (main.length == 1) {
      final c = main.codeUnitAt(0);
      if ((c >= 0x41 && c <= 0x5A) || (c >= 0x30 && c <= 0x39)) {
        vk = c;
      }
    } else if (RegExp(r'^F([1-9]|1[0-2])$').hasMatch(main)) {
      final n = int.parse(main.substring(1));
      vk = 0x70 + (n - 1); // VK_F1..VK_F12
    } else if (main == 'SPACE') {
      vk = 0x20;
    } else if (main == 'ESC' || main == 'ESCAPE') {
      vk = 0x1B;
    }
    if (vk == null) return null;
    return (modifiers: modifiers, vkCode: vk);
  }

  static Future<bool> register(String accelerator) async {
    final parsed = parseAccelerator(accelerator);
    if (parsed == null) {
      isRegistered = false;
      _registeredShortcut = null;
      lastError = '快捷键格式不支持或无效: $accelerator';
      return false;
    }
    try {
      final ok = await _channel.invokeMethod<bool>('register', {
            'modifiers': parsed.modifiers,
            'vkCode': parsed.vkCode,
          }) ??
          false;
      if (ok) {
        currentShortcut = accelerator;
        isRegistered = true;
        _registeredShortcut = accelerator;
        lastError = null;
      } else {
        isRegistered = false;
        _registeredShortcut = null;
        lastError = occupiedErrorMessage(accelerator);
      }
      return ok;
    } on MissingPluginException {
      isRegistered = false;
      _registeredShortcut = null;
      lastError = null;
      return false;
    } catch (e) {
      isRegistered = false;
      _registeredShortcut = null;
      lastError = '快捷键 "$accelerator" 注册失败: $e';
      return false;
    }
  }

  static Future<({bool ok, String? error, String shortcut})> setBossKey(
      String accelerator) async {
    final parsed = parseAccelerator(accelerator);
    if (parsed == null) {
      return (
        ok: false,
        error: '快捷键格式不支持或无效: $accelerator',
        shortcut: currentShortcut,
      );
    }
    final old = currentShortcut;
    try {
      final ok = await _channel.invokeMethod<bool>('register', {
            'modifiers': parsed.modifiers,
            'vkCode': parsed.vkCode,
          }) ??
          false;
      if (ok) {
        currentShortcut = accelerator;
        enabled = true;
        isRegistered = true;
        _registeredShortcut = accelerator;
        lastError = null;
        _saveConfig();
        return (ok: true, error: null, shortcut: currentShortcut);
      } else {
        final conflictMsg = '快捷键 "$accelerator" 注册失败（已被系统或其他软件占用），请更换';
        final oldOk = await register(old);
        if (!oldOk && lastError == null) {
          lastError = occupiedErrorMessage(old);
        }
        return (
          ok: false,
          error: conflictMsg,
          shortcut: old,
        );
      }
    } catch (e) {
      isRegistered = false;
      _registeredShortcut = null;
      lastError = '快捷键注册失败: $e';
      return (
        ok: false,
        error: '快捷键注册失败: $e',
        shortcut: old,
      );
    }
  }

  static Future<bool> setEnabledTemporary(bool value) async {
    if (value) {
      if (!enabled) return true;
      if (isRegistered && _registeredShortcut == currentShortcut) {
        lastError = null;
        return true;
      }
      return register(currentShortcut);
    } else {
      isRegistered = false;
      _registeredShortcut = null;
      try {
        await _channel.invokeMethod('unregister');
      } catch (_) {}
      return true;
    }
  }

  static Future<void> toggle() async {
    if (_toggling) return;
    _toggling = true;
    try {
      final visible = await windowManager.isVisible();
      final minimized = await windowManager.isMinimized();
      if (visible && !minimized && !isHidden) {
        if (onPauseForBossKey != null) {
          await onPauseForBossKey!();
        }
        try {
          _wasFullscreenBeforeHide =
              await _fullscreenChannel.invokeMethod<bool>('isFullScreen') ??
                  false;
        } catch (_) {
          _wasFullscreenBeforeHide = false;
        }
        isHidden = true;
        await windowManager.hide();
      } else {
        isHidden = false;
        if (minimized) await windowManager.restore();
        await windowManager.setAlwaysOnTop(true);
        await windowManager.show();
        await windowManager.focus();
        if (!keepAlwaysOnTop) {
          await windowManager.setAlwaysOnTop(false);
        }
        if (_wasFullscreenBeforeHide) {
          try {
            await _fullscreenChannel
                .invokeMethod('setFullScreen', {'isFullScreen': true});
          } catch (_) {}
        }
        if (onWakeFromBossKey != null) {
          await onWakeFromBossKey!();
        }
      }
    } finally {
      _toggling = false;
    }
  }
}

class WindowStateService {
  WindowStateService._();

  static const double defaultWidth = 1460;
  static const double defaultHeight = 920;
  static const double minWidth = 1024;
  static const double minHeight = 640;

  static Timer? _saveTimer;
  static double _lastNormalWidth = defaultWidth;
  static double _lastNormalHeight = defaultHeight;
  static double? _lastNormalX;
  static double? _lastNormalY;

  @visibleForTesting
  static void resetForTest() {
    _saveTimer?.cancel();
    _saveTimer = null;
    _lastNormalWidth = defaultWidth;
    _lastNormalHeight = defaultHeight;
    _lastNormalX = null;
    _lastNormalY = null;
  }

  /// 判断坐标是否为 Windows 最大化窗口的负边框偏移（100%~250% DPI 下典型值为 -8 ~ -12，
  /// 限定在 [-16, -4] 区间避免误伤位于主屏左上方的多显示器正常负坐标窗口）。
  static bool _looksLikeMaximizedBorder(double? x, double? y) {
    return x != null &&
        y != null &&
        x >= -16 &&
        x <= -4 &&
        y >= -16 &&
        y <= -4;
  }

  static ({
    double width,
    double height,
    double? x,
    double? y,
    bool maximized,
  }) load() {
    try {
      final f = File(AppPaths.windowStateFile);
      if (f.existsSync()) {
        final s = jsonDecode(f.readAsStringSync());
        if (s is Map) {
          final w = (s['width'] as num?)?.toDouble();
          final h = (s['height'] as num?)?.toDouble();
          final x = (s['x'] as num?)?.toDouble();
          final y = (s['y'] as num?)?.toDouble();
          final max = s['maximized'] == true;
          if (w != null && h != null && w >= minWidth && h >= minHeight) {
            // 自愈旧版本误写入的最大化尺寸（典型特征：maximized=true 且 x/y <= -4），
            // 避免启动后“向下还原”尺寸与最大化一致导致还原失效。
            if (max && _looksLikeMaximizedBorder(x, y)) {
              _lastNormalWidth = defaultWidth;
              _lastNormalHeight = defaultHeight;
              _lastNormalX = null;
              _lastNormalY = null;
              return (
                width: defaultWidth,
                height: defaultHeight,
                x: null,
                y: null,
                maximized: true,
              );
            }
            _lastNormalWidth = w.roundToDouble();
            _lastNormalHeight = h.roundToDouble();
            _lastNormalX = x?.roundToDouble();
            _lastNormalY = y?.roundToDouble();
            return (
              width: _lastNormalWidth,
              height: _lastNormalHeight,
              x: _lastNormalX,
              y: _lastNormalY,
              maximized: max,
            );
          }
        }
      }
    } catch (_) {}
    _lastNormalWidth = defaultWidth;
    _lastNormalHeight = defaultHeight;
    _lastNormalX = null;
    _lastNormalY = null;
    return (
      width: defaultWidth,
      height: defaultHeight,
      x: null,
      y: null,
      maximized: false,
    );
  }

  static void scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 500), saveNow);
  }

  static const _fullscreenChannel = MethodChannel('kimbox/window_fullscreen');

  /// 纯数据写入辅助：最大化时不覆盖正常窗口尺寸与位置，仅更新 `maximized` 标志。
  @visibleForTesting
  static void writeStateSnapshot({
    required Rect bounds,
    required bool maximized,
  }) {
    if (!maximized &&
        bounds.width >= minWidth &&
        bounds.height >= minHeight &&
        !_looksLikeMaximizedBorder(bounds.left, bounds.top)) {
      _lastNormalWidth = bounds.width.roundToDouble();
      _lastNormalHeight = bounds.height.roundToDouble();
      _lastNormalX = bounds.left.roundToDouble();
      _lastNormalY = bounds.top.roundToDouble();
    }
    final data = <String, dynamic>{
      if (_lastNormalX != null) 'x': _lastNormalX!.round(),
      if (_lastNormalY != null) 'y': _lastNormalY!.round(),
      'width': _lastNormalWidth.round(),
      'height': _lastNormalHeight.round(),
      'maximized': maximized,
    };
    File(AppPaths.windowStateFile).parent.createSync(recursive: true);
    File(AppPaths.windowStateFile).writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert(data),
    );
  }

  static Future<void> saveNow() async {
    try {
      if (BossKeyService.isHidden) return;
      try {
        if (await windowManager.isMinimized()) return;
      } catch (_) {}
      bool isFullscreen = false;
      try {
        isFullscreen =
            await _fullscreenChannel.invokeMethod<bool>('isFullScreen') ??
                false;
      } catch (_) {}
      if (!isFullscreen) {
        try {
          isFullscreen = await windowManager.isFullScreen();
        } catch (_) {}
      }
      if (isFullscreen) return;
      final max = await windowManager.isMaximized();
      final bounds = max ? Rect.zero : await windowManager.getBounds();
      writeStateSnapshot(bounds: bounds, maximized: max);
    } catch (_) {}
  }
}
