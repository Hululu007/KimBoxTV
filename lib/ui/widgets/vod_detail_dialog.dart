import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/app_controller.dart';
import '../../core/modal_actions.dart';
import '../../core/models.dart';
import '../../core/remote_input_service.dart';
import '../theme.dart';
import 'common_widgets.dart';
import 'kim_focusable.dart';

/// Opens the desktop 2-column video detail & episode selection dialog.
Future<void> showVodDetailModal(
  BuildContext context, {
  required VideoItem item,
  VideoDetail? preloadedDetail,
  bool playbackMode = false,
}) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.74),
    builder: (ctx) => VodDetailCard(
      item: item,
      preloadedDetail: preloadedDetail,
      playbackMode: playbackMode,
    ),
  );
}

class VodDetailCard extends ConsumerStatefulWidget {
  final VideoItem item;
  final VideoDetail? preloadedDetail;
  final bool playbackMode;
  final bool embeddedInWindow;
  final VoidCallback? onClose;

  const VodDetailCard({
    super.key,
    required this.item,
    this.preloadedDetail,
    this.playbackMode = false,
    this.embeddedInWindow = false,
    this.onClose,
  });

  @override
  ConsumerState<VodDetailCard> createState() => _VodDetailCardState();
}

class _VodDetailCardState extends ConsumerState<VodDetailCard> {
  final ScrollController _siteScrollCtrl = ScrollController();
  final ScrollController _sourceScrollCtrl = ScrollController();
  final ScrollController _episodeScrollCtrl = ScrollController();
  final Map<String, VideoDetail> _detailCache = {};
  final Map<String, String> _siteErrors = {};
  List<AggregatedSiteSource> _siteSources = const [];
  String _activeSiteKey = '';
  String _activeVodId = '';
  VideoDetail? _detail;
  bool _loading = true;
  bool _discoveringSites = false;
  String? _error;
  int _selectedSourceIdx = 0;
  int _loadToken = 0;
  bool _disposed = false;
  String? _lastScrolledSignature;

  @override
  void dispose() {
    _disposed = true;
    _siteScrollCtrl.dispose();
    _sourceScrollCtrl.dispose();
    _episodeScrollCtrl.dispose();
    super.dispose();
  }

  String _cacheKeyFor(String siteKey, String vodId) => '$siteKey|$vodId';

  String _resolveSiteName(ModalActions ctrl, String siteKey) {
    final s = widget.item.matchedSources
        .where((e) => e.siteKey == siteKey)
        .firstOrNull;
    if (s != null && s.siteName.isNotEmpty) return s.siteName;
    if (siteKey == widget.item.siteKey &&
        widget.item.siteName != null &&
        widget.item.siteName!.isNotEmpty) {
      return widget.item.siteName!;
    }
    final name = ctrl.siteNameOf(siteKey);
    return name.isNotEmpty ? name : siteKey;
  }

  @override
  void initState() {
    super.initState();
    final ctrl = ref.read(modalActionsProvider);
    final st = ref.read(modalStateProvider);
    final pre = widget.preloadedDetail;

    final initSiteKey = (pre != null && pre.siteKey.isNotEmpty)
        ? pre.siteKey
        : (widget.item.siteKey ?? st.activeSiteKey);
    final initVodId =
        (pre != null && pre.vodId.isNotEmpty) ? pre.vodId : widget.item.vodId;

    final bySite = <String, AggregatedSiteSource>{};
    if (widget.playbackMode) {
      for (final s in st.sameSources) {
        if (s.siteKey.isNotEmpty) {
          bySite[s.siteKey] = AggregatedSiteSource(
            siteKey: s.siteKey,
            siteName: s.siteName,
            vodId: s.vodId,
            vodName: s.vodName,
            vodPic: s.pic,
            searchMs: s.ms > 0 ? s.ms : null,
          );
        }
      }
      ref.listenManual<List<SameSourceResult>>(
        modalStateProvider.select((s) => s.sameSources),
        (_, next) {
          if (!mounted || _disposed || next.isEmpty) return;
          final merged = <String, AggregatedSiteSource>{
            for (final s in _siteSources) s.siteKey: s,
          };
          var changed = false;
          for (final s in next) {
            if (s.siteKey.isEmpty) continue;
            final existing = merged[s.siteKey];
            if (existing == null || existing.searchMs == null) {
              merged[s.siteKey] = AggregatedSiteSource(
                siteKey: s.siteKey,
                siteName: s.siteName,
                vodId: s.vodId,
                vodName: s.vodName.isNotEmpty
                    ? s.vodName
                    : (existing?.vodName ?? widget.item.vodName),
                vodPic: s.pic.isNotEmpty ? s.pic : (existing?.vodPic ?? ''),
                vodRemarks: existing?.vodRemarks ?? '',
                searchMs: s.ms > 0 ? s.ms : null,
              );
              changed = true;
            }
          }
          if (changed) {
            setState(() => _siteSources = ctrl.sortAggregatedSources(merged.values));
          }
        },
      );
    }
    for (final s in widget.item.matchedSources) {
      if (s.siteKey.isNotEmpty) {
        bySite.putIfAbsent(s.siteKey, () => s);
      }
    }
    if (initSiteKey.isNotEmpty && !bySite.containsKey(initSiteKey)) {
      bySite[initSiteKey] = AggregatedSiteSource(
        siteKey: initSiteKey,
        siteName: _resolveSiteName(ctrl, initSiteKey),
        vodId: initVodId,
        vodName: pre?.vodName.isNotEmpty == true
            ? pre!.vodName
            : widget.item.vodName,
        vodPic: pre?.vodPic.isNotEmpty == true
            ? pre!.vodPic
            : widget.item.vodPic,
        vodRemarks: pre?.vodRemarks.isNotEmpty == true
            ? pre!.vodRemarks
            : widget.item.vodRemarks,
      );
    }

    _siteSources = ctrl.sortAggregatedSources(bySite.values);
    final selectedSite = _siteSources.isNotEmpty
        ? (_siteSources.where((s) => s.siteKey == initSiteKey).firstOrNull ??
            _siteSources.first)
        : null;
    _activeSiteKey = selectedSite?.siteKey ?? initSiteKey;
    _activeVodId = selectedSite?.vodId ?? initVodId;

    if (_siteSources.length > 1) {
      ctrl.primeKnownSameSources(widget.item.vodName, _siteSources);
    }

    if (pre != null) {
      _detailCache[_cacheKeyFor(_activeSiteKey, _activeVodId)] = pre;
      _detail = pre;
      _loading = false;
      _selectedSourceIdx = widget.playbackMode && pre.playSources.isNotEmpty
          ? st.currentSourceIdx.clamp(0, pre.playSources.length - 1)
          : AppController.resolveInitialSourceIndex(pre);
    } else {
      _loadDetail(
        siteKey: _activeSiteKey,
        vodId: _activeVodId,
        vodName: selectedSite?.vodName.isNotEmpty == true
            ? selectedSite!.vodName
            : widget.item.vodName,
      );
    }

    final targetTitle =
        pre?.vodName.isNotEmpty == true ? pre!.vodName : widget.item.vodName;
    if (_siteSources.length <= 1 &&
        st.sites.length > 1 &&
        (!widget.playbackMode || !st.sameSourcesLoading) &&
        targetTitle.trim().isNotEmpty) {
      _discoverOtherSites(forceNetwork: false, targetTitle: targetTitle);
    }
  }

  void _closeModal() {
    if (widget.onClose != null) {
      widget.onClose!.call();
    } else if (mounted) {
      Navigator.of(context).maybePop();
    }
  }

  KeyEventResult _handleDialogKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (ModalRoute.of(context)?.isCurrent == false) {
      return KeyEventResult.ignored;
    }
    final hw = HardwareKeyboard.instance;
    if (hw.isControlPressed || hw.isAltPressed || hw.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    if (RemoteInputService.isBackKey(event.logicalKey)) {
      if (RemoteInputService.instance.consumeBackGuard()) {
        _closeModal();
      }
      return KeyEventResult.handled;
    }
    if (widget.playbackMode && event.logicalKey == LogicalKeyboardKey.keyE) {
      _closeModal();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _discoverOtherSites({
    required bool forceNetwork,
    required String targetTitle,
  }) async {
    if (_discoveringSites || targetTitle.trim().isEmpty) return;
    final seeds = forceNetwork
        ? _siteSources
            .where((s) => s.siteKey == _activeSiteKey && s.vodId == _activeVodId)
            .toList()
        : _siteSources;
    setState(() {
      _discoveringSites = true;
      if (forceNetwork) {
        final activeCacheKey = _cacheKeyFor(_activeSiteKey, _activeVodId);
        _detailCache.removeWhere((k, _) => k != activeCacheKey);
        _siteErrors.clear();
        _siteSources = seeds;
      }
    });
    final ctrl = ref.read(modalActionsProvider);
    final updated = await ctrl.discoverSiteSourcesForPreview(
      targetTitle,
      seedSources: seeds,
      forceNetwork: forceNetwork,
      isCanceled: () => _disposed || !mounted,
      onProgress: (partial) {
        if (!mounted || _disposed) return;
        setState(() => _siteSources = partial);
      },
    );
    if (!mounted || _disposed) return;
    setState(() {
      _siteSources = updated;
      _discoveringSites = false;
    });
  }

  void _selectSiteSource(AggregatedSiteSource target) {
    if (target.siteKey == _activeSiteKey &&
        target.vodId == _activeVodId &&
        (_loading || (_detail != null && _error == null))) {
      return;
    }
    final key = _cacheKeyFor(target.siteKey, target.vodId);
    final cached = _detailCache[key];
    if (cached != null) {
      ++_loadToken;
      final st = ref.read(modalStateProvider);
      setState(() {
        _activeSiteKey = target.siteKey;
        _activeVodId = target.vodId;
        _detail = cached;
        _loading = false;
        _error = null;
        _selectedSourceIdx = (widget.playbackMode &&
                st.playerOpen &&
                target.siteKey == st.playingSiteKey &&
                cached.playSources.isNotEmpty)
            ? st.currentSourceIdx.clamp(0, cached.playSources.length - 1)
            : AppController.resolveInitialSourceIndex(cached);
      });
      return;
    }
    _loadDetail(
      siteKey: target.siteKey,
      vodId: target.vodId,
      vodName: target.vodName.isNotEmpty ? target.vodName : widget.item.vodName,
    );
  }

  Future<void> _loadDetail({
    String? siteKey,
    String? vodId,
    String? vodName,
  }) async {
    final targetSiteKey = siteKey ?? _activeSiteKey;
    final targetVodId = vodId ?? _activeVodId;
    final targetVodName = (vodName != null && vodName.isNotEmpty)
        ? vodName
        : widget.item.vodName;
    final cacheKey = _cacheKeyFor(targetSiteKey, targetVodId);
    final myToken = ++_loadToken;

    setState(() {
      _activeSiteKey = targetSiteKey;
      _activeVodId = targetVodId;
      _loading = true;
      _error = null;
    });
    final ctrl = ref.read(modalActionsProvider);
    final res = await ctrl.fetchDetailForPreview(
      targetVodId,
      siteKey: targetSiteKey,
      vodName: targetVodName,
    );
    if (!mounted || _disposed || myToken != _loadToken) return;
    if (res.detail == null) {
      final errMsg = res.error ?? '获取详情失败';
      setState(() {
        _loading = false;
        _error = errMsg;
        _siteErrors[cacheKey] = errMsg;
      });
      return;
    }
    final loaded = res.detail!;
    _detailCache[cacheKey] = loaded;
    if (loaded.playSources.isEmpty) {
      _siteErrors[cacheKey] = '暂无可用播放线路';
    } else {
      _siteErrors.remove(cacheKey);
    }
    setState(() {
      _detail = loaded;
      _loading = false;
      _error = null;
      _selectedSourceIdx = AppController.resolveInitialSourceIndex(loaded);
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

  String? _nowPlayingLabel(AppState st) {
    final playingDetail = st.currentDetail;
    if (!widget.playbackMode || !st.playerOpen || playingDetail == null) {
      return null;
    }
    if (playingDetail.playSources.isEmpty) return null;
    final sIdx =
        st.currentSourceIdx.clamp(0, playingDetail.playSources.length - 1);
    final src = playingDetail.playSources[sIdx];
    final epTitle = (src.episodes.isNotEmpty &&
            st.currentEpIdx >= 0 &&
            st.currentEpIdx < src.episodes.length)
        ? src.episodes[st.currentEpIdx].title
        : '第${st.currentEpIdx + 1}集';
    final posStr =
        st.mpv.position > 0 ? AppController.fmtTime(st.mpv.position) : '00:00';
    final parts = <String>[
      epTitle,
      if (src.sourceName.isNotEmpty) src.sourceName,
      posStr,
    ];
    return '正在播放：${parts.join(' · ')}';
  }

  void _maybeAutoScrollToEpisode({
    required String signature,
    required int? targetEpIdx,
    required int epColumns,
    required double viewportWidth,
    required double viewportHeight,
  }) {
    if (_lastScrolledSignature == signature) return;
    _lastScrolledSignature = signature;
    if (viewportWidth <= 10 || viewportHeight <= 0) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _disposed || !_episodeScrollCtrl.hasClients) return;
      final pos = _episodeScrollCtrl.position;
      if (targetEpIdx == null || targetEpIdx < 0) {
        if (pos.pixels != 0) _episodeScrollCtrl.jumpTo(0);
        return;
      }
      final crossAxisWidth = math.max(1.0, viewportWidth - 10.0);
      final tileWidth = (crossAxisWidth - (epColumns - 1) * 8.0) / epColumns;
      if (tileWidth <= 0) return;
      final tileHeight = tileWidth / 3.1;
      final rowExtent = tileHeight + 8.0;
      final row = targetEpIdx ~/ epColumns;
      final desired = row * rowExtent - (viewportHeight - tileHeight) / 2;
      final clamped = desired.clamp(0.0, pos.maxScrollExtent);
      _episodeScrollCtrl.jumpTo(clamped);
    });
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = ref.read(modalActionsProvider);
    final st = ref.watch(modalStateProvider);
    final mq = MediaQuery.sizeOf(context);
    final width = widget.embeddedInWindow
        ? mq.width
        : math.min(
            mq.width - 48,
            math.max(1020.0, math.min(1640.0, mq.width * 0.84)),
          );
    final height = widget.embeddedInWindow
        ? mq.height
        : math.min(
            mq.height - 48,
            math.max(660.0, math.min(980.0, mq.height * 0.86)),
          );
    final leftPaneWidth =
        width >= 1360 ? 360.0 : (width >= 900 ? 320.0 : 250.0);
    final posterWidth = width >= 1360 ? 114.0 : 96.0;
    final posterHeight = width >= 1360 ? 160.0 : 136.0;
    final rightInnerWidth = math.max(240.0, width - leftPaneWidth - 1 - 40);
    final epColumns = rightInnerWidth >= 1040
        ? 5
        : (rightInnerWidth >= 780 ? 4 : 3);
    final siteMaxHeight = (height * 0.27).clamp(156.0, 260.0);
    final lineMaxHeight = (height * 0.20).clamp(100.0, 200.0);

    final activeSiteEntry = _siteSources
        .where((s) => s.siteKey == _activeSiteKey && s.vodId == _activeVodId)
        .firstOrNull;
    final activeSiteName = activeSiteEntry?.siteName ??
        (_activeSiteKey.isNotEmpty ? _resolveSiteName(ctrl, _activeSiteKey) : '');

    final detail = _detail;
    final detailMatchesActive = detail != null &&
        detail.siteKey == _activeSiteKey &&
        detail.vodId == _activeVodId;
    final displayDetail = detailMatchesActive ? detail : null;
    final title = displayDetail?.vodName.isNotEmpty == true
        ? displayDetail!.vodName
        : widget.item.vodName;
    final pic = displayDetail?.vodPic.isNotEmpty == true
        ? displayDetail!.vodPic
        : widget.item.vodPic;
    final remarks = displayDetail?.vodRemarks.isNotEmpty == true
        ? displayDetail!.vodRemarks
        : (activeSiteEntry?.vodRemarks.isNotEmpty == true
            ? activeSiteEntry!.vodRemarks
            : widget.item.vodRemarks);
    final meta = [
      displayDetail?.year.trim() ?? '',
      displayDetail?.area.trim() ?? '',
      displayDetail?.typeName.trim() ?? '',
    ].where((s) => s.isNotEmpty).join(' · ');

    final sources = displayDetail?.playSources ?? const <PlaySource>[];
    final safeSourceIdx = sources.isEmpty
        ? 0
        : _selectedSourceIdx.clamp(0, sources.length - 1);
    final episodes =
        sources.isEmpty ? const <Episode>[] : sources[safeSourceIdx].episodes;
    final hist = displayDetail?.history;
    final histMatch = displayDetail == null
        ? null
        : AppController.resolveHistoryEpisodeMatch(displayDetail, safeSourceIdx);
    final viewingPlayingSite =
        widget.playbackMode && st.playerOpen && _activeSiteKey == st.playingSiteKey;
    final nowPlayingBanner = _nowPlayingLabel(st);
    final statusBadgeText =
        nowPlayingBanner ?? (hist != null ? _lastWatchedLabel(hist) : null);
    final showSiteSection = _siteSources.length > 1 ||
        _discoveringSites ||
        (widget.playbackMode && st.sameSourcesLoading) ||
        st.sites.length > 1;

    final body = SizedBox(
      width: width,
      height: height,
      child: Row(
          children: [
            // 左侧：海报 + 影片元信息 + 上次播放 + 导演主演 + 剧情简介
            SizedBox(
              width: leftPaneWidth,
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
                            width: posterWidth,
                            height: posterHeight,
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
                    if (statusBadgeText != null) ...[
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
                            Icon(
                              nowPlayingBanner != null
                                  ? Icons.play_circle_outline_rounded
                                  : Icons.history_rounded,
                              size: 14,
                              color: KimTheme.cyan,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                statusBadgeText,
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
                    if (displayDetail != null &&
                        (displayDetail.director.trim().isNotEmpty ||
                            displayDetail.actor.trim().isNotEmpty))
                      const SizedBox(height: 12)
                    else
                      const SizedBox(height: 14),
                    if (displayDetail != null &&
                        displayDetail.director.trim().isNotEmpty) ...[
                      _CreditRow(
                          label: '导演', value: displayDetail.director.trim()),
                      const SizedBox(height: 4),
                    ],
                    if (displayDetail != null &&
                        displayDetail.actor.trim().isNotEmpty) ...[
                      _CreditRow(
                          label: '主演', value: displayDetail.actor.trim()),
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
                          displayDetail == null
                              ? (_loading ? '正在加载简介...' : '')
                              : (displayDetail.content.trim().isNotEmpty
                                  ? displayDetail.content.trim()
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
                        if (displayDetail != null) ...[
                          KimButton(
                            variant: KimButtonVariant.ghost,
                            tooltip: displayDetail.favorited ? '取消收藏' : '加入收藏',
                            padding: const EdgeInsets.all(6),
                            onPressed: () {
                              setState(() {
                                ctrl.toggleDetailFavorite(displayDetail);
                              });
                            },
                            child: Icon(
                              displayDetail.favorited
                                  ? Icons.star_rounded
                                  : Icons.star_outline_rounded,
                              size: 20,
                              color: displayDetail.favorited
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
                          onPressed: _closeModal,
                          child: const Icon(
                            Icons.close_rounded,
                            size: 19,
                            color: KimTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (showSiteSection) ...[
                      Row(
                        children: [
                          const Text(
                            '片源站点',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: KimTheme.textMuted,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '共 ${_siteSources.length} 个',
                            style: const TextStyle(
                              fontSize: 11,
                              color: KimTheme.srcBlue,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (_discoveringSites ||
                              (widget.playbackMode && st.sameSourcesLoading)) ...[
                            const SizedBox(width: 8),
                            const SizedBox(
                              width: 11,
                              height: 11,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.8,
                                color: KimTheme.cyan,
                              ),
                            ),
                            const SizedBox(width: 5),
                            const Text(
                              '正在扫描全站源...',
                              style: TextStyle(
                                fontSize: 11,
                                color: KimTheme.textMuted,
                              ),
                            ),
                          ] else if (st.sites.length > 1) ...[
                            const SizedBox(width: 4),
                            KimButton(
                              variant: KimButtonVariant.ghost,
                              tooltip: '重新检索全站可用源',
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              onPressed: () => _discoverOtherSites(
                                forceNetwork: true,
                                targetTitle: title,
                              ),
                              child: const Icon(
                                Icons.refresh_rounded,
                                size: 14,
                                color: KimTheme.textMuted,
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 6),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: siteMaxHeight),
                        child: Scrollbar(
                          controller: _siteScrollCtrl,
                          thumbVisibility: true,
                          child: ScrollConfiguration(
                            behavior: ScrollConfiguration.of(context).copyWith(
                              scrollbars: false,
                            ),
                            child: SingleChildScrollView(
                              controller: _siteScrollCtrl,
                              primary: false,
                              padding: const EdgeInsets.only(right: 10),
                              child: SizedBox(
                                width: double.infinity,
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    for (final s in _siteSources)
                                      _SiteSourcePill(
                                        source: s,
                                        selected: s.siteKey == _activeSiteKey &&
                                            s.vodId == _activeVodId,
                                        isPlayingSite: widget.playbackMode &&
                                            st.playerOpen &&
                                            s.siteKey == st.playingSiteKey,
                                        latencyMs: s.searchMs ??
                                            ((st.sitePings[s.siteKey]?.ok ==
                                                    true)
                                                ? st.sitePings[s.siteKey]!.ms
                                                : null),
                                        errorText: _siteErrors[
                                            _cacheKeyFor(s.siteKey, s.vodId)],
                                        loadedLines: _detailCache[
                                                _cacheKeyFor(
                                                    s.siteKey, s.vodId)]
                                            ?.playSources
                                            .length,
                                        onTap: () => _selectSiteSource(s),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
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
                                onPressed: () => _loadDetail(
                                  siteKey: _activeSiteKey,
                                  vodId: _activeVodId,
                                  vodName: activeSiteEntry?.vodName ??
                                      widget.item.vodName,
                                ),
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
                      if (showSiteSection) ...[
                        Text(
                          activeSiteName.isNotEmpty
                              ? '播放线路 · $activeSiteName'
                              : '播放线路',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: KimTheme.textMuted,
                          ),
                        ),
                        const SizedBox(height: 6),
                      ],
                      ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: lineMaxHeight),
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
                                        hasHistory: widget.playbackMode
                                            ? (viewingPlayingSite &&
                                                i == st.currentSourceIdx)
                                            : (hist != null &&
                                                (hist.source.isEmpty ||
                                                    hist.source ==
                                                        sources[i].sourceName)),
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
                        child: LayoutBuilder(
                          builder: (gridCtx, gridBox) {
                            final int? scrollTargetIdx;
                            if (widget.playbackMode &&
                                st.currentEpIdx >= 0 &&
                                st.currentEpIdx < episodes.length) {
                              scrollTargetIdx = st.currentEpIdx;
                            } else if (!widget.playbackMode &&
                                histMatch != null &&
                                histMatch.epIdx >= 0 &&
                                histMatch.epIdx < episodes.length) {
                              scrollTargetIdx = histMatch.epIdx;
                            } else {
                              scrollTargetIdx = null;
                            }
                            final scrollSig =
                                '$_activeSiteKey|$_activeVodId|$safeSourceIdx|$scrollTargetIdx|${episodes.length}';
                            _maybeAutoScrollToEpisode(
                              signature: scrollSig,
                              targetEpIdx: scrollTargetIdx,
                              epColumns: epColumns,
                              viewportWidth: gridBox.maxWidth,
                              viewportHeight: gridBox.maxHeight,
                            );
                            return Scrollbar(
                              controller: _episodeScrollCtrl,
                              thumbVisibility: true,
                              child: ScrollConfiguration(
                                behavior: ScrollConfiguration.of(gridCtx)
                                    .copyWith(scrollbars: false),
                                child: GridView.builder(
                                  controller: _episodeScrollCtrl,
                                  primary: false,
                                  padding: const EdgeInsets.only(right: 10),
                                  gridDelegate:
                                      SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: epColumns,
                                    crossAxisSpacing: 8,
                                    mainAxisSpacing: 8,
                                    childAspectRatio: 3.1,
                                  ),
                                  itemCount: episodes.length,
                                  itemBuilder: (_, idx) {
                                    final ep = episodes[idx];
                                    final isCurrentPlaying =
                                        widget.playbackMode &&
                                            viewingPlayingSite &&
                                            safeSourceIdx ==
                                                st.currentSourceIdx &&
                                            idx == st.currentEpIdx;
                                    final isCrossSiteSameEp =
                                        widget.playbackMode &&
                                            !isCurrentPlaying &&
                                            idx == st.currentEpIdx;
                                    final isHistoryEp = !widget.playbackMode &&
                                        histMatch?.epIdx == idx;
                                    final resumeAt = histMatch?.epIdx == idx
                                        ? histMatch!.resumeAt
                                        : 0.0;
                                    final String epTooltip;
                                    if (isCurrentPlaying) {
                                      epTooltip = st.mpv.position > 0
                                          ? '正在播放（${AppController.fmtTime(st.mpv.position)}）'
                                          : '正在播放这一集';
                                    } else if (isCrossSiteSameEp) {
                                      epTooltip = st.mpv.position > 1
                                          ? '切换至此播放（继承当前进度 ${AppController.fmtTime(st.mpv.position)}）'
                                          : '切换至同一集继续播放';
                                    } else if (isHistoryEp) {
                                      epTooltip = resumeAt > 0
                                          ? '继续播放（上次看到 ${AppController.fmtTime(resumeAt)}）'
                                          : '上次播放这一集';
                                    } else {
                                      epTooltip = ep.title;
                                    }
                                    return _EpisodeTile(
                                      title: ep.title,
                                      highlighted:
                                          isCurrentPlaying || isHistoryEp,
                                      syncHint: isCrossSiteSameEp,
                                      tooltip: epTooltip,
                                      onTap: () {
                                        ctrl.primeKnownSameSources(
                                          displayDetail!.vodName,
                                          _siteSources,
                                        );
                                        _closeModal();
                                        if (widget.playbackMode) {
                                          unawaited(ctrl.playSelectionFromModal(
                                            displayDetail,
                                            sourceIdx: safeSourceIdx,
                                            epIdx: idx,
                                            historyResumeAt: resumeAt,
                                          ));
                                        } else {
                                          ctrl.playFromPreloadedDetail(
                                            displayDetail,
                                            sourceIdx: safeSourceIdx,
                                            epIdx: idx,
                                            resumeAt: resumeAt,
                                          );
                                        }
                                      },
                                    );
                                  },
                                ),
                              ),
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
      );

    return FocusScope(
      autofocus: true,
      onKeyEvent: _handleDialogKey,
      child: widget.embeddedInWindow
          ? ColoredBox(
              color: KimTheme.toolbarBg,
              child: body,
            )
          : Dialog(
              backgroundColor: KimTheme.toolbarBg,
              surfaceTintColor: Colors.transparent,
              insetPadding: const EdgeInsets.all(20),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: KimTheme.border),
              ),
              child: body,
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
    return KimFocusable(
      borderRadius: 16,
      onActivate: widget.onTap,
      child: MouseRegion(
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
      ),
    );
  }
}

class _EpisodeTile extends StatefulWidget {
  final String title;
  final bool highlighted;
  final bool syncHint;
  final String tooltip;
  final VoidCallback onTap;

  const _EpisodeTile({
    required this.title,
    required this.highlighted,
    this.syncHint = false,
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
    } else if (widget.syncHint) {
      bg = KimTheme.cardBg;
      border = KimTheme.cyan.withValues(alpha: 0.55);
      borderWidth = 1.2;
    } else {
      bg = KimTheme.cardBg;
      border = KimTheme.border;
      borderWidth = 1;
    }

    return KimFocusable(
      borderRadius: 6,
      autofocus: widget.highlighted,
      onActivate: widget.onTap,
      child: Tooltip(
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
                        color:
                            widget.highlighted ? Colors.white : KimTheme.text,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SiteSourcePill extends StatefulWidget {
  final AggregatedSiteSource source;
  final bool selected;
  final bool isPlayingSite;
  final int? latencyMs;
  final String? errorText;
  final int? loadedLines;
  final VoidCallback onTap;

  const _SiteSourcePill({
    required this.source,
    required this.selected,
    this.isPlayingSite = false,
    this.latencyMs,
    this.errorText,
    this.loadedLines,
    required this.onTap,
  });

  @override
  State<_SiteSourcePill> createState() => _SiteSourcePillState();
}

class _SiteSourcePillState extends State<_SiteSourcePill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.source;
    final hasError = widget.errorText != null && widget.errorText!.isNotEmpty;
    final bg = widget.selected ? KimTheme.accent : KimTheme.cardBg;
    final borderColor = widget.selected
        ? KimTheme.accent
        : (hasError
            ? KimTheme.danger.withValues(alpha: 0.45)
            : KimTheme.border);
    final fg = widget.selected
        ? Colors.white
        : (hasError ? KimTheme.textMuted : KimTheme.text);

    final latencyLabel =
        widget.latencyMs != null ? '${widget.latencyMs}ms' : '';
    final Color metaColor;
    if (widget.selected) {
      metaColor = Colors.white.withValues(alpha: 0.85);
    } else if (hasError) {
      metaColor = KimTheme.danger;
    } else if (widget.latencyMs != null) {
      final ms = widget.latencyMs!;
      metaColor = ms < 1000
          ? KimTheme.green
          : (ms < 2500 ? KimTheme.textMuted : KimTheme.amber);
    } else {
      metaColor = KimTheme.textMuted;
    }

    final tipParts = <String>[
      s.siteName,
      if (s.vodName.isNotEmpty) '片名: ${s.vodName}',
      if (s.vodRemarks.isNotEmpty) '状态: ${s.vodRemarks}',
      if (latencyLabel.isNotEmpty) '响应: $latencyLabel',
      if (widget.loadedLines != null && widget.loadedLines! > 0)
        '线路: ${widget.loadedLines} 条',
      if (hasError) '状态: ${widget.errorText}（点击重试）' else '点击切换至该站源',
    ];

    return KimFocusable(
      borderRadius: 8,
      onActivate: widget.onTap,
      child: Tooltip(
        message: tipParts.join('\n'),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: borderColor),
                boxShadow: kimHoverBorderShadow(Colors.white, _hovered),
              ),
              foregroundDecoration: kimHoverBorderForeground(
                Colors.white,
                _hovered,
                radius: 8,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.isPlayingSite && !widget.selected) ...[
                    Container(
                      width: 6,
                      height: 6,
                      decoration: const BoxDecoration(
                        color: KimTheme.cyan,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                  ],
                  Flexible(
                    child: Text(
                      s.siteName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight:
                            widget.selected ? FontWeight.w700 : FontWeight.w500,
                        color: fg,
                      ),
                    ),
                  ),
                  if (hasError) ...[
                    const SizedBox(width: 5),
                    Text(
                      '无源',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: metaColor,
                      ),
                    ),
                  ] else if (latencyLabel.isNotEmpty) ...[
                    const SizedBox(width: 5),
                    Text(
                      latencyLabel,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: metaColor,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
