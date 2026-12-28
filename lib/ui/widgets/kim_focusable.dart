import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/remote_input_service.dart';
import '../theme.dart';

/// 统一的遥控器/手柄/键盘可聚焦包装组件。
///
/// 特性：
/// - 键鼠无感切换：仅当 `hasFocus && RemoteInputService.instance.tvFocusActive.value` 为真时
///   显示亮青色发光焦点框（以及可选的轻微缩放），鼠标操作时零视觉干扰；
/// - 获焦时自动平滑滚动到可见视口（`Scrollable.ensureVisible`）；
/// - 统一响应 `ActivateIntent`（手柄 A / 确认）与 `Enter / NumpadEnter / Select / Space`。
class KimFocusable extends StatefulWidget {
  final Widget? child;
  final Widget Function(BuildContext context, bool focused)? builder;
  final VoidCallback? onActivate;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool enabled;
  final bool scaleOnFocus;
  final double focusScale;
  final double borderRadius;
  final double ensureVisibleAlignment;
  final bool autoScroll;
  final ValueChanged<bool>? onFocusChange;
  final String? debugLabel;

  const KimFocusable({
    super.key,
    this.child,
    this.builder,
    this.onActivate,
    this.focusNode,
    this.autofocus = false,
    this.enabled = true,
    this.scaleOnFocus = false,
    this.focusScale = 1.03,
    this.borderRadius = 8.0,
    this.ensureVisibleAlignment = 0.35,
    this.autoScroll = true,
    this.onFocusChange,
    this.debugLabel,
  }) : assert(child != null || builder != null, 'child 或 builder 至少提供一个');

  @override
  State<KimFocusable> createState() => _KimFocusableState();
}

class _KimFocusableState extends State<KimFocusable> {
  FocusNode? _ownedNode;
  bool _hasFocus = false;

  FocusNode get _node => widget.focusNode ?? (_ownedNode ??= FocusNode(
        debugLabel: widget.debugLabel ?? 'KimFocusable',
      ));

  @override
  void initState() {
    super.initState();
    _hasFocus = _node.hasFocus;
  }

  @override
  void dispose() {
    _ownedNode?.dispose();
    super.dispose();
  }

  void _handleFocusChange(bool focused) {
    if (_hasFocus != focused) {
      setState(() => _hasFocus = focused);
    }
    widget.onFocusChange?.call(focused);
    if (focused &&
        widget.autoScroll &&
        RemoteInputService.instance.tvFocusActive.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Scrollable.ensureVisible(
          context,
          alignment: widget.ensureVisibleAlignment,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
        );
      });
    }
  }

  void _triggerActivate() {
    if (!widget.enabled) return;
    widget.onActivate?.call();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (!widget.enabled || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (RemoteInputService.isConfirmKey(key) ||
        key == LogicalKeyboardKey.space) {
      RemoteInputService.instance.activateTvFocus();
      _triggerActivate();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: RemoteInputService.instance.tvFocusActive,
      builder: (context, tvActive, _) {
        final showRing = widget.enabled && _hasFocus && tvActive;
        final content =
            widget.builder != null ? widget.builder!(context, showRing) : widget.child!;

        Widget decorated = AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          decoration: showRing
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(widget.borderRadius),
                  boxShadow: [
                    BoxShadow(
                      color: KimTheme.cyan.withValues(alpha: 0.35),
                      blurRadius: 14,
                      spreadRadius: 1,
                    ),
                  ],
                )
              : null,
          foregroundDecoration: showRing
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(widget.borderRadius),
                  border: Border.all(
                    color: KimTheme.cyan,
                    width: 2.2,
                  ),
                )
              : null,
          child: content,
        );

        if (widget.scaleOnFocus) {
          decorated = AnimatedScale(
            scale: showRing ? widget.focusScale : 1.0,
            duration: const Duration(milliseconds: 130),
            curve: Curves.easeOutCubic,
            child: decorated,
          );
        }

        return Actions(
          actions: <Type, Action<Intent>>{
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                _triggerActivate();
                return true;
              },
            ),
          },
          child: Focus(
            focusNode: _node,
            autofocus: widget.autofocus,
            canRequestFocus: widget.enabled,
            skipTraversal: !widget.enabled,
            onFocusChange: _handleFocusChange,
            onKeyEvent: _handleKey,
            child: decorated,
          ),
        );
      },
    );
  }
}
