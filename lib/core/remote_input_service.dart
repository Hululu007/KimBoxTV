import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 规范化的遥控器/手柄语义动作。
enum RemoteAction {
  up,
  down,
  left,
  right,
  confirm,
  back,
  episodes,
  settings,
  prev,
  next,
  playPause,
  seekBack30,
  seekFwd30,
  volUp,
  volDown,
  fullscreen,
  osd,
  menu,
}

typedef RemoteActionHandler = bool Function(RemoteAction action, bool isRepeat);

/// 统一的遥控器、手柄与键鼠无感切换输入服务。
///
/// - 接收 Windows 原生 `kimbox/remote_input` 通道下发的 XInput 手柄与 `WM_APPCOMMAND` 事件；
/// - 维护 [tvFocusActive]：收到方向键/遥控器/手柄输入时自动激活，检测到真实鼠标移动或点击时自动隐藏；
/// - 通过栈式 [pushHandler]/[popHandler] 允许播放页、弹窗等组件按优先级消费事件，未消费时自动执行空间焦点导航。
class RemoteInputService {
  RemoteInputService._();

  static final RemoteInputService instance = RemoteInputService._();

  static const MethodChannel _channel = MethodChannel('kimbox/remote_input');

  /// 是否处于遥控器/手柄/键盘导航高亮态（键鼠无感切换核心状态）。
  final ValueNotifier<bool> tvFocusActive = ValueNotifier<bool>(false);

  final List<RemoteActionHandler> _handlers = <RemoteActionHandler>[];
  bool _attached = false;
  Offset? _lastMousePos;
  DateTime? _lastBackAt;

  /// 当空间导航无当前焦点时，用于请求首焦点的兜底回调。
  VoidCallback? onRequestInitialFocus;

  /// 当根页面按返回且无路由可弹出时的兜底回调（如首页清除搜索/回顶部）。
  VoidCallback? onRootBack;

  /// 绑定原生 `kimbox/remote_input` 通道（可重复调用，幂等）。
  void attach() {
    if (_attached) return;
    _attached = true;
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  /// 供测试或重置状态使用。
  @visibleForTesting
  void resetForTest() {
    _handlers.clear();
    tvFocusActive.value = false;
    _lastMousePos = null;
    _lastBackAt = null;
    onRequestInitialFocus = null;
    onRootBack = null;
  }

  /// 防止蓝牙/2.4G 遥控器返回键同时触发 `WM_APPCOMMAND` 与 `KeyDown(BrowserBack/Escape)`
  /// 导致在极短时间内连续关闭两层页面（例如浮层弹窗关闭后误触底层播放页直接返回首页）。
  bool consumeBackGuard() {
    final now = DateTime.now();
    if (_lastBackAt != null &&
        now.difference(_lastBackAt!) < const Duration(milliseconds: 260)) {
      return false;
    }
    _lastBackAt = now;
    return true;
  }

  /// 在跨 Isolate 原生浮层弹窗关闭时主动标记返回已消费，
  /// 屏蔽同一按键在主窗口侧紧随其后的二次 Back / WM_APPCOMMAND 穿透。
  void markBackConsumed() {
    _lastBackAt = DateTime.now();
  }

  void pushHandler(RemoteActionHandler handler) {
    _handlers.remove(handler);
    _handlers.add(handler);
  }

  void popHandler(RemoteActionHandler handler) {
    _handlers.remove(handler);
  }

  /// 标记遥控器/手柄/键盘焦点激活。
  void activateTvFocus() {
    if (!tvFocusActive.value) {
      tvFocusActive.value = true;
    }
  }

  /// 检测到真实鼠标交互时隐藏焦点环。
  void handlePointerEvent(PointerEvent event) {
    if (event.kind != PointerDeviceKind.mouse) return;
    if (event is PointerDownEvent) {
      _lastMousePos = event.position;
      if (tvFocusActive.value) {
        tvFocusActive.value = false;
      }
      return;
    }
    if (event is PointerHoverEvent) {
      final prev = _lastMousePos;
      _lastMousePos = event.position;
      if (prev != null && (event.position - prev).distance > 4.0) {
        if (tvFocusActive.value) {
          tvFocusActive.value = false;
        }
      }
    }
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method != 'remoteAction') return null;
    final args = call.arguments;
    if (args is! Map) return null;
    final name = args['action']?.toString() ?? '';
    final isRepeat = args['repeat'] == true;
    final action = parseAction(name);
    if (action == null) return null;
    dispatchAction(action, isRepeat: isRepeat);
    return true;
  }

  static RemoteAction? parseAction(String name) {
    switch (name) {
      case 'up':
        return RemoteAction.up;
      case 'down':
        return RemoteAction.down;
      case 'left':
        return RemoteAction.left;
      case 'right':
        return RemoteAction.right;
      case 'confirm':
        return RemoteAction.confirm;
      case 'back':
        return RemoteAction.back;
      case 'episodes':
        return RemoteAction.episodes;
      case 'settings':
        return RemoteAction.settings;
      case 'prev':
        return RemoteAction.prev;
      case 'next':
        return RemoteAction.next;
      case 'playPause':
        return RemoteAction.playPause;
      case 'seekBack30':
        return RemoteAction.seekBack30;
      case 'seekFwd30':
        return RemoteAction.seekFwd30;
      case 'volUp':
        return RemoteAction.volUp;
      case 'volDown':
        return RemoteAction.volDown;
      case 'fullscreen':
        return RemoteAction.fullscreen;
      case 'osd':
        return RemoteAction.osd;
      case 'menu':
        return RemoteAction.menu;
      default:
        return null;
    }
  }

  /// 分发一个规范化的遥控器/手柄动作。返回 `true` 表示已被消费。
  bool dispatchAction(RemoteAction action, {bool isRepeat = false}) {
    activateTvFocus();

    if (action == RemoteAction.back && !isRepeat && !consumeBackGuard()) {
      return true;
    }

    // 1. 优先交由栈顶拦截器处理（如 PlayerView、下拉菜单、特殊弹窗）
    for (int i = _handlers.length - 1; i >= 0; i--) {
      final handler = _handlers[i];
      if (handler(action, isRepeat)) {
        return true;
      }
    }

    // 2. 默认全局空间焦点导航与确认/返回行为
    switch (action) {
      case RemoteAction.up:
        return _moveFocus(TraversalDirection.up);
      case RemoteAction.down:
        return _moveFocus(TraversalDirection.down);
      case RemoteAction.left:
        return _moveFocus(TraversalDirection.left);
      case RemoteAction.right:
        return _moveFocus(TraversalDirection.right);
      case RemoteAction.confirm:
        if (isRepeat) return true;
        return _activatePrimaryFocus();
      case RemoteAction.back:
        if (isRepeat) return true;
        return _performDefaultBack();
      default:
        return false;
    }
  }

  /// 判断键盘事件是否属于「返回」类遥控器/桌面按键。
  static bool isBackKey(LogicalKeyboardKey key) {
    return key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.browserBack ||
        key == LogicalKeyboardKey.goBack ||
        key == LogicalKeyboardKey.gameButtonB;
  }

  /// 判断键盘事件是否属于「确认」类遥控器/桌面按键。
  static bool isConfirmKey(LogicalKeyboardKey key) {
    return key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.gameButtonA;
  }

  /// 判断键盘事件是否属于「方向导航」类按键。
  static bool isDirectionKey(LogicalKeyboardKey key) {
    return key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.tab;
  }

  /// 供顶层 Focus 节点使用的键盘事件兜底处理器（蓝牙/2.4G 遥控器 HID 按键）。
  KeyEventResult handleGlobalKeyEvent(FocusNode node, KeyEvent event) {
    final isDown = event is KeyDownEvent;
    final isRepeat = event is KeyRepeatEvent;
    if (!isDown && !isRepeat) return KeyEventResult.ignored;

    final key = event.logicalKey;
    final primary = FocusManager.instance.primaryFocus;
    final inEditableText = primary?.context?.widget is EditableText;

    if (isDirectionKey(key) ||
        isConfirmKey(key) ||
        isBackKey(key) ||
        key == LogicalKeyboardKey.contextMenu) {
      activateTvFocus();
    }

    // 正在输入文本时不劫持方向键、回车、退格，仅在按返回键时退出编辑态
    if (inEditableText) {
      if (isDown && isBackKey(key)) {
        primary?.unfocus();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (isDown && key == LogicalKeyboardKey.contextMenu) {
      if (dispatchAction(RemoteAction.menu)) {
        return KeyEventResult.handled;
      }
    }

    if (isDown && isBackKey(key)) {
      if (dispatchAction(RemoteAction.back)) {
        return KeyEventResult.handled;
      }
    }

    if (key == LogicalKeyboardKey.arrowUp) {
      return _moveFocus(TraversalDirection.up)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      return _moveFocus(TraversalDirection.down)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      return _moveFocus(TraversalDirection.left)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      return _moveFocus(TraversalDirection.right)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }

    if (isDown && isConfirmKey(key)) {
      if (_activatePrimaryFocus()) {
        return KeyEventResult.handled;
      }
    }

    return KeyEventResult.ignored;
  }

  bool _moveFocus(TraversalDirection direction) {
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null || primary.context == null) {
      if (onRequestInitialFocus != null) {
        onRequestInitialFocus!();
        return true;
      }
      final root = FocusManager.instance.rootScope;
      if (root.context == null) return false;
      return root.nextFocus() || root.focusInDirection(direction);
    }

    // 弹窗或页面刚打开时 primaryFocus 往往落在 FocusScopeNode 上：
    // 优先向当前作用域内的第一个可聚焦子控件（如弹窗内的第一集/按钮）下沉焦点，
    // 避免误触底层首页的 onRequestInitialFocus。
    if (primary is FocusScopeNode) {
      if (primary.nextFocus()) {
        return true;
      }
      if (primary.focusInDirection(direction)) {
        return true;
      }
      if (onRequestInitialFocus != null) {
        onRequestInitialFocus!();
        return true;
      }
      return false;
    }

    final moved = primary.focusInDirection(direction);
    if (!moved && primary.enclosingScope != null) {
      return primary.enclosingScope!.focusInDirection(direction);
    }
    return moved;
  }

  bool _activatePrimaryFocus() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) {
      if (onRequestInitialFocus != null) {
        onRequestInitialFocus!();
        return true;
      }
      return false;
    }
    final result = Actions.maybeInvoke<ActivateIntent>(
      ctx,
      const ActivateIntent(),
    );
    return result != null;
  }

  bool _performDefaultBack() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx != null) {
      final nav = Navigator.maybeOf(ctx);
      if (nav != null && nav.canPop()) {
        nav.maybePop();
        return true;
      }
    }
    if (onRootBack != null) {
      onRootBack!();
      return true;
    }
    return false;
  }
}

/// 包裹应用根节点的无感键鼠切换 + 遥控器全局键盘兜底外壳。
class RemoteInputShell extends StatefulWidget {
  final Widget child;
  final FocusNode? rootFocusNode;

  const RemoteInputShell({
    super.key,
    required this.child,
    this.rootFocusNode,
  });

  @override
  State<RemoteInputShell> createState() => _RemoteInputShellState();
}

class _RemoteInputShellState extends State<RemoteInputShell> {
  late final FocusNode _fallbackFocus = FocusNode(debugLabel: 'RemoteShell');

  @override
  void initState() {
    super.initState();
    RemoteInputService.instance.attach();
  }

  @override
  void dispose() {
    _fallbackFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerHover: RemoteInputService.instance.handlePointerEvent,
      onPointerDown: RemoteInputService.instance.handlePointerEvent,
      child: Focus(
        focusNode: widget.rootFocusNode ?? _fallbackFocus,
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: RemoteInputService.instance.handleGlobalKeyEvent,
        child: widget.child,
      ),
    );
  }
}
