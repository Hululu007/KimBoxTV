import 'dart:convert';

class ConfigRecord {
  final int id;
  final String url;
  final String name;
  final int createdAt;
  final int lastUsedAt;
  final String defaultSite;

  const ConfigRecord({
    required this.id,
    required this.url,
    required this.name,
    required this.createdAt,
    required this.lastUsedAt,
    required this.defaultSite,
  });

  String get displayName {
    final cleaned = name.replaceAll(RegExp(r'\s*·\s*\d+\s*站\s*$'), '').trim();
    if (cleaned.isNotEmpty) return cleaned;
    try {
      final u = Uri.parse(url);
      if (u.host.isNotEmpty) return u.host;
    } catch (_) {}
    return url.length > 40 ? url.substring(0, 40) : url;
  }

  factory ConfigRecord.fromMap(Map<String, dynamic> m) {
    return ConfigRecord(
      id: (m['id'] as num).toInt(),
      url: (m['url'] ?? '').toString(),
      name: (m['name'] ?? '').toString(),
      createdAt: (m['created_at'] as num?)?.toInt() ?? 0,
      lastUsedAt: (m['last_used_at'] as num?)?.toInt() ?? 0,
      defaultSite: (m['default_site'] ?? '').toString(),
    );
  }
}

class SiteInfo {
  final String key;
  final String name;
  final int type;
  final String api;
  final dynamic ext;
  final String jar;
  final bool isDexSpider;
  final int searchable;
  final int changeable;
  final List<String> categories;

  const SiteInfo({
    required this.key,
    required this.name,
    required this.type,
    required this.api,
    this.ext = '',
    this.jar = '',
    this.isDexSpider = false,
    this.searchable = 1,
    this.changeable = 1,
    this.categories = const [],
  });

  String effectiveJar(String globalJar) => jar.isNotEmpty ? jar : globalJar;

  String get extString {
    if (ext == null) return '';
    if (ext is String) return ext as String;
    if (ext is Map || ext is List) return jsonEncode(ext);
    return ext.toString();
  }

  String get fingerprint => '$key:$api:$name:$jar';

  Map<String, dynamic> toJson() => {
        'key': key,
        'name': name,
        'type': type,
        'api': api,
        'ext': ext,
        if (jar.isNotEmpty) 'jar': jar,
        'isDexSpider': isDexSpider,
        'searchable': searchable,
        'changeable': changeable,
        'categories': categories,
      };

  factory SiteInfo.fromJson(Map<String, dynamic> m) {
    return SiteInfo(
      key: (m['key'] ?? '').toString(),
      name: (m['name'] ?? '').toString(),
      type: (m['type'] as num?)?.toInt() ?? 0,
      api: (m['api'] ?? '').toString(),
      ext: m['ext'] ?? '',
      jar: (m['jar'] ?? '').toString(),
      isDexSpider: m['isDexSpider'] == true,
      searchable: (m['searchable'] as num?)?.toInt() ?? 1,
      changeable: (m['changeable'] as num?)?.toInt() ?? 1,
      categories: (m['categories'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
    );
  }
}

class ParsedConfig {
  final String spider;
  final String wallpaper;
  final String logo;
  final List<SiteInfo> sites;
  final List<dynamic> parses;
  final List<dynamic> rules;

  const ParsedConfig({
    this.spider = '',
    this.wallpaper = '',
    this.logo = '',
    required this.sites,
    this.parses = const [],
    this.rules = const [],
  });

  Map<String, dynamic> toJson() => {
        'spider': spider,
        'wallpaper': wallpaper,
        'logo': logo,
        'sites': sites.map((s) => s.toJson()).toList(),
        'parses': parses,
        'rules': rules,
      };

  factory ParsedConfig.fromJson(Map<String, dynamic> m) {
    return ParsedConfig(
      spider: (m['spider'] ?? '').toString(),
      wallpaper: (m['wallpaper'] ?? '').toString(),
      logo: (m['logo'] ?? '').toString(),
      sites: (m['sites'] as List?)
              ?.whereType<Map>()
              .map((e) => SiteInfo.fromJson(Map<String, dynamic>.from(e)))
              .toList() ??
          const [],
      parses: (m['parses'] as List?) ?? const [],
      rules: (m['rules'] as List?) ?? const [],
    );
  }
}

class CategoryItem {
  final String typeId;
  final String typeName;

  const CategoryItem({required this.typeId, required this.typeName});
}

class SpiderFilterValue {
  final String n;
  final String v;

  const SpiderFilterValue({required this.n, required this.v});
}

class SpiderFilterGroup {
  final String key;
  final String name;
  final List<SpiderFilterValue> values;

  const SpiderFilterGroup({
    required this.key,
    required this.name,
    required this.values,
  });
}

/// 从任意片源字段中提取规范化的 4 位年份（1900-2099），无效值返回空串。
String normalizeVodYear(Object? raw) {
  final text = (raw ?? '').toString().trim();
  if (text.isEmpty) return '';
  final m = RegExp(r'(?:19|20)\d{2}').firstMatch(text);
  return m?.group(0) ?? '';
}

class AggregatedSiteSource {
  final String siteKey;
  final String siteName;
  final String vodId;
  final String vodName;
  final String vodPic;
  final String vodRemarks;
  final String vodYear;
  final int? searchMs;

  const AggregatedSiteSource({
    required this.siteKey,
    required this.siteName,
    required this.vodId,
    this.vodName = '',
    this.vodPic = '',
    this.vodRemarks = '',
    this.vodYear = '',
    this.searchMs,
  });
}

class VideoItem {
  final String vodId;
  final String vodName;
  final String vodPic;
  final String vodRemarks;
  final String vodYear;
  final String doubanScore;
  final String typeName;
  final String? siteKey;
  final String? siteName;
  final int sources;
  final List<AggregatedSiteSource> matchedSources;
  final double position;
  final double duration;
  bool faved;

  VideoItem({
    required this.vodId,
    required this.vodName,
    this.vodPic = '',
    this.vodRemarks = '',
    this.vodYear = '',
    this.doubanScore = '',
    this.typeName = '',
    this.siteKey,
    this.siteName,
    this.sources = 1,
    this.matchedSources = const [],
    this.position = 0,
    this.duration = 0,
    this.faved = false,
  });

  VideoItem copyWith({
    String? vodId,
    String? vodName,
    String? vodPic,
    String? vodRemarks,
    String? vodYear,
    String? doubanScore,
    String? typeName,
    String? siteKey,
    String? siteName,
    int? sources,
    List<AggregatedSiteSource>? matchedSources,
    double? position,
    double? duration,
    bool? faved,
  }) {
    return VideoItem(
      vodId: vodId ?? this.vodId,
      vodName: vodName ?? this.vodName,
      vodPic: vodPic ?? this.vodPic,
      vodRemarks: vodRemarks ?? this.vodRemarks,
      vodYear: vodYear ?? this.vodYear,
      doubanScore: doubanScore ?? this.doubanScore,
      typeName: typeName ?? this.typeName,
      siteKey: siteKey ?? this.siteKey,
      siteName: siteName ?? this.siteName,
      sources: sources ?? this.sources,
      matchedSources: matchedSources ?? this.matchedSources,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      faved: faved ?? this.faved,
    );
  }
}

class HomeResult {
  final List<CategoryItem> classes;
  final List<VideoItem> list;
  final Map<String, List<SpiderFilterGroup>> filters;
  final int page;
  final int pagecount;
  final int total;

  const HomeResult({
    required this.classes,
    required this.list,
    this.filters = const {},
    this.page = 1,
    this.pagecount = 1,
    this.total = 0,
  });
}

class CategoryResult {
  final int page;
  final int pagecount;
  final int total;
  final List<VideoItem> list;

  const CategoryResult({
    required this.page,
    required this.pagecount,
    required this.total,
    required this.list,
  });
}

class Episode {
  final String title;
  final String url;

  const Episode({required this.title, required this.url});
}

class PlaySource {
  final String sourceName;
  final String flag;
  final List<Episode> episodes;

  const PlaySource({
    required this.sourceName,
    this.flag = '',
    required this.episodes,
  });
}

class HistoryItem {
  final String siteKey;
  final String vodId;
  final String vodName;
  final String vodPic;
  final String vodYear;
  final String source;
  final String epName;
  final int epIndex;
  final String epUrl;
  final double position;
  final double duration;
  final int updatedAt;

  const HistoryItem({
    required this.siteKey,
    required this.vodId,
    required this.vodName,
    required this.vodPic,
    this.vodYear = '',
    required this.source,
    required this.epName,
    required this.epIndex,
    required this.epUrl,
    required this.position,
    required this.duration,
    required this.updatedAt,
  });

  factory HistoryItem.fromMap(Map<String, dynamic> m) {
    return HistoryItem(
      siteKey: (m['site_key'] ?? '').toString(),
      vodId: (m['vod_id'] ?? '').toString(),
      vodName: (m['vod_name'] ?? '').toString(),
      vodPic: (m['vod_pic'] ?? '').toString(),
      vodYear: normalizeVodYear(m['vod_year']),
      source: (m['source'] ?? '').toString(),
      epName: (m['ep_name'] ?? '').toString(),
      epIndex: (m['ep_index'] as num?)?.toInt() ?? 0,
      epUrl: (m['ep_url'] ?? '').toString(),
      position: (m['position'] as num?)?.toDouble() ?? 0,
      duration: (m['duration'] as num?)?.toDouble() ?? 0,
      updatedAt: (m['updated_at'] as num?)?.toInt() ?? 0,
    );
  }
}

class FavoriteItem {
  final String siteKey;
  final String vodId;
  final String vodName;
  final String vodPic;
  final String vodYear;
  final String remarks;
  final int createdAt;

  const FavoriteItem({
    required this.siteKey,
    required this.vodId,
    required this.vodName,
    required this.vodPic,
    this.vodYear = '',
    required this.remarks,
    required this.createdAt,
  });

  factory FavoriteItem.fromMap(Map<String, dynamic> m) {
    return FavoriteItem(
      siteKey: (m['site_key'] ?? '').toString(),
      vodId: (m['vod_id'] ?? '').toString(),
      vodName: (m['vod_name'] ?? '').toString(),
      vodPic: (m['vod_pic'] ?? '').toString(),
      vodYear: normalizeVodYear(m['vod_year']),
      remarks: (m['remarks'] ?? '').toString(),
      createdAt: (m['created_at'] as num?)?.toInt() ?? 0,
    );
  }
}

class ShowMark {
  final double intro;
  final double outro;
  final String name;

  const ShowMark({this.intro = 0, this.outro = 0, this.name = ''});
}

class VideoDetail {
  final String vodId;
  final String vodName;
  final String vodPic;
  final String vodRemarks;
  final String typeName;
  final String content;
  final String director;
  final String actor;
  final String year;
  final String area;
  final List<PlaySource> playSources;
  final bool spider;
  final String siteKey;
  final HistoryItem? history;
  bool favorited;

  VideoDetail({
    required this.vodId,
    required this.vodName,
    this.vodPic = '',
    this.vodRemarks = '',
    this.typeName = '',
    this.content = '',
    this.director = '',
    this.actor = '',
    this.year = '',
    this.area = '',
    required this.playSources,
    this.spider = false,
    this.siteKey = '',
    this.history,
    this.favorited = false,
  });
}

class SitePing {
  final int ms;
  final bool ok;
  final bool dex;
  final bool unsupported;

  const SitePing({
    required this.ms,
    required this.ok,
    this.dex = false,
    this.unsupported = false,
  });
}

class SameSourceResult {
  final String siteKey;
  final String siteName;
  final String vodId;
  final String vodName;
  final String pic;
  final List<String> lines;
  final int episodes;
  final int? disc;
  final int ms;

  const SameSourceResult({
    required this.siteKey,
    required this.siteName,
    required this.vodId,
    required this.vodName,
    required this.pic,
    required this.lines,
    required this.episodes,
    this.disc,
    required this.ms,
  });
}

class BackupInfo {
  final String name;
  final int size;
  final DateTime time;
  final bool manual;

  const BackupInfo({
    required this.name,
    required this.size,
    required this.time,
    required this.manual,
  });
}

class ExternalPlayerInfo {
  final String id;
  final String name;
  final String friendly;
  final bool hasUi;
  final String exe;

  const ExternalPlayerInfo({
    required this.id,
    required this.name,
    required this.friendly,
    required this.hasUi,
    required this.exe,
  });
}

class AdChunkInfo {
  final double d;
  final int n;
  final bool ad;

  const AdChunkInfo({required this.d, required this.n, required this.ad});
}

class AdRange {
  final double start;
  final double end;
  final double target;
  final bool isTail;

  const AdRange({
    required this.start,
    required this.end,
    required this.target,
    this.isTail = false,
  });
}

class AdAnalysisResult {
  final List<AdRange> ranges;
  final List<AdChunkInfo> chunks;
  final int edgeAds;
  final int totalChunks;
  final double duration;
  final double mainDuration;
  final bool rejected;

  const AdAnalysisResult({
    required this.ranges,
    required this.chunks,
    required this.edgeAds,
    required this.totalChunks,
    required this.duration,
    required this.mainDuration,
    this.rejected = false,
  });
}

class AdCutRange {
  final double start;
  final double end;
  final int segments;

  const AdCutRange(this.start, this.end, {this.segments = 0});
}

class HlsProxyResult {
  final String token;
  final String path;
  final String absoluteUrl;
  final String mode;
  final bool cut;
  final List<AdCutRange> cuts;
  final double removedSeconds;
  final List<AdRange> ranges;
  final List<AdChunkInfo> chunks;
  final int edgeAds;
  final double duration;
  final double sourceDuration;
  final int totalChunks;
  final String source;

  const HlsProxyResult({
    required this.token,
    required this.path,
    required this.absoluteUrl,
    required this.mode,
    required this.cut,
    required this.cuts,
    required this.removedSeconds,
    required this.ranges,
    required this.chunks,
    required this.edgeAds,
    required this.duration,
    required this.sourceDuration,
    required this.totalChunks,
    required this.source,
  });
}

class ProbeResult {
  final int disc;
  final int segments;
  final int duration;
  final int multiAudio;
  final bool master;
  final String? error;

  const ProbeResult({
    this.disc = 0,
    this.segments = 0,
    this.duration = 0,
    this.multiAudio = 0,
    this.master = false,
    this.error,
  });
}

class AdDebugSnapshot {
  final String title;
  final String siteName;
  final String sourceName;
  final String url;
  final String playUrl;
  final bool proxy;
  final double duration;
  final double sourceDuration;
  final List<AdRange> ranges;
  final List<AdChunkInfo> chunks;
  final String mode;
  final bool wantCut;
  final bool cut;
  final List<AdCutRange> cuts;
  final double removed;
  final double resumeAt;
  final bool resumeAdjusted;

  const AdDebugSnapshot({
    required this.title,
    this.siteName = '',
    this.sourceName = '',
    required this.url,
    this.playUrl = '',
    required this.proxy,
    required this.duration,
    this.sourceDuration = 0,
    required this.ranges,
    required this.chunks,
    required this.mode,
    required this.wantCut,
    required this.cut,
    required this.cuts,
    required this.removed,
    this.resumeAt = 0,
    this.resumeAdjusted = false,
  });
}

const Map<String, String> _kHtmlNamedEntities = {
  'nbsp': ' ',
  'ensp': ' ',
  'emsp': ' ',
  'thinsp': ' ',
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'ldquo': '“',
  'rdquo': '”',
  'lsquo': '‘',
  'rsquo': '’',
  'mdash': '—',
  'ndash': '–',
  'hellip': '…',
  'middot': '·',
  'bull': '•',
  'copy': '©',
  'reg': '®',
};

final RegExp _kBlockBreakTagRe =
    RegExp(r'<\s*(?:br\s*/?|/\s*(?:p|div|li|tr|h[1-6]))\s*>', caseSensitive: false);
final RegExp _kHtmlTagRe = RegExp(r'<[^>]+>');
final RegExp _kHtmlEntityRe =
    RegExp(r'&(?:#(\d+)|#[xX]([0-9a-fA-F]+)|([a-zA-Z]+));');

String _decodeHtmlEntitiesOnce(String s) {
  return s.replaceAllMapped(_kHtmlEntityRe, (m) {
    final dec = m.group(1);
    if (dec != null) {
      final code = int.tryParse(dec);
      if (code != null && (code == 9 || code == 10 || code >= 32) && code <= 0x10FFFF) {
        return code == 160 ? ' ' : String.fromCharCode(code);
      }
      return '';
    }
    final hex = m.group(2);
    if (hex != null) {
      final code = int.tryParse(hex, radix: 16);
      if (code != null && (code == 9 || code == 10 || code >= 32) && code <= 0x10FFFF) {
        return code == 160 ? ' ' : String.fromCharCode(code);
      }
      return '';
    }
    final name = m.group(3)?.toLowerCase();
    return _kHtmlNamedEntities[name] ?? m.group(0)!;
  });
}

/// Strips HTML tags, decodes named/numeric entities (e.g. `&nbsp;`),
/// preserves paragraph breaks, and collapses excess horizontal whitespace.
String cleanHtmlText(dynamic raw) {
  if (raw == null) return '';
  var text = raw
      .toString()
      .replaceAll(RegExp(r'[\u200B-\u200D\uFEFF]'), '')
      .replaceAll(_kBlockBreakTagRe, '\n')
      .replaceAll(_kHtmlTagRe, '');
  // Run two passes to clean double-encoded entities such as `&amp;nbsp;`.
  text = _decodeHtmlEntitiesOnce(text);
  if (text.contains('&')) {
    text = _decodeHtmlEntitiesOnce(text);
  }
  final lines = text
      .split('\n')
      .map((line) => line.replaceAll(RegExp(r'[\u00A0\u3000\s]+'), ' ').trim())
      .where((line) => line.isNotEmpty)
      .toList(growable: false);
  return lines.join('\n');
}
