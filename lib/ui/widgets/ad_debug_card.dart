import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/app_controller.dart';
import '../../core/modal_actions.dart';
import '../../core/models.dart';

class AdDebugCard extends ConsumerStatefulWidget {
  final VoidCallback onClose;

  const AdDebugCard({
    super.key,
    required this.onClose,
  });

  static String formatTitleLine(AdDebugSnapshot d) {
    final suffixParts = [
      if (d.siteName.trim().isNotEmpty) d.siteName.trim(),
      if (d.sourceName.trim().isNotEmpty) d.sourceName.trim(),
    ];
    final suffix = suffixParts.isNotEmpty ? ' (${suffixParts.join(' - ')})' : '';
    final base = d.title.trim();
    if (base.isEmpty && suffix.isEmpty) return '--';
    return '$base$suffix'.trim();
  }

  static String formatHost(String url) {
    final u = Uri.tryParse(url.trim());
    if (u != null && u.host.isNotEmpty) return u.host;
    return url.trim().isEmpty ? '--' : url.trim();
  }

  static String formatRelay(AdDebugSnapshot d) {
    if (!d.proxy) return '直连';
    final u = Uri.tryParse(d.playUrl.trim());
    final host = (u != null && u.host.isNotEmpty) ? u.host : '127.0.0.1';
    return '本地代理 $host';
  }

  static ({String badge, Color color, String modeText}) describeMode(
      AdDebugSnapshot? d) {
    if (d == null) {
      return (
        badge: '未播放',
        color: const Color(0xFF8B949E),
        modeText: '尚未播放',
      );
    }
    if (d.cut) {
      return (
        badge: '已剪辑',
        color: const Color(0xFF4ADE80),
        modeText:
            '剪辑（删除 ${d.cuts.length} 段 / ${d.removed.toStringAsFixed(1)}s）',
      );
    }
    if (!d.proxy) {
      return (
        badge: '直连',
        color: const Color(0xFF8B949E),
        modeText: '直连播放（未做广告处理）',
      );
    }
    if (d.wantCut) {
      return (
        badge: '无广告',
        color: const Color(0xFF8B949E),
        modeText: '未改动列表（无广告）',
      );
    }
    if (d.ranges.isNotEmpty) {
      return (
        badge: '跳过模式',
        color: const Color(0xFF60A5FA),
        modeText: '跳过（检测到 ${d.ranges.length} 段）',
      );
    }
    return (
      badge: '无广告',
      color: const Color(0xFF8B949E),
      modeText: '跳过模式（未检测到广告）',
    );
  }

  static String formatClock(double sec) {
    if (!sec.isFinite || sec < 0) return '--';
    final total = sec.round();
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  static String formatDurationLine(AdDebugSnapshot d, double mpvDuration) {
    final srcDur = d.sourceDuration > 0 ? d.sourceDuration : d.duration;
    final outDur = d.cut
        ? (d.duration > 0
            ? d.duration
            : (srcDur > d.removed ? srcDur - d.removed : mpvDuration))
        : (d.duration > 0 ? d.duration : mpvDuration);
    if (d.cut && srcDur > 0 && outDur > 0 && (srcDur - outDur).abs() >= 0.5) {
      return '${formatClock(srcDur)} → ${formatClock(outDur)}';
    }
    if (outDur > 0) return formatClock(outDur);
    if (srcDur > 0) return formatClock(srcDur);
    return '--';
  }

  static String formatFooterStatus(AppState st, AdDebugSnapshot? d) {
    if (d == null) return '尚未播放';
    var foot = d.cut ? '剪辑模式：列表里已无广告' : '不在广告区间';
    if (st.adHitIndex >= 0 && st.adHitIndex < d.ranges.length) {
      final target = d.ranges[st.adHitIndex];
      foot =
          '命中 #${st.adHitIndex + 1} → ${target.isTail ? '结尾' : formatClock(target.target)}';
    }
    if (st.adSkipLocked) foot += '（等待跳转生效）';
    return foot;
  }

  static String formatCopyText(AppState st) {
    final d = st.adDebug;
    final info = describeMode(d);
    final lines = <String>['广告调试 ${info.badge}'];
    if (d == null) {
      lines.add('状态：尚未播放');
      return lines.join('\n');
    }
    lines.add('标题：${formatTitleLine(d)}');
    lines.add('源主机：${formatHost(d.url)}');
    lines.add('中转：${formatRelay(d)}');
    lines.add('方式：${info.modeText}');
    lines.add('片长：${formatDurationLine(d, st.mpv.duration)}');
    if (d.resumeAt > 0) {
      final prefix = d.resumeAdjusted ? '已换算到 ' : '';
      lines.add('续播点：$prefix${formatClock(d.resumeAt)}');
    }
    if (d.cut && d.cuts.isNotEmpty) {
      lines.add('');
      lines.add('已删除 ${d.cuts.length} 段');
      for (var i = 0; i < d.cuts.length; i++) {
        final c = d.cuts[i];
        final dur = (c.end - c.start).toStringAsFixed(1);
        final segPart = c.segments > 0 ? '，${c.segments}片' : '';
        lines.add(
            '#${i + 1} ${formatClock(c.start)} – ${formatClock(c.end)}（${dur}s$segPart）');
      }
    } else if (d.ranges.isNotEmpty) {
      lines.add('');
      lines.add('检测到 ${d.ranges.length} 段');
      for (var i = 0; i < d.ranges.length; i++) {
        final r = d.ranges[i];
        final target = r.isTail ? '结尾' : formatClock(r.target);
        lines.add(
            '#${i + 1} ${formatClock(r.start)} – ${formatClock(r.end)} → $target');
      }
    } else {
      lines.add('');
      lines.add('未检测到广告区间');
    }
    if (d.chunks.isNotEmpty) {
      lines.add('');
      lines.add('分块 ${d.chunks.length} 个');
      final chunkStr = List.generate(d.chunks.length, (i) {
        final c = d.chunks[i];
        return '$i:${c.d.toStringAsFixed(0)}s/${c.n}${c.ad ? '★' : ''}';
      }).join('  ');
      lines.add(chunkStr);
    }
    final dur = st.mpv.duration > 0 ? st.mpv.duration : d.duration;
    final durText = dur > 0 ? formatClock(dur) : '--';
    lines.add('');
    lines.add(
        '${formatClock(st.mpv.position)} / $durText · ${formatFooterStatus(st, d)}');
    if (d.url.trim().isNotEmpty) {
      lines.add('源地址：${d.url.trim()}');
    }
    return lines.join('\n');
  }

  @override
  ConsumerState<AdDebugCard> createState() => _AdDebugCardState();
}

class _AdDebugCardState extends ConsumerState<AdDebugCard> {
  bool _copied = false;
  Timer? _copiedTimer;

  @override
  void dispose() {
    _copiedTimer?.cancel();
    super.dispose();
  }

  Future<void> _copyAll(AppState st) async {
    final text = AdDebugCard.formatCopyText(st);
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() => _copied = true);
    _copiedTimer?.cancel();
    _copiedTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Widget _kvRow(String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 52,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12.5,
                color: Color(0xFF8B949E),
                height: 1.45,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 12.5,
                color: valueColor ?? const Color(0xFFE6EDF3),
                height: 1.45,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(modalStateProvider);
    final d = st.adDebug;
    final info = AdDebugCard.describeMode(d);
    final dur = st.mpv.duration > 0 ? st.mpv.duration : (d?.duration ?? 0.0);
    final durText = dur > 0 ? AdDebugCard.formatClock(dur) : '--';
    final footerText =
        '${AdDebugCard.formatClock(st.mpv.position)} / $durText · ${AdDebugCard.formatFooterStatus(st, d)}';

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF0C0F14),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF262C36)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 11, 10, 8),
            child: Row(
              children: [
                Icon(
                  Icons.bug_report,
                  size: 16,
                  color: info.color,
                ),
                const SizedBox(width: 6),
                const Text(
                  '广告调试',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  info.badge,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: info.color,
                  ),
                ),
                const Spacer(),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1D222B),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text(
                    '按 D 开关',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Color(0xFFB1BAC4),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                InkWell(
                  onTap: widget.onClose,
                  borderRadius: BorderRadius.circular(6),
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(
                      Icons.close,
                      size: 16,
                      color: Color(0xFF8B949E),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Body (selectable & scrollable if very long)
          Flexible(
            child: SelectionArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(14, 2, 14, 12),
                child: d == null
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 14),
                        child: Text(
                          '尚未播放视频',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: Color(0xFF8B949E),
                          ),
                        ),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _kvRow('标题', AdDebugCard.formatTitleLine(d)),
                          _kvRow('源主机', AdDebugCard.formatHost(d.url)),
                          _kvRow('中转', AdDebugCard.formatRelay(d)),
                          _kvRow(
                            '方式',
                            info.modeText,
                            valueColor: d.cut || d.ranges.isNotEmpty
                                ? info.color
                                : null,
                          ),
                          _kvRow(
                            '片长',
                            AdDebugCard.formatDurationLine(d, st.mpv.duration),
                          ),
                          if (d.resumeAt > 0)
                            _kvRow(
                              '续播点',
                              '${d.resumeAdjusted ? '已换算到 ' : ''}${AdDebugCard.formatClock(d.resumeAt)}',
                            ),
                          const SizedBox(height: 10),
                          if (d.cut && d.cuts.isNotEmpty) ...[
                            Text(
                              '已删除 ${d.cuts.length} 段',
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: Color(0xFF8B949E),
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 4),
                            for (var i = 0; i < d.cuts.length; i++)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 2),
                                child: Text(
                                  '#${i + 1}  ${AdDebugCard.formatClock(d.cuts[i].start)} – ${AdDebugCard.formatClock(d.cuts[i].end)}（${(d.cuts[i].end - d.cuts[i].start).toStringAsFixed(1)}s${d.cuts[i].segments > 0 ? '，${d.cuts[i].segments}片' : ''}）',
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    color: Color(0xFFE6EDF3),
                                    height: 1.45,
                                    fontFeatures: [
                                      FontFeature.tabularFigures()
                                    ],
                                  ),
                                ),
                              ),
                          ] else if (d.ranges.isNotEmpty) ...[
                            Text(
                              '检测到 ${d.ranges.length} 段',
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: Color(0xFF8B949E),
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 4),
                            for (var i = 0; i < d.ranges.length; i++)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 2),
                                child: Text(
                                  '#${i + 1}  ${AdDebugCard.formatClock(d.ranges[i].start)} – ${AdDebugCard.formatClock(d.ranges[i].end)} → ${d.ranges[i].isTail ? '结尾' : AdDebugCard.formatClock(d.ranges[i].target)}',
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    color: Color(0xFFE6EDF3),
                                    height: 1.45,
                                    fontFeatures: [
                                      FontFeature.tabularFigures()
                                    ],
                                  ),
                                ),
                              ),
                          ] else ...[
                            const Text(
                              '未检测到广告区间',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: Color(0xFF8B949E),
                              ),
                            ),
                          ],
                          if (d.chunks.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Text(
                              '分块 ${d.chunks.length} 个',
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: Color(0xFF8B949E),
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              List.generate(d.chunks.length, (i) {
                                final c = d.chunks[i];
                                return '$i:${c.d.toStringAsFixed(0)}s/${c.n}${c.ad ? '★' : ''}';
                              }).join('  '),
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: Color(0xFFE6EDF3),
                                height: 1.5,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                            const SizedBox(height: 3),
                            const Text(
                              '图例：序号:块时长/分片数，★ = 判定为广告',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: Color(0xFF6E7681),
                              ),
                            ),
                          ],
                        ],
                      ),
              ),
            ),
          ),

          // Divider + Footer
          const Divider(height: 1, thickness: 1, color: Color(0xFF21262D)),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 9, 14, 11),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    footerText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: Color(0xFFE6EDF3),
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                InkWell(
                  onTap: () => _copyAll(st),
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFF161B22),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: _copied
                            ? const Color(0xFF4ADE80)
                            : const Color(0xFF30363D),
                      ),
                    ),
                    child: Text(
                      _copied ? '已复制' : '复制',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: _copied
                            ? const Color(0xFF4ADE80)
                            : const Color(0xFFE6EDF3),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
