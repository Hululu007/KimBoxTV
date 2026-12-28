import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/remote_input_service.dart';
import '../../core/search_suggest_service.dart';
import '../theme.dart';
import 'common_widgets.dart';
import 'kim_focusable.dart';

/// 遥控器/手柄专用虚拟键盘搜索弹窗（左侧 6×6 首拼/数字键盘 + 右侧实时联想列表）。
///
/// 返回确认搜索的关键词，取消返回 `null`。
Future<String?> showRemoteSearchKeyboardDialog(
  BuildContext context, {
  String initialText = '',
  Future<List<SearchSuggestion>> Function(String query)? suggestLoader,
}) {
  return showDialog<String>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.72),
    builder: (_) => _RemoteSearchKeyboardDialog(
      initialText: initialText,
      suggestLoader: suggestLoader,
    ),
  );
}

class _RemoteSearchKeyboardDialog extends StatefulWidget {
  final String initialText;
  final Future<List<SearchSuggestion>> Function(String query)? suggestLoader;

  const _RemoteSearchKeyboardDialog({
    required this.initialText,
    this.suggestLoader,
  });

  @override
  State<_RemoteSearchKeyboardDialog> createState() =>
      _RemoteSearchKeyboardDialogState();
}

class _RemoteSearchKeyboardDialogState
    extends State<_RemoteSearchKeyboardDialog> {
  static const List<String> _keys = <String>[
    'A', 'B', 'C', 'D', 'E', 'F',
    'G', 'H', 'I', 'J', 'K', 'L',
    'M', 'N', 'O', 'P', 'Q', 'R',
    'S', 'T', 'U', 'V', 'W', 'X',
    'Y', 'Z', '0', '1', '2', '3',
    '4', '5', '6', '7', '8', '9',
  ];

  late String _text;
  Timer? _debounce;
  int _seq = 0;
  bool _loading = false;
  bool _closed = false;
  List<SearchSuggestion> _suggestions = const [];

  void _close([String? result]) {
    if (_closed || !mounted) return;
    _closed = true;
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop(result);
    }
  }

  @override
  void initState() {
    super.initState();
    _text = widget.initialText.trim();
    RemoteInputService.instance.pushHandler(_handleRemoteShortcut);
    if (_text.isNotEmpty) {
      _scheduleSuggest(_text);
    }
  }

  @override
  void dispose() {
    RemoteInputService.instance.popHandler(_handleRemoteShortcut);
    _debounce?.cancel();
    super.dispose();
  }

  bool _handleRemoteShortcut(RemoteAction action, bool isRepeat) {
    if (isRepeat) return false;
    // 手柄快捷操作：X 退格、Y 清空、Start 直接搜索、B 返回关闭
    if (action == RemoteAction.episodes) {
      _backspace();
      return true;
    }
    if (action == RemoteAction.settings) {
      _clear();
      return true;
    }
    if (action == RemoteAction.fullscreen) {
      _submit(_text);
      return true;
    }
    if (action == RemoteAction.back) {
      _close();
      return true;
    }
    return false;
  }

  void _append(String ch) {
    if (_text.length >= 40) return;
    setState(() => _text += ch);
    _scheduleSuggest(_text);
  }

  void _backspace() {
    if (_text.isEmpty) return;
    setState(() => _text = _text.substring(0, _text.length - 1));
    _scheduleSuggest(_text);
  }

  void _clear() {
    if (_text.isEmpty) return;
    setState(() {
      _text = '';
      _suggestions = const [];
      _loading = false;
    });
    _debounce?.cancel();
    _seq++;
  }

  void _submit(String raw) {
    final q = raw.trim();
    if (q.isEmpty) return;
    _close(q);
  }

  void _scheduleSuggest(String raw) {
    final q = raw.trim();
    _debounce?.cancel();
    _seq++;
    if (q.isEmpty) {
      setState(() {
        _suggestions = const [];
        _loading = false;
      });
      return;
    }
    final mySeq = _seq;
    _debounce = Timer(const Duration(milliseconds: 200), () async {
      if (!mounted || mySeq != _seq) return;
      setState(() => _loading = true);
      final loader = widget.suggestLoader ??
          (String query) => SearchSuggestService.suggest(query, limit: 10);
      List<SearchSuggestion> list = const [];
      try {
        list = await loader(q);
      } catch (_) {}
      if (!mounted || mySeq != _seq) return;
      setState(() {
        _loading = false;
        _suggestions = list;
      });
    });
  }

  KeyEventResult _handlePhysicalKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (event is KeyDownEvent && RemoteInputService.isBackKey(key)) {
      if (RemoteInputService.instance.consumeBackGuard()) {
        _close();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.backspace) {
      _backspace();
      return KeyEventResult.handled;
    }
    final ch = event.character;
    if (ch != null && ch.length == 1) {
      final code = ch.codeUnitAt(0);
      final isAsciiPrint = (code >= 48 && code <= 57) ||
          (code >= 65 && code <= 90) ||
          (code >= 97 && code <= 122) ||
          code == 32;
      if (isAsciiPrint) {
        _append(ch.toUpperCase());
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return FocusScope(
      autofocus: true,
      onKeyEvent: _handlePhysicalKey,
      child: Dialog(
        backgroundColor: KimTheme.toolbarBg,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: KimTheme.border),
        ),
        child: SizedBox(
          width: 780,
          height: 500,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 顶部标题与输入预览框
                Row(
                  children: [
                    const Icon(
                      Icons.keyboard_rounded,
                      size: 20,
                      color: KimTheme.cyan,
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      '遥控器搜索键盘',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: KimTheme.text,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        '支持片名首拼联想 · 手柄 X 退格 / Y 清空 / Start 搜索',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: KimTheme.textMuted,
                        ),
                      ),
                    ),
                    KimButton(
                      variant: KimButtonVariant.ghost,
                      tooltip: '关闭',
                      padding: const EdgeInsets.all(6),
                      onPressed: () => _close(),
                      child: const Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: KimTheme.textMuted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // 输入内容显示栏
                Container(
                  height: 44,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: KimTheme.inputBg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: _text.isEmpty ? KimTheme.border : KimTheme.cyan,
                    ),
                  ),
                  alignment: Alignment.centerLeft,
                  child: Row(
                    children: [
                      const Icon(
                        Icons.search_rounded,
                        size: 18,
                        color: KimTheme.textMuted,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _text.isEmpty ? '点选下方字母输入首拼，例如 TMD / LL...' : _text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: _text.isEmpty
                                ? FontWeight.normal
                                : FontWeight.w600,
                            letterSpacing: _text.isEmpty ? 0 : 1.0,
                            color: _text.isEmpty
                                ? KimTheme.textMuted
                                : KimTheme.text,
                          ),
                        ),
                      ),
                      if (_loading)
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: KimTheme.cyan,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                // 主体左右分栏：左 6×6 虚拟键盘，右实时联想列表
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: 404,
                        child: Column(
                          children: [
                            // 快捷操作行
                            Row(
                              children: [
                                Expanded(
                                  child: _VirtualKeyTile(
                                    label: '⌫ 退格',
                                    secondary: true,
                                    onTap: _backspace,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: _VirtualKeyTile(
                                    label: '清空',
                                    secondary: true,
                                    onTap: _clear,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: _VirtualKeyTile(
                                    label: '空格',
                                    secondary: true,
                                    onTap: () => _append(' '),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 2,
                                  child: _VirtualKeyTile(
                                    label: '🔍 搜索',
                                    primary: true,
                                    onTap: () => _submit(_text),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            // 6×6 字母与数字网格
                            Expanded(
                              child: GridView.builder(
                                physics: const NeverScrollableScrollPhysics(),
                                gridDelegate:
                                    const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 6,
                                  mainAxisSpacing: 8,
                                  crossAxisSpacing: 8,
                                  childAspectRatio: 1.32,
                                ),
                                itemCount: _keys.length,
                                itemBuilder: (_, i) {
                                  final k = _keys[i];
                                  return _VirtualKeyTile(
                                    label: k,
                                    autofocus: i == 0,
                                    onTap: () => _append(k),
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 16),
                      Container(width: 1, color: KimTheme.border),
                      const SizedBox(width: 16),
                      // 右侧实时联想列表
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Text(
                                  '首拼联想',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: KimTheme.textMuted,
                                  ),
                                ),
                                const Spacer(),
                                if (_suggestions.isNotEmpty)
                                  Text(
                                    '${_suggestions.length} 条 · 按 → 选中',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: KimTheme.cyanText,
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Expanded(
                              child: _suggestions.isEmpty
                                  ? Center(
                                      child: Text(
                                        _text.isEmpty
                                            ? '输入首拼后将在此实时显示片名\n按方向右键即可快速选中搜索'
                                            : (_loading
                                                ? '正在联想片名…'
                                                : '暂无联想结果，可直接按「🔍 搜索」'),
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          height: 1.6,
                                          color: KimTheme.textMuted,
                                        ),
                                      ),
                                    )
                                  : ListView.separated(
                                      itemCount: _suggestions.length,
                                      separatorBuilder: (_, _) =>
                                          const SizedBox(height: 6),
                                      itemBuilder: (_, idx) {
                                        final item = _suggestions[idx];
                                        return _RemoteSuggestTile(
                                          item: item,
                                          onTap: () => _submit(item.title),
                                        );
                                      },
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _VirtualKeyTile extends StatefulWidget {
  final String label;
  final bool autofocus;
  final bool primary;
  final bool secondary;
  final VoidCallback onTap;

  const _VirtualKeyTile({
    required this.label,
    this.autofocus = false,
    this.primary = false,
    this.secondary = false,
    required this.onTap,
  });

  @override
  State<_VirtualKeyTile> createState() => _VirtualKeyTileState();
}

class _VirtualKeyTileState extends State<_VirtualKeyTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final bg = widget.primary
        ? (_hovered ? KimTheme.accentHover : KimTheme.accent)
        : (widget.secondary
            ? (_hovered ? KimTheme.secondaryBtnHover : KimTheme.secondaryBtn)
            : (_hovered ? KimTheme.secondaryBtnHover : KimTheme.cardBg));
    return KimFocusable(
      autofocus: widget.autofocus,
      borderRadius: 8,
      autoScroll: false,
      onActivate: widget.onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: widget.primary ? KimTheme.accent : KimTheme.border,
              ),
            ),
            child: Text(
              widget.label,
              style: TextStyle(
                fontSize: widget.secondary || widget.primary ? 13 : 16,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RemoteSuggestTile extends StatefulWidget {
  final SearchSuggestion item;
  final VoidCallback onTap;

  const _RemoteSuggestTile({
    required this.item,
    required this.onTap,
  });

  @override
  State<_RemoteSuggestTile> createState() => _RemoteSuggestTileState();
}

class _RemoteSuggestTileState extends State<_RemoteSuggestTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final meta = item.subtitle?.trim() ?? '';
    return KimFocusable(
      borderRadius: 7,
      onActivate: widget.onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: _hovered
                  ? Colors.white.withValues(alpha: 0.10)
                  : KimTheme.cardBg,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: KimTheme.border),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.movie_outlined,
                  size: 15,
                  color: KimTheme.cyanText,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: KimTheme.text,
                        ),
                      ),
                      if (meta.isNotEmpty)
                        Text(
                          meta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            color: KimTheme.textMuted,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
