import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'hls_ad_filter.dart';
import 'models.dart';
import 'playback_network.dart';

class LocalHttpServer {
  LocalHttpServer._();

  static const String desktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

  static HttpServer? _server;
  static int port = 0;
  static Future<void>? _starting;
  static int _serverEpoch = 0;

  static final Map<String, ({String text, DateTime ts, String url})> _hlsCache =
      {};
  static const Duration _hlsTtl = Duration(hours: 6);
  static const int _hlsMax = 200;

  static final Map<String, ({Uint8List buf, String type, DateTime ts})>
      _imgCache = {};
  static const int _imgCacheMax = 120;
  static const Duration _imgTtl = Duration(hours: 1);
  static final _imgHostActive = <String, int>{};

  static final _probeCache = <String, ProbeResult>{};
  static final _resolveCache = <String, String>{};
  static final _adsCache =
      <String, ({AdAnalysisResult result, DateTime ts})>{};
  static final Map<String, String> _spiderJarFiles = {};

  static void registerSpiderJar(String token, String filePath) {
    _spiderJarFiles[token] = filePath;
  }

  static String? spiderJarUrl(String token, {String? md5Hex}) {
    if (port <= 0) return null;
    final suffix = (md5Hex != null && md5Hex.isNotEmpty) ? ';md5;$md5Hex' : '';
    return 'http://127.0.0.1:$port/api/spider-jar/$token.jar$suffix';
  }

  static IOHttpClientAdapter _buildHttpAdapter() {
    return IOHttpClientAdapter(
      createHttpClient: () {
        final client = HttpClient();
        client.idleTimeout = const Duration(seconds: 3);
        return PlaybackNetwork.configureHttpClientProxy(client);
      },
    );
  }

  static final Dio _dio = () {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        followRedirects: true,
        maxRedirects: 5,
        validateStatus: (_) => true,
      ),
    );
    dio.httpClientAdapter = _buildHttpAdapter();
    return dio;
  }();

  static void resetHttpClientForTest() {
    _dio.httpClientAdapter.close(force: true);
    _dio.httpClientAdapter = _buildHttpAdapter();
  }

  static bool _isSameOrSubHost(String a, String b) {
    final la = a.toLowerCase();
    final lb = b.toLowerCase();
    if (la.isEmpty || lb.isEmpty) return false;
    return la == lb || lb.endsWith('.$la') || la.endsWith('.$lb');
  }

  static Future<Response<T>> _getGuarded<T>(
    String initialUrl, {
    required ResponseType responseType,
    required Duration receiveTimeout,
    Duration? sendTimeout,
    required Map<String, String> headers,
    int maxRedirects = 5,
  }) async {
    var currentUrl = initialUrl;
    var reqHeaders = Map<String, String>.from(headers);
    for (var hop = 0; hop <= maxRedirects; hop++) {
      final curUri = Uri.tryParse(currentUrl);
      if (curUri == null ||
          !RegExp(r'^https?$', caseSensitive: false).hasMatch(curUri.scheme) ||
          curUri.host.isEmpty ||
          _isPrivateHost(curUri.host)) {
        throw HttpException('Blocked unsafe URL host', uri: curUri);
      }
      await _ensureSafeResolvedHost(curUri.host, uri: curUri);
      final resp = await _dio.get<T>(
        currentUrl,
        options: Options(
          responseType: responseType,
          receiveTimeout: receiveTimeout,
          sendTimeout: sendTimeout,
          headers: reqHeaders,
          followRedirects: false,
        ),
      );
      final status = resp.statusCode ?? 0;
      final loc = resp.headers.value('location')?.trim();
      if (status >= 300 && status < 400 && loc != null && loc.isNotEmpty) {
        if (responseType == ResponseType.stream && resp.data is ResponseBody) {
          try {
            await (resp.data as ResponseBody).stream.drain<void>();
          } catch (_) {}
        }
        if (hop == maxRedirects) {
          throw HttpException('Too many redirects', uri: curUri);
        }
        final nextUri = curUri.resolve(loc);
        if (!RegExp(r'^https?$', caseSensitive: false).hasMatch(nextUri.scheme) ||
            nextUri.host.isEmpty ||
            _isPrivateHost(nextUri.host)) {
          throw HttpException('Blocked redirect host', uri: nextUri);
        }
        await _ensureSafeResolvedHost(nextUri.host, uri: nextUri);
        if (!_isSameOrSubHost(curUri.host, nextUri.host)) {
          reqHeaders = Map<String, String>.fromEntries(
            reqHeaders.entries.where((e) {
              final lk = e.key.toLowerCase();
              return lk != 'cookie' && lk != 'authorization';
            }),
          );
        }
        currentUrl = nextUri.toString();
        continue;
      }
      return resp;
    }
    throw const HttpException('Redirect loop');
  }

  static Future<void> start() async {
    if (_server != null) return;
    final pending = _starting;
    if (pending != null) return pending;
    final myEpoch = _serverEpoch;
    final future = () async {
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      if (myEpoch != _serverEpoch) {
        await srv.close(force: true);
        return;
      }
      srv.autoCompress = false;
      _server = srv;
      port = srv.port;
      srv.listen(_handleRequest);
    }();
    _starting = future;
    try {
      await future;
    } finally {
      if (identical(_starting, future)) _starting = null;
    }
  }

  static Future<void> stop() async {
    _serverEpoch++;
    await _server?.close(force: true);
    _server = null;
    port = 0;
  }

  static void _handleRequest(HttpRequest req) async {
    final path = req.uri.path;
    try {
      if (path.startsWith('/api/hls/')) {
        final token = path
            .substring('/api/hls/'.length)
            .replaceAll(RegExp(r'\.m3u8$', caseSensitive: false), '');
        _pruneHlsCache();
        final hit = _hlsCache[token];
        if (hit == null) {
          req.response.statusCode = 404;
          req.response.write('playlist not found');
          await req.response.close();
          return;
        }
        req.response.headers.set('Content-Type', 'application/vnd.apple.mpegurl');
        req.response.headers.set('Cache-Control', 'no-store');
        final bytes = utf8.encode(hit.text);
        req.response.contentLength = bytes.length;
        req.response.add(bytes);
        await req.response.close();
        return;
      }

      if (path == '/api/seg') {
        await _handleSeg(req);
        return;
      }

      if (path == '/api/img') {
        await _handleImg(req);
        return;
      }

      if (path.startsWith('/api/spider-jar/')) {
        await _handleSpiderJar(req, path);
        return;
      }

      req.response.statusCode = 404;
      await req.response.close();
    } catch (_) {
      try {
        req.response.statusCode = 500;
        await req.response.close();
      } catch (_) {}
    }
  }

  static const _headerDeny = {
    'host',
    'content-length',
    'connection',
    'keep-alive',
    'transfer-encoding',
    'te',
    'trailer',
    'upgrade',
    'proxy-connection',
    'proxy-authenticate',
    'proxy-authorization',
    'range',
  };

  static Map<String, String> sanitizeHeaders(Map<String, String>? extra) {
    final out = <String, String>{'User-Agent': desktopUa};
    if (extra == null) return out;
    extra.forEach((k, v) {
      final lower = k.trim().toLowerCase();
      if (lower.isEmpty ||
          _headerDeny.contains(lower) ||
          !RegExp(r'^[a-z0-9-]+$').hasMatch(lower)) {
        return;
      }
      final clean = v.replaceAll(RegExp(r'[\r\n]'), ' ').trim();
      if (clean.isNotEmpty) {
        out.removeWhere((ek, _) => ek.toLowerCase() == lower);
        out[k.trim()] = clean.length > 2048 ? clean.substring(0, 2048) : clean;
      }
    });
    return out;
  }

  static Future<void> _handleSpiderJar(HttpRequest req, String path) async {
    final token = path
        .substring('/api/spider-jar/'.length)
        .replaceAll(RegExp(r'\.jar$', caseSensitive: false), '');
    final filePath = _spiderJarFiles[token];
    if (filePath == null) {
      req.response.statusCode = 404;
      await req.response.close();
      return;
    }
    final file = File(filePath);
    if (!file.existsSync()) {
      req.response.statusCode = 404;
      await req.response.close();
      return;
    }
    req.response.headers.set('Content-Type', 'application/java-archive');
    req.response.headers.set('Cache-Control', 'no-store');
    req.response.contentLength = file.lengthSync();
    await req.response.addStream(file.openRead());
    await req.response.close();
  }

  static ({int status, String error, Uri? uri}) validateProxyTarget(
      String target) {
    final trimmed = target.trim();
    final uri = Uri.tryParse(trimmed);
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(trimmed) ||
        uri == null ||
        uri.host.isEmpty) {
      return (status: 400, error: 'bad url', uri: null);
    }
    if (_isPrivateHost(uri.host)) {
      return (status: 403, error: 'forbidden host', uri: null);
    }
    return (status: 200, error: '', uri: uri);
  }

  static Future<void> _handleSeg(HttpRequest req) async {
    final target = (req.uri.queryParameters['u'] ?? '').trim();
    final check = validateProxyTarget(target);
    if (check.status != 200 || check.uri == null) {
      req.response.statusCode = check.status;
      req.response.write(check.error);
      await req.response.close();
      return;
    }

    Map<String, String> extra = {};
    final rawH = req.uri.queryParameters['h'];
    if (rawH != null && rawH.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawH);
        if (decoded is Map) {
          extra = decoded.map((k, v) => MapEntry(k.toString(), v.toString()));
        }
      } catch (_) {}
    }

    final headers = sanitizeHeaders(extra);
    final range = req.headers.value('range');
    if (range != null) headers['Range'] = range;

    var headersSent = false;
    try {
      final resp = await _getGuarded<ResponseBody>(
        target,
        responseType: ResponseType.stream,
        receiveTimeout: const Duration(seconds: 30),
        sendTimeout: const Duration(seconds: 30),
        headers: headers,
      );
      final status = resp.statusCode ?? 502;
      if (status < 200 || status >= 400) {
        try {
          await resp.data?.stream.drain<void>();
        } catch (_) {}
        req.response.statusCode = status;
        await req.response.close();
        return;
      }
      req.response.statusCode = status == 206 ? 206 : 200;
      final hasEncoding =
          (resp.headers.value('content-encoding') ?? '').trim().isNotEmpty;
      for (final k in const [
        'content-type',
        'content-length',
        'content-range',
        'accept-ranges',
        'cache-control',
      ]) {
        if (hasEncoding && k == 'content-length') continue;
        final v = resp.headers.value(k);
        if (v != null) req.response.headers.set(k, v);
      }
      headersSent = true;
      final stream = resp.data?.stream;
      if (stream != null) {
        await for (final chunk in stream) {
          req.response.add(chunk);
        }
      }
      await req.response.close();
    } catch (_) {
      if (!headersSent) {
        req.response.statusCode = 502;
        req.response.write('segment fetch failed');
      }
      try {
        await req.response.close();
      } catch (_) {}
    }
  }

  static final RegExp _nonCanonicalNumericHostRe = RegExp(
    r'^(?:0x[0-9a-f]+|\d+)(?:\.(?:0x[0-9a-f]+|\d+)){0,3}$',
    caseSensitive: false,
  );

  static String _normalizeHost(String host) {
    var h = host.trim().toLowerCase();
    if (h.startsWith('[') && h.endsWith(']') && h.length >= 2) {
      h = h.substring(1, h.length - 1);
    }
    final zoneIdx = h.indexOf('%');
    if (zoneIdx >= 0) h = h.substring(0, zoneIdx);
    while (h.endsWith('.')) {
      h = h.substring(0, h.length - 1);
    }
    return h;
  }

  static bool _isPrivateIpv4Bytes(int a, int b, int c, int d) {
    if (a == 10 || a == 127 || a == 0) return true;
    if (a == 169 && b == 254) return true;
    if (a == 192 && b == 168) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    return false;
  }

  static bool _isPrivateAddress(InternetAddress addr) {
    if (addr.isLoopback || addr.isLinkLocal || addr.isMulticast) return true;
    final b = addr.rawAddress;
    if (b.length == 4) {
      return _isPrivateIpv4Bytes(b[0], b[1], b[2], b[3]);
    }
    if (b.length == 16) {
      if (b.every((x) => x == 0)) return true; // ::
      if ((b[0] & 0xfe) == 0xfc) return true; // fc00::/7 ULA
      if (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) return true; // fe80::/10
      final isV4PrefixZero = b.sublist(0, 10).every((x) => x == 0);
      final isV4Mapped = isV4PrefixZero && b[10] == 0xff && b[11] == 0xff;
      final isV4Compat = isV4PrefixZero && b[10] == 0x00 && b[11] == 0x00;
      if (isV4Mapped || isV4Compat) {
        return _isPrivateIpv4Bytes(b[12], b[13], b[14], b[15]);
      }
    }
    return false;
  }

  static Future<void> _ensureSafeResolvedHost(
    String host, {
    Uri? uri,
  }) async {
    final h = _normalizeHost(host);
    if (h.isEmpty || _isPrivateHost(h)) {
      throw HttpException('Blocked unsafe URL host', uri: uri);
    }
    if (InternetAddress.tryParse(h) != null) return;
    List<InternetAddress> addrs;
    try {
      addrs = await InternetAddress.lookup(h)
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      return;
    }
    if (addrs.any(_isPrivateAddress)) {
      throw HttpException('Blocked private DNS target', uri: uri);
    }
  }

  static bool _isPrivateHost(String host) {
    final h = _normalizeHost(host);
    if (h.isEmpty) return true;
    if (h == 'localhost' ||
        h.endsWith('.localhost') ||
        h.endsWith('.local') ||
        h.endsWith('.internal') ||
        h == '::1' ||
        h == '::' ||
        h == '0.0.0.0') {
      return true;
    }
    final parsed = InternetAddress.tryParse(h);
    if (parsed != null) {
      return _isPrivateAddress(parsed);
    }
    if (_nonCanonicalNumericHostRe.hasMatch(h)) {
      return true;
    }
    return false;
  }

  static ({String url, Map<String, String> headers}) splitUrlHeaders(
      String raw) {
    final s = raw.trim();
    final m = RegExp(r'@(User-Agent|Referer|Cookie|Origin)=',
            caseSensitive: false)
        .firstMatch(s);
    if (m == null) return (url: s, headers: {});
    final url = s.substring(0, m.start);
    final headers = <String, String>{};
    final rest = s.substring(m.start + 1);
    final parts = rest.split(
      RegExp(r'@(?=(?:User-Agent|Referer|Cookie|Origin)=)',
          caseSensitive: false),
    );
    for (final part in parts) {
      final eq = part.indexOf('=');
      if (eq < 1) continue;
      final k = part.substring(0, eq).trim();
      final v = part.substring(eq + 1).trim();
      if (v.isNotEmpty &&
          RegExp(r'^(User-Agent|Referer|Cookie|Origin)$',
                  caseSensitive: false)
              .hasMatch(k)) {
        headers[k] = v;
      }
    }
    return (url: url, headers: headers);
  }

  static Future<T> _withImgSlot<T>(String host, Future<T> Function() fn) async {
    final isDb = RegExp(r'(^|\.)douban(io)?\.com$', caseSensitive: false)
        .hasMatch(host);
    final max = isDb ? 6 : 12;
    while ((_imgHostActive[host] ?? 0) >= max) {
      await Future.delayed(const Duration(milliseconds: 30));
    }
    _imgHostActive[host] = (_imgHostActive[host] ?? 0) + 1;
    try {
      return await fn();
    } finally {
      final left = (_imgHostActive[host] ?? 1) - 1;
      if (left <= 0) {
        _imgHostActive.remove(host);
      } else {
        _imgHostActive[host] = left;
      }
    }
  }

  static Future<void> _handleImg(HttpRequest req) async {
    final parsed = splitUrlHeaders(req.uri.queryParameters['url'] ?? '');
    final url = parsed.url;
    final urlHeaders = parsed.headers;
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) {
      req.response.statusCode = 400;
      await req.response.close();
      return;
    }
    final uri = Uri.tryParse(url);
    final host = uri?.host ?? '';
    if (host.isEmpty || _isPrivateHost(host)) {
      req.response.statusCode = 403;
      await req.response.close();
      return;
    }

    final hit = _imgCache[url];
    if (hit != null && DateTime.now().difference(hit.ts) < _imgTtl) {
      req.response.headers.set('Content-Type', hit.type);
      req.response.headers.set('Cache-Control', 'public, max-age=86400');
      req.response.add(hit.buf);
      await req.response.close();
      return;
    }

    final isDouban = RegExp(r'(^|\.)douban(io)?\.com$', caseSensitive: false)
        .hasMatch(host);
    final candidates = <String>[
      if (isDouban && RegExp(r'\.jpg$', caseSensitive: false).hasMatch(url))
        url.replaceFirst(RegExp(r'\.jpg$', caseSensitive: false), '.webp'),
      url,
    ];
    final referers = isDouban
        ? const ['https://m.douban.com/']
        : ['https://$host/', ''];

    for (final cand in candidates) {
      for (final ref in referers) {
        try {
          final resp = await _withImgSlot(host, () {
            return _getGuarded<ResponseBody>(
              cand,
              responseType: ResponseType.stream,
              receiveTimeout: const Duration(seconds: 12),
              headers: {
                'User-Agent': desktopUa,
                'Referer': ref,
                'Accept': 'image/avif,image/webp,image/*,*/*;q=0.8',
                if (!isDouban) ...urlHeaders,
              },
            );
          });
          final status = resp.statusCode ?? 500;
          final stream = resp.data?.stream;
          if (status < 200 || status >= 300 || stream == null) {
            try {
              await stream?.drain<void>();
            } catch (_) {}
            continue;
          }
          const maxImgBytes = 6 * 1024 * 1024;
          final builder = BytesBuilder(copy: false);
          var tooBig = false;
          await for (final chunk in stream) {
            if (builder.length + chunk.length > maxImgBytes) {
              tooBig = true;
              break;
            }
            builder.add(chunk);
          }
          if (tooBig) continue;
          final bytes = builder.takeBytes();
          var type = (resp.headers.value('content-type') ?? 'image/jpeg')
              .split(';')[0]
              .trim();
          if (!RegExp(r'^image/', caseSensitive: false).hasMatch(type)) {
            if (bytes.length > 12 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
              type = 'image/jpeg';
            } else if (bytes.length > 8 &&
                bytes[0] == 0x89 &&
                bytes[1] == 0x50) {
              type = 'image/png';
            } else if (bytes.length > 6 &&
                String.fromCharCodes(bytes.sublist(0, 3)) == 'GIF') {
              type = 'image/gif';
            } else if (bytes.length > 12 &&
                String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF' &&
                String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP') {
              type = 'image/webp';
            } else {
              continue;
            }
          }
          final now = DateTime.now();
          _imgCache.removeWhere((_, v) => now.difference(v.ts) >= _imgTtl);
          while (!_imgCache.containsKey(url) &&
              _imgCache.length >= _imgCacheMax) {
            _imgCache.remove(_imgCache.keys.first);
          }
          _imgCache[url] = (buf: bytes, type: type, ts: now);
          req.response.headers.set('Content-Type', type);
          req.response.headers.set('Cache-Control', 'public, max-age=86400');
          req.response.add(bytes);
          await req.response.close();
          return;
        } catch (_) {}
      }
    }

    req.response.statusCode = 302;
    req.response.headers.set('Location', url.replaceAll(RegExp(r'[\r\n]'), ''));
    await req.response.close();
  }

  static String? imageUrl(String? rawUrl) {
    if (rawUrl == null || rawUrl.trim().isEmpty) return null;
    final raw = rawUrl.trim();
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(raw)) {
      return null;
    }
    if (port == 0) return splitUrlHeaders(raw).url;
    return 'http://127.0.0.1:$port/api/img?url=${Uri.encodeQueryComponent(raw)}';
  }

  static void _pruneHlsCache() {
    final now = DateTime.now();
    _hlsCache.removeWhere((_, v) => now.difference(v.ts) > _hlsTtl);
    while (_hlsCache.length > _hlsMax) {
      _hlsCache.remove(_hlsCache.keys.first);
    }
  }

  static String _randomToken() {
    final rnd = Random.secure();
    final bytes = List<int>.generate(8, (_) => rnd.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static String _pickBestVariant(String masterText) {
    final lines = masterText.split(RegExp(r'\r?\n'));
    var bestUri = '';
    var bestBw = -1;
    var firstUri = '';
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (!RegExp(r'^#EXT-X-STREAM-INF', caseSensitive: false).hasMatch(line)) {
        continue;
      }
      var bw = 0;
      final bwMatch = RegExp(r'BANDWIDTH=(\d+)').firstMatch(line);
      if (bwMatch != null) {
        bw = int.tryParse(bwMatch.group(1) ?? '0') ?? 0;
      }
      var variant = '';
      for (var j = i + 1; j < lines.length; j++) {
        final l = lines[j].trim();
        if (l.isEmpty || l.startsWith('#')) continue;
        variant = l;
        break;
      }
      if (variant.isEmpty) continue;
      if (firstUri.isEmpty) firstUri = variant;
      if (bw > bestBw) {
        bestBw = bw;
        bestUri = variant;
      }
    }
    return bestUri.isNotEmpty ? bestUri : firstUri;
  }

  static Future<({String text, String finalUrl})> _getPlaylistTextGuarded(
    String initialUrl,
    Map<String, String> headers, {
    int maxRedirects = 5,
  }) async {
    final initialUri = Uri.tryParse(initialUrl);
    final initialPrivate =
        initialUri != null && _isPrivateHost(initialUri.host);
    var currentUrl = initialUrl;
    var reqHeaders = Map<String, String>.from(headers);
    for (var hop = 0; hop <= maxRedirects; hop++) {
      final curUri = Uri.tryParse(currentUrl);
      if (curUri == null ||
          !RegExp(r'^https?$', caseSensitive: false).hasMatch(curUri.scheme) ||
          curUri.host.isEmpty ||
          (!initialPrivate && _isPrivateHost(curUri.host))) {
        throw HttpException('Blocked unsafe playlist URL host', uri: curUri);
      }
      if (!initialPrivate) {
        await _ensureSafeResolvedHost(curUri.host, uri: curUri);
      }
      final resp = await _dio.get<String>(
        currentUrl,
        options: Options(
          responseType: ResponseType.plain,
          receiveTimeout: const Duration(seconds: 15),
          headers: reqHeaders,
          followRedirects: false,
        ),
      );
      final status = resp.statusCode ?? 0;
      final loc = resp.headers.value('location')?.trim();
      if (status >= 300 && status < 400 && loc != null && loc.isNotEmpty) {
        if (hop == maxRedirects) {
          throw HttpException('Too many redirects', uri: curUri);
        }
        final nextUri = curUri.resolve(loc);
        if (!RegExp(r'^https?$', caseSensitive: false).hasMatch(nextUri.scheme) ||
            nextUri.host.isEmpty ||
            (!initialPrivate && _isPrivateHost(nextUri.host))) {
          throw HttpException('Blocked unsafe playlist redirect host',
              uri: nextUri);
        }
        if (!initialPrivate) {
          await _ensureSafeResolvedHost(nextUri.host, uri: nextUri);
        }
        if (!_isSameOrSubHost(curUri.host, nextUri.host)) {
          reqHeaders = Map<String, String>.fromEntries(
            reqHeaders.entries.where((e) {
              final lk = e.key.toLowerCase();
              return lk != 'cookie' && lk != 'authorization';
            }),
          );
        }
        currentUrl = nextUri.toString();
        continue;
      }
      if (status < 200 || status >= 400) {
        throw HttpException('Playlist fetch failed: HTTP $status', uri: curUri);
      }
      return (text: resp.data ?? '', finalUrl: currentUrl);
    }
    throw const HttpException('Redirect loop');
  }

  static Future<({String text, String finalUrl})> _fetchPlaylistMaybeMaster(
    String url,
    Map<String, String>? headers,
  ) async {
    Future<({String text, String finalUrl})> fetchText(String u) =>
        _getPlaylistTextGuarded(u, sanitizeHeaders(headers));

    var cur = url;
    for (var depth = 0; depth < 3; depth++) {
      var got = await fetchText(cur);
      if (!RegExp(r'#EXTINF', caseSensitive: false).hasMatch(got.text) &&
          !RegExp(r'#EXT-X-STREAM-INF', caseSensitive: false)
              .hasMatch(got.text)) {
        await Future.delayed(const Duration(milliseconds: 500));
        try {
          got = await fetchText(cur);
        } catch (_) {}
      }
      final text = got.text;
      final finalUrl = got.finalUrl;

      if (RegExp(r'#EXT-X-STREAM-INF', caseSensitive: false).hasMatch(text) &&
          !RegExp(r'#EXTINF', caseSensitive: false).hasMatch(text)) {
        final variant = _pickBestVariant(text);
        if (variant.isEmpty) return (text: text, finalUrl: finalUrl);
        try {
          cur = Uri.parse(finalUrl).resolve(variant).toString();
          continue;
        } catch (_) {
          return (text: text, finalUrl: finalUrl);
        }
      }
      return (text: text, finalUrl: finalUrl);
    }
    return fetchText(cur);
  }

  static Future<HlsProxyResult?> prepareHls(
    String url, {
    bool useCut = true,
    Map<String, String>? headers,
  }) async {
    await start();
    final extraHeaders = headers ?? const {};
    var got = await _fetchPlaylistMaybeMaster(url, extraHeaders);
    if (!RegExp(r'#EXTINF', caseSensitive: false).hasMatch(got.text)) {
      return null;
    }

    var finalUrl = got.finalUrl;
    var abs = HlsAdFilter.absolutizePlaylist(got.text, finalUrl);
    var analysis = HlsAdFilter.analyzeAdRanges(abs);

    if (extraHeaders.isNotEmpty &&
        analysis.duration > 0 &&
        analysis.duration < 30) {
      for (var i = 0; i < 3; i++) {
        await Future.delayed(const Duration(milliseconds: 350));
        try {
          final again = await _fetchPlaylistMaybeMaster(url, extraHeaders);
          if (!RegExp(r'#EXTINF', caseSensitive: false).hasMatch(again.text)) {
            continue;
          }
          final abs2 =
              HlsAdFilter.absolutizePlaylist(again.text, again.finalUrl);
          final a2 = HlsAdFilter.analyzeAdRanges(abs2);
          if (a2.duration > analysis.duration) {
            finalUrl = again.finalUrl;
            abs = abs2;
            analysis = a2;
          }
        } catch (_) {}
        if (analysis.duration >= 30) break;
      }
      if (analysis.chunks.every((c) => c.n == 0)) {
        throw Exception('源返回了空播放列表，稍后重试或换源');
      }
    }

    final token = _randomToken();
    var served = abs;
    ({String text, List<AdCutRange> cuts, double removed, int kept})? cut;
    if (useCut) {
      final built = HlsAdFilter.buildCutPlaylist(abs, analysis);
      if (built.cuts.isNotEmpty) {
        served = built.text;
        cut = built;
      }
    }

    if (PlaybackNetwork.hasCredentialHeaders(extraHeaders)) {
      served = HlsAdFilter.proxyUris(
        served,
        extraHeaders,
        port,
        baseUrl: finalUrl,
      );
    }

    _pruneHlsCache();
    _hlsCache[token] = (text: served, ts: DateTime.now(), url: finalUrl);

    final pathPart = '/api/hls/$token.m3u8';
    return HlsProxyResult(
      token: token,
      path: pathPart,
      absoluteUrl: 'http://127.0.0.1:$port$pathPart',
      mode: cut != null ? 'cut' : 'skip',
      cut: cut != null,
      cuts: cut?.cuts ?? const [],
      removedSeconds: cut?.removed ?? 0,
      ranges: cut != null ? const [] : analysis.ranges,
      chunks: analysis.chunks,
      edgeAds: analysis.edgeAds,
      duration: cut != null
          ? ((analysis.duration - cut.removed) * 100).roundToDouble() / 100
          : analysis.duration,
      sourceDuration: analysis.duration,
      totalChunks: analysis.totalChunks,
      source: finalUrl,
    );
  }

  static Future<AdAnalysisResult?> analyzeAdsFallback(
    String url, {
    Map<String, String>? headers,
  }) async {
    final hit = _adsCache[url];
    if (hit != null &&
        DateTime.now().difference(hit.ts) < const Duration(minutes: 5)) {
      return hit.result;
    }
    try {
      final got = await _fetchPlaylistMaybeMaster(url, headers);
      final abs = HlsAdFilter.absolutizePlaylist(got.text, got.finalUrl);
      final r = HlsAdFilter.analyzeAdRanges(abs);
      _adsCache[url] = (result: r, ts: DateTime.now());
      if (_adsCache.length > 120) _adsCache.remove(_adsCache.keys.first);
      return r;
    } catch (_) {
      return null;
    }
  }

  static Future<ProbeResult> probePlaylist(
    String url, {
    Map<String, String>? headers,
    int depth = 0,
    bool forceHls = false,
  }) async {
    if (!forceHls && !RegExp(r'\.m3u8', caseSensitive: false).hasMatch(url)) {
      return const ProbeResult();
    }
    final cacheKey = '$url|${jsonEncode(headers ?? const {})}';
    final cached = _probeCache[cacheKey];
    if (cached != null) return cached;

    try {
      final resp = await _dio.get<String>(
        url,
        options: Options(
          responseType: ResponseType.plain,
          receiveTimeout: const Duration(seconds: 12),
          headers: sanitizeHeaders(headers),
        ),
      );
      final status = resp.statusCode ?? 0;
      if (status < 200 || status >= 400) {
        throw HttpException('Probe playlist failed: HTTP $status',
            uri: Uri.tryParse(url));
      }
      final t = resp.data ?? '';

      if (RegExp(r'#EXT-X-STREAM-INF', caseSensitive: false).hasMatch(t) &&
          !RegExp(r'#EXTINF', caseSensitive: false).hasMatch(t)) {
        if (depth >= 3) {
          return const ProbeResult(error: 'Master playlist exceeded max depth');
        }
        final variant = _pickBestVariant(t);
        if (variant.isEmpty) {
          return const ProbeResult(error: 'Master playlist has no variant');
        }
        try {
          final abs = Uri.parse(url).resolve(variant).toString();
          final sub = await probePlaylist(
            abs,
            headers: headers,
            depth: depth + 1,
            forceHls: true,
          );
          if (sub.error == null) {
            final res = ProbeResult(
              disc: sub.disc,
              segments: sub.segments,
              duration: sub.duration,
              multiAudio: sub.multiAudio,
              master: true,
            );
            if (_probeCache.length > 500) {
              _probeCache.remove(_probeCache.keys.first);
            }
            _probeCache[cacheKey] = res;
            return res;
          }
          return ProbeResult(error: sub.error);
        } catch (e) {
          return ProbeResult(error: e.toString());
        }
      }

      final infs = RegExp(r'#EXTINF:([\d.]+)')
          .allMatches(t)
          .map((m) => double.tryParse(m.group(1) ?? '0') ?? 0)
          .toList();
      final res = ProbeResult(
        disc: RegExp(r'#EXT-X-DISCONTINUITY\b').allMatches(t).length,
        segments: infs.length,
        duration: infs.fold<double>(0, (a, b) => a + b).round(),
        multiAudio:
            RegExp(r'#EXT-X-MEDIA:.*TYPE=AUDIO').allMatches(t).length,
      );
      if (_probeCache.length > 500) {
        _probeCache.remove(_probeCache.keys.first);
      }
      _probeCache[cacheKey] = res;
      return res;
    } catch (e) {
      return ProbeResult(error: e.toString());
    }
  }

  static Future<({bool ok, int status})> _probeMedia(
    String url, {
    String? referer,
  }) async {
    final headers = <String, String>{
      'User-Agent': desktopUa,
      if (referer != null && referer.isNotEmpty) 'Referer': referer,
    };
    bool isAcceptable(int status, String ct) {
      if (status < 200 || status >= 400) return false;
      final lower = ct.toLowerCase();
      return lower.contains('mpegurl') ||
          lower.contains('video') ||
          lower.contains('octet-stream') ||
          lower.contains('mp2t') ||
          lower.isEmpty;
    }

    try {
      final resp = await _dio.head<void>(
        url,
        options: Options(
          receiveTimeout: const Duration(seconds: 8),
          headers: headers,
        ),
      );
      final status = resp.statusCode ?? 500;
      if (status == 405) {
        final getResp = await _dio.get<ResponseBody>(
          url,
          options: Options(
            responseType: ResponseType.stream,
            receiveTimeout: const Duration(seconds: 8),
            headers: {...headers, 'Range': 'bytes=0-1023'},
          ),
        );
        try {
          await getResp.data?.stream.drain<void>();
        } catch (_) {}
        final gStatus = getResp.statusCode ?? 500;
        final gCt = getResp.headers.value('content-type') ?? '';
        return (ok: isAcceptable(gStatus, gCt), status: gStatus);
      }
      final ct = resp.headers.value('content-type') ?? '';
      return (ok: isAcceptable(status, ct), status: status);
    } catch (_) {
      return (ok: false, status: 0);
    }
  }

  static Future<String> resolveMediaUrl(String rawUrl) async {
    final url = rawUrl.trim();
    if (url.isEmpty) throw Exception('空地址');
    if (RegExp(r'\.(m3u8|mp4|flv|mkv|ts|webm|mp3|m4a)(\?|#|$)',
            caseSensitive: false)
        .hasMatch(url)) {
      return url;
    }
    if (_resolveCache.containsKey(url)) return _resolveCache[url]!;

    final origin = Uri.tryParse(url)?.origin ?? '';
    final referer = origin.isNotEmpty ? '$origin/' : '';
    final resp = await _dio.get<String>(
      url,
      options: Options(
        responseType: ResponseType.plain,
        receiveTimeout: const Duration(seconds: 12),
        headers: {
          'User-Agent': desktopUa,
          if (referer.isNotEmpty) 'Referer': referer,
          'Accept': 'text/html,application/xhtml+xml',
        },
      ),
    );
    final status = resp.statusCode ?? 0;
    final html = resp.data ?? '';
    if (status >= 400) {
      if (status == 403) {
        if (RegExp(r'region\s+has\s+been\s+denied', caseSensitive: false)
            .hasMatch(html)) {
          throw Exception('HTTP 403：片源限制当前地区访问（The region has been denied）');
        }
        throw Exception('HTTP 403：源站拒绝访问（可能存在地区或防盗链限制）');
      }
      throw Exception('解析页返回 HTTP $status');
    }

    final normalizedHtml = html.replaceAll(r'\/', '/');
    final matches = RegExp(
      r'''https?://[^'"\s<>\\)]+?\.(?:m3u8|mp4|flv)[^'"\s<>\\)]*''',
      caseSensitive: false,
    )
        .allMatches(normalizedHtml)
        .map((m) => m.group(0)!.replaceAll('&amp;', '&'))
        .toSet()
        .toList();

    if (matches.isEmpty) {
      final parsed = Uri.tryParse(url);
      if (parsed != null && parsed.hasScheme && parsed.host.isNotEmpty) {
        final trimmedPath = parsed.path.replaceAll(RegExp(r'/+$'), '');
        matches.add(
          parsed
              .removeFragment()
              .replace(path: '$trimmedPath/index.m3u8')
              .toString(),
        );
      } else {
        matches.add('${url.replaceAll(RegExp(r'/+$'), '')}/index.m3u8');
      }
    }

    var sawForbidden = false;
    for (final cand in matches) {
      final probe = await _probeMedia(cand, referer: referer);
      if (probe.ok) {
        if (_resolveCache.length > 500) {
          _resolveCache.remove(_resolveCache.keys.first);
        }
        _resolveCache[url] = cand;
        return cand;
      }
      if (probe.status == 403) sawForbidden = true;
    }
    if (sawForbidden) {
      throw Exception('HTTP 403：媒体地址拒绝访问（可能存在地区或防盗链限制）');
    }
    throw Exception('页面中未找到可播放的视频地址');
  }

  static Future<String> sniffMedia(
    String url, {
    Map<String, String>? headers,
  }) async {
    try {
      final resp = await _dio.get<ResponseBody>(
        url,
        options: Options(
          responseType: ResponseType.stream,
          receiveTimeout: const Duration(seconds: 10),
          headers: sanitizeHeaders(headers),
        ),
      );
      final ct = resp.headers.value('content-type') ?? '';
      final chunks = <int>[];
      final stream = resp.data?.stream;
      if (stream != null) {
        try {
          await for (final c in stream.timeout(const Duration(seconds: 4))) {
            chunks.addAll(c);
            if (chunks.length >= 4096) break;
          }
        } on TimeoutException catch (_) {}
      }
      final head = chunks.take(4096).toList();
      final text = utf8.decode(head, allowMalformed: true);
      if (text.contains('#EXTM3U')) return 'hls';
      if (RegExp(r'mpegurl', caseSensitive: false).hasMatch(ct)) return 'hls';
      if (head.length >= 8 &&
          String.fromCharCodes(head.sublist(4, 8)) == 'ftyp') {
        return 'mp4';
      }
      if (head.length >= 3 &&
          String.fromCharCodes(head.sublist(0, 3)) == 'FLV') {
        return 'flv';
      }
      if (head.length >= 4 &&
          head[0] == 0x1a &&
          head[1] == 0x45 &&
          head[2] == 0xdf &&
          head[3] == 0xa3) {
        return 'mkv';
      }
      if (RegExp(r'mp4|webm', caseSensitive: false).hasMatch(ct)) return 'mp4';
      if (RegExp(r'flv', caseSensitive: false).hasMatch(ct)) return 'flv';
      return 'other';
    } catch (_) {
      return 'error';
    }
  }
}
