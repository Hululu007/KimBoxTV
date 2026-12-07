import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app_controller.dart';
import 'models.dart';

/// Shared state/action interface consumed by modal dialogs in both the main
/// isolate (`AppController`) and the standalone overlay engine isolate
/// (`OverlayAppControllerProxy`).
abstract interface class ModalActions {
  String siteNameOf(String key);

  List<AggregatedSiteSource> sortAggregatedSources(
    Iterable<AggregatedSiteSource> sources,
  );

  void primeKnownSameSources(
    String vodName,
    Iterable<AggregatedSiteSource> sources,
  );

  Future<List<AggregatedSiteSource>> discoverSiteSourcesForPreview(
    String vodName, {
    List<AggregatedSiteSource> seedSources = const [],
    bool forceNetwork = false,
    void Function(List<AggregatedSiteSource> updated)? onProgress,
    bool Function()? isCanceled,
  });

  Future<({VideoDetail? detail, String? error})> fetchDetailForPreview(
    String id, {
    String? siteKey,
    String vodName = '',
  });

  Future<void> playSelectionFromModal(
    VideoDetail detail, {
    required int sourceIdx,
    required int epIdx,
    double? historyResumeAt,
  });

  Future<void> playFromPreloadedDetail(
    VideoDetail detail, {
    required int sourceIdx,
    required int epIdx,
    double resumeAt = 0.0,
    bool preserveSameSources = false,
  });

  bool toggleDetailFavorite(VideoDetail detail);

  void saveAutoNext(bool enabled);
  void toggleAutoSwitchSource(bool enabled);
  void toggleAdFilter(bool enabled);
  void changeAdMode(String mode);
  void saveCacheLevel(int secs);
  Future<void> saveHwdecMode(String mode);
  Future<void> changeAudioTrack(String id);
  void setExternalPlayer(String id);
  Future<void> playWithExternalPlayer();
  Future<void> restartJvm();

  Future<bool> applyUpdate();
  Future<void> startUpdateDownload();
  void skipUpdateVersion();
  Future<void> openExternalUrl(String url);
}

final modalStateProvider = Provider<AppState>(
  (ref) => ref.watch(appControllerProvider),
);

final modalActionsProvider = Provider<ModalActions>(
  (ref) => ref.read(appControllerProvider.notifier),
);
