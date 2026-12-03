import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import 'models.dart';

/// 内置「豆瓣热播」虚拟站点标识：仅负责发现与点击搜索，不入 `state.sites`。
const String kBuiltinDoubanSiteKey = 'builtin://douban';

bool isBuiltinDoubanSite(String key) => key == kBuiltinDoubanSiteKey;

class DoubanCategory {
  final String id;
  final String name;

  const DoubanCategory({required this.id, required this.name});
}

/// 豆瓣热播固定 24 类实测可用榜单（含 499/322/250/203 条大榜与细分类型/地区/口碑榜）。
const List<DoubanCategory> kDoubanCategories = <DoubanCategory>[
  DoubanCategory(id: 'movie_latest', name: '近期热门电影'),
  DoubanCategory(id: 'movie_hot_gaia', name: '豆瓣热门'),
  DoubanCategory(id: 'movie_showing', name: '影院热映'),
  DoubanCategory(id: 'movie_hot', name: '热播电影'),
  DoubanCategory(id: 'movie_top250', name: 'Top250'),
  DoubanCategory(id: 'tv_hot', name: '热播剧集'),
  DoubanCategory(id: 'tv_domestic', name: '国产剧'),
  DoubanCategory(id: 'tv_american', name: '美剧'),
  DoubanCategory(id: 'tv_korean', name: '韩剧'),
  DoubanCategory(id: 'tv_japanese', name: '日剧'),
  DoubanCategory(id: 'tv_animation', name: '热门动漫'),
  DoubanCategory(id: 'tv_documentary', name: '纪录片'),
  DoubanCategory(id: 'show_hot', name: '热播综艺'),
  DoubanCategory(id: 'show_domestic', name: '国内综艺'),
  DoubanCategory(id: 'show_foreign', name: '国外综艺'),
  DoubanCategory(id: 'movie_weekly_best', name: '电影口碑榜'),
  DoubanCategory(id: 'movie_real_time_hotest', name: '实时热门电影'),
  DoubanCategory(id: 'tv_chinese_best_weekly', name: '华语口碑剧'),
  DoubanCategory(id: 'tv_global_best_weekly', name: '全球口碑剧'),
  DoubanCategory(id: 'tv_real_time_hotest', name: '实时热门剧'),
  DoubanCategory(id: 'movie_scifi', name: '科幻片'),
  DoubanCategory(id: 'movie_comedy', name: '喜剧片'),
  DoubanCategory(id: 'movie_action', name: '动作片'),
  DoubanCategory(id: 'movie_love', name: '爱情片'),
];

class DoubanItem {
  final String id;
  final String title;
  final String poster;
  final String? score;
  final String? year;
  final String? subtitle;

  const DoubanItem({
    required this.id,
    required this.title,
    required this.poster,
    this.score,
    this.year,
    this.subtitle,
  });

  VideoItem toVodItem() => VideoItem(
        vodId: id,
        vodName: title,
        vodPic: poster,
        vodRemarks: subtitle ?? '',
        doubanScore: score ?? '',
        siteKey: kBuiltinDoubanSiteKey,
      );
}

class DoubanException implements Exception {
  final String message;

  const DoubanException(this.message);

  @override
  String toString() => message;
}

class DoubanPage {
  final List<DoubanItem> items;
  final int total;
  final int start;

  const DoubanPage({
    required this.items,
    required this.total,
    required this.start,
  });

  int get nextStart => start + items.length;

  /// 空页也视为到底，避免越界请求导致无限加载。
  bool get hasMore => items.isNotEmpty && nextStart < total;
}

typedef DoubanHttpGet = Future<String> Function(Uri uri);

/// 豆瓣「热播」数据源：提供 8 分钟内存分页缓存与同键并发请求合并。
class DoubanRepository {
  DoubanRepository({
    DoubanHttpGet? httpGet,
    this.cacheTtl = const Duration(minutes: 8),
  }) : _httpGet = httpGet ?? _dioGet;

  static final DoubanRepository instance = DoubanRepository();

  static const String browserUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/128.0.0.0 Safari/537.36';

  static const String _rexxarBase =
      'https://m.douban.com/rexxar/api/v2/subject_collection';

  static const int defaultPageSize = 24;
  static const int _maxCachedPages = 64;

  final DoubanHttpGet _httpGet;
  final Duration cacheTtl;

  final Map<String, _CacheEntry> _cache = <String, _CacheEntry>{};
  final Map<String, Future<DoubanPage>> _inflight =
      <String, Future<DoubanPage>>{};

  Future<DoubanPage> fetchPage(
    String collection, {
    int start = 0,
    int count = defaultPageSize,
    bool forceRefresh = false,
  }) {
    final key = '$collection:$start:$count';
    final cached = _cache[key];
    if (!forceRefresh && cached != null && !cached.isExpired) {
      return Future<DoubanPage>.value(cached.page);
    }
    final pending = _inflight[key];
    if (pending != null) return pending;
    final future = _fetch(collection, start, count, key);
    _inflight[key] = future;
    return future.whenComplete(() => _inflight.remove(key));
  }

  Future<DoubanPage> _fetch(
    String collection,
    int start,
    int count,
    String cacheKey,
  ) async {
    final uri = Uri.parse(
      '$_rexxarBase/$collection/items'
      '?start=$start&count=$count&items_only=1&for_mobile=1',
    );
    final String body;
    try {
      body = await _httpGet(uri);
    } on DoubanException {
      rethrow;
    } catch (error) {
      throw DoubanException('豆瓣接口请求失败：$error');
    }

    final page = parsePage(body, start: start);
    if (_cache.length >= _maxCachedPages && !_cache.containsKey(cacheKey)) {
      _cache.remove(_cache.keys.first);
    }
    _cache[cacheKey] = _CacheEntry(page, DateTime.now().add(cacheTtl));
    return page;
  }

  void clearCache() {
    _cache.clear();
  }

  static DoubanPage parsePage(String body, {int start = 0}) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException catch (error) {
      throw DoubanException('豆瓣接口返回的不是 JSON：${error.message}');
    }
    if (decoded is! Map) {
      throw const DoubanException('豆瓣接口返回结构异常');
    }
    final raw = decoded['subject_collection_items'];
    if (raw is! List) {
      throw const DoubanException('豆瓣接口未返回条目列表');
    }
    final items = <DoubanItem>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      final item = parseItem(entry);
      if (item != null) items.add(item);
    }
    return DoubanPage(
      items: List<DoubanItem>.unmodifiable(items),
      total: (decoded['total'] as num?)?.toInt() ?? start + items.length,
      start: start,
    );
  }

  static DoubanItem? parseItem(Map<dynamic, dynamic> raw) {
    final title = (raw['title'] ?? '').toString().trim();
    if (title.isEmpty) return null;
    final poster = _posterOf(raw);
    if (poster.isEmpty) return null;
    return DoubanItem(
      id: (raw['id'] ?? title).toString(),
      title: title,
      poster: poster,
      score: _scoreOf(raw),
      year: _nonEmpty(raw['year']),
      subtitle: _subtitleOf(raw),
    );
  }

  static String _posterOf(Map<dynamic, dynamic> raw) {
    final cover = raw['cover'];
    if (cover is Map) {
      final url = (cover['url'] ?? '').toString();
      if (url.isNotEmpty) return url;
    }
    final pic = raw['pic'];
    if (pic is Map) {
      for (final size in const <String>['large', 'normal', 'small']) {
        final url = (pic[size] ?? '').toString();
        if (url.isNotEmpty) return url;
      }
    }
    return '';
  }

  static String? _scoreOf(Map<dynamic, dynamic> raw) {
    final rating = raw['rating'];
    if (rating is! Map) return null;
    final value = rating['value'];
    if (value is! num || value <= 0) return null;
    return value.toStringAsFixed(1);
  }

  static String? _subtitleOf(Map<dynamic, dynamic> raw) {
    final episodes = _nonEmpty(raw['episodes_info']);
    if (episodes != null) return episodes;
    final card = _nonEmpty(raw['card_subtitle']);
    if (card == null) return null;
    final parts = card
        .split('/')
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .take(2)
        .join(' / ');
    return parts.isEmpty ? null : parts;
  }

  static String? _nonEmpty(Object? value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }

  /// 点片搜索关键词清洗：去除「第X季」「(2025)」「【】」等常见噪声；为空则退回原片名。
  static String searchKeyword(String title) {
    var value = title.trim();
    value = value.replaceAll('（', '(').replaceAll('）', ')');
    value = value.replaceAll(RegExp(r'[\(\[【][^\)\]】]*[\)\]】]'), ' ');
    value = value.replaceAll(RegExp(r'第[一二三四五六七八九十百0-9]+季'), ' ');
    value = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    return value.isEmpty ? title.trim() : value;
  }

  static final Dio _sharedDio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
      responseType: ResponseType.plain,
      headers: const <String, String>{
        'User-Agent': browserUserAgent,
        'Referer': 'https://m.douban.com/',
        'Accept': 'application/json, text/plain, */*',
      },
      validateStatus: (code) => code != null && code >= 200 && code < 300,
    ),
  );

  static Future<String> _dioGet(Uri uri) async {
    final response = await _sharedDio.getUri<String>(uri);
    final body = response.data;
    if (body == null || body.isEmpty) {
      throw const DoubanException('豆瓣接口返回空响应');
    }
    return body;
  }
}

class _CacheEntry {
  final DoubanPage page;
  final DateTime expiresAt;

  const _CacheEntry(this.page, this.expiresAt);

  bool get isExpired => DateTime.now().isAfter(expiresAt);
}
