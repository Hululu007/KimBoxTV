import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/window_manager.dart';
import 'app_logger.dart';
import 'boss_key_service.dart';
import 'cache_cleaner.dart';
import 'category_filter.dart';
import 'cms_engine.dart';
import 'config_parser.dart';
import 'db/tvbox_db.dart';
import 'douban_repository.dart';
import 'jvm_bridge.dart';
import 'local_http_server.dart';
import 'modal_actions.dart';
import 'models.dart';
import 'mpv_player_service.dart';
import 'overlay_bridge.dart';
import 'paths.dart';
import 'playback_network.dart';
import 'player_launcher.dart';
import 'poster_disk_cache.dart';
import 'settings_store.dart';
import 'spider_engine.dart';
import 'spider_jar_resolver.dart';
import 'updater.dart';

enum ListMode { home, category, search, favorites, history }

enum PlaybackHealthStatus { healthy, monitoring, failed }

class PlaybackHealthVerdict {
  final PlaybackHealthStatus status;
  final String reason;

  const PlaybackHealthVerdict._(this.status, [this.reason = '']);

  static const PlaybackHealthVerdict healthy =
      PlaybackHealthVerdict._(PlaybackHealthStatus.healthy);
  static const PlaybackHealthVerdict monitoring =
      PlaybackHealthVerdict._(PlaybackHealthStatus.monitoring);

  const PlaybackHealthVerdict.failed(String reason)
      : this._(PlaybackHealthStatus.failed, reason);
}

class AppState {
  final String version;
  final DateTime startedAt;
  final List<ConfigRecord> configs;
  final int? currentConfigId;
  final String currentConfigUrl;
  final List<SiteInfo> sites;
  final String spiderJar;
  final String activeSiteKey;
  final String defaultSiteKey;
  final Map<String, SitePing> sitePings;
  final bool configLoading;
  final String? configLoadError;

  final List<CategoryItem> categories;
  final String activeCategoryId; // '__fav__', '__hist__', or typeId
  final Map<String, List<SpiderFilterGroup>> spiderFilters;
  final Map<String, Map<String, String>> spiderFilterSel;

  final ListMode listMode;
  final List<VideoItem> videos;
  final bool listLoading;
  final String? statusMessage;
  final String footerText;
  final int page;
  final int pagecount;
  final int totalCount;

  final String searchScope; // 'all' | 'site'
  final String clickPlayMode; // 'info' | 'direct'
  final bool refreshingHome;
  final String? toastText;
  final int toastSeq;

  // Player view state
  final bool playerOpen;
  final VideoDetail? currentDetail;
  final int currentSourceIdx;
  final int currentEpIdx;
  final bool isFullscreen;
  final bool alwaysOnTop;
  final MpvStateSnapshot mpv;
  final List<MpvTrackItem> tracks;
  final String currentSubId;
  final String currentAudioId;
  final ShowMark showMark;
  final bool adFilterEnabled;
  final String adMode; // 'cut' | 'skip'
  final bool adDebugVisible;
  final AdDebugSnapshot? adDebug;
  final MpvMetaSnapshot mpvMeta;
  final ProbeResult? lastProbe;
  final int adHitIndex;
  final bool adSkipLocked;
  final bool osdVisible;
  final bool autoNextEnabled;
  final bool autoSwitchSourceEnabled;
  static const int defaultCacheSecs = 120;
  static const List<int> cachePresetLevels = [120, 240, 360, 480, 600];

  static int normalizeCacheSecs(int? secs) =>
      secs != null && cachePresetLevels.contains(secs)
          ? secs
          : defaultCacheSecs;

  static const List<String> videoAspectModes = [
    'fit',
    'fill',
    'crop',
    '16:9',
    '4:3',
  ];

  static String normalizeVideoAspect(String? mode) =>
      mode != null && videoAspectModes.contains(mode) ? mode : 'fit';

  static String videoAspectLabel(String mode) {
    switch (mode) {
      case 'fill':
        return '填充';
      case 'crop':
        return '裁剪';
      case '16:9':
        return '16:9';
      case '4:3':
        return '4:3';
      case 'fit':
      default:
        return '适应';
    }
  }

  final int cacheSecs;
  final String hwdecMode; // 'auto' | 'hw' | 'sw'
  final String videoAspect; // 'fit' | 'fill' | 'crop' | '16:9' | '4:3'

  final List<ExternalPlayerInfo> externalPlayers;
  final String selectedExternalPlayerId;
  final List<SameSourceResult> sameSources;
  final bool sameSourcesLoading;
  final String? sameSourcesError;

  final JvmStatusSnapshot jvmStatus;
  final UpdateStatusSnapshot updateStatus;
  final bool hasUpdateBadge;
  final bool updatePopupEnabled;
  final bool launchFullscreen;
  final bool doubanHotEnabled;
  final int posterCacheMaxDays;
  final int posterCacheMaxMb;
  final String bossKeyShortcut;
  final bool bossKeyRegistered;
  final String? bossKeyError;

  const AppState({
    this.version = '3.18.81',
    required this.startedAt,
    this.configs = const [],
    this.currentConfigId,
    this.currentConfigUrl = '',
    this.sites = const [],
    this.spiderJar = '',
    this.activeSiteKey = '',
    this.defaultSiteKey = '',
    this.sitePings = const {},
    this.configLoading = false,
    this.configLoadError,
    this.categories = const [],
    this.activeCategoryId = '',
    this.spiderFilters = const {},
    this.spiderFilterSel = const {},
    this.listMode = ListMode.home,
    this.videos = const [],
    this.listLoading = false,
    this.statusMessage = '请在上方添加 TVBox 或 FongMi 的配置接口地址开始观影。',
    this.footerText = '',
    this.page = 1,
    this.pagecount = 1,
    this.totalCount = 0,
    this.searchScope = 'all',
    this.clickPlayMode = 'info',
    this.refreshingHome = false,
    this.toastText,
    this.toastSeq = 0,
    this.playerOpen = false,
    this.currentDetail,
    this.currentSourceIdx = 0,
    this.currentEpIdx = 0,
    this.isFullscreen = false,
    this.alwaysOnTop = false,
    this.mpv = const MpvStateSnapshot(),
    this.tracks = const [],
    this.currentSubId = 'no',
    this.currentAudioId = '',
    this.showMark = const ShowMark(),
    this.adFilterEnabled = true,
    this.adMode = 'cut',
    this.adDebugVisible = false,
    this.adDebug,
    this.mpvMeta = const MpvMetaSnapshot(),
    this.lastProbe,
    this.adHitIndex = -1,
    this.adSkipLocked = false,
    this.osdVisible = false,
    this.autoNextEnabled = true,
    this.autoSwitchSourceEnabled = true,
    this.cacheSecs = 120,
    this.hwdecMode = 'auto',
    this.videoAspect = 'fit',
    this.externalPlayers = const [],
    this.selectedExternalPlayerId = '',
    this.sameSources = const [],
    this.sameSourcesLoading = false,
    this.sameSourcesError,
    this.jvmStatus = const JvmStatusSnapshot(
      installed: false,
      enabled: true,
      running: false,
      port: 0,
      java: '',
      coldStartMs: 0,
      uptimeMs: 0,
      lastError: '',
    ),
    this.updateStatus = const UpdateStatusSnapshot(
      current: '3.18.81',
      mode: 'portable',
      checking: false,
      lastCheck: 0,
      hasUpdate: false,
      downloading: false,
      progress: 0,
      error: '',
    ),
    this.hasUpdateBadge = false,
    this.updatePopupEnabled = true,
    this.launchFullscreen = false,
    this.doubanHotEnabled = true,
    this.posterCacheMaxDays = PosterDiskCache.defaultMaxAgeDays,
    this.posterCacheMaxMb = PosterDiskCache.defaultMaxSizeMb,
    this.bossKeyShortcut = 'Alt+Q',
    this.bossKeyRegistered = true,
    this.bossKeyError,
  });

  bool get isDoubanActive =>
      doubanHotEnabled && isBuiltinDoubanSite(activeSiteKey);

  SiteInfo? get activeSite =>
      sites.where((s) => s.key == activeSiteKey).firstOrNull;

  /// 播放器当前影片所属站点（未加载详情时回退到首页选中站点 [activeSiteKey]）。
  String get playingSiteKey {
    final detailKey = currentDetail?.siteKey ?? '';
    return detailKey.isNotEmpty ? detailKey : activeSiteKey;
  }

  AppState copyWith({
    String? version,
    DateTime? startedAt,
    List<ConfigRecord>? configs,
    int? currentConfigId,
    bool clearCurrentConfigId = false,
    String? currentConfigUrl,
    List<SiteInfo>? sites,
    String? spiderJar,
    String? activeSiteKey,
    String? defaultSiteKey,
    Map<String, SitePing>? sitePings,
    bool? configLoading,
    String? configLoadError,
    bool clearConfigLoadError = false,
    List<CategoryItem>? categories,
    String? activeCategoryId,
    Map<String, List<SpiderFilterGroup>>? spiderFilters,
    Map<String, Map<String, String>>? spiderFilterSel,
    ListMode? listMode,
    List<VideoItem>? videos,
    bool? listLoading,
    String? statusMessage,
    bool clearStatusMessage = false,
    String? footerText,
    int? page,
    int? pagecount,
    int? totalCount,
    String? searchScope,
    String? clickPlayMode,
    bool? refreshingHome,
    String? toastText,
    bool clearToast = false,
    int? toastSeq,
    bool? playerOpen,
    VideoDetail? currentDetail,
    bool clearCurrentDetail = false,
    int? currentSourceIdx,
    int? currentEpIdx,
    bool? isFullscreen,
    bool? alwaysOnTop,
    MpvStateSnapshot? mpv,
    List<MpvTrackItem>? tracks,
    String? currentSubId,
    String? currentAudioId,
    ShowMark? showMark,
    bool? adFilterEnabled,
    String? adMode,
    bool? adDebugVisible,
    AdDebugSnapshot? adDebug,
    bool clearAdDebug = false,
    MpvMetaSnapshot? mpvMeta,
    ProbeResult? lastProbe,
    bool clearLastProbe = false,
    int? adHitIndex,
    bool? adSkipLocked,
    bool? osdVisible,
    bool? autoNextEnabled,
    bool? autoSwitchSourceEnabled,
    int? cacheSecs,
    String? hwdecMode,
    String? videoAspect,
    List<ExternalPlayerInfo>? externalPlayers,
    String? selectedExternalPlayerId,
    List<SameSourceResult>? sameSources,
    bool? sameSourcesLoading,
    String? sameSourcesError,
    bool clearSameSourcesError = false,
    JvmStatusSnapshot? jvmStatus,
    UpdateStatusSnapshot? updateStatus,
    bool? hasUpdateBadge,
    bool? updatePopupEnabled,
    bool? launchFullscreen,
    bool? doubanHotEnabled,
    int? posterCacheMaxDays,
    int? posterCacheMaxMb,
    String? bossKeyShortcut,
    bool? bossKeyRegistered,
    String? bossKeyError,
    bool clearBossKeyError = false,
  }) {
    return AppState(
      version: version ?? this.version,
      startedAt: startedAt ?? this.startedAt,
      configs: configs ?? this.configs,
      currentConfigId:
          clearCurrentConfigId ? null : (currentConfigId ?? this.currentConfigId),
      currentConfigUrl: currentConfigUrl ?? this.currentConfigUrl,
      sites: sites ?? this.sites,
      spiderJar: spiderJar ?? this.spiderJar,
      activeSiteKey: activeSiteKey ?? this.activeSiteKey,
      defaultSiteKey: defaultSiteKey ?? this.defaultSiteKey,
      sitePings: sitePings ?? this.sitePings,
      configLoading: configLoading ?? this.configLoading,
      configLoadError: clearConfigLoadError
          ? null
          : (configLoadError ?? this.configLoadError),
      categories: categories ?? this.categories,
      activeCategoryId: activeCategoryId ?? this.activeCategoryId,
      spiderFilters: spiderFilters ?? this.spiderFilters,
      spiderFilterSel: spiderFilterSel ?? this.spiderFilterSel,
      listMode: listMode ?? this.listMode,
      videos: videos ?? this.videos,
      listLoading: listLoading ?? this.listLoading,
      statusMessage:
          clearStatusMessage ? null : (statusMessage ?? this.statusMessage),
      footerText: footerText ?? this.footerText,
      page: page ?? this.page,
      pagecount: pagecount ?? this.pagecount,
      totalCount: totalCount ?? this.totalCount,
      searchScope: searchScope ?? this.searchScope,
      clickPlayMode: clickPlayMode ?? this.clickPlayMode,
      refreshingHome: refreshingHome ?? this.refreshingHome,
      toastText: clearToast ? null : (toastText ?? this.toastText),
      toastSeq: toastSeq ?? this.toastSeq,
      playerOpen: playerOpen ?? this.playerOpen,
      currentDetail:
          clearCurrentDetail ? null : (currentDetail ?? this.currentDetail),
      currentSourceIdx: currentSourceIdx ?? this.currentSourceIdx,
      currentEpIdx: currentEpIdx ?? this.currentEpIdx,
      isFullscreen: isFullscreen ?? this.isFullscreen,
      alwaysOnTop: alwaysOnTop ?? this.alwaysOnTop,
      mpv: mpv ?? this.mpv,
      tracks: tracks ?? this.tracks,
      currentSubId: currentSubId ?? this.currentSubId,
      currentAudioId: currentAudioId ?? this.currentAudioId,
      showMark: showMark ?? this.showMark,
      adFilterEnabled: adFilterEnabled ?? this.adFilterEnabled,
      adMode: adMode ?? this.adMode,
      adDebugVisible: adDebugVisible ?? this.adDebugVisible,
      adDebug: clearAdDebug ? null : (adDebug ?? this.adDebug),
      mpvMeta: mpvMeta ?? this.mpvMeta,
      lastProbe: clearLastProbe ? null : (lastProbe ?? this.lastProbe),
      adHitIndex: adHitIndex ?? this.adHitIndex,
      adSkipLocked: adSkipLocked ?? this.adSkipLocked,
      osdVisible: osdVisible ?? this.osdVisible,
      autoNextEnabled: autoNextEnabled ?? this.autoNextEnabled,
      autoSwitchSourceEnabled:
          autoSwitchSourceEnabled ?? this.autoSwitchSourceEnabled,
      cacheSecs: cacheSecs ?? this.cacheSecs,
      hwdecMode: hwdecMode ?? this.hwdecMode,
      videoAspect: videoAspect ?? this.videoAspect,
      externalPlayers: externalPlayers ?? this.externalPlayers,
      selectedExternalPlayerId:
          selectedExternalPlayerId ?? this.selectedExternalPlayerId,
      sameSources: sameSources ?? this.sameSources,
      sameSourcesLoading: sameSourcesLoading ?? this.sameSourcesLoading,
      sameSourcesError: clearSameSourcesError
          ? null
          : (sameSourcesError ?? this.sameSourcesError),
      jvmStatus: jvmStatus ?? this.jvmStatus,
      updateStatus: updateStatus ?? this.updateStatus,
      hasUpdateBadge: hasUpdateBadge ?? this.hasUpdateBadge,
      updatePopupEnabled: updatePopupEnabled ?? this.updatePopupEnabled,
      launchFullscreen: launchFullscreen ?? this.launchFullscreen,
      doubanHotEnabled: doubanHotEnabled ?? this.doubanHotEnabled,
      posterCacheMaxDays: posterCacheMaxDays ?? this.posterCacheMaxDays,
      posterCacheMaxMb: posterCacheMaxMb ?? this.posterCacheMaxMb,
      bossKeyShortcut: bossKeyShortcut ?? this.bossKeyShortcut,
      bossKeyRegistered: bossKeyRegistered ?? this.bossKeyRegistered,
      bossKeyError:
          clearBossKeyError ? null : (bossKeyError ?? this.bossKeyError),
    );
  }
}

final appControllerProvider =
    StateNotifierProvider<AppController, AppState>((ref) {
  return AppController();
});

class AppController extends StateNotifier<AppState> implements ModalActions {
  AppController({
    DoubanRepository? doubanRepository,
    this.categoryFetcher,
  })  : _douban = doubanRepository ?? DoubanRepository.instance,
        super(AppState(startedAt: DateTime.now()));

  final DoubanRepository _douban;
  final Future<CategoryResult> Function(SiteInfo site, String tid, int page)?
      categoryFetcher;
  int _doubanNextStart = 0;
  bool _doubanHasMore = false;

  static const _fullscreenChannel = MethodChannel('kimbox/window_fullscreen');
  final MpvPlayerService mpvService = MpvPlayerService();
  final LocalSettingsStore _prefs = LocalSettingsStore();
  late final NativeModalBridge modalBridge = NativeModalBridge(controller: this);

  AppState get currentState => state;

  @override
  set state(AppState value) {
    super.state = value;
    modalBridge.scheduleStateSync(value);
  }

  Timer? _toastTimer;
  Timer? _mpvPollTimer;
  Timer? _mpvMetaTimer;
  Timer? _tailSkipTimer;
  Timer? _catScanWatcher;
  Timer? _periodicUpdateTimer;
  Timer? _updDownloadTimer;
  Timer? _jvmPollTimer;
  Timer? _searchFlushTimer;

  @override
  void dispose() {
    modalBridge.dispose();
    _toastTimer?.cancel();
    _mpvPollTimer?.cancel();
    _mpvMetaTimer?.cancel();
    _tailSkipTimer?.cancel();
    _catScanWatcher?.cancel();
    _periodicUpdateTimer?.cancel();
    _updDownloadTimer?.cancel();
    _jvmPollTimer?.cancel();
    _searchFlushTimer?.cancel();
    super.dispose();
  }

  int _playToken = 0;
  int _detailSeq = 0;
  int _homeSeq = 0;
  int _catSeq = 0;
  int _allSourcesSeq = 0;
  int _searchSeq = 0;
  bool _pollingMpv = false;
  bool _wasFullscreenBeforePlayer = false;
  int? _pendingEpIdx;
  double? _pendingPos;
  String? _homeSiteKey;

  List<AdRange> _adRanges = [];
  int _adSkipLockedIdx = -1;
  DateTime _adSkipGuardUntil = DateTime.fromMillisecondsSinceEpoch(0);
  bool _eofHandled = false;
  DateTime _autoNextGuardUntil = DateTime.fromMillisecondsSinceEpoch(0);
  bool _sawProgress = false;
  DateTime _lastHistorySave = DateTime.fromMillisecondsSinceEpoch(0);
  double _lastGoodPos = 0;
  Map<String, String> _mediaHeaders = {};
  Future<void> _markWriteChain = Future<void>.value();

  int _preloadTotal = 0;
  int _preloadDone = 0;
  int _preloadOk = 0;
  int _preloadFailed = 0;
  bool _preloadRunning = false;
  String _preloadFingerprint = '';
  bool _preloadNotified = false;

  final Map<String, ({int ms, bool ok, bool dex, DateTime ts})> _sitePingCache =
      {};
  final Map<String, ({DateTime at, List<SameSourceResult> list})> _sourceCache =
      {};
  final Map<String, ({DateTime at, List<VideoItem> list, String footerText})>
      _allSearchCache = {};
  final Map<String, ({DateTime at, List<AggregatedSiteSource> list})>
      _knownSourcesByTitle = {};
  final Map<String, ({int avgMs, int fails})> _siteSearchStats = {};
  String _lastSearchKeyword = '';
  bool _spiderPingRunning = false;
  String _sessionPromptedUpdateVersion = '';
  String _sessionToastUpdateVersion = '';
  bool _sessionPromptedBossKeyConflict = false;

  static const int maxAutoSwitchSites = 5;
  final Set<String> _failedSiteKeys = <String>{};
  final Set<int> _failedLineIndices = <int>{};
  int _autoSwitchSiteCount = 0;
  DateTime? _playOpenAt;
  bool _sawVideoFrame = false;
  bool _failoverInFlight = false;
  int _failoverTargetEpIdx = 0;
  double _failoverTargetPos = 0.0;

  Future<void> init(String version) async {
    AppUpdater.currentVersion = version;
    AppUpdater.cleanupOnStart();
    TvboxDb.backup('startup');

    _prefs.load();
    final scope = _prefs.getString('tvbox_scope') ?? 'all';
    final rawClickPlayMode = _prefs.getString('tvbox_click_play_mode') ?? 'info';
    final clickPlayMode =
        (rawClickPlayMode == 'direct' || rawClickPlayMode == 'info')
            ? rawClickPlayMode
            : 'info';
    final playerPref = _prefs.getString('tvbox_player') ?? '';
    final autoNext = _prefs.getString('tvbox_autonext') != '0';
    final autoSwitchSource = _prefs.getString('tvbox_autoswitch') != '0';
    final adFilter = _prefs.getString('tvbox_adfilter') != '0';
    final rawMode = _prefs.getString('tvbox_admode') ?? 'cut';
    final adMode = (rawMode == 'cut' || rawMode == 'skip') ? rawMode : 'cut';
    final rawCache = int.tryParse(_prefs.getString('tvbox_cache') ?? '120');
    final cacheSecs = AppState.normalizeCacheSecs(rawCache);
    final rawHw = _prefs.getString('tvbox_hwdec') ?? 'auto';
    final hwdec = ['auto', 'hw', 'sw'].contains(rawHw) ? rawHw : 'auto';
    final videoAspect =
        AppState.normalizeVideoAspect(_prefs.getString('tvbox_video_aspect'));
    final osdVisible = _prefs.getString('tvbox_osd') == '1';
    final adDebugVisible = _prefs.getString('tvbox_addebug') == '1';
    final updatePopupEnabled = _prefs.getString('tvbox_upd_popup') != '0';
    final launchFullscreen = _prefs.getString('tvbox_launch_fullscreen') == '1';
    final doubanHotEnabled = _prefs.getString('tvbox_douban_hot') != '0';
    final rawPosterDays =
        int.tryParse(_prefs.getString('tvbox_poster_cache_days') ?? '');
    final posterCacheMaxDays = rawPosterDays != null && rawPosterDays >= 0
        ? rawPosterDays.clamp(0, 3650)
        : PosterDiskCache.defaultMaxAgeDays;
    final rawPosterMb =
        int.tryParse(_prefs.getString('tvbox_poster_cache_max_mb') ?? '');
    final posterCacheMaxMb = rawPosterMb != null && rawPosterMb >= 0
        ? rawPosterMb.clamp(0, 51200)
        : PosterDiskCache.defaultMaxSizeMb;

    final players = PlayerLauncher.listAvailable();
    final selectedPlayer = players.any((p) => p.id == playerPref)
        ? playerPref
        : (players.isNotEmpty ? players.first.id : '');

    BossKeyService.onPauseForBossKey = () async {
      await pauseCurrentPlayback();
    };
    BossKeyService.onWakeFromBossKey = () async {
      await pauseCurrentPlayback();
      showToast('🐟 已唤醒（已暂停，请手动点击播放）', 3000);
    };
    BossKeyService.initHandler();
    await BossKeyService.loadAndRegister();

    state = state.copyWith(
      version: version,
      searchScope: scope,
      clickPlayMode: clickPlayMode,
      externalPlayers: players,
      selectedExternalPlayerId: selectedPlayer,
      autoNextEnabled: autoNext,
      autoSwitchSourceEnabled: autoSwitchSource,
      adFilterEnabled: adFilter,
      adMode: adMode,
      cacheSecs: cacheSecs,
      hwdecMode: hwdec,
      videoAspect: videoAspect,
      osdVisible: osdVisible,
      adDebugVisible: adDebugVisible,
      updatePopupEnabled: updatePopupEnabled,
      launchFullscreen: launchFullscreen,
      doubanHotEnabled: doubanHotEnabled,
      posterCacheMaxDays: posterCacheMaxDays,
      posterCacheMaxMb: posterCacheMaxMb,
      bossKeyShortcut: BossKeyService.currentShortcut,
      bossKeyRegistered: BossKeyService.enabled
          ? (BossKeyService.isRegistered || BossKeyService.lastError == null)
          : true,
      bossKeyError: BossKeyService.lastError,
      clearBossKeyError: BossKeyService.lastError == null,
      configs: TvboxDb.listConfigs(),
      updateStatus: AppUpdater.status(),
      jvmStatus: _buildJvmStatus(),
    );

    modalBridge.ensureBound();
    mpvService.ensureInitialized();
    unawaited(mpvService.setAspectMode(videoAspect));
    if (launchFullscreen && !state.isFullscreen) {
      unawaited(setFullscreen(true, silent: true));
    }
    unawaited(PlaybackNetwork.warmSystemProxyAsync());
    if (adDebugVisible) _startMpvMetaTimer();

    // 启动后延迟在后台静默执行一次海报过期/超限自动清理，不阻塞首帧
    Future.delayed(const Duration(seconds: 5), () {
      if (mounted) unawaited(prunePosterCache());
    });

    // Auto-check updates 8s after startup + every 30min
    Future.delayed(const Duration(seconds: 8), () {
      if (mounted) unawaited(_startupUpdateCheck());
    });
    _periodicUpdateTimer = Timer.periodic(
      const Duration(minutes: 30),
      (_) => refreshUpdateStatus(force: false),
    );

    final saved = TvboxDb.listConfigs();
    if (saved.isNotEmpty) {
      await _applyConfig(saved.first);
    } else if (doubanHotEnabled) {
      state = state.copyWith(activeSiteKey: kBuiltinDoubanSiteKey);
      await loadHome();
    } else {
      state = state.copyWith(
        categories: const [],
        statusMessage: '还没有可用的配置源。点击顶部「＋ 添加」输入 TVBox / FongMi 配置地址。',
      );
    }
  }

  void showToast(String text, [int timeoutMs = 2600]) {
    _toastTimer?.cancel();
    state = state.copyWith(toastText: text, toastSeq: state.toastSeq + 1);
    _toastTimer = Timer(Duration(milliseconds: timeoutMs), () {
      state = state.copyWith(clearToast: true);
    });
  }

  JvmStatusSnapshot _buildJvmStatus() {
    return JvmBridge.status(
      spiderSites: state.sites.where((s) => s.isDexSpider).length,
      preloadTotal: _preloadTotal,
      preloadDone: _preloadDone,
      preloadOk: _preloadOk,
      preloadFailed: _preloadFailed,
      preloadRunning: _preloadRunning,
    );
  }

  void _refreshJvmStatusOnly() {
    state = state.copyWith(jvmStatus: _buildJvmStatus());
  }

  /* ==================== 配置源管理与快照 ==================== */

  String _configCachePath(int id) => p.join(AppPaths.cacheDir, 'config_$id.json');

  ParsedConfig? _loadConfigCache(int id) {
    try {
      final f = File(_configCachePath(id));
      if (!f.existsSync()) return null;
      final obj = jsonDecode(f.readAsStringSync());
      if (obj is Map) return ParsedConfig.fromJson(Map<String, dynamic>.from(obj));
    } catch (_) {}
    return null;
  }

  void _saveConfigCache(int id, ParsedConfig parsed) {
    try {
      File(_configCachePath(id)).writeAsStringSync(jsonEncode(parsed.toJson()));
    } catch (_) {}
  }

  void _removeConfigCache(int id) {
    try {
      final f = File(_configCachePath(id));
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  void _clearAllConfigCache() {
    SpiderJarResolver.clearMemoryCache();
    try {
      final dir = Directory(AppPaths.cacheDir);
      if (dir.existsSync()) {
        for (final ent in dir.listSync().whereType<File>()) {
          ent.deleteSync();
        }
      }
      final spidersDir = Directory(p.join(AppPaths.cacheDir, 'spiders'));
      if (spidersDir.existsSync()) {
        spidersDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  }

  static String resolveDefaultSiteKey(
    List<SiteInfo> list,
    String preferredKey, {
    required bool doubanHotEnabled,
    bool? jvmInstalled,
  }) {
    if (preferredKey == kBuiltinDoubanSiteKey && doubanHotEnabled) {
      return kBuiltinDoubanSiteKey;
    }
    if (preferredKey.isNotEmpty) {
      final pref = list.where((s) => s.key == preferredKey).firstOrNull;
      if (pref != null) return pref.key;
    }
    if (doubanHotEnabled) {
      return kBuiltinDoubanSiteKey;
    }
    if (list.isEmpty) return '';
    final first = list.first;
    final hasJvm = jvmInstalled ?? JvmBridge.installed();
    if (first.isDexSpider && !hasJvm) {
      return (list.where((s) => !s.isDexSpider).firstOrNull ?? first).key;
    }
    return first.key;
  }

  String _pickDefaultSiteKey(List<SiteInfo> list, String preferredKey) =>
      resolveDefaultSiteKey(
        list,
        preferredKey,
        doubanHotEnabled: state.doubanHotEnabled,
      );

  String _resolveNextSiteKey(List<SiteInfo> sites, String preferredDefault) {
    final stillActive = isBuiltinDoubanSite(state.activeSiteKey)
        ? (state.doubanHotEnabled ? state.activeSiteKey : null)
        : (state.activeSiteKey.isNotEmpty &&
                sites.any((s) => s.key == state.activeSiteKey)
            ? state.activeSiteKey
            : null);
    return stillActive ?? _pickDefaultSiteKey(sites, preferredDefault);
  }

  void _warmJvmIfNeeded() {
    if (!state.sites.any((s) => s.isDexSpider)) return;
    if (!JvmBridge.installed()) return;
    Future.microtask(() async {
      try {
        await JvmBridge.ensureStarted();
        if (!mounted) return;
        _refreshJvmStatusOnly();
        await _preloadSpiderSites();
      } catch (e) {
        JvmBridge.log('[warm] $e');
        if (mounted) _refreshJvmStatusOnly();
      }
    });
    _scheduleJvmPoll();
  }

  void _scheduleJvmPoll() {
    _jvmPollTimer?.cancel();
    var count = 0;
    _jvmPollTimer = Timer.periodic(const Duration(milliseconds: 2500), (t) {
      count++;
      _refreshJvmStatusOnly();
      final js = state.jvmStatus;
      if (js.preloadTotal > 0 && !js.preloadRunning && !_preloadNotified) {
        _preloadNotified = true;
        if (js.preloadFailed == 0) {
          showToast('虫包站源已就绪：${js.preloadOk}/${js.preloadTotal} 个可用', 3200);
        } else {
          showToast(
            '虫包站源：${js.preloadOk}/${js.preloadTotal} 个可用，${js.preloadFailed} 个加载失败（管理里可重启服务）',
            5000,
          );
        }
      }
      if ((!js.preloadRunning && (js.running || !js.installed)) || count >= 12) {
        t.cancel();
      }
    });
  }

  Future<void> _preloadSpiderSites() async {
    if (!JvmBridge.installed()) return;
    final activeKey = state.activeSiteKey;
    final list = state.sites
        .where((s) => s.isDexSpider && s.searchable != 0)
        .toList()
      ..sort((a, b) =>
          (a.key == activeKey ? 0 : 1) - (b.key == activeKey ? 0 : 1));
    if (list.isEmpty) return;
    final fp =
        '${list.map((s) => '${s.key}:${s.effectiveJar(state.spiderJar)}').join('|')}#${state.spiderJar}';
    if (_preloadRunning || _preloadFingerprint == fp) return;

    _preloadTotal = list.length;
    _preloadDone = 0;
    _preloadOk = 0;
    _preloadFailed = 0;
    _preloadRunning = true;
    _preloadFingerprint = fp;
    _refreshJvmStatusOnly();

    final queue = List<SiteInfo>.from(list);
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        if (!mounted) return;
        final s = queue.removeAt(0);
        try {
          final ok = await SpiderEngine.ensureLoaded(
            s,
            s.effectiveJar(state.spiderJar),
            timeoutMs: 240000,
          );
          if (!mounted) return;
          if (ok) {
            _preloadOk++;
          } else {
            _preloadFailed++;
          }
        } catch (e) {
          _preloadFailed++;
          JvmBridge.log('[preload] ${s.key} 失败: $e');
        }
        _preloadDone++;
        if (mounted) _refreshJvmStatusOnly();
      }
    }

    await Future.wait([worker(), worker()]);
    _preloadRunning = false;
    if (mounted) _refreshJvmStatusOnly();
  }

  Future<void> _applyConfig(ConfigRecord row) async {
    final oldSpider = state.spiderJar;
    final cached = _loadConfigCache(row.id);
    final hasCached = cached != null && cached.sites.isNotEmpty;
    state = state.copyWith(
      currentConfigId: row.id,
      currentConfigUrl: row.url,
      defaultSiteKey: row.defaultSite,
      configLoading: !hasCached,
      clearConfigLoadError: true,
      configs: TvboxDb.listConfigs(),
      sites: hasCached ? state.sites : const [],
      spiderJar: hasCached ? state.spiderJar : '',
      activeSiteKey: hasCached ? state.activeSiteKey : '',
      categories: hasCached ? state.categories : const [],
      videos: hasCached ? state.videos : const [],
    );
    if (oldSpider.isNotEmpty) {
      await JvmBridge.resetAll().catchError((_) => false);
    }
    if (!mounted || state.currentConfigId != row.id) return;
    if (hasCached) {
      final pickedKey = _pickDefaultSiteKey(cached.sites, row.defaultSite);
      state = state.copyWith(
        sites: cached.sites,
        spiderJar: cached.spider,
        activeSiteKey: pickedKey,
        configLoading: false,
        jvmStatus: _buildJvmStatus(),
      );
      _warmJvmIfNeeded();
      unawaited(loadHome());
      unawaited(pingSites());
    }

    Future<void> fetchRemote() async {
      try {
        final parsed = await ConfigParser.load(row.url);
        if (state.currentConfigId != row.id) return;
        if (parsed.sites.isNotEmpty) {
          final oldFp = state.sites.map((s) => s.fingerprint).join('|');
          final newFp = parsed.sites.map((s) => s.fingerprint).join('|');
          final changed = oldFp != newFp;
          if (changed) {
            _allSearchCache.removeWhere((k, _) => k.startsWith('${row.id}|'));
            _knownSourcesByTitle
                .removeWhere((k, _) => k.startsWith('${row.id}|'));
            _sitePingCache.clear();
            _siteSearchStats.clear();
          }

          final nextKey = _resolveNextSiteKey(parsed.sites, row.defaultSite);
          _saveConfigCache(row.id, parsed);

          final oldCount = state.sites.length;
          state = state.copyWith(
            sites: parsed.sites,
            spiderJar: parsed.spider,
            activeSiteKey: nextKey,
            clearConfigLoadError: true,
            jvmStatus: _buildJvmStatus(),
          );
          _warmJvmIfNeeded();

          if (changed && oldCount > 0) {
            if (parsed.sites.length != oldCount) {
              showToast('✨ 配置源已同步最新（共 ${parsed.sites.length} 站）', 2500);
            }
          }
          if (cached == null || cached.sites.isEmpty) {
            unawaited(loadHome());
            unawaited(pingSites());
          }
        }
      } catch (e) {
        if (state.currentConfigId != row.id) return;
        state = state.copyWith(configLoadError: e.toString());
        if (state.sites.isEmpty) {
          state = state.copyWith(
            statusMessage: '配置源加载失败: $e',
          );
        }
      } finally {
        if (state.currentConfigId == row.id) {
          state = state.copyWith(configLoading: false);
          TvboxDb.touchConfig(row.id);
          state = state.copyWith(configs: TvboxDb.listConfigs());
        }
      }
    }

    if (cached == null || cached.sites.isEmpty) {
      state = state.copyWith(statusMessage: '正在拉取「${row.displayName}」的站点数据，请稍候…');
      await fetchRemote();
    } else {
      unawaited(fetchRemote());
    }

    if (!mounted || state.currentConfigId != row.id) return;
    if (state.sites.isNotEmpty) {
      CategoryScanner.invalidateCatCache(row.id, state.sites);
      await CategoryScanner.seedFromBaseline(row.id, state.sites);
      unawaited(CategoryScanner.scanConfigCategories(
        configId: row.id,
        sites: state.sites,
        activeSiteKey: state.activeSiteKey,
        currentConfigId: () => state.currentConfigId,
        mode: 'missing',
        initialDelay: const Duration(seconds: 3),
      ));
    }
  }

  Future<void> addConfig(String url, String customName) async {
    final trimmedUrl = url.trim();
    if (trimmedUrl.isEmpty) return;
    state = state.copyWith(statusMessage: '正在添加配置源...', videos: const []);
    try {
      final parsed = await ConfigParser.load(trimmedUrl);
      var name = customName.trim();
      if (name.isEmpty) {
        final uri = Uri.tryParse(trimmedUrl);
        name = (uri != null && uri.host.isNotEmpty)
            ? uri.host
            : trimmedUrl.substring(0, trimmedUrl.length.clamp(0, 30));
      }
      final row = TvboxDb.addConfig(trimmedUrl, name);
      _saveConfigCache(row.id, parsed);
      await _applyConfig(row);
      showToast('已添加配置源「${row.displayName}」（${parsed.sites.length} 站）', 2500);
    } catch (e) {
      state = state.copyWith(statusMessage: '添加失败: $e');
      showToast('添加失败: $e', 4000);
    }
  }

  Future<void> activateConfig(int id) async {
    final row = TvboxDb.getConfig(id);
    if (row == null) return;
    state = state.copyWith(statusMessage: '正在切换配置源...', videos: const []);
    await _applyConfig(row);
  }

  Future<({bool hasChanged, int diffCount, int siteCount, String? error})>
      syncConfig(int id) async {
    final row = TvboxDb.getConfig(id);
    if (row == null) {
      return (hasChanged: false, diffCount: 0, siteCount: 0, error: '配置不存在');
    }
    try {
      final cached = _loadConfigCache(row.id);
      final oldSites = (state.currentConfigId == id && state.sites.isNotEmpty)
          ? state.sites
          : (cached?.sites ?? const <SiteInfo>[]);
      final oldFp = oldSites.map((s) => s.fingerprint).join('|');
      final parsed = await ConfigParser.load(row.url);
      if (parsed.sites.isEmpty) {
        return (
          hasChanged: false,
          diffCount: 0,
          siteCount: 0,
          error: '远程配置未解析到任何有效站点',
        );
      }
      final newFp = parsed.sites.map((s) => s.fingerprint).join('|');
      final hasChanged = oldFp != newFp;
      final diffCount = parsed.sites.length - oldSites.length;

      _saveConfigCache(row.id, parsed);
      TvboxDb.touchConfig(row.id);

      final isCurrent = state.currentConfigId == id;
      if (isCurrent && hasChanged) {
        final nextKey = _resolveNextSiteKey(parsed.sites, row.defaultSite);
        state = state.copyWith(
          sites: parsed.sites,
          spiderJar: parsed.spider,
          activeSiteKey: nextKey,
          clearConfigLoadError: true,
          configs: TvboxDb.listConfigs(),
          jvmStatus: _buildJvmStatus(),
        );
        CategoryScanner.invalidateCatCache(row.id, state.sites);
        await CategoryScanner.seedFromBaseline(row.id, state.sites);
        unawaited(CategoryScanner.scanConfigCategories(
          configId: row.id,
          sites: state.sites,
          activeSiteKey: state.activeSiteKey,
          currentConfigId: () => state.currentConfigId,
          mode: 'missing',
          initialDelay: const Duration(seconds: 3),
        ));
        _warmJvmIfNeeded();
      } else {
        state = state.copyWith(configs: TvboxDb.listConfigs());
      }
      return (
        hasChanged: hasChanged,
        diffCount: diffCount,
        siteCount: parsed.sites.length,
        error: null,
      );
    } catch (e) {
      return (
        hasChanged: false,
        diffCount: 0,
        siteCount: 0,
        error: e.toString().replaceFirst('Exception: ', ''),
      );
    }
  }

  void renameConfig(int id, String newName) {
    final clean = newName.trim();
    if (clean.isEmpty) return;
    TvboxDb.renameConfig(id, clean);
    state = state.copyWith(configs: TvboxDb.listConfigs());
    showToast('已重命名', 2000);
  }

  Future<void> deleteConfig(int id) async {
    final wasCurrent = state.currentConfigId == id;
    _removeConfigCache(id);
    TvboxDb.removeConfig(id);
    final rest = TvboxDb.listConfigs();
    state = state.copyWith(configs: rest);
    if (!wasCurrent) return;

    if (rest.isNotEmpty) {
      await _applyConfig(rest.first);
    } else if (state.doubanHotEnabled) {
      state = state.copyWith(
        clearCurrentConfigId: true,
        currentConfigUrl: '',
        sites: const [],
        activeSiteKey: kBuiltinDoubanSiteKey,
        defaultSiteKey: '',
        categories: const [],
        videos: const [],
        footerText: '',
      );
      await loadHome();
    } else {
      state = state.copyWith(
        clearCurrentConfigId: true,
        currentConfigUrl: '',
        sites: const [],
        activeSiteKey: '',
        defaultSiteKey: '',
        categories: const [],
        videos: const [],
        footerText: '',
        statusMessage: '配置源已全部删除。点击顶部「＋ 添加」重新添加。',
      );
    }
  }

  void resetAll() {
    TvboxDb.backup('before-reset');
    TvboxDb.clearConfigs();
    TvboxDb.clearHistory();
    TvboxDb.clearFavorites();
    _clearAllConfigCache();
    _douban.clearCache();
    _allSearchCache.clear();
    _sourceCache.clear();
    _knownSourcesByTitle.clear();
    _sitePingCache.clear();
    _siteSearchStats.clear();
    SpiderJarResolver.clearMemoryCache();
    unawaited(JvmBridge.resetAll());
    _prefs.setString('tvbox_douban_hot', '1');
    state = state.copyWith(
      configs: const [],
      clearCurrentConfigId: true,
      currentConfigUrl: '',
      sites: const [],
      spiderJar: '',
      activeSiteKey: kBuiltinDoubanSiteKey,
      defaultSiteKey: '',
      sitePings: const {},
      spiderFilters: const {},
      spiderFilterSel: const {},
      doubanHotEnabled: true,
      categories: const [],
      activeCategoryId: '',
      videos: const [],
      footerText: '',
      clearCurrentDetail: true,
      jvmStatus: _buildJvmStatus(),
    );
    unawaited(loadHome());
  }

  /* ==================== 站点选择与测速 ==================== */

  Future<void> switchSite(String siteKey) async {
    if (isBuiltinDoubanSite(siteKey)) {
      if (!state.doubanHotEnabled) return;
      state = state.copyWith(
        activeSiteKey: kBuiltinDoubanSiteKey,
        spiderFilters: const {},
        spiderFilterSel: const {},
        statusMessage: '正在加载豆瓣热播...',
        videos: const [],
      );
      await loadHome();
      return;
    }
    final found = state.sites.where((s) => s.key == siteKey).firstOrNull;
    if (found == null) return;
    state = state.copyWith(
      activeSiteKey: found.key,
      spiderFilters: const {},
      spiderFilterSel: const {},
      statusMessage: '正在切换站点...',
      videos: const [],
    );
    await loadHome();
  }

  Future<void> setDoubanHotEnabled(bool enabled) async {
    await _prefs.setString('tvbox_douban_hot', enabled ? '1' : '0');
    state = state.copyWith(doubanHotEnabled: enabled);
    if (!enabled) {
      if (isBuiltinDoubanSite(state.activeSiteKey)) {
        final fallback = resolveDefaultSiteKey(
          state.sites,
          isBuiltinDoubanSite(state.defaultSiteKey) ? '' : state.defaultSiteKey,
          doubanHotEnabled: false,
        );
        if (fallback.isNotEmpty) {
          await switchSite(fallback);
        } else {
          ++_homeSeq;
          ++_catSeq;
          state = state.copyWith(
            activeSiteKey: '',
            categories: const [],
            activeCategoryId: '',
            videos: const [],
            footerText: '',
            listLoading: false,
            statusMessage: '还没有可用的配置源。点击顶部「＋ 添加」输入 TVBox / FongMi 配置地址。',
          );
        }
      }
      showToast('已关闭「豆瓣热播」入口', 2000);
      return;
    }

    if (state.activeSiteKey.isEmpty) {
      await switchSite(kBuiltinDoubanSiteKey);
    }
    showToast('已开启「豆瓣热播」入口', 2000);
  }

  void toggleDefaultSite() {
    final cfgId = state.currentConfigId;
    if (cfgId == null) {
      showToast('尚未加载配置源', 2500);
      return;
    }
    if (state.defaultSiteKey.isNotEmpty &&
        state.defaultSiteKey == state.activeSiteKey) {
      TvboxDb.setDefaultSite(cfgId, '');
      state = state.copyWith(
        defaultSiteKey: '',
        configs: TvboxDb.listConfigs(),
      );
      showToast('已取消默认站点', 2000);
      return;
    }
    if (state.activeSiteKey.isEmpty) return;
    TvboxDb.setDefaultSite(cfgId, state.activeSiteKey);
    state = state.copyWith(
      defaultSiteKey: state.activeSiteKey,
      configs: TvboxDb.listConfigs(),
    );
    showToast('已设为默认站点，下次启动自动使用', 2500);
  }

  Future<void> pingSites({bool force = false}) async {
    final sites = List<SiteInfo>.from(state.sites);
    if (sites.isEmpty) return;
    final now = DateTime.now();
    final out = Map<String, SitePing>.from(state.sitePings);
    final todo = <SiteInfo>[];

    for (final s in sites) {
      if (s.type == 3) {
        if (!s.isDexSpider) {
          out[s.key] = const SitePing(ms: 0, ok: false, unsupported: true);
        } else {
          final js = JvmBridge.status();
          out[s.key] = SitePing(
            ms: out[s.key]?.ms ?? 0,
            ok: js.installed && js.enabled,
            dex: true,
          );
        }
        continue;
      }
      final hit = _sitePingCache[s.key];
      if (!force &&
          hit != null &&
          now.difference(hit.ts) < const Duration(minutes: 3)) {
        out[s.key] = SitePing(ms: hit.ms, ok: hit.ok);
        continue;
      }
      todo.add(s);
    }

    state = state.copyWith(sitePings: out);
    if (todo.isEmpty) return;

    final cfgAtStart = state.currentConfigId;
    var cursor = 0;
    Future<void> worker() async {
      while (cursor < todo.length) {
        if (!mounted || state.currentConfigId != cfgAtStart) return;
        final s = todo[cursor++];
        final t0 = DateTime.now();
        var ok = false;
        try {
          final r = await CmsEngine.getHome(s)
              .timeout(const Duration(seconds: 6));
          ok = r.list.isNotEmpty;
        } catch (_) {
          ok = false;
        }
        if (!mounted || state.currentConfigId != cfgAtStart) return;
        final ms = DateTime.now().difference(t0).inMilliseconds;
        _sitePingCache[s.key] = (ms: ms, ok: ok, dex: false, ts: DateTime.now());
        out[s.key] = SitePing(ms: ms, ok: ok);
        state = state.copyWith(sitePings: Map<String, SitePing>.from(out));
      }
    }

    await Future.wait(
      List.generate(todo.length.clamp(1, 5), (_) => worker()),
    );
  }

  Future<void> measureSpiderLatencies() async {
    if (_spiderPingRunning) return;
    final js = JvmBridge.status();
    if (!js.installed || !js.enabled) return;
    final pending = state.sites.where((s) {
      if (!s.isDexSpider) return false;
      final p = state.sitePings[s.key];
      return p == null || p.ms == 0;
    }).toList();
    if (pending.isEmpty) return;

    _spiderPingRunning = true;
    final cfgAtStart = state.currentConfigId;
    try {
      for (final s in pending) {
        if (!mounted || state.currentConfigId != cfgAtStart) break;
        final t0 = DateTime.now();
        var ok = false;
        try {
          await SpiderEngine.home(s, s.effectiveJar(state.spiderJar))
              .timeout(const Duration(seconds: 30));
          ok = true;
        } catch (_) {
          ok = false;
        }
        if (!mounted || state.currentConfigId != cfgAtStart) break;
        final ms = DateTime.now().difference(t0).inMilliseconds;
        _sitePingCache[s.key] = (ms: ms, ok: ok, dex: true, ts: DateTime.now());
        final next = Map<String, SitePing>.from(state.sitePings);
        next[s.key] = SitePing(ms: ms, ok: ok, dex: true);
        state = state.copyWith(sitePings: next);
      }
    } finally {
      _spiderPingRunning = false;
    }
  }

  /* ==================== 首页 / 分类 / 翻页 ==================== */

  Future<void> reloadHome() async {
    state = state.copyWith(refreshingHome: true);
    try {
      if (state.isDoubanActive) {
        if (state.listMode == ListMode.category &&
            state.activeCategoryId.isNotEmpty) {
          await loadCategory(state.activeCategoryId, forceRefresh: true);
          showToast('豆瓣榜单已刷新', 1500);
        } else {
          await loadHome(forceRefresh: true);
          showToast('豆瓣榜单已刷新', 1500);
        }
        return;
      }
      if (state.listMode == ListMode.search && _lastSearchKeyword.isNotEmpty) {
        await refreshSearch(_lastSearchKeyword);
        showToast('全站搜索结果已刷新', 1500);
        return;
      }
      if (state.listMode == ListMode.category &&
          state.activeCategoryId.isNotEmpty) {
        await loadCategory(state.activeCategoryId);
        showToast('当前分类已刷新', 1500);
      } else {
        await loadHome();
        showToast('源内容已刷新', 1500);
      }
    } catch (e) {
      showToast('刷新失败：$e', 3000);
    } finally {
      Future.delayed(const Duration(milliseconds: 600), () {
        if (mounted) state = state.copyWith(refreshingHome: false);
      });
    }
  }

  Future<void> loadHome({bool forceRefresh = false}) async {
    ++_searchSeq;
    final myHomeSeq = ++_homeSeq;
    if (state.isDoubanActive) {
      _catScanWatcher?.cancel();
      final classes = [
        for (final c in kDoubanCategories)
          CategoryItem(typeId: c.id, typeName: c.name),
      ];
      _homeSiteKey = kBuiltinDoubanSiteKey;
      state = state.copyWith(
        categories: classes,
        spiderFilters: const {},
        spiderFilterSel: const {},
        listMode: ListMode.category,
      );
      await loadCategory(classes.first.typeId, forceRefresh: forceRefresh);
      return;
    }
    final site = state.activeSite;
    if (site == null) {
      state = state.copyWith(
        categories: const [],
        videos: const [],
        statusMessage: '尚未加载站点',
      );
      return;
    }

    final siteAtStart = site.key;
    final catSeqAtStart = _catSeq;
    state = state.copyWith(
      listMode: ListMode.category,
      listLoading: true,
      videos: const [],
      statusMessage: '正在获取视频列表...',
      footerText: '',
    );

    try {
      final home = site.isDexSpider
          ? await SpiderEngine.home(site, site.effectiveJar(state.spiderJar))
          : await CmsEngine.getHome(site);
      if (!mounted ||
          myHomeSeq != _homeSeq ||
          catSeqAtStart != _catSeq ||
          siteAtStart != state.activeSiteKey ||
          state.listMode != ListMode.category) {
        return;
      }

      _homeSiteKey = siteAtStart;
      final classesRaw = home.classes
          .where((c) => !CategoryFilterService.isBlockedCategoryName(c.typeName, site))
          .toList();
      var classesAll = classesRaw;

      if (!site.isDexSpider) {
        final cache = CategoryScanner.getSiteEmptyCache(
            state.currentConfigId, site.key);
        if (cache.fresh && cache.empty.isNotEmpty) {
          classesAll = classesRaw
              .where((x) => !cache.empty.contains(x.typeId))
              .toList();
        } else {
          _startCatScanWatcher(site.key, classesRaw);
        }
      }

      state = state.copyWith(
        categories: classesAll,
        spiderFilters: home.filters,
        listLoading: false,
      );

      if (classesAll.isNotEmpty) {
        await loadCategory(classesAll.first.typeId);
        return;
      }

      state = state.copyWith(
        page: 1,
        pagecount: home.pagecount,
        totalCount: home.total,
        videos: home.list,
        clearStatusMessage: home.list.isNotEmpty,
        statusMessage: home.list.isEmpty ? '暂无相关影片' : null,
        footerText: _formatFooter(ListMode.home, '', 1, home.pagecount, home.total),
      );
    } catch (e) {
      if (!mounted ||
          myHomeSeq != _homeSeq ||
          catSeqAtStart != _catSeq ||
          siteAtStart != state.activeSiteKey) {
        return;
      }
      state = state.copyWith(
        listLoading: false,
        statusMessage: '加载视频失败: $e',
      );
    }
  }

  void _startCatScanWatcher(String siteKey, List<CategoryItem> classes) {
    _catScanWatcher?.cancel();
    var tries = 0;
    _catScanWatcher = Timer.periodic(const Duration(seconds: 3), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      tries++;
      if (state.activeSiteKey != siteKey || tries > 40) {
        t.cancel();
        return;
      }
      final c = CategoryScanner.getSiteEmptyCache(state.currentConfigId, siteKey);
      if (c.fresh && c.empty.isNotEmpty) {
        t.cancel();
        final alive =
            classes.where((x) => !c.empty.contains(x.typeId)).toList();
        if (alive.isNotEmpty && alive.length != classes.length) {
          state = state.copyWith(categories: alive);
          final kept = alive.any((x) => x.typeId == state.activeCategoryId);
          if (!kept && state.listMode == ListMode.category) {
            unawaited(loadCategory(alive.first.typeId));
          }
        }
      }
    });
  }

  static const int _maxCategoryPages = 50;

  static String _categoryItemKey(String siteKey, VideoItem v) {
    final sk =
        (v.siteKey != null && v.siteKey!.isNotEmpty) ? v.siteKey! : siteKey;
    final id = v.vodId.trim();
    if (id.isNotEmpty) return '$sk|$id';
    return '$sk|name:${v.vodName.trim()}';
  }

  static int _effectiveCategoryPageCount(
    CategoryResult data, {
    required int currentPage,
    required int shownCount,
    int fallbackPagecount = 1,
  }) {
    var pc = data.pagecount > 0 ? data.pagecount : fallbackPagecount;
    // 部分 CMS/爬虫站未返回 pagecount（默认 1）但声明了 total > 已展示条数：允许尝试下一页；
    // 若站源实际忽略 pg，下一页去重后无新增会在 loadMore() 立即收口。
    if (pc <= currentPage &&
        data.total > shownCount &&
        data.total < 10000000) {
      pc = currentPage + 1;
    }
    return pc.clamp(currentPage, _maxCategoryPages);
  }

  Future<CategoryResult> _fetchCategoryPage(
    SiteInfo site,
    String tid,
    int page,
  ) async {
    final custom = categoryFetcher;
    if (custom != null) return custom(site, tid, page);
    final extend = state.spiderFilterSel[tid];
    return site.isDexSpider
        ? await SpiderEngine.category(
            site, tid, page, extend, site.effectiveJar(state.spiderJar))
        : await CmsEngine.getCategory(site, tid, page);
  }

  Future<void> loadCategory(String tid, {bool forceRefresh = false}) async {
    if (tid.isEmpty) {
      await loadHome(forceRefresh: forceRefresh);
      return;
    }
    if (state.isDoubanActive) {
      await _loadDoubanCategory(tid, forceRefresh: forceRefresh);
      return;
    }
    final site = state.activeSite;
    if (site == null) return;
    final siteAtStart = site.key;
    ++_searchSeq;
    final myCatSeq = ++_catSeq;

    state = state.copyWith(
      listMode: ListMode.category,
      activeCategoryId: tid,
      listLoading: true,
      page: 1,
      pagecount: 1,
      totalCount: 0,
      videos: const [],
      statusMessage: '加载分类中...',
      footerText: '',
    );

    try {
      final data = await _fetchCategoryPage(site, tid, 1);
      if (!mounted ||
          myCatSeq != _catSeq ||
          siteAtStart != state.activeSiteKey ||
          state.activeCategoryId != tid ||
          state.listMode != ListMode.category) {
        return;
      }
      final favKeys = _favoriteKeySet();
      for (final v in data.list) {
        v.faved = favKeys.contains('${site.key}|${v.vodId}');
      }
      final pc = data.list.isEmpty
          ? 1
          : _effectiveCategoryPageCount(
              data,
              currentPage: 1,
              shownCount: data.list.length,
            );
      state = state.copyWith(
        listLoading: false,
        page: 1,
        pagecount: pc,
        totalCount: data.total,
        videos: data.list,
        clearStatusMessage: data.list.isNotEmpty,
        statusMessage: data.list.isEmpty ? '暂无相关影片' : null,
        footerText:
            _formatFooter(ListMode.category, tid, 1, pc, data.total),
      );
    } catch (e) {
      if (!mounted ||
          myCatSeq != _catSeq ||
          siteAtStart != state.activeSiteKey ||
          state.activeCategoryId != tid ||
          state.listMode != ListMode.category) {
        return;
      }
      state = state.copyWith(
        listLoading: false,
        statusMessage: '加载分类失败: $e',
      );
    }
  }

  Future<void> _loadDoubanCategory(String tid, {bool forceRefresh = false}) async {
    final myCatSeq = ++_catSeq;
    _doubanNextStart = 0;
    _doubanHasMore = false;
    state = state.copyWith(
      listMode: ListMode.category,
      activeCategoryId: tid,
      listLoading: true,
      page: 1,
      pagecount: 1,
      totalCount: 0,
      videos: const [],
      statusMessage: '正在加载豆瓣热播...',
      footerText: '',
    );

    try {
      final page = await _douban.fetchPage(
        tid,
        start: 0,
        count: DoubanRepository.defaultPageSize,
        forceRefresh: forceRefresh,
      );
      if (!mounted ||
          myCatSeq != _catSeq ||
          !state.isDoubanActive ||
          state.activeCategoryId != tid ||
          state.listMode != ListMode.category) {
        return;
      }
      final list = [for (final item in page.items) item.toVodItem()];
      _doubanNextStart = page.nextStart;
      _doubanHasMore = page.hasMore;
      state = state.copyWith(
        listLoading: false,
        page: 1,
        pagecount: page.hasMore ? 2 : 1,
        totalCount: page.total,
        videos: list,
        clearStatusMessage: list.isNotEmpty,
        statusMessage: list.isEmpty ? '暂无相关影片' : null,
        footerText: _formatDoubanFooter(
          list.length,
          page.total,
          page.hasMore,
          fromFallbackCache: page.fromFallbackCache,
        ),
      );
      if (page.fromFallbackCache) {
        showToast('豆瓣暂不可用，已展示上次缓存片单', 3000);
      }
    } catch (e) {
      if (!mounted ||
          myCatSeq != _catSeq ||
          !state.isDoubanActive ||
          state.activeCategoryId != tid ||
          state.listMode != ListMode.category) {
        return;
      }
      state = state.copyWith(
        listLoading: false,
        statusMessage: '豆瓣数据加载失败: $e',
      );
    }
  }

  Future<void> _loadMoreDouban() async {
    if (!_doubanHasMore) return;
    final tid = state.activeCategoryId;
    final myCatSeq = _catSeq;
    final next = state.page + 1;
    state = state.copyWith(
      listLoading: true,
      footerText: '正在加载更多豆瓣条目...',
    );

    try {
      final page = await _douban.fetchPage(
        tid,
        start: _doubanNextStart,
        count: DoubanRepository.defaultPageSize,
      );
      if (!mounted ||
          myCatSeq != _catSeq ||
          !state.isDoubanActive ||
          state.activeCategoryId != tid ||
          state.listMode != ListMode.category) {
        return;
      }
      final seen = <String>{for (final v in state.videos) v.vodId};
      final fresh = <VideoItem>[
        for (final item in page.items)
          if (seen.add(item.id)) item.toVodItem(),
      ];
      final combined = [...state.videos, ...fresh];
      _doubanNextStart = page.nextStart;
      _doubanHasMore = page.hasMore && fresh.isNotEmpty;
      final pc = _doubanHasMore ? next + 1 : next;
      state = state.copyWith(
        listLoading: false,
        page: next,
        pagecount: pc,
        totalCount: page.total,
        videos: combined,
        footerText: _formatDoubanFooter(
          combined.length,
          page.total,
          _doubanHasMore,
          fromFallbackCache: page.fromFallbackCache,
        ),
      );
      if (page.fromFallbackCache) {
        showToast('豆瓣暂不可用，已展示上次缓存片单', 3000);
      }
    } catch (e) {
      if (!mounted ||
          myCatSeq != _catSeq ||
          !state.isDoubanActive ||
          state.activeCategoryId != tid ||
          state.listMode != ListMode.category) {
        return;
      }
      state = state.copyWith(
        listLoading: false,
        footerText: '加载失败: $e',
      );
    }
  }

  String _formatDoubanFooter(
    int loaded,
    int total,
    bool hasMore, {
    bool fromFallbackCache = false,
  }) {
    if (loaded == 0) return '';
    final suffix = fromFallbackCache ? '（离线缓存）' : '';
    if (!hasMore || total <= loaded) {
      return '豆瓣热播 · 共 $loaded 部$suffix';
    }
    return '豆瓣热播 · 已加载 $loaded / $total 部$suffix';
  }

  Future<void> loadMore() async {
    if (state.listLoading || state.listMode != ListMode.category) return;
    if (state.page >= state.pagecount) return;
    if (state.isDoubanActive) {
      await _loadMoreDouban();
      return;
    }
    final site = state.activeSite;
    if (site == null) return;

    final next = state.page + 1;
    final tid = state.activeCategoryId;
    final siteAtStart = site.key;
    final myCatSeq = _catSeq;

    state = state.copyWith(
      listLoading: true,
      footerText: '正在加载第 $next / ${state.pagecount} 页...',
    );

    try {
      final data = await _fetchCategoryPage(site, tid, next);
      if (!mounted ||
          myCatSeq != _catSeq ||
          siteAtStart != state.activeSiteKey ||
          state.activeCategoryId != tid ||
          state.listMode != ListMode.category) {
        return;
      }
      final seen = <String>{
        for (final v in state.videos) _categoryItemKey(site.key, v),
      };
      final fresh = <VideoItem>[
        for (final v in data.list)
          if (seen.add(_categoryItemKey(site.key, v))) v,
      ];
      if (fresh.isEmpty) {
        // 空页或整页重复（站源忽略 pg 假分页）时立即收口，防止滚动监听重复空转。
        state = state.copyWith(
          listLoading: false,
          pagecount: state.page,
          footerText: _formatFooter(
            ListMode.category,
            tid,
            state.page,
            state.page,
            state.totalCount,
          ),
        );
        return;
      }
      final favKeys = _favoriteKeySet();
      for (final v in fresh) {
        v.faved = favKeys.contains('${site.key}|${v.vodId}');
      }
      final combined = [...state.videos, ...fresh];
      final pc = _effectiveCategoryPageCount(
        data,
        currentPage: next,
        shownCount: combined.length,
        fallbackPagecount: state.pagecount,
      );
      state = state.copyWith(
        listLoading: false,
        page: next,
        pagecount: pc,
        videos: combined,
        footerText:
            _formatFooter(ListMode.category, tid, next, pc, state.totalCount),
      );
    } catch (e) {
      if (!mounted ||
          myCatSeq != _catSeq ||
          siteAtStart != state.activeSiteKey ||
          state.activeCategoryId != tid ||
          state.listMode != ListMode.category) {
        return;
      }
      state = state.copyWith(
        listLoading: false,
        footerText: '加载失败: $e',
      );
    }
  }

  void setSpiderFilter(String tid, String key, String val) {
    final nextMap = Map<String, Map<String, String>>.from(
      state.spiderFilterSel.map((k, v) => MapEntry(k, Map<String, String>.from(v))),
    );
    final sel = nextMap[tid] ?? <String, String>{};
    if (val.isEmpty) {
      sel.remove(key);
    } else {
      sel[key] = val;
    }
    nextMap[tid] = sel;
    state = state.copyWith(spiderFilterSel: nextMap);
    unawaited(loadCategory(tid));
  }

  String _formatFooter(
    ListMode mode,
    String tid,
    int page,
    int pagecount,
    int total,
  ) {
    if (mode == ListMode.search) return '搜索结果 $total 部';
    final label = tid.isNotEmpty ? '分类' : '最新更新';
    final totalText =
        (total > 0 && total < 10000000) ? ' · 共 $total 部' : '';
    return '$label · 第 $page / $pagecount 页$totalText';
  }

  /* ==================== 搜索（全站 / 本站） ==================== */

  void saveSearchScope(String scope) {
    _prefs.setString('tvbox_scope', scope);
    state = state.copyWith(searchScope: scope);
  }

  static String normName(String s) {
    return s
        .replaceAll(RegExp(r'[\u200B-\u200D\uFEFF]'), '')
        .replaceAll(RegExp(r'[\u0000-\u001F\u007F-\u009F]'), '')
        .replaceAll(
            RegExp(r'''[\s·・,，.。:：!！?？'"“”()（）\[\]【】\-_]'''), '')
        .toLowerCase();
  }

  Future<void> doSearch(String rawKeyword) =>
      _runSearch(rawKeyword, forceRefresh: false);

  Future<void> refreshSearch(String rawKeyword) =>
      _runSearch(rawKeyword, forceRefresh: true);

  Future<void> _runSearch(
    String rawKeyword, {
    required bool forceRefresh,
  }) async {
    final wd = rawKeyword.trim();
    if (wd.isEmpty) return;
    _lastSearchKeyword = wd;
    if (state.isDoubanActive && state.sites.isEmpty) {
      showToast('请先在顶部「＋ 添加」配置源后再搜索播放', 3200);
      return;
    }
    ++_catSeq;
    ++_homeSeq;
    final mySeq = ++_searchSeq;

    if (state.searchScope == 'all' || state.isDoubanActive) {
      await _searchAllSites(wd, mySeq, forceRefresh: forceRefresh);
      return;
    }

    final site = state.activeSite;
    if (site == null) {
      showToast('未选择站点或未加载配置', 2500);
      return;
    }

    state = state.copyWith(
      listMode: ListMode.search,
      activeCategoryId: '',
      listLoading: true,
      videos: const [],
      statusMessage: '正在搜索 "$wd" ...',
      footerText: '',
    );

    try {
      final list = site.isDexSpider
          ? await SpiderEngine.search(
              site, wd, 1, site.effectiveJar(state.spiderJar))
          : await CmsEngine.search(site, wd, 1);
      if (!mounted || mySeq != _searchSeq) return;
      final favKeys = _favoriteKeySet();
      for (final v in list) {
        v.faved = favKeys.contains('${site.key}|${v.vodId}');
      }
      state = state.copyWith(
        listLoading: false,
        totalCount: list.length,
        videos: list,
        clearStatusMessage: list.isNotEmpty,
        statusMessage: list.isEmpty ? '暂无相关影片' : null,
        footerText: '搜索结果 ${list.length} 部',
      );
    } catch (e) {
      if (!mounted || mySeq != _searchSeq) return;
      state = state.copyWith(
        listLoading: false,
        statusMessage: '搜索失败: $e',
      );
    }
  }

  /// 按最近搜索健康度与测速延迟排序待搜站点：快站最先跑，连续超时的排末尾。
  List<SiteInfo> _prioritizeSitesForSearch(List<SiteInfo> sites) {
    if (sites.length <= 1) return sites;
    final indexed = sites.asMap().entries.toList();
    ({int tier, int ms}) scoreOf(SiteInfo s) {
      final stat = _siteSearchStats[s.key];
      if (stat != null) {
        if (stat.fails >= 2) return (tier: 3, ms: stat.avgMs);
        if (stat.fails == 1) return (tier: 2, ms: stat.avgMs);
        if (stat.avgMs > 0) return (tier: 0, ms: stat.avgMs);
      }
      final ping = state.sitePings[s.key];
      if (ping != null) {
        if (!ping.ok) return (tier: 3, ms: ping.ms > 0 ? ping.ms : 999999);
        if (ping.ms > 0) return (tier: 0, ms: ping.ms);
      }
      return (tier: 1, ms: 0);
    }

    indexed.sort((a, b) {
      final sa = scoreOf(a.value);
      final sb = scoreOf(b.value);
      final tierCmp = sa.tier.compareTo(sb.tier);
      if (tierCmp != 0) return tierCmp;
      final msCmp = sa.ms.compareTo(sb.ms);
      if (msCmp != 0) return msCmp;
      return a.key.compareTo(b.key);
    });
    return indexed.map((e) => e.value).toList(growable: false);
  }

  void _recordSiteSearchStat(
    String siteKey, {
    required int elapsedMs,
    required bool failed,
  }) {
    final prev = _siteSearchStats[siteKey];
    if (failed) {
      _siteSearchStats[siteKey] = (
        avgMs: prev?.avgMs ?? elapsedMs,
        fails: (prev?.fails ?? 0) + 1,
      );
      return;
    }
    final nextMs = prev == null || prev.avgMs <= 0
        ? elapsedMs
        : ((prev.avgMs * 2 + elapsedMs) ~/ 3);
    _siteSearchStats[siteKey] = (avgMs: nextMs, fails: 0);
  }

  /// 默认全站搜索执行器；测试可覆写此方法以验证调度/缓存与流式合并行为。
  Future<List<VideoItem>> searchSingleSiteForBatch(
    SiteInfo site,
    String wd,
  ) {
    if (site.isDexSpider) {
      return SpiderEngine.search(
        site,
        wd,
        1,
        site.effectiveJar(state.spiderJar),
        12000,
        1,
      ).timeout(const Duration(seconds: 12));
    }
    return CmsEngine.search(site, wd, 1, true)
        .timeout(const Duration(seconds: 6));
  }

  Future<void> _searchAllSites(
    String wd,
    int mySeq, {
    bool forceRefresh = false,
  }) async {
    _searchFlushTimer?.cancel();
    _searchFlushTimer = null;

    final rawCmsSites =
        state.sites.where((s) => !s.isDexSpider && s.searchable != 0).toList();
    final rawSpiderSites = JvmBridge.installed()
        ? state.sites.where((s) => s.isDexSpider && s.searchable != 0).toList()
        : const <SiteInfo>[];

    if (rawCmsSites.isEmpty && rawSpiderSites.isEmpty) {
      state = state.copyWith(
        listMode: ListMode.search,
        activeCategoryId: '',
        videos: const [],
        statusMessage: '没有可搜索的站点',
        footerText: '',
      );
      return;
    }

    final normWd = normName(wd);
    final cfgAtStart = state.currentConfigId ?? 0;
    final cacheKey = '$cfgAtStart|$normWd';
    if (!forceRefresh) {
      final hit = _allSearchCache[cacheKey];
      if (hit != null &&
          DateTime.now().difference(hit.at) < const Duration(minutes: 3)) {
        final favKeys = _favoriteKeySet();
        final cachedList = hit.list
            .map((v) => v.copyWith(
                faved: favKeys.contains('${v.siteKey ?? ''}|${v.vodId}')))
            .toList(growable: false);
        state = state.copyWith(
          listMode: ListMode.search,
          activeCategoryId: '',
          listLoading: false,
          totalCount: cachedList.length,
          videos: cachedList,
          clearStatusMessage: true,
          footerText: '${hit.footerText}（缓存）',
        );
        return;
      }
    }

    final cmsSites = _prioritizeSitesForSearch(rawCmsSites);
    final spiderSites = _prioritizeSitesForSearch(rawSpiderSites);
    final totalSites = cmsSites.length + spiderSites.length;

    state = state.copyWith(
      listMode: ListMode.search,
      activeCategoryId: '',
      listLoading: true,
      videos: const [],
      statusMessage: '正在全站搜索 "$wd"，首个站点命中即刻展示...',
      footerText: '',
    );

    final merged =
        <String, ({VideoItem item, int order, bool exact})>{};
    final favKeys = _favoriteKeySet();
    var nextOrder = 0;
    var okSites = 0;
    var failedSites = 0;
    var doneSites = 0;
    var firstPaintDone = false;
    var lastFlushAt = DateTime.fromMillisecondsSinceEpoch(0);

    List<VideoItem> buildSortedList() {
      final entries = merged.values.toList(growable: false);
      entries.sort((a, b) {
        final srcCmp = b.item.sources.compareTo(a.item.sources);
        if (srcCmp != 0) return srcCmp;
        if (a.exact != b.exact) return a.exact ? -1 : 1;
        return a.order.compareTo(b.order);
      });
      return entries.map((e) => e.item).toList(growable: false);
    }

    void flushStreamingState() {
      if (!mounted || mySeq != _searchSeq) return;
      lastFlushAt = DateTime.now();
      if (merged.isEmpty) {
        state = state.copyWith(
          statusMessage:
              '正在全站搜索 "$wd"，已扫描 $doneSites/$totalSites 站...',
        );
        return;
      }
      final currentList = buildSortedList();
      state = state.copyWith(
        listLoading: true,
        totalCount: currentList.length,
        videos: currentList,
        clearStatusMessage: true,
        footerText:
            '正在全站搜索 · 已扫 $doneSites/$totalSites 站，$okSites 个有结果 · 已发现 ${currentList.length} 部...',
      );
    }

    void onSiteFinished(
      SiteInfo site,
      List<VideoItem> items, {
      int? elapsedMs,
    }) {
      if (!mounted || mySeq != _searchSeq) return;
      doneSites++;
      if (items.isNotEmpty) {
        okSites++;
        final seenKeysThisSite = <String>{};
        for (final v in items) {
          final cleanedName = CmsEngine.cleanTitle(v.vodName);
          final key = normName(cleanedName);
          if (key.isEmpty || !seenKeysThisSite.add(key)) continue;
          final srcEntry = AggregatedSiteSource(
            siteKey: site.key,
            siteName: site.name,
            vodId: v.vodId,
            vodName: cleanedName,
            vodPic: v.vodPic,
            vodRemarks: v.vodRemarks,
            vodYear: v.vodYear,
            searchMs: elapsedMs,
          );
          final prev = merged[key];
          if (prev == null) {
            final faved = favKeys.contains('${site.key}|${v.vodId}');
            merged[key] = (
              item: v.copyWith(
                siteKey: site.key,
                siteName: site.name,
                vodName: cleanedName,
                faved: faved,
                sources: 1,
                matchedSources: [srcEntry],
              ),
              order: nextOrder++,
              exact: normWd.isNotEmpty && key == normWd,
            );
          } else {
            final existing = prev.item.matchedSources;
            if (existing.any((s) => s.siteKey == site.key)) continue;
            final updatedSources = sortAggregatedSources([...existing, srcEntry]);
            final betterPic =
                prev.item.vodPic.isEmpty && v.vodPic.isNotEmpty
                    ? v.vodPic
                    : prev.item.vodPic;
            final betterYear =
                prev.item.vodYear.isEmpty && v.vodYear.isNotEmpty
                    ? v.vodYear
                    : prev.item.vodYear;
            merged[key] = (
              item: prev.item.copyWith(
                vodPic: betterPic,
                vodYear: betterYear,
                sources: updatedSources.length,
                matchedSources: updatedSources,
              ),
              order: prev.order,
              exact: prev.exact,
            );
          }
        }
      }

      if (!firstPaintDone && merged.isNotEmpty) {
        firstPaintDone = true;
        _searchFlushTimer?.cancel();
        _searchFlushTimer = null;
        flushStreamingState();
        return;
      }

      final now = DateTime.now();
      if (now.difference(lastFlushAt) >= const Duration(milliseconds: 180)) {
        _searchFlushTimer?.cancel();
        _searchFlushTimer = null;
        flushStreamingState();
      } else {
        _searchFlushTimer ??= Timer(const Duration(milliseconds: 180), () {
          _searchFlushTimer = null;
          flushStreamingState();
        });
      }
    }

    Future<void> runSite(SiteInfo site) async {
      if (mySeq != _searchSeq) return;
      final t0 = DateTime.now();
      try {
        final r = await searchSingleSiteForBatch(site, wd);
        final elapsed = DateTime.now().difference(t0).inMilliseconds;
        _recordSiteSearchStat(site.key, elapsedMs: elapsed, failed: false);
        onSiteFinished(site, r, elapsedMs: elapsed);
      } catch (_) {
        final elapsed = DateTime.now().difference(t0).inMilliseconds;
        _recordSiteSearchStat(site.key, elapsedMs: elapsed, failed: true);
        if (mounted && mySeq == _searchSeq) {
          failedSites++;
          onSiteFinished(site, const [], elapsedMs: elapsed);
        }
      }
    }

    var cmsCursor = 0;
    Future<void> cmsWorker() async {
      while (cmsCursor < cmsSites.length) {
        if (mySeq != _searchSeq) return;
        await runSite(cmsSites[cmsCursor++]);
      }
    }

    var spiderCursor = 0;
    Future<void> spiderWorker() async {
      while (spiderCursor < spiderSites.length) {
        if (mySeq != _searchSeq) return;
        await runSite(spiderSites[spiderCursor++]);
      }
    }

    final jobs = <Future<void>>[];
    if (cmsSites.isNotEmpty) {
      jobs.add(Future.wait(
        List.generate(cmsSites.length.clamp(1, 24), (_) => cmsWorker()),
      ));
    }
    if (spiderSites.isNotEmpty) {
      jobs.add(Future.wait(
        List.generate(spiderSites.length.clamp(1, 3), (_) => spiderWorker()),
      ));
    }
    await Future.wait(jobs);

    _searchFlushTimer?.cancel();
    _searchFlushTimer = null;
    if (!mounted || mySeq != _searchSeq) return;

    final list = buildSortedList();
    if (list.isEmpty) {
      state = state.copyWith(
        listLoading: false,
        videos: const [],
        statusMessage: '全站搜索 "$wd"：$totalSites 个站点均无结果。',
        footerText: '',
      );
      return;
    }

    final footer = '全站搜索 · $totalSites 个站点，$okSites 个有结果'
        '${failedSites > 0 ? '，$failedSites 个超时/失败' : ''}'
        ' · 去重后 ${list.length} 部';

    _allSearchCache[cacheKey] = (
      at: DateTime.now(),
      list: list,
      footerText: footer,
    );
    if (_allSearchCache.length > 50) {
      _allSearchCache.remove(_allSearchCache.keys.first);
    }

    state = state.copyWith(
      listLoading: false,
      totalCount: list.length,
      videos: list,
      clearStatusMessage: true,
      footerText: footer,
    );
  }

  /* ==================== 收藏 / 历史 ==================== */

  Set<String>? _favoriteKeysCache;
  int _favoriteKeysRev = -1;

  Set<String> _favoriteKeySet() {
    final rev = TvboxDb.favoriteRevision;
    final cached = _favoriteKeysCache;
    if (cached != null && _favoriteKeysRev == rev) {
      return cached;
    }
    final next = TvboxDb.listFavorites()
        .map((f) => '${f.siteKey}|${f.vodId}')
        .toSet();
    _favoriteKeysCache = next;
    _favoriteKeysRev = rev;
    return next;
  }

  String siteNameOf(String key) {
    final s = state.sites.where((x) => x.key == key).firstOrNull;
    return (s != null && s.name.isNotEmpty) ? s.name : key;
  }

  void showFavorites() {
    ++_catSeq;
    ++_searchSeq;
    ++_homeSeq;
    final favs = TvboxDb.listFavorites();
    final list = favs
        .map((f) => VideoItem(
              vodId: f.vodId,
              vodName: f.vodName,
              vodPic: f.vodPic,
              vodRemarks: f.remarks,
              vodYear: f.vodYear,
              siteKey: f.siteKey,
              siteName: siteNameOf(f.siteKey),
              faved: true,
            ))
        .toList();
    state = state.copyWith(
      listMode: ListMode.favorites,
      activeCategoryId: '__fav__',
      listLoading: false,
      videos: list,
      clearStatusMessage: list.isNotEmpty,
      statusMessage: list.isEmpty ? '还没有收藏。进入影片播放页后点右上角「☆ 收藏」。' : null,
      footerText: list.isEmpty ? '' : '收藏 · 共 ${list.length} 部',
    );
  }

  void showHistory() {
    ++_catSeq;
    ++_searchSeq;
    ++_homeSeq;
    final hist = TvboxDb.listHistory(limit: 100);
    final favKeys = _favoriteKeySet();
    final list = hist
        .map((h) => VideoItem(
              vodId: h.vodId,
              vodName: h.vodName,
              vodPic: h.vodPic,
              vodRemarks: h.epName,
              vodYear: h.vodYear,
              siteKey: h.siteKey,
              siteName: [siteNameOf(h.siteKey), h.source]
                  .where((s) => s.isNotEmpty)
                  .join(' · '),
              position: h.position,
              duration: h.duration,
              faved: favKeys.contains('${h.siteKey}|${h.vodId}'),
            ))
        .toList();
    state = state.copyWith(
      listMode: ListMode.history,
      activeCategoryId: '__hist__',
      listLoading: false,
      videos: list,
      clearStatusMessage: list.isNotEmpty,
      statusMessage: list.isEmpty ? '还没有播放记录。' : null,
      footerText: list.isEmpty ? '' : '历史 · 共 ${list.length} 部',
    );
  }

  bool toggleCardFavorite(VideoItem item) {
    final siteKey = item.siteKey ?? state.activeSiteKey;
    final faved = TvboxDb.toggleFavorite(
      siteKey: siteKey,
      vodId: item.vodId,
      vodName: item.vodName,
      vodPic: item.vodPic,
      vodYear: item.vodYear,
      remarks: item.vodRemarks,
    );
    final updated = state.videos.map((v) {
      if (v.vodId == item.vodId && (v.siteKey ?? state.activeSiteKey) == siteKey) {
        return v.copyWith(faved: faved);
      }
      return v;
    }).toList();
    state = state.copyWith(videos: updated);
    if (state.currentDetail != null &&
        state.currentDetail!.vodId == item.vodId &&
        state.currentDetail!.siteKey == siteKey) {
      state.currentDetail!.favorited = faved;
      state = state.copyWith(currentDetail: state.currentDetail);
    }
    return faved;
  }

  void deleteStaticItem(VideoItem item) {
    final siteKey = item.siteKey ?? state.activeSiteKey;
    if (state.listMode == ListMode.favorites) {
      TvboxDb.removeFavorite(siteKey, item.vodId);
      showFavorites();
    } else if (state.listMode == ListMode.history) {
      TvboxDb.removeHistory(siteKey, item.vodId);
      showHistory();
    }
  }

  void clearCurrentStaticList() {
    if (state.listMode == ListMode.favorites) {
      TvboxDb.backup('before-clear-favorites');
      TvboxDb.clearFavorites();
      state = state.copyWith(
        videos: const [],
        statusMessage: '收藏已清空。',
        footerText: '',
      );
    } else if (state.listMode == ListMode.history) {
      TvboxDb.backup('before-clear-history');
      TvboxDb.clearHistory();
      state = state.copyWith(
        videos: const [],
        statusMessage: '播放历史已清空。',
        footerText: '',
      );
    }
  }

  /* ==================== 播放页与详情 ==================== */

  ({PlaySource source, Episode episode})? _activePlayItem(
    VideoDetail? detail,
    int sourceIdx,
    int epIdx,
  ) {
    if (detail == null ||
        detail.playSources.isEmpty ||
        sourceIdx < 0 ||
        sourceIdx >= detail.playSources.length) {
      return null;
    }
    final source = detail.playSources[sourceIdx];
    if (source.episodes.isEmpty ||
        epIdx < 0 ||
        epIdx >= source.episodes.length) {
      return null;
    }
    return (source: source, episode: source.episodes[epIdx]);
  }

  void setClickPlayMode(String mode) {
    final normalized = mode == 'direct' ? 'direct' : 'info';
    _prefs.setString('tvbox_click_play_mode', normalized);
    state = state.copyWith(clickPlayMode: normalized);
  }

  static bool isNoticeSourceName(String name) {
    return RegExp(r'免费分享|切勿上当|防走丢|公众号|二维码|教程').hasMatch(name);
  }

  /// Resolves default play source index: history source > first non-notice `.m3u8` source > first non-notice > 0.
  static int resolveInitialSourceIndex(VideoDetail detail) {
    if (detail.playSources.isEmpty) return 0;
    final hist = detail.history;
    if (hist != null && hist.source.isNotEmpty) {
      final idx = detail.playSources.indexWhere((s) => s.sourceName == hist.source);
      if (idx >= 0) return idx;
    }
    final m3u8Idx = detail.playSources.indexWhere((s) =>
        s.episodes.isNotEmpty &&
        !isNoticeSourceName(s.sourceName) &&
        RegExp(r'\.m3u8', caseSensitive: false).hasMatch(s.episodes.first.url));
    if (m3u8Idx >= 0) return m3u8Idx;
    final cleanIdx = detail.playSources.indexWhere(
        (s) => s.episodes.isNotEmpty && !isNoticeSourceName(s.sourceName));
    return cleanIdx >= 0 ? cleanIdx : 0;
  }

  /// Resolves which episode in [detail.playSources[sourceIdx]] matches [detail.history].
  static ({int epIdx, double resumeAt})? resolveHistoryEpisodeMatch(
    VideoDetail detail,
    int sourceIdx,
  ) {
    final hist = detail.history;
    if (hist == null ||
        sourceIdx < 0 ||
        sourceIdx >= detail.playSources.length) {
      return null;
    }
    final source = detail.playSources[sourceIdx];
    if (source.episodes.isEmpty) return null;
    if (hist.source.isNotEmpty && hist.source != source.sourceName) {
      return null;
    }
    var epIdx = hist.epIndex.clamp(0, source.episodes.length - 1);
    if (hist.epName.isNotEmpty && source.episodes[epIdx].title != hist.epName) {
      final byName =
          source.episodes.indexWhere((e) => e.title.trim() == hist.epName.trim());
      if (byName >= 0) epIdx = byName;
    }
    final resumeAt = hist.position > 0 ? hist.position : 0.0;
    return (epIdx: epIdx, resumeAt: resumeAt);
  }

  Future<({VideoDetail? detail, String? error})> _loadDetailRaw(
    String id, {
    String? siteKey,
    String vodName = '',
  }) async {
    final key =
        (siteKey != null && siteKey.isNotEmpty) ? siteKey : state.activeSiteKey;
    final target = state.sites.where((s) => s.key == key).firstOrNull;
    if (target == null) {
      return (detail: null, error: '该影片所属站点不存在: $key');
    }

    VideoDetail? detail;
    if (target.isDexSpider) {
      final effectiveJar = target.effectiveJar(state.spiderJar);
      try {
        detail = await SpiderEngine.getDetail(target, id, effectiveJar);
      } catch (_) {
        detail = null;
      }
      if (detail == null && vodName.trim().isNotEmpty) {
        try {
          detail = await SpiderEngine.resolveByTitle(
              target, vodName.trim(), effectiveJar);
        } catch (_) {}
      }
    } else {
      detail = await CmsEngine.getDetail(target, id);
    }

    if (detail == null) {
      return (
        detail: null,
        error: target.isDexSpider
            ? '该虫包站的搜索结果无法取详情（站源索引不互通），请切回首页从它的分类列表进入'
            : '获取详情失败: 该片可能已下架',
      );
    }

    final hist = TvboxDb.getHistory(key, id);
    final faved = TvboxDb.hasFavorite(key, id);
    return (
      detail: VideoDetail(
        vodId: detail.vodId,
        vodName: detail.vodName,
        vodPic: detail.vodPic,
        vodRemarks: detail.vodRemarks,
        typeName: detail.typeName,
        content: detail.content,
        director: detail.director,
        actor: detail.actor,
        year: detail.year,
        area: detail.area,
        playSources: detail.playSources,
        spider: detail.spider,
        siteKey: key,
        history: hist,
        favorited: faved,
      ),
      error: null,
    );
  }

  Future<({VideoDetail? detail, String? error})> fetchDetailForPreview(
    String id, {
    String? siteKey,
    String vodName = '',
  }) async {
    try {
      return await _loadDetailRaw(id, siteKey: siteKey, vodName: vodName);
    } catch (e) {
      return (detail: null, error: '加载影片详情出错: $e');
    }
  }

  Future<({VideoDetail? detail, String? error})> loadDetailForPlay(
    String id, {
    String? siteKey,
    String vodName = '',
  }) =>
      _loadDetailRaw(id, siteKey: siteKey, vodName: vodName);

  Future<void> playFromPreloadedDetail(
    VideoDetail detail, {
    required int sourceIdx,
    required int epIdx,
    double resumeAt = 0.0,
    bool preserveSameSources = false,
  }) async {
    ++_detailSeq;
    _playToken++;
    _stopMpvPolling();
    _resetFailoverSession(
      epIdx: epIdx,
      resumePos: resumeAt > 1 ? resumeAt : 0.0,
    );
    unawaited(mpvService.stop());

    _pendingEpIdx = epIdx;
    _pendingPos = resumeAt > 0 ? resumeAt : null;
    mpvService.ensureInitialized();

    final safeSourceIdx = detail.playSources.isEmpty
        ? 0
        : sourceIdx.clamp(0, detail.playSources.length - 1);
    final mark = TvboxDb.getShowMark(detail.vodName) ?? const ShowMark();
    final keepSame = preserveSameSources &&
        (state.sameSources.isNotEmpty || state.sameSourcesLoading);

    if (!state.playerOpen) {
      _wasFullscreenBeforePlayer = state.isFullscreen;
    }

    state = state.copyWith(
      playerOpen: true,
      currentDetail: detail,
      currentSourceIdx: safeSourceIdx,
      showMark: mark,
      sameSources: keepSame ? state.sameSources : const [],
      sameSourcesLoading: keepSame ? state.sameSourcesLoading : false,
      clearSameSourcesError: !keepSame,
      clearAdDebug: true,
      clearLastProbe: true,
    );

    _selectSourceAndPlay(
      safeSourceIdx,
      isManualSwitch: false,
      targetPos: resumeAt > 0 ? resumeAt : null,
    );
    if (!keepSame) {
      unawaited(loadAllSources(detail.vodName, detail.siteKey));
    }
  }

  bool toggleDetailFavorite(VideoDetail detail) {
    final faved = TvboxDb.toggleFavorite(
      siteKey: detail.siteKey,
      vodId: detail.vodId,
      vodName: detail.vodName,
      vodPic: detail.vodPic,
      vodYear: detail.year,
      remarks: detail.vodRemarks,
    );
    detail.favorited = faved;
    final updated = state.videos.map((v) {
      if (v.vodId == detail.vodId &&
          (v.siteKey ?? state.activeSiteKey) == detail.siteKey) {
        return v.copyWith(faved: faved);
      }
      return v;
    }).toList();
    state = state.copyWith(
      videos: updated,
      currentDetail: (state.currentDetail != null &&
              state.currentDetail!.vodId == detail.vodId &&
              state.currentDetail!.siteKey == detail.siteKey)
          ? (state.currentDetail!..favorited = faved)
          : state.currentDetail,
    );
    showToast(faved ? '已加入收藏' : '已取消收藏', 1400);
    return faved;
  }

  Future<void> openDetail(
    String id, {
    String? siteKey,
    int? targetEpIdx,
    double? targetPos,
    String vodName = '',
    bool fromAutoFailover = false,
  }) async {
    final myDetailSeq = ++_detailSeq;
    final myPlayToken = ++_playToken;
    _stopMpvPolling();
    if (!fromAutoFailover) {
      _resetFailoverSession(
        epIdx: targetEpIdx ?? 0,
        resumePos: (targetPos != null && targetPos > 1) ? targetPos : 0.0,
      );
    } else {
      _failedLineIndices.clear();
      _playOpenAt = null;
      _sawVideoFrame = false;
      _failoverInFlight = false;
    }
    unawaited(mpvService.stop());

    _pendingEpIdx = targetEpIdx;
    _pendingPos = (targetPos != null && targetPos > 0) ? targetPos : null;
    mpvService.ensureInitialized();

    if (!state.playerOpen) {
      _wasFullscreenBeforePlayer = state.isFullscreen;
    }

    state = state.copyWith(
      playerOpen: true,
      clearCurrentDetail: true,
      sameSources: fromAutoFailover ? state.sameSources : const [],
      sameSourcesLoading: fromAutoFailover ? state.sameSourcesLoading : false,
      clearSameSourcesError: !fromAutoFailover,
      clearAdDebug: true,
      clearLastProbe: true,
    );
    if (!fromAutoFailover) {
      showToast('正在获取影片详情...', 6000);
    }

    try {
      final loaded =
          await loadDetailForPlay(id, siteKey: siteKey, vodName: vodName);
      if (!mounted || myDetailSeq != _detailSeq || !state.playerOpen) return;

      final fullDetail = loaded.detail;
      if (fullDetail == null || fullDetail.playSources.isEmpty) {
        _pendingEpIdx = null;
        _pendingPos = null;
        final reason =
            loaded.error ?? (fullDetail == null ? '获取详情失败' : '该站源未返回有效播放线路');
        await _handlePlaybackFailure(
          reason,
          detailSeq: myDetailSeq,
          playToken: myPlayToken,
          fallbackVodName: fullDetail?.vodName ?? vodName,
          fallbackSiteKey: fullDetail?.siteKey ?? siteKey ?? state.activeSiteKey,
        );
        return;
      }

      final mark = TvboxDb.getShowMark(fullDetail.vodName) ?? const ShowMark();

      final sourceIdx = resolveInitialSourceIndex(fullDetail);

      state = state.copyWith(
        currentDetail: fullDetail,
        currentSourceIdx: sourceIdx,
        showMark: mark,
      );

      _selectSourceAndPlay(sourceIdx, isManualSwitch: false, targetPos: null);
      if (!fromAutoFailover) {
        unawaited(loadAllSources(fullDetail.vodName, fullDetail.siteKey));
      }
    } catch (e) {
      if (!mounted || myDetailSeq != _detailSeq) return;
      _pendingEpIdx = null;
      _pendingPos = null;
      await _handlePlaybackFailure(
        '加载影片详情出错: $e',
        detailSeq: myDetailSeq,
        playToken: myPlayToken,
        fallbackVodName: vodName,
        fallbackSiteKey: siteKey ?? state.activeSiteKey,
      );
    }
  }

  void selectPlaySource(
    int idx, {
    int? targetEpIdx,
    double? targetPos,
  }) {
    final detail = state.currentDetail;
    if (detail == null || idx < 0 || idx >= detail.playSources.length) return;
    _failedLineIndices.remove(idx);
    _playOpenAt = null;
    _sawVideoFrame = false;
    _failoverInFlight = false;
    final desiredEpIdx = targetEpIdx ?? state.currentEpIdx;
    final keepPos = targetPos ?? state.mpv.position;
    if (targetEpIdx != null) {
      if (targetEpIdx != state.currentEpIdx) {
        _resetFailoverSession(
          epIdx: targetEpIdx,
          resumePos: keepPos > 1 ? keepPos : 0.0,
        );
        saveHistory(force: true);
      }
      _pendingEpIdx = desiredEpIdx;
      _pendingPos = keepPos > 0 ? keepPos : null;
    }
    _selectSourceAndPlay(idx, isManualSwitch: true, targetPos: keepPos);
  }

  /// Handles episode/line/site selection from the in-player episode modal
  /// without wiping cached same-source sites or resetting progress mid-stream.
  Future<void> playSelectionFromModal(
    VideoDetail detail, {
    required int sourceIdx,
    required int epIdx,
    double? historyResumeAt,
  }) async {
    if (detail.playSources.isEmpty) return;
    final safeSourceIdx = sourceIdx.clamp(0, detail.playSources.length - 1);
    final eps = detail.playSources[safeSourceIdx].episodes;
    if (eps.isEmpty) return;
    final safeEpIdx = epIdx.clamp(0, eps.length - 1);

    final sameSite = state.playerOpen && detail.siteKey == state.playingSiteKey;
    final sameLine = sameSite && safeSourceIdx == state.currentSourceIdx;
    final sameEp = safeEpIdx == state.currentEpIdx;

    if (sameLine && sameEp) {
      return;
    }
    if (sameLine) {
      selectEpisode(safeEpIdx);
      return;
    }

    final activePos = resolveActivePlaybackPosition(
      currentPos: state.mpv.position,
      lastGoodPos: _lastGoodPos,
    );
    if (sameSite) {
      selectPlaySource(
        safeSourceIdx,
        targetEpIdx: safeEpIdx,
        targetPos: sameEp ? activePos : (historyResumeAt ?? 0.0),
      );
      return;
    }

    final targetResume = (sameEp && activePos > 1)
        ? activePos
        : ((historyResumeAt != null && historyResumeAt > 1)
            ? historyResumeAt
            : 0.0);
    await playFromPreloadedDetail(
      detail,
      sourceIdx: safeSourceIdx,
      epIdx: safeEpIdx,
      resumeAt: targetResume,
      preserveSameSources:
          normName(detail.vodName) == normName(state.currentDetail?.vodName ?? ''),
    );
  }

  void _selectSourceAndPlay(
    int sourceIdx, {
    required bool isManualSwitch,
    double? targetPos,
  }) {
    final detail = state.currentDetail;
    if (detail == null ||
        detail.playSources.isEmpty ||
        sourceIdx < 0 ||
        sourceIdx >= detail.playSources.length) {
      return;
    }
    final source = detail.playSources[sourceIdx];
    if (source.episodes.isEmpty) {
      unawaited(_handlePlaybackFailure(
        '线路「${source.sourceName}」暂无剧集',
        detailSeq: _detailSeq,
        playToken: _playToken,
      ));
      return;
    }

    var startIdx = 0;
    var resumeAt = 0.0;
    if (_pendingEpIdx != null) {
      startIdx = _pendingEpIdx!.clamp(0, source.episodes.length - 1);
      if (startIdx == _pendingEpIdx && (_pendingPos ?? 0) > 0) {
        resumeAt = _pendingPos!;
      }
      _pendingEpIdx = null;
      _pendingPos = null;
    } else if (isManualSwitch) {
      startIdx = state.currentEpIdx.clamp(0, source.episodes.length - 1);
      if (targetPos != null && targetPos > 0) resumeAt = targetPos;
    } else {
      final histMatch = resolveHistoryEpisodeMatch(detail, sourceIdx);
      if (histMatch != null) {
        startIdx = histMatch.epIdx;
        resumeAt = histMatch.resumeAt;
      }
    }

    _failoverTargetEpIdx = startIdx;
    if (resumeAt > 1) _failoverTargetPos = resumeAt;

    state = state.copyWith(
      currentSourceIdx: sourceIdx,
      currentEpIdx: startIdx,
    );

    final epUrl = source.episodes[startIdx].url.trim();
    if (epUrl.isEmpty) {
      unawaited(_handlePlaybackFailure(
        '线路「${source.sourceName}」剧集地址为空',
        detailSeq: _detailSeq,
        playToken: _playToken,
      ));
      return;
    }

    unawaited(playEpisode(epUrl, resumeAt: resumeAt));
    if (resumeAt > 0) {
      showToast(
        '已从上次进度继续：${source.episodes[startIdx].title} ${fmtTime(resumeAt)}',
        2600,
      );
    }
  }

  /// Resolves the best known playback position (> 1s) when reopening or saving
  /// the active episode so transient 0s polls during reload never wipe progress.
  static double resolveActivePlaybackPosition({
    required double currentPos,
    required double lastGoodPos,
  }) {
    if (currentPos > 1) return currentPos;
    if (lastGoodPos > 1) return lastGoodPos;
    return 0;
  }

  void selectEpisode(int epIdx) {
    final detail = state.currentDetail;
    final cur = _activePlayItem(detail, state.currentSourceIdx, epIdx);
    if (cur == null) return;
    final source = cur.source;
    final isSameEpWhileOpen = state.playerOpen && epIdx == state.currentEpIdx;
    final resumeAt = isSameEpWhileOpen
        ? resolveActivePlaybackPosition(
            currentPos: state.mpv.position,
            lastGoodPos: _lastGoodPos,
          )
        : 0.0;
    if (!isSameEpWhileOpen) {
      _resetFailoverSession(
        epIdx: epIdx,
        resumePos: resumeAt > 1 ? resumeAt : 0.0,
      );
    } else {
      _playOpenAt = null;
      _sawVideoFrame = false;
      _failoverInFlight = false;
    }
    saveHistory(force: true);
    state = state.copyWith(currentEpIdx: epIdx);
    unawaited(playEpisode(source.episodes[epIdx].url, resumeAt: resumeAt));
  }

  void playPrevEpisode() {
    if (state.currentEpIdx <= 0) {
      showToast('已经是第一集', 1800);
      return;
    }
    selectEpisode(state.currentEpIdx - 1);
  }

  void playNextEpisode() {
    final detail = state.currentDetail;
    final cur =
        _activePlayItem(detail, state.currentSourceIdx, state.currentEpIdx);
    if (cur == null) return;
    if (state.currentEpIdx >= cur.source.episodes.length - 1) {
      showToast('已经是最后一集', 1800);
      return;
    }
    selectEpisode(state.currentEpIdx + 1);
  }

  static final RegExp _directMediaRe = RegExp(
    r'\.(m3u8|mp4|flv|mkv|ts|webm|mp3|m4a)(\?|#|$)',
    caseSensitive: false,
  );

  /// 从 [detail.playSources] 中选出下一个未失败的可播线路（优先非提示类 `.m3u8`）。
  static int? pickNextLineIndex(
    VideoDetail detail,
    int currentIdx,
    Set<int> failedLineIndices,
  ) {
    bool isUsable(int i) {
      if (i == currentIdx || failedLineIndices.contains(i)) return false;
      return detail.playSources[i].episodes.any((e) => e.url.trim().isNotEmpty);
    }

    for (var i = 0; i < detail.playSources.length; i++) {
      if (!isUsable(i)) continue;
      final s = detail.playSources[i];
      if (!isNoticeSourceName(s.sourceName) &&
          RegExp(r'\.m3u8', caseSensitive: false).hasMatch(s.episodes.first.url)) {
        return i;
      }
    }
    for (var i = 0; i < detail.playSources.length; i++) {
      if (isUsable(i) && !isNoticeSourceName(detail.playSources[i].sourceName)) {
        return i;
      }
    }
    for (var i = 0; i < detail.playSources.length; i++) {
      if (isUsable(i)) return i;
    }
    return null;
  }

  /// 从同片源结果中排除已失败站点，按集数覆盖、m3u8 线路与响应延迟择优挑选备用站点。
  static SameSourceResult? pickNextSameSource(
    List<SameSourceResult> sameSources, {
    required Set<String> failedSiteKeys,
    String? currentSiteKey,
    int targetEpIdx = 0,
  }) {
    final candidates = sameSources.where((s) {
      if (s.siteKey.isEmpty) return false;
      if (s.siteKey == currentSiteKey) return false;
      if (failedSiteKeys.contains(s.siteKey)) return false;
      return true;
    }).toList();
    if (candidates.isEmpty) return null;

    int rank(SameSourceResult s) {
      final hasEp = s.episodes <= 0 || s.episodes > targetEpIdx;
      final hasM3u8 = s.lines.any((l) => l.toLowerCase().contains('m3u8'));
      if (hasEp && hasM3u8) return 0;
      if (hasEp) return 1;
      if (hasM3u8) return 2;
      return 3;
    }

    candidates.sort((a, b) {
      final ra = rank(a);
      final rb = rank(b);
      if (ra != rb) return ra.compareTo(rb);
      return a.ms.compareTo(b.ms);
    });
    return candidates.first;
  }

  /// 评估首帧起播健康度：已出视频宽高即判定健康；报错、异常结束、纯音无画或超时未出画判定失败。
  static PlaybackHealthVerdict evaluateStartupHealth({
    required Duration elapsed,
    required bool sawVideoFrame,
    required bool paused,
    required MpvStateSnapshot snap,
  }) {
    if (sawVideoFrame || (snap.width > 0 && snap.height > 0)) {
      return PlaybackHealthVerdict.healthy;
    }
    if (snap.errorMessage.isNotEmpty) {
      return PlaybackHealthVerdict.failed(snap.errorMessage);
    }
    if (snap.endReason == 4) {
      return const PlaybackHealthVerdict.failed('播放器加载流失败');
    }
    if (paused) {
      return PlaybackHealthVerdict.monitoring;
    }
    if ((snap.eof || snap.idle || snap.endReason == 0) &&
        snap.duration <= 0 &&
        elapsed >= const Duration(seconds: 1)) {
      return const PlaybackHealthVerdict.failed('片源未出画面即结束');
    }
    if (elapsed >= const Duration(seconds: 4) &&
        snap.position > 4 &&
        snap.width <= 0) {
      return const PlaybackHealthVerdict.failed('仅有进度无视频画面');
    }
    final hasBuffering = snap.cacheSpeed > 0 || snap.cacheDuration > 0.5;
    if (elapsed >= const Duration(seconds: 10) && !hasBuffering) {
      return const PlaybackHealthVerdict.failed('起播超时无画面');
    }
    if (elapsed >= const Duration(seconds: 14)) {
      return const PlaybackHealthVerdict.failed('首帧加载超时无画面');
    }
    return PlaybackHealthVerdict.monitoring;
  }

  void _resetFailoverSession({
    int epIdx = 0,
    double resumePos = 0.0,
  }) {
    _failedSiteKeys.clear();
    _failedLineIndices.clear();
    _autoSwitchSiteCount = 0;
    _playOpenAt = null;
    _sawVideoFrame = false;
    _failoverInFlight = false;
    _failoverTargetEpIdx = epIdx;
    _failoverTargetPos = resumePos;
  }

  Future<void> _handlePlaybackFailure(
    String reason, {
    required int detailSeq,
    required int playToken,
    String? fallbackVodName,
    String? fallbackSiteKey,
  }) async {
    if (!mounted || !state.playerOpen) return;
    if (detailSeq != _detailSeq || playToken != _playToken) return;
    if (_failoverInFlight) return;
    if (!state.autoSwitchSourceEnabled) {
      showToast('$reason（可在下方手动换源）', 5000);
      return;
    }

    _failoverInFlight = true;
    try {
      final detail = state.currentDetail;
      if (detail != null) {
        _failedLineIndices.add(state.currentSourceIdx);
        final nextLine = pickNextLineIndex(
          detail,
          state.currentSourceIdx,
          _failedLineIndices,
        );
        if (nextLine != null) {
          final lineName = detail.playSources[nextLine].sourceName;
          showToast('$reason，自动切换「$lineName」线路…', 3000);
          _failoverInFlight = false;
          _pendingEpIdx = _failoverTargetEpIdx;
          _pendingPos = _failoverTargetPos > 1 ? _failoverTargetPos : null;
          _selectSourceAndPlay(
            nextLine,
            isManualSwitch: false,
            targetPos: _failoverTargetPos > 1 ? _failoverTargetPos : null,
          );
          return;
        }
        if (detail.siteKey.isNotEmpty) {
          _failedSiteKeys.add(detail.siteKey);
        }
      } else if ((fallbackSiteKey ?? '').isNotEmpty) {
        _failedSiteKeys.add(fallbackSiteKey!);
      }

      if (_autoSwitchSiteCount >= maxAutoSwitchSites) {
        showToast(
          '$reason，已连续尝试 $_autoSwitchSiteCount 个备用源均无法播放，请手动换源',
          6000,
        );
        return;
      }

      final curSiteKey = detail?.siteKey ?? fallbackSiteKey ?? '';
      final vodName = (detail?.vodName ?? fallbackVodName ?? '').trim();

      SameSourceResult? pickNow() => pickNextSameSource(
            state.sameSources,
            failedSiteKeys: _failedSiteKeys,
            currentSiteKey: curSiteKey,
            targetEpIdx: _failoverTargetEpIdx,
          );

      var nextSite = pickNow();
      if (nextSite == null && !state.sameSourcesLoading && vodName.isNotEmpty) {
        unawaited(loadAllSources(vodName, curSiteKey));
      }

      if (nextSite == null &&
          (state.sameSourcesLoading || vodName.isNotEmpty)) {
        showToast('$reason，正在寻找其他可用片源…', 5000);
        for (var tick = 0; tick < 60; tick++) {
          await Future.delayed(const Duration(milliseconds: 250));
          if (!mounted ||
              !state.playerOpen ||
              detailSeq != _detailSeq ||
              playToken != _playToken) {
            return;
          }
          nextSite = pickNow();
          if (nextSite != null || !state.sameSourcesLoading) break;
        }
      }

      if (nextSite == null) {
        showToast('$reason，暂未找到可替代的备用源，请尝试其他线路或 PC 播放器', 6000);
        return;
      }

      _autoSwitchSiteCount++;
      _failedSiteKeys.add(nextSite.siteKey);
      _failedLineIndices.clear();
      final posToResume = _failoverTargetPos > 1 ? _failoverTargetPos : null;
      showToast(
        '$reason，自动切至「${nextSite.siteName}」(${nextSite.ms}ms)…',
        3200,
      );
      _failoverInFlight = false;
      unawaited(openDetail(
        nextSite.vodId,
        siteKey: nextSite.siteKey,
        targetEpIdx: _failoverTargetEpIdx,
        targetPos: posToResume,
        vodName: nextSite.vodName,
        fromAutoFailover: true,
      ));
    } finally {
      _failoverInFlight = false;
    }
  }

  Future<void> playEpisode(
    String rawUrl, {
    double resumeAt = 0,
    Map<String, String>? extraHeaders,
    bool spiderDirect = false,
  }) async {
    final myDetailSeq = _detailSeq;
    final myToken = ++_playToken;
    _stopMpvPolling();
    _tailSkipTimer?.cancel();
    _tailSkipTimer = null;
    _eofHandled = false;
    _sawProgress = false;
    _playOpenAt = null;
    _sawVideoFrame = false;
    var url = rawUrl.trim();
    var myHeaders = Map<String, String>.from(extraHeaders ?? const {});
    _lastGoodPos = resumeAt > 1 ? resumeAt : 0;
    _mediaHeaders = myHeaders;
    var fromSpider = spiderDirect;
    state = state.copyWith(
      mpv: MpvStateSnapshot(position: resumeAt > 0 ? resumeAt : 0),
      clearAdDebug: true,
      clearLastProbe: true,
      adHitIndex: -1,
      adSkipLocked: false,
    );

    if (url.isEmpty) {
      await _handlePlaybackFailure(
        '该集播放地址为空',
        detailSeq: myDetailSeq,
        playToken: myToken,
      );
      return;
    }

    final detail = state.currentDetail;
    final activeForSpider =
        _activePlayItem(detail, state.currentSourceIdx, state.currentEpIdx);
    if (detail != null &&
        detail.spider &&
        activeForSpider != null &&
        url.isNotEmpty &&
        !_directMediaRe.hasMatch(url)) {
      final src = activeForSpider.source;
      final flag = src.flag.isNotEmpty ? src.flag : src.sourceName;
      final site = state.sites.where((s) => s.key == detail.siteKey).firstOrNull;
      if (site != null) {
        try {
          final r = await SpiderEngine.play(
              site, flag, url, site.effectiveJar(state.spiderJar));
          if (myToken != _playToken || myDetailSeq != _detailSeq) return;
          if (r == null || r.url.isEmpty) throw Exception('站源未返回播放地址');
          if (r.parse == 1) {
            await _handlePlaybackFailure(
              '该站源需要网页解析，暂不支持',
              detailSeq: myDetailSeq,
              playToken: myToken,
            );
            return;
          }
          url = r.url;
          fromSpider = true;
          AppLogger.log('spider',
              'play url=${url.substring(0, url.length.clamp(0, 160))}');
          if (r.header.isNotEmpty) {
            try {
              final decoded = jsonDecode(r.header);
              if (decoded is Map) {
                myHeaders = decoded
                    .map((k, v) => MapEntry(k.toString(), v.toString()));
                _mediaHeaders = myHeaders;
              }
            } catch (_) {}
          }
        } catch (e) {
          if (myToken != _playToken || myDetailSeq != _detailSeq) return;
          await _handlePlaybackFailure(
            '站源起播失败：$e',
            detailSeq: myDetailSeq,
            playToken: myToken,
          );
          return;
        }
      }
    }

    _sawProgress = false;
    showToast('正在加载视频...', 1500);

    var finalUrl = url;
    if (!fromSpider && !_directMediaRe.hasMatch(url)) {
      showToast('该源需要解析播放地址，正在解析…', 8000);
      try {
        final resolved = await LocalHttpServer.resolveMediaUrl(url);
        if (myToken != _playToken || myDetailSeq != _detailSeq) return;
        finalUrl = resolved;
      } catch (e) {
        if (myToken != _playToken || myDetailSeq != _detailSeq) return;
        await _handlePlaybackFailure(
          '当前线路无法解析直链：$e',
          detailSeq: myDetailSeq,
          playToken: myToken,
        );
        return;
      }
    }

    var effectiveResume = resumeAt;
    if (state.showMark.intro > 1) {
      if (!(effectiveResume > 1) || effectiveResume < state.showMark.intro) {
        effectiveResume = state.showMark.intro;
        showToast('已按标记跳过片头 ${state.showMark.intro.round()} 秒', 2600);
      } else {
        showToast(
          '从上次进度 ${fmtTime(effectiveResume)} 继续（片头标记 ${state.showMark.intro.round()} 秒）',
          2600,
        );
      }
    }

    var playUrl = finalUrl;
    var adRanges = <AdRange>[];
    var adTotalDur = 0.0;
    var proxyOk = false;
    HlsProxyResult? hlsResult;
    var isHls = RegExp(r'\.m3u8', caseSensitive: false).hasMatch(finalUrl);

    if (!isHls &&
        RegExp(r'^https?://', caseSensitive: false).hasMatch(finalUrl) &&
        !RegExp(
          r'\.(mp4|flv|mkv|ts|webm|mp3|m4a)(\?|#|$)',
          caseSensitive: false,
        ).hasMatch(finalUrl)) {
      final kind =
          await LocalHttpServer.sniffMedia(finalUrl, headers: _mediaHeaders);
      if (!mounted || myToken != _playToken) return;
      if (kind == 'hls') isHls = true;
    }

    final bypassHlsProxy = PlaybackNetwork.shouldBypassHlsLocalProxy(
      url: finalUrl,
      systemProxy: PlaybackNetwork.systemProxy(),
    );

    if (isHls && state.adFilterEnabled && !bypassHlsProxy) {
      try {
        final wantCut = state.adMode == 'cut';
        hlsResult = await LocalHttpServer.prepareHls(
          finalUrl,
          useCut: wantCut,
          headers: _mediaHeaders,
        );
        if (!mounted || myToken != _playToken) return;
        if (hlsResult != null) {
          playUrl = hlsResult.absoluteUrl;
          adTotalDur = hlsResult.duration;
          adRanges = hlsResult.cut ? <AdRange>[] : hlsResult.ranges;
          proxyOk = true;
          if (hlsResult.cut) {
            showToast(
              '已剪辑：剔除 ${hlsResult.cuts.length} 段广告（${hlsResult.removedSeconds.round()} 秒）',
              3200,
            );
          }
        }
      } catch (_) {}
    }

    if (!proxyOk && isHls && state.adFilterEnabled) {
      final fallback = await LocalHttpServer.analyzeAdsFallback(
        finalUrl,
        headers: _mediaHeaders,
      );
      if (!mounted || myToken != _playToken) return;
      if (fallback != null) {
        adTotalDur = fallback.duration;
        adRanges = fallback.ranges;
      }
    }

    if (adRanges.isNotEmpty) {
      adRanges = adRanges.where((r) {
        if (state.showMark.intro > 1 && r.end <= state.showMark.intro + 1) {
          return false;
        }
        if (adTotalDur > 0 &&
            state.showMark.outro > 1 &&
            r.start >= adTotalDur - state.showMark.outro - 1) {
          return false;
        }
        return true;
      }).toList();
      if (adRanges.isNotEmpty) {
        showToast('本集检测到 ${adRanges.length} 段广告，播放到会自动跳过', 3000);
      }
    }

    _adRanges = adRanges;
    _adSkipLockedIdx = -1;

    if (adRanges.isNotEmpty && effectiveResume > 0) {
      for (final r in adRanges) {
        if (r.isTail) continue;
        if (effectiveResume >= r.start - 1.2 && effectiveResume < r.end) {
          effectiveResume = r.target > 0 ? r.target : (r.end + 0.4);
          break;
        }
      }
    }

    final activePlay =
        _activePlayItem(detail, state.currentSourceIdx, state.currentEpIdx);
    final epTitle = activePlay?.episode.title ?? '';
    final sourceName = activePlay?.source.sourceName ?? '';
    final siteName = siteNameOf(state.playingSiteKey);
    final vodName = detail?.vodName ?? '';
    final dbgTitle = (vodName.isNotEmpty && epTitle.isNotEmpty)
        ? '$vodName - $epTitle'
        : '$vodName $epTitle'.trim();
    final dbg = AdDebugSnapshot(
      title: dbgTitle,
      siteName: siteName,
      sourceName: sourceName,
      url: hlsResult?.source ?? finalUrl,
      playUrl: playUrl,
      proxy: proxyOk,
      duration: adTotalDur,
      sourceDuration: hlsResult?.sourceDuration ?? adTotalDur,
      ranges: List<AdRange>.from(adRanges),
      chunks: hlsResult?.chunks ?? const [],
      mode: hlsResult?.mode ?? (state.adMode == 'cut' ? 'cut' : 'skip'),
      wantCut: state.adMode == 'cut',
      cut: hlsResult?.cut ?? false,
      cuts: hlsResult?.cuts ?? const [],
      removed: hlsResult?.removedSeconds ?? 0,
      resumeAt: effectiveResume,
      resumeAdjusted:
          effectiveResume > 0 && (effectiveResume - resumeAt).abs() > 0.5,
    );
    state = state.copyWith(adDebug: dbg, adHitIndex: -1, adSkipLocked: false);

    final fullTitle = detail != null ? '${detail.vodName} - $epTitle' : 'KimBoxTV';
    try {
      await mpvService.open(
        url: playUrl,
        title: fullTitle,
        start: effectiveResume,
        cacheSecs: state.cacheSecs,
        headers: _mediaHeaders,
        headerOriginUrl: hlsResult?.source ?? finalUrl,
        hwdecMode: state.hwdecMode,
      );
      unawaited(modalBridge.prepareOverlay());
      if (!mounted ||
          myToken != _playToken ||
          myDetailSeq != _detailSeq ||
          !state.playerOpen) {
        unawaited(mpvService.stop());
        return;
      }
      _playOpenAt = DateTime.now();
      _sawVideoFrame = false;
      _startMpvPolling();
      Future.delayed(const Duration(milliseconds: 1500), () {
        if (mounted && myToken == _playToken && state.playerOpen) {
          unawaited(_refreshMpvMetaOnce());
        }
      });
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted && myToken == _playToken && state.playerOpen) {
          unawaited(refreshTracks());
        }
      });
      Future.delayed(const Duration(seconds: 8), () {
        if (mounted && myToken == _playToken && state.playerOpen) {
          unawaited(refreshTracks());
        }
      });
      unawaited(_probeAndWarn(finalUrl, myToken, hlsResult: hlsResult, isHls: isHls));
    } catch (e) {
      if (mounted && myToken == _playToken && myDetailSeq == _detailSeq) {
        await _handlePlaybackFailure(
          '播放器启动失败：$e',
          detailSeq: myDetailSeq,
          playToken: myToken,
        );
      }
    }
  }

  Future<void> _probeAndWarn(
    String url,
    int myToken, {
    HlsProxyResult? hlsResult,
    bool isHls = false,
  }) async {
    if (hlsResult != null) {
      if (!mounted || myToken != _playToken || !state.playerOpen) return;
      final totalSegs =
          hlsResult.chunks.fold<int>(0, (sum, c) => sum + c.n);
      state = state.copyWith(
        lastProbe: ProbeResult(
          disc: hlsResult.totalChunks > 0 ? hlsResult.totalChunks - 1 : 0,
          segments: totalSegs,
          duration: hlsResult.sourceDuration.round(),
        ),
      );
      return;
    }
    if (!isHls && !url.contains('.m3u8')) return;
    final p = await LocalHttpServer.probePlaylist(
      url,
      headers: _mediaHeaders,
      forceHls: isHls,
    );
    if (!mounted || myToken != _playToken || !state.playerOpen) return;
    state = state.copyWith(lastProbe: p);
  }

  void _startMpvPolling() {
    _mpvPollTimer?.cancel();
    _pollingMpv = false;
    final myDetailSeq = _detailSeq;
    final myToken = _playToken;
    _mpvPollTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (!mounted ||
          !state.playerOpen ||
          myDetailSeq != _detailSeq ||
          myToken != _playToken ||
          _pollingMpv) {
        return;
      }
      _pollingMpv = true;
      try {
        final snap = await mpvService.pollState();
        if (!mounted ||
            !state.playerOpen ||
            myDetailSeq != _detailSeq ||
            myToken != _playToken) {
          return;
        }
        if (snap.width > 0 && snap.height > 0) _sawVideoFrame = true;
        if (snap.position > 5) _sawProgress = true;
        if (snap != state.mpv) {
          state = state.copyWith(mpv: snap);
        }

        if (!_eofHandled && !_sawVideoFrame && _playOpenAt != null) {
          final verdict = evaluateStartupHealth(
            elapsed: DateTime.now().difference(_playOpenAt!),
            sawVideoFrame: _sawVideoFrame,
            paused: snap.paused,
            snap: snap,
          );
          if (verdict.status == PlaybackHealthStatus.failed) {
            _stopMpvPolling();
            unawaited(_handlePlaybackFailure(
              verdict.reason,
              detailSeq: myDetailSeq,
              playToken: myToken,
            ));
            return;
          }
        }

        if (!_eofHandled) {
          if (_maybeSkipAd(snap.position)) return;
          _updateAdHitDebug(snap.position);
          _maybeAutoNext(snap);
        } else {
          _updateAdHitDebug(snap.position);
        }
        saveHistory(force: false);
      } finally {
        _pollingMpv = false;
      }
    });
  }

  void stopMpvPolling() => _stopMpvPolling();

  void _stopMpvPolling() {
    _mpvPollTimer?.cancel();
    _mpvPollTimer = null;
  }

  int _adRangeIndexAt(double pos) {
    for (var i = 0; i < _adRanges.length; i++) {
      if (pos >= _adRanges[i].start - 1.2 && pos < _adRanges[i].end - 0.2) {
        return i;
      }
    }
    return -1;
  }

  double _adTargetFor(int i) {
    final r = _adRanges[i];
    var target = r.target;
    if (!(target > r.end + 0.1)) target = r.end + 0.4;
    for (var hop = 0; hop < 4; hop++) {
      final nextIdx = _adRanges.indexWhere(
        (x) =>
            x != r && target >= x.start - 0.5 && target < x.end - 0.2,
      );
      if (nextIdx < 0) break;
      var t2 = _adRanges[nextIdx].target;
      if (!(t2 > _adRanges[nextIdx].end + 0.1)) {
        t2 = _adRanges[nextIdx].end + 0.4;
      }
      if (!(t2 > target)) break;
      target = t2;
    }
    return target;
  }

  bool _maybeSkipAd(double pos) {
    if (_adRanges.isEmpty || !(pos > 0)) return false;
    if (DateTime.now().isBefore(_adSkipGuardUntil)) return false;

    if (_adSkipLockedIdx >= 0) {
      final locked = _adSkipLockedIdx < _adRanges.length
          ? _adRanges[_adSkipLockedIdx]
          : null;
      if (locked == null ||
          pos >= locked.end - 0.2 ||
          pos < locked.start - 2) {
        _adSkipLockedIdx = -1;
      } else {
        return false;
      }
    }

    final i = _adRangeIndexAt(pos);
    if (i < 0) return false;
    final range = _adRanges[i];
    var target = _adTargetFor(i);
    final dur = state.mpv.duration;
    if (dur > 0 && (range.isTail || target > dur - 1)) {
      target = (dur - 0.5).clamp(0.0, dur);
    }

    _adSkipGuardUntil = DateTime.now().add(const Duration(milliseconds: 1200));
    _adSkipLockedIdx = i;
    unawaited(mpvService.seekAbsolute(target));

    if (range.isTail) {
      final from = pos;
      final myToken = _playToken;
      _tailSkipTimer?.cancel();
      _tailSkipTimer = Timer(const Duration(seconds: 8), () {
        _tailSkipTimer = null;
        if (!mounted || myToken != _playToken || !state.playerOpen) return;
        if (state.mpv.paused) return;
        if (state.mpv.position < from + 1) playNextEpisode();
      });
    }

    if (state.adDebugVisible) {
      AppLogger.log(
        'ad',
        '[ad] 跳过 #${i + 1} 区间 ${fmtAd(range.start)}–${fmtAd(range.end)} 位置 ${fmtAd(pos)} → ${fmtAd(target)}${range.isTail ? '（片尾）' : ''}',
      );
    }
    showToast('已跳过广告 ${(range.end - range.start).round()} 秒', 1800);
    _updateAdHitDebug(pos);
    return true;
  }

  void _updateAdHitDebug(double pos) {
    if (!state.adDebugVisible) return;
    state = state.copyWith(
      adHitIndex: _adRangeIndexAt(pos),
      adSkipLocked: _adSkipLockedIdx >= 0,
    );
  }

  void _maybeAutoNext(MpvStateSnapshot snap) {
    if (!state.autoNextEnabled) return;
    if (DateTime.now().isBefore(_autoNextGuardUntil)) return;
    if (!state.playerOpen) return;

    final d = snap.duration;
    final p = snap.position;
    final endedByOutro =
        d > 0 && state.showMark.outro > 1 && p >= d - state.showMark.outro;
    final endedByMpv = _sawProgress &&
        (snap.ended || ((snap.eof || snap.idle) && d > 0 && p >= d - 10));
    if (!endedByOutro && !endedByMpv) return;

    final detail = state.currentDetail;
    final cur =
        _activePlayItem(detail, state.currentSourceIdx, state.currentEpIdx);
    if (cur == null) return;
    final source = cur.source;

    saveHistory(force: true);
    _eofHandled = true;
    _autoNextGuardUntil = DateTime.now().add(const Duration(seconds: 8));
    final next = state.currentEpIdx + 1;
    if (next >= source.episodes.length) {
      showToast('已经是最后一集', 3500);
      return;
    }
    final ep = source.episodes[next];
    final tokenBefore = _playToken;
    _stopMpvPolling();
    _lastGoodPos = 0;
    _resetFailoverSession(epIdx: next, resumePos: 0);
    state = state.copyWith(
      currentEpIdx: next,
      mpv: const MpvStateSnapshot(),
      clearAdDebug: true,
      clearLastProbe: true,
    );
    showToast('即将播放：${ep.title}', 2600);
    Future.delayed(const Duration(milliseconds: 800), () {
      if (mounted && state.playerOpen && _playToken == tokenBefore) {
        unawaited(playEpisode(ep.url, resumeAt: 0));
      }
    });
  }

  void saveHistory({bool force = false}) {
    if (!state.playerOpen) return;
    final detail = state.currentDetail;
    final cur =
        _activePlayItem(detail, state.currentSourceIdx, state.currentEpIdx);
    if (detail == null || cur == null) return;
    final source = cur.source;
    final ep = cur.episode;

    final now = DateTime.now();
    if (!force && now.difference(_lastHistorySave) < const Duration(seconds: 8)) {
      return;
    }
    _lastHistorySave = now;

    var pos = state.mpv.position;
    if (pos > 1) {
      _lastGoodPos = pos;
    } else if (_lastGoodPos > 1) {
      pos = _lastGoodPos;
    }

    TvboxDb.saveHistory(
      siteKey: detail.siteKey,
      vodId: detail.vodId,
      vodName: detail.vodName,
      vodPic: detail.vodPic,
      vodYear: detail.year,
      source: source.sourceName,
      epName: ep.title,
      epIndex: state.currentEpIdx,
      epUrl: ep.url,
      position: pos,
      duration: state.mpv.duration,
    );
  }

  Future<void> pauseCurrentPlayback() async {
    try {
      saveHistory(force: true);
    } catch (_) {}
    await mpvService.pause();
    state = state.copyWith(
      mpv: MpvStateSnapshot(
        running: state.mpv.running,
        position: state.mpv.position,
        rawPosition: state.mpv.rawPosition,
        duration: state.mpv.duration,
        paused: true,
        volume: state.mpv.volume,
        muted: state.mpv.muted,
        ended: state.mpv.ended,
        idle: state.mpv.idle,
        eof: state.mpv.eof,
        width: state.mpv.width,
        height: state.mpv.height,
        cacheSpeed: state.mpv.cacheSpeed,
        cacheDuration: state.mpv.cacheDuration,
        speed: state.mpv.speed,
      ),
    );
  }

  Future<void> closePlayer() async {
    saveHistory(force: true);
    _detailSeq++;
    _playToken++;
    _allSourcesSeq++;
    _tailSkipTimer?.cancel();
    _tailSkipTimer = null;
    _stopMpvPolling();
    _lastGoodPos = 0;
    _eofHandled = false;
    _sawProgress = false;
    _resetFailoverSession();
    unawaited(modalBridge.closeModal());
    await mpvService.hideControls();
    await mpvService.stop();

    final keepFullscreen = _wasFullscreenBeforePlayer;
    _wasFullscreenBeforePlayer = false;
    if (state.isFullscreen && !keepFullscreen) {
      await setFullscreen(false);
    }

    final shouldReloadHome = state.listMode == ListMode.category &&
        _homeSiteKey != null &&
        state.activeSiteKey.isNotEmpty &&
        _homeSiteKey != state.activeSiteKey;

    state = state.copyWith(
      playerOpen: false,
      isFullscreen: keepFullscreen ? state.isFullscreen : false,
      clearCurrentDetail: true,
      currentSourceIdx: 0,
      currentEpIdx: 0,
      mpv: const MpvStateSnapshot(),
      tracks: const [],
      currentSubId: 'no',
      currentAudioId: '',
      mpvMeta: const MpvMetaSnapshot(),
      clearAdDebug: true,
      clearLastProbe: true,
      adHitIndex: -1,
      adSkipLocked: false,
    );

    if (shouldReloadHome) {
      await loadHome();
    } else if (state.listMode == ListMode.history) {
      showHistory();
    }
  }

  Future<void> setFullscreen(bool on, {bool silent = false}) async {
    try {
      final res = await _fullscreenChannel.invokeMethod<bool>(
            'setFullScreen',
            {'isFullScreen': on},
          ) ??
          on;
      state = state.copyWith(isFullscreen: res);
      if (!silent) {
        showToast(res ? '已全屏（按 F11 或 Esc 退出）' : '已退出全屏', 1500);
      }
    } catch (_) {
      await windowManager.setFullScreen(on);
      state = state.copyWith(isFullscreen: on);
    }
  }

  Future<void> toggleFullscreen() => setFullscreen(!state.isFullscreen);

  void setLaunchFullscreen(bool on) {
    if (on == state.launchFullscreen) return;
    _prefs.setString('tvbox_launch_fullscreen', on ? '1' : '0');
    state = state.copyWith(launchFullscreen: on);
    showToast(on ? '已开启程序启动全屏（下次启动生效）' : '已关闭程序启动全屏', 2000);
  }

  Future<void> toggleAlwaysOnTop() async {
    final next = !state.alwaysOnTop;
    BossKeyService.keepAlwaysOnTop = next;
    try {
      await windowManager.setAlwaysOnTop(next);
    } catch (_) {}
    state = state.copyWith(alwaysOnTop: next);
    showToast(next ? '窗口已置顶' : '已取消窗口置顶', 1400);
  }

  Future<void> seekBy(double delta) async {
    final d = state.mpv.duration;
    final cur = state.mpv.position;
    var target = cur + delta;
    if (d > 0) {
      target = target.clamp(0.0, (d - 1).clamp(0.0, d));
    } else {
      target = target < 0 ? 0.0 : target;
    }
    await mpvService.seekAbsolute(target);
    showToast(delta > 0 ? '快进 ${delta.round()} 秒' : '后退 ${delta.abs().round()} 秒', 1200);
  }

  Future<void> reloadCurrentEpisode() async {
    final cur = _activePlayItem(
        state.currentDetail, state.currentSourceIdx, state.currentEpIdx);
    if (cur == null) return;
    _playOpenAt = null;
    _sawVideoFrame = false;
    _failoverInFlight = false;
    final ep = cur.episode;
    final at = state.mpv.position > 0 ? state.mpv.position : 0.0;
    showToast(
      at > 1 ? '正在从 ${fmtTime(at)} 重新加载…' : '正在重新加载当前集…',
      2500,
    );
    await playEpisode(ep.url, resumeAt: at);
  }

  void toggleCurrentFavorite() {
    final detail = state.currentDetail;
    if (detail == null) return;
    toggleDetailFavorite(detail);
  }

  /* ==================== 片头 / 片尾标记 ==================== */

  Future<void> _queueMarkWrite(Future<void> Function() task) {
    _markWriteChain = _markWriteChain.then((_) => task(), onError: (_) => task());
    return _markWriteChain;
  }

  void markIntro() {
    final pos = state.mpv.position;
    final dur = state.mpv.duration;
    if (!(pos > 3)) {
      showToast('位置太靠前，先播到片头结束再按', 3000);
      return;
    }
    if (dur > 0 && dur - pos < 60) {
      showToast('位置太靠后，不像片头', 3000);
      return;
    }
    final intro = (pos * 10).roundToDouble() / 10;
    final next = ShowMark(
      intro: intro,
      outro: state.showMark.outro,
      name: state.currentDetail?.vodName ?? '',
    );
    state = state.copyWith(showMark: next);
    _saveShowMark(next);
    showToast('已记住片头 ${pos.round()} 秒，本片所有集数自动跳过', 3200);
  }

  void markOutro() {
    final dur = state.mpv.duration;
    if (!(dur > 0)) {
      showToast('还没拿到总时长，播一会儿再按', 3000);
      return;
    }
    final pos = state.mpv.position;
    final rem = dur - pos;
    if (!(rem > 5 && rem < 600)) {
      showToast('当前位置不合适（距结尾 ${rem.round()} 秒）', 3000);
      return;
    }
    final outro = (rem * 10).roundToDouble() / 10;
    final next = ShowMark(
      intro: state.showMark.intro,
      outro: outro,
      name: state.currentDetail?.vodName ?? '',
    );
    state = state.copyWith(showMark: next);
    _saveShowMark(next);
    showToast('已记住片尾 ${rem.round()} 秒，播到这里自动下一集', 3200);
  }

  void _saveShowMark(ShowMark mark) {
    final name = state.currentDetail?.vodName ?? '';
    if (name.isEmpty) return;
    _queueMarkWrite(() async {
      TvboxDb.saveShowMark(name, mark.intro, mark.outro);
    });
  }

  void clearShowMark(String which) {
    final name = state.currentDetail?.vodName ?? '';
    if (name.isEmpty) return;
    final next = ShowMark(
      intro: which == 'intro' ? 0 : state.showMark.intro,
      outro: which == 'outro' ? 0 : state.showMark.outro,
      name: name,
    );
    state = state.copyWith(showMark: next);
    _queueMarkWrite(() async {
      if (next.intro == 0 && next.outro == 0) {
        TvboxDb.removeShowMark(name);
      } else {
        TvboxDb.saveShowMark(name, next.intro, next.outro);
      }
    });
    final label = which == 'intro' ? '片头' : '片尾';
    showToast('已清除$label标记', 2200);
  }

  /* ==================== 同片源聚合 ==================== */

  static final RegExp _trailingBracketModifierRe = RegExp(
    r'[\(\[（【]\s*(?:粤语版?|国语版?|国粤双语|粤国双语|双语版?|普通话|中字版?|中文字幕|高清版?|HD|BD|TS|TC|4K|1080P|720P|未删减版?|完整版|修复版|加长版|\d{4})\s*[\)\]）】]\s*$',
    caseSensitive: false,
  );
  static final RegExp _trailingWordModifierRe = RegExp(
    r'(?:[\s\-_·]+)?(?:国粤双语|粤国双语|粤语版|粤语|国语版|国语|普通话|双语版|双语|中字版|中字|未删减版|未删减|完整版|修复版|高清版|高清|1080P|720P|4K|HD|BD)\s*$',
    caseSensitive: false,
  );

  static String _detectTitleLanguageTag(String title) {
    final s = title.trim();
    if (s.isEmpty) return '';
    if (RegExp(r'国粤双语|粤国双语|双语版?').hasMatch(s)) return 'bilingual';
    final hasYue =
        RegExp(r'粤语版?|[\(\[（【]\s*粤\s*[\)\]）】]').hasMatch(s);
    final hasMandarin =
        RegExp(r'国语版?|普通话|[\(\[（【]\s*国\s*[\)\]）】]').hasMatch(s);
    if (hasYue && hasMandarin) return 'bilingual';
    if (hasYue) return 'yue';
    if (hasMandarin) return 'mandarin';
    return '';
  }

  static ({String core, String lang}) _extractTitleSignature(String rawTitle) {
    final cleaned = CmsEngine.cleanTitle(rawTitle);
    final lang = _detectTitleLanguageTag(cleaned);
    var work = cleaned;
    while (true) {
      final before = work;
      work = work
          .replaceAll(_trailingBracketModifierRe, '')
          .replaceAll(_trailingWordModifierRe, '')
          .trim();
      if (work == before) break;
    }
    final strippedCore = normName(work);
    final fullNorm = normName(cleaned);
    return (
      core: strippedCore.isNotEmpty ? strippedCore : fullNorm,
      lang: lang,
    );
  }

  static bool _isSameSourceLangCompatible(String targetLang, String candLang) {
    if (targetLang.isEmpty) {
      return candLang.isEmpty || candLang == 'bilingual';
    }
    if (targetLang == 'bilingual') {
      return candLang.isNotEmpty;
    }
    return candLang == targetLang || candLang == 'bilingual';
  }

  /// 同片源精准匹配：
  /// 1) 优先匹配 `normName` 完全一致的候选片；
  /// 2) 其次仅在剥离白名单版本/语种/年份后缀后主片名 100% 相等且语种不冲突时匹配；
  /// 3) 彻底禁止 `.contains()` 任意子串模糊匹配，避免《千王之王重出江湖粤语》误匹配《重出江湖》。
  static VideoItem? matchSameSourceCandidate(
    List<VideoItem> candidates,
    String targetTitle,
  ) {
    if (candidates.isEmpty) return null;
    final exactTarget = normName(targetTitle);
    if (exactTarget.isEmpty) return null;

    for (final v in candidates) {
      if (normName(v.vodName) == exactTarget) {
        return v;
      }
    }

    final targetSig = _extractTitleSignature(targetTitle);
    if (targetSig.core.isEmpty) return null;

    for (final v in candidates) {
      final candSig = _extractTitleSignature(v.vodName);
      if (candSig.core == targetSig.core &&
          _isSameSourceLangCompatible(targetSig.lang, candSig.lang)) {
        return v;
      }
    }
    return null;
  }

  /// 按测速健康度与响应延迟排序聚合站源，健康且低延迟者靠前。
  List<AggregatedSiteSource> sortAggregatedSources(
    Iterable<AggregatedSiteSource> sources,
  ) {
    final list = sources.toList();
    int rankMs(AggregatedSiteSource s) {
      final ping = state.sitePings[s.siteKey];
      if (ping != null && (!ping.ok || ping.unsupported)) {
        return 900000 + (s.searchMs ?? ping.ms);
      }
      if (s.searchMs != null) return s.searchMs!;
      if (ping != null && ping.ok) return ping.ms;
      return 500000;
    }

    list.sort((a, b) => rankMs(a).compareTo(rankMs(b)));
    return list;
  }

  /// 缓存已知片名对应的全部可用站点，供详情弹窗与播放后同片源聚合直接复用（免二次全站重搜）。
  void primeKnownSameSources(
    String vodName,
    Iterable<AggregatedSiteSource> sources,
  ) {
    final key = normName(vodName);
    if (key.isEmpty) return;
    final cfgId = state.currentConfigId ?? 0;
    final fullKey = '$cfgId|$key';
    final bySite = <String, AggregatedSiteSource>{};
    final prev = _knownSourcesByTitle[fullKey];
    if (prev != null &&
        DateTime.now().difference(prev.at) < const Duration(minutes: 5)) {
      for (final s in prev.list) {
        bySite[s.siteKey] = s;
      }
    }
    for (final s in sources) {
      if (s.siteKey.isEmpty || s.vodId.isEmpty) continue;
      bySite[s.siteKey] = s;
    }
    if (bySite.isEmpty) return;
    _knownSourcesByTitle[fullKey] = (
      at: DateTime.now(),
      list: sortAggregatedSources(bySite.values),
    );
    if (_knownSourcesByTitle.length > 80) {
      _knownSourcesByTitle.remove(_knownSourcesByTitle.keys.first);
    }
  }

  /// 从内存热缓存合并已知片源（同片名索引 / 播放缓存 / 全站搜索缓存），免二次重扫。
  void _mergeCachedSourcesInto(
    Map<String, AggregatedSiteSource> target,
    String vodName,
    int cfgId,
  ) {
    final normTarget = normName(vodName);
    if (normTarget.isEmpty) return;

    final knownHit = _knownSourcesByTitle['$cfgId|$normTarget'];
    if (knownHit != null &&
        DateTime.now().difference(knownHit.at) < const Duration(minutes: 5)) {
      for (final s in knownHit.list) {
        if (s.siteKey.isNotEmpty) target.putIfAbsent(s.siteKey, () => s);
      }
    }
    final srcHit = _sourceCache['v2|$cfgId|$normTarget'];
    if (srcHit != null &&
        DateTime.now().difference(srcHit.at) < const Duration(minutes: 5)) {
      for (final s in srcHit.list) {
        if (s.siteKey.isEmpty) continue;
        target.putIfAbsent(
          s.siteKey,
          () => AggregatedSiteSource(
            siteKey: s.siteKey,
            siteName: s.siteName,
            vodId: s.vodId,
            vodName: s.vodName,
            vodPic: s.pic,
            searchMs: s.ms > 0 ? s.ms : null,
          ),
        );
      }
    }
    for (final entry in _allSearchCache.entries) {
      if (!entry.key.startsWith('$cfgId|') ||
          DateTime.now().difference(entry.value.at) >=
              const Duration(minutes: 3)) {
        continue;
      }
      for (final item in entry.value.list) {
        if (item.matchedSources.isEmpty) continue;
        if (matchSameSourceCandidate([item], vodName) != null) {
          for (final s in item.matchedSources) {
            if (s.siteKey.isNotEmpty) target.putIfAbsent(s.siteKey, () => s);
          }
        }
      }
    }
  }

  /// CMS（16 并发）与虫包（3 并发）分池调度器，避免慢站/虫包拖住快速 CMS 站点。
  Future<void> _runPrioritizedSitePool(
    List<SiteInfo> pending, {
    required Future<void> Function(SiteInfo site) runOne,
    required bool Function() isCanceled,
  }) async {
    final cmsPending = pending.where((s) => !s.isDexSpider).toList();
    final spiderPending = pending.where((s) => s.isDexSpider).toList();
    var cmsCursor = 0;
    var spiderCursor = 0;

    Future<void> cmsWorker() async {
      while (cmsCursor < cmsPending.length) {
        if (isCanceled()) return;
        await runOne(cmsPending[cmsCursor++]);
      }
    }

    Future<void> spiderWorker() async {
      while (spiderCursor < spiderPending.length) {
        if (isCanceled()) return;
        await runOne(spiderPending[spiderCursor++]);
      }
    }

    final jobs = <Future<void>>[];
    if (cmsPending.isNotEmpty) {
      jobs.add(Future.wait(
        List.generate(cmsPending.length.clamp(1, 16), (_) => cmsWorker()),
      ));
    }
    if (spiderPending.isNotEmpty) {
      jobs.add(Future.wait(
        List.generate(spiderPending.length.clamp(1, 3), (_) => spiderWorker()),
      ));
    }
    if (jobs.isNotEmpty) {
      await Future.wait(jobs);
    }
  }

  List<SameSourceResult> _toSameSourceResults(
    Iterable<AggregatedSiteSource> sources, {
    required String fallbackName,
  }) {
    final list = <SameSourceResult>[];
    for (final s in sources) {
      if (s.siteKey.isEmpty || s.vodId.isEmpty) continue;
      final ping = state.sitePings[s.siteKey];
      final ms = s.searchMs ?? ((ping != null && ping.ok) ? ping.ms : 0);
      list.add(SameSourceResult(
        siteKey: s.siteKey,
        siteName: s.siteName.isNotEmpty ? s.siteName : siteNameOf(s.siteKey),
        vodId: s.vodId,
        vodName: s.vodName.isNotEmpty ? s.vodName : fallbackName,
        pic: s.vodPic,
        lines: const [],
        episodes: 0,
        ms: ms,
      ));
    }
    list.sort((a, b) => a.ms.compareTo(b.ms));
    return list;
  }

  /// 详情弹窗轻量同片源发现：先合并内存缓存，再高并发仅搜片名（不提前拉重型详情），流式回填新命中站点。
  Future<List<AggregatedSiteSource>> discoverSiteSourcesForPreview(
    String vodName, {
    List<AggregatedSiteSource> seedSources = const [],
    bool forceNetwork = false,
    void Function(List<AggregatedSiteSource> updated)? onProgress,
    bool Function()? isCanceled,
  }) async {
    final normTarget = normName(vodName);
    if (normTarget.isEmpty) return sortAggregatedSources(seedSources);

    final cfgId = state.currentConfigId ?? 0;
    final bySite = <String, AggregatedSiteSource>{
      for (final s in seedSources)
        if (s.siteKey.isNotEmpty) s.siteKey: s,
    };
    final seedKeys = bySite.keys.toSet();

    if (forceNetwork) {
      // 手动刷新时清除该片名的热缓存，确保全站重扫结果与延迟覆盖旧记录。
      _knownSourcesByTitle.remove('$cfgId|$normTarget');
      _sourceCache.remove('v2|$cfgId|$normTarget');
    } else {
      _mergeCachedSourcesInto(bySite, vodName, cfgId);
      if (bySite.length > seedSources.length) {
        final mergedInitial = sortAggregatedSources(bySite.values);
        primeKnownSameSources(vodName, mergedInitial);
        onProgress?.call(mergedInitial);
      }
    }

    final allSearchable = state.sites
        .where((s) =>
            s.searchable != 0 && (!s.isDexSpider || JvmBridge.installed()))
        .toList();
    final pending = _prioritizeSitesForSearch(
      allSearchable
          .where((s) => forceNetwork
              ? !seedKeys.contains(s.key)
              : !bySite.containsKey(s.key))
          .toList(),
    );

    void persistForceNetworkResult(List<AggregatedSiteSource> finalSorted) {
      if (!forceNetwork) return;
      final freshSame = _toSameSourceResults(finalSorted, fallbackName: vodName);
      _sourceCache['v2|$cfgId|$normTarget'] = (
        at: DateTime.now(),
        list: freshSame,
      );
      if (_sourceCache.length > 200) _sourceCache.remove(_sourceCache.keys.first);
      if (state.currentDetail != null &&
          normName(state.currentDetail!.vodName) == normTarget) {
        state = state.copyWith(
          sameSources: freshSame,
          sameSourcesLoading: false,
          clearSameSourcesError: true,
        );
      }
    }

    if (pending.isEmpty) {
      final sorted = sortAggregatedSources(bySite.values);
      primeKnownSameSources(vodName, sorted);
      persistForceNetworkResult(sorted);
      return sorted;
    }

    var lastEmitAt = DateTime.fromMillisecondsSinceEpoch(0);
    var dirty = false;
    Timer? flushTimer;

    void flushNow() {
      flushTimer?.cancel();
      flushTimer = null;
      if (!dirty || isCanceled?.call() == true) return;
      lastEmitAt = DateTime.now();
      dirty = false;
      onProgress?.call(sortAggregatedSources(bySite.values));
    }

    void emitIfNeeded({bool force = false}) {
      if (!dirty || isCanceled?.call() == true) return;
      final now = DateTime.now();
      if (force ||
          now.difference(lastEmitAt) >= const Duration(milliseconds: 160)) {
        flushNow();
        return;
      }
      flushTimer ??= Timer(const Duration(milliseconds: 160), flushNow);
    }

    Future<void> runOne(SiteInfo site) async {
      if (!mounted || isCanceled?.call() == true) return;
      final t0 = DateTime.now();
      try {
        final candidates = await searchSingleSiteForBatch(site, vodName);
        final elapsed = DateTime.now().difference(t0).inMilliseconds;
        _recordSiteSearchStat(site.key, elapsedMs: elapsed, failed: false);
        if (!mounted || isCanceled?.call() == true) return;
        final match = matchSameSourceCandidate(candidates, vodName);
        if (match == null) return;
        final entry = AggregatedSiteSource(
          siteKey: site.key,
          siteName: site.name,
          vodId: match.vodId,
          vodName: match.vodName.isNotEmpty ? match.vodName : vodName,
          vodPic: match.vodPic,
          vodRemarks: match.vodRemarks,
          searchMs: elapsed,
        );
        if (!seedKeys.contains(site.key)) {
          bySite[site.key] = entry;
          dirty = true;
          emitIfNeeded(force: bySite.length <= 2);
        }
      } catch (_) {
        final elapsed = DateTime.now().difference(t0).inMilliseconds;
        _recordSiteSearchStat(site.key, elapsedMs: elapsed, failed: true);
      }
    }

    try {
      await _runPrioritizedSitePool(
        pending,
        runOne: runOne,
        isCanceled: () => !mounted || isCanceled?.call() == true,
      );
    } finally {
      flushTimer?.cancel();
      flushTimer = null;
    }

    final finalSorted = sortAggregatedSources(bySite.values);
    if (!mounted || isCanceled?.call() == true) return finalSorted;
    primeKnownSameSources(vodName, finalSorted);
    persistForceNetworkResult(finalSorted);
    if (dirty || finalSorted.length != seedSources.length) {
      onProgress?.call(finalSorted);
    }
    return finalSorted;
  }

  Future<void> loadAllSources(String name, String currentSiteKey) async {
    final mySeq = ++_allSourcesSeq;
    final normTarget = normName(name);
    if (normTarget.isEmpty) {
      state = state.copyWith(sameSources: const [], sameSourcesLoading: false);
      return;
    }

    final cfgAtStart = state.currentConfigId ?? 0;
    final cacheKey = 'v2|$cfgAtStart|$normTarget';
    final hit = _sourceCache[cacheKey];
    if (hit != null &&
        DateTime.now().difference(hit.at) < const Duration(minutes: 5)) {
      primeKnownSameSources(
        name,
        hit.list.map((s) => AggregatedSiteSource(
              siteKey: s.siteKey,
              siteName: s.siteName,
              vodId: s.vodId,
              vodName: s.vodName,
              vodPic: s.pic,
              searchMs: s.ms > 0 ? s.ms : null,
            )),
      );
      state = state.copyWith(
        sameSources: hit.list,
        sameSourcesLoading: false,
        clearSameSourcesError: true,
      );
      return;
    }

    final sites = state.sites
        .where((s) =>
            s.searchable != 0 && (!s.isDexSpider || JvmBridge.installed()))
        .toList();
    if (sites.isEmpty) {
      state = state.copyWith(sameSources: const [], sameSourcesLoading: false);
      return;
    }

    bool isStale() =>
        !mounted ||
        mySeq != _allSourcesSeq ||
        (state.currentDetail != null &&
            normName(state.currentDetail!.vodName) != normTarget);

    final cachedAggregated = <String, AggregatedSiteSource>{};
    _mergeCachedSourcesInto(cachedAggregated, name, cfgAtStart);

    final bySite = <String, SameSourceResult>{
      for (final s in _toSameSourceResults(
        cachedAggregated.values,
        fallbackName: name,
      ))
        s.siteKey: s,
    };

    List<SameSourceResult> buildSortedResults() {
      final list = bySite.values.toList();
      list.sort((a, b) => a.ms.compareTo(b.ms));
      return list;
    }

    final pending = _prioritizeSitesForSearch(
      sites.where((s) => !bySite.containsKey(s.key)).toList(),
    );

    if (pending.isEmpty) {
      final finalResults = buildSortedResults();
      _sourceCache[cacheKey] = (at: DateTime.now(), list: finalResults);
      if (_sourceCache.length > 200) _sourceCache.remove(_sourceCache.keys.first);
      if (isStale()) return;
      state = state.copyWith(
        sameSources: finalResults,
        sameSourcesLoading: false,
        clearSameSourcesError: true,
      );
      return;
    }

    state = state.copyWith(
      sameSources: bySite.isNotEmpty ? buildSortedResults() : const [],
      sameSourcesLoading: true,
      clearSameSourcesError: true,
    );

    var lastEmitAt = DateTime.fromMillisecondsSinceEpoch(0);
    var dirty = false;
    Timer? flushTimer;

    void flushNow() {
      flushTimer?.cancel();
      flushTimer = null;
      if (!dirty || isStale()) return;
      lastEmitAt = DateTime.now();
      dirty = false;
      state = state.copyWith(
        sameSources: buildSortedResults(),
        sameSourcesLoading: true,
      );
    }

    void emitIfNeeded({bool force = false}) {
      if (!dirty || isStale()) return;
      final now = DateTime.now();
      if (force ||
          now.difference(lastEmitAt) >= const Duration(milliseconds: 160)) {
        flushNow();
        return;
      }
      flushTimer ??= Timer(const Duration(milliseconds: 160), flushNow);
    }

    Future<void> runOne(SiteInfo site) async {
      if (isStale()) return;
      final t0 = DateTime.now();
      try {
        final candidates = site.isDexSpider
            ? await SpiderEngine.search(
                    site, name, 1, site.effectiveJar(state.spiderJar), 12000, 1)
                .timeout(const Duration(seconds: 12))
            : await CmsEngine.search(site, name, 1, true)
                .timeout(const Duration(seconds: 6));
        final elapsed = DateTime.now().difference(t0).inMilliseconds;
        _recordSiteSearchStat(site.key, elapsedMs: elapsed, failed: false);
        if (isStale()) return;
        final match = matchSameSourceCandidate(candidates, name);
        if (match == null) return;
        bySite[site.key] = SameSourceResult(
          siteKey: site.key,
          siteName: site.name,
          vodId: match.vodId,
          vodName: match.vodName.isNotEmpty ? match.vodName : name,
          pic: match.vodPic,
          lines: const [],
          episodes: 0,
          ms: elapsed,
        );
        dirty = true;
        emitIfNeeded(force: bySite.length <= 2);
      } catch (_) {
        final elapsed = DateTime.now().difference(t0).inMilliseconds;
        _recordSiteSearchStat(site.key, elapsedMs: elapsed, failed: true);
      }
    }

    try {
      await _runPrioritizedSitePool(
        pending,
        runOne: runOne,
        isCanceled: isStale,
      );
    } finally {
      flushTimer?.cancel();
      flushTimer = null;
    }

    if (isStale()) return;

    final finalResults = buildSortedResults();
    _sourceCache[cacheKey] = (at: DateTime.now(), list: finalResults);
    if (_sourceCache.length > 200) _sourceCache.remove(_sourceCache.keys.first);
    primeKnownSameSources(
      name,
      finalResults.map((s) => AggregatedSiteSource(
            siteKey: s.siteKey,
            siteName: s.siteName,
            vodId: s.vodId,
            vodName: s.vodName,
            vodPic: s.pic,
            searchMs: s.ms > 0 ? s.ms : null,
          )),
    );

    state = state.copyWith(
      sameSources: finalResults,
      sameSourcesLoading: false,
    );
  }

  void switchToSameSource(SameSourceResult item) {
    final keepEp = state.currentEpIdx;
    final keepPos = state.mpv.position;
    showToast('正在切换到 ${item.siteName}…', 3000);
    unawaited(openDetail(
      item.vodId,
      siteKey: item.siteKey,
      targetEpIdx: keepEp,
      targetPos: keepPos,
      vodName: item.vodName,
    ));
  }

  /* ==================== 播放设置 / 调试 / 轨道 / 外部播放器 ==================== */

  Future<void> _reloadActiveEpisodeWithLabel(String prefix) async {
    final cur = _activePlayItem(
        state.currentDetail, state.currentSourceIdx, state.currentEpIdx);
    if (!state.playerOpen || cur == null) {
      showToast(prefix, 2500);
      return;
    }
    final resumePos = resolveActivePlaybackPosition(
      currentPos: state.mpv.position,
      lastGoodPos: _lastGoodPos,
    );
    saveHistory(force: true);
    showToast(
      resumePos > 1
          ? '$prefix（从 ${fmtTime(resumePos)} 重载当前集）'
          : '$prefix（正在重载当前集）',
      3200,
    );
    await playEpisode(cur.episode.url, resumeAt: resumePos);
  }

  Future<void> toggleAdFilter(bool on) async {
    if (on == state.adFilterEnabled) return;
    _prefs.setString('tvbox_adfilter', on ? '1' : '0');
    state = state.copyWith(adFilterEnabled: on);
    await _reloadActiveEpisodeWithLabel(
      on ? '已开启广告拦截' : '已关闭广告拦截（使用源原始列表）',
    );
  }

  Future<void> changeAdMode(String mode) async {
    final m = mode == 'cut' ? 'cut' : 'skip';
    if (m == state.adMode) return;
    _prefs.setString('tvbox_admode', m);
    state = state.copyWith(adMode: m);
    if (!state.adFilterEnabled) {
      showToast(
        m == 'cut' ? '已设为「剪辑」模式（开启广告拦截后生效）' : '已设为「跳过」模式（开启广告拦截后生效）',
        2800,
      );
      return;
    }
    await _reloadActiveEpisodeWithLabel(
      m == 'cut' ? '已切到「剪辑」模式' : '已切到「跳过」模式',
    );
  }

  void toggleAdDebug([bool? force]) {
    final next = force ?? !state.adDebugVisible;
    _prefs.setString('tvbox_addebug', next ? '1' : '0');
    state = state.copyWith(adDebugVisible: next);
    if (next) {
      _startMpvMetaTimer();
      _updateAdHitDebug(state.mpv.position);
      if (!state.playerOpen) {
        showToast('调试面板将在播放时显示广告区间', 2200);
      }
    } else {
      _stopMpvMetaTimer();
    }
  }

  Future<void> _refreshMpvMetaOnce() async {
    final meta = await mpvService.readProps();
    if (!mounted) return;
    if (meta != state.mpvMeta) {
      state = state.copyWith(mpvMeta: meta);
    }
  }

  void _startMpvMetaTimer() {
    _mpvMetaTimer?.cancel();
    unawaited(_refreshMpvMetaOnce());
    _mpvMetaTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(_refreshMpvMetaOnce()),
    );
  }

  void _stopMpvMetaTimer() {
    _mpvMetaTimer?.cancel();
    _mpvMetaTimer = null;
  }

  void toggleOsd() {
    final next = !state.osdVisible;
    _prefs.setString('tvbox_osd', next ? '1' : '0');
    state = state.copyWith(osdVisible: next);
    if (next) unawaited(_refreshMpvMetaOnce());
    showToast(next ? '已显示信息层（再按 i 关闭）' : '已关闭信息层', 1800);
  }

  void saveAutoNext(bool on) {
    _prefs.setString('tvbox_autonext', on ? '1' : '0');
    state = state.copyWith(autoNextEnabled: on);
    if (on) showToast('已开启自动连播', 1600);
  }

  void toggleAutoSwitchSource(bool on) {
    if (on == state.autoSwitchSourceEnabled) return;
    _prefs.setString('tvbox_autoswitch', on ? '1' : '0');
    state = state.copyWith(autoSwitchSourceEnabled: on);
    showToast(on ? '已开启异常自动换源' : '已关闭异常自动换源', 2200);
  }

  void saveCacheLevel(int secs) {
    final normalized = AppState.normalizeCacheSecs(secs);
    _prefs.setString('tvbox_cache', '$normalized');
    state = state.copyWith(cacheSecs: normalized);
    showToast('缓冲已设为 $normalized 秒（重新打开该集生效）', 2500);
  }

  Future<void> saveHwdecMode(String mode) async {
    if (mode == state.hwdecMode) return;
    _prefs.setString('tvbox_hwdec', mode);
    state = state.copyWith(hwdecMode: mode);
    const labels = {'auto': '自动（优先硬解）', 'hw': '强制硬解', 'sw': '软解（CPU）'};
    final label = labels[mode] ?? mode;
    await mpvService.setHwdecMode(mode);
    await _reloadActiveEpisodeWithLabel('解码方式：$label');
  }

  Future<void> saveVideoAspect(String mode, {bool toast = true}) async {
    final normalized = AppState.normalizeVideoAspect(mode);
    _prefs.setString('tvbox_video_aspect', normalized);
    if (state.videoAspect != normalized) {
      state = state.copyWith(videoAspect: normalized);
    }
    await mpvService.setAspectMode(normalized);
    if (toast) {
      showToast('画面比例：${AppState.videoAspectLabel(normalized)}', 1400);
    }
  }

  @override
  Future<void> openExternalUrl(String url) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  Future<void> openNativeModal(
    String kind, {
    Map<String, dynamic> payload = const {},
    required double width,
    required double height,
    required double dpr,
    bool scrim = true,
    String anchor = 'center',
  }) {
    return modalBridge.openModal(
      kind: kind,
      payload: payload,
      width: width,
      height: height,
      dpr: dpr,
      scrim: scrim,
      anchor: anchor,
    );
  }

  Future<void> closeNativeModal() => modalBridge.closeModal();

  Future<void> refreshTracks() async {
    final res = await mpvService.getTracks();
    if (!mounted) return;
    if (listEquals(state.tracks, res.list) &&
        state.currentSubId == res.sid &&
        state.currentAudioId == res.aid) {
      return;
    }
    state = state.copyWith(
      tracks: res.list,
      currentSubId: res.sid,
      currentAudioId: res.aid,
    );
  }

  Future<void> changeSubTrack(String id) async {
    await mpvService.setSubtitleTrack(id);
    state = state.copyWith(currentSubId: id);
    showToast(id == 'no' ? '已关闭字幕' : '已切换字幕', 1800);
  }

  Future<void> changeAudioTrack(String id) async {
    await mpvService.setAudioTrack(id);
    state = state.copyWith(currentAudioId: id);
    showToast('已切换音轨', 1800);
  }

  Future<void> addExternalSubtitle(String path) async {
    await mpvService.addExternalSubtitle(path);
    showToast('外挂字幕已加载', 2000);
    Future.delayed(const Duration(milliseconds: 600), () {
      if (mounted && state.playerOpen) unawaited(refreshTracks());
    });
  }

  void setExternalPlayer(String id) {
    _prefs.setString('tvbox_player', id);
    state = state.copyWith(selectedExternalPlayerId: id);
  }

  Future<void> playWithExternalPlayer() async {
    final detail = state.currentDetail;
    final cur =
        _activePlayItem(detail, state.currentSourceIdx, state.currentEpIdx);
    if (detail == null || cur == null) return;
    final ep = cur.episode;
    final curPos = state.mpv.position;

    if (state.isFullscreen) {
      await setFullscreen(false);
    }
    await pauseCurrentPlayback();

    var playUrl = ep.url;
    if (!_directMediaRe.hasMatch(playUrl)) {
      showToast('正在解析播放地址…', 8000);
      try {
        playUrl = await LocalHttpServer.resolveMediaUrl(playUrl);
      } catch (e) {
        showToast('该源无法解析出直链：$e，建议换个源', 6000);
        return;
      }
    }

    showToast('正在唤起外部播放器...', 4000);
    try {
      final res = await PlayerLauncher.play(
        playUrl,
        title: '${detail.vodName} - ${ep.title}',
        playerId: state.selectedExternalPlayerId,
        startAt: curPos,
      );
      if (res.hasUi) {
        showToast('已用 ${res.player} 打开（已停止应用内播放）', 3000);
      } else {
        showToast('${res.player} 没有控制条，快捷键：空格 暂停 / ←→ 快进 / f 全屏 / q 退出', 6000);
      }
    } catch (e) {
      showToast('唤起失败：$e', 5000);
    }
  }

  /* ==================== 更新 / JVM / 缓存清理 / 摸鱼键 ==================== */

  String get skippedUpdateVersion => _prefs.getString('tvbox_upd_seen') ?? '';

  static bool shouldShowUpdateBadge({
    required UpdateStatusSnapshot status,
    required String skippedVersion,
  }) {
    return status.hasUpdate &&
        status.downloaded == null &&
        !status.downloading &&
        status.latest?.version != skippedVersion;
  }

  static bool shouldAutoPromptUpdate({
    required bool popupEnabled,
    required bool playerOpen,
    required UpdateStatusSnapshot status,
    required String skippedVersion,
    required String sessionPromptedVersion,
  }) {
    final ver = status.latest?.version ?? '';
    return popupEnabled &&
        !playerOpen &&
        status.hasUpdate &&
        ver.isNotEmpty &&
        ver != skippedVersion &&
        ver != sessionPromptedVersion;
  }

  void setUpdatePopupEnabled(bool enabled) {
    _prefs.setString('tvbox_upd_popup', enabled ? '1' : '0');
    state = state.copyWith(updatePopupEnabled: enabled);
  }

  bool consumeShouldShowUpdatePopup() {
    final upd = state.updateStatus;
    if (!shouldAutoPromptUpdate(
      popupEnabled: state.updatePopupEnabled,
      playerOpen: state.playerOpen,
      status: upd,
      skippedVersion: skippedUpdateVersion,
      sessionPromptedVersion: _sessionPromptedUpdateVersion,
    )) {
      return false;
    }
    _sessionPromptedUpdateVersion = upd.latest!.version;
    return true;
  }

  Future<void> _startupUpdateCheck() async {
    final s = await AppUpdater.check(force: true);
    if (!mounted) return;
    _syncUpdateBadge(s);
    if (s.hasUpdate && s.latest != null && !state.updatePopupEnabled) {
      final ver = s.latest!.version;
      if (skippedUpdateVersion != ver && _sessionToastUpdateVersion != ver) {
        _sessionToastUpdateVersion = ver;
        showToast('发现新版本 v$ver，可在顶栏「管理 → 版本更新」一键更新', 7000);
      }
    }
  }

  void _syncUpdateBadge(UpdateStatusSnapshot s) {
    final badge = shouldShowUpdateBadge(
      status: s,
      skippedVersion: skippedUpdateVersion,
    );
    state = state.copyWith(updateStatus: s, hasUpdateBadge: badge);
  }

  Future<UpdateStatusSnapshot> refreshUpdateStatus({bool force = false}) async {
    var s = AppUpdater.status();
    final stale = s.lastCheck == 0 ||
        (DateTime.now().millisecondsSinceEpoch - s.lastCheck > 120000);
    if (force || (!s.checking && (s.latest == null && s.error.isEmpty || stale))) {
      s = await AppUpdater.check(force: force);
    }
    if (mounted) _syncUpdateBadge(s);
    return s;
  }

  void skipUpdateVersion() {
    final v = state.updateStatus.latest?.version;
    if (v == null || v.isEmpty) return;
    _prefs.setString('tvbox_upd_seen', v);
    _sessionPromptedUpdateVersion = v;
    state = state.copyWith(hasUpdateBadge: false);
    showToast('已忽略 v$v，之后可在「管理 → 版本更新」里手动更新', 5000);
  }

  Future<void> startUpdateDownload() async {
    showToast('开始下载新版本…', 3000);
    unawaited(
      AppUpdater.download().then((s) {
        if (!mounted) return;
        _syncUpdateBadge(s);
        if (s.error.isNotEmpty) {
          showToast('下载失败：${s.error}', 6000);
        } else if (s.downloaded != null) {
          showToast('新版本下载完成', 3500);
        }
      }).catchError((Object e) {
        if (mounted) showToast('下载失败：$e', 6000);
      }),
    );
    _updDownloadTimer?.cancel();
    _updDownloadTimer = Timer.periodic(const Duration(milliseconds: 300), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      final s = AppUpdater.status();
      if (s != state.updateStatus) {
        state = state.copyWith(updateStatus: s);
      }
      if (!s.downloading) t.cancel();
    });
  }

  Future<bool> applyUpdate() async {
    try {
      final r = await AppUpdater.apply();
      if (!mounted) return false;
      if (r.action == 'installer') {
        showToast('安装程序即将弹出，按提示完成安装，装完会自动启动新版本', 8000);
        Future.delayed(const Duration(milliseconds: 1200), () async {
          try {
            saveHistory(force: true);
            await WindowStateService.saveNow();
            await mpvService.dispose();
          } catch (_) {}
          JvmBridge.stop();
          try {
            await LocalHttpServer.stop();
          } catch (_) {}
          TvboxDb.close();
          exit(0);
        });
      } else {
        showToast('已打开 data\\updates 文件夹：请把 zip 解压覆盖当前程序目录，然后重新打开', 10000);
      }
      return true;
    } catch (e) {
      if (mounted) {
        _syncUpdateBadge(AppUpdater.status());
        showToast('应用更新失败：$e', 5000);
      }
      return false;
    }
  }

  ({int removed, int bytes}) cleanUpdateCache() {
    final r = AppUpdater.cleanCache();
    final s = AppUpdater.status();
    if (mounted) _syncUpdateBadge(s);
    showToast(
      '已清理 ${r.removed} 个安装包，释放 ${(r.bytes / 1048576).round()} MB',
      4000,
    );
    return r;
  }

  Future<void> restartJvm() async {
    showToast('正在重启 JVM 站源服务…', 2500);
    try {
      SpiderJarResolver.clearMemoryCache();
      JvmBridge.stop();
      await Future.delayed(const Duration(milliseconds: 500));
      await JvmBridge.ensureStarted();
      showToast('站源服务已重启', 2500);
    } catch (e) {
      showToast('重启失败：$e', 5000);
    }
    _refreshJvmStatusOnly();
  }

  ({int sizeBytes, double sizeMB, String path}) getAppCacheInfo() =>
      CacheCleaner.getCacheInfo();

  double cleanAppCacheNow() {
    SpiderJarResolver.clearMemoryCache();
    _douban.clearCache();
    final r = CacheCleaner.cleanCache();
    showToast('🧹 已清理 ${r.freedMB} MB 缓存空间');
    return r.freedMB;
  }

  Future<({int removedFiles, int freedBytes, int remainingBytes})>
      prunePosterCache() => PosterDiskCache.instance.prune(
            maxAgeDays: state.posterCacheMaxDays,
            maxSizeMb: state.posterCacheMaxMb,
          );

  Future<void> setPosterCacheMaxDays(int days) async {
    final normalized = days.clamp(0, 3650);
    await _prefs.setString('tvbox_poster_cache_days', '$normalized');
    state = state.copyWith(posterCacheMaxDays: normalized);
    final res = await prunePosterCache();
    final freedHint = res.removedFiles > 0
        ? '（已自动清理 ${res.removedFiles} 张过期海报）'
        : '';
    showToast(
      normalized == 0
          ? '海报缓存保留天数：不限'
          : '海报缓存保留天数：$normalized 天$freedHint',
      2600,
    );
  }

  Future<void> setPosterCacheMaxMb(int mb) async {
    final normalized = mb.clamp(0, 51200);
    await _prefs.setString('tvbox_poster_cache_max_mb', '$normalized');
    state = state.copyWith(posterCacheMaxMb: normalized);
    final res = await prunePosterCache();
    final freedHint = res.removedFiles > 0
        ? '（已自动释放 ${(res.freedBytes / 1024 / 1024).toStringAsFixed(1)} MB）'
        : '';
    showToast(
      normalized == 0
          ? '海报缓存上限：不限'
          : '海报缓存上限：${normalized >= 1024 && normalized % 1024 == 0 ? '${normalized ~/ 1024} GB' : '$normalized MB'}$freedHint',
      2600,
    );
  }

  /// 由全局控制器持有生命周期回调，避免管理弹窗关闭销毁 `ref` 后中断后台分类扫描。
  void startCatScan(String mode) {
    final cfgId = state.currentConfigId;
    if (cfgId == null) return;
    unawaited(CategoryScanner.scanConfigCategories(
      configId: cfgId,
      sites: state.sites,
      activeSiteKey: state.activeSiteKey,
      currentConfigId: () => state.currentConfigId,
      mode: mode,
      forceClear: mode == 'all',
    ));
  }

  static bool shouldAutoPromptBossKeyConflict({
    required bool playerOpen,
    required bool bossKeyRegistered,
    required String? bossKeyError,
    required bool sessionPrompted,
  }) {
    return !sessionPrompted &&
        !playerOpen &&
        !bossKeyRegistered &&
        bossKeyError != null &&
        bossKeyError.isNotEmpty;
  }

  bool consumeShouldShowBossKeyConflictPopup() {
    if (!shouldAutoPromptBossKeyConflict(
      playerOpen: state.playerOpen,
      bossKeyRegistered: state.bossKeyRegistered,
      bossKeyError: state.bossKeyError,
      sessionPrompted: _sessionPromptedBossKeyConflict,
    )) {
      return false;
    }
    _sessionPromptedBossKeyConflict = true;
    return true;
  }

  void syncBossKeyState() {
    final err = BossKeyService.lastError;
    final registered = BossKeyService.enabled
        ? (BossKeyService.isRegistered || err == null)
        : true;
    state = state.copyWith(
      bossKeyShortcut: BossKeyService.currentShortcut,
      bossKeyRegistered: registered,
      bossKeyError: err,
      clearBossKeyError: err == null,
    );
  }

  Future<bool> ensureBossKeyRegistered() async {
    final ok = await BossKeyService.setEnabledTemporary(true);
    syncBossKeyState();
    return ok;
  }

  Future<({bool ok, String? error, String shortcut})> updateBossKey(
      String shortcut) async {
    final r = await BossKeyService.setBossKey(shortcut);
    syncBossKeyState();
    return r;
  }

  static String fmtTime(double t) {
    if (!t.isFinite || t < 0) return '0:00';
    final sec = t.floor();
    final h = sec ~/ 3600;
    final m = (sec % 3600) ~/ 60;
    final s = sec % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  static String fmtAd(double t) {
    final total = ((t < 0 ? 0.0 : t) * 10).round() / 10;
    final m = total ~/ 60;
    final s = total - m * 60;
    return '$m:${s < 10 ? '0' : ''}${s.toStringAsFixed(1)}';
  }
}
