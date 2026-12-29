import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';
import '../theme.dart';

/// 无系统边框模式下的自定义桌面顶栏高度（逻辑像素）。
const double kKimWindowTitleBarHeight = 32.0;

/// 桌面端播放器风格无边框自定义顶栏：
/// 彻底接管标题显示、拖拽移动、双击最大化/还原、置顶与窗口三键，
/// 避免 Windows 原生标题栏在窗口失焦时变灰破坏观影沉浸感。
class KimWindowTitleBar extends StatefulWidget {
  final String title;
  final bool playerStyle;
  final bool alwaysOnTop;
  final bool isFullscreen;
  final VoidCallback onToggleAlwaysOnTop;
  final VoidCallback? onToggleFullscreen;
  final VoidCallback? onBack;

  const KimWindowTitleBar({
    super.key,
    required this.title,
    this.playerStyle = false,
    this.alwaysOnTop = false,
    this.isFullscreen = false,
    required this.onToggleAlwaysOnTop,
    this.onToggleFullscreen,
    this.onBack,
  });

  @override
  State<KimWindowTitleBar> createState() => _KimWindowTitleBarState();
}

class _KimWindowTitleBarState extends State<KimWindowTitleBar>
    with WindowListener {
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    try {
      windowManager.addListener(this);
    } catch (_) {}
    _syncMaximized();
  }

  @override
  void dispose() {
    try {
      windowManager.removeListener(this);
    } catch (_) {}
    super.dispose();
  }

  Future<void> _syncMaximized() async {
    try {
      final m = await windowManager.isMaximized();
      if (mounted && m != _maximized) {
        setState(() => _maximized = m);
      }
    } catch (_) {}
  }

  @override
  void onWindowMaximize() {
    if (mounted && !_maximized) setState(() => _maximized = true);
  }

  @override
  void onWindowUnmaximize() {
    if (mounted && _maximized) setState(() => _maximized = false);
  }

  @override
  void onWindowRestore() => _syncMaximized();

  Future<void> _startDrag() async {
    try {
      await windowManager.startDragging();
    } catch (_) {}
  }

  Future<void> _toggleMaximize() async {
    try {
      final m = await windowManager.isMaximized();
      if (m) {
        await windowManager.unmaximize();
      } else {
        await windowManager.maximize();
      }
    } catch (_) {}
  }

  Future<void> _minimize() async {
    try {
      await windowManager.minimize();
    } catch (_) {}
  }

  Future<void> _close() async {
    try {
      await windowManager.close();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final isPlayer = widget.playerStyle;
    final bgColor = isPlayer ? Colors.black : const Color(0xFF0C0F14);
    final bottomBorderColor = isPlayer
        ? const Color(0xFF141820)
        : KimTheme.border.withValues(alpha: 0.7);
    final titleColor =
        isPlayer ? const Color(0xFFD0D7DE) : const Color(0xFFC9D1D9);
    final iconColor =
        isPlayer ? const Color(0xFFB1BAC4) : const Color(0xFFC9D1D9);

    return Container(
      height: kKimWindowTitleBarHeight,
      decoration: BoxDecoration(
        color: bgColor,
        border: Border(
          bottom: BorderSide(color: bottomBorderColor, width: 1),
        ),
      ),
      child: Row(
        children: [
          if (widget.onBack != null)
            _CaptionIconButton(
              width: 38,
              tooltip: '返回首页 (Esc)',
              hoverColor: Colors.white.withValues(alpha: 0.09),
              onTap: widget.onBack!,
              child: Icon(
                Icons.arrow_back_rounded,
                size: 16,
                color: titleColor,
              ),
            ),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) => _startDrag(),
              onDoubleTap: _toggleMaximize,
              child: Padding(
                padding: EdgeInsets.only(
                  left: widget.onBack != null ? 4 : 12,
                  right: 12,
                ),
                child: Row(
                  children: [
                    Image.asset(
                      'assets/icon.png',
                      width: 15,
                      height: 15,
                      filterQuality: FilterQuality.high,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        widget.title.isEmpty ? 'KimBoxTV' : widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: titleColor,
                          fontSize: 12.5,
                          fontWeight:
                              isPlayer ? FontWeight.w500 : FontWeight.w600,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          _CaptionIconButton(
            width: 38,
            tooltip: widget.alwaysOnTop ? '取消窗口置顶' : '窗口置顶',
            hoverColor: widget.alwaysOnTop
                ? KimTheme.accent.withValues(alpha: 0.22)
                : Colors.white.withValues(alpha: 0.08),
            backgroundColor: widget.alwaysOnTop
                ? KimTheme.accent.withValues(alpha: 0.14)
                : Colors.transparent,
            onTap: widget.onToggleAlwaysOnTop,
            child: Transform.rotate(
              angle: widget.alwaysOnTop ? 0.0 : 0.45,
              child: Icon(
                widget.alwaysOnTop
                    ? Icons.push_pin_rounded
                    : Icons.push_pin_outlined,
                size: 14,
                color: widget.alwaysOnTop ? const Color(0xFFFF6B73) : iconColor,
              ),
            ),
          ),
          if (widget.onToggleFullscreen != null)
            _CaptionIconButton(
              width: 38,
              tooltip: widget.isFullscreen ? '退出全屏 (F11 / Esc)' : '全屏显示 (F11)',
              hoverColor: Colors.white.withValues(alpha: 0.08),
              onTap: widget.onToggleFullscreen!,
              child: CustomPaint(
                size: const Size(11, 11),
                painter: KimFullscreenGlyphPainter(
                  iconColor,
                  exit: widget.isFullscreen,
                ),
              ),
            ),
          _CaptionIconButton(
            width: 44,
            tooltip: '最小化',
            hoverColor: Colors.white.withValues(alpha: 0.08),
            onTap: _minimize,
            child: CustomPaint(
              size: const Size(10, 10),
              painter: _MinimizeGlyphPainter(iconColor),
            ),
          ),
          _CaptionIconButton(
            width: 44,
            tooltip: _maximized ? '向下还原' : '最大化',
            hoverColor: Colors.white.withValues(alpha: 0.08),
            onTap: _toggleMaximize,
            child: CustomPaint(
              size: const Size(10, 10),
              painter: _MaximizeGlyphPainter(iconColor, maximized: _maximized),
            ),
          ),
          _CaptionIconButton(
            width: 46,
            tooltip: '关闭',
            hoverColor: const Color(0xFFE81123),
            hoverChild: CustomPaint(
              size: const Size(10, 10),
              painter: _CloseGlyphPainter(Colors.white),
            ),
            onTap: _close,
            child: CustomPaint(
              size: const Size(10, 10),
              painter: _CloseGlyphPainter(iconColor),
            ),
          ),
        ],
      ),
    );
  }
}

class _CaptionIconButton extends StatefulWidget {
  final double width;
  final String tooltip;
  final Color backgroundColor;
  final Color hoverColor;
  final VoidCallback onTap;
  final Widget child;
  final Widget? hoverChild;

  const _CaptionIconButton({
    required this.width,
    required this.tooltip,
    this.backgroundColor = Colors.transparent,
    required this.hoverColor,
    required this.onTap,
    required this.child,
    this.hoverChild,
  });

  @override
  State<_CaptionIconButton> createState() => _CaptionIconButtonState();
}

class _CaptionIconButtonState extends State<_CaptionIconButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 450),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 90),
            width: widget.width,
            height: kKimWindowTitleBarHeight,
            color: _hovered ? widget.hoverColor : widget.backgroundColor,
            alignment: Alignment.center,
            child: (_hovered && widget.hoverChild != null)
                ? widget.hoverChild
                : widget.child,
          ),
        ),
      ),
    );
  }
}

class KimFullscreenGlyphPainter extends CustomPainter {
  final Color color;
  final bool exit;
  const KimFullscreenGlyphPainter(this.color, {this.exit = false});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.25
      ..strokeCap = StrokeCap.square
      ..strokeJoin = StrokeJoin.miter
      ..style = PaintingStyle.stroke;
    final w = size.width;
    final h = size.height;
    final arm = (w * 0.34).clamp(2.5, 4.5);

    if (!exit) {
      final path = Path()
        ..moveTo(0.5, arm)
        ..lineTo(0.5, 0.5)
        ..lineTo(arm, 0.5)
        ..moveTo(w - arm, 0.5)
        ..lineTo(w - 0.5, 0.5)
        ..lineTo(w - 0.5, arm)
        ..moveTo(0.5, h - arm)
        ..lineTo(0.5, h - 0.5)
        ..lineTo(arm, h - 0.5)
        ..moveTo(w - arm, h - 0.5)
        ..lineTo(w - 0.5, h - 0.5)
        ..lineTo(w - 0.5, h - arm);
      canvas.drawPath(path, paint);
    } else {
      final path = Path()
        ..moveTo(0.5, arm)
        ..lineTo(arm, arm)
        ..lineTo(arm, 0.5)
        ..moveTo(w - arm, 0.5)
        ..lineTo(w - arm, arm)
        ..lineTo(w - 0.5, arm)
        ..moveTo(0.5, h - arm)
        ..lineTo(arm, h - arm)
        ..lineTo(arm, h - 0.5)
        ..moveTo(w - arm, h - 0.5)
        ..lineTo(w - arm, h - arm)
        ..lineTo(w - 0.5, h - arm);
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(KimFullscreenGlyphPainter old) =>
      old.color != color || old.exit != exit;
}

class _MinimizeGlyphPainter extends CustomPainter {
  final Color color;
  const _MinimizeGlyphPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.1
      ..style = PaintingStyle.stroke;
    final y = (size.height / 2).floorToDouble() + 0.5;
    canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
  }

  @override
  bool shouldRepaint(_MinimizeGlyphPainter old) => old.color != color;
}

class _MaximizeGlyphPainter extends CustomPainter {
  final Color color;
  final bool maximized;
  const _MaximizeGlyphPainter(this.color, {required this.maximized});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.1
      ..style = PaintingStyle.stroke;
    if (!maximized) {
      canvas.drawRect(
        Rect.fromLTWH(0.5, 0.5, size.width - 1, size.height - 1),
        paint,
      );
      return;
    }
    // 双层重叠方框表示“向下还原”
    canvas.drawRect(
      Rect.fromLTWH(0.5, 2.5, size.width - 3, size.height - 3),
      paint,
    );
    final back = Path()
      ..moveTo(2.5, 2.5)
      ..lineTo(2.5, 0.5)
      ..lineTo(size.width - 0.5, 0.5)
      ..lineTo(size.width - 0.5, size.height - 2.5)
      ..lineTo(size.width - 2.5, size.height - 2.5);
    canvas.drawPath(back, paint);
  }

  @override
  bool shouldRepaint(_MaximizeGlyphPainter old) =>
      old.color != color || old.maximized != maximized;
}

class _CloseGlyphPainter extends CustomPainter {
  final Color color;
  const _CloseGlyphPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.15
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    canvas.drawLine(
      const Offset(0.5, 0.5),
      Offset(size.width - 0.5, size.height - 0.5),
      paint,
    );
    canvas.drawLine(
      Offset(size.width - 0.5, 0.5),
      Offset(0.5, size.height - 0.5),
      paint,
    );
  }

  @override
  bool shouldRepaint(_CloseGlyphPainter old) => old.color != color;
}
