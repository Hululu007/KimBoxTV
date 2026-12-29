import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/app_controller.dart';
import '../core/douban_repository.dart';
import '../core/models.dart';
import '../core/remote_input_service.dart';
import '../core/search_suggest_service.dart';
import 'theme.dart';
import 'widgets/common_widgets.dart';
import 'widgets/kim_focusable.dart';
import 'widgets/modals.dart';
import 'widgets/remote_keyboard_dialog.dart';
import 'widgets/update_dialog.dart';
import 'widgets/vod_detail_dialog.dart';
import 'widgets/window_title_bar.dart';

class HomeView extends ConsumerStatefulWidget {
  const HomeView({super.key});

  /// 桌面端分类/片单网格列数：按可用宽度自适应，桌面宽屏封顶 8 列避免海报过小、
  /// 首页单页 20 张在大屏下出现零散尾巴行。
  static int gridColumnCountForWidth(double width) {
    const gap = 20.0;
    return ((width + gap) / (170 + gap)).floor().clamp(1, 8);
  }

  /// 触发自动续页与滚动预加载的统一余量阈值（至少 600px，高分屏按半屏高度自适应）。
  static double categoryLoadMoreExtent(double viewportDimension) {
    if (!viewportDimension.isFinite || viewportDimension <= 0) return 600.0;
    return math.max(600.0, viewportDimension * 0.5);
  }

  @override
  ConsumerState<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends ConsumerState<HomeView>
    with SingleTickerProviderStateMixin {
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode(skipTraversal: true);
  final FocusNode _searchWrapperFocus = FocusNode(debugLabel: 'SearchBox');
  final FocusScopeNode _homeScope = FocusScopeNode(debugLabel: 'HomeScope');
  final LayerLink _searchLayerLink = LayerLink();
  final ScrollController _scrollCtrl = ScrollController();
  late final AnimationController _spinCtrl;
  bool _showBackTop = false;
  OverlayEntry? _suggestOverlay;
  Timer? _suggestDebounce;
  List<SearchSuggestion> _suggestions = const [];
  int _highlightIdx = -1;
  int _suggestSeq = 0;
  bool _suggestLoading = false;
  bool _updateDialogOpen = false;
  bool _bossKeyConflictDialogOpen = false;

  @override
  void initState() {
    super.initState();
    _spinCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    _searchFocus.addListener(_onSearchFocusChanged);
    ref.listenManual<bool>(
      appControllerProvider.select((s) => s.refreshingHome),
      (_, refreshing) {
        if (!mounted) return;
        if (refreshing && !_spinCtrl.isAnimating) {
          _spinCtrl.repeat();
        } else if (!refreshing && _spinCtrl.isAnimating) {
          _spinCtrl.stop();
          _spinCtrl.reset();
        }
      },
      fireImmediately: true,
    );
    ref.listenManual<(bool, String?, bool, bool)>(
      appControllerProvider.select((s) => (
            s.updateStatus.hasUpdate,
            s.updateStatus.latest?.version,
            s.updatePopupEnabled,
            s.playerOpen,
          )),
      (_, _) => _scheduleCheckUpdateDialog(),
      fireImmediately: true,
    );
    ref.listenManual<(bool, String?, bool)>(
      appControllerProvider.select((s) => (
            s.bossKeyRegistered,
            s.bossKeyError,
            s.playerOpen,
          )),
      (_, _) => _scheduleCheckBossKeyConflictDialog(),
      fireImmediately: true,
    );
    _scrollCtrl.addListener(_onScroll);
    RemoteInputService.instance.pushHandler(_handleHomeRemoteAction);
    RemoteInputService.instance.onRequestInitialFocus = _requestInitialFocus;
    RemoteInputService.instance.onRootBack = _handleRootBack;
  }

  void _requestInitialFocus() {
    if (!mounted) return;
    _homeScope.requestFocus();
    _homeScope.nextFocus();
  }

  void _handleRootBack() {
    if (!mounted) return;
    if (_suggestOverlay != null) {
      _hideSuggestions();
      _searchFocus.unfocus();
      _searchWrapperFocus.requestFocus();
      return;
    }
    final st = ref.read(appControllerProvider);
    if (st.listMode == ListMode.search) {
      _searchCtrl.clear();
      unawaited(
        ref.read(appControllerProvider.notifier).loadCategory(st.activeCategoryId),
      );
      return;
    }
    if (st.isFullscreen) {
      unawaited(ref.read(appControllerProvider.notifier).setFullscreen(false));
      return;
    }
    if (_scrollCtrl.hasClients && _scrollCtrl.offset > 10) {
      unawaited(_scrollCtrl.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      ));
    }
  }

  bool _handleHomeRemoteAction(RemoteAction action, bool isRepeat) {
    if (!mounted) return false;
    final st = ref.read(appControllerProvider);
    if (st.playerOpen) return false;

    if (action == RemoteAction.fullscreen && !isRepeat) {
      unawaited(ref.read(appControllerProvider.notifier).toggleFullscreen());
      return true;
    }

    if (_searchFocus.hasFocus) {
      if (_suggestOverlay != null && _suggestions.isNotEmpty) {
        if (action == RemoteAction.down) {
          _highlightIdx = (_highlightIdx + 1) % _suggestions.length;
          _suggestOverlay?.markNeedsBuild();
          return true;
        }
        if (action == RemoteAction.up) {
          _highlightIdx = _highlightIdx <= 0
              ? _suggestions.length - 1
              : _highlightIdx - 1;
          _suggestOverlay?.markNeedsBuild();
          return true;
        }
        if (action == RemoteAction.confirm && !isRepeat) {
          if (_highlightIdx >= 0 && _highlightIdx < _suggestions.length) {
            _pickSuggestion(
              _suggestions[_highlightIdx],
              ref.read(appControllerProvider.notifier),
            );
          } else {
            _submitSearch(
              _searchCtrl.text,
              ref.read(appControllerProvider.notifier),
            );
          }
          return true;
        }
      }
      if (action == RemoteAction.back && !isRepeat) {
        _hideSuggestions();
        _searchFocus.unfocus();
        _searchWrapperFocus.requestFocus();
        return true;
      }
    }
    return false;
  }

  Future<void> _openRemoteSearchKeyboard() async {
    if (!mounted) return;
    _hideSuggestions();
    _searchFocus.unfocus();
    final picked = await showRemoteSearchKeyboardDialog(
      context,
      initialText: _searchCtrl.text,
    );
    if (!mounted) return;
    if (picked != null && picked.trim().isNotEmpty) {
      final q = picked.trim();
      _searchCtrl.text = q;
      _searchCtrl.selection = TextSelection.collapsed(offset: q.length);
      _submitSearch(q, ref.read(appControllerProvider.notifier));
    } else {
      _searchWrapperFocus.requestFocus();
    }
  }

  void _scheduleCheckUpdateDialog() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || _updateDialogOpen || _bossKeyConflictDialogOpen) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      if (!ref.read(appControllerProvider.notifier).consumeShouldShowUpdatePopup()) {
        return;
      }
      _updateDialogOpen = true;
      try {
        await showUpdateAvailableDialog(context);
      } finally {
        _updateDialogOpen = false;
        if (mounted) _scheduleCheckBossKeyConflictDialog();
      }
    });
  }

  void _scheduleCheckBossKeyConflictDialog() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || _bossKeyConflictDialogOpen || _updateDialogOpen) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      final ctrl = ref.read(appControllerProvider.notifier);
      if (!ctrl.consumeShouldShowBossKeyConflictPopup()) {
        return;
      }
      _bossKeyConflictDialogOpen = true;
      try {
        final st = ref.read(appControllerProvider);
        final goSettings = await showKimConfirmDialog(
          context,
          title: '🐟 摸鱼键已被占用',
          message:
              '全局摸鱼快捷键「${st.bossKeyShortcut}」已被系统或其他软件占用，当前暂未生效。\n\n建议立即更换为其他快捷键（例如 Alt+W、Ctrl+Shift+H 或 F9）。',
          confirmLabel: '立即更换',
          cancelLabel: '稍后再说',
        );
        if (goSettings && mounted) {
          await showBossKeyDialog(context);
        }
      } finally {
        _bossKeyConflictDialogOpen = false;
        if (mounted) _scheduleCheckUpdateDialog();
      }
    });
  }

  @override
  void dispose() {
    RemoteInputService.instance.popHandler(_handleHomeRemoteAction);
    if (RemoteInputService.instance.onRequestInitialFocus ==
        _requestInitialFocus) {
      RemoteInputService.instance.onRequestInitialFocus = null;
    }
    if (RemoteInputService.instance.onRootBack == _handleRootBack) {
      RemoteInputService.instance.onRootBack = null;
    }
    _suggestDebounce?.cancel();
    _hideSuggestions();
    _searchFocus.removeListener(_onSearchFocusChanged);
    _searchFocus.dispose();
    _searchWrapperFocus.dispose();
    _homeScope.dispose();
    _searchCtrl.dispose();
    _scrollCtrl.dispose();
    _spinCtrl.dispose();
    super.dispose();
  }

  void _onSearchFocusChanged() {
    if (!mounted) return;
    if (_searchFocus.hasFocus &&
        _searchCtrl.text.trim().isNotEmpty &&
        _suggestions.isNotEmpty) {
      _showOrUpdateSuggestOverlay();
    } else if (!_searchFocus.hasFocus) {
      _hideSuggestions();
    }
  }

  void _hideSuggestions() {
    _highlightIdx = -1;
    _suggestOverlay?.remove();
    _suggestOverlay = null;
  }

  void _onSearchChanged(String raw) {
    final q = raw.trim();
    _suggestDebounce?.cancel();
    _suggestSeq++;
    if (q.isEmpty) {
      _suggestions = const [];
      if (_suggestLoading && mounted) {
        setState(() => _suggestLoading = false);
      }
      _hideSuggestions();
      return;
    }

    final mySeq = _suggestSeq;
    _suggestDebounce = Timer(const Duration(milliseconds: 220), () async {
      if (!mounted || mySeq != _suggestSeq) return;
      setState(() => _suggestLoading = true);
      final list = await SearchSuggestService.suggest(q, limit: 10);
      if (!mounted || mySeq != _suggestSeq) return;
      setState(() => _suggestLoading = false);
      if (_searchCtrl.text.trim() != q || !_searchFocus.hasFocus) return;
      _suggestions = list;
      _highlightIdx = -1;
      if (list.isEmpty) {
        _hideSuggestions();
      } else {
        _showOrUpdateSuggestOverlay();
      }
    });
  }

  void _pickSuggestion(SearchSuggestion item, AppController ctrl) {
    _suggestDebounce?.cancel();
    _suggestSeq++;
    _searchCtrl.text = item.title;
    _searchCtrl.selection = TextSelection.collapsed(offset: item.title.length);
    _suggestions = const [];
    if (_suggestLoading && mounted) {
      setState(() => _suggestLoading = false);
    }
    _hideSuggestions();
    _searchFocus.unfocus();
    ctrl.doSearch(item.title);
  }

  void _submitSearch(String raw, AppController ctrl) {
    _suggestDebounce?.cancel();
    _suggestSeq++;
    if (_suggestLoading && mounted) {
      setState(() => _suggestLoading = false);
    }
    _hideSuggestions();
    ctrl.doSearch(raw);
  }

  void _searchFromDoubanCard(VideoItem item, AppController ctrl) {
    final keyword = DoubanRepository.searchKeyword(item.vodName);
    _suggestDebounce?.cancel();
    _suggestSeq++;
    if (_suggestLoading && mounted) {
      setState(() => _suggestLoading = false);
    }
    _searchCtrl.text = keyword;
    _searchCtrl.selection = TextSelection.collapsed(offset: keyword.length);
    _hideSuggestions();
    _searchFocus.unfocus();
    unawaited(ctrl.doSearch(keyword));
  }

  KeyEventResult _handleSearchKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (_suggestOverlay == null || _suggestions.isEmpty) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      _highlightIdx = (_highlightIdx + 1) % _suggestions.length;
      _suggestOverlay?.markNeedsBuild();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _highlightIdx = _highlightIdx <= 0
          ? _suggestions.length - 1
          : _highlightIdx - 1;
      _suggestOverlay?.markNeedsBuild();
      return KeyEventResult.handled;
    }
    if (RemoteInputService.isBackKey(key)) {
      _hideSuggestions();
      _searchFocus.unfocus();
      _searchWrapperFocus.requestFocus();
      return KeyEventResult.handled;
    }
    if (RemoteInputService.isConfirmKey(key) &&
        _highlightIdx >= 0 &&
        _highlightIdx < _suggestions.length) {
      _pickSuggestion(
        _suggestions[_highlightIdx],
        ref.read(appControllerProvider.notifier),
      );
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _showOrUpdateSuggestOverlay() {
    if (_suggestOverlay != null) {
      _suggestOverlay!.markNeedsBuild();
      return;
    }
    final overlay = Overlay.of(context, rootOverlay: true);
    _suggestOverlay = OverlayEntry(
      builder: (ctx) {
        if (_suggestions.isEmpty) return const SizedBox.shrink();
        final ctrl = ref.read(appControllerProvider.notifier);
        return Positioned(
          width: 280,
          child: CompositedTransformFollower(
            link: _searchLayerLink,
            showWhenUnlinked: false,
            offset: const Offset(0, 40),
            child: TapRegion(
              groupId: 'search_suggest',
              child: Material(
                color: Colors.transparent,
                child: Container(
                  constraints: const BoxConstraints(maxHeight: 340),
                  decoration: BoxDecoration(
                    color: KimTheme.cardBg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: KimTheme.border),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.45),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 7, 10, 5),
                        child: Row(
                          children: const [
                            Icon(Icons.auto_awesome,
                                size: 13, color: KimTheme.cyan),
                            SizedBox(width: 5),
                            Text(
                              '联想片名（支持首拼 / 拼音 / 关键字）',
                              style: TextStyle(
                                color: KimTheme.textMuted,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 1, color: KimTheme.border),
                      Flexible(
                        child: ListView.builder(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          shrinkWrap: true,
                          itemCount: _suggestions.length,
                          itemBuilder: (_, idx) {
                            final item = _suggestions[idx];
                            final highlighted = idx == _highlightIdx;
                            return _SuggestRow(
                              item: item,
                              highlighted: highlighted,
                              onHover: (hovering) {
                                if (hovering && _highlightIdx != idx) {
                                  _highlightIdx = idx;
                                  _suggestOverlay?.markNeedsBuild();
                                }
                              },
                              onTap: () => _pickSuggestion(item, ctrl),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
    overlay.insert(_suggestOverlay!);
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients) return;
    final pos = _scrollCtrl.position;
    final showTop = pos.pixels > 600;
    if (showTop != _showBackTop) {
      setState(() => _showBackTop = showTop);
    }
    final threshold = HomeView.categoryLoadMoreExtent(pos.viewportDimension);
    if (pos.pixels >= pos.maxScrollExtent - threshold) {
      ref.read(appControllerProvider.notifier).loadMore();
    }
  }

  void _scheduleMaybeLoadMore() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollCtrl.hasClients) return;
      final st = ref.read(appControllerProvider);
      if (st.listMode != ListMode.category ||
          st.listLoading ||
          st.page >= st.pagecount ||
          st.videos.isEmpty ||
          st.footerText.startsWith('加载失败')) {
        return;
      }
      final pos = _scrollCtrl.position;
      final threshold = HomeView.categoryLoadMoreExtent(pos.viewportDimension);
      if (pos.maxScrollExtent <= threshold ||
          pos.pixels >= pos.maxScrollExtent - threshold) {
        ref.read(appControllerProvider.notifier).loadMore();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(appControllerProvider);
    final ctrl = ref.read(appControllerProvider.notifier);

    _scheduleMaybeLoadMore();

    return FocusScope(
      node: _homeScope,
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (ModalRoute.of(context)?.isCurrent == false) {
          return KeyEventResult.ignored;
        }
        if (st.playerOpen) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.f11) {
          unawaited(ctrl.toggleFullscreen());
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Scaffold(
        backgroundColor: KimTheme.bg,
      body: Stack(
        children: [
          Column(
            children: [
              if (!st.isFullscreen)
                KimWindowTitleBar(
                  title: 'KimBoxTV',
                  alwaysOnTop: st.alwaysOnTop,
                  isFullscreen: st.isFullscreen,
                  onToggleAlwaysOnTop: ctrl.toggleAlwaysOnTop,
                  onToggleFullscreen: ctrl.toggleFullscreen,
                ),
              _buildTopbar(context, st, ctrl),
              Expanded(
                child: Stack(
                  children: [
                    CustomScrollView(
                      controller: _scrollCtrl,
                  scrollCacheExtent: const ScrollCacheExtent.pixels(800),
                  slivers: [
                    if (st.videos.isEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 24, vertical: 64),
                          child: Center(
                            child: Text(
                              st.statusMessage ?? '暂无相关影片',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: KimTheme.textMuted,
                                fontSize: 16,
                              ),
                            ),
                          ),
                        ),
                      )
                    else
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
                        sliver: SliverLayoutBuilder(
                          builder: (_, constraints) {
                            final w = constraints.crossAxisExtent;
                            const gap = 20.0;
                            final cols = HomeView.gridColumnCountForWidth(w);
                            final cardW = (w - gap * (cols - 1)) / cols;
                            final posterH = cardW * 1.4;
                            final textScale = MediaQuery.textScalerOf(context)
                                .scale(1.0)
                                .clamp(1.0, 2.0);
                            final baseInfoH = (st.listMode == ListMode.search ||
                                    st.listMode == ListMode.favorites ||
                                    st.listMode == ListMode.history ||
                                    (st.isDoubanActive &&
                                        st.listMode == ListMode.category))
                                ? 82.0
                                : 64.0;
                            final infoH = baseInfoH * textScale;
                            final ratio = cardW / (posterH + infoH);
                            final isStatic = st.listMode == ListMode.favorites ||
                                st.listMode == ListMode.history;

                            return SliverGrid(
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: cols,
                                mainAxisSpacing: gap,
                                crossAxisSpacing: gap,
                                childAspectRatio: ratio,
                              ),
                                delegate: SliverChildBuilderDelegate(
                                  (ctx, idx) {
                                    final v = st.videos[idx];
                                    return RepaintBoundary(
                                      child: _VideoCard(
                                        item: v,
                                        showDelete: isStatic,
                                        onTap: () {
                                          if (isBuiltinDoubanSite(
                                              v.siteKey ?? '')) {
                                            _searchFromDoubanCard(v, ctrl);
                                          } else if (st.listMode !=
                                                  ListMode.history &&
                                              st.clickPlayMode == 'info') {
                                            showVodDetailModal(context,
                                                item: v);
                                          } else {
                                            if (v.matchedSources.isNotEmpty) {
                                              ctrl.primeKnownSameSources(
                                                v.vodName,
                                                v.matchedSources,
                                              );
                                            }
                                            ctrl.openDetail(
                                              v.vodId,
                                              siteKey:
                                                  v.siteKey ?? st.activeSiteKey,
                                              vodName: v.vodName,
                                            );
                                          }
                                        },
                                        onToggleFav: () => ctrl.toggleCardFavorite(v),
                                        onDelete: isStatic
                                            ? () async {
                                                final isFav =
                                                    st.listMode == ListMode.favorites;
                                                final ok = await showKimConfirmDialog(
                                                  context,
                                                  title: isFav ? '删除收藏' : '删除历史记录',
                                                  message: isFav
                                                      ? '确定删除收藏「${v.vodName}」？'
                                                      : '确定删除「${v.vodName}」的播放记录？',
                                                );
                                                if (ok) ctrl.deleteStaticItem(v);
                                              }
                                            : null,
                                      ),
                                    );
                                  },
                                  childCount: st.videos.length,
                                ),
                            );
                          },
                        ),
                      ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(24, 28, 24, 40),
                        child: Center(
                          child: Text(
                            st.footerText,
                            style: const TextStyle(
                              color: KimTheme.textMuted,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                    if (st.listMode == ListMode.search &&
                        st.listLoading &&
                        st.videos.isNotEmpty)
                      const Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: SizedBox(
                          height: 2,
                          child: LinearProgressIndicator(
                            color: KimTheme.cyan,
                            backgroundColor: Colors.transparent,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          // 回到顶部悬浮按钮
          Positioned(
            right: 24,
            bottom: 24,
            child: ExcludeFocus(
              excluding: !_showBackTop,
              child: IgnorePointer(
                ignoring: !_showBackTop,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 180),
                  opacity: _showBackTop ? 1 : 0,
                  child: AnimatedSlide(
                    duration: const Duration(milliseconds: 180),
                    offset: _showBackTop ? Offset.zero : const Offset(0, 0.2),
                    child: _BackToTopButton(
                      onPressed: () {
                        _scrollCtrl.animateTo(
                          0,
                          duration: const Duration(milliseconds: 300),
                          curve: Curves.easeOut,
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
    );
  }

  Widget _buildTopbar(BuildContext context, AppState st, AppController ctrl) {
    final isDefault = st.defaultSiteKey.isNotEmpty &&
        st.defaultSiteKey == st.activeSiteKey;

    final configItems = st.configs.isEmpty
        ? const [
            KimSelectItem<int?>(
              value: null,
              label: '(还没有配置源，点右边「＋ 添加」)',
            ),
          ]
        : st.configs.map((c) {
            final isCur = c.id == st.currentConfigId;
            final label = (isCur && st.sites.isNotEmpty)
                ? '${c.displayName} · ${st.sites.length}站'
                : c.displayName;
            return KimSelectItem<int?>(value: c.id, label: label);
          }).toList();

    final jvmOk = st.jvmStatus.installed && st.jvmStatus.enabled;
    final doubanStar = (st.defaultSiteKey.isNotEmpty &&
            st.defaultSiteKey == kBuiltinDoubanSiteKey)
        ? '★ '
        : '';
    final siteItems = <KimSelectItem<String>>[
      if (st.doubanHotEnabled)
        KimSelectItem<String>(
          value: kBuiltinDoubanSiteKey,
          label: '$doubanStar🔥 豆瓣热播',
        ),
      if (st.sites.isEmpty && !st.doubanHotEnabled)
        const KimSelectItem<String>(value: '', label: '(未加载站点)')
      else
        ...st.sites.map((s) {
          final ping = st.sitePings[s.key];
          final starPrefix = (st.defaultSiteKey.isNotEmpty &&
                  s.key == st.defaultSiteKey)
              ? '★ '
              : '';
          String latLabel = '';
          if (ping != null && ping.ms > 0) {
            if (!ping.ok && !s.isDexSpider) {
              latLabel = ' · 超时';
            } else {
              latLabel = ping.ms >= 1000
                  ? ' · ${(ping.ms / 1000).toStringAsFixed(1)}s'
                  : ' · ${ping.ms}ms';
            }
          }
          final label = s.isDexSpider
              ? '$starPrefix🧩 ${s.name} (JVM 虫包)$latLabel'
              : '$starPrefix📺 ${s.name}$latLabel';
          return KimSelectItem<String>(
            value: s.key,
            label: label,
            enabled: !s.isDexSpider || jvmOk,
          );
        }),
    ];

    final startedLocal = st.startedAt.toLocal();
    final filterGroups = st.spiderFilters[st.activeCategoryId] ?? const [];
    final isStaticList = st.listMode == ListMode.favorites ||
        st.listMode == ListMode.history;

    return Container(
      decoration: BoxDecoration(
        color: KimTheme.bg,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 顶部导航栏
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            decoration: const BoxDecoration(
              color: Color(0xF2111418),
              border: Border(bottom: BorderSide(color: KimTheme.border)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Image.asset(
                              'assets/icon.png',
                              width: 28,
                              height: 28,
                              filterQuality: FilterQuality.high,
                            ),
                            const SizedBox(width: 8),
                            const Text(
                              'KimBox',
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFFF8FAFC),
                                letterSpacing: 0.4,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: KimTheme.accent,
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(
                                  color: const Color(0xFFFF6670)
                                      .withValues(alpha: 0.7),
                                  width: 1,
                                ),
                              ),
                              child: const Text(
                                'TV',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                  height: 1.05,
                                  letterSpacing: 0.6,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      // 配置源管理组
                      KimDropdown<int?>(
                        value: st.currentConfigId,
                        items: configItems,
                        minWidth: 110,
                        maxWidth: 160,
                        tooltip: '配置源',
                        onChanged: (v) {
                          if (v != null) ctrl.activateConfig(v);
                        },
                      ),
                      KimButton(
                        label: '＋ 添加',
                        tooltip: '添加配置源',
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                        onPressed: () async {
                          final ans = await showAskTextDialog(
                            context,
                            title: '添加配置源',
                            hint:
                                '第一行填 http/https 链接或本地文件路径（自动识别无后缀 / .json / .txt / Base64）；第二行可自定义名称（首页显示用，可留空）',
                            placeholder: 'https://example.com/tvbox 或本地路径',
                            secondPlaceholder: '自定义名称（可选，例如：我的源）',
                          );
                          if (ans != null && ans.value.isNotEmpty) {
                            await ctrl.addConfig(ans.value, ans.value2);
                          }
                        },
                      ),
                      KimButton(
                        label: '管理',
                        variant: KimButtonVariant.ghost,
                        tooltip: '配置源管理、备份、清理缓存、摸鱼键与初始化',
                        hasRedDot: st.hasUpdateBadge,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 8),
                        onPressed: () async {
                          await showConfigManagerDialog(context);
                          if (mounted) _scheduleCheckUpdateDialog();
                        },
                      ),
                      const SizedBox(width: 4),
                      // 站点切换组
                      KimDropdown<String>(
                        value: st.activeSiteKey,
                        items: siteItems,
                        minWidth: 110,
                        maxWidth: 160,
                        tooltip: '当前站点',
                        onTapOpen: () => ctrl.measureSpiderLatencies(),
                        onChanged: (v) {
                          if (v != null && v.isNotEmpty) ctrl.switchSite(v);
                        },
                      ),
                      KimButton(
                        label: isDefault ? '★ 已是默认' : '☆ 设为默认',
                        variant: KimButtonVariant.ghost,
                        tooltip: isDefault
                            ? (st.doubanHotEnabled
                                ? '点击可取消默认（取消后启动时默认进入「豆瓣热播」）'
                                : '点击可取消默认（取消后启动时使用第一个可用站点）')
                            : '把当前站点设为默认',
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 8),
                        onPressed: () async {
                          if (isDefault) {
                            final ok = await showKimConfirmDialog(
                              context,
                              title: '取消默认站点',
                              message: st.doubanHotEnabled
                                  ? '取消当前默认站点？\n取消后，启动时自动进入「豆瓣热播」。'
                                  : '取消当前默认站点？\n取消后，启动时自动使用第一个可用站点。',
                            );
                            if (ok) ctrl.toggleDefaultSite();
                          } else {
                            ctrl.toggleDefaultSite();
                          }
                        },
                      ),
                      const SizedBox(width: 4),
                      // 搜索组
                      KimDropdown<String>(
                        value: st.searchScope,
                        items: const [
                          KimSelectItem(value: 'all', label: '全站'),
                          KimSelectItem(value: 'site', label: '本站'),
                        ],
                        minWidth: 66,
                        fontSize: 12,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 6),
                        tooltip: '搜索范围',
                        onChanged: (v) {
                          if (v != null) ctrl.saveSearchScope(v);
                        },
                      ),
                      CompositedTransformTarget(
                        link: _searchLayerLink,
                        child: TapRegion(
                          groupId: 'search_suggest',
                          onTapOutside: (_) {
                            _hideSuggestions();
                            _searchFocus.unfocus();
                          },
                          child: KimFocusable(
                            focusNode: _searchWrapperFocus,
                            borderRadius: 6,
                            onActivate: () => unawaited(_openRemoteSearchKeyboard()),
                            child: Focus(
                              skipTraversal: true,
                              onKeyEvent: _handleSearchKeyEvent,
                              child: SizedBox(
                              width: 210,
                              height: 36,
                              child: ValueListenableBuilder<TextEditingValue>(
                                valueListenable: _searchCtrl,
                                builder: (_, val, _) {
                                  Widget? suffix;
                                  if (_suggestLoading) {
                                    suffix = const Padding(
                                      padding: EdgeInsets.all(10),
                                      child: SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 1.8,
                                          color: KimTheme.cyan,
                                        ),
                                      ),
                                    );
                                  } else if (val.text.isNotEmpty) {
                                    suffix = IconButton(
                                      tooltip: '清空',
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(
                                          minWidth: 28, minHeight: 28),
                                      icon: const Icon(Icons.close,
                                          size: 15, color: KimTheme.textMuted),
                                      onPressed: () {
                                        _searchCtrl.clear();
                                        _onSearchChanged('');
                                        _searchFocus.requestFocus();
                                      },
                                    );
                                  }
                                  return TextField(
                                    controller: _searchCtrl,
                                    focusNode: _searchFocus,
                                    groupId: 'search_suggest',
                                    onTapOutside: (_) {},
                                    onChanged: _onSearchChanged,
                                    onSubmitted: (v) => _submitSearch(v, ctrl),
                                    style: const TextStyle(
                                        fontSize: 14, color: KimTheme.text),
                                    decoration: InputDecoration(
                                      hintText: '搜索影片 / 首拼...',
                                      hintStyle: const TextStyle(
                                          color: KimTheme.textMuted,
                                          fontSize: 13),
                                      filled: true,
                                      fillColor: KimTheme.cardBg,
                                      isDense: true,
                                      contentPadding: const EdgeInsets.only(
                                          left: 12,
                                          right: 4,
                                          top: 8,
                                          bottom: 8),
                                      suffixIcon: suffix,
                                      suffixIconConstraints:
                                          const BoxConstraints(
                                              minWidth: 30, minHeight: 30),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(6),
                                        borderSide: const BorderSide(
                                            color: KimTheme.border),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(6),
                                        borderSide: const BorderSide(
                                            color: KimTheme.border),
                                      ),
                                      focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(6),
                                        borderSide: const BorderSide(
                                            color: KimTheme.accent),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                          ),
                        ),
                      ),
                      KimButton(
                        label: '搜索',
                        variant: KimButtonVariant.secondary,
                        onPressed: () =>
                            _submitSearch(_searchCtrl.text, ctrl),
                      ),
                      KimButton(
                        variant: KimButtonVariant.secondary,
                        tooltip: '刷新源内容（重新拉取当前列表）',
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 8),
                        onPressed: ctrl.reloadHome,
                        child: RotationTransition(
                          turns: _spinCtrl,
                          child: const Icon(Icons.refresh,
                              size: 19, color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Tooltip(
                  message:
                      'KimBoxTV v${st.version}\nFlutter 桌面版\n服务启动于 ${startedLocal.toString().split('.').first}',
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: KimTheme.cyan.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: KimTheme.cyan.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Text(
                      'v${st.version}',
                      style: const TextStyle(
                        color: KimTheme.cyanText,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                if (st.isFullscreen) ...[
                  const SizedBox(width: 8),
                  KimButton(
                    variant: KimButtonVariant.secondary,
                    tooltip: '退出全屏 (F11 / Esc)',
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    onPressed: ctrl.toggleFullscreen,
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CustomPaint(
                          size: Size(11, 11),
                          painter: KimFullscreenGlyphPainter(
                            Colors.white,
                            exit: true,
                          ),
                        ),
                        SizedBox(width: 6),
                        Text(
                          '退出全屏',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),

          // 分类标签栏（最多 3 行，超出内部滚动）
          Container(
            width: double.infinity,
            constraints: const BoxConstraints(maxHeight: 128),
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
            decoration: const BoxDecoration(
              color: KimTheme.cardBg,
              border: Border(bottom: BorderSide(color: KimTheme.border)),
            ),
            child: SingleChildScrollView(
              child: Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  _TabPill(
                    label: '⭐ 收藏',
                    active: st.listMode == ListMode.favorites,
                    onTap: ctrl.showFavorites,
                  ),
                  _TabPill(
                    label: '🕘 历史',
                    active: st.listMode == ListMode.history,
                    onTap: ctrl.showHistory,
                  ),
                  for (final c in st.categories)
                    _TabPill(
                      label: c.typeName,
                      active: st.listMode == ListMode.category &&
                          st.activeCategoryId == c.typeId,
                      onTap: () => ctrl.loadCategory(c.typeId),
                    ),
                ],
              ),
            ),
          ),

          // 虫包站源筛选项（来自 homeContent.filters）
          if (st.listMode == ListMode.category && filterGroups.isNotEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(24, 10, 24, 4),
              color: KimTheme.bg,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: filterGroups.map((g) {
                  final cur =
                      st.spiderFilterSel[st.activeCategoryId]?[g.key] ?? '';
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(minWidth: 42),
                          child: Text(
                            g.name,
                            style: const TextStyle(
                              fontSize: 12,
                              color: KimTheme.textMuted,
                            ),
                          ),
                        ),
                        _FilterChip(
                          label: '全部',
                          active: cur.isEmpty,
                          onTap: () => ctrl.setSpiderFilter(
                              st.activeCategoryId, g.key, ''),
                        ),
                        for (final v in g.values)
                          _FilterChip(
                            label: v.n.isNotEmpty ? v.n : v.v,
                            active: cur == v.v,
                            onTap: () => ctrl.setSpiderFilter(
                                st.activeCategoryId, g.key, v.v),
                          ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),

          // 豆瓣热播提示条
          if (st.isDoubanActive && st.listMode == ListMode.category)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 7),
              decoration: const BoxDecoration(
                color: KimTheme.toolbarBg,
                border: Border(bottom: BorderSide(color: KimTheme.border)),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.search_rounded,
                    size: 14,
                    color: KimTheme.textMuted,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      st.sites.isEmpty
                          ? '点海报即在已启用站点搜索该片，不进豆瓣详情（尚未添加配置源，点顶部「＋ 添加」后即可搜索播放）'
                          : '点海报即在已启用站点搜索该片，不进豆瓣详情',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: KimTheme.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ),

          // 收藏/历史列表工具栏
          if (isStaticList)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              decoration: const BoxDecoration(
                color: KimTheme.toolbarBg,
                border: Border(bottom: BorderSide(color: KimTheme.border)),
              ),
              child: Row(
                children: [
                  Text(
                    st.listMode == ListMode.favorites
                        ? '收藏夹 · 共 ${st.videos.length} 部（鼠标移到海报上可单条删除）'
                        : '播放历史 · 共 ${st.videos.length} 条（鼠标移到海报上可单条删除）',
                    style: const TextStyle(
                      fontSize: 13,
                      color: KimTheme.textMuted,
                    ),
                  ),
                  const Spacer(),
                  KimButton(
                    label: '🗑 清空全部',
                    variant: KimButtonVariant.ghost,
                    fontSize: 12,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    onPressed: () async {
                      final isFav = st.listMode == ListMode.favorites;
                      final ok = await showKimConfirmDialog(
                        context,
                        title: isFav ? '清空收藏' : '清空历史',
                        message: isFav
                            ? '确定清空全部收藏吗？此操作不可恢复。'
                            : '确定清空全部播放历史吗？此操作不可恢复。',
                      );
                      if (ok) ctrl.clearCurrentStaticList();
                    },
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _TabPill extends StatefulWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _TabPill({
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  State<_TabPill> createState() => _TabPillState();
}

class _TabPillState extends State<_TabPill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return KimFocusable(
      borderRadius: 20,
      onActivate: widget.onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: widget.active ? KimTheme.accent : Colors.transparent,
              borderRadius: BorderRadius.circular(20),
              boxShadow: kimHoverBorderShadow(Colors.white, _hovered),
            ),
            foregroundDecoration: kimHoverBorderForeground(
              Colors.white,
              _hovered,
              radius: 20,
            ),
            child: Text(
              widget.label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: widget.active ? FontWeight.w600 : FontWeight.normal,
                color: widget.active || _hovered
                    ? Colors.white
                    : KimTheme.textMuted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FilterChip extends StatefulWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _FilterChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  State<_FilterChip> createState() => _FilterChipState();
}

class _FilterChipState extends State<_FilterChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return KimFocusable(
      borderRadius: 999,
      onActivate: widget.onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: widget.active
                  ? KimTheme.accent
                  : (_hovered
                      ? Colors.white.withValues(alpha: 0.12)
                      : Colors.white.withValues(alpha: 0.06)),
              borderRadius: BorderRadius.circular(999),
              boxShadow: kimHoverBorderShadow(Colors.white, _hovered),
            ),
            foregroundDecoration: kimHoverBorderForeground(
              Colors.white,
              _hovered,
              radius: 999,
            ),
            child: Text(
              widget.label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: widget.active ? FontWeight.w600 : FontWeight.normal,
                color: widget.active || _hovered
                    ? Colors.white
                    : KimTheme.textMuted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _VideoCard extends StatefulWidget {
  final VideoItem item;
  final bool showDelete;
  final VoidCallback onTap;
  final VoidCallback onToggleFav;
  final VoidCallback? onDelete;

  const _VideoCard({
    required this.item,
    required this.showDelete,
    required this.onTap,
    required this.onToggleFav,
    this.onDelete,
  });

  @override
  State<_VideoCard> createState() => _VideoCardState();
}

class _VideoCardState extends State<_VideoCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final v = widget.item;
    final isDouban = isBuiltinDoubanSite(v.siteKey ?? '');
    final displayYear = normalizeVodYear(v.vodYear);
    final showDeleteBtn =
        widget.showDelete && _hovered && widget.onDelete != null;
    final pct = (v.position > 0 && v.duration > 0)
        ? (v.position / v.duration).clamp(0.0, 1.0)
        : 0.0;

    return KimFocusable(
      borderRadius: 8,
      scaleOnFocus: true,
      focusScale: 1.03,
      onActivate: widget.onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            transform: _hovered
                ? Matrix4.translationValues(0, -4, 0)
                : Matrix4.identity(),
            decoration: BoxDecoration(
              color: KimTheme.cardBg,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: _hovered ? Colors.white : KimTheme.border,
            ),
            boxShadow: _hovered
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.5),
                      blurRadius: 24,
                      offset: const Offset(0, 8),
                    ),
                    BoxShadow(
                      color: Colors.white.withValues(alpha: 0.16),
                      blurRadius: 10,
                    ),
                  ]
                : null,
          ),
          foregroundDecoration: _hovered
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.white, width: 2),
                )
              : null,
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: 1 / 1.4,
                child: Container(
                  color: KimTheme.posterBg,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      PosterImage(rawUrl: v.vodPic),
                      if (v.vodRemarks.isNotEmpty)
                        Positioned(
                          right: 6,
                          bottom: 6,
                          child: Container(
                            constraints: const BoxConstraints(maxWidth: 140),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.75),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              v.vodRemarks,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: KimTheme.remarksGold,
                                fontSize: 11,
                              ),
                            ),
                          ),
                        ),
                      if (pct > 0)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          height: 3,
                          child: Container(
                            color: Colors.white.withValues(alpha: 0.18),
                            alignment: Alignment.centerLeft,
                            child: FractionallySizedBox(
                              widthFactor: pct,
                              child: Container(color: KimTheme.accent),
                            ),
                          ),
                        ),
                      if (!isDouban && (_hovered || v.faved))
                        Positioned(
                          top: 6,
                          right: 6,
                          child: _CircleAction(
                            size: 28,
                            color: Colors.black.withValues(alpha: 0.55),
                            hoverColor: Colors.black.withValues(alpha: 0.8),
                            tooltip: v.faved ? '取消收藏' : '收藏',
                            onTap: widget.onToggleFav,
                            child: Text(
                              v.faved ? '★' : '☆',
                              style: const TextStyle(
                                color: KimTheme.starGold,
                                fontSize: 16,
                                height: 1,
                              ),
                            ),
                          ),
                        ),
                      if (displayYear.isNotEmpty && !showDeleteBtn)
                        Positioned(
                          top: 6,
                          left: 6,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFF2F71E3),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              displayYear,
                              maxLines: 1,
                              style: const TextStyle(
                                color: KimTheme.text,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                height: 1.2,
                              ),
                            ),
                          ),
                        ),
                      if (showDeleteBtn)
                        Positioned(
                          top: 6,
                          left: 6,
                          child: _CircleAction(
                            size: 26,
                            color: Colors.black.withValues(alpha: 0.6),
                            hoverColor: const Color(0xFFC0392B),
                            tooltip: '删除这条记录',
                            onTap: widget.onDelete!,
                            child: const Text(
                              '✕',
                              style: TextStyle(
                                color: KimTheme.danger,
                                fontSize: 13,
                                height: 1,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        v.vodName.isNotEmpty ? v.vodName : '未知影片',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          height: 1.4,
                        ),
                      ),
                      if (v.doubanScore.isNotEmpty)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.star_rounded,
                              size: 14,
                              color: KimTheme.starGold,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              v.doubanScore,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: KimTheme.starGold,
                                height: 1.1,
                              ),
                            ),
                          ],
                        )
                      else if (v.siteName != null && v.siteName!.isNotEmpty)
                        Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(text: v.siteName!),
                              if (v.sources > 1)
                                TextSpan(
                                  text: ' · ${v.sources} 个源',
                                  style: const TextStyle(
                                    color: KimTheme.srcBlue,
                                  ),
                                ),
                            ],
                          ),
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
              ),
            ],
          ),
        ),
      ),
    ),
    );
  }
}

class _CircleAction extends StatefulWidget {
  final double size;
  final Color color;
  final Color hoverColor;
  final String tooltip;
  final VoidCallback onTap;
  final Widget child;

  const _CircleAction({
    required this.size,
    required this.color,
    required this.hoverColor,
    required this.tooltip,
    required this.onTap,
    required this.child,
  });

  @override
  State<_CircleAction> createState() => _CircleActionState();
}

class _CircleActionState extends State<_CircleAction> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return KimFocusable(
      borderRadius: widget.size / 2,
      onActivate: widget.onTap,
      child: Tooltip(
        message: widget.tooltip,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            onTap: widget.onTap,
            child: Container(
              width: widget.size,
              height: widget.size,
              decoration: BoxDecoration(
                color: _hovered ? widget.hoverColor : widget.color,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

class _BackToTopButton extends StatefulWidget {
  final VoidCallback onPressed;

  const _BackToTopButton({required this.onPressed});

  @override
  State<_BackToTopButton> createState() => _BackToTopButtonState();
}

class _BackToTopButtonState extends State<_BackToTopButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return KimFocusable(
      borderRadius: 23,
      onActivate: widget.onPressed,
      child: Tooltip(
        message: '回到顶部',
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            onTap: widget.onPressed,
            child: Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: _hovered ? KimTheme.accent : const Color(0xEB1B1F24),
                shape: BoxShape.circle,
                border: Border.all(
                  color: _hovered ? KimTheme.accent : KimTheme.border,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.35),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: const Text(
                '↑',
                style: TextStyle(color: Colors.white, fontSize: 20, height: 1),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SuggestRow extends StatelessWidget {
  final SearchSuggestion item;
  final bool highlighted;
  final ValueChanged<bool> onHover;
  final VoidCallback onTap;

  const _SuggestRow({
    required this.item,
    required this.highlighted,
    required this.onHover,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => onHover(true),
      onExit: (_) => onHover(false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          color: highlighted
              ? KimTheme.accent.withValues(alpha: 0.22)
              : Colors.transparent,
          child: Row(
            children: [
              Icon(
                Icons.search,
                size: 14,
                color: highlighted ? KimTheme.cyan : KimTheme.textMuted,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: highlighted ? Colors.white : KimTheme.text,
                    fontSize: 13,
                    fontWeight:
                        highlighted ? FontWeight.w600 : FontWeight.normal,
                  ),
                ),
              ),
              if (item.subtitle != null && item.subtitle!.isNotEmpty) ...[
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: KimTheme.cyan.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    item.subtitle!,
                    style: const TextStyle(
                      color: KimTheme.cyan,
                      fontSize: 10,
                    ),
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
