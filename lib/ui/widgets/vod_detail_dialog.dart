import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/app_controller.dart';
import '../../core/models.dart';
import '../theme.dart';
import 'common_widgets.dart';

/// Opens the desktop 2-column video detail & episode selection dialog.
Future<void> showVodDetailModal(
  BuildContext context, {
  required VideoItem item,
  VideoDetail? preloadedDetail,
}) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.74),
    builder: (ctx) => _VodDetailDialog(
      item: item,
      preloadedDetail: preloadedDetail,
    ),
  );
}

class _VodDetailDialog extends ConsumerStatefulWidget {
  final VideoItem item;
  final VideoDetail? preloadedDetail;

  const _VodDetailDialog({
    required this.item,
    this.preloadedDetail,
  });

  @override
  ConsumerState<_VodDetailDialog> createState() => _VodDetailDialogState();
}

class _VodDetailDialogState extends ConsumerState<_VodDetailDialog> {
  final ScrollController _sourceScrollCtrl = ScrollController();
  VideoDetail? _detail;
  bool _loading = true;
  String? _error;
  int _selectedSourceIdx = 0;

  @override
  void dispose() {
    _sourceScrollCtrl.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    final pre = widget.preloadedDetail;
    if (pre != null) {
      _detail = pre;
      _loading = false;
      _selectedSourceIdx = AppController.resolveInitialSourceIndex(pre);
    } else {
      _loadDetail();
    }
  }

  Future<void> _loadDetail() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final ctrl = ref.read(appControllerProvider.notifier);
    final st = ref.read(appControllerProvider);
    final res = await ctrl.fetchDetailForPreview(
      widget.item.vodId,
      siteKey: widget.item.siteKey ?? st.activeSiteKey,
      vodName: widget.item.vodName,
    );
    if (!mounted) return;
    if (res.detail == null) {
      setState(() {
        _loading = false;
        _error = res.error ?? '获取详情失败';
      });
      return;
    }
    setState(() {
      _detail = res.detail;
      _loading = false;
      _selectedSourceIdx = AppController.resolveInitialSourceIndex(res.detail!);
    });
  }

  String _lastWatchedLabel(HistoryItem hist) {
    final timeStr = hist.position > 0
        ? AppController.fmtTime(hist.position)
        : '未开始';
    final parts = [
      hist.epName.isNotEmpty ? hist.epName : '第${hist.epIndex + 1}集',
      if (hist.source.isNotEmpty) hist.source,
      timeStr,
    ];
    return '上次播放：${parts.join(' · ')}';
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = ref.read(appControllerProvider.notifier);
    final mq = MediaQuery.sizeOf(context);
    final width = math.min(920.0, mq.width - 40);
    final height = math.min(580.0, mq.height - 40);

    final detail = _detail;
    final title = detail?.vodName.isNotEmpty == true
        ? detail!.vodName
        : widget.item.vodName;
    final pic =
        detail?.vodPic.isNotEmpty == true ? detail!.vodPic : widget.item.vodPic;
    final remarks = detail?.vodRemarks.isNotEmpty == true
        ? detail!.vodRemarks
        : widget.item.vodRemarks;
    final meta = [
      detail?.year.trim() ?? '',
      detail?.area.trim() ?? '',
      detail?.typeName.trim() ?? '',
    ].where((s) => s.isNotEmpty).join(' · ');

    final sources = detail?.playSources ?? const <PlaySource>[];
    final safeSourceIdx = sources.isEmpty
        ? 0
        : _selectedSourceIdx.clamp(0, sources.length - 1);
    final episodes =
        sources.isEmpty ? const <Episode>[] : sources[safeSourceIdx].episodes;
    final hist = detail?.history;
    final histMatch = detail == null
        ? null
        : AppController.resolveHistoryEpisodeMatch(detail, safeSourceIdx);

    return Dialog(
      backgroundColor: KimTheme.toolbarBg,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: KimTheme.border),
      ),
      child: SizedBox(
        width: width,
        height: height,
        child: Row(
          children: [
            // 左侧：海报 + 影片元信息 + 上次播放 + 导演主演 + 剧情简介
            SizedBox(
              width: 320,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            width: 96,
                            height: 136,
                            color: KimTheme.cardBg,
                            child: PosterImage(
                              rawUrl: pic,
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                  height: 1.25,
                                ),
                              ),
                              if (meta.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  meta,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: KimTheme.textMuted,
                                    height: 1.35,
                                  ),
                                ),
                              ],
                              if (remarks.trim().isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  remarks.trim(),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: KimTheme.cyan,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (hist != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(
                          color: KimTheme.cardBg,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: KimTheme.cyan.withValues(alpha: 0.5),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.history_rounded,
                                size: 14, color: KimTheme.cyan),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                _lastWatchedLabel(hist),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: KimTheme.text,
                                  height: 1.35,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (detail != null &&
                        (detail.director.trim().isNotEmpty ||
                            detail.actor.trim().isNotEmpty))
                      const SizedBox(height: 12)
                    else
                      const SizedBox(height: 14),
                    if (detail != null && detail.director.trim().isNotEmpty) ...[
                      _CreditRow(label: '导演', value: detail.director.trim()),
                      const SizedBox(height: 4),
                    ],
                    if (detail != null && detail.actor.trim().isNotEmpty) ...[
                      _CreditRow(label: '主演', value: detail.actor.trim()),
                      const SizedBox(height: 10),
                    ],
                    const Text(
                      '剧情简介',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: SingleChildScrollView(
                        child: Text(
                          detail == null
                              ? (_loading ? '正在加载简介...' : '')
                              : (detail.content.trim().isNotEmpty
                                  ? detail.content.trim()
                                  : '暂无详细简介。'),
                          style: const TextStyle(
                            fontSize: 13,
                            color: KimTheme.textMuted,
                            height: 1.65,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Container(width: 1, color: KimTheme.border),
            // 右侧：选集播放 + 线路切换 + 三列剧集网格
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text(
                          '选集播放',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                        if (episodes.isNotEmpty) ...[
                          const SizedBox(width: 10),
                          Text(
                            '共 ${episodes.length} 集',
                            style: const TextStyle(
                              fontSize: 12,
                              color: KimTheme.textMuted,
                            ),
                          ),
                        ],
                        const Spacer(),
                        if (detail != null) ...[
                          KimButton(
                            variant: KimButtonVariant.ghost,
                            tooltip: detail.favorited ? '取消收藏' : '加入收藏',
                            padding: const EdgeInsets.all(6),
                            onPressed: () {
                              setState(() {
                                ctrl.toggleDetailFavorite(detail);
                              });
                            },
                            child: Icon(
                              detail.favorited
                                  ? Icons.star_rounded
                                  : Icons.star_outline_rounded,
                              size: 20,
                              color: detail.favorited
                                  ? const Color(0xFFF5C451)
                                  : KimTheme.textMuted,
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        KimButton(
                          variant: KimButtonVariant.ghost,
                          tooltip: '关闭',
                          padding: const EdgeInsets.all(6),
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Icon(
                            Icons.close_rounded,
                            size: 19,
                            color: KimTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_loading)
                      const Expanded(
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 26,
                                height: 26,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.4,
                                  color: KimTheme.accent,
                                ),
                              ),
                              SizedBox(height: 12),
                              Text(
                                '正在获取影片详情与选集...',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: KimTheme.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    else if (_error != null)
                      Expanded(
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _error!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 14,
                                  color: KimTheme.textMuted,
                                ),
                              ),
                              const SizedBox(height: 14),
                              KimButton(
                                label: '重试',
                                variant: KimButtonVariant.secondary,
                                onPressed: _loadDetail,
                              ),
                            ],
                          ),
                        ),
                      )
                    else if (sources.isEmpty || episodes.isEmpty)
                      const Expanded(
                        child: Center(
                          child: Text(
                            '该影片暂无可用播放线路或剧集。',
                            style: TextStyle(
                              fontSize: 14,
                              color: KimTheme.textMuted,
                            ),
                          ),
                        ),
                      )
                    else ...[
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 116),
                        child: Scrollbar(
                          controller: _sourceScrollCtrl,
                          thumbVisibility: true,
                          child: ScrollConfiguration(
                            behavior: ScrollConfiguration.of(context).copyWith(
                              scrollbars: false,
                            ),
                            child: SingleChildScrollView(
                              controller: _sourceScrollCtrl,
                              primary: false,
                              padding: const EdgeInsets.only(right: 10),
                              child: SizedBox(
                                width: double.infinity,
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    for (var i = 0; i < sources.length; i++)
                                      _SourcePill(
                                        label: sources[i].sourceName,
                                        selected: i == safeSourceIdx,
                                        hasHistory: hist != null &&
                                            (hist.source.isEmpty ||
                                                hist.source ==
                                                    sources[i].sourceName),
                                        onTap: () => setState(
                                            () => _selectedSourceIdx = i),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Expanded(
                        child: GridView.builder(
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            crossAxisSpacing: 8,
                            mainAxisSpacing: 8,
                            childAspectRatio: 3.1,
                          ),
                          itemCount: episodes.length,
                          itemBuilder: (_, idx) {
                            final ep = episodes[idx];
                            final isHistoryEp = histMatch?.epIdx == idx;
                            final resumeAt =
                                isHistoryEp ? histMatch!.resumeAt : 0.0;
                            return _EpisodeTile(
                              title: ep.title,
                              highlighted: isHistoryEp,
                              tooltip: isHistoryEp
                                  ? (resumeAt > 0
                                      ? '继续播放（上次看到 ${AppController.fmtTime(resumeAt)}）'
                                      : '上次播放这一集')
                                  : ep.title,
                              onTap: () {
                                Navigator.of(context).pop();
                                ctrl.playFromPreloadedDetail(
                                  detail!,
                                  sourceIdx: safeSourceIdx,
                                  epIdx: idx,
                                  resumeAt: resumeAt,
                                );
                              },
                            );
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CreditRow extends StatelessWidget {
  final String label;
  final String value;

  const _CreditRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: KimTheme.textMuted),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: KimTheme.text),
          ),
        ),
      ],
    );
  }
}

class _SourcePill extends StatefulWidget {
  final String label;
  final bool selected;
  final bool hasHistory;
  final VoidCallback onTap;

  const _SourcePill({
    required this.label,
    required this.selected,
    required this.hasHistory,
    required this.onTap,
  });

  @override
  State<_SourcePill> createState() => _SourcePillState();
}

class _SourcePillState extends State<_SourcePill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final bg = widget.selected
        ? (_hovered ? KimTheme.cyanLight : KimTheme.cyan)
        : KimTheme.cardBg;
    final borderColor = widget.selected ? KimTheme.cyan : KimTheme.border;
    final fg = widget.selected ? KimTheme.cyanTextDark : KimTheme.text;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderColor),
            boxShadow: kimHoverBorderShadow(Colors.white, _hovered),
          ),
          foregroundDecoration: kimHoverBorderForeground(
            Colors.white,
            _hovered,
            radius: 16,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
              ),
              if (widget.hasHistory && !widget.selected) ...[
                const SizedBox(width: 5),
                Container(
                  width: 6,
                  height: 6,
                  decoration: const BoxDecoration(
                    color: KimTheme.cyan,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _EpisodeTile extends StatefulWidget {
  final String title;
  final bool highlighted;
  final String tooltip;
  final VoidCallback onTap;

  const _EpisodeTile({
    required this.title,
    required this.highlighted,
    required this.tooltip,
    required this.onTap,
  });

  @override
  State<_EpisodeTile> createState() => _EpisodeTileState();
}

class _EpisodeTileState extends State<_EpisodeTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final Color bg;
    final Color border;
    final double borderWidth;
    if (widget.highlighted) {
      bg = KimTheme.cyan.withValues(alpha: _hovered ? 0.30 : 0.20);
      border = KimTheme.cyan;
      borderWidth = 1.5;
    } else {
      bg = KimTheme.cardBg;
      border = KimTheme.border;
      borderWidth = 1;
    }

    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: border,
                width: borderWidth,
              ),
              boxShadow: kimHoverBorderShadow(Colors.white, _hovered),
            ),
            foregroundDecoration:
                kimHoverBorderForeground(Colors.white, _hovered),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (widget.highlighted) ...[
                  const Icon(
                    Icons.play_arrow_rounded,
                    size: 16,
                    color: KimTheme.cyan,
                  ),
                  const SizedBox(width: 3),
                ],
                Flexible(
                  child: Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: widget.highlighted
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: widget.highlighted ? Colors.white : KimTheme.text,
                    ),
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
