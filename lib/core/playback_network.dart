import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Shared network/HTTP/proxy helpers for `libmpv` playback parity with KimBoKu.
class PlaybackNetwork {
  PlaybackNetwork._();

  static const String defaultPlaybackUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  static const List<String> mpvProtocolWhitelist = [
    'udp',
    'rtp',
    'tcp',
    'tls',
    'data',
    'file',
    'http',
    'https',
    'crypto',
    'httpproxy',
  ];

  static final String mpvDemuxerLavfOptions =
      'seg_max_retry=5,strict=experimental,allowed_extensions=ALL,protocol_whitelist=[${mpvProtocolWhitelist.join(',')}]';

  @visibleForTesting
  static String? Function()? systemProxyOverride;

  static String? _proxyCache;
  static DateTime? _proxyCachedAt;
  static Future<void>? _proxyWarmFuture;

  @visibleForTesting
  static void clearSystemProxyCacheForTest() {
    _proxyCache = null;
    _proxyCachedAt = null;
    _proxyWarmFuture = null;
  }

  static bool isLoopbackHost(String host) {
    final lower = host.trim().toLowerCase();
    return lower.isEmpty ||
        lower == 'localhost' ||
        lower == '::1' ||
        lower.startsWith('127.') ||
        lower == '0.0.0.0';
  }

  static bool isLoopbackUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return false;
    return isLoopbackHost(uri.host);
  }

  /// Adds browser `User-Agent` and origin `Referer` fallbacks only when the
  /// source did not provide them and [sourceUrl] points to a remote host.
  static Map<String, String> withBrowserHeaderFallbacks(
    Map<String, String>? headers,
    String sourceUrl,
  ) {
    final merged = <String, String>{...?headers};
    final uri = Uri.tryParse(sourceUrl.trim());
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        isLoopbackHost(uri.host)) {
      return merged;
    }
    bool hasHeader(String lowerName) => merged.entries.any(
        (e) => e.key.trim().toLowerCase() == lowerName && e.value.trim().isNotEmpty);
    if (!hasHeader('user-agent')) {
      merged['User-Agent'] = defaultPlaybackUserAgent;
    }
    if (!hasHeader('referer')) {
      final port = uri.hasPort ? ':${uri.port}' : '';
      merged['Referer'] = '${uri.scheme}://${uri.host}$port/';
    }
    return merged;
  }

  /// Only credential-bearing HLS playlists need Dart `/api/seg` segment
  /// proxying (for cross-origin `Cookie`/`Authorization` stripping). Plain
  /// `User-Agent`/`Referer`/`Origin` headers go natively through `libmpv`.
  static bool hasCredentialHeaders(Map<String, String>? headers) {
    if (headers == null || headers.isEmpty) return false;
    for (final entry in headers.entries) {
      final key = entry.key.trim().toLowerCase();
      if ((key == 'cookie' || key == 'authorization') &&
          entry.value.trim().isNotEmpty) {
        return true;
      }
    }
    return false;
  }

  static String findProxyForUri(Uri uri) {
    if (isLoopbackHost(uri.host)) return 'DIRECT';
    final proxy = systemProxy();
    if (proxy == null || proxy.isEmpty) return 'DIRECT';
    return 'PROXY $proxy; DIRECT';
  }

  static HttpClient configureHttpClientProxy(HttpClient client) {
    client.findProxy = findProxyForUri;
    return client;
  }

  static Future<void> warmSystemProxyAsync() async {
    if (!Platform.isWindows || systemProxyOverride != null) return;
    final pending = _proxyWarmFuture;
    if (pending != null) return pending;
    final future = () async {
      final val = await _readWindowsProxyAsync();
      _proxyCache = val;
      _proxyCachedAt = DateTime.now();
    }();
    _proxyWarmFuture = future;
    try {
      await future;
    } finally {
      if (identical(_proxyWarmFuture, future)) {
        _proxyWarmFuture = null;
      }
    }
  }

  /// Reads the active Windows system HTTP/HTTPS proxy (`ProxyEnable=1`),
  /// cached for 60 seconds. Once warmed, expired refreshes run asynchronously
  /// in the background so `open()` never stalls the UI isolate.
  static String? systemProxy() {
    final override = systemProxyOverride;
    if (override != null) return override();
    final now = DateTime.now();
    if (_proxyCachedAt != null) {
      if (now.difference(_proxyCachedAt!) >= const Duration(seconds: 60)) {
        unawaited(warmSystemProxyAsync());
      }
      return _proxyCache;
    }
    _proxyCachedAt = now;
    _proxyCache = Platform.isWindows ? _readWindowsProxy() : null;
    return _proxyCache;
  }

  static Future<String?> _readWindowsProxyAsync() async {
    try {
      const key =
          r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';
      final enable =
          await Process.run('reg', ['query', key, '/v', 'ProxyEnable']);
      if (!RegExp(r'ProxyEnable\s+REG_DWORD\s+0x0*1\b')
          .hasMatch('${enable.stdout}')) {
        return null;
      }
      final server =
          await Process.run('reg', ['query', key, '/v', 'ProxyServer']);
      final match =
          RegExp(r'ProxyServer\s+REG_SZ\s+(\S+)').firstMatch('${server.stdout}');
      return match == null ? null : parseProxyServer(match.group(1)!);
    } catch (_) {
      return null;
    }
  }

  static String? _readWindowsProxy() {
    try {
      const key =
          r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';
      final enable =
          Process.runSync('reg', ['query', key, '/v', 'ProxyEnable']);
      if (!RegExp(r'ProxyEnable\s+REG_DWORD\s+0x0*1\b')
          .hasMatch('${enable.stdout}')) {
        return null;
      }
      final server =
          Process.runSync('reg', ['query', key, '/v', 'ProxyServer']);
      final match =
          RegExp(r'ProxyServer\s+REG_SZ\s+(\S+)').firstMatch('${server.stdout}');
      return match == null ? null : parseProxyServer(match.group(1)!);
    } catch (_) {
      return null;
    }
  }

  /// Parses `127.0.0.1:7890`, `http=a:1;https=b:2`, or `http://h:p` into `host:port`.
  static String? parseProxyServer(String raw) {
    var value = raw.trim();
    if (value.isEmpty) return null;
    if (value.contains('=')) {
      final entries = <String, String>{};
      for (final part in value.split(';')) {
        final idx = part.indexOf('=');
        if (idx > 0) {
          entries[part.substring(0, idx).trim().toLowerCase()] =
              part.substring(idx + 1).trim();
        }
      }
      value = entries['https'] ?? entries['http'] ?? '';
      if (value.isEmpty) return null;
    }
    value = value.replaceFirst(RegExp(r'^[a-z]+://', caseSensitive: false), '');
    if (value.endsWith('/')) value = value.substring(0, value.length - 1);
    return RegExp(r'^[^\s:/]+:\d+$').hasMatch(value) ? value : null;
  }

  /// Resolves the `http-proxy` value to pass to `libmpv` for [playUrl]:
  /// - loopback URLs return `''` so `mpv` never routes local HTTP through a proxy;
  /// - remote URLs return `http://<proxy>` when [systemProxy] is active;
  /// - returns `null` when no system proxy is configured.
  static String? resolvePlaybackHttpProxy({
    required String playUrl,
    String? systemProxy,
  }) {
    if (isLoopbackUrl(playUrl)) {
      return '';
    }
    final trimmed = systemProxy?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    return trimmed.contains('://') ? trimmed : 'http://$trimmed';
  }

  /// `mpv` has only a global `http-proxy`; routing a `127.0.0.1` playlist proxy
  /// alongside remote segments through `http-proxy` fails loopback. When a
  /// Windows system proxy is active and [url] is remote, bypass local `.m3u8`
  /// proxying so `mpv` hits CDN segments via `http-proxy` and falls back to
  /// skip-mode ad detection.
  static bool shouldBypassHlsLocalProxy({
    required String url,
    String? systemProxy,
  }) {
    final proxy = systemProxy?.trim() ?? '';
    if (proxy.isEmpty) return false;
    final uri = Uri.tryParse(url.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    return !isLoopbackHost(uri.host);
  }
}
