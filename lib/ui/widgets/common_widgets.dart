import 'dart:async';

import 'package:flutter/material.dart';
import '../theme.dart';
import 'kim_focusable.dart';
import 'poster_image_provider.dart';

typedef NativeMenuOption = ({String label, bool enabled, bool selected});

class NativeOverlayScope extends InheritedWidget {
  final bool enabled;
  final void Function(
    Object owner,
    String message,
    Rect physicalRect,
    double dpr,
  ) onShow;
  final void Function(Object owner) onHide;
  final Future<int?> Function(
    Object owner,
    List<NativeMenuOption> items,
    Rect physicalRect,
    double dpr,
    double minWidth,
  )? onShowMenu;
  final bool Function(Object owner)? shouldSuppressMenuOpen;

  const NativeOverlayScope({
    super.key,
    required this.enabled,
    required this.onShow,
    required this.onHide,
    this.onShowMenu,
    this.shouldSuppressMenuOpen,
    required super.child,
  });

  static NativeOverlayScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NativeOverlayScope>();

  @override
  bool updateShouldNotify(NativeOverlayScope oldWidget) =>
      enabled != oldWidget.enabled ||
      onShow != oldWidget.onShow ||
      onHide != oldWidget.onHide ||
      onShowMenu != oldWidget.onShowMenu ||
      shouldSuppressMenuOpen != oldWidget.shouldSuppressMenuOpen;
}

class KimTooltip extends StatefulWidget {
  final String message;
  final Widget child;
  final Duration waitDuration;

  const KimTooltip({
    super.key,
    required this.message,
    required this.child,
    this.waitDuration = const Duration(milliseconds: 450),
  });

  @override
  State<KimTooltip> createState() => _KimTooltipState();
}

class _KimTooltipState extends State<KimTooltip> {
  final Object _ownerToken = Object();
  final GlobalKey _childKey = GlobalKey();
  Timer? _hoverTimer;
  bool _hovered = false;
  bool _showing = false;
  NativeOverlayScope? _scope;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = NativeOverlayScope.maybeOf(context);
    final prevEnabled = _scope?.enabled ?? false;
    final nextEnabled = next?.enabled ?? false;
    if (prevEnabled && !nextEnabled) {
      _cancelAndHide();
    }
    _scope = next;
  }

  @override
  void didUpdateWidget(covariant KimTooltip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.message.isEmpty) {
      _cancelAndHide();
      return;
    }
    if (widget.message != oldWidget.message && _showing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _hovered && (_scope?.enabled ?? false)) {
          _showNow();
        }
      });
    }
  }

  @override
  void dispose() {
    _hoverTimer?.cancel();
    _hoverTimer = null;
    if (_showing) {
      _showing = false;
      _scope?.onHide(_ownerToken);
    }
    super.dispose();
  }

  void _cancelAndHide() {
    _hoverTimer?.cancel();
    _hoverTimer = null;
    if (_showing) {
      _showing = false;
      _scope?.onHide(_ownerToken);
    }
  }

  void _showNow() {
    if (!mounted || !_hovered || widget.message.isEmpty) return;
    final scope = _scope;
    if (scope == null || !scope.enabled) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final origin = box.localToGlobal(Offset.zero);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final rect = Rect.fromLTWH(
      origin.dx * dpr,
      origin.dy * dpr,
      box.size.width * dpr,
      box.size.height * dpr,
    );
    _showing = true;
    scope.onShow(_ownerToken, widget.message, rect, dpr);
  }

  @override
  Widget build(BuildContext context) {
    final nativeActive = (_scope?.enabled ?? false) && widget.message.isNotEmpty;
    final inner = KeyedSubtree(
      key: _childKey,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _cancelAndHide(),
        child: MouseRegion(
          opaque: false,
          onEnter: (_) {
            _hovered = true;
            if (nativeActive) {
              _hoverTimer?.cancel();
              _hoverTimer = Timer(widget.waitDuration, _showNow);
            }
          },
          onExit: (_) {
            _hovered = false;
            _cancelAndHide();
          },
          child: widget.child,
        ),
      ),
    );
    return Tooltip(
      message: nativeActive ? '' : widget.message,
      child: inner,
    );
  }
}

List<BoxShadow>? kimHoverBorderShadow(Color? borderColor, bool active) {
  if (!active || borderColor == null) return null;
  return [
    BoxShadow(
      color: borderColor.withValues(alpha: 0.25),
      blurRadius: 8,
    ),
  ];
}

BoxDecoration? kimHoverBorderForeground(
  Color? borderColor,
  bool active, {
  double radius = 6,
  double width = 1.5,
}) {
  if (!active || borderColor == null) return null;
  return BoxDecoration(
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(color: borderColor, width: width),
  );
}

enum KimButtonVariant { primary, secondary, ghost, cyan }

class KimButton extends StatefulWidget {
  final String label;
  final Widget? child;
  final VoidCallback? onPressed;
  final KimButtonVariant variant;
  final EdgeInsetsGeometry padding;
  final double fontSize;
  final String? tooltip;
  final bool hasRedDot;
  final Color? hoverBorderColor;

  const KimButton({
    super.key,
    this.label = '',
    this.child,
    required this.onPressed,
    this.variant = KimButtonVariant.primary,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    this.fontSize = 14,
    this.tooltip,
    this.hasRedDot = false,
    this.hoverBorderColor = Colors.white,
  });

  @override
  State<KimButton> createState() => _KimButtonState();
}

class _KimButtonState extends State<KimButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  void didUpdateWidget(covariant KimButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onPressed == null && _pressed) {
      _pressed = false;
    }
  }

  Color _bg() {
    final base = switch (widget.variant) {
      KimButtonVariant.primary =>
        _hovered ? KimTheme.accentHover : KimTheme.accent,
      KimButtonVariant.secondary =>
        _hovered ? KimTheme.secondaryBtnHover : KimTheme.secondaryBtn,
      KimButtonVariant.ghost =>
        _hovered ? KimTheme.ghostBtnHover : KimTheme.ghostBtn,
      KimButtonVariant.cyan => _hovered ? KimTheme.cyanLight : KimTheme.cyan,
    };
    if (_pressed && widget.onPressed != null) {
      return Color.lerp(
        base,
        Colors.black,
        widget.variant == KimButtonVariant.cyan ? 0.24 : 0.30,
      )!;
    }
    return base;
  }

  @override
  Widget build(BuildContext context) {
    final disabled = widget.onPressed == null;
    final activePressed = !disabled && _pressed;
    final fg = widget.variant == KimButtonVariant.cyan
        ? KimTheme.cyanTextDark
        : Colors.white;
    final btn = KimFocusable(
      enabled: !disabled,
      borderRadius: 6,
      onActivate: widget.onPressed,
      child: MouseRegion(
        cursor:
            disabled ? SystemMouseCursors.basic : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() {
          _hovered = false;
          _pressed = false;
        }),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: disabled ? null : (_) => setState(() => _pressed = true),
          onTapUp: disabled ? null : (_) => setState(() => _pressed = false),
          onTapCancel: disabled ? null : () => setState(() => _pressed = false),
          onTap: widget.onPressed,
          child: AnimatedScale(
            scale: activePressed ? 0.94 : 1.0,
            duration: Duration(milliseconds: activePressed ? 65 : 100),
            curve: Curves.easeOutCubic,
            child: AnimatedContainer(
              duration: Duration(milliseconds: activePressed ? 65 : 120),
              padding: widget.padding,
              decoration: BoxDecoration(
                color: disabled ? _bg().withValues(alpha: 0.5) : _bg(),
                borderRadius: BorderRadius.circular(6),
                border: widget.variant == KimButtonVariant.cyan
                    ? Border.all(
                        color: activePressed
                            ? Color.lerp(KimTheme.cyan, Colors.black, 0.2)!
                            : KimTheme.cyan,
                      )
                    : null,
                boxShadow: kimHoverBorderShadow(
                  widget.hoverBorderColor,
                  !disabled && _hovered && !activePressed,
                ),
              ),
              foregroundDecoration: kimHoverBorderForeground(
                widget.hoverBorderColor?.withValues(
                  alpha: activePressed ? 0.72 : 1.0,
                ),
                !disabled && _hovered,
              ),
              child: widget.child ??
                  Text(
                    widget.label,
                    style: TextStyle(
                      color: disabled
                          ? fg.withValues(alpha: 0.6)
                          : (activePressed ? fg.withValues(alpha: 0.88) : fg),
                      fontSize: widget.fontSize,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
            ),
          ),
        ),
      ),
    );

    final withDot = widget.hasRedDot
        ? Stack(
            clipBehavior: Clip.none,
            children: [
              btn,
              Positioned(
                top: -3,
                right: -3,
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: const Color(0xFFFF4D4F),
                    shape: BoxShape.circle,
                    boxShadow: const [
                      BoxShadow(color: KimTheme.headerBg, spreadRadius: 2),
                    ],
                  ),
                ),
              ),
            ],
          )
        : btn;

    if (widget.tooltip != null && widget.tooltip!.isNotEmpty) {
      return KimTooltip(message: widget.tooltip!, child: withDot);
    }
    return withDot;
  }
}

class KimSelectItem<T> {
  final T value;
  final String label;
  final bool enabled;
  final String? tooltip;

  const KimSelectItem({
    required this.value,
    required this.label,
    this.enabled = true,
    this.tooltip,
  });
}

class KimDropdown<T> extends StatefulWidget {
  final T? value;
  final List<KimSelectItem<T>> items;
  final ValueChanged<T?>? onChanged;
  final double? minWidth;
  final double? maxWidth;
  final double fontSize;
  final EdgeInsetsGeometry padding;
  final String? tooltip;
  final String emptyText;
  final VoidCallback? onTapOpen;

  const KimDropdown({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.minWidth,
    this.maxWidth,
    this.fontSize = 13,
    this.padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    this.tooltip,
    this.emptyText = '',
    this.onTapOpen,
  });

  @override
  State<KimDropdown<T>> createState() => _KimDropdownState<T>();
}

class _KimDropdownState<T> extends State<KimDropdown<T>> {
  final Object _menuOwner = Object();
  final GlobalKey _triggerKey = GlobalKey();
  final GlobalKey<PopupMenuButtonState<T>> _popupKey = GlobalKey();
  bool _hovered = false;
  bool _flutterMenuOpen = false;

  void _openFlutterMenu() {
    if (_flutterMenuOpen ||
        widget.items.isEmpty ||
        _popupKey.currentState == null) {
      return;
    }
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    _flutterMenuOpen = true;
    _popupKey.currentState?.showButtonMenu();
  }

  Future<void> _openNativeMenu(NativeOverlayScope scope) async {
    final showMenuFn = scope.onShowMenu;
    if (showMenuFn == null || widget.items.isEmpty) return;
    if (scope.shouldSuppressMenuOpen?.call(_menuOwner) == true) return;
    final box = _triggerKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final origin = box.localToGlobal(Offset.zero);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final rect = Rect.fromLTWH(
      origin.dx * dpr,
      origin.dy * dpr,
      box.size.width * dpr,
      box.size.height * dpr,
    );
    widget.onTapOpen?.call();
    final options = widget.items
        .map<NativeMenuOption>((item) => (
              label: item.label,
              enabled: item.enabled,
              selected: item.value == widget.value,
            ))
        .toList();
    final pickedIdx = await showMenuFn(
      _menuOwner,
      options,
      rect,
      dpr,
      widget.minWidth ?? 0,
    );
    if (!mounted || pickedIdx == null) return;
    if (pickedIdx < 0 || pickedIdx >= widget.items.length) return;
    final item = widget.items[pickedIdx];
    if (item.enabled) {
      widget.onChanged?.call(item.value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onChanged != null;
    final scope = NativeOverlayScope.maybeOf(context);
    final useNativeMenu =
        (scope?.enabled ?? false) && scope?.onShowMenu != null;
    final currentLabel = widget.items
            .where((e) => e.value == widget.value)
            .firstOrNull
            ?.label ??
        (widget.items.isNotEmpty ? widget.items.first.label : widget.emptyText);

    final triggerPill = AnimatedContainer(
      key: _triggerKey,
      duration: const Duration(milliseconds: 120),
      constraints: BoxConstraints(
        minWidth: widget.minWidth ?? 0,
        maxWidth: widget.maxWidth ?? double.infinity,
      ),
      padding: widget.padding,
      decoration: BoxDecoration(
        color: KimTheme.cardBg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: KimTheme.border),
        boxShadow: kimHoverBorderShadow(Colors.white, enabled && _hovered),
      ),
      foregroundDecoration:
          kimHoverBorderForeground(Colors.white, enabled && _hovered),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              currentLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: KimTheme.text,
                fontSize: widget.fontSize,
              ),
            ),
          ),
          const SizedBox(width: 4),
          const Icon(Icons.keyboard_arrow_down,
              size: 16, color: KimTheme.textMuted),
        ],
      ),
    );

    final box = KimFocusable(
      enabled: enabled,
      borderRadius: 6,
      onActivate: enabled
          ? () {
              if (useNativeMenu) {
                unawaited(_openNativeMenu(scope!));
              } else {
                _openFlutterMenu();
              }
            }
          : null,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: useNativeMenu
            ? GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: enabled ? () => unawaited(_openNativeMenu(scope!)) : null,
                child: triggerPill,
              )
            : ExcludeFocus(
                child: PopupMenuButton<T>(
                  key: _popupKey,
                  enabled: enabled,
                  tooltip: '',
                  color: KimTheme.cardBg,
                  surfaceTintColor: Colors.transparent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                    side: const BorderSide(color: KimTheme.border),
                  ),
                  onOpened: () {
                    _flutterMenuOpen = true;
                    widget.onTapOpen?.call();
                  },
                  onCanceled: () {
                    _flutterMenuOpen = false;
                  },
                  onSelected: (v) {
                    _flutterMenuOpen = false;
                    widget.onChanged?.call(v);
                  },
                  itemBuilder: (ctx) {
                    return widget.items.map((item) {
                      final selected = item.value == widget.value;
                      return _SafePopupMenuItem<T>(
                        value: item.value,
                        enabled: item.enabled,
                        height: 34,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 1),
                        child: _KimDropdownItemTile(
                          label: item.label,
                          selected: selected,
                          enabled: item.enabled,
                        ),
                      );
                    }).toList();
                  },
                  child: triggerPill,
                ),
              ),
      ),
    );

    if (widget.tooltip != null && widget.tooltip!.isNotEmpty) {
      return KimTooltip(message: widget.tooltip!, child: box);
    }
    return box;
  }
}

class _SafePopupMenuItem<T> extends PopupMenuItem<T> {
  const _SafePopupMenuItem({
    super.key,
    super.value,
    super.enabled,
    super.height,
    super.padding,
    required super.child,
  });

  @override
  PopupMenuItemState<T, PopupMenuItem<T>> createState() =>
      _SafePopupMenuItemState<T>();
}

class _SafePopupMenuItemState<T>
    extends PopupMenuItemState<T, _SafePopupMenuItem<T>> {
  @override
  void handleTap() {
    // 防止遥控器连按/按键抖动在下拉菜单退场动画期间二次触发 Navigator.pop，
    // 误把底层根路由（如 OverlayHostPage / HomePage）弹出导致界面卡死纯黑。
    final route = ModalRoute.of(context);
    if (route == null || !route.isCurrent) return;
    final nav = Navigator.maybeOf(context);
    if (nav == null || !nav.canPop()) return;
    super.handleTap();
  }
}

class _KimDropdownItemTile extends StatefulWidget {
  final String label;
  final bool selected;
  final bool enabled;

  const _KimDropdownItemTile({
    required this.label,
    required this.selected,
    required this.enabled,
  });

  @override
  State<_KimDropdownItemTile> createState() => _KimDropdownItemTileState();
}

class _KimDropdownItemTileState extends State<_KimDropdownItemTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final activeHover = widget.enabled && _hovered;
    return MouseRegion(
      cursor:
          widget.enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: widget.selected
              ? KimTheme.accent
              : (activeHover
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.transparent),
          borderRadius: BorderRadius.circular(5),
          boxShadow: kimHoverBorderShadow(Colors.white, activeHover),
        ),
        foregroundDecoration: kimHoverBorderForeground(
          Colors.white,
          activeHover,
          radius: 5,
        ),
        child: Text(
          widget.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13,
            color: !widget.enabled
                ? const Color(0xFF7A8794)
                : (widget.selected || activeHover
                    ? Colors.white
                    : const Color(0xFFE6EDF3)),
            fontWeight: widget.selected ? FontWeight.w600 : FontWeight.normal,
          ),
        ),
      ),
    );
  }
}

class PosterImage extends StatefulWidget {
  final String rawUrl;
  final int cacheWidth;

  const PosterImage({
    super.key,
    required this.rawUrl,
    this.cacheWidth = kPosterTargetWidth,
  });

  @override
  State<PosterImage> createState() => _PosterImageState();
}

class _PosterImageState extends State<PosterImage> {
  bool _useRefererFallback = false;
  bool _failed = false;

  @override
  void didUpdateWidget(covariant PosterImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rawUrl != widget.rawUrl ||
        oldWidget.cacheWidth != widget.cacheWidth) {
      _useRefererFallback = false;
      _failed = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_failed || widget.rawUrl.trim().isEmpty) {
      return const ColoredBox(color: Color(0xFF222222));
    }

    final provider = posterImageProvider(
      widget.rawUrl,
      targetWidth: widget.cacheWidth,
      forceRefererFallback: _useRefererFallback,
    );
    if (provider == null) {
      return const ColoredBox(color: Color(0xFF222222));
    }

    final canFallbackWithReferer = !_useRefererFallback &&
        provider is SitePosterImage &&
        provider.source.headers.isEmpty &&
        !provider.retryWithoutReferer;

    return Image(
      image: provider,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      filterQuality: FilterQuality.low,
      errorBuilder: (_, _, _) {
        final failedUrl = widget.rawUrl;
        final failedWidth = widget.cacheWidth;
        if (canFallbackWithReferer) {
          PaintingBinding.instance.imageCache.evict(provider);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted ||
                widget.rawUrl != failedUrl ||
                widget.cacheWidth != failedWidth) {
              return;
            }
            setState(() => _useRefererFallback = true);
          });
        } else if (!_failed) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted ||
                widget.rawUrl != failedUrl ||
                widget.cacheWidth != failedWidth) {
              return;
            }
            setState(() => _failed = true);
          });
        }
        return const ColoredBox(color: Color(0xFF222222));
      },
    );
  }
}

class GlobalToastOverlay extends StatelessWidget {
  final String? text;
  final EdgeInsetsGeometry padding;
  final double maxWidth;
  final Color? borderColor;

  const GlobalToastOverlay({
    super.key,
    required this.text,
    this.padding = const EdgeInsets.only(top: 24),
    this.maxWidth = 680,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    final visible = text != null && text!.isNotEmpty;
    return IgnorePointer(
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: padding,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 200),
            opacity: visible ? 1.0 : 0.0,
            child: AnimatedSlide(
              duration: const Duration(milliseconds: 200),
              offset: visible ? Offset.zero : const Offset(0, -0.3),
              child: Container(
                constraints: BoxConstraints(maxWidth: maxWidth),
                padding:
                    const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xF512161C),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: borderColor ?? Colors.white.withValues(alpha: 0.18),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.7),
                      blurRadius: 36,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: Text(
                  text ?? '',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Color(0xFFF0F6FC),
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
