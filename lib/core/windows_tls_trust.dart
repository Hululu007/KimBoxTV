import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'app_logger.dart';

/// Bridges Windows system root CA trust and native WinHTTP (Schannel) fallback
/// into Dart's BoringSSL networking stack.
class WindowsTlsTrust {
  WindowsTlsTrust._();

  static const MethodChannel _channel = MethodChannel('kimbox/windows_tls');

  static bool _initialized = false;
  static int _loadedRootCount = 0;

  static int get loadedRootCount => _loadedRootCount;

  @visibleForTesting
  static Future<List<String>> Function()? rootPemsLoaderOverride;

  @visibleForTesting
  static Future<({int statusCode, Uint8List body})> Function(
    String url,
    Map<String, String> headers,
    int timeoutMs,
  )? winHttpGetOverride;

  @visibleForTesting
  static Future<({int statusCode, int bytesWritten})> Function(
    String url,
    String savePath,
    Map<String, String> headers,
    int timeoutMs,
  )? winHttpDownloadOverride;

  @visibleForTesting
  static void resetForTest() {
    _initialized = false;
    _loadedRootCount = 0;
    rootPemsLoaderOverride = null;
    winHttpGetOverride = null;
    winHttpDownloadOverride = null;
  }

  /// Loads trusted root CAs from Windows `ROOT` store into
  /// [SecurityContext.defaultContext], keeping Dart's built-in Mozilla roots.
  static Future<void> ensureInitialized() async {
    if (_initialized) return;
    _initialized = true;
    if (!Platform.isWindows && rootPemsLoaderOverride == null) return;
    try {
      final loader = rootPemsLoaderOverride;
      final List<String> pems;
      if (loader != null) {
        pems = await loader();
      } else {
        final raw =
            await _channel.invokeListMethod<String>('getRootCertificatesPem');
        pems = raw ?? const <String>[];
      }
      _loadedRootCount =
          applyRootCertificatesPem(pems, SecurityContext.defaultContext);
    } on MissingPluginException {
      // Headless unit tests without Windows native host.
    } catch (e) {
      AppLogger.log('tls', 'Windows root store sync skipped: $e');
    }
  }

  /// Applies PEM-encoded root certificates to [target]. Tries one bulk load
  /// first and falls back to per-certificate insertion if any single cert fails.
  @visibleForTesting
  static int applyRootCertificatesPem(
    List<String> pems,
    SecurityContext target,
  ) {
    final clean = <String>[];
    for (final raw in pems) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      clean.add('$trimmed\n');
    }
    if (clean.isEmpty) return 0;

    try {
      target.setTrustedCertificatesBytes(utf8.encode(clean.join()));
      return clean.length;
    } catch (_) {
      var loaded = 0;
      for (final pem in clean) {
        try {
          target.setTrustedCertificatesBytes(utf8.encode(pem));
          loaded++;
        } catch (_) {}
      }
      return loaded;
    }
  }

  static bool isTlsOrTransportFailure(Object error) {
    if (error is TlsException || error is SocketException) return true;
    if (error is DioException) {
      if (error.type == DioExceptionType.badCertificate ||
          error.type == DioExceptionType.connectionError) {
        return true;
      }
      final inner = error.error;
      if (inner != null && isTlsOrTransportFailure(inner)) {
        return true;
      }
      final msg = '${error.message ?? ''} ${error.error ?? ''}'.toUpperCase();
      if (_matchesTlsOrProxyText(msg)) return true;
    }
    return _matchesTlsOrProxyText(error.toString().toUpperCase());
  }

  static bool _matchesTlsOrProxyText(String upper) {
    return upper.contains('CERTIFICATE_VERIFY_FAILED') ||
        upper.contains('HANDSHAKE') ||
        upper.contains('TLSV1') ||
        upper.contains('TLS_ERROR') ||
        upper.contains('UNABLE TO GET LOCAL ISSUER CERTIFICATE') ||
        upper.contains('CONNECTION CLOSED BEFORE FULL HEADER');
  }

  static bool get canUseWinHttp =>
      Platform.isWindows ||
      winHttpGetOverride != null ||
      winHttpDownloadOverride != null;

  static Future<({int statusCode, Uint8List body})> winHttpGet(
    String url, {
    Map<String, String> headers = const {},
    int timeoutMs = 20000,
  }) async {
    final override = winHttpGetOverride;
    if (override != null) {
      return override(url, headers, timeoutMs);
    }
    final res = await _channel.invokeMapMethod<String, dynamic>('winHttpGet', {
      'url': url,
      'headers': headers,
      'timeoutMs': timeoutMs,
    });
    if (res == null) {
      throw const HttpException('WinHTTP returned null response');
    }
    final statusCode = (res['statusCode'] as num?)?.toInt() ?? 0;
    final rawBody = res['body'];
    final body = rawBody is Uint8List
        ? rawBody
        : rawBody is List<int>
            ? Uint8List.fromList(rawBody)
            : Uint8List(0);
    return (statusCode: statusCode, body: body);
  }

  static Future<({int statusCode, int bytesWritten})> winHttpDownload(
    String url,
    String savePath, {
    Map<String, String> headers = const {},
    int timeoutMs = 120000,
    void Function(int bytes)? onBytesProgress,
  }) async {
    final override = winHttpDownloadOverride;
    if (override != null) {
      return override(url, savePath, headers, timeoutMs);
    }
    Timer? pollTimer;
    if (onBytesProgress != null) {
      pollTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
        try {
          final f = File(savePath);
          if (f.existsSync()) {
            onBytesProgress(f.lengthSync());
          }
        } catch (_) {}
      });
    }
    try {
      final res =
          await _channel.invokeMapMethod<String, dynamic>('winHttpDownload', {
        'url': url,
        'savePath': savePath,
        'headers': headers,
        'timeoutMs': timeoutMs,
      });
      if (res == null) {
        throw const HttpException('WinHTTP download returned null response');
      }
      final statusCode = (res['statusCode'] as num?)?.toInt() ?? 0;
      final bytesWritten = (res['bytesWritten'] as num?)?.toInt() ?? 0;
      return (statusCode: statusCode, bytesWritten: bytesWritten);
    } finally {
      pollTimer?.cancel();
    }
  }

  static String formatTlsFriendlyError(Object error) {
    final upper = error.toString().toUpperCase();
    if (upper.contains('CERTIFICATE_VERIFY_FAILED') ||
        upper.contains('12175') ||
        upper.contains('HANDSHAKE') ||
        error is TlsException ||
        (error is DioException && error.error is TlsException)) {
      return 'TLS 证书校验失败（可能受系统代理、杀毒软件 HTTPS 扫描或网络劫持影响）';
    }
    if (error is DioException) {
      if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.sendTimeout) {
        return '连接超时，请检查网络或代理设置';
      }
      if (error.type == DioExceptionType.connectionError ||
          error.error is SocketException) {
        return '网络连接失败，请检查网络或代理设置';
      }
    }
    return error.toString().replaceFirst('Exception: ', '');
  }
}
