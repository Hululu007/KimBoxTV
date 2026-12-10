import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'models.dart';
import 'playback_network.dart';
import 'windows_tls_trust.dart';

class ConfigParser {
  ConfigParser._();

  static const Map<String, String> _defaultHeaders = {
    'User-Agent': 'okhttp/4.12.0 FongMi/5.8.7',
    'Accept': '*/*',
  };

  @visibleForTesting
  static Dio? dioOverride;

  static Dio get _activeDio => dioOverride ?? _dio;

  static final Dio _dio = () {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
        responseType: ResponseType.bytes,
        headers: _defaultHeaders,
        validateStatus: (s) => s != null && s >= 200 && s < 400,
      ),
    );
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () =>
          PlaybackNetwork.configureHttpClientProxy(HttpClient()),
    );
    return dio;
  }();

  static Future<ParsedConfig> load(String url) async {
    var source = url.trim();
    if (!_isHttpUrl(source)) {
      source = _stripWrappingQuotes(source);
    }
    List<int> rawBytes;
    if (_isHttpUrl(source)) {
      try {
        final resp = await _activeDio.get<List<int>>(source);
        rawBytes = resp.data ?? const [];
      } catch (e) {
        if (!WindowsTlsTrust.canUseWinHttp ||
            !WindowsTlsTrust.isTlsOrTransportFailure(e)) {
          rethrow;
        }
        try {
          final winResp = await WindowsTlsTrust.winHttpGet(
            source,
            headers: _defaultHeaders,
            timeoutMs: 12000,
          );
          if (winResp.statusCode < 200 || winResp.statusCode >= 400) {
            throw HttpException('HTTP ${winResp.statusCode}',
                uri: Uri.tryParse(source));
          }
          rawBytes = winResp.body;
        } on MissingPluginException {
          throw e;
        }
      }
    } else {
      rawBytes = await File(source).readAsBytes();
    }
    return parseBytes(rawBytes, source);
  }

  static bool _isHttpUrl(String value) {
    final lower = value.toLowerCase();
    return lower.startsWith('http://') || lower.startsWith('https://');
  }

  static String _stripWrappingQuotes(String path) {
    if (path.length >= 2) {
      final first = path[0];
      final last = path[path.length - 1];
      if ((first == '"' && last == '"') || (first == "'" && last == "'")) {
        return path.substring(1, path.length - 1).trim();
      }
    }
    return path;
  }

  /// Parses raw response/file bytes, supporting binary-prefixed `**` payloads
  /// (e.g. disguised BMP/PNG/JPG + `**<base64>`) without failing UTF-8 decode.
  static ParsedConfig parseBytes(List<int> bytes, [String baseUrl = '']) {
    final cleanBytes = _stripUtf8BomBytes(bytes);
    final rawText = utf8.decode(cleanBytes, allowMalformed: true).trim();
    try {
      return parseText(rawText, baseUrl);
    } catch (e) {
      final starTail = _extractAfterDoubleStarBytes(cleanBytes);
      if (starTail != null) {
        final decoded = _decodeBase64Text(starTail);
        if (decoded != null) {
          final obj = _tryParseJsonObject(decoded);
          if (obj != null) return formatConfig(obj, baseUrl);
        }
      }
      rethrow;
    }
  }

  static List<int> _stripUtf8BomBytes(List<int> bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      return bytes.sublist(3);
    }
    return bytes;
  }

  static String? _extractAfterDoubleStarBytes(List<int> bytes) {
    for (var i = bytes.length - 2; i >= 0; i--) {
      if (bytes[i] == 0x2A && bytes[i + 1] == 0x2A) {
        final tail = bytes.sublist(i + 2);
        return utf8.decode(tail, allowMalformed: true).trim();
      }
    }
    return null;
  }

  static ParsedConfig parseText(String data, [String baseUrl = '']) {
    var raw = data.trim();
    if (raw.isNotEmpty && raw.codeUnitAt(0) == 0xFEFF) {
      raw = raw.substring(1).trim();
    }

    Object? lastError;
    try {
      final direct = jsonDecode(raw);
      if (direct is Map) {
        return formatConfig(Map<String, dynamic>.from(direct), baseUrl);
      }
      lastError = const FormatException('根节点不是 JSON 对象');
    } catch (e) {
      lastError = e;
    }

    final relaxed = _tryParseJsonObject(raw);
    if (relaxed != null) {
      return formatConfig(relaxed, baseUrl);
    }

    // 处理伪装头 + ** + base64（如图片壳/txt壳）
    if (raw.contains('**')) {
      final b64 = raw.split('**').last.trim();
      final decoded = _decodeBase64Text(b64);
      if (decoded != null) {
        final obj = _tryParseJsonObject(decoded);
        if (obj != null) {
          return formatConfig(obj, baseUrl);
        }
      }
    }

    // 处理纯 Base64（含换行、空白、URL-safe 字符或缺少 '=' 补位）
    final pureDecoded = _decodeBase64Text(raw);
    if (pureDecoded != null) {
      final obj = _tryParseJsonObject(pureDecoded);
      if (obj != null) {
        return formatConfig(obj, baseUrl);
      }
    }

    throw Exception('无法解析配置源，格式可能加密或不兼容: $lastError');
  }

  static Map<String, dynamic>? _tryParseJsonObject(String text) {
    var s = text.trim();
    if (s.isNotEmpty && s.codeUnitAt(0) == 0xFEFF) {
      s = s.substring(1).trim();
    }
    for (final candidate in [
      s,
      stripJsonComments(s),
      stripTrailingCommas(stripJsonComments(s)),
    ]) {
      if (candidate.isEmpty) continue;
      try {
        final obj = jsonDecode(candidate);
        if (obj is Map) {
          return Map<String, dynamic>.from(obj);
        }
      } catch (_) {}
    }
    return null;
  }

  static String? _decodeBase64Text(String input) {
    var compact = input.replaceAll(RegExp(r'\s+'), '');
    if (compact.isEmpty) return null;
    final dataUriIdx = compact.indexOf(';base64,');
    if (dataUriIdx >= 0) {
      compact = compact.substring(dataUriIdx + ';base64,'.length);
    }
    if (compact.contains('-') || compact.contains('_')) {
      compact = compact.replaceAll('-', '+').replaceAll('_', '/');
    }
    final rem = compact.length % 4;
    if (rem == 1) return null;
    if (rem > 1) {
      compact = compact.padRight(compact.length + (4 - rem), '=');
    }
    try {
      final decodedBytes = _stripUtf8BomBytes(base64.decode(compact));
      return utf8.decode(decodedBytes, allowMalformed: true).trim();
    } catch (_) {
      return null;
    }
  }

  /// 去掉 JSON 对象或数组末尾多余的逗号（字符串内保持不变）。
  static String stripTrailingCommas(String text) {
    final out = StringBuffer();
    var inStr = false;
    var quote = '';
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (inStr) {
        out.write(ch);
        if (ch == '\\' && i + 1 < text.length) {
          out.write(text[i + 1]);
          i++;
          continue;
        }
        if (ch == quote) {
          inStr = false;
          quote = '';
        }
        continue;
      }
      if (ch == '"' || ch == "'") {
        inStr = true;
        quote = ch;
        out.write(ch);
        continue;
      }
      if (ch == ',') {
        var j = i + 1;
        while (j < text.length && _isWhitespace(text.codeUnitAt(j))) {
          j++;
        }
        if (j < text.length && (text[j] == '}' || text[j] == ']')) {
          continue;
        }
      }
      out.write(ch);
    }
    return out.toString();
  }

  static bool _isWhitespace(int code) =>
      code == 0x20 || code == 0x09 || code == 0x0A || code == 0x0D;

  /// 去掉 JSON 里的 // 与 /* */ 注释（字符串内的 // 与 /* 不动，避免把 https:// 当注释）。
  static String stripJsonComments(String text) {
    if (!text.contains('//') && !text.contains('/*')) return text;
    final out = StringBuffer();
    var inStr = false;
    var quote = '';
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      final next = i + 1 < text.length ? text[i + 1] : '';
      if (inStr) {
        out.write(ch);
        if (ch == '\\') {
          if (i + 1 < text.length) {
            out.write(next);
            i++;
          }
          continue;
        }
        if (ch == quote) {
          inStr = false;
          quote = '';
        }
        continue;
      }
      if (ch == '"' || ch == "'") {
        inStr = true;
        quote = ch;
        out.write(ch);
        continue;
      }
      if (ch == '/' && next == '/') {
        while (i < text.length && text[i] != '\n') {
          i++;
        }
        out.write('\n');
        continue;
      }
      if (ch == '/' && next == '*') {
        i += 2;
        while (i < text.length &&
            !(text[i] == '*' &&
                i + 1 < text.length &&
                text[i + 1] == '/')) {
          i++;
        }
        i++;
        continue;
      }
      out.write(ch);
    }
    return out.toString();
  }

  /// Resolves relative `spider` / per-site `jar` paths (including `;md5;...`)
  /// against the config source [baseUrl] when needed.
  static String resolveResourceSpec(String rawSpec, String baseUrl) {
    final trimmed = rawSpec.trim();
    if (trimmed.isEmpty) return '';
    final md5Match = RegExp(r';md5;', caseSensitive: false).firstMatch(trimmed);
    final urlPart =
        md5Match != null ? trimmed.substring(0, md5Match.start).trim() : trimmed;
    final suffix = md5Match != null ? trimmed.substring(md5Match.start).trim() : '';
    if (urlPart.isEmpty) return '';

    final cleanBase = _stripWrappingQuotes(baseUrl.trim());
    final isHttpBase = cleanBase.isNotEmpty && _isHttpUrl(cleanBase);
    final lower = urlPart.toLowerCase();
    final isAbs = lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.startsWith('file://') ||
        (!isHttpBase && lower.startsWith('/')) ||
        RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(urlPart);
    if (isAbs || cleanBase.isEmpty) {
      return '$urlPart$suffix';
    }

    String resolved;
    if (isHttpBase) {
      try {
        resolved = Uri.parse(cleanBase).resolve(urlPart).toString();
      } catch (_) {
        resolved = urlPart;
      }
    } else {
      resolved = p.normalize(p.join(p.dirname(cleanBase), urlPart));
    }
    return '$resolved$suffix';
  }

  static ParsedConfig formatConfig(Map<String, dynamic> obj, String baseUrl) {
    final seenKeys = <String>{};
    final rawSites = obj['sites'] is List ? obj['sites'] as List : const [];
    final sites = <SiteInfo>[];

    for (var idx = 0; idx < rawSites.length; idx++) {
      final raw = rawSites[idx];
      final site = raw is Map
          ? Map<String, dynamic>.from(raw)
          : <String, dynamic>{};
      final rawName =
          (site['name'] ?? site['key'] ?? '站点 ${idx + 1}').toString().trim();
      var rawKey =
          (site['key'] ?? site['name'] ?? 'site_${idx + 1}').toString().trim();
      if (rawKey.isEmpty) rawKey = 'site_${idx + 1}';
      if (seenKeys.contains(rawKey)) {
        var n = idx + 1;
        while (seenKeys.contains('${rawKey}_$n')) {
          n++;
        }
        rawKey = '${rawKey}_$n';
      }
      seenKeys.add(rawKey);

      final apiStr = site['api'] is String ? site['api'] as String : '';
      final type = (site['type'] is num) ? (site['type'] as num).toInt() : 0;
      final apiPath = (Uri.tryParse(apiStr)?.path ?? apiStr).toLowerCase();
      final isDexSpider =
          type == 3 && (apiStr.startsWith('csp_') || !apiPath.endsWith('.js'));
      final siteJar = resolveResourceSpec(
        (site['jar'] ?? '').toString(),
        baseUrl,
      );

      sites.add(SiteInfo(
        key: rawKey,
        name: rawName,
        type: type,
        api: apiStr,
        ext: site['ext'] ?? '',
        jar: siteJar,
        isDexSpider: isDexSpider,
        searchable:
            site['searchable'] is num ? (site['searchable'] as num).toInt() : 1,
        changeable:
            site['changeable'] is num ? (site['changeable'] as num).toInt() : 1,
        categories: site['categories'] is List
            ? (site['categories'] as List).map((e) => e.toString()).toList()
            : const [],
      ));
    }

    return ParsedConfig(
      spider: resolveResourceSpec((obj['spider'] ?? '').toString(), baseUrl),
      wallpaper: (obj['wallpaper'] ?? '').toString(),
      logo: (obj['logo'] ?? '').toString(),
      sites: sites,
      parses: obj['parses'] is List ? List<dynamic>.from(obj['parses']) : const [],
      rules: obj['rules'] is List ? List<dynamic>.from(obj['rules']) : const [],
    );
  }
}
