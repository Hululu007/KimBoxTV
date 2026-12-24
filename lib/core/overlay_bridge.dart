import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app_controller.dart';
import 'jvm_bridge.dart';
import 'modal_actions.dart';
import 'models.dart';
import 'mpv_player_service.dart';
import 'updater.dart';

/// Pure serialization helpers between the main `AppController` isolate and the
/// `overlayMain` native modal isolate over `kimbox/overlay_bridge`.
class OverlayBridgeCodec {
  OverlayBridgeCodec._();

  static Map<String, dynamic> encodeAggregatedSource(AggregatedSiteSource s) =>
      {
        'siteKey': s.siteKey,
        'siteName': s.siteName,
        'vodId': s.vodId,
        'vodName': s.vodName,
        'vodPic': s.vodPic,
        'vodRemarks': s.vodRemarks,
        'vodYear': s.vodYear,
        if (s.searchMs != null) 'searchMs': s.searchMs,
      };

  static AggregatedSiteSource decodeAggregatedSource(Map<String, dynamic> m) =>
      AggregatedSiteSource(
        siteKey: (m['siteKey'] ?? '').toString(),
        siteName: (m['siteName'] ?? '').toString(),
        vodId: (m['vodId'] ?? '').toString(),
        vodName: (m['vodName'] ?? '').toString(),
        vodPic: (m['vodPic'] ?? '').toString(),
        vodRemarks: (m['vodRemarks'] ?? '').toString(),
        vodYear: (m['vodYear'] ?? '').toString(),
        searchMs: (m['searchMs'] as num?)?.toInt(),
      );

  static Map<String, dynamic> encodeVideoItem(VideoItem item) => {
        'vodId': item.vodId,
        'vodName': item.vodName,
        'vodPic': item.vodPic,
        'vodRemarks': item.vodRemarks,
        'vodYear': item.vodYear,
        'doubanScore': item.doubanScore,
        'typeName': item.typeName,
        'siteKey': item.siteKey,
        'siteName': item.siteName,
        'sources': item.sources,
        'matchedSources':
            item.matchedSources.map(encodeAggregatedSource).toList(),
        'position': item.position,
        'duration': item.duration,
        'faved': item.faved,
      };

  static VideoItem decodeVideoItem(Map<String, dynamic> m) => VideoItem(
        vodId: (m['vodId'] ?? '').toString(),
        vodName: (m['vodName'] ?? '').toString(),
        vodPic: (m['vodPic'] ?? '').toString(),
        vodRemarks: (m['vodRemarks'] ?? '').toString(),
        vodYear: (m['vodYear'] ?? '').toString(),
        doubanScore: (m['doubanScore'] ?? '').toString(),
        typeName: (m['typeName'] ?? '').toString(),
        siteKey: m['siteKey']?.toString(),
        siteName: m['siteName']?.toString(),
        sources: (m['sources'] as num?)?.toInt() ?? 1,
        matchedSources: ((m['matchedSources'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => decodeAggregatedSource(Map<String, dynamic>.from(e)))
            .toList(),
        position: (m['position'] as num?)?.toDouble() ?? 0,
        duration: (m['duration'] as num?)?.toDouble() ?? 0,
        faved: m['faved'] == true,
      );

  static Map<String, dynamic> encodeHistory(HistoryItem h) => {
        'site_key': h.siteKey,
        'vod_id': h.vodId,
        'vod_name': h.vodName,
        'vod_pic': h.vodPic,
        'vod_year': h.vodYear,
        'source': h.source,
        'ep_name': h.epName,
        'ep_index': h.epIndex,
        'ep_url': h.epUrl,
        'position': h.position,
        'duration': h.duration,
        'updated_at': h.updatedAt,
      };

  static Map<String, dynamic> encodeDetail(VideoDetail d) => {
        'vodId': d.vodId,
        'vodName': d.vodName,
        'vodPic': d.vodPic,
        'vodRemarks': d.vodRemarks,
        'typeName': d.typeName,
        'content': d.content,
        'director': d.director,
        'actor': d.actor,
        'year': d.year,
        'area': d.area,
        'spider': d.spider,
        'siteKey': d.siteKey,
        'favorited': d.favorited,
        if (d.history != null) 'history': encodeHistory(d.history!),
        'playSources': d.playSources
            .map((ps) => {
                  'sourceName': ps.sourceName,
                  'flag': ps.flag,
                  'episodes': ps.episodes
                      .map((e) => {'title': e.title, 'url': e.url})
                      .toList(),
                })
            .toList(),
      };

  static VideoDetail decodeDetail(Map<String, dynamic> m) => VideoDetail(
        vodId: (m['vodId'] ?? '').toString(),
        vodName: (m['vodName'] ?? '').toString(),
        vodPic: (m['vodPic'] ?? '').toString(),
        vodRemarks: (m['vodRemarks'] ?? '').toString(),
        typeName: (m['typeName'] ?? '').toString(),
        content: (m['content'] ?? '').toString(),
        director: (m['director'] ?? '').toString(),
        actor: (m['actor'] ?? '').toString(),
        year: (m['year'] ?? '').toString(),
        area: (m['area'] ?? '').toString(),
        spider: m['spider'] == true,
        siteKey: (m['siteKey'] ?? '').toString(),
        favorited: m['favorited'] == true,
        history: m['history'] is Map
            ? HistoryItem.fromMap(Map<String, dynamic>.from(m['history'] as Map))
            : null,
        playSources: ((m['playSources'] as List?) ?? const [])
            .whereType<Map>()
            .map((ps) => PlaySource(
                  sourceName: (ps['sourceName'] ?? '').toString(),
                  flag: (ps['flag'] ?? '').toString(),
                  episodes: ((ps['episodes'] as List?) ?? const [])
                      .whereType<Map>()
                      .map((ep) => Episode(
                            title: (ep['title'] ?? '').toString(),
                            url: (ep['url'] ?? '').toString(),
                          ))
                      .toList(),
                ))
            .toList(),
      );

  static Map<String, dynamic> encodeAdDebug(AdDebugSnapshot d) => {
        'title': d.title,
        'siteName': d.siteName,
        'sourceName': d.sourceName,
        'url': d.url,
        'playUrl': d.playUrl,
        'proxy': d.proxy,
        'duration': d.duration,
        'sourceDuration': d.sourceDuration,
        'mode': d.mode,
        'wantCut': d.wantCut,
        'cut': d.cut,
        'removed': d.removed,
        'resumeAt': d.resumeAt,
        'resumeAdjusted': d.resumeAdjusted,
        'ranges': d.ranges
            .map((r) => {
                  'start': r.start,
                  'end': r.end,
                  'target': r.target,
                  'isTail': r.isTail,
                })
            .toList(),
        'chunks': d.chunks
            .map((c) => {'d': c.d, 'n': c.n, 'ad': c.ad})
            .toList(),
        'cuts': d.cuts
            .map((c) => {'start': c.start, 'end': c.end, 'segments': c.segments})
            .toList(),
      };

  static AdDebugSnapshot decodeAdDebug(Map<String, dynamic> m) =>
      AdDebugSnapshot(
        title: (m['title'] ?? '').toString(),
        siteName: (m['siteName'] ?? '').toString(),
        sourceName: (m['sourceName'] ?? '').toString(),
        url: (m['url'] ?? '').toString(),
        playUrl: (m['playUrl'] ?? '').toString(),
        proxy: m['proxy'] == true,
        duration: (m['duration'] as num?)?.toDouble() ?? 0.0,
        sourceDuration: (m['sourceDuration'] as num?)?.toDouble() ?? 0.0,
        mode: (m['mode'] ?? 'cut').toString(),
        wantCut: m['wantCut'] == true,
        cut: m['cut'] == true,
        removed: (m['removed'] as num?)?.toDouble() ?? 0.0,
        resumeAt: (m['resumeAt'] as num?)?.toDouble() ?? 0.0,
        resumeAdjusted: m['resumeAdjusted'] == true,
        ranges: ((m['ranges'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) {
              final rm = Map<String, dynamic>.from(e);
              return AdRange(
                start: (rm['start'] as num?)?.toDouble() ?? 0.0,
                end: (rm['end'] as num?)?.toDouble() ?? 0.0,
                target: (rm['target'] as num?)?.toDouble() ?? 0.0,
                isTail: rm['isTail'] == true,
              );
            })
            .toList(),
        chunks: ((m['chunks'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) {
              final cm = Map<String, dynamic>.from(e);
              return AdChunkInfo(
                d: (cm['d'] as num?)?.toDouble() ?? 0.0,
                n: (cm['n'] as num?)?.toInt() ?? 0,
                ad: cm['ad'] == true,
              );
            })
            .toList(),
        cuts: ((m['cuts'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) {
              final cm = Map<String, dynamic>.from(e);
              return AdCutRange(
                (cm['start'] as num?)?.toDouble() ?? 0.0,
                (cm['end'] as num?)?.toDouble() ?? 0.0,
                segments: (cm['segments'] as num?)?.toInt() ?? 0,
              );
            })
            .toList(),
      );

  static Map<String, dynamic> encodeState(AppState st) => {
        'version': st.version,
        'playerOpen': st.playerOpen,
        if (st.toastText != null && st.toastText!.isNotEmpty)
          'toastText': st.toastText,
        'toastSeq': st.toastSeq,
        'activeSiteKey': st.activeSiteKey,
        'currentSourceIdx': st.currentSourceIdx,
        'currentEpIdx': st.currentEpIdx,
        'position': st.mpv.position,
        'duration': st.mpv.duration,
        'adDebugVisible': st.adDebugVisible,
        'adHitIndex': st.adHitIndex,
        'adSkipLocked': st.adSkipLocked,
        if (st.adDebug != null) 'adDebug': encodeAdDebug(st.adDebug!),
        'currentAudioId': st.currentAudioId,
        'autoNextEnabled': st.autoNextEnabled,
        'autoSwitchSourceEnabled': st.autoSwitchSourceEnabled,
        'adFilterEnabled': st.adFilterEnabled,
        'adMode': st.adMode,
        'cacheSecs': st.cacheSecs,
        'hwdecMode': st.hwdecMode,
        'selectedExternalPlayerId': st.selectedExternalPlayerId,
        'sameSourcesLoading': st.sameSourcesLoading,
        if (st.currentDetail != null)
          'currentDetail': encodeDetail(st.currentDetail!),
        'sites': st.sites
            .map((s) => {
                  'key': s.key,
                  'name': s.name,
                  'type': s.type,
                  'api': s.api,
                  'searchable': s.searchable,
                  'changeable': s.changeable,
                  'isDexSpider': s.isDexSpider,
                })
            .toList(),
        'sitePings': {
          for (final e in st.sitePings.entries)
            e.key: {
              'ms': e.value.ms,
              'ok': e.value.ok,
              'dex': e.value.dex,
              'unsupported': e.value.unsupported,
            },
        },
        'sameSources': st.sameSources
            .map((s) => {
                  'siteKey': s.siteKey,
                  'siteName': s.siteName,
                  'vodId': s.vodId,
                  'vodName': s.vodName,
                  'pic': s.pic,
                  'lines': s.lines,
                  'episodes': s.episodes,
                  if (s.disc != null) 'disc': s.disc,
                  'ms': s.ms,
                })
            .toList(),
        'tracks': st.tracks
            .map((t) => {
                  'type': t.type,
                  'id': t.id,
                  'title': t.title,
                  'lang': t.lang,
                  'codec': t.codec,
                  'external': t.external,
                })
            .toList(),
        'externalPlayers': st.externalPlayers
            .map((p) => {
                  'id': p.id,
                  'name': p.name,
                  'friendly': p.friendly,
                  'hasUi': p.hasUi,
                  'exe': p.exe,
                })
            .toList(),
        'jvmStatus': {
          'installed': st.jvmStatus.installed,
          'enabled': st.jvmStatus.enabled,
          'running': st.jvmStatus.running,
          'port': st.jvmStatus.port,
          'java': st.jvmStatus.java,
          'coldStartMs': st.jvmStatus.coldStartMs,
          'uptimeMs': st.jvmStatus.uptimeMs,
          'lastError': st.jvmStatus.lastError,
          'spiderSites': st.jvmStatus.spiderSites,
          'preloadTotal': st.jvmStatus.preloadTotal,
          'preloadDone': st.jvmStatus.preloadDone,
          'preloadOk': st.jvmStatus.preloadOk,
          'preloadFailed': st.jvmStatus.preloadFailed,
          'preloadRunning': st.jvmStatus.preloadRunning,
        },
        'updateStatus': {
          'current': st.updateStatus.current,
          'mode': st.updateStatus.mode,
          'checking': st.updateStatus.checking,
          'lastCheck': st.updateStatus.lastCheck,
          'hasUpdate': st.updateStatus.hasUpdate,
          if (st.updateStatus.latest != null)
            'latest': st.updateStatus.latest!.toJson(),
          if (st.updateStatus.asset != null)
            'asset': st.updateStatus.asset!.toJson(),
          'downloading': st.updateStatus.downloading,
          'progress': st.updateStatus.progress,
          if (st.updateStatus.downloaded != null)
            'downloaded': {
              'name': st.updateStatus.downloaded!.name,
              'path': st.updateStatus.downloaded!.path,
              'size': st.updateStatus.downloaded!.size,
            },
          'error': st.updateStatus.error,
        },
      };

  static AppState decodeState(Map<String, dynamic> m, {AppState? fallback}) {
    final base = fallback ?? AppState(startedAt: DateTime.now());
    final rawSites = ((m['sites'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => SiteInfo.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    final rawPings = <String, SitePing>{};
    if (m['sitePings'] is Map) {
      for (final entry in (m['sitePings'] as Map).entries) {
        if (entry.value is Map) {
          final pm = Map<String, dynamic>.from(entry.value as Map);
          rawPings[entry.key.toString()] = SitePing(
            ms: (pm['ms'] as num?)?.toInt() ?? 0,
            ok: pm['ok'] == true,
            dex: pm['dex'] == true,
            unsupported: pm['unsupported'] == true,
          );
        }
      }
    }
    final rawSame = ((m['sameSources'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) {
          final sm = Map<String, dynamic>.from(e);
          return SameSourceResult(
            siteKey: (sm['siteKey'] ?? '').toString(),
            siteName: (sm['siteName'] ?? '').toString(),
            vodId: (sm['vodId'] ?? '').toString(),
            vodName: (sm['vodName'] ?? '').toString(),
            pic: (sm['pic'] ?? '').toString(),
            lines: ((sm['lines'] as List?) ?? const [])
                .map((x) => x.toString())
                .toList(),
            episodes: (sm['episodes'] as num?)?.toInt() ?? 0,
            disc: (sm['disc'] as num?)?.toInt(),
            ms: (sm['ms'] as num?)?.toInt() ?? 0,
          );
        })
        .toList();
    final rawTracks = ((m['tracks'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) {
          final tm = Map<String, dynamic>.from(e);
          return MpvTrackItem(
            type: (tm['type'] ?? '').toString(),
            id: (tm['id'] ?? '').toString(),
            title: (tm['title'] ?? '').toString(),
            lang: (tm['lang'] ?? '').toString(),
            codec: (tm['codec'] ?? '').toString(),
            external: tm['external'] == true,
          );
        })
        .toList();
    final rawPlayers = ((m['externalPlayers'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) {
          final pm = Map<String, dynamic>.from(e);
          return ExternalPlayerInfo(
            id: (pm['id'] ?? '').toString(),
            name: (pm['name'] ?? '').toString(),
            friendly: (pm['friendly'] ?? '').toString(),
            hasUi: pm['hasUi'] == true,
            exe: (pm['exe'] ?? '').toString(),
          );
        })
        .toList();
    JvmStatusSnapshot jvm = base.jvmStatus;
    if (m['jvmStatus'] is Map) {
      final jm = Map<String, dynamic>.from(m['jvmStatus'] as Map);
      jvm = JvmStatusSnapshot(
        installed: jm['installed'] == true,
        enabled: jm['enabled'] != false,
        running: jm['running'] == true,
        port: (jm['port'] as num?)?.toInt() ?? 0,
        java: (jm['java'] ?? '').toString(),
        coldStartMs: (jm['coldStartMs'] as num?)?.toInt() ?? 0,
        uptimeMs: (jm['uptimeMs'] as num?)?.toInt() ?? 0,
        lastError: (jm['lastError'] ?? '').toString(),
        spiderSites: (jm['spiderSites'] as num?)?.toInt() ?? 0,
        preloadTotal: (jm['preloadTotal'] as num?)?.toInt() ?? 0,
        preloadDone: (jm['preloadDone'] as num?)?.toInt() ?? 0,
        preloadOk: (jm['preloadOk'] as num?)?.toInt() ?? 0,
        preloadFailed: (jm['preloadFailed'] as num?)?.toInt() ?? 0,
        preloadRunning: jm['preloadRunning'] == true,
      );
    }
    UpdateStatusSnapshot upd = base.updateStatus;
    if (m['updateStatus'] is Map) {
      final um = Map<String, dynamic>.from(m['updateStatus'] as Map);
      ({String name, String path, int size})? dl;
      if (um['downloaded'] is Map) {
        final dm = Map<String, dynamic>.from(um['downloaded'] as Map);
        dl = (
          name: (dm['name'] ?? '').toString(),
          path: (dm['path'] ?? '').toString(),
          size: (dm['size'] as num?)?.toInt() ?? 0,
        );
      }
      upd = UpdateStatusSnapshot(
        current: (um['current'] ?? base.version).toString(),
        mode: (um['mode'] ?? 'portable').toString(),
        checking: um['checking'] == true,
        lastCheck: (um['lastCheck'] as num?)?.toInt() ?? 0,
        hasUpdate: um['hasUpdate'] == true,
        latest: um['latest'] is Map
            ? ReleaseInfo.fromJson(
                Map<String, dynamic>.from(um['latest'] as Map))
            : null,
        asset: um['asset'] is Map
            ? UpdateAsset.fromJson(
                Map<String, dynamic>.from(um['asset'] as Map))
            : null,
        downloading: um['downloading'] == true,
        progress: (um['progress'] as num?)?.toInt() ?? 0,
        downloaded: dl,
        error: (um['error'] ?? '').toString(),
      );
    }

    return base.copyWith(
      version: (m['version'] ?? base.version).toString(),
      playerOpen: m['playerOpen'] == true,
      toastText: m['toastText']?.toString(),
      clearToast:
          m['toastText'] == null || m['toastText'].toString().trim().isEmpty,
      toastSeq: (m['toastSeq'] as num?)?.toInt() ?? base.toastSeq,
      activeSiteKey: (m['activeSiteKey'] ?? '').toString(),
      currentSourceIdx: (m['currentSourceIdx'] as num?)?.toInt() ?? 0,
      currentEpIdx: (m['currentEpIdx'] as num?)?.toInt() ?? 0,
      mpv: MpvStateSnapshot(
        position: (m['position'] as num?)?.toDouble() ?? 0.0,
        duration: (m['duration'] as num?)?.toDouble() ?? 0.0,
      ),
      adDebugVisible: m['adDebugVisible'] == true,
      adHitIndex: (m['adHitIndex'] as num?)?.toInt() ?? -1,
      adSkipLocked: m['adSkipLocked'] == true,
      adDebug: m['adDebug'] is Map
          ? decodeAdDebug(Map<String, dynamic>.from(m['adDebug'] as Map))
          : null,
      clearAdDebug: m['adDebug'] == null,
      currentAudioId: (m['currentAudioId'] ?? '').toString(),
      autoNextEnabled: m['autoNextEnabled'] != false,
      autoSwitchSourceEnabled: m['autoSwitchSourceEnabled'] != false,
      adFilterEnabled: m['adFilterEnabled'] != false,
      adMode: (m['adMode'] ?? 'cut').toString(),
      cacheSecs: (m['cacheSecs'] as num?)?.toInt() ?? 120,
      hwdecMode: (m['hwdecMode'] ?? 'auto').toString(),
      selectedExternalPlayerId:
          (m['selectedExternalPlayerId'] ?? '').toString(),
      sameSourcesLoading: m['sameSourcesLoading'] == true,
      currentDetail: m['currentDetail'] is Map
          ? decodeDetail(Map<String, dynamic>.from(m['currentDetail'] as Map))
          : null,
      clearCurrentDetail: m['currentDetail'] == null,
      sites: rawSites,
      sitePings: rawPings,
      sameSources: rawSame,
      tracks: rawTracks,
      externalPlayers: rawPlayers,
      jvmStatus: jvm,
      updateStatus: upd,
    );
  }
}

/// Overlay-side StateNotifier acting as `ModalActions` & `AppState` mirror over
/// `kimbox/overlay_bridge`.
class OverlayAppControllerProxy extends StateNotifier<AppState>
    implements ModalActions {
  static const MethodChannel _channel = MethodChannel('kimbox/overlay_bridge');

  final Map<String, void Function(List<AggregatedSiteSource>)>
      _discoverProgressListeners = {};
  void Function(String kind, Map<String, dynamic> payload)? onModalOpenRequest;
  VoidCallback? onModalCloseRequest;

  OverlayAppControllerProxy() : super(AppState(startedAt: DateTime.now()));

  void attachBridge({
    required void Function(String kind, Map<String, dynamic> payload) onOpen,
    required VoidCallback onClose,
  }) {
    onModalOpenRequest = onOpen;
    onModalCloseRequest = onClose;
    _channel.setMethodCallHandler(_handleHostCall);
    unawaited(_channel.invokeMethod('overlayReady').catchError((_) => null));
  }

  Future<dynamic> _handleHostCall(MethodCall call) async {
    switch (call.method) {
      case 'syncState':
        final jsonStr = call.arguments?.toString() ?? '';
        if (jsonStr.isNotEmpty) {
          final decoded = jsonDecode(jsonStr);
          if (decoded is Map) {
            state = OverlayBridgeCodec.decodeState(
              Map<String, dynamic>.from(decoded),
              fallback: state,
            );
          }
        }
      case 'openModal':
        if (call.arguments is Map) {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          final kind = (args['kind'] ?? '').toString();
          final payloadStr = (args['payloadJson'] ?? '{}').toString();
          final payload = payloadStr.isNotEmpty
              ? Map<String, dynamic>.from(jsonDecode(payloadStr) as Map)
              : <String, dynamic>{};
          onModalOpenRequest?.call(kind, payload);
        }
      case 'closeModal':
        onModalCloseRequest?.call();
      case 'onMainEvent':
        if (call.arguments is Map) {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          if (args['type'] == 'discoverProgress') {
            final reqId = (args['reqId'] ?? '').toString();
            final listJson = (args['sourcesJson'] ?? '[]').toString();
            final list = (jsonDecode(listJson) as List)
                .whereType<Map>()
                .map((e) => OverlayBridgeCodec.decodeAggregatedSource(
                    Map<String, dynamic>.from(e)))
                .toList();
            _discoverProgressListeners[reqId]?.call(list);
          }
        }
    }
    return null;
  }

  Future<void> dismissModal() async {
    try {
      await _channel.invokeMethod('dismissModal');
    } catch (_) {}
  }

  Future<void> resizeSelf(double width, double height) async {
    try {
      await _channel.invokeMethod('resizeSelf', {
        'width': width,
        'height': height,
      });
    } catch (_) {}
  }

  Future<void> modalReady({double? width, double? height}) async {
    try {
      await _channel.invokeMethod('modalReady', {
        if (width != null) 'width': width,
        if (height != null) 'height': height,
      });
    } catch (_) {}
  }

  Future<dynamic> _invokeMain(String op, [Map<String, dynamic>? params]) {
    return _channel.invokeMethod('invokeMain', {
      'op': op,
      'argsJson': jsonEncode(params ?? const <String, dynamic>{}),
    });
  }

  void _fireMain(String op, [Map<String, dynamic>? params]) {
    unawaited(_invokeMain(op, params).catchError((_) => null));
  }

  @override
  String siteNameOf(String key) {
    final s = state.sites.where((x) => x.key == key).firstOrNull;
    return (s != null && s.name.isNotEmpty) ? s.name : key;
  }

  @override
  List<AggregatedSiteSource> sortAggregatedSources(
    Iterable<AggregatedSiteSource> sources,
  ) {
    final list = sources.toList();
    int rankMs(AggregatedSiteSource s) {
      final ping = state.sitePings[s.siteKey];
      if (ping != null && (!ping.ok || ping.unsupported)) {
        return 1 << 29;
      }
      if (s.searchMs != null) return s.searchMs!;
      if (ping != null && ping.ok) return ping.ms;
      return 1 << 28;
    }

    list.sort((a, b) => rankMs(a).compareTo(rankMs(b)));
    return list;
  }

  @override
  void primeKnownSameSources(
    String vodName,
    Iterable<AggregatedSiteSource> sources,
  ) {
    _fireMain('primeKnownSameSources', {
      'vodName': vodName,
      'sources': sources.map(OverlayBridgeCodec.encodeAggregatedSource).toList(),
    });
  }

  @override
  Future<List<AggregatedSiteSource>> discoverSiteSourcesForPreview(
    String vodName, {
    List<AggregatedSiteSource> seedSources = const [],
    bool forceNetwork = false,
    void Function(List<AggregatedSiteSource> updated)? onProgress,
    bool Function()? isCanceled,
  }) async {
    final reqId = DateTime.now().microsecondsSinceEpoch.toString();
    if (onProgress != null) {
      _discoverProgressListeners[reqId] = (list) {
        if (isCanceled?.call() == true) return;
        onProgress(list);
      };
    }
    try {
      final raw = await _invokeMain('discoverSiteSourcesForPreview', {
        'reqId': reqId,
        'vodName': vodName,
        'seedSources':
            seedSources.map(OverlayBridgeCodec.encodeAggregatedSource).toList(),
        'forceNetwork': forceNetwork,
      });
      if (raw is String && raw.isNotEmpty) {
        return (jsonDecode(raw) as List)
            .whereType<Map>()
            .map((e) => OverlayBridgeCodec.decodeAggregatedSource(
                Map<String, dynamic>.from(e)))
            .toList();
      }
    } catch (_) {
    } finally {
      _discoverProgressListeners.remove(reqId);
    }
    return sortAggregatedSources(seedSources);
  }

  @override
  Future<({VideoDetail? detail, String? error})> fetchDetailForPreview(
    String id, {
    String? siteKey,
    String vodName = '',
  }) async {
    try {
      final raw = await _invokeMain('fetchDetailForPreview', {
        'id': id,
        'siteKey': siteKey,
        'vodName': vodName,
      });
      if (raw is String && raw.isNotEmpty) {
        final m = Map<String, dynamic>.from(jsonDecode(raw) as Map);
        return (
          detail: m['detail'] is Map
              ? OverlayBridgeCodec.decodeDetail(
                  Map<String, dynamic>.from(m['detail'] as Map))
              : null,
          error: m['error']?.toString(),
        );
      }
    } catch (e) {
      return (detail: null, error: '获取详情失败：$e');
    }
    return (detail: null, error: '获取详情失败');
  }

  @override
  Future<void> playSelectionFromModal(
    VideoDetail detail, {
    required int sourceIdx,
    required int epIdx,
    double? historyResumeAt,
  }) {
    return _invokeMain('playSelectionFromModal', {
      'detail': OverlayBridgeCodec.encodeDetail(detail),
      'sourceIdx': sourceIdx,
      'epIdx': epIdx,
      'historyResumeAt': ?historyResumeAt,
    }).then((_) {});
  }

  @override
  Future<void> playFromPreloadedDetail(
    VideoDetail detail, {
    required int sourceIdx,
    required int epIdx,
    double resumeAt = 0.0,
    bool preserveSameSources = false,
  }) {
    return _invokeMain('playFromPreloadedDetail', {
      'detail': OverlayBridgeCodec.encodeDetail(detail),
      'sourceIdx': sourceIdx,
      'epIdx': epIdx,
      'resumeAt': resumeAt,
      'preserveSameSources': preserveSameSources,
    }).then((_) {});
  }

  @override
  bool toggleDetailFavorite(VideoDetail detail) {
    final next = !detail.favorited;
    detail.favorited = next;
    _fireMain('toggleDetailFavorite', {
      'detail': OverlayBridgeCodec.encodeDetail(detail),
    });
    return next;
  }

  @override
  void saveAutoNext(bool enabled) {
    state = state.copyWith(autoNextEnabled: enabled);
    _fireMain('saveAutoNext', {'enabled': enabled});
  }

  @override
  void toggleAutoSwitchSource(bool enabled) {
    state = state.copyWith(autoSwitchSourceEnabled: enabled);
    _fireMain('toggleAutoSwitchSource', {'enabled': enabled});
  }

  @override
  void toggleAdFilter(bool enabled) {
    state = state.copyWith(adFilterEnabled: enabled);
    _fireMain('toggleAdFilter', {'enabled': enabled});
  }

  @override
  void changeAdMode(String mode) {
    state = state.copyWith(adMode: mode);
    _fireMain('changeAdMode', {'mode': mode});
  }

  @override
  void saveCacheLevel(int secs) {
    state = state.copyWith(cacheSecs: secs);
    _fireMain('saveCacheLevel', {'secs': secs});
  }

  @override
  Future<void> saveHwdecMode(String mode) {
    state = state.copyWith(hwdecMode: mode);
    return _invokeMain('saveHwdecMode', {'mode': mode}).then((_) {});
  }

  @override
  Future<void> changeAudioTrack(String id) {
    state = state.copyWith(currentAudioId: id);
    return _invokeMain('changeAudioTrack', {'id': id}).then((_) {});
  }

  @override
  void setExternalPlayer(String id) {
    state = state.copyWith(selectedExternalPlayerId: id);
    _fireMain('setExternalPlayer', {'id': id});
  }

  @override
  Future<void> playWithExternalPlayer() =>
      _invokeMain('playWithExternalPlayer').then((_) {});

  @override
  Future<void> restartJvm() => _invokeMain('restartJvm').then((_) {});

  @override
  Future<bool> applyUpdate() async {
    final res = await _invokeMain('applyUpdate');
    return res == true;
  }

  @override
  Future<void> startUpdateDownload() =>
      _invokeMain('startUpdateDownload').then((_) {});

  @override
  void skipUpdateVersion() => _fireMain('skipUpdateVersion');

  @override
  Future<void> openExternalUrl(String url) =>
      _invokeMain('openExternalUrl', {'url': url}).then((_) {});
}

/// Main-isolate coordinator bridging `AppController` <-> C++ `NativeModalHost`.
class NativeModalBridge {
  static const MethodChannel _channel = MethodChannel('kimbox/overlay_bridge');

  final AppController controller;
  bool _bound = false;
  bool _disposed = false;
  bool _modalOpen = false;
  int _openSeq = 0;
  int _pushSeq = 0;
  String? _lastPushedJson;
  Timer? _syncTimer;
  Completer<void>? _closeCompleter;
  VoidCallback? onClosed;

  NativeModalBridge({required this.controller});

  bool get isModalOpen => _modalOpen;

  void ensureBound() {
    if (_bound || _disposed) return;
    _bound = true;
    _channel.setMethodCallHandler(_handleCall);
  }

  void dispose() {
    _disposed = true;
    _syncTimer?.cancel();
    _syncTimer = null;
    if (_bound) {
      _channel.setMethodCallHandler(null);
      _bound = false;
    }
    _completeClose();
  }

  void _completeClose() {
    _openSeq++;
    _modalOpen = false;
    _syncTimer?.cancel();
    _syncTimer = null;
    final comp = _closeCompleter;
    _closeCompleter = null;
    if (comp != null && !comp.isCompleted) {
      comp.complete();
    }
  }

  Future<void> prepareOverlay() async {
    ensureBound();
    try {
      await _channel.invokeMethod('prepareOverlay');
    } catch (_) {}
  }

  Future<void> pushStateNow(AppState st) async {
    if (_disposed) return;
    ensureBound();
    final jsonStr = jsonEncode(OverlayBridgeCodec.encodeState(st));
    if (jsonStr == _lastPushedJson) return;
    final mySeq = ++_pushSeq;
    try {
      await _channel.invokeMethod('pushState', {'json': jsonStr});
      if (!_disposed && mySeq == _pushSeq) {
        _lastPushedJson = jsonStr;
      }
    } catch (_) {
      if (mySeq == _pushSeq) {
        _lastPushedJson = null;
      }
    }
  }

  void scheduleStateSync(AppState st) {
    if (_disposed || !_modalOpen) return;
    _syncTimer ??= Timer(const Duration(milliseconds: 110), () {
      _syncTimer = null;
      if (_disposed || !_modalOpen) return;
      unawaited(pushStateNow(controller.currentState));
    });
  }

  Future<void> openModal({
    required String kind,
    required Map<String, dynamic> payload,
    required double width,
    required double height,
    required double dpr,
    bool scrim = true,
    String anchor = 'center',
  }) async {
    ensureBound();
    _completeClose();
    final mySeq = ++_openSeq;
    _modalOpen = true;
    _lastPushedJson = null;
    final comp = Completer<void>();
    _closeCompleter = comp;
    await pushStateNow(controller.currentState);
    if (_disposed || mySeq != _openSeq || !_modalOpen) {
      if (!comp.isCompleted) comp.complete();
      return;
    }
    try {
      final shown = await _channel.invokeMethod<bool>('openModal', {
            'kind': kind,
            'payloadJson': jsonEncode(payload),
            'width': width,
            'height': height,
            'dpr': dpr,
            'scrim': scrim,
            'anchor': anchor,
          }) ??
          false;
      if (!shown) {
        if (mySeq == _openSeq) _completeClose();
        return;
      }
      if (mySeq != _openSeq) {
        return;
      }
    } catch (_) {
      if (mySeq == _openSeq) _completeClose();
      return;
    }
    await comp.future;
  }

  Future<void> closeModal() async {
    _completeClose();
    if (_disposed) return;
    try {
      await _channel.invokeMethod('closeModal');
    } catch (_) {}
  }

  Future<void> updateHostBounds(double dpr) async {
    if (_disposed || !_modalOpen) return;
    try {
      await _channel.invokeMethod('updateHostBounds', {'dpr': dpr});
    } catch (_) {}
  }

  Future<dynamic> _handleCall(MethodCall call) async {
    if (call.method == 'onModalClosed') {
      _completeClose();
      onClosed?.call();
      return null;
    }
    if (call.method != 'invokeFromOverlay' || call.arguments is! Map) {
      return null;
    }

    final args = Map<String, dynamic>.from(call.arguments as Map);
    final op = (args['op'] ?? '').toString();
    final paramsStr = (args['argsJson'] ?? '{}').toString();
    final p = paramsStr.isNotEmpty
        ? Map<String, dynamic>.from(jsonDecode(paramsStr) as Map)
        : <String, dynamic>{};

    switch (op) {
      case 'primeKnownSameSources':
        final name = (p['vodName'] ?? '').toString();
        final list = ((p['sources'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => OverlayBridgeCodec.decodeAggregatedSource(
                Map<String, dynamic>.from(e)))
            .toList();
        controller.primeKnownSameSources(name, list);
        return true;

      case 'discoverSiteSourcesForPreview':
        final reqId = (p['reqId'] ?? '').toString();
        final name = (p['vodName'] ?? '').toString();
        final forceNetwork = p['forceNetwork'] == true;
        final seed = ((p['seedSources'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => OverlayBridgeCodec.decodeAggregatedSource(
                Map<String, dynamic>.from(e)))
            .toList();
        final res = await controller.discoverSiteSourcesForPreview(
          name,
          seedSources: seed,
          forceNetwork: forceNetwork,
          isCanceled: () => _disposed || !_modalOpen,
          onProgress: (partial) {
            if (_disposed || !_modalOpen) return;
            unawaited(_channel.invokeMethod('pushEvent', {
              'type': 'discoverProgress',
              'reqId': reqId,
              'sourcesJson': jsonEncode(
                partial.map(OverlayBridgeCodec.encodeAggregatedSource).toList(),
              ),
            }).catchError((_) => null));
          },
        );
        return jsonEncode(
          res.map(OverlayBridgeCodec.encodeAggregatedSource).toList(),
        );

      case 'fetchDetailForPreview':
        final id = (p['id'] ?? '').toString();
        final siteKey = p['siteKey']?.toString();
        final vodName = (p['vodName'] ?? '').toString();
        final res = await controller.fetchDetailForPreview(
          id,
          siteKey: siteKey,
          vodName: vodName,
        );
        return jsonEncode({
          if (res.detail != null)
            'detail': OverlayBridgeCodec.encodeDetail(res.detail!),
          if (res.error != null) 'error': res.error,
        });

      case 'playSelectionFromModal':
        if (p['detail'] is Map) {
          final d = OverlayBridgeCodec.decodeDetail(
              Map<String, dynamic>.from(p['detail'] as Map));
          final sourceIdx = (p['sourceIdx'] as num?)?.toInt() ?? 0;
          final epIdx = (p['epIdx'] as num?)?.toInt() ?? 0;
          final resume = (p['historyResumeAt'] as num?)?.toDouble();
          unawaited(controller.playSelectionFromModal(
            d,
            sourceIdx: sourceIdx,
            epIdx: epIdx,
            historyResumeAt: resume,
          ));
        }
        return true;

      case 'playFromPreloadedDetail':
        if (p['detail'] is Map) {
          final d = OverlayBridgeCodec.decodeDetail(
              Map<String, dynamic>.from(p['detail'] as Map));
          final sourceIdx = (p['sourceIdx'] as num?)?.toInt() ?? 0;
          final epIdx = (p['epIdx'] as num?)?.toInt() ?? 0;
          final resume = (p['resumeAt'] as num?)?.toDouble() ?? 0.0;
          final preserve = p['preserveSameSources'] == true;
          unawaited(controller.playFromPreloadedDetail(
            d,
            sourceIdx: sourceIdx,
            epIdx: epIdx,
            resumeAt: resume,
            preserveSameSources: preserve,
          ));
        }
        return true;

      case 'toggleDetailFavorite':
        if (p['detail'] is Map) {
          final d = OverlayBridgeCodec.decodeDetail(
              Map<String, dynamic>.from(p['detail'] as Map));
          final res = controller.toggleDetailFavorite(d);
          await pushStateNow(controller.currentState);
          return res;
        }
        return false;

      case 'saveAutoNext':
        controller.saveAutoNext(p['enabled'] == true);
        await pushStateNow(controller.currentState);
        return true;

      case 'toggleAutoSwitchSource':
        controller.toggleAutoSwitchSource(p['enabled'] == true);
        await pushStateNow(controller.currentState);
        return true;

      case 'toggleAdFilter':
        controller.toggleAdFilter(p['enabled'] == true);
        await pushStateNow(controller.currentState);
        return true;

      case 'changeAdMode':
        controller.changeAdMode((p['mode'] ?? 'cut').toString());
        await pushStateNow(controller.currentState);
        return true;

      case 'saveCacheLevel':
        controller.saveCacheLevel((p['secs'] as num?)?.toInt() ?? 120);
        await pushStateNow(controller.currentState);
        return true;

      case 'saveHwdecMode':
        await controller.saveHwdecMode((p['mode'] ?? 'auto').toString());
        await pushStateNow(controller.currentState);
        return true;

      case 'changeAudioTrack':
        await controller.changeAudioTrack((p['id'] ?? '').toString());
        await pushStateNow(controller.currentState);
        return true;

      case 'setExternalPlayer':
        controller.setExternalPlayer((p['id'] ?? '').toString());
        await pushStateNow(controller.currentState);
        return true;

      case 'playWithExternalPlayer':
        await controller.playWithExternalPlayer();
        return true;

      case 'restartJvm':
        await controller.restartJvm();
        await pushStateNow(controller.currentState);
        return true;

      case 'applyUpdate':
        final ok = await controller.applyUpdate();
        await pushStateNow(controller.currentState);
        return ok;

      case 'startUpdateDownload':
        await controller.startUpdateDownload();
        await pushStateNow(controller.currentState);
        return true;

      case 'skipUpdateVersion':
        controller.skipUpdateVersion();
        await pushStateNow(controller.currentState);
        return true;

      case 'openExternalUrl':
        await controller.openExternalUrl((p['url'] ?? '').toString());
        return true;
    }
    return null;
  }
}
