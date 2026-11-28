import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'app_logger.dart';
import 'local_http_server.dart';
import 'paths.dart';

/// Pre-fetches, unwraps, caches, and serves disguised TVBox spider JARs
/// (e.g. `.jpg` / `.png` / `.bmp` / polyglot image+ZIP / relative or UA-gated URLs)
/// over local HTTP so the JVM companion loads them cleanly as standard `.jar`s.
class SpiderJarResolver {
  SpiderJarResolver._();

  static final Map<String, ({String token, String filePath, String md5Hex})>
      _resolvedCache = {};
  static final Map<String, Future<String>> _inflight = {};

  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 45),
      responseType: ResponseType.bytes,
      followRedirects: true,
      maxRedirects: 8,
      validateStatus: (_) => true,
    ),
  );

  static void clearMemoryCache() {
    _resolvedCache.clear();
  }

  /// Splits `urlOrPath;md5;hash` cleanly (case-insensitive `;md5;`).
  static ({String target, String md5Hint}) splitMd5Spec(String rawSpec) {
    final trimmed = rawSpec.trim();
    if (trimmed.isEmpty) return (target: '', md5Hint: '');
    final m = RegExp(r';md5;', caseSensitive: false).firstMatch(trimmed);
    if (m == null) return (target: trimmed, md5Hint: '');
    return (
      target: trimmed.substring(0, m.start).trim(),
      md5Hint: trimmed.substring(m.end).trim().toLowerCase(),
    );
  }

  /// Strips an image/padding prefix from polyglot `image + ZIP/JAR` files
  /// using ZIP EOCD offset verification. Plain ZIPs, raw DEX, and encrypted
  /// shell blobs are returned untouched (`strippedPrefix == 0`).
  static ({Uint8List bytes, int strippedPrefix}) extractArchiveBytes(
    Uint8List raw,
  ) {
    if (raw.length >= 4 && _isZipHeaderAt(raw, 0)) {
      return (bytes: raw, strippedPrefix: 0);
    }
    if (raw.length < 22) {
      return (bytes: raw, strippedPrefix: 0);
    }

    final minPos = raw.length > 65557 ? raw.length - 65557 : 0;
    for (var pos = raw.length - 22; pos >= minPos; pos--) {
      if (raw[pos] == 0x50 &&
          raw[pos + 1] == 0x4B &&
          raw[pos + 2] == 0x05 &&
          raw[pos + 3] == 0x06) {
        final commentLen = _readU16LE(raw, pos + 20);
        if (pos + 22 + commentLen != raw.length) continue;
        final cdSize = _readU32LE(raw, pos + 12);
        final cdOffset = _readU32LE(raw, pos + 16);
        final prefixLen = pos - cdSize - cdOffset;
        if (prefixLen > 0 &&
            prefixLen + 4 <= pos &&
            _isZipHeaderAt(raw, prefixLen)) {
          return (
            bytes: Uint8List.sublistView(raw, prefixLen),
            strippedPrefix: prefixLen,
          );
        }
      }
    }
    return (bytes: raw, strippedPrefix: 0);
  }

  static bool _isZipHeaderAt(Uint8List b, int offset) {
    if (offset + 4 > b.length) return false;
    return b[offset] == 0x50 &&
        b[offset + 1] == 0x4B &&
        ((b[offset + 2] == 0x03 && b[offset + 3] == 0x04) ||
            (b[offset + 2] == 0x05 && b[offset + 3] == 0x06) ||
            (b[offset + 2] == 0x01 && b[offset + 3] == 0x02));
  }

  static int _readU16LE(Uint8List b, int off) => b[off] | (b[off + 1] << 8);

  static int _readU32LE(Uint8List b, int off) =>
      b[off] | (b[off + 1] << 8) | (b[off + 2] << 16) | (b[off + 3] << 24);

  /// Resolves [rawJarSpec] into a clean loopback `.jar` URL (or local `.jar` path
  /// when [LocalHttpServer] isn't bound), unwrapping disguised `.jpg`/`.png`/polyglot
  /// headers while preserving compatibility with JVM `HardshellPipeline`.
  static Future<String> resolve(String rawJarSpec) async {
    final trimmed = rawJarSpec.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.contains('/api/spider-jar/')) return trimmed;

    final mem = _resolvedCache[trimmed];
    if (mem != null && File(mem.filePath).existsSync()) {
      return _publishAndFormat(mem.token, mem.filePath, mem.md5Hex);
    }

    final existing = _inflight[trimmed];
    if (existing != null) return existing;

    final future = _resolveUncached(trimmed).whenComplete(() {
      _inflight.remove(trimmed);
    });
    _inflight[trimmed] = future;
    return future;
  }

  static String _publishAndFormat(
    String token,
    String filePath,
    String md5Hex,
  ) {
    LocalHttpServer.registerSpiderJar(token, filePath);
    return LocalHttpServer.spiderJarUrl(token, md5Hex: md5Hex) ?? filePath;
  }

  static Future<String> _resolveUncached(String spec) async {
    final parts = splitMd5Spec(spec);
    if (parts.target.isEmpty) return '';

    final token = sha256.convert(utf8.encode(spec)).toString().substring(0, 24);
    final cacheFile = File(p.join(AppPaths.cacheDir, 'spiders', '$token.jar'));

    if (cacheFile.existsSync() && cacheFile.lengthSync() > 0) {
      try {
        final existingBytes = await cacheFile.readAsBytes();
        final actualMd5 = md5.convert(existingBytes).toString();
        _resolvedCache[spec] = (
          token: token,
          filePath: cacheFile.path,
          md5Hex: actualMd5,
        );
        return _publishAndFormat(token, cacheFile.path, actualMd5);
      } catch (_) {}
    }

    Uint8List rawBytes;
    try {
      rawBytes = await _fetchBytes(parts.target);
    } catch (e) {
      AppLogger.log('spider', 'pre-fetch jar failed ($spec): $e');
      return spec;
    }

    if (rawBytes.isEmpty) {
      AppLogger.log('spider', 'pre-fetch jar empty ($spec)');
      return spec;
    }

    final rawMd5 = md5.convert(rawBytes).toString();
    if (parts.md5Hint.isNotEmpty && rawMd5 != parts.md5Hint) {
      AppLogger.log(
        'spider',
        'jar md5 mismatch (${parts.target}): expected=${parts.md5Hint}, actual=$rawMd5',
      );
    }

    final extracted = extractArchiveBytes(rawBytes);
    if (extracted.strippedPrefix > 0) {
      AppLogger.log(
        'spider',
        'unwrapped polyglot spider prefix=${extracted.strippedPrefix}B from ${parts.target}',
      );
    }
    final outBytes = extracted.bytes;
    final actualMd5 =
        extracted.strippedPrefix > 0 ? md5.convert(outBytes).toString() : rawMd5;

    try {
      cacheFile.parent.createSync(recursive: true);
      final tmp = File('${cacheFile.path}.tmp');
      await tmp.writeAsBytes(outBytes, flush: true);
      if (cacheFile.existsSync()) cacheFile.deleteSync();
      await tmp.rename(cacheFile.path);
    } catch (e) {
      AppLogger.log('spider', 'cache jar write failed ($spec): $e');
      return spec;
    }

    _resolvedCache[spec] = (
      token: token,
      filePath: cacheFile.path,
      md5Hex: actualMd5,
    );
    return _publishAndFormat(token, cacheFile.path, actualMd5);
  }

  static Future<Uint8List> _fetchBytes(String target) async {
    final lower = target.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      final resp1 = await _dio.get<List<int>>(
        target,
        options: Options(headers: const {
          'User-Agent': 'okhttp/4.12.0 FongMi/5.8.7',
          'Accept': '*/*',
        }),
      );
      if ((resp1.statusCode ?? 0) >= 200 &&
          (resp1.statusCode ?? 0) < 400 &&
          (resp1.data?.isNotEmpty ?? false)) {
        return Uint8List.fromList(resp1.data!);
      }

      final uri = Uri.tryParse(target);
      final origin = (uri != null && uri.host.isNotEmpty)
          ? '${uri.scheme}://${uri.host}/'
          : '';
      final resp2 = await _dio.get<List<int>>(
        target,
        options: Options(headers: {
          'User-Agent': LocalHttpServer.desktopUa,
          'Accept': '*/*',
          if (origin.isNotEmpty) 'Referer': origin,
        }),
      );
      if ((resp2.statusCode ?? 0) >= 200 &&
          (resp2.statusCode ?? 0) < 400 &&
          (resp2.data?.isNotEmpty ?? false)) {
        return Uint8List.fromList(resp2.data!);
      }
      throw HttpException(
        'HTTP ${resp2.statusCode ?? resp1.statusCode ?? 0}',
        uri: uri,
      );
    }

    var localPath = target;
    if (lower.startsWith('file://')) {
      localPath = Uri.parse(target).toFilePath(windows: Platform.isWindows);
    }
    return File(localPath).readAsBytes();
  }
}
