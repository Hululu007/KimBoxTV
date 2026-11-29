import 'dart:convert';
import 'package:dio/dio.dart';

class SearchSuggestion {
  final String title;
  final String? subtitle;
  final int score;

  const SearchSuggestion({
    required this.title,
    this.subtitle,
    this.score = 0,
  });
}

class SearchSuggestService {
  SearchSuggestService._();

  static const Duration _timeout = Duration(milliseconds: 2500);
  static const Duration _cacheTtl = Duration(minutes: 10);
  static const int _maxCacheEntries = 64;

  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: _timeout,
      receiveTimeout: _timeout,
      responseType: ResponseType.plain,
      headers: const {
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
                '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
        'Accept': 'application/json, text/plain, */*',
      },
    ),
  );

  static final Map<String, ({DateTime at, List<SearchSuggestion> items})>
      _cache = {};

  static final RegExp _noisePattern = RegExp(
    r'(深度解读|解读|解说|花絮|陪看|直播|云包场|预告|定档|造型|大结局|抢先看|幕后|免费全集|全集免费|完整版|在线观看|剧情|原著小说|小说|开播时间|开播|上线|新剧|剧集|演员表|全集)',
  );

  static void clearCache() => _cache.clear();

  static void seedCache(String query, List<SearchSuggestion> items) {
    final key = query.trim().toLowerCase();
    if (key.isEmpty) return;
    _cache[key] = (at: DateTime.now(), items: items);
  }

  static Future<List<SearchSuggestion>> suggest(
    String rawQuery, {
    int limit = 10,
  }) async {
    final query = rawQuery.trim();
    if (query.isEmpty) return const [];

    final cacheKey = query.toLowerCase();
    final cached = _cache[cacheKey];
    if (cached != null && DateTime.now().difference(cached.at) < _cacheTtl) {
      return cached.items.take(limit).toList(growable: false);
    }

    final results = await Future.wait<Map<String, dynamic>?>([
      _fetchJson(
        'https://tip.soku.com/search_tip_1',
        {'query': query, 'site': '2'},
      ),
      _fetchJson(
        'https://suggest.video.iqiyi.com/',
        {'key': query, 'platform': '11', 'rltnum': '10'},
      ),
    ]);

    final merged = parseAndMerge(results[0], results[1], limit: limit);
    if (merged.isNotEmpty) {
      if (_cache.length >= _maxCacheEntries) {
        _cache.remove(_cache.keys.first);
      }
      _cache[cacheKey] = (at: DateTime.now(), items: merged);
    }
    return merged;
  }

  static Future<Map<String, dynamic>?> _fetchJson(
    String url,
    Map<String, dynamic> params,
  ) async {
    try {
      final resp = await _dio.get<String>(url, queryParameters: params);
      final raw = (resp.data ?? '').trim();
      if (raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Parses raw Youku (soku) and iQIYI suggestion JSON maps, ranks clean show
  /// titles ahead of derivative clips/commentary noise, and deduplicates.
  static List<SearchSuggestion> parseAndMerge(
    Map<String, dynamic>? youkuJson,
    Map<String, dynamic>? iqiyiJson, {
    int limit = 10,
  }) {
    final byKey = <String, _MergedEntry>{};
    int seq = 0;

    void addCandidate(String rawTitle, {String? subtitle, required int baseScore}) {
      final title = rawTitle.trim();
      if (title.isEmpty) return;
      final key = title.toLowerCase();
      final isNoise = _noisePattern.hasMatch(title);
      final cleanBonus = isNoise ? -40 : 25;
      final shortBonus = title.length <= 12 ? 5 : 0;
      final score = baseScore + cleanBonus + shortBonus;

      final existing = byKey[key];
      if (existing == null) {
        byKey[key] = _MergedEntry(
          title: title,
          subtitle: subtitle,
          score: score,
          order: seq++,
        );
      } else {
        if ((existing.subtitle == null || existing.subtitle!.isEmpty) &&
            subtitle != null &&
            subtitle.isNotEmpty) {
          existing.subtitle = subtitle;
        }
        if (score > existing.score) {
          existing.score = score;
        }
      }
    }

    final iqiyiList = iqiyiJson?['data'];
    if (iqiyiList is List) {
      for (int i = 0; i < iqiyiList.length; i++) {
        final item = iqiyiList[i];
        if (item is! Map) continue;
        final name = (item['name'] ?? '').toString().trim();
        final cname = (item['cname'] ?? '').toString().trim();
        final year = item['year'];
        String? sub;
        var hasStructuredMeta = false;
        if (cname.isNotEmpty) {
          hasStructuredMeta = true;
          final yearStr =
              (year is num && year >= 1900 && year <= 2100) ? ' · ${year.toInt()}' : '';
          sub = '$cname$yearStr';
        }
        final score = (hasStructuredMeta ? 120 : 80) - i * 4;
        addCandidate(name, subtitle: sub, baseScore: score);
      }
    }

    final youkuList = youkuJson?['r'];
    if (youkuList is List) {
      for (int i = 0; i < youkuList.length; i++) {
        final item = youkuList[i];
        if (item is! Map) continue;
        final word = (item['w'] ?? '').toString().trim();
        final k = item['k'];
        final isPrimaryKind = k == 1 || k == 5;
        final score = (isPrimaryKind ? 110 : 75) - i * 4;
        addCandidate(word, baseScore: score);
      }
    }

    final sorted = byKey.values.toList()
      ..sort((a, b) {
        final cmp = b.score.compareTo(a.score);
        return cmp != 0 ? cmp : a.order.compareTo(b.order);
      });

    return sorted
        .take(limit)
        .map((e) => SearchSuggestion(
              title: e.title,
              subtitle: e.subtitle,
              score: e.score,
            ))
        .toList(growable: false);
  }
}

class _MergedEntry {
  final String title;
  String? subtitle;
  int score;
  final int order;

  _MergedEntry({
    required this.title,
    this.subtitle,
    required this.score,
    required this.order,
  });
}
