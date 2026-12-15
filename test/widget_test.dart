import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kimbox_tv/core/app_controller.dart';
import 'package:kimbox_tv/core/boss_key_service.dart';
import 'package:kimbox_tv/core/cache_cleaner.dart';
import 'package:kimbox_tv/core/category_filter.dart';
import 'package:kimbox_tv/core/cms_engine.dart';
import 'package:kimbox_tv/core/config_parser.dart';
import 'package:kimbox_tv/core/db/tvbox_db.dart';
import 'package:kimbox_tv/core/douban_repository.dart';
import 'package:kimbox_tv/core/hls_ad_filter.dart';
import 'package:kimbox_tv/core/jvm_bridge.dart';
import 'package:kimbox_tv/core/local_http_server.dart';
import 'package:kimbox_tv/core/modal_actions.dart';
import 'package:kimbox_tv/core/models.dart';
import 'package:kimbox_tv/core/mpv_player_service.dart';
import 'package:kimbox_tv/core/overlay_bridge.dart';
import 'package:kimbox_tv/core/paths.dart';
import 'package:kimbox_tv/core/playback_network.dart';
import 'package:kimbox_tv/core/poster_disk_cache.dart';
import 'package:kimbox_tv/core/search_suggest_service.dart';
import 'package:kimbox_tv/core/settings_store.dart';
import 'package:kimbox_tv/core/spider_jar_resolver.dart';
import 'package:kimbox_tv/core/updater.dart';
import 'package:kimbox_tv/core/windows_tls_trust.dart';
import 'package:kimbox_tv/overlay_main.dart';
import 'package:kimbox_tv/ui/home_view.dart';
import 'package:kimbox_tv/ui/player_view.dart';
import 'package:kimbox_tv/ui/theme.dart';
import 'package:kimbox_tv/ui/widgets/common_widgets.dart';
import 'package:kimbox_tv/ui/widgets/modals.dart';
import 'package:kimbox_tv/ui/widgets/player_settings_dialog.dart';
import 'package:kimbox_tv/ui/widgets/poster_image_provider.dart';
import 'package:kimbox_tv/ui/widgets/update_dialog.dart';
import 'package:kimbox_tv/ui/widgets/vod_detail_dialog.dart';
import 'package:kimbox_tv/ui/widgets/window_title_bar.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

void main() {
  group('ConfigParser', () {
    test('parses JSON with // and /* */ comments without breaking https://', () {
      const raw = '''
      // leading comment
      {
        "spider": "https://example.com/spider.jar",
        /* block comment */
        "sites": [
          {"key": "s1", "name": "站1", "type": 1, "api": "https://a.com/vod"},
          {"key": "s1", "name": "站1重名", "type": 3, "api": "csp_Demo"}
        ]
      }
      ''';
      final parsed = ConfigParser.parseText(raw);
      expect(parsed.spider, 'https://example.com/spider.jar');
      expect(parsed.sites.length, 2);
      expect(parsed.sites[0].key, 's1');
      expect(parsed.sites[1].key, 's1_2');
      expect(parsed.sites[1].isDexSpider, true);
    });

    test('parses ** prefixed base64 config', () {
      final json = jsonEncode({
        'sites': [
          {'key': 'k1', 'name': 'Test', 'type': 1, 'api': 'https://b.com/vod'},
        ],
      });
      final encoded = 'abc**${base64.encode(utf8.encode(json))}';
      final parsed = ConfigParser.parseText(encoded);
      expect(parsed.sites.length, 1);
      expect(parsed.sites.first.name, 'Test');
    });

    test('parses extensionless local files, trailing commas, multiline/URL-safe base64, and binary ** header', () async {
      const jsonWithCommentsAndTrailingComma = '''
      // config comment
      {
        "sites": [
          {"key": "s1", "name": "无后缀JSON", "type": 1, "api": "https://a.com/vod"},
        ],
      }
      ''';
      final parsedTrailing =
          ConfigParser.parseText(jsonWithCommentsAndTrailingComma);
      expect(parsedTrailing.sites.length, 1);
      expect(parsedTrailing.sites.first.name, '无后缀JSON');

      // Pure base64 with newlines and URL-safe characters without padding
      final b64 = base64Url
          .encode(utf8.encode(jsonWithCommentsAndTrailingComma))
          .replaceAll('=', '');
      final multilineB64 = '${b64.substring(0, 20)}\n  ${b64.substring(20)}\r\n';
      final parsedB64 = ConfigParser.parseText(multilineB64);
      expect(parsedB64.sites.length, 1);
      expect(parsedB64.sites.first.key, 's1');

      // Binary prefix + ** + base64 in an extensionless local file
      final tmpDir = await Directory.systemTemp.createTemp('kimbox_cfg_');
      try {
        final extlessFile = File(p.join(tmpDir.path, 'tvbox_config'));
        final payloadBytes = <int>[
          0xFF, 0xD8, 0xFF, 0xE0, // non-UTF8 JPEG-like header bytes
          0x2A, 0x2A, // **
          ...utf8.encode(base64.encode(utf8.encode(jsonWithCommentsAndTrailingComma))),
        ];
        await extlessFile.writeAsBytes(payloadBytes);
        final parsedFile = await ConfigParser.load('"${extlessFile.path}"');
        expect(parsedFile.sites.length, 1);
        expect(parsedFile.sites.first.name, '无后缀JSON');
      } finally {
        await tmpDir.delete(recursive: true);
      }
    });

    test('resolves relative spider/jar URLs, per-site jar override, and query .js detection', () {
      const raw = '''
      {
        "spider": "./x.jpg;md5;4ce29ce27eeff6a73a230dd92d98ba0c",
        "sites": [
          {"key": "s1", "name": "主虫包站", "type": 3, "api": "csp_DouDouGuard"},
          {"key": "s2", "name": "独立图包站", "type": 3, "api": "csp_AppGet", "jar": "posters/5199.png"},
          {"key": "s3", "name": "带参JS站", "type": 3, "api": "https://a.com/drpy.js?v=2"}
        ]
      }
      ''';
      final parsed = ConfigParser.parseText(raw, 'https://szyyds.cn/tv/x.json');
      expect(
        parsed.spider,
        'https://szyyds.cn/tv/x.jpg;md5;4ce29ce27eeff6a73a230dd92d98ba0c',
      );
      expect(parsed.sites[0].isDexSpider, true);
      expect(
        parsed.sites[0].effectiveJar(parsed.spider),
        'https://szyyds.cn/tv/x.jpg;md5;4ce29ce27eeff6a73a230dd92d98ba0c',
      );
      expect(parsed.sites[1].isDexSpider, true);
      expect(parsed.sites[1].jar, 'https://szyyds.cn/tv/posters/5199.png');
      expect(
        parsed.sites[1].effectiveJar(parsed.spider),
        'https://szyyds.cn/tv/posters/5199.png',
      );
      expect(parsed.sites[2].isDexSpider, false);

      final roundTrip = SiteInfo.fromJson(parsed.sites[1].toJson());
      expect(roundTrip.jar, 'https://szyyds.cn/tv/posters/5199.png');
    });

    test('SpiderJarResolver strips polyglot image header before ZIP while keeping encrypted blobs intact', () async {
      // Minimal valid ZIP: local file header + central directory header + EOCD
      final lfh = <int>[
        0x50, 0x4B, 0x03, 0x04, 0x14, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00,
        0x61, // filename 'a'
      ];
      final cdOffset = lfh.length;
      final cdh = <int>[
        0x50, 0x4B, 0x01, 0x02, 0x14, 0x00, 0x14, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x61, // filename 'a'
      ];
      final cdSize = cdh.length;
      final eocd = <int>[
        0x50, 0x4B, 0x05, 0x06, 0x00, 0x00, 0x00, 0x00,
        0x01, 0x00, 0x01, 0x00,
        cdSize & 0xFF, (cdSize >> 8) & 0xFF, 0x00, 0x00,
        cdOffset & 0xFF, (cdOffset >> 8) & 0xFF, 0x00, 0x00,
        0x00, 0x00,
      ];
      final zipBytes = Uint8List.fromList([...lfh, ...cdh, ...eocd]);

      final plain = SpiderJarResolver.extractArchiveBytes(zipBytes);
      expect(plain.strippedPrefix, 0);
      expect(plain.bytes.length, zipBytes.length);

      final fakeJpgPrefix = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46]);
      final polyglot = Uint8List.fromList([...fakeJpgPrefix, ...zipBytes]);
      final unwrapped = SpiderJarResolver.extractArchiveBytes(polyglot);
      expect(unwrapped.strippedPrefix, fakeJpgPrefix.length);
      expect(unwrapped.bytes.sublist(0, 4), [0x50, 0x4B, 0x03, 0x04]);
      expect(unwrapped.bytes.length, zipBytes.length);

      final encryptedBlob = Uint8List.fromList([0x12, 0x34, 0x56, 0x78, 0x9A, 0xBC, 0xDE, 0xF0]);
      final untouched = SpiderJarResolver.extractArchiveBytes(encryptedBlob);
      expect(untouched.strippedPrefix, 0);
      expect(untouched.bytes, encryptedBlob);
    });
  });

  group('HlsAdFilter', () {
    String segBlock(int count, double durEach, String prefix) {
      final buf = StringBuffer();
      for (var i = 0; i < count; i++) {
        buf.writeln('#EXTINF:$durEach,');
        buf.writeln('https://cdn.example.com/$prefix-$i.ts');
      }
      return buf.toString();
    }

    test('detects middle, head, and tail ads and builds cut playlist', () {
      final m3u8 = StringBuffer()
        ..writeln('#EXTM3U')
        ..writeln('#EXT-X-VERSION:3')
        ..writeln('#EXT-X-TARGETDURATION:10')
        ..write(segBlock(3, 5.0, 'head_ad'))
        ..writeln('#EXT-X-DISCONTINUITY')
        ..write(segBlock(40, 6.0, 'main1')) // 240s
        ..writeln('#EXT-X-DISCONTINUITY')
        ..write(segBlock(3, 5.0, 'mid_ad')) // 15s
        ..writeln('#EXT-X-DISCONTINUITY')
        ..write(segBlock(40, 6.0, 'main2')) // 240s
        ..writeln('#EXT-X-DISCONTINUITY')
        ..write(segBlock(3, 5.0, 'tail_ad')) // 15s
        ..writeln('#EXT-X-ENDLIST');

      final raw = m3u8.toString();
      final analysis = HlsAdFilter.analyzeAdRanges(raw);
      expect(analysis.ranges.length, 3);
      expect(analysis.ranges[0].start, 0);
      expect(analysis.ranges[0].end, 15);
      expect(analysis.ranges[1].start, 255);
      expect(analysis.ranges[1].end, 270);
      expect(analysis.ranges[2].isTail, true);

      final cut = HlsAdFilter.buildCutPlaylist(raw, analysis);
      expect(cut.cuts.length, 3);
      expect(cut.removed, 45);
      expect(cut.text.contains('#EXTM3U'), true);
      expect(cut.text.contains('#EXT-X-ENDLIST'), true);
      expect(cut.text.contains('mid_ad'), false);
      expect(cut.text.contains('head_ad'), false);
      expect(cut.text.contains('tail_ad'), false);
      expect(cut.text.contains('main1-0.ts'), true);
      expect(cut.text.contains('main2-0.ts'), true);
    });

    test('handles leading empty disc, alternating tail ad, and short edge main chunks', () {
      // Mirrors TV-神马云 / TV-非凡 / TV-爱奇艺 / TV-暴风 real playlists
      final shenma = StringBuffer()
        ..writeln('#EXTM3U')
        ..writeln('#EXT-X-PLAYLIST-TYPE:VOD')
        ..writeln('#EXT-X-DISCONTINUITY') // leading empty chunk
        ..write(segBlock(124, 4.0, 'm1')) // 496s
        ..writeln('#EXT-X-DISCONTINUITY')
        ..write(segBlock(4, 4.1, 'ad_a')) // 16.4s (4:16)
        ..writeln('#EXT-X-DISCONTINUITY')
        ..write(segBlock(230, 4.0, 'm2')) // 920s
        ..writeln('#EXT-X-DISCONTINUITY')
        ..write(segBlock(5, 3.54, 'ad_b')) // 17.7s alternating tail ad
        ..writeln('#EXT-X-ENDLIST');
      final a1 = HlsAdFilter.analyzeAdRanges(shenma.toString());
      expect(a1.chunks.where((c) => c.ad).length, 2);
      expect(a1.chunks[2].ad, true);
      expect(a1.chunks[4].ad, true);
      final c1 = HlsAdFilter.buildCutPlaylist(shenma.toString(), a1);
      expect(c1.cuts.length, 2);
      expect(c1.text.startsWith('#EXTM3U\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXTINF:'), true);

      // Mirrors TV-爱奇艺 short intro chunk (<180s) with distinct /stream/ ad path
      final iqiyi = StringBuffer()
        ..writeln('#EXTM3U')
        ..write(segBlock(25, 5.0, 'videos/main_a')) // 125s < 180s
        ..writeln('#EXT-X-DISCONTINUITY')
        ..write(segBlock(5, 3.5, 'stream/ad_mid')) // 17.5s
        ..writeln('#EXT-X-DISCONTINUITY')
        ..write(segBlock(52, 5.0, 'videos/main_b')) // 260s
        ..writeln('#EXT-X-ENDLIST');
      final a2 = HlsAdFilter.analyzeAdRanges(iqiyi.toString());
      expect(a2.ranges.length, 1);
      expect(a2.chunks[1].ad, true);
    });

    test('supports >6 mid-roll ads on long shows and repeated URIs on multi-chunk streams', () {
      // Mirrors TV-魔都 8+ ads and TV-ikun multi-discontinuity repeated ad URIs
      final modu = StringBuffer()..writeln('#EXTM3U');
      for (var i = 0; i < 8; i++) {
        modu.write(segBlock(100, 3.0, 'main_$i'));
        modu.writeln('#EXT-X-DISCONTINUITY');
        modu.writeln('#EXT-X-KEY:METHOD=NONE');
        modu.write(segBlock(6, 2.94, 'ad_shared/seg'));
        if (i < 7) modu.writeln('#EXT-X-DISCONTINUITY');
      }
      modu.writeln('#EXT-X-ENDLIST');
      final a1 = HlsAdFilter.analyzeAdRanges(modu.toString());
      expect(a1.rejected, false);
      expect(a1.chunks.where((c) => c.ad).length, 8);

      // Multi-discontinuity clean stream must NOT false-positive
      final cleanMulti = StringBuffer()..writeln('#EXTM3U');
      for (var i = 0; i < 50; i++) {
        cleanMulti.write(segBlock(5 + (i % 4), 4.0, 'seg_${i}_x'));
        if (i < 49) cleanMulti.writeln('#EXT-X-DISCONTINUITY');
      }
      cleanMulti.writeln('#EXT-X-ENDLIST');
      final a2 = HlsAdFilter.analyzeAdRanges(cleanMulti.toString());
      expect(a2.ranges, isEmpty);

      // Repeated identical ad URIs inside multi-discontinuity stream + trailing empty disc
      final ikunMulti = StringBuffer()..writeln('#EXTM3U');
      for (var i = 0; i < 12; i++) {
        if (i == 2 || i == 7 || i == 11) {
          ikunMulti.write(segBlock(6, 2.94, '20261118/ad/seg'));
        } else {
          ikunMulti.write(segBlock(12, 3.2, '20240430/main/m_${i}_'));
        }
        ikunMulti.writeln('#EXT-X-DISCONTINUITY');
      }
      ikunMulti.writeln('#EXT-X-ENDLIST');
      final a3 = HlsAdFilter.analyzeAdRanges(ikunMulti.toString());
      expect(a3.chunks[2].ad, true);
      expect(a3.chunks[7].ad, true);
      expect(a3.chunks[11].ad, true);
      final c3 = HlsAdFilter.buildCutPlaylist(ikunMulti.toString(), a3);
      expect(c3.text.contains('#EXT-X-DISCONTINUITY\n#EXT-X-ENDLIST'), false);
    });

    test('detects stitched ad inside periodic-DISCONTINUITY streams without false positives on clean streams',
        () {
      // Mirrors vip.lz-cdn14.com periodic #EXT-X-DISCONTINUITY (~40s chunks)
      String buildLzPlaylist({required bool includeAd}) {
        final buf = StringBuffer()
          ..writeln('#EXTM3U')
          ..writeln('#EXT-X-VERSION:3')
          ..writeln('#EXT-X-PLAYLIST-TYPE:VOD')
          ..writeln('#EXT-X-DISCONTINUITY');
        var segIdx = 0;
        for (var chunk = 0; chunk < 18; chunk++) {
          final count = (chunk == 7) ? 5 : 10;
          for (var j = 0; j < count; j++) {
            final numStr = segIdx.toString().padLeft(6, '0');
            buf.writeln('#EXTINF:4.000,');
            buf.writeln('eeb5fe873e20$numStr.ts');
            segIdx++;
          }
          if (includeAd && chunk == 7) {
            buf.writeln('#EXT-X-DISCONTINUITY');
            for (var a = 0; a < 7; a++) {
              final dur = (a == 6) ? 1.76 : 4.0;
              buf.writeln('#EXTINF:${dur.toStringAsFixed(3)},');
              buf.writeln('eeb5fe873e20${249179 + a}.ts');
            }
          }
          if (chunk < 17) {
            buf.writeln('#EXT-X-DISCONTINUITY');
          }
        }
        buf.writeln('#EXT-X-ENDLIST');
        return buf.toString();
      }

      final withAd = buildLzPlaylist(includeAd: true);
      final resAd = HlsAdFilter.analyzeAdRanges(withAd);
      expect(resAd.rejected, false);
      expect(resAd.ranges.length, 1);
      expect(resAd.chunks.where((c) => c.ad).length, 1);
      expect(resAd.chunks[9].ad, true);
      expect(resAd.chunks[9].n, 7);

      final cut = HlsAdFilter.buildCutPlaylist(withAd, resAd);
      expect(cut.cuts.length, 1);
      expect(cut.removed, closeTo(25.76, 0.05));
      expect(cut.text.contains('249179.ts'), false);
      expect(cut.text.contains('eeb5fe873e20000075.ts'), true);
      expect(cut.text.contains('eeb5fe873e20000076.ts'), true);

      final clean = buildLzPlaylist(includeAd: false);
      final resClean = HlsAdFilter.analyzeAdRanges(clean);
      expect(resClean.ranges, isEmpty);
      expect(resClean.chunks.where((c) => c.ad), isEmpty);
    });

    test('LocalHttpServer.sanitizeHeaders preserves custom spider auth headers', () {
      final cleaned = LocalHttpServer.sanitizeHeaders({
        'User-Agent': 'Mozi',
        'Badci': 'e33f120e719bb723bca70658af09ea2b',
        'Host': 'evil.example.com',
        'Referer': 'https://site.example/\r\nX-Inject: 1',
      });
      expect(cleaned['User-Agent'], 'Mozi');
      expect(cleaned['Badci'], 'e33f120e719bb723bca70658af09ea2b');
      expect(cleaned.containsKey('Host'), false);
      expect(cleaned['Referer']?.contains('\n'), false);
    });
  });

  group('TvboxDb', () {
    test('CRUD and VACUUM INTO backup & restore', () {
      final tmp = Directory.systemTemp.createTempSync('kimbox_test_');
      try {
        final dbPath = p.join(tmp.path, 'tvbox.db');
        final bakDir = p.join(tmp.path, 'backups');
        TvboxDb.open(dbPath);

        final cfg = TvboxDb.addConfig('https://example.com/a.json', '主源');
        expect(cfg.name, '主源');
        TvboxDb.setDefaultSite(cfg.id, 'site_a');
        expect(TvboxDb.getConfig(cfg.id)?.defaultSite, 'site_a');

        TvboxDb.saveHistory(
          siteKey: 'site_a',
          vodId: '100',
          vodName: '测试剧',
          position: 123.5,
          duration: 2400,
        );
        expect(TvboxDb.getHistory('site_a', '100')?.position, 123.5);

        expect(
          TvboxDb.toggleFavorite(
            siteKey: 'site_a',
            vodId: '100',
            vodName: '测试剧',
          ),
          true,
        );
        expect(TvboxDb.hasFavorite('site_a', '100'), true);

        final bak = TvboxDb.backup('manual', bakDir);
        expect(bak.file, isNotNull);

        TvboxDb.clearFavorites();
        expect(TvboxDb.hasFavorite('site_a', '100'), false);

        final restored = TvboxDb.restoreBackup(
          bak.file!,
          backupsDir: bakDir,
          customDbPath: dbPath,
        );
        expect(restored['favorite'], 1);
        expect(TvboxDb.hasFavorite('site_a', '100'), true);

        TvboxDb.close();
      } finally {
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      }
    });
  });

  group('CategoryFilterService', () {
    test('filters API sites but excludes csp_ spider sites', () {
      final tmp = Directory.systemTemp.createTempSync('kimboxtv_filter_test_');
      try {
        final filterFile = File(p.join(tmp.path, 'category-filter.json'));
        filterFile.writeAsStringSync(jsonEncode({
          'version': 1,
          'block': ['伦理', '电影'],
          'allow': [],
          'sites': {},
        }));
        AppPaths.categoryFilterFile = filterFile.path;
        CategoryFilterService.load(force: true);

        const apiSite = SiteInfo(
          key: 'cms1',
          name: 'CMS站',
          type: 1,
          api: 'https://api.example.com/vod',
          isDexSpider: false,
        );
        const cspSite = SiteInfo(
          key: 'csp1',
          name: 'CSP站',
          type: 3,
          api: 'csp_Demo',
          isDexSpider: true,
        );
        const cspApiOnly = SiteInfo(
          key: 'csp2',
          name: 'CSP站2',
          type: 3,
          api: 'csp_Other',
          isDexSpider: false,
        );

        expect(CategoryFilterService.isBlockedCategoryName('电影', apiSite), true);
        expect(CategoryFilterService.isBlockedCategoryName('剧集', apiSite), false);
        expect(CategoryFilterService.isBlockedCategoryName('电影', cspSite), false);
        expect(CategoryFilterService.isBlockedCategoryName('伦理', cspSite), false);
        expect(CategoryFilterService.isBlockedCategoryName('电影', cspApiOnly), false);
        expect(
          CategoryFilterService.defaultBlock,
          containsAll(['电影', '电影片', '连续剧', '综艺片', '动漫片']),
        );

        final saved = CategoryFilterService.saveBlockList(['少儿', '综艺', '少儿']);
        expect(saved.ok, true);
        expect(saved.blockCount, 2);
        expect(CategoryFilterService.isBlockedCategoryName('少儿动漫', apiSite), true);
        expect(CategoryFilterService.isBlockedCategoryName('电影', apiSite), false);

        final cleared = CategoryFilterService.saveBlockList(const []);
        expect(cleared.ok, true);
        expect(cleared.blockCount, 0);
        expect(CategoryFilterService.isBlockedCategoryName('少儿动漫', apiSite), false);
      } finally {
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      }
    });
  });

  group('AppController playback resume helper', () {
    test('preserves playback position across decode reload and transient 0 polls', () {
      expect(
        AppController.resolveActivePlaybackPosition(
          currentPos: 245.6,
          lastGoodPos: 240.0,
        ),
        245.6,
      );
      expect(
        AppController.resolveActivePlaybackPosition(
          currentPos: 0,
          lastGoodPos: 18.4,
        ),
        18.4,
      );
      expect(
        AppController.resolveActivePlaybackPosition(
          currentPos: 0.5,
          lastGoodPos: 0,
        ),
        0,
      );
    });
  });

  group('PosterImageProvider routing and resize', () {
    test('parses @Referer/@Headers/relay and routes providers correctly', () {
      expect(posterImageProvider(''), isNull);
      expect(posterImageProvider('not-a-url'), isNull);

      final plain = posterImageProvider('https://cdn.example.com/a.jpg');
      expect(plain, isA<SitePosterImage>());
      final plainSite = plain! as SitePosterImage;
      expect(plainSite.targetWidth, kPosterTargetWidth);
      expect(plainSite.retryWithoutReferer, false);
      expect(plainSite.source.headers, isEmpty);

      final plainFallback = posterImageProvider(
        'https://cdn.example.com/a.jpg',
        forceRefererFallback: true,
      );
      expect(plainFallback, isA<SitePosterImage>());
      final fallbackSite = plainFallback! as SitePosterImage;
      expect(fallbackSite.retryWithoutReferer, true);
      expect(fallbackSite.source.headers['Referer'], 'https://cdn.example.com/');

      final douban = posterImageProvider(
        'https://img1.doubanio.com/view/photo/s_ratio_poster/public/p1.jpg',
      );
      expect(douban, isA<DoubanPosterImage>());
      expect(
        DoubanPosterImage.candidateUrls(
          'https://img1.doubanio.com/view/photo/s_ratio_poster/public/p1.jpg',
        ),
        [
          'https://img1.doubanio.com/view/photo/s_ratio_poster/public/p1.webp',
          'https://img1.doubanio.com/view/photo/s_ratio_poster/public/p1.jpg',
        ],
      );

      final withHeaders = posterImageProvider(
        'https://img.site.com/p.jpg@Referer=https://site.com/@Headers={"ua":"CustomUA"}',
      );
      expect(withHeaders, isA<SitePosterImage>());
      final siteSrc = (withHeaders! as SitePosterImage).source;
      expect(siteSrc.url, 'https://img.site.com/p.jpg');
      expect(siteSrc.headers['Referer'], 'https://site.com/');
      expect(siteSrc.headers['User-Agent'], 'CustomUA');

      final relay = PosterSource.parse(
        'https://proxy.site.com/img.php?url=https%3A%2F%2Fimg2.doubanio.com%2Fp2.jpg',
      );
      expect(relay.fallbackUrl, 'https://img2.doubanio.com/p2.jpg');

      final scaled = scalePosterTargetSize(1024, 1536, 512);
      expect(scaled.width, 512);
      expect(scaled.height, 768);
      final unscaled = scalePosterTargetSize(300, 450, 512);
      expect(unscaled.width, 300);
      expect(unscaled.height, 450);
    });
  });

  group('CategoryScanner hashed baseline & negative cache', () {
    test('seeds empty categories by SHA-256 API hash without plaintext URLs',
        () async {
      final baselineRaw = File('assets/category-baseline.json').readAsStringSync();
      expect(baselineRaw.contains('http://'), false);
      expect(baselineRaw.contains('https://'), false);
      final parsedBaseline = jsonDecode(baselineRaw) as Map<String, dynamic>;
      expect(parsedBaseline['version'], 2);
      expect((parsedBaseline['hashes'] as Map).length, 21);

      final tmp = Directory.systemTemp.createTempSync('kimbox_cat_scan_test_');
      try {
        AppPaths.appRoot = tmp.path;
        AppPaths.cacheDir = p.join(tmp.path, 'cache');
        Directory(AppPaths.cacheDir).createSync(recursive: true);

        const apiA = 'https://Vod.Example.com/api.php/provide/vod///';
        final hashA = CategoryScanner.hashApi('https://vod.example.com/api.php/provide/vod');
        expect(CategoryScanner.hashApi(apiA), hashA);

        File(p.join(tmp.path, 'category-baseline.json')).writeAsStringSync(
          jsonEncode({
            'version': 2,
            'at': 12345,
            'hashes': {
              hashA: {
                'total': 10,
                'empty': ['1', '2'],
                'alive': ['6'],
              },
            },
          }),
        );
        CategoryScanner.resetBaselineCacheForTesting();

        const s1 = SiteInfo(
          key: 'site_hashed',
          name: '测试站',
          type: 1,
          api: apiA,
        );
        const sFail = SiteInfo(
          key: 'site_failed',
          name: '失败站',
          type: 1,
          api: 'https://down.example.com/api',
        );

        await CategoryScanner.seedFromBaseline(99, const [s1, sFail]);
        final emptyRec = CategoryScanner.getSiteEmptyCache(99, 'site_hashed');
        expect(emptyRec.fresh, true);
        expect(emptyRec.empty, ['1', '2']);

        // Negative cache entry should not be treated as valid or counted in summary
        final catCache = CategoryScanner.loadCatCache(99);
        (catCache['sites'] as Map)['site_failed'] = {
          'at': DateTime.now().millisecondsSinceEpoch,
          'failed': true,
          'fp': sFail.fingerprint,
        };
        CategoryScanner.saveCatCache(99, catCache);

        expect(CategoryScanner.getSiteEmptyCache(99, 'site_failed').fresh, false);
        final sum = CategoryScanner.summary(99, const [s1, sFail]);
        expect(sum.cms, 2);
        expect(sum.cached, 1);
      } finally {
        CategoryScanner.resetBaselineCacheForTesting();
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      }
    });
  });

  group('LocalSettingsStore', () {
    test('persists settings in data dir and cleans legacy nested support dir',
        () async {
      final tmp = Directory.systemTemp.createTempSync('kimbox_settings_test_');
      try {
        final appDataRoot = p.join(tmp.path, 'roaming');
        final legacyDir = Directory(p.join(appDataRoot, 'KimBoxTV', 'KimBoxTV'))
          ..createSync(recursive: true);
        File(p.join(legacyDir.path, 'shared_preferences.json')).writeAsStringSync(
          jsonEncode({'flutter.tvbox_hwdec': 'hw', 'flutter.tvbox_scope': 'site'}),
        );

        final settingsPath = p.join(tmp.path, 'data', 'settings.json');
        final store = LocalSettingsStore();
        store.load(
          customFilePath: settingsPath,
          legacyAppDataRoot: appDataRoot,
        );
        expect(store.getString('tvbox_hwdec'), 'hw');
        expect(store.getString('tvbox_scope'), 'site');
        expect(legacyDir.existsSync(), false);

        await store.setString('tvbox_admode', 'skip');
        final reloaded = LocalSettingsStore()
          ..load(customFilePath: settingsPath, legacyAppDataRoot: appDataRoot);
        expect(reloaded.getString('tvbox_admode'), 'skip');
        expect(reloaded.getString('tvbox_hwdec'), 'hw');
      } finally {
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      }
    });
  });

  group('Regression fixes for filter, HLS proxy, headers, and CacheCleaner', () {
    test('respects explicit empty block array in category-filter.json', () {
      final tmp = Directory.systemTemp.createTempSync('kimbox_empty_block_');
      try {
        final filterFile = File(p.join(tmp.path, 'category-filter.json'));
        filterFile.writeAsStringSync(jsonEncode({
          'version': 1,
          'block': [],
          'allow': [],
          'sites': {},
        }));
        AppPaths.categoryFilterFile = filterFile.path;
        final cfg = CategoryFilterService.load(force: true);
        expect(cfg.block, isEmpty);
        const apiSite = SiteInfo(
          key: 'cms1',
          name: 'CMS站',
          type: 1,
          api: 'https://api.example.com/vod',
        );
        expect(CategoryFilterService.isBlockedCategoryName('电影', apiSite), false);
      } finally {
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      }
    });

    test('preserves data: key URIs in proxyUris and deduplicates headers', () {
      const playlist = '#EXTM3U\n'
          '#EXT-X-KEY:METHOD=AES-128,URI="data:text/plain;base64,AAAA"\n'
          'https://cdn.example.com/seg1.ts\n';
      final proxied = HlsAdFilter.proxyUris(playlist, const {}, 8899);
      expect(proxied.contains('URI="data:text/plain;base64,AAAA"'), true);
      expect(proxied.contains('http://127.0.0.1:8899/api/seg?u='), true);

      final hdr = LocalHttpServer.sanitizeHeaders({'user-agent': 'CustomUA/1.0'});
      expect(hdr.keys.where((k) => k.toLowerCase() == 'user-agent').length, 1);
      expect(hdr['user-agent'], 'CustomUA/1.0');
    });

    test('CacheCleaner scans and cleans custom app cache directory accurately',
        () {
      final tmp = Directory.systemTemp.createTempSync('kimbox_cache_clean_');
      try {
        final cacheDir = Directory(p.join(tmp.path, 'cache'))
          ..createSync(recursive: true);
        File(p.join(cacheDir.path, 'config_1.json'))
            .writeAsBytesSync(List<int>.filled(2048, 65));
        final info = CacheCleaner.getCacheInfo(
          customCacheDir: cacheDir.path,
          customAppData: tmp.path,
        );
        expect(info.sizeBytes, 2048);
        expect(info.path, cacheDir.path);
        final res = CacheCleaner.cleanCache(
          customCacheDir: cacheDir.path,
          customAppData: tmp.path,
        );
        expect(res.currentMB, 0.0);
        expect(File(p.join(cacheDir.path, 'config_1.json')).existsSync(), false);
      } finally {
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      }
    });

    test('MpvPlayerService native ASS overlay escaping and backend labels', () {
      expect(
        const MpvMetaSnapshot(renderBackend: 'native_d3d11').renderBackendLabel,
        '原生直出 (vo=gpu / D3D11)',
      );
      expect(
        MpvPlayerService.escapeAssText(r'标题 {1}\n第二行'.replaceAll(r'\n', '\n')),
        r'标题 \{1\}\N第二行',
      );
      final osd = MpvPlayerService.buildNativeOsdAss(
        topLeft: 'Film - E01',
        topRight: '12:00:00',
        bottomLeft: '01:00 / 40:00',
        bottomRight: '2.0 MB/s',
      );
      expect(osd.contains(r'{\an7'), true);
      expect(osd.contains(r'{\an9'), true);
      expect(osd.contains(r'{\an1'), true);
      expect(osd.contains(r'{\an3'), true);
      expect(MpvPlayerService.buildNativeToastAss('已跳过片头').contains(r'{\an5'), true);
      expect(MpvPlayerService.buildNativeToastAss('   '), '');
    });

    testWidgets(
        'PlayerView dispose clears native callbacks, hides viewport, and avoids ref errors',
        (tester) async {
      tester.view.physicalSize = const Size(1024, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const nativeChannel = MethodChannel('kimbox/native_mpv');
      final viewportCalls = <Map<dynamic, dynamic>>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
        if (call.method == 'setViewport' && call.arguments is Map) {
          viewportCalls.add(call.arguments as Map<dynamic, dynamic>);
        }
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(nativeChannel, null);
      });

      final container = ProviderContainer();
      addTearDown(container.dispose);
      final ctrl = container.read(appControllerProvider.notifier);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: PlayerView()),
          ),
        ),
      );
      await tester.pump();
      expect(ctrl.mpvService.onNativeTap, isNotNull);
      expect(ctrl.mpvService.onNativeDoubleTap, isNotNull);
      expect(ctrl.mpvService.onControlAction, isNotNull);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: SizedBox.shrink()),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 2));

      expect(tester.takeException(), isNull);
      expect(ctrl.mpvService.onNativeTap, isNull);
      expect(ctrl.mpvService.onNativeDoubleTap, isNull);
      expect(ctrl.mpvService.onNativeMouseMove, isNull);
      expect(ctrl.mpvService.onControlAction, isNull);
      expect(viewportCalls.any((m) => m['visible'] == false), isTrue);
    });

    test(
        'SearchSuggestService merges pinyin initials results, prioritizes clean titles, and deduplicates',
        () {
      final youku = <String, dynamic>{
        'q': 'swkhrml',
        'r': [
          {'w': '十万狂花入梦来', 'k': 5},
          {'w': '十万狂花入梦来花絮', 'k': 4},
          {'w': '十万狂花入梦来深度解读', 'k': 4},
        ],
      };
      final iqiyi = <String, dynamic>{
        'code': 'A00000',
        'data': [
          {'name': '十万狂花入梦来深度解读', 'cname': '', 'year': 2010},
          {'name': '十万狂花入梦来', 'cname': '电视剧', 'year': 2026},
          {'name': '流浪地球', 'cname': '电影', 'year': 2019},
        ],
      };

      final list = SearchSuggestService.parseAndMerge(youku, iqiyi, limit: 10);
      expect(list.first.title, '十万狂花入梦来');
      expect(list.first.subtitle, '电视剧 · 2026');
      final titles = list.map((e) => e.title).toList();
      // Exact duplicate merged across sources rather than repeated.
      expect(titles.where((t) => t == '十万狂花入梦来').length, 1);
      expect(titles.where((t) => t == '十万狂花入梦来深度解读').length, 1);
      // Clean movie entry ranks above derivative clips/commentary noise.
      expect(titles.indexOf('流浪地球'), lessThan(titles.indexOf('十万狂花入梦来花絮')));
    });

    testWidgets(
        'HomeView clicking suggestion replaces pinyin initials with Chinese title and searches it',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SearchSuggestService.clearCache();
      SearchSuggestService.seedCache('swkhrml', const [
        SearchSuggestion(title: '十万狂花入梦来', subtitle: '电视剧 · 2026', score: 150),
        SearchSuggestion(title: '十万狂花入梦来新剧', score: 70),
      ]);
      addTearDown(SearchSuggestService.clearCache);

      final searchedKeywords = <String>[];
      final container = ProviderContainer(
        overrides: [
          appControllerProvider.overrideWith(
            (_) => _SearchSpyController(searchedKeywords),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: HomeView()),
        ),
      );
      await tester.pump();

      final field = find.byType(TextField);
      await tester.tap(field);
      await tester.enterText(field, 'swkhrml');
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pump();

      final option = find.text('十万狂花入梦来');
      expect(option, findsOneWidget);

      await tester.tap(option);
      await tester.pump();

      final ctrl = tester.widget<TextField>(field).controller!;
      expect(ctrl.text, '十万狂花入梦来');
      expect(searchedKeywords, ['十万狂花入梦来']);
    });

    test(
        'cleanHtmlText strips tags, decodes named/numeric/double-encoded HTML entities, and collapses &nbsp; runs',
        () {
      const dirty =
          '<p>&nbsp;&nbsp;&nbsp;&nbsp;第一段&amp;nbsp;内容&#65;&ldquo;测试&rdquo;</p><br/>'
          '<p>&nbsp;&nbsp;第二段&hellip;&#x4E2D;&#x6587;&nbsp;</p>';
      expect(
        cleanHtmlText(dirty),
        '第一段 内容A“测试”\n第二段…中文',
      );
      expect(cleanHtmlText(null), '');
    });

    test(
        'AppController clickPlayMode persists and history episode matching picks recorded source & episode',
        () async {
      final tmp = await Directory.systemTemp.createTemp('kimbox_play_mode_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      final settingsPath = p.join(tmp.path, 'settings.json');
      final store = LocalSettingsStore()..load(customFilePath: settingsPath);
      expect(store.getString('tvbox_click_play_mode'), isNull);
      await store.setString('tvbox_click_play_mode', 'direct');
      final reloaded = LocalSettingsStore()..load(customFilePath: settingsPath);
      expect(reloaded.getString('tvbox_click_play_mode'), 'direct');

      final detail = VideoDetail(
        vodId: '100',
        vodName: '宝珠',
        vodPic: '',
        vodRemarks: '更新至第21集',
        typeName: '国产剧',
        content: '测试剧情简介',
        director: '导演甲',
        actor: '演员乙',
        year: '2026',
        area: '中国大陆',
        siteKey: 's1',
        playSources: const [
          PlaySource(
            sourceName: 'liangzi',
            episodes: [Episode(title: '第01集', url: 'https://a/1.m3u8')],
          ),
          PlaySource(
            sourceName: 'lzm3u8',
            episodes: [
              Episode(title: '第01集', url: 'https://b/1.m3u8'),
              Episode(title: '第02集', url: 'https://b/2.m3u8'),
              Episode(title: '第03集', url: 'https://b/3.m3u8'),
            ],
          ),
        ],
        history: const HistoryItem(
          siteKey: 's1',
          vodId: '100',
          vodName: '宝珠',
          vodPic: '',
          source: 'lzm3u8',
          epName: '第03集',
          epIndex: 2,
          epUrl: 'https://b/3.m3u8',
          position: 125,
          duration: 2400,
          updatedAt: 1,
        ),
      );

      final srcIdx = AppController.resolveInitialSourceIndex(detail);
      expect(srcIdx, 1);
      final match = AppController.resolveHistoryEpisodeMatch(detail, srcIdx);
      expect(match?.epIdx, 2);
      expect(match?.resumeAt, 125.0);
      expect(AppController.resolveHistoryEpisodeMatch(detail, 0), isNull);
    });

    testWidgets(
        'VodDetailDialog highlights history episode 3 and triggers resume playback on tap',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final detail = VideoDetail(
        vodId: '100',
        vodName: '宝珠',
        vodPic: '',
        vodRemarks: '更新至第21集',
        typeName: '国产剧',
        content: '一段清晰完整的剧情简介',
        director: '郭锋',
        actor: '主演甲',
        year: '2026',
        area: '中国大陆',
        siteKey: 's1',
        playSources: const [
          PlaySource(
            sourceName: 'liangzi',
            episodes: [Episode(title: '第01集', url: 'https://a/1.m3u8')],
          ),
          PlaySource(
            sourceName: 'lzm3u8',
            episodes: [
              Episode(title: '第01集', url: 'https://b/1.m3u8'),
              Episode(title: '第02集', url: 'https://b/2.m3u8'),
              Episode(title: '第03集', url: 'https://b/3.m3u8'),
            ],
          ),
        ],
        history: const HistoryItem(
          siteKey: 's1',
          vodId: '100',
          vodName: '宝珠',
          vodPic: '',
          source: 'lzm3u8',
          epName: '第03集',
          epIndex: 2,
          epUrl: 'https://b/3.m3u8',
          position: 125,
          duration: 2400,
          updatedAt: 1,
        ),
      );

      final recordedPlays =
          <({String vodId, int sourceIdx, int epIdx, double resumeAt})>[];
      final container = ProviderContainer(
        overrides: [
          appControllerProvider.overrideWith(
            (_) => _DetailPlaySpyController(recordedPlays),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(appControllerProvider).clickPlayMode, 'info');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: ElevatedButton(
                  onPressed: () => showVodDetailModal(
                    ctx,
                    item: VideoItem(vodId: '100', vodName: '宝珠'),
                    preloadedDetail: detail,
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('选集播放'), findsOneWidget);
      expect(find.text('共 3 集'), findsOneWidget);
      expect(find.text('一段清晰完整的剧情简介'), findsOneWidget);
      expect(find.text('上次播放：第03集 · lzm3u8 · 2:05'), findsOneWidget);
      // Only history episode 第03集 renders the play arrow highlight icon.
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);

      await tester.tap(find.text('第03集'));
      await tester.pumpAndSettle();

      expect(recordedPlays.length, 1);
      expect(recordedPlays.single.vodId, '100');
      expect(recordedPlays.single.sourceIdx, 1);
      expect(recordedPlays.single.epIdx, 2);
      expect(recordedPlays.single.resumeAt, 125.0);
    });

    test(
        'AppController updatePopupEnabled gating respects popup toggle, playerOpen, skipped & session version',
        () async {
      final tmp = await Directory.systemTemp.createTemp('kimbox_upd_popup_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      final settingsPath = p.join(tmp.path, 'settings.json');
      final store = LocalSettingsStore()..load(customFilePath: settingsPath);
      expect(store.getString('tvbox_upd_popup') != '0', isTrue);
      await store.setString('tvbox_upd_popup', '0');
      final reloaded = LocalSettingsStore()..load(customFilePath: settingsPath);
      expect(reloaded.getString('tvbox_upd_popup') != '0', isFalse);

      const snap = UpdateStatusSnapshot(
        current: '3.18.35',
        mode: 'installer',
        checking: false,
        lastCheck: 1,
        hasUpdate: true,
        latest: ReleaseInfo(
          version: '3.18.36',
          tag: 'v3.18.36',
          notes: '新增弹窗更新提示',
          htmlUrl: 'https://github.com/jacurtwong/KimBoxTV/releases/tag/v3.18.36',
          publishedAt: '2026-11-30',
          assets: [
            UpdateAsset(
              name: 'KimBoxTV_v3.18.36_Setup.exe',
              url: 'https://example.com/setup.exe',
              size: 128000000,
            ),
          ],
        ),
        asset: UpdateAsset(
          name: 'KimBoxTV_v3.18.36_Setup.exe',
          url: 'https://example.com/setup.exe',
          size: 128000000,
        ),
        downloading: false,
        progress: 0,
        error: '',
      );

      expect(
        AppController.shouldAutoPromptUpdate(
          popupEnabled: true,
          playerOpen: false,
          status: snap,
          skippedVersion: '',
          sessionPromptedVersion: '',
        ),
        isTrue,
      );
      expect(
        AppController.shouldAutoPromptUpdate(
          popupEnabled: false,
          playerOpen: false,
          status: snap,
          skippedVersion: '',
          sessionPromptedVersion: '',
        ),
        isFalse,
      );
      expect(
        AppController.shouldAutoPromptUpdate(
          popupEnabled: true,
          playerOpen: true,
          status: snap,
          skippedVersion: '',
          sessionPromptedVersion: '',
        ),
        isFalse,
      );
      expect(
        AppController.shouldAutoPromptUpdate(
          popupEnabled: true,
          playerOpen: false,
          status: snap,
          skippedVersion: '3.18.36',
          sessionPromptedVersion: '',
        ),
        isFalse,
      );
      expect(
        AppController.shouldShowUpdateBadge(
          status: snap,
          skippedVersion: '',
        ),
        isTrue,
      );
      expect(
        AppController.shouldShowUpdateBadge(
          status: snap,
          skippedVersion: '3.18.36',
        ),
        isFalse,
      );
    });

    testWidgets(
        'UpdateAvailableDialog displays release notes and invokes direct download or skip',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final spy = _UpdateSpyController();
      final container = ProviderContainer(
        overrides: [appControllerProvider.overrideWith((_) => spy)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: UpdateAvailableDialog()),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('发现新版本 v3.18.36'), findsOneWidget);
      expect(find.text('支持一键下载更新与进度展示'), findsOneWidget);
      expect(find.text('立即更新'), findsOneWidget);

      await tester.tap(find.text('立即更新'));
      await tester.pump();
      expect(spy.downloadCalls, 1);

      await tester.tap(find.text('忽略此版本'));
      await tester.pumpAndSettle();
      expect(spy.skipCalls, 1);
    });

    test(
        'ConfigParser safely handles non-list sites and malformed base URLs',
        () {
      final parsed = ConfigParser.parseText('{"sites": "not-a-list"}');
      expect(parsed.sites, isEmpty);

      final resolved = ConfigParser.resolveResourceSpec(
        'lib/spider.jar',
        'http://[::invalid',
      );
      expect(resolved, 'lib/spider.jar');
    });

    test(
        'HlsAdFilter resolves // protocol-relative URIs and strips cross-origin credentials',
        () {
      const raw = '#EXTM3U\n'
          '#EXT-X-KEY:METHOD=AES-128,URI="//keys.origin.example.com/k.key"\n'
          '//sub.origin.example.com/seg1.ts\n'
          '//other-cdn.example.net/seg2.ts\n';
      final abs = HlsAdFilter.absolutizePlaylist(
        raw,
        'https://origin.example.com/live/index.m3u8',
      );
      expect(abs.contains('URI="https://keys.origin.example.com/k.key"'), true);
      expect(abs.contains('https://sub.origin.example.com/seg1.ts'), true);

      final proxied = HlsAdFilter.proxyUris(
        abs,
        const {
          'Cookie': 'sid=secret',
          'Authorization': 'Bearer tok',
          'Referer': 'https://origin.example.com/',
        },
        8899,
        baseUrl: 'https://origin.example.com/live/index.m3u8',
      );
      final lines = proxied.split('\n');
      final sameSubSeg = lines.firstWhere((l) => l.contains('seg1.ts'));
      final crossSeg = lines.firstWhere((l) => l.contains('seg2.ts'));
      final sameH = Uri.parse(sameSubSeg).queryParameters['h']!;
      final crossH = Uri.parse(crossSeg).queryParameters['h']!;
      expect(sameH.contains('Cookie'), true);
      expect(sameH.contains('Authorization'), true);
      expect(crossH.contains('Cookie'), false);
      expect(crossH.contains('Authorization'), false);
      expect(crossH.contains('Referer'), true);
    });

    test('LocalHttpServer validateProxyTarget rejects private/loopback targets with 403',
        () {
      expect(LocalHttpServer.validateProxyTarget('ftp://example.com/a').status, 400);
      expect(LocalHttpServer.validateProxyTarget('http://127.0.0.1:8080/secret').status, 403);
      expect(LocalHttpServer.validateProxyTarget('http://169.254.169.254/latest').status, 403);
      expect(LocalHttpServer.validateProxyTarget('http://localhost/admin').status, 403);
      expect(LocalHttpServer.validateProxyTarget('https://cdn.example.com/seg.ts').status, 200);
    });

    test(
        'AppController closePlayer clears stale player/detail state and cleanUpdateCache clears downloaded badge',
        () async {
      final tmp = Directory.systemTemp.createTempSync('kimbox_ctrl_reg_');
      String? prevUpdatesDir;
      String? prevAppRoot;
      try {
        prevUpdatesDir = AppPaths.updatesDir;
      } catch (_) {}
      try {
        prevAppRoot = AppPaths.appRoot;
      } catch (_) {}
      AppPaths.appRoot = tmp.path;
      AppPaths.updatesDir = p.join(tmp.path, 'updates');
      Directory(AppPaths.updatesDir).createSync(recursive: true);
      File(p.join(AppPaths.updatesDir, 'KimBoxTV_v3.18.36_Setup.exe'))
          .writeAsBytesSync(const [1, 2, 3, 4]);

      const nativeChannel = MethodChannel('kimbox/native_mpv');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async => true);

      addTearDown(() {
        if (prevUpdatesDir != null) AppPaths.updatesDir = prevUpdatesDir;
        if (prevAppRoot != null) AppPaths.appRoot = prevAppRoot;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(nativeChannel, null);
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });

      final ctrl = _UpdateSpyController(
        downloaded: (
          name: 'KimBoxTV_v3.18.36_Setup.exe',
          path: 'C:/fake/setup.exe',
          size: 4,
        ),
      );
      addTearDown(ctrl.dispose);

      ctrl.state = ctrl.state.copyWith(
        playerOpen: true,
        currentDetail: VideoDetail(
          siteKey: 's1',
          vodId: 'v1',
          vodName: '测试',
          playSources: const [],
        ),
        currentSourceIdx: 2,
        currentEpIdx: 5,
        tracks: const [
          MpvTrackItem(
            type: 'sub',
            id: '1',
            title: '中文',
            lang: 'zh',
            codec: 'ass',
            external: false,
          ),
        ],
        currentSubId: '1',
        currentAudioId: '2',
        mpv: const MpvStateSnapshot(position: 42.0, duration: 120.0),
        adDebug: const AdDebugSnapshot(
          title: '测试',
          url: 'https://example.com/a.m3u8',
          proxy: true,
          duration: 120.0,
          ranges: [],
          chunks: [],
          mode: 'cut',
          wantCut: true,
          cut: false,
          cuts: [],
          removed: 0.0,
        ),
        lastProbe: const ProbeResult(disc: 1, segments: 20, duration: 120),
        adHitIndex: 0,
        adSkipLocked: true,
      );

      await ctrl.closePlayer();
      expect(ctrl.state.playerOpen, false);
      expect(ctrl.state.currentDetail, isNull);
      expect(ctrl.state.currentSourceIdx, 0);
      expect(ctrl.state.currentEpIdx, 0);
      expect(ctrl.state.tracks, isEmpty);
      expect(ctrl.state.currentSubId, 'no');
      expect(ctrl.state.currentAudioId, '');
      expect(ctrl.state.mpv.position, 0.0);
      expect(ctrl.state.adDebug, isNull);
      expect(ctrl.state.lastProbe, isNull);
      expect(ctrl.state.adHitIndex, -1);
      expect(ctrl.state.adSkipLocked, false);

      ctrl.saveHistory();

      expect(ctrl.state.updateStatus.downloaded, isNotNull);
      ctrl.cleanUpdateCache();
      expect(ctrl.state.updateStatus.downloaded, isNull);
      expect(Directory(AppPaths.updatesDir).listSync(), isEmpty);
    });

    testWidgets(
        'UpdateAvailableDialog keeps dialog open if applyUpdate returns false',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final spy = _UpdateSpyController(
        downloaded: (
          name: 'KimBoxTV-portable.zip',
          path: 'C:/fake/KimBoxTV-portable.zip',
          size: 128000000,
        ),
        mode: 'portable',
        applyResult: false,
      );
      final container = ProviderContainer(
        overrides: [appControllerProvider.overrideWith((_) => spy)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: UpdateAvailableDialog()),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('打开更新目录'));
      await tester.pump();
      expect(spy.applyCalls, 1);
      expect(find.byType(UpdateAvailableDialog), findsOneWidget);
    });

    testWidgets('HomeView video cards do not overflow under 1.6x text scale',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final spy = _UpdateSpyController();
      spy.state = spy.state.copyWith(
        listMode: ListMode.search,
        videos: [
          VideoItem(
            vodId: 'v1',
            vodName: '超长测试片名第一行超长测试片名第二行一定要换行显示测试',
            vodRemarks: '更新至25集',
            siteName: '极速影视资源站点名称',
            sources: 3,
          ),
        ],
      );
      final container = ProviderContainer(
        overrides: [appControllerProvider.overrideWith((_) => spy)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(1.6)),
              child: HomeView(),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.textContaining('超长测试片名'), findsOneWidget);
    });

    testWidgets(
        'PlayerView delegates controls bar to native controls overlay and dispatches onControlAction',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final nativeCalls = <({String method, Object? args})>[];
      const nativeChannel = MethodChannel('kimbox/native_mpv');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
        nativeCalls.add((method: call.method, args: call.arguments));
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(nativeChannel, null);
      });

      final spy = _UpdateSpyController();
      spy.state = spy.state.copyWith(playerOpen: true);
      final container = ProviderContainer(
        overrides: [appControllerProvider.overrideWith((_) => spy)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: PlayerView()),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('主页'), findsNothing);
      expect(nativeCalls.any((c) => c.method == 'setControlsLayout'), isTrue);
      expect(nativeCalls.any((c) => c.method == 'setControlsState'), isTrue);

      final codec = const StandardMethodCodec();
      final msg = codec.encodeMethodCall(
        const MethodCall('onControlAction', {'action': 'toggleOsd', 'value': 0.0}),
      );
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage('kimbox/native_mpv', msg, (_) {});
      await tester.pump();
      expect(spy.state.osdVisible, isTrue);
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets(
        'VodDetailCard and PlayerSettingsCard modals render sources, episodes, same-source cards, and external play with white hover border',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final spy = _UpdateSpyController();
      final detail = VideoDetail(
        vodId: 'v1',
        vodName: '测试剧集',
        siteKey: 's1',
        playSources: const [
          PlaySource(
            sourceName: 'liangzi',
            episodes: [
              Episode(title: '第01集', url: 'https://example.com/1.m3u8'),
            ],
          ),
        ],
      );
      spy.state = spy.state.copyWith(
        playerOpen: true,
        currentDetail: detail,
        sameSources: const [
          SameSourceResult(
            siteKey: 's1',
            siteName: 'TV-当前',
            vodId: 'v1',
            vodName: '测试剧集',
            pic: '',
            lines: ['liangzi'],
            episodes: 1,
            ms: 200,
          ),
          SameSourceResult(
            siteKey: 's2',
            siteName: 'TV-量子',
            vodId: 'v2',
            vodName: '测试剧集',
            pic: '',
            lines: ['lzm3u8'],
            episodes: 1,
            ms: 420,
          ),
        ],
      );
      final container = ProviderContainer(
        overrides: [appControllerProvider.overrideWith((_) => spy)],
      );
      addTearDown(container.dispose);

      var epClosed = 0;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: VodDetailCard(
                item: VideoItem(vodId: 'v1', vodName: '测试剧集', siteKey: 's1'),
                preloadedDetail: detail,
                playbackMode: true,
                embeddedInWindow: true,
                onClose: () => ++epClosed,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('选集播放'), findsOneWidget);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);

      for (final label in ['liangzi', '第01集', 'TV-量子']) {
        final finder = find.text(label);
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await mouse.moveTo(tester.getCenter(finder));
        await tester.pumpAndSettle();
        final animated = tester.widget<AnimatedContainer>(
          find
              .ancestor(
                of: finder,
                matching: find.byType(AnimatedContainer),
              )
              .first,
        );
        final fgDec = animated.foregroundDecoration! as BoxDecoration;
        expect(fgDec.border?.top.color, Colors.white);
      }

      await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
      await tester.pump();
      expect(epClosed, 1);

      var settingsClosed = 0;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: PlayerSettingsCard(
                embeddedInWindow: true,
                onClose: () => ++settingsClosed,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('播放设置与功能'), findsOneWidget);

      final extFinder = find.text('🚀 用 PC 播放器播放');
      await mouse.moveTo(tester.getCenter(extFinder));
      await tester.pumpAndSettle();
      final extAnimated = tester.widget<AnimatedContainer>(
        find
            .ancestor(
              of: extFinder,
              matching: find.byType(AnimatedContainer),
            )
            .first,
      );
      final extFg = extAnimated.foregroundDecoration! as BoxDecoration;
      expect(extFg.border?.top.color, Colors.white);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.pump();
      expect(settingsClosed, 1);
    });

    testWidgets(
        'UpdateAvailableDialog and KimButton variants show white border on mouse hover',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final spy = _UpdateSpyController();
      final container = ProviderContainer(
        overrides: [appControllerProvider.overrideWith((_) => spy)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: UpdateAvailableDialog()),
          ),
        ),
      );
      await tester.pump();

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);

      for (final targetFinder in [
        find.byIcon(Icons.close_rounded),
        find.text('GitHub 发布页 ↗'),
        find.text('忽略此版本'),
        find.text('稍后再说'),
        find.text('立即更新'),
      ]) {
        await mouse.moveTo(tester.getCenter(targetFinder));
        await tester.pumpAndSettle();
        final animated = tester.widget<AnimatedContainer>(
          find
              .ancestor(
                of: targetFinder,
                matching: find.byType(AnimatedContainer),
              )
              .first,
        );
        final fgDec = animated.foregroundDecoration! as BoxDecoration;
        expect(fgDec.border?.top.color, Colors.white);
      }
    });

    testWidgets(
        'HomeView category pills and filter chips show white border on mouse hover',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final spy = _UpdateSpyController();
      spy.state = spy.state.copyWith(
        updatePopupEnabled: false,
        listMode: ListMode.category,
        activeCategoryId: '1',
        categories: const [
          CategoryItem(typeId: '1', typeName: '动作片'),
          CategoryItem(typeId: '2', typeName: '喜剧片'),
        ],
        spiderFilters: const {
          '1': [
            SpiderFilterGroup(
              key: 'year',
              name: '年份',
              values: [SpiderFilterValue(n: '2026', v: '2026')],
            ),
          ],
        },
      );
      final container = ProviderContainer(
        overrides: [appControllerProvider.overrideWith((_) => spy)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: HomeView()),
        ),
      );
      await tester.pump();

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);

      for (final label in ['⭐ 收藏', '🕘 历史', '动作片', '喜剧片', '全部', '2026']) {
        final finder = find.text(label);
        await mouse.moveTo(tester.getCenter(finder));
        await tester.pumpAndSettle();
        final animated = tester.widget<AnimatedContainer>(
          find
              .ancestor(
                of: finder,
                matching: find.byType(AnimatedContainer),
              )
              .first,
        );
        final fgDec = animated.foregroundDecoration! as BoxDecoration;
        expect(fgDec.border?.top.color, Colors.white);
      }
    });

    testWidgets(
        'KimDropdown trigger and menu items show white border on hover and select on tap',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      String selected = 's1';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: StatefulBuilder(
                builder: (ctx, setState) => KimDropdown<String>(
                  value: selected,
                  items: const [
                    KimSelectItem(value: 's1', label: '📺 TV-暴风采集 · 519ms'),
                    KimSelectItem(value: 's2', label: '📺 TV-量子 · 555ms'),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => selected = v);
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);

      final triggerFinder = find.text('📺 TV-暴风采集 · 519ms');
      await mouse.moveTo(tester.getCenter(triggerFinder));
      await tester.pumpAndSettle();
      final triggerAnimated = tester.widget<AnimatedContainer>(
        find
            .ancestor(
              of: triggerFinder,
              matching: find.byType(AnimatedContainer),
            )
            .first,
      );
      expect(
        (triggerAnimated.foregroundDecoration! as BoxDecoration)
            .border
            ?.top
            .color,
        Colors.white,
      );

      // Open dropdown menu and hover second item
      await tester.tap(triggerFinder);
      await tester.pumpAndSettle();

      final itemFinder = find.text('📺 TV-量子 · 555ms');
      expect(itemFinder, findsOneWidget);
      await mouse.moveTo(tester.getCenter(itemFinder));
      await tester.pumpAndSettle();
      final itemAnimated = tester.widget<AnimatedContainer>(
        find
            .ancestor(
              of: itemFinder,
              matching: find.byType(AnimatedContainer),
            )
            .first,
      );
      expect(
        (itemAnimated.foregroundDecoration! as BoxDecoration)
            .border
            ?.top
            .color,
        Colors.white,
      );

      await tester.tap(itemFinder);
      await tester.pumpAndSettle();
      expect(selected, 's2');
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'VodDetailDialog right pane lines, episodes, favorite and close buttons show white hover border',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final detail = VideoDetail(
        vodId: '100',
        vodName: '宝珠',
        playSources: const [
          PlaySource(
            sourceName: 'liangzi',
            episodes: [Episode(title: '第01集', url: 'https://a/1.m3u8')],
          ),
          PlaySource(
            sourceName: 'lzm3u8',
            episodes: [
              Episode(title: '第01集', url: 'https://b/1.m3u8'),
              Episode(title: '第03集', url: 'https://b/3.m3u8'),
            ],
          ),
        ],
        history: const HistoryItem(
          siteKey: 's1',
          vodId: '100',
          vodName: '宝珠',
          vodPic: '',
          source: 'lzm3u8',
          epName: '第03集',
          epIndex: 1,
          epUrl: 'https://b/3.m3u8',
          position: 125,
          duration: 2400,
          updatedAt: 1,
        ),
      );
      final container = ProviderContainer(
        overrides: [
          appControllerProvider.overrideWith(
            (_) => _DetailPlaySpyController(const []),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: ElevatedButton(
                  onPressed: () => showVodDetailModal(
                    ctx,
                    item: VideoItem(vodId: '100', vodName: '宝珠'),
                    preloadedDetail: detail,
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);

      for (final finder in [
        find.byIcon(Icons.star_outline_rounded),
        find.byIcon(Icons.close_rounded),
        find.text('liangzi'),
        find.text('lzm3u8'),
        find.text('第01集'),
        find.text('第03集'),
      ]) {
        await mouse.moveTo(tester.getCenter(finder));
        await tester.pumpAndSettle();
        final animated = tester.widget<AnimatedContainer>(
          find
              .ancestor(
                of: finder,
                matching: find.byType(AnimatedContainer),
              )
              .first,
        );
        final fgDec = animated.foregroundDecoration! as BoxDecoration;
        expect(fgDec.border?.top.color, Colors.white);
      }
    });
  });

  group('DoubanRepository', () {
    test('parsePage parses movie/tv shapes, scores, subtitles and empty end', () {
      final raw = jsonEncode({
        'total': 50,
        'subject_collection_items': [
          {
            'id': '101',
            'title': '星际穿越',
            'cover': {'url': 'https://img9.doubanio.com/view/photo/s/1.jpg'},
            'rating': {'value': 9.4},
            'year': 2014,
            'card_subtitle': '2014 / 美国 / 科幻 / 冒险',
          },
          {
            'id': '102',
            'title': '漫长的季节',
            'pic': {'large': 'https://img2.doubanio.com/view/photo/l/2.jpg'},
            'rating': {'value': 0},
            'episodes_info': '共12集',
          },
          {
            'id': '103',
            'title': '无封面条目',
          },
        ],
      });

      final page = DoubanRepository.parsePage(raw, start: 0);
      expect(page.total, 50);
      expect(page.items.length, 2);
      expect(page.hasMore, true);
      expect(page.nextStart, 2);

      final movie = page.items[0];
      expect(movie.score, '9.4');
      expect(movie.subtitle, '2014 / 美国');
      expect(movie.toVodItem().siteKey, kBuiltinDoubanSiteKey);
      expect(movie.toVodItem().doubanScore, '9.4');

      final tv = page.items[1];
      expect(tv.score, isNull);
      expect(tv.subtitle, '共12集');
      expect(tv.poster, 'https://img2.doubanio.com/view/photo/l/2.jpg');

      final emptyEnd = DoubanRepository.parsePage(
        jsonEncode({'total': 999, 'subject_collection_items': []}),
        start: 24,
      );
      expect(emptyEnd.hasMore, false);
    });

    test('searchKeyword cleans season/brackets noise and falls back cleanly', () {
      expect(DoubanRepository.searchKeyword('沙丘 (2024) 第二季'), '沙丘');
      expect(DoubanRepository.searchKeyword('庆余年【4K】第2季'), '庆余年');
      expect(DoubanRepository.searchKeyword('（动画版）鬼灭之刃'), '鬼灭之刃');
      expect(DoubanRepository.searchKeyword('(2025)'), '(2025)');
    });

    test('fetchPage caches, deduplicates in-flight calls and supports forceRefresh', () async {
      var calls = 0;
      final repo = DoubanRepository(
        httpGet: (_) async {
          calls++;
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return jsonEncode({
            'total': 1,
            'subject_collection_items': [
              {
                'id': '1',
                'title': '测试电影',
                'cover': {'url': 'https://img1.doubanio.com/1.jpg'},
                'rating': {'value': 8.2},
              },
            ],
          });
        },
      );

      final batch = await Future.wait([
        repo.fetchPage('movie_hot', start: 0, count: 24),
        repo.fetchPage('movie_hot', start: 0, count: 24),
      ]);
      expect(calls, 1);
      expect(batch.first.items.single.title, '测试电影');

      await repo.fetchPage('movie_hot', start: 0, count: 24);
      expect(calls, 1);

      await repo.fetchPage('movie_hot', start: 0, count: 24, forceRefresh: true);
      expect(calls, 2);
    });
  });

  group('DoubanHotController & UI', () {
    test('resolveDefaultSiteKey honors toggle, explicit default site and fallback', () {
      const sites = [
        SiteInfo(key: 's1', name: '站1', type: 1, api: 'https://a.com/vod'),
        SiteInfo(key: 's2', name: '站2', type: 1, api: 'https://b.com/vod'),
      ];
      expect(
        AppController.resolveDefaultSiteKey(sites, '', doubanHotEnabled: true),
        kBuiltinDoubanSiteKey,
      );
      expect(
        AppController.resolveDefaultSiteKey(sites, 's2', doubanHotEnabled: true),
        's2',
      );
      expect(
        AppController.resolveDefaultSiteKey(sites, 'missing', doubanHotEnabled: true),
        kBuiltinDoubanSiteKey,
      );
      expect(
        AppController.resolveDefaultSiteKey(sites, '', doubanHotEnabled: false),
        's1',
      );
      expect(
        AppController.resolveDefaultSiteKey(
          sites,
          kBuiltinDoubanSiteKey,
          doubanHotEnabled: false,
        ),
        's1',
      );
    });

    test('controller loads 5 categories, paginates, guards empty search and toggles cleanly', () async {
      final repo = DoubanRepository(
        httpGet: (uri) async {
          final start = int.tryParse(uri.queryParameters['start'] ?? '0') ?? 0;
          if (start == 0) {
            return jsonEncode({
              'total': 3,
              'subject_collection_items': [
                {
                  'id': '1',
                  'title': '电影A',
                  'cover': {'url': 'https://img1.doubanio.com/a.jpg'},
                  'rating': {'value': 8.6},
                },
                {
                  'id': '2',
                  'title': '电影B',
                  'cover': {'url': 'https://img1.doubanio.com/b.jpg'},
                  'rating': {'value': 7.9},
                },
              ],
            });
          }
          return jsonEncode({
            'total': 3,
            'subject_collection_items': [
              {
                'id': '2',
                'title': '电影B',
                'cover': {'url': 'https://img1.doubanio.com/b.jpg'},
                'rating': {'value': 7.9},
              },
              {
                'id': '3',
                'title': '电影C',
                'cover': {'url': 'https://img1.doubanio.com/c.jpg'},
                'rating': {'value': 8.1},
              },
            ],
          });
        },
      );

      final ctrl = AppController(doubanRepository: repo);
      await ctrl.switchSite(kBuiltinDoubanSiteKey);
      expect(ctrl.state.isDoubanActive, true);
      expect(ctrl.state.categories.length, kDoubanCategories.length);
      expect(
        ctrl.state.categories.map((c) => c.typeName).toList(),
        kDoubanCategories.map((c) => c.name).toList(),
      );
      expect(ctrl.state.activeCategoryId, 'movie_latest');
      expect(ctrl.state.videos.map((v) => v.vodName).toList(), ['电影A', '电影B']);
      expect(ctrl.state.pagecount, 2);

      await ctrl.loadMore();
      expect(ctrl.state.videos.map((v) => v.vodName).toList(), [
        '电影A',
        '电影B',
        '电影C',
      ]);
      expect(ctrl.state.page, 2);
      expect(ctrl.state.pagecount, 2);

      // 无配置源时搜索豆瓣条目不清空当前榜单并给出提示
      await ctrl.doSearch('电影A');
      expect(ctrl.state.videos.length, 3);
      expect(ctrl.state.toastText, contains('配置源'));

      // 关闭开关且无配置源时退出豆瓣虚拟站；重新开启后自动恢复
      await ctrl.setDoubanHotEnabled(false);
      expect(ctrl.state.doubanHotEnabled, false);
      expect(ctrl.state.activeSiteKey, '');
      expect(ctrl.state.videos, isEmpty);

      await ctrl.setDoubanHotEnabled(true);
      expect(ctrl.state.doubanHotEnabled, true);
      expect(ctrl.state.activeSiteKey, kBuiltinDoubanSiteKey);
      expect(ctrl.state.videos.length, 2);
      ctrl.dispose();
    });

    testWidgets(
      'HomeView renders Douban cards without overflow, hides fav, and clicks into cleaned search',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final searchLog = <String>[];
        final ctrl = _DoubanTestController(searchLog);
        final container = ProviderContainer(
          overrides: [appControllerProvider.overrideWith((_) => ctrl)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(1.6)),
              child: MaterialApp(home: HomeView()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('点海报即在已启用站点搜索该片，不进豆瓣详情'), findsOneWidget);
        expect(find.text('8.6'), findsOneWidget);
        expect(find.text('☆'), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('沙丘 (2024) 第二季'));
        await tester.pumpAndSettle();

        expect(searchLog, ['沙丘']);
        final tf = tester.widget<TextField>(find.byType(TextField).first);
        expect(tf.controller?.text, '沙丘');
      },
    );

    testWidgets(
      'Manager dialog shows Douban Hot toggle defaulting ON and persists toggle off',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final ctrl = _DoubanTestController([]);
        final container = ProviderContainer(
          overrides: [appControllerProvider.overrideWith((_) => ctrl)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: ElevatedButton(
                    onPressed: () => showConfigManagerDialog(ctx),
                    child: const Text('open_mgr'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open_mgr'));
        await tester.pumpAndSettle();

        expect(find.text('豆瓣热播：'), findsOneWidget);
        expect(find.text('开启（默认）'), findsOneWidget);

        await tester.tap(find.text('开启（默认）'));
        await tester.pumpAndSettle();

        expect(ctrl.state.doubanHotEnabled, false);
        expect(find.text('已关闭'), findsOneWidget);
        expect(find.text('已隐藏「豆瓣热播」，启动时使用默认或首个可用站点'), findsOneWidget);

        await tester.pump(const Duration(seconds: 3));
      },
    );

    testWidgets(
      'Manager dialog shows poster cache retention/limit presets and updates state',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final ctrl = _DoubanTestController([]);
        final container = ProviderContainer(
          overrides: [appControllerProvider.overrideWith((_) => ctrl)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: ElevatedButton(
                    onPressed: () => showConfigManagerDialog(ctx),
                    child: const Text('open_mgr'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open_mgr'));
        await tester.pumpAndSettle();

        expect(find.text('海报保留：'), findsOneWidget);
        expect(find.text('海报上限：'), findsOneWidget);
        expect(ctrl.state.posterCacheMaxDays, 30);
        expect(ctrl.state.posterCacheMaxMb, 500);

        await tester.tap(find.text('7天'));
        await tester.pumpAndSettle();
        expect(ctrl.state.posterCacheMaxDays, 7);

        await tester.tap(find.text('1GB'));
        await tester.pumpAndSettle();
        expect(ctrl.state.posterCacheMaxMb, 1024);

        await tester.pump(const Duration(seconds: 3));
      },
    );
  });

  group('PosterDiskCache & Douban snapshot fallback', () {
    test('PosterDiskCache writes, hits disk cache with 0 network calls, and prunes by age & LRU cap', () async {
      final tmp = await Directory.systemTemp.createTemp('kimbox_poster_cache_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      var now = DateTime(2026, 12, 3, 12, 0);
      final cache = PosterDiskCache(directory: tmp, now: () => now);
      final sampleBytes = Uint8List.fromList(List<int>.generate(64, (i) => i));

      var netCalls = 0;
      final first = await loadPosterBytesWithCache(
        attempts: [
          const MapEntry('https://img1.doubanio.com/p1.webp', {}),
          const MapEntry('https://img1.doubanio.com/p1.jpg', {}),
        ],
        diskCache: cache,
        networkFetch: (url, _) async {
          netCalls++;
          if (url.endsWith('.webp')) throw const HttpException('404');
          return sampleBytes;
        },
      );
      expect(first, sampleBytes);
      expect(netCalls, 2);

      // 第二次即使 .webp 不存在，也能在磁盘缓存首轮命中已保存的 .jpg，0 网络请求
      final second = await loadPosterBytesWithCache(
        attempts: [
          const MapEntry('https://img1.doubanio.com/p1.webp', {}),
          const MapEntry('https://img1.doubanio.com/p1.jpg', {}),
        ],
        diskCache: cache,
        networkFetch: (_, _) async {
          netCalls++;
          return sampleBytes;
        },
      );
      expect(second, sampleBytes);
      expect(netCalls, 2);

      // 验证按保留天数淘汰 + 按容量上限最久未访问（LRU）淘汰
      await cache.write('https://cdn.example.com/old.jpg', Uint8List(40));
      await cache.write('https://cdn.example.com/mid.jpg', Uint8List(40));
      await cache.write('https://cdn.example.com/new.jpg', Uint8List(40));

      final files = tmp.listSync().whereType<File>().toList();
      expect(files.length, 4); // p1.jpg + old + mid + new

      // 构造时间顺序：40 天前的文件先被按天数清理，其余按大小上限淘汰最旧文件
      final sortedByPath = [...files]..sort((a, b) => a.path.compareTo(b.path));
      await sortedByPath[0].setLastModified(now.subtract(const Duration(days: 40)));
      await sortedByPath[1].setLastModified(now.subtract(const Duration(days: 5)));
      await sortedByPath[2].setLastModified(now.subtract(const Duration(days: 2)));
      await sortedByPath[3].setLastModified(now);

      final res = await cache.prune(
        maxAgeDays: 30,
        maxBytesOverride: 90,
      );
      expect(res.removedFiles, greaterThanOrEqualTo(2));
      expect(res.remainingBytes, lessThanOrEqualTo(90));
      expect(await sortedByPath[0].exists(), false);
      expect(await sortedByPath[3].exists(), true);
    });

    test('poster concurrency caps Douban at 6 while leaving non-Douban unrestricted', () async {
      final tmp = await Directory.systemTemp.createTemp('kimbox_poster_conc_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      final cache = PosterDiskCache(directory: tmp);
      final sampleBytes = Uint8List.fromList(List<int>.generate(32, (i) => i));

      // 1) 豆瓣图床并发验证：10 个并发请求峰值应严格保持为 6
      var dbActive = 0;
      var dbPeak = 0;
      final dbGates = <Completer<void>>[];
      final dbFutures = <Future<Uint8List>>[
        for (var i = 0; i < 10; i++)
          loadPosterBytesWithCache(
            attempts: [MapEntry('https://img1.doubanio.com/c_$i.webp', const {})],
            diskCache: cache,
            networkFetch: (_, _) async {
              dbActive++;
              if (dbActive > dbPeak) dbPeak = dbActive;
              final gate = Completer<void>();
              dbGates.add(gate);
              await gate.future;
              dbActive--;
              return sampleBytes;
            },
          ),
      ];
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(dbPeak, 6);
      expect(dbGates.length, 6);
      for (var i = 0; i < 6; i++) {
        dbGates[i].complete();
      }
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(dbGates.length, 10);
      for (var i = 6; i < 10; i++) {
        dbGates[i].complete();
      }
      await Future.wait(dbFutures);
      expect(dbPeak, 6);

      // 2) 非豆瓣站源并发验证：12 个并发请求全部同时进入，不受限流门限制
      var siteActive = 0;
      var sitePeak = 0;
      final siteGates = <Completer<void>>[];
      final siteFutures = <Future<Uint8List>>[
        for (var i = 0; i < 12; i++)
          loadPosterBytesWithCache(
            attempts: [MapEntry('https://cdn.example.com/s_$i.jpg', const {})],
            diskCache: cache,
            networkFetch: (_, _) async {
              siteActive++;
              if (siteActive > sitePeak) sitePeak = siteActive;
              final gate = Completer<void>();
              siteGates.add(gate);
              await gate.future;
              siteActive--;
              return sampleBytes;
            },
          ),
      ];
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(sitePeak, 12);
      expect(siteGates.length, 12);
      for (final gate in siteGates) {
        gate.complete();
      }
      await Future.wait(siteFutures);
    });

    test('DoubanRepository fetches live per launch, persists snapshot, and falls back on rate limit', () async {
      final tmp = await Directory.systemTemp.createTemp('kimbox_douban_snap_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      var now = DateTime(2026, 12, 3, 12, 0);
      var calls = 0;
      String makePayload(String title) => jsonEncode({
            'total': 1,
            'subject_collection_items': [
              {
                'id': '10',
                'title': title,
                'cover': {'url': 'https://img1.doubanio.com/v1.jpg'},
                'rating': {'value': 8.8},
              },
            ],
          });

      // 第一次启动：拉取 V1 并写入磁盘快照
      final launch1 = DoubanRepository(
        snapshotDir: tmp,
        now: () => now,
        httpGet: (_) async {
          calls++;
          return makePayload('第一版片单');
        },
      );
      final p1 = await launch1.fetchPage('movie_latest', start: 0, count: 24);
      expect(p1.fromFallbackCache, false);
      expect(p1.items.single.title, '第一版片单');
      expect(calls, 1);

      // 第二次打开软件（新实例，内存为空）：默认无固定 TTL，会实时拉取 V2
      final launch2 = DoubanRepository(
        snapshotDir: tmp,
        now: () => now,
        httpGet: (_) async {
          calls++;
          return makePayload('最新实时片单');
        },
      );
      final p2 = await launch2.fetchPage('movie_latest', start: 0, count: 24);
      expect(p2.fromFallbackCache, false);
      expect(p2.items.single.title, '最新实时片单');
      expect(calls, 2);

      // 第三次打开软件但遭遇 403 限流：自动降级读取 V2 本地快照并进入冷却期
      var blockedCalls = 0;
      final launch3 = DoubanRepository(
        snapshotDir: tmp,
        now: () => now,
        rateLimitCooldown: const Duration(minutes: 10),
        httpGet: (_) async {
          blockedCalls++;
          throw const DoubanRateLimitException(403);
        },
      );
      final fallback1 =
          await launch3.fetchPage('movie_latest', start: 0, count: 24);
      expect(fallback1.fromFallbackCache, true);
      expect(fallback1.items.single.title, '最新实时片单');
      expect(blockedCalls, 1);

      // 清除内存后在冷却期内再次访问：不顶着风控发请求，直接走快照
      launch3.clearCache();
      // clearCache 会清空冷却标记；模拟同一冷却窗口内请求另一页或未清缓存：
      final launch4 = DoubanRepository(
        snapshotDir: tmp,
        now: () => now,
        rateLimitCooldown: const Duration(minutes: 10),
        httpGet: (_) async {
          blockedCalls++;
          throw const DoubanRateLimitException(429);
        },
      );
      await launch4.fetchPage('movie_latest', start: 0, count: 24);
      expect(blockedCalls, 2);
      // 强制刷新会清除冷却并尝试直连（若仍限流仍回落快照）
      final forced = await launch4.fetchPage(
        'movie_latest',
        start: 0,
        count: 24,
        forceRefresh: true,
      );
      expect(forced.fromFallbackCache, true);
      expect(blockedCalls, 3);
    });
  });

  group('Home site stability across player source switches', () {
    test('playingSiteKey tracks currentDetail site without changing home activeSiteKey', () {
      final base = AppState(
        startedAt: DateTime(2026, 12, 4),
        sites: const [
          SiteInfo(key: 'baofeng', name: 'TV-暴风', type: 1, api: 'https://a.com/vod'),
          SiteInfo(key: 'liangzi', name: 'TV-量子', type: 1, api: 'https://b.com/vod'),
        ],
        activeSiteKey: 'baofeng',
        defaultSiteKey: 'baofeng',
      );
      expect(base.playingSiteKey, 'baofeng');

      final switched = base.copyWith(
        playerOpen: true,
        currentDetail: VideoDetail(
          vodId: 'v2',
          vodName: '测试电影',
          siteKey: 'liangzi',
          playSources: const [],
        ),
      );
      expect(switched.activeSiteKey, 'baofeng');
      expect(switched.defaultSiteKey, 'baofeng');
      expect(switched.playingSiteKey, 'liangzi');
    });

    test('playFromPreloadedDetail and closePlayer preserve activeSiteKey and defaultSiteKey', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const nativeChannel = MethodChannel('kimbox/native_mpv');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async => true);
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(nativeChannel, null);
      });

      final tmp = await Directory.systemTemp.createTemp('kimbox_site_keep_');
      addTearDown(() async {
        TvboxDb.close();
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      TvboxDb.open(p.join(tmp.path, 'tvbox.db'));

      final ctrl = _PlaybackSiteIsolationController();
      await ctrl.playFromPreloadedDetail(
        VideoDetail(
          vodId: 'v_lz',
          vodName: '测试电影',
          siteKey: 'liangzi',
          playSources: const [
            PlaySource(
              sourceName: 'lzm3u8',
              episodes: [Episode(title: 'HD', url: 'https://example.com/v.m3u8')],
            ),
          ],
        ),
        sourceIdx: 0,
        epIdx: 0,
      );

      expect(ctrl.state.playerOpen, true);
      expect(ctrl.state.playingSiteKey, 'liangzi');
      expect(ctrl.state.activeSiteKey, 'baofeng');
      expect(ctrl.state.defaultSiteKey, 'baofeng');

      await ctrl.closePlayer();
      expect(ctrl.state.playerOpen, false);
      expect(ctrl.state.activeSiteKey, 'baofeng');
      expect(ctrl.state.defaultSiteKey, 'baofeng');
      expect(ctrl.loadHomeCalls, 0);
      ctrl.dispose();
    });

    testWidgets(
        'VodDetailCard in playbackMode highlights detail site chip instead of mutating home activeSiteKey',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final spy = _UpdateSpyController();
      final detail = VideoDetail(
        vodId: 'v_lz',
        vodName: '测试剧集',
        siteKey: 'liangzi',
        playSources: const [
          PlaySource(
            sourceName: 'lzm3u8',
            episodes: [Episode(title: '第01集', url: 'https://example.com/1.m3u8')],
          ),
        ],
      );
      spy.state = spy.state.copyWith(
        sites: const [
          SiteInfo(key: 'baofeng', name: 'TV-暴风', type: 1, api: 'https://a.com/vod'),
          SiteInfo(key: 'liangzi', name: 'TV-量子', type: 1, api: 'https://b.com/vod'),
        ],
        activeSiteKey: 'baofeng',
        defaultSiteKey: 'baofeng',
        playerOpen: true,
        currentDetail: detail,
        sameSources: const [
          SameSourceResult(
            siteKey: 'baofeng',
            siteName: 'TV-暴风',
            vodId: 'v_bf',
            vodName: '测试剧集',
            pic: '',
            lines: ['bfm3u8'],
            episodes: 1,
            ms: 210,
          ),
          SameSourceResult(
            siteKey: 'liangzi',
            siteName: 'TV-量子',
            vodId: 'v_lz',
            vodName: '测试剧集',
            pic: '',
            lines: ['lzm3u8'],
            episodes: 1,
            ms: 350,
          ),
        ],
      );

      final container = ProviderContainer(
        overrides: [appControllerProvider.overrideWith((_) => spy)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: VodDetailCard(
                item: VideoItem(vodId: 'v_lz', vodName: '测试剧集', siteKey: 'liangzi'),
                preloadedDetail: detail,
                playbackMode: true,
                embeddedInWindow: true,
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      AnimatedContainer chipContainer(String label) => tester.widget<AnimatedContainer>(
            find
                .ancestor(
                  of: find.text(label),
                  matching: find.byType(AnimatedContainer),
                )
                .first,
          );

      final bfDeco = chipContainer('TV-暴风').decoration! as BoxDecoration;
      final lzDeco = chipContainer('TV-量子').decoration! as BoxDecoration;
      expect(lzDeco.color, KimTheme.accent);
      expect(bfDeco.color, KimTheme.cardBg);
      expect(spy.state.activeSiteKey, 'baofeng');
      expect(spy.state.defaultSiteKey, 'baofeng');
    });
  });

  group('Auto playback health monitor and failover', () {
    test('evaluateStartupHealth detects frame, error, audio-only, and timeouts', () {
      expect(
        AppController.evaluateStartupHealth(
          elapsed: const Duration(seconds: 2),
          sawVideoFrame: false,
          paused: false,
          snap: const MpvStateSnapshot(width: 1920, height: 1080),
        ).status,
        PlaybackHealthStatus.healthy,
      );

      expect(
        AppController.evaluateStartupHealth(
          elapsed: const Duration(milliseconds: 200),
          sawVideoFrame: false,
          paused: false,
          snap: const MpvStateSnapshot(endReason: 4),
        ).status,
        PlaybackHealthStatus.failed,
      );

      expect(
        AppController.evaluateStartupHealth(
          elapsed: const Duration(seconds: 12),
          sawVideoFrame: false,
          paused: true,
          snap: const MpvStateSnapshot(paused: true),
        ).status,
        PlaybackHealthStatus.monitoring,
      );

      expect(
        AppController.evaluateStartupHealth(
          elapsed: const Duration(seconds: 5),
          sawVideoFrame: false,
          paused: false,
          snap: const MpvStateSnapshot(paused: false, position: 5.5, width: 0),
        ).status,
        PlaybackHealthStatus.failed,
      );

      expect(
        AppController.evaluateStartupHealth(
          elapsed: const Duration(seconds: 10),
          sawVideoFrame: false,
          paused: false,
          snap: const MpvStateSnapshot(paused: false, cacheSpeed: 80000),
        ).status,
        PlaybackHealthStatus.monitoring,
      );

      expect(
        AppController.evaluateStartupHealth(
          elapsed: const Duration(seconds: 10),
          sawVideoFrame: false,
          paused: false,
          snap: const MpvStateSnapshot(paused: false, cacheSpeed: 0),
        ).status,
        PlaybackHealthStatus.failed,
      );

      expect(
        AppController.evaluateStartupHealth(
          elapsed: const Duration(seconds: 14),
          sawVideoFrame: false,
          paused: false,
          snap: const MpvStateSnapshot(paused: false, cacheSpeed: 80000),
        ).status,
        PlaybackHealthStatus.failed,
      );
    });

    test('pickNextLineIndex and pickNextSameSource prioritize clean m3u8 and low latency', () {
      final detail = VideoDetail(
        vodId: 'v1',
        vodName: '多人点事儿',
        siteKey: 'guazi',
        playSources: const [
          PlaySource(
            sourceName: '免费分享！切勿上当！',
            episodes: [Episode(title: '提示', url: 'https://bad.com/notice')],
          ),
          PlaySource(
            sourceName: '线路A',
            episodes: [Episode(title: '第01集', url: 'https://a.com/play.html')],
          ),
          PlaySource(
            sourceName: '线路M3U8',
            episodes: [Episode(title: '第01集', url: 'https://a.com/1.m3u8')],
          ),
        ],
      );
      expect(AppController.resolveInitialSourceIndex(detail), 2);
      expect(AppController.pickNextLineIndex(detail, 2, const {2}), 1);
      expect(AppController.pickNextLineIndex(detail, 1, const {2, 1}), 0);
      expect(AppController.pickNextLineIndex(detail, 0, const {2, 1, 0}), isNull);

      const candidates = [
        SameSourceResult(
          siteKey: 'guazi',
          siteName: '瓜子',
          vodId: 'g1',
          vodName: '多人点事儿',
          pic: '',
          lines: ['m3u8'],
          episodes: 40,
          ms: 100,
        ),
        SameSourceResult(
          siteKey: 'short_fast',
          siteName: '短源',
          vodId: 's1',
          vodName: '多人点事儿',
          pic: '',
          lines: ['lzm3u8'],
          episodes: 5,
          ms: 200,
        ),
        SameSourceResult(
          siteKey: 'liangzi',
          siteName: 'TV-量子',
          vodId: 'lz1',
          vodName: '多人点事儿',
          pic: '',
          lines: ['lzm3u8'],
          episodes: 40,
          ms: 520,
        ),
      ];
      final picked = AppController.pickNextSameSource(
        candidates,
        failedSiteKeys: const {'guazi'},
        currentSiteKey: 'guazi',
        targetEpIdx: 10,
      );
      expect(picked?.siteKey, 'liangzi');
    });

    test('auto failover switches lines then same-source site while preserving home site', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final openResults = <String, Object>{
        'https://bad.com/1.m3u8': false,
        'https://bad.com/2.m3u8': false,
        'https://good.com/lz.m3u8': true,
      };
      final openedUrls = <String>[];
      const nativeChannel = MethodChannel('kimbox/native_mpv');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
        if (call.method == 'open') {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          final url = args['url']?.toString() ?? '';
          openedUrls.add(url);
          return openResults[url] ?? true;
        }
        if (call.method == 'pollState') {
          return <String, dynamic>{
            'running': true,
            'hasPosition': true,
            'position': 2.0,
            'duration': 1200.0,
            'paused': false,
            'width': 1920,
            'height': 1080,
          };
        }
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(nativeChannel, null);
      });

      final tmp = await Directory.systemTemp.createTemp('kimbox_failover_');
      addTearDown(() async {
        TvboxDb.close();
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      TvboxDb.open(p.join(tmp.path, 'tvbox.db'));

      final ctrl = _AutoFailoverTestController(
        detailsBySite: {
          'guazi': VideoDetail(
            vodId: 'g1',
            vodName: '多人点事儿',
            siteKey: 'guazi',
            playSources: const [
              PlaySource(
                sourceName: '瓜子主线',
                episodes: [Episode(title: '01', url: 'https://bad.com/1.m3u8')],
              ),
              PlaySource(
                sourceName: '瓜子备线',
                episodes: [Episode(title: '01', url: 'https://bad.com/2.m3u8')],
              ),
            ],
          ),
          'liangzi': VideoDetail(
            vodId: 'lz1',
            vodName: '多人点事儿',
            siteKey: 'liangzi',
            playSources: const [
              PlaySource(
                sourceName: 'lzm3u8',
                episodes: [Episode(title: '01', url: 'https://good.com/lz.m3u8')],
              ),
            ],
          ),
        },
        sameSources: const [
          SameSourceResult(
            siteKey: 'liangzi',
            siteName: 'TV-量子',
            vodId: 'lz1',
            vodName: '多人点事儿',
            pic: '',
            lines: ['lzm3u8'],
            episodes: 40,
            ms: 520,
          ),
        ],
      );

      await ctrl.openDetail('g1', siteKey: 'guazi', vodName: '多人点事儿');
      for (var i = 0;
          i < 40 && (ctrl.state.playingSiteKey != 'liangzi' || openedUrls.length < 3);
          i++) {
        await Future.delayed(const Duration(milliseconds: 25));
      }

      expect(openedUrls, [
        'https://bad.com/1.m3u8',
        'https://bad.com/2.m3u8',
        'https://good.com/lz.m3u8',
      ]);
      expect(ctrl.state.playingSiteKey, 'liangzi');
      expect(ctrl.state.activeSiteKey, 'baofeng');
      expect(ctrl.state.defaultSiteKey, 'baofeng');

      // When autoSwitchSourceEnabled is false, failures stay on current line without hopping.
      ctrl.toggleAutoSwitchSource(false);
      await ctrl.playEpisode('https://bad.com/1.m3u8');
      await Future.delayed(const Duration(milliseconds: 30));
      expect(ctrl.state.playingSiteKey, 'liangzi');
      expect(openedUrls.length, 4);

      await ctrl.closePlayer();
      ctrl.dispose();
    });

    testWidgets('PlayerSettingsCard S shortcut toggles auto-switch and closes on S',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final spy = _UpdateSpyController();
      spy.state = spy.state.copyWith(playerOpen: true);
      final container = ProviderContainer(
        overrides: [appControllerProvider.overrideWith((_) => spy)],
      );
      addTearDown(container.dispose);

      var closed = 0;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: PlayerSettingsCard(
                embeddedInWindow: true,
                onClose: () => ++closed,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('播放设置与功能'), findsOneWidget);
      expect(find.text('自动连播下一集'), findsOneWidget);
      expect(find.text('拦截插播广告'), findsOneWidget);
      expect(find.textContaining('E 选集 · S 功能'), findsOneWidget);
      final toggleFinder = find.text('异常自动换源');
      expect(toggleFinder, findsOneWidget);
      expect(spy.state.autoSwitchSourceEnabled, true);

      await tester.ensureVisible(toggleFinder);
      await tester.tap(toggleFinder);
      await tester.pump();
      expect(spy.state.autoSwitchSourceEnabled, false);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.pump();
      expect(closed, 1);
      expect(spy.state.playerOpen, true);
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('Fast global search', () {
    test(
      'CmsEngine.search fastBatch skips redundant ac=list on empty/error and caches list preference',
      () async {
        final prevHttpOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevHttpOverrides);
        CmsEngine.clearSearchHints();
        final counts = <String, int>{};
        final listActions = <String>[];
        final server =
            await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        unawaited(() async {
          await for (final req in server) {
            final path = req.uri.path;
            final ac = req.uri.queryParameters['ac'] ?? '';
            counts[path] = (counts[path] ?? 0) + 1;
            if (path == '/empty') {
              req.response.headers.contentType = ContentType.json;
              req.response.write(jsonEncode({'code': 1, 'list': []}));
            } else if (path == '/broken') {
              req.response.statusCode = 500;
              req.response.write('err');
            } else if (path == '/listonly') {
              listActions.add(ac);
              req.response.headers.contentType = ContentType.json;
              if (ac == 'videolist') {
                req.response.write(jsonEncode({'code': 0, 'msg': 'use list'}));
              } else {
                req.response.write(jsonEncode({
                  'code': 1,
                  'list': [
                    {'vod_id': '101', 'vod_name': '尚公主'}
                  ],
                }));
              }
            }
            await req.response.close();
          }
        }());

        final base = 'http://127.0.0.1:${server.port}';
        final emptySite =
            SiteInfo(key: 'e1', name: '空站', type: 1, api: '$base/empty');
        final brokenSite =
            SiteInfo(key: 'b1', name: '坏站', type: 1, api: '$base/broken');
        final listOnlySite =
            SiteInfo(key: 'l1', name: '列表站', type: 1, api: '$base/listonly');

        expect(await CmsEngine.search(emptySite, '尚公主', 1, true), isEmpty);
        expect(counts['/empty'], 1);

        expect(await CmsEngine.search(brokenSite, '尚公主', 1, true), isEmpty);
        expect(counts['/broken'], 1);

        final res1 = await CmsEngine.search(listOnlySite, '尚公主', 1, true);
        expect(res1.map((e) => e.vodName).toList(), ['尚公主']);
        expect(listActions, ['videolist', 'list']);

        final res2 = await CmsEngine.search(listOnlySite, '尚公主', 1, true);
        expect(res2.map((e) => e.vodName).toList(), ['尚公主']);
        expect(listActions, ['videolist', 'list', 'list']);
      },
    );

    test(
      'streaming global search emits fast hits before slow sites finish and caches results',
      () async {
        final tmp = Directory.systemTemp.createTempSync('kimbox_fast_search_');
        addTearDown(() {
          TvboxDb.close();
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        });
        TvboxDb.open(p.join(tmp.path, 'test.db'));

        final fastDone = Completer<List<VideoItem>>();
        final slowDone = Completer<List<VideoItem>>();
        final callCounts = <String, int>{};

        final ctrl = _FastSearchTestController(
          sites: const [
            SiteInfo(key: 'fast', name: '快站', type: 1, api: 'https://f.com'),
            SiteInfo(key: 'slow', name: '慢站', type: 1, api: 'https://s.com'),
          ],
          onSearchSite: (site, wd) {
            callCounts[site.key] = (callCounts[site.key] ?? 0) + 1;
            if (site.key == 'fast') {
              return fastDone.isCompleted
                  ? Future.value([
                      VideoItem(vodId: 'f1', vodName: '尚公主'),
                      VideoItem(vodId: 'f2', vodName: '尚公主番外'),
                    ])
                  : fastDone.future;
            }
            return slowDone.isCompleted
                ? Future.value([
                    VideoItem(vodId: 's1', vodName: '尚公主'),
                  ])
                : slowDone.future;
          },
        );
        addTearDown(ctrl.dispose);

        final searchFuture = ctrl.doSearch('尚公主');
        await Future<void>.delayed(Duration.zero);

        expect(ctrl.state.listMode, ListMode.search);
        expect(ctrl.state.listLoading, true);
        expect(ctrl.state.videos, isEmpty);

        // 快站返回后立即首屏展示，不必等待慢站
        fastDone.complete([
          VideoItem(vodId: 'f2', vodName: '尚公主番外'),
          VideoItem(vodId: 'f1', vodName: '尚公主'),
        ]);
        await Future<void>.delayed(Duration.zero);

        expect(ctrl.state.listLoading, true);
        expect(ctrl.state.videos.length, 2);
        // 精确片名优先于子串匹配
        expect(ctrl.state.videos.first.vodName, '尚公主');
        expect(ctrl.state.footerText, contains('已扫 1/2 站'));

        // 慢站返回合并 sources 后结束扫描
        slowDone.complete([
          VideoItem(vodId: 's1', vodName: '尚公主'),
        ]);
        await searchFuture;

        expect(ctrl.state.listLoading, false);
        expect(ctrl.state.videos.first.sources, 2);
        expect(ctrl.state.footerText, contains('2 个站点，2 个有结果'));
        expect(callCounts['fast'], 1);
        expect(callCounts['slow'], 1);

        // 同词二次搜索零请求秒出（命中缓存）
        await ctrl.doSearch('尚公主');
        expect(callCounts['fast'], 1);
        expect(callCounts['slow'], 1);
        expect(ctrl.state.footerText, endsWith('（缓存）'));

        // 强制刷新绕过缓存重新发起搜索
        await ctrl.refreshSearch('尚公主');
        expect(callCounts['fast'], 2);
        expect(callCounts['slow'], 2);
      },
    );

    test(
      'speed prioritization puts healthy fast sites first and ignores stale canceled search',
      () async {
        final tmp = Directory.systemTemp.createTempSync('kimbox_search_prio_');
        addTearDown(() {
          TvboxDb.close();
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        });
        TvboxDb.open(p.join(tmp.path, 'test.db'));

        final dispatched = <String>[];
        final staleGate = Completer<List<VideoItem>>();
        var seq = 0;

        final ctrl = _FastSearchTestController(
          sites: const [
            SiteInfo(key: 'bad', name: '坏站', type: 1, api: 'https://bad.com'),
            SiteInfo(key: 'mid', name: '未测站', type: 1, api: 'https://mid.com'),
            SiteInfo(key: 'fast', name: '极速站', type: 1, api: 'https://fast.com'),
          ],
          sitePings: const {
            'bad': SitePing(ms: 4000, ok: false),
            'fast': SitePing(ms: 60, ok: true),
          },
          onSearchSite: (site, wd) {
            if (wd == '旧词') {
              dispatched.add(site.key);
              if (site.key == 'fast') {
                return staleGate.future;
              }
              return Future.value([VideoItem(vodId: 'old', vodName: '旧词结果')]);
            }
            seq++;
            return Future.value([
              VideoItem(vodId: 'n$seq', vodName: '新词结果_${site.key}'),
            ]);
          },
        );
        addTearDown(ctrl.dispose);

        final first = ctrl.doSearch('旧词');
        await Future<void>.delayed(Duration.zero);
        expect(dispatched, ['fast', 'mid', 'bad']);

        // 快速切换到新关键词，随后旧搜索释放也不应覆盖新结果
        await ctrl.doSearch('新词');
        staleGate.complete([VideoItem(vodId: 'late', vodName: '迟到旧结果')]);
        await first;

        expect(
          ctrl.state.videos.every((v) => v.vodName.startsWith('新词结果')),
          true,
        );
      },
    );

    testWidgets(
      'HomeView shows thin progress bar during streaming search and hides when finished',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final ctrl = _FastSearchTestController(
          sites: const [
            SiteInfo(key: 's1', name: 'TV-暴风', type: 1, api: 'https://a.com'),
          ],
          onSearchSite: (_, _) async => const [],
        );
        ctrl.state = ctrl.state.copyWith(
          listMode: ListMode.search,
          listLoading: true,
          videos: [
            VideoItem(
              vodId: 'v1',
              vodName: '尚公主',
              siteKey: 's1',
              siteName: 'TV-暴风',
              sources: 3,
            ),
          ],
          footerText: '正在全站搜索 · 已扫 5/28 站，3 个有结果 · 已发现 1 部...',
        );
        final container = ProviderContainer(
          overrides: [appControllerProvider.overrideWith((_) => ctrl)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: HomeView()),
          ),
        );
        await tester.pump();

        expect(find.text('尚公主'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);

        ctrl.state = ctrl.state.copyWith(
          listLoading: false,
          footerText: '全站搜索 · 28 个站点，12 个有结果 · 去重后 1 部',
        );
        await tester.pump();

        expect(find.byType(LinearProgressIndicator), findsNothing);
      },
    );
  });

  group('Same-source exact matching', () {
    test(
      'rejects partial substring mismatches like 重出江湖 for 千王之王重出江湖粤语',
      () {
        const target = '千王之王重出江湖粤语';
        expect(
          AppController.matchSameSourceCandidate(
            [
              VideoItem(vodId: 'w1', vodName: '重出江湖'),
              VideoItem(vodId: 'w2', vodName: '千王之王'),
              VideoItem(vodId: 'w3', vodName: '重出江湖粤语'),
              VideoItem(vodId: 'w4', vodName: '千王之王重出江湖国语'),
              VideoItem(vodId: 'w5', vodName: '千王之王重出江湖'),
            ],
            target,
          ),
          isNull,
        );
      },
    );

    test(
      'matches exact normalized titles, edition variants, and prefers exact hit over variant',
      () {
        const target = '千王之王重出江湖粤语';

        final bracketed = AppController.matchSameSourceCandidate(
          [
            VideoItem(vodId: '1', vodName: '重出江湖'),
            VideoItem(vodId: '2', vodName: '千王之王重出江湖(粤语)'),
          ],
          target,
        );
        expect(bracketed?.vodId, '2');

        final editionVariant = AppController.matchSameSourceCandidate(
          [
            VideoItem(vodId: '1', vodName: '重出江湖'),
            VideoItem(vodId: '3', vodName: '千王之王重出江湖 粤语版 4K'),
          ],
          target,
        );
        expect(editionVariant?.vodId, '3');

        final exactPreferred = AppController.matchSameSourceCandidate(
          [
            VideoItem(vodId: '3', vodName: '千王之王重出江湖 粤语版'),
            VideoItem(vodId: '4', vodName: '千王之王重出江湖粤语'),
          ],
          target,
        );
        expect(exactPreferred?.vodId, '4');

        // 未标语种的原名剧集支持匹配同主片名 4K/年份版本，但不混淆异名或其它续集
        expect(
          AppController.matchSameSourceCandidate(
            [
              VideoItem(vodId: '10', vodName: '沙丘2'),
              VideoItem(vodId: '11', vodName: '沙丘(2021) 4K'),
            ],
            '沙丘',
          )?.vodId,
          '11',
        );
      },
    );

    test(
      'loadAllSources excludes sites that only return unrelated substring titles',
      () async {
        final prevHttpOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevHttpOverrides);
        CmsEngine.clearSearchHints();

        final tmp = Directory.systemTemp.createTempSync('kimbox_same_src_');
        addTearDown(() {
          TvboxDb.close();
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        });
        TvboxDb.open(p.join(tmp.path, 'test.db'));

        final server =
            await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        unawaited(() async {
          await for (final req in server) {
            final path = req.uri.path;
            final ac = req.uri.queryParameters['ac'] ?? '';
            req.response.headers.contentType = ContentType.json;
            if (path == '/wencai' && ac == 'videolist') {
              req.response.write(jsonEncode({
                'code': 1,
                'list': [
                  {'vod_id': 'wc1', 'vod_name': '重出江湖'},
                ],
              }));
            } else if (path == '/liangzi' && ac == 'videolist') {
              final ids = req.uri.queryParameters['ids'];
              if (ids == null) {
                req.response.write(jsonEncode({
                  'code': 1,
                  'list': [
                    {'vod_id': 'lz0', 'vod_name': '重出江湖'},
                    {'vod_id': 'lz1', 'vod_name': '千王之王重出江湖(粤语版)'},
                  ],
                }));
              } else {
                req.response.write(jsonEncode({
                  'code': 1,
                  'list': [
                    {
                      'vod_id': 'lz1',
                      'vod_name': '千王之王重出江湖(粤语版)',
                      'vod_play_from': 'lzm3u8',
                      'vod_play_url': '第01集\$local://noop.m3u8',
                    },
                  ],
                }));
              }
            } else {
              req.response.statusCode = 404;
            }
            await req.response.close();
          }
        }());

        final base = 'http://127.0.0.1:${server.port}';
        final ctrl = _FastSearchTestController(
          sites: [
            SiteInfo(key: 'wencai', name: 'TV-文采', type: 1, api: '$base/wencai'),
            SiteInfo(key: 'liangzi', name: 'TV-量子', type: 1, api: '$base/liangzi'),
          ],
          onSearchSite: (_, _) async => const [],
        );
        addTearDown(ctrl.dispose);

        ctrl.state = ctrl.state.copyWith(
          currentDetail: VideoDetail(
            vodId: 'cur',
            vodName: '千王之王重出江湖粤语',
            playSources: const [],
            siteKey: 'baofeng',
          ),
        );

        await ctrl.loadAllSources('千王之王重出江湖粤语', 'baofeng');
        expect(ctrl.state.sameSourcesLoading, false);
        expect(ctrl.state.sameSources.map((s) => s.siteKey).toList(), ['liangzi']);
        expect(ctrl.state.sameSources.single.vodName, '千王之王重出江湖(粤语版)');
      },
    );

    test(
      'loadAllSources seeds primed sources immediately and streams fast hits without waiting for slow sites or detail fetches',
      () async {
        final prevHttpOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevHttpOverrides);
        CmsEngine.clearSearchHints();

        final tmp = Directory.systemTemp.createTempSync('kimbox_stream_same_');
        addTearDown(() {
          TvboxDb.close();
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        });
        TvboxDb.open(p.join(tmp.path, 'test.db'));

        final slowSearchStarted = Completer<void>();
        final releaseSlowSearch = Completer<void>();
        var detailRequests = 0;

        final server =
            await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() {
          if (!releaseSlowSearch.isCompleted) releaseSlowSearch.complete();
          server.close(force: true);
        });

        unawaited(() async {
          await for (final req in server) {
            final path = req.uri.path;
            final hasIds = req.uri.queryParameters.containsKey('ids');
            if (hasIds) {
              detailRequests++;
            }
            if (path == '/fast') {
              req.response.headers.contentType = ContentType.json;
              req.response.write(jsonEncode({
                'code': 1,
                'list': [
                  {'vod_id': 'f1', 'vod_name': '老江湖'},
                ],
              }));
              await req.response.close();
            } else if (path == '/slow') {
              unawaited(() async {
                if (!slowSearchStarted.isCompleted) {
                  slowSearchStarted.complete();
                }
                await releaseSlowSearch.future;
                req.response.headers.contentType = ContentType.json;
                req.response.write(jsonEncode({
                  'code': 1,
                  'list': [
                    {'vod_id': 's1', 'vod_name': '老江湖'},
                  ],
                }));
                await req.response.close();
              }());
            } else {
              req.response.statusCode = 404;
              await req.response.close();
            }
          }
        }());

        final base = 'http://127.0.0.1:${server.port}';
        final ctrl = _FastSearchTestController(
          sites: [
            const SiteInfo(
                key: 'primed', name: '已缓存站', type: 1, api: 'http://127.0.0.1:1'),
            SiteInfo(key: 'fast', name: '极速站', type: 1, api: '$base/fast'),
            SiteInfo(key: 'slow', name: '慢速站', type: 1, api: '$base/slow'),
          ],
          onSearchSite: (_, _) async => const [],
        );
        addTearDown(ctrl.dispose);

        ctrl.primeKnownSameSources('老江湖', const [
          AggregatedSiteSource(
            siteKey: 'primed',
            siteName: '已缓存站',
            vodId: 'p1',
            vodName: '老江湖',
            searchMs: 45,
          ),
        ]);

        final future = ctrl.loadAllSources('老江湖', 'primed');
        await slowSearchStarted.future;
        // 立刻可见已缓存站点，无需等待慢站
        expect(ctrl.state.sameSourcesLoading, true);
        expect(
          ctrl.state.sameSources.any((s) => s.siteKey == 'primed'),
          true,
        );

        // 等待快站响应（慢站仍被阻塞），fast 应流式回填至 sameSources
        for (var i = 0;
            i < 30 && !ctrl.state.sameSources.any((s) => s.siteKey == 'fast');
            i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        expect(
          ctrl.state.sameSources.map((s) => s.siteKey).toSet(),
          containsAll(['primed', 'fast']),
        );
        expect(ctrl.state.sameSourcesLoading, true);

        releaseSlowSearch.complete();
        await future;
        expect(ctrl.state.sameSourcesLoading, false);
        expect(
          ctrl.state.sameSources.map((s) => s.siteKey).toSet(),
          {'primed', 'fast', 'slow'},
        );
        // 轻量同源发现阶段不得提前拉取重型详情
        expect(detailRequests, 0);
      },
    );
  });

  group('VodDetailDialog route wrapping', () {
    testWidgets(
      'wraps many play sources across rows so all routes remain visible and switchable',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const routeNames = [
          '自建蓝光',
          '自建4K-2',
          '自建4K',
          'NN蓝光',
          'VIP4K',
          '神话蓝光',
          'NS蓝光',
          '量子线路',
          '暴风4K',
          '非凡蓝光',
          '无尽4K',
          '闪电蓝光',
        ];
        final detail = VideoDetail(
          vodId: '200',
          vodName: '两京十五日',
          vodRemarks: '更新至第04集',
          playSources: [
            for (var i = 0; i < routeNames.length; i++)
              PlaySource(
                sourceName: routeNames[i],
                episodes: [
                  Episode(title: '线路${i}_01', url: 'https://a/$i.m3u8'),
                ],
              ),
          ],
        );

        final container = ProviderContainer(
          overrides: [
            appControllerProvider.overrideWith(
              (_) => _DetailPlaySpyController(const []),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: ElevatedButton(
                    onPressed: () => showVodDetailModal(
                      ctx,
                      item: VideoItem(vodId: '200', vodName: '两京十五日'),
                      preloadedDetail: detail,
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();

        final dialogRect = tester.getRect(find.byType(Dialog));
        final rowTops = <double>{};
        for (final name in routeNames) {
          final finder = find.text(name);
          expect(finder, findsOneWidget);
          final rect = tester.getRect(finder);
          expect(rect.left, greaterThanOrEqualTo(dialogRect.left));
          expect(rect.right, lessThanOrEqualTo(dialogRect.right));
          rowTops.add(rect.top);
        }
        // Should wrap onto at least 2 rows within the 920px modal right pane.
        expect(rowTops.length, greaterThanOrEqualTo(2));

        await tester.tap(find.text('闪电蓝光'));
        await tester.pumpAndSettle();
        expect(find.text('线路11_01'), findsOneWidget);
      },
    );

    testWidgets(
      'caps height and scrolls vertically when play sources exceed 3 rows',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final detail = VideoDetail(
          vodId: '201',
          vodName: '测试多线路剧集',
          playSources: [
            for (var i = 1; i <= 32; i++)
              PlaySource(
                sourceName: '超清线路${i.toString().padLeft(2, '0')}',
                episodes: [
                  Episode(title: '第$i集', url: 'https://a/$i.m3u8'),
                ],
              ),
          ],
        );

        final container = ProviderContainer(
          overrides: [
            appControllerProvider.overrideWith(
              (_) => _DetailPlaySpyController(const []),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: ElevatedButton(
                    onPressed: () => showVodDetailModal(
                      ctx,
                      item: VideoItem(vodId: '201', vodName: '测试多线路剧集'),
                      preloadedDetail: detail,
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();

        final gridRect = tester.getRect(find.byType(GridView));
        expect(gridRect.height, greaterThan(250));
        expect(find.text('第1集'), findsOneWidget);

        await tester.ensureVisible(find.text('超清线路32'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('超清线路32'));
        await tester.pumpAndSettle();
        expect(find.text('第32集'), findsOneWidget);
      },
    );
  });

  group('Multi-site aggregation & detail switching', () {
    test(
      'doSearch preserves all deduplicated matched sites in VideoItem.matchedSources',
      () async {
        final tmp = Directory.systemTemp.createTempSync('kimbox_agg_sites_');
        addTearDown(() {
          TvboxDb.close();
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        });
        TvboxDb.open(p.join(tmp.path, 'test.db'));

        final ctrl = _FastSearchTestController(
          sites: const [
            SiteInfo(key: 's1', name: 'TV-鲸鱼', type: 1, api: 'https://s1.com'),
            SiteInfo(key: 's2', name: 'TV-量子', type: 1, api: 'https://s2.com'),
            SiteInfo(key: 's3', name: '橘子|秒播', type: 1, api: 'https://s3.com'),
            SiteInfo(key: 's4', name: '瓜子|秒播', type: 1, api: 'https://s4.com'),
          ],
          sitePings: const {
            's1': SitePing(ms: 280, ok: true),
            's2': SitePing(ms: 110, ok: true),
            's3': SitePing(ms: 190, ok: true),
            's4': SitePing(ms: 420, ok: true),
          },
          onSearchSite: (site, wd) async {
            if (site.key == 's1') {
              return [
                VideoItem(vodId: 'id1a', vodName: '谷雨', vodRemarks: '第30集完结'),
                VideoItem(vodId: 'id1b', vodName: '谷雨', vodRemarks: '重复项'),
              ];
            }
            return [
              VideoItem(
                vodId: 'id_${site.key}',
                vodName: '谷雨',
                vodRemarks: '更新至30集',
              ),
            ];
          },
        );
        addTearDown(ctrl.dispose);

        await ctrl.doSearch('谷雨');
        expect(ctrl.state.videos.length, 1);
        final card = ctrl.state.videos.single;
        expect(card.sources, 4);
        expect(card.matchedSources.length, 4);
        expect(
          card.matchedSources.map((e) => e.siteKey).toSet(),
          {'s1', 's2', 's3', 's4'},
        );
      },
    );

    testWidgets(
      'VodDetailDialog shows all 29 matched sites, caches fetched details, isolates failures, and plays chosen site',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final matched = <AggregatedSiteSource>[
          for (var i = 1; i <= 29; i++)
            AggregatedSiteSource(
              siteKey: 'site$i',
              siteName: '站点${i.toString().padLeft(2, '0')}',
              vodId: 'vod$i',
              vodName: '谷雨',
              vodRemarks: '第30集完结',
              searchMs: 100 + i * 20,
            ),
        ];

        final fetchCounts = <String, int>{};
        final detailsBySite = <String, VideoDetail>{
          for (var i = 1; i <= 29; i++)
            if (i != 5)
              'site$i': VideoDetail(
                vodId: 'vod$i',
                vodName: '谷雨',
                vodRemarks: '站点$i-全30集',
                siteKey: 'site$i',
                playSources: [
                  PlaySource(
                    sourceName: 'S${i}_蓝光',
                    episodes: [
                      Episode(title: 'S${i}_E1', url: 'https://$i/1.m3u8'),
                      Episode(title: 'S${i}_E2', url: 'https://$i/2.m3u8'),
                    ],
                  ),
                ],
              ),
        };

        final plays = <({String vodId, String siteKey, int sourceIdx, int epIdx})>[];
        final ctrl = _MultiSitePreviewController(
          sites: [
            for (var i = 1; i <= 29; i++)
              SiteInfo(
                key: 'site$i',
                name: '站点${i.toString().padLeft(2, '0')}',
                type: 1,
                api: 'https://s$i.com',
              ),
          ],
          onFetchDetail: (id, siteKey) async {
            fetchCounts[siteKey] = (fetchCounts[siteKey] ?? 0) + 1;
            final d = detailsBySite[siteKey];
            if (d == null) return (detail: null, error: '该源暂无响应');
            return (detail: d, error: null);
          },
          onPlay: (detail, sourceIdx, epIdx) {
            plays.add((
              vodId: detail.vodId,
              siteKey: detail.siteKey,
              sourceIdx: sourceIdx,
              epIdx: epIdx,
            ));
          },
        );

        final container = ProviderContainer(
          overrides: [appControllerProvider.overrideWith((_) => ctrl)],
        );
        addTearDown(container.dispose);

        final cardItem = VideoItem(
          vodId: 'vod1',
          vodName: '谷雨',
          siteKey: 'site1',
          siteName: '站点01',
          sources: 29,
          matchedSources: matched,
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: ElevatedButton(
                    onPressed: () => showVodDetailModal(ctx, item: cardItem),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();

        expect(find.text('片源站点'), findsOneWidget);
        expect(find.text('共 29 个'), findsOneWidget);
        expect(find.text('S1_蓝光'), findsOneWidget);
        expect(find.text('S1_E1'), findsOneWidget);
        expect(find.text('站点29'), findsOneWidget);

        // Switch to 站点08 -> loads site8 detail.
        await tester.ensureVisible(find.text('站点08'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('站点08'));
        await tester.pumpAndSettle();
        expect(find.text('S8_蓝光'), findsOneWidget);
        expect(find.text('S8_E2'), findsOneWidget);
        expect(fetchCounts['site8'], 1);

        // Switch to failing 站点05 -> shows error in pane without closing dialog.
        await tester.ensureVisible(find.text('站点05'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('站点05'));
        await tester.pumpAndSettle();
        expect(find.text('该源暂无响应'), findsOneWidget);
        expect(find.text('无源'), findsOneWidget);
        expect(find.byType(Dialog), findsOneWidget);

        // Switch back to 站点08 -> hits dialog memory cache with 0 extra network calls.
        await tester.ensureVisible(find.text('站点08'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('站点08'));
        await tester.pumpAndSettle();
        expect(fetchCounts['site8'], 1);
        expect(find.text('S8_E2'), findsOneWidget);

        // Play episode 2 from 站点08.
        await tester.tap(find.text('S8_E2'));
        await tester.pumpAndSettle();
        expect(plays.length, 1);
        expect(plays.single.siteKey, 'site8');
        expect(plays.single.vodId, 'vod8');
        expect(plays.single.epIdx, 1);
      },
    );

    testWidgets(
      'VodDetailDialog discovers extra matching sites asynchronously for single-site cards',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ctrl = _MultiSitePreviewController(
          sites: const [
            SiteInfo(key: 's1', name: 'TV-鲸鱼', type: 1, api: 'https://s1.com'),
            SiteInfo(key: 's2', name: 'TV-量子', type: 1, api: 'https://s2.com'),
            SiteInfo(key: 's3', name: '瓜子|秒播', type: 1, api: 'https://s3.com'),
          ],
          onSearchSite: (site, wd) async {
            if (site.key == 's2') {
              return [VideoItem(vodId: 'v2', vodName: '谷雨')];
            }
            if (site.key == 's3') {
              return [VideoItem(vodId: 'v3', vodName: '谷雨(2026)')];
            }
            return const [];
          },
          onFetchDetail: (id, siteKey) async => (
            detail: VideoDetail(
              vodId: id,
              vodName: '谷雨',
              siteKey: siteKey,
              playSources: [
                PlaySource(
                  sourceName: '${siteKey}_line',
                  episodes: [Episode(title: '${siteKey}_ep1', url: 'https://x')],
                ),
              ],
            ),
            error: null,
          ),
        );

        final container = ProviderContainer(
          overrides: [appControllerProvider.overrideWith((_) => ctrl)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: ElevatedButton(
                    onPressed: () => showVodDetailModal(
                      ctx,
                      item: VideoItem(
                        vodId: 'v1',
                        vodName: '谷雨',
                        siteKey: 's1',
                        siteName: 'TV-鲸鱼',
                      ),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();

        expect(find.text('共 3 个'), findsOneWidget);
        expect(find.text('TV-量子'), findsOneWidget);
        expect(find.text('瓜子|秒播'), findsOneWidget);

        await tester.tap(find.text('TV-量子'));
        await tester.pumpAndSettle();
        expect(find.text('s2_line'), findsOneWidget);
        expect(find.text('s2_ep1'), findsOneWidget);
      },
    );

    testWidgets(
      'VodDetailDialog refresh button triggers true full-site network rescan excluding only active site',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var round = 1;
        final searchCounts = <String, int>{};
        final ctrl = _MultiSitePreviewController(
          sites: const [
            SiteInfo(key: 's1', name: 'TV-鲸鱼', type: 1, api: 'https://s1.com'),
            SiteInfo(key: 's2', name: 'TV-量子', type: 1, api: 'https://s2.com'),
            SiteInfo(key: 's3', name: '瓜子|秒播', type: 1, api: 'https://s3.com'),
          ],
          onSearchSite: (site, wd) async {
            searchCounts[site.key] = (searchCounts[site.key] ?? 0) + 1;
            if (round == 1) {
              if (site.key == 's2') {
                return [VideoItem(vodId: 'v2', vodName: '谷雨')];
              }
              return const [];
            }
            if (site.key == 's3') {
              return [VideoItem(vodId: 'v3', vodName: '谷雨(2026)')];
            }
            return const [];
          },
          onFetchDetail: (id, siteKey) async => (
            detail: VideoDetail(
              vodId: id,
              vodName: '谷雨',
              siteKey: siteKey,
              playSources: [
                PlaySource(
                  sourceName: '${siteKey}_line',
                  episodes: [Episode(title: '${siteKey}_ep1', url: 'https://x')],
                ),
              ],
            ),
            error: null,
          ),
        );

        final container = ProviderContainer(
          overrides: [appControllerProvider.overrideWith((_) => ctrl)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: ElevatedButton(
                    onPressed: () => showVodDetailModal(
                      ctx,
                      item: VideoItem(
                        vodId: 'v1',
                        vodName: '谷雨',
                        siteKey: 's1',
                        siteName: 'TV-鲸鱼',
                      ),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();

        expect(find.text('共 2 个'), findsOneWidget);
        expect(find.text('TV-鲸鱼'), findsOneWidget);
        expect(find.text('TV-量子'), findsOneWidget);
        expect(find.text('瓜子|秒播'), findsNothing);
        expect(searchCounts['s2'], 1);
        expect(searchCounts['s3'], 1);

        // 切到第 2 轮网络状态并点击刷新：应保留当前站点 s1，其余已列站 s2 与未命中站 s3 均真重扫
        round = 2;
        await tester.tap(find.byTooltip('重新检索全站可用源'));
        await tester.pumpAndSettle();

        expect(searchCounts['s1'], isNull);
        expect(searchCounts['s2'], 2);
        expect(searchCounts['s3'], 2);
        expect(find.text('共 2 个'), findsOneWidget);
        expect(find.text('TV-鲸鱼'), findsOneWidget);
        expect(find.text('瓜子|秒播'), findsOneWidget);
        expect(find.text('TV-量子'), findsNothing);
      },
    );

    testWidgets(
      'VodDetailDialog expands proportionally on 1080p desktop viewport with 5 episode columns',
      (tester) async {
        tester.view.physicalSize = const Size(1920, 1080);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final detail = VideoDetail(
          vodId: '1080p_v1',
          vodName: '谷雨',
          siteKey: 's1',
          playSources: [
            PlaySource(
              sourceName: 'xlm3u8',
              episodes: [
                for (var i = 1; i <= 30; i++)
                  Episode(
                    title: '第${i.toString().padLeft(2, '0')}集',
                    url: 'https://x/$i.m3u8',
                  ),
              ],
            ),
          ],
        );

        final container = ProviderContainer(
          overrides: [
            appControllerProvider.overrideWith(
              (_) => _DetailPlaySpyController(const []),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: ElevatedButton(
                    onPressed: () => showVodDetailModal(
                      ctx,
                      item: VideoItem(vodId: '1080p_v1', vodName: '谷雨'),
                      preloadedDetail: detail,
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();

        final dialogRect = tester.getRect(find.byType(Dialog));
        expect(dialogRect.width, greaterThanOrEqualTo(1500));
        expect(dialogRect.height, greaterThanOrEqualTo(900));

        // 第01集..第05集 should sit on the first row (5 columns on wide viewport).
        final ep1 = tester.getRect(find.text('第01集'));
        final ep5 = tester.getRect(find.text('第05集'));
        final ep6 = tester.getRect(find.text('第06集'));
        expect(ep1.top, closeTo(ep5.top, 1.0));
        expect(ep6.top, greaterThan(ep1.top + 10));
        expect(find.text('第30集'), findsOneWidget);
      },
    );
  });

  group('Poster year extraction & badge', () {
    test('normalizeVodYear, CmsEngine and DoubanRepository extract valid 4-digit year', () {
      expect(normalizeVodYear('2026'), '2026');
      expect(normalizeVodYear('2025-11-04'), '2025');
      expect(normalizeVodYear('0'), '');
      expect(normalizeVodYear('未知'), '');

      final cmsValid = CmsEngine.formatVideoItem({
        'vod_id': 'c1',
        'vod_name': '测试电影',
        'vod_year': '2026',
      });
      expect(cmsValid.vodYear, '2026');

      final cmsInvalid = CmsEngine.formatVideoItem({
        'vod_id': 'c2',
        'vod_name': '无年份电影',
        'vod_year': '0',
      });
      expect(cmsInvalid.vodYear, '');

      final doubanDirect = DoubanRepository.parseItem({
        'id': 'd1',
        'title': '豆瓣直出年份',
        'cover': {'url': 'https://img.example.com/a.jpg'},
        'year': '2024',
      });
      expect(doubanDirect?.toVodItem().vodYear, '2024');

      final doubanSubtitle = DoubanRepository.parseItem({
        'id': 'd2',
        'title': '豆瓣副标题年份',
        'cover': {'url': 'https://img.example.com/b.jpg'},
        'card_subtitle': '2023 / 中国大陆 / 剧情',
      });
      expect(doubanSubtitle?.toVodItem().vodYear, '2023');
    });

    test('TvboxDb persists vodYear for favorite and history in temp DB', () {
      final tmp = Directory.systemTemp.createTempSync('kimbox_year_db_');
      try {
        TvboxDb.open(p.join(tmp.path, 'tvbox.db'));

        TvboxDb.saveHistory(
          siteKey: 's1',
          vodId: 'h1',
          vodName: '历史片',
          vodYear: '2026',
          position: 30,
          duration: 120,
        );
        expect(TvboxDb.getHistory('s1', 'h1')?.vodYear, '2026');

        // Empty year update preserves previously recorded year.
        TvboxDb.saveHistory(
          siteKey: 's1',
          vodId: 'h1',
          vodName: '历史片',
          vodYear: '',
          position: 60,
          duration: 120,
        );
        expect(TvboxDb.getHistory('s1', 'h1')?.vodYear, '2026');

        TvboxDb.addFavorite(
          siteKey: 's1',
          vodId: 'f1',
          vodName: '收藏片',
          vodYear: '2025',
        );
        final favs = TvboxDb.listFavorites();
        expect(favs.single.vodYear, '2025');

        TvboxDb.close();
      } finally {
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      }
    });

    testWidgets(
      'HomeView renders top-left year badge for valid years and yields to hover delete in favorites',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final spy = _UpdateSpyController();
        spy.state = spy.state.copyWith(
          updatePopupEnabled: false,
          listMode: ListMode.favorites,
          videos: [
            VideoItem(
              vodId: 'y1',
              vodName: '全县最棒的煎饼',
              vodRemarks: '更新至HD',
              vodYear: '2026',
              siteKey: 's1',
              siteName: '站1',
            ),
            VideoItem(
              vodId: 'y2',
              vodName: '魔界契约',
              vodRemarks: '更新至HD',
              vodYear: '0',
              siteKey: 's1',
              siteName: '站1',
            ),
          ],
        );
        final container = ProviderContainer(
          overrides: [appControllerProvider.overrideWith((_) => spy)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: HomeView()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('2026'), findsOneWidget);
        expect(find.text('0'), findsNothing);

        final yearText = tester.widget<Text>(find.text('2026'));
        expect(yearText.style?.fontSize, 13);
        expect(yearText.style?.color, KimTheme.text);
        final yearBox = tester.widget<Container>(
          find.ancestor(
            of: find.text('2026'),
            matching: find.byType(Container),
          ).first,
        );
        final deco = yearBox.decoration! as BoxDecoration;
        expect(deco.color, const Color(0xFF2F71E3));

        final cardRect = tester.getRect(find.text('全县最棒的煎饼'));
        final badgeRect = tester.getRect(find.text('2026'));
        expect(badgeRect.top, lessThan(cardRect.top));

        // Hover over the card in favorites mode -> delete button replaces year badge.
        final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await gesture.addPointer(location: Offset.zero);
        addTearDown(gesture.removePointer);
        await gesture.moveTo(cardRect.center);
        await tester.pumpAndSettle();

        expect(find.text('✕'), findsOneWidget);
        expect(find.text('2026'), findsNothing);
      },
    );
  });

  group('Category grid fill & fake-pagination guard', () {
    test('gridColumnCountForWidth caps desktop columns at 8 and preserves scroll threshold', () {
      expect(HomeView.gridColumnCountForWidth(1872), 8);
      expect(HomeView.gridColumnCountForWidth(2500), 8);
      expect(HomeView.gridColumnCountForWidth(1232), 6);
      expect(HomeView.gridColumnCountForWidth(160), 1);

      expect(HomeView.categoryLoadMoreExtent(800), 600);
      expect(HomeView.categoryLoadMoreExtent(1400), 700);
    });

    test('AppController deduplicates category pages and stops immediately on fake pagination', () async {
      final tmp = Directory.systemTemp.createTempSync('kimbox_cat_fake_');
      TvboxDb.open(p.join(tmp.path, 'tvbox.db'));
      addTearDown(() {
        TvboxDb.close();
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });

      final fetchedPages = <int>[];
      final fakeCtrl = AppController(
        categoryFetcher: (site, tid, page) async {
          fetchedPages.add(page);
          return CategoryResult(
            page: page,
            pagecount: 50,
            total: 1000,
            list: [
              for (var i = 1; i <= 20; i++)
                VideoItem(vodId: 'same-$i', vodName: '重复影片 $i'),
            ],
          );
        },
      );
      addTearDown(fakeCtrl.dispose);
      fakeCtrl.state = fakeCtrl.state.copyWith(
        sites: const [
          SiteInfo(key: 's1', name: '站1', type: 1, api: 'https://s1.example/vod'),
        ],
        activeSiteKey: 's1',
        listMode: ListMode.category,
      );

      await fakeCtrl.loadCategory('1');
      expect(fakeCtrl.state.videos.length, 20);
      expect(fakeCtrl.state.pagecount, 50);

      // Page 2 returns identical IDs -> zero duplicates appended and pagination stops at 1/1.
      await fakeCtrl.loadMore();
      expect(fetchedPages, [1, 2]);
      expect(fakeCtrl.state.videos.length, 20);
      expect(fakeCtrl.state.page, 1);
      expect(fakeCtrl.state.pagecount, 1);

      // Next loadMore() is a no-op once closed.
      await fakeCtrl.loadMore();
      expect(fetchedPages, [1, 2]);
    });

    test('AppController infers next page when pagecount defaults to 1 but total > shown', () async {
      final tmp = Directory.systemTemp.createTempSync('kimbox_cat_infer_');
      TvboxDb.open(p.join(tmp.path, 'tvbox.db'));
      addTearDown(() {
        TvboxDb.close();
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });

      final ctrl = AppController(
        categoryFetcher: (site, tid, page) async {
          if (page == 1) {
            return CategoryResult(
              page: 1,
              pagecount: 1,
              total: 40,
              list: [
                for (var i = 1; i <= 20; i++)
                  VideoItem(vodId: 'id-$i', vodName: '影片 $i'),
              ],
            );
          }
          return CategoryResult(
            page: 2,
            pagecount: 1,
            total: 40,
            list: [
              VideoItem(vodId: 'id-20', vodName: '影片 20'),
              for (var i = 21; i <= 40; i++)
                VideoItem(vodId: 'id-$i', vodName: '影片 $i'),
            ],
          );
        },
      );
      addTearDown(ctrl.dispose);
      ctrl.state = ctrl.state.copyWith(
        sites: const [
          SiteInfo(key: 's1', name: '站1', type: 1, api: 'https://s1.example/vod'),
        ],
        activeSiteKey: 's1',
        listMode: ListMode.category,
      );

      await ctrl.loadCategory('1');
      expect(ctrl.state.videos.length, 20);
      expect(ctrl.state.pagecount, 2);

      await ctrl.loadMore();
      expect(ctrl.state.videos.length, 40);
      expect(ctrl.state.page, 2);
      expect(ctrl.state.pagecount, 2);
    });

    testWidgets(
      'HomeView auto-loads page 2 on 1920x1080 so first category entry shows 40 posters',
      (tester) async {
        tester.view.physicalSize = const Size(1920, 1080);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final tmp = Directory.systemTemp.createTempSync('kimbox_cat_fill_');
        TvboxDb.open(p.join(tmp.path, 'tvbox.db'));
        addTearDown(() {
          TvboxDb.close();
          try {
            tmp.deleteSync(recursive: true);
          } catch (_) {}
        });

        final requestedPages = <int>[];
        final ctrl = _CategoryFillTestController(
          onFetchPage: (page) async {
            requestedPages.add(page);
            final start = (page - 1) * 20 + 1;
            return CategoryResult(
              page: page,
              pagecount: 5,
              total: 100,
              list: [
                for (var i = start; i < start + 20; i++)
                  VideoItem(vodId: 'v-$i', vodName: '动作大片 $i'),
              ],
            );
          },
        );
        final container = ProviderContainer(
          overrides: [appControllerProvider.overrideWith((_) => ctrl)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: HomeView()),
          ),
        );
        await ctrl.loadCategory('1');
        await tester.pumpAndSettle();

        expect(requestedPages, [1, 2]);
        expect(ctrl.state.videos.length, 40);
        expect(ctrl.state.page, 2);
        expect(find.text('动作大片 1'), findsOneWidget);
      },
    );
  });

  group('Playback network parity (headers, proxy, no-seg-proxy)', () {
    tearDown(() {
      PlaybackNetwork.systemProxyOverride = null;
      PlaybackNetwork.clearSystemProxyCacheForTest();
    });

    test('withBrowserHeaderFallbacks fills UA & Referer for remote URLs only',
        () {
      final remote = PlaybackNetwork.withBrowserHeaderFallbacks(
        null,
        'https://cdn.example.com:8443/live/index.m3u8',
      );
      expect(remote['User-Agent'], PlaybackNetwork.defaultPlaybackUserAgent);
      expect(remote['Referer'], 'https://cdn.example.com:8443/');

      final preserved = PlaybackNetwork.withBrowserHeaderFallbacks(
        const {'user-agent': 'CustomUA/2.0', 'referer': 'https://keep.me/'},
        'https://cdn.example.com/v.mp4',
      );
      expect(preserved['user-agent'], 'CustomUA/2.0');
      expect(preserved['referer'], 'https://keep.me/');
      expect(preserved.containsKey('User-Agent'), false);
      expect(preserved.containsKey('Referer'), false);

      final loopback = PlaybackNetwork.withBrowserHeaderFallbacks(
        const {'X-Test': '1'},
        'http://127.0.0.1:9978/proxy?url=abc',
      );
      expect(loopback, const {'X-Test': '1'});
    });

    test('hasCredentialHeaders & proxy helpers handle credentials and system proxy',
        () {
      expect(PlaybackNetwork.hasCredentialHeaders(null), false);
      expect(
        PlaybackNetwork.hasCredentialHeaders(
          const {'User-Agent': 'Chrome', 'Referer': 'https://a.example/'},
        ),
        false,
      );
      expect(
        PlaybackNetwork.hasCredentialHeaders(const {'Cookie': 'sid=1'}),
        true,
      );
      expect(
        PlaybackNetwork.hasCredentialHeaders(
            const {'authorization': 'Bearer tok'}),
        true,
      );

      expect(PlaybackNetwork.parseProxyServer('127.0.0.1:7890'), '127.0.0.1:7890');
      expect(
        PlaybackNetwork.parseProxyServer('http=127.0.0.1:7890;https=127.0.0.1:7891'),
        '127.0.0.1:7891',
      );
      expect(
        PlaybackNetwork.parseProxyServer('http://127.0.0.1:7890/'),
        '127.0.0.1:7890',
      );
      expect(PlaybackNetwork.parseProxyServer('bad proxy value'), isNull);

      expect(
        PlaybackNetwork.resolvePlaybackHttpProxy(
          playUrl: 'http://127.0.0.1:5000/api/hls/abc.m3u8',
          systemProxy: '127.0.0.1:7890',
        ),
        '',
      );
      expect(
        PlaybackNetwork.resolvePlaybackHttpProxy(
          playUrl: 'https://cdn.example.com/v.m3u8',
          systemProxy: '127.0.0.1:7890',
        ),
        'http://127.0.0.1:7890',
      );
      expect(
        PlaybackNetwork.resolvePlaybackHttpProxy(
          playUrl: 'https://cdn.example.com/v.m3u8',
          systemProxy: null,
        ),
        isNull,
      );

      expect(
        PlaybackNetwork.shouldBypassHlsLocalProxy(
          url: 'https://cdn.example.com/v.m3u8',
          systemProxy: '127.0.0.1:7890',
        ),
        true,
      );
      expect(
        PlaybackNetwork.shouldBypassHlsLocalProxy(
          url: 'http://127.0.0.1:9978/local.m3u8',
          systemProxy: '127.0.0.1:7890',
        ),
        false,
      );
    });

    test('prepareHls skips /api/seg proxying for UA/Referer-only playlists while keeping ad cutting',
        () async {
      final prevHttpOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      LocalHttpServer.resetHttpClientForTest();
      addTearDown(() {
        HttpOverrides.global = prevHttpOverrides;
        LocalHttpServer.resetHttpClientForTest();
      });
      PlaybackNetwork.systemProxyOverride = () => null;
      final segLines = List.generate(
        50,
        (i) => '#EXTINF:5.0,\nhttps://cdn.example.com/main_$i.ts',
      ).join('\n');
      final adLines = List.generate(
        3,
        (i) => '#EXTINF:5.0,\nhttps://ad.example.com/ad_$i.ts',
      ).join('\n');
      final m3u8 = '#EXTM3U\n#EXT-X-TARGETDURATION:6\n'
          '$segLines\n'
          '#EXT-X-DISCONTINUITY\n$adLines\n'
          '#EXT-X-DISCONTINUITY\n$segLines\n'
          '#EXT-X-ENDLIST\n';

      final mockCdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => mockCdn.close(force: true));
      mockCdn.listen((req) async {
        req.response.headers.contentType =
            ContentType('application', 'vnd.apple.mpegurl');
        req.response.write(m3u8);
        await req.response.close();
      });

      final sourceUrl = 'http://127.0.0.1:${mockCdn.port}/index.m3u8';
      final uaOnly = await LocalHttpServer.prepareHls(
        sourceUrl,
        headers: const {'Referer': 'https://site.example/'},
      );
      expect(uaOnly, isNotNull);
      expect(uaOnly!.cut, true);
      expect(uaOnly.cuts.length, 1);

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final req1 = await client.getUrl(Uri.parse(uaOnly.absoluteUrl));
      final resp1 = await req1.close();
      final body1 = await utf8.decodeStream(resp1);
      expect(body1.contains('https://cdn.example.com/main_0.ts'), true);
      expect(body1.contains('/api/seg?u='), false);
      expect(body1.contains('ad_0.ts'), false);

      final withCookie = await LocalHttpServer.prepareHls(
        sourceUrl,
        headers: const {'Cookie': 'sid=secret', 'Referer': 'https://site.example/'},
      );
      expect(withCookie, isNotNull);
      final req2 = await client.getUrl(Uri.parse(withCookie!.absoluteUrl));
      final resp2 = await req2.close();
      final body2 = await utf8.decodeStream(resp2);
      expect(body2.contains('/api/seg?u='), true);
    });

    test('MpvPlayerService open forwards browser fallbacks, headerOriginUrl and httpProxy',
        () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('kimbox/native_mpv');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'open') return true;
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final mpv = MpvPlayerService();
      PlaybackNetwork.systemProxyOverride = () => '127.0.0.1:7890';

      await mpv.open(
        url: 'http://127.0.0.1:5000/api/hls/tok.m3u8',
        title: 'Test',
        headerOriginUrl: 'https://cdn.example.com:8443/v/1.m3u8',
      );
      final call1 = calls.lastWhere((c) => c.method == 'open');
      final args1 = Map<Object?, Object?>.from(call1.arguments as Map);
      final hdrs1 = List<String>.from(args1['headers'] as List);
      expect(
        hdrs1.any((h) => h.startsWith('User-Agent: Mozilla/5.0')),
        true,
      );
      expect(hdrs1.contains('Referer: https://cdn.example.com:8443/'), true);
      expect(args1['httpProxy'], '');

      await mpv.open(
        url: 'https://cdn.example.com/direct.m3u8',
        title: 'Direct',
      );
      final call2 = calls.lastWhere((c) => c.method == 'open');
      final args2 = Map<Object?, Object?>.from(call2.arguments as Map);
      expect(args2['httpProxy'], 'http://127.0.0.1:7890');

      PlaybackNetwork.systemProxyOverride = () => null;
      await mpv.open(
        url: 'https://cdn.example.com/direct2.m3u8',
        title: 'DirectAfterDisable',
      );
      final call3 = calls.lastWhere((c) => c.method == 'open');
      final args3 = Map<Object?, Object?>.from(call3.arguments as Map);
      expect(args3['httpProxy'], '');
    });

    test('PlaybackNetwork.findProxyForUri routes loopback direct and remote via system proxy',
        () {
      PlaybackNetwork.systemProxyOverride = () => '127.0.0.1:7890';
      expect(
        PlaybackNetwork.findProxyForUri(Uri.parse('http://127.0.0.1:9978/a')),
        'DIRECT',
      );
      expect(
        PlaybackNetwork.findProxyForUri(Uri.parse('https://api.github.com/repos')),
        'PROXY 127.0.0.1:7890; DIRECT',
      );

      PlaybackNetwork.systemProxyOverride = () => null;
      expect(
        PlaybackNetwork.findProxyForUri(Uri.parse('https://api.github.com/repos')),
        'DIRECT',
      );
    });

    test('LocalHttpServer playlist redirect strips credentials and analyzeAdsFallback absolutizes relative URIs',
        () async {
      final prevHttpOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      LocalHttpServer.resetHttpClientForTest();
      addTearDown(() {
        HttpOverrides.global = prevHttpOverrides;
        LocalHttpServer.resetHttpClientForTest();
      });
      PlaybackNetwork.systemProxyOverride = () => null;

      final mainHead = List.generate(40, (i) => '#EXTINF:5.0,\nm_$i.ts').join('\n');
      final adMid = List.generate(3, (i) => '#EXTINF:5.0,\n../ad/a_$i.ts').join('\n');
      final mainTail = List.generate(4, (i) => '#EXTINF:5.0,\nt_$i.ts').join('\n');
      final relM3u8 = '#EXTM3U\n#EXT-X-TARGETDURATION:6\n'
          '$mainHead\n'
          '#EXT-X-DISCONTINUITY\n$adMid\n'
          '#EXT-X-DISCONTINUITY\n$mainTail\n'
          '#EXT-X-ENDLIST\n';

      String? targetCookie;
      String? targetAuth;
      String? targetRef;
      final targetServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => targetServer.close(force: true));
      targetServer.listen((req) async {
        targetCookie = req.headers.value('cookie');
        targetAuth = req.headers.value('authorization');
        targetRef = req.headers.value('referer');
        req.response.headers.contentType =
            ContentType('application', 'vnd.apple.mpegurl');
        req.response.write(relM3u8);
        await req.response.close();
      });

      final originServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => originServer.close(force: true));
      originServer.listen((req) async {
        req.response.statusCode = 302;
        req.response.headers.set(
          'location',
          'http://localhost:${targetServer.port}/drama/index.m3u8',
        );
        await req.response.close();
      });

      final res = await LocalHttpServer.prepareHls(
        'http://127.0.0.1:${originServer.port}/start.m3u8',
        headers: const {
          'Cookie': 'sid=secret',
          'Authorization': 'Bearer tok',
          'Referer': 'https://site.example/',
        },
      );
      expect(res, isNotNull);
      expect(res!.source, 'http://localhost:${targetServer.port}/drama/index.m3u8');
      expect(targetCookie, isNull);
      expect(targetAuth, isNull);
      expect(targetRef, 'https://site.example/');

      final fallback = await LocalHttpServer.analyzeAdsFallback(
        'http://localhost:${targetServer.port}/drama/index.m3u8',
      );
      expect(fallback, isNotNull);
      expect(fallback!.ranges.length, 1);
      expect(fallback.chunks[1].ad, true);
    });

    test('LocalHttpServer.resolveMediaUrl reports 403 region denial and decodes escaped URLs with HEAD->GET fallback',
        () async {
      final prevHttpOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      LocalHttpServer.resetHttpClientForTest();
      addTearDown(() {
        HttpOverrides.global = prevHttpOverrides;
        LocalHttpServer.resetHttpClientForTest();
      });
      PlaybackNetwork.systemProxyOverride = () => null;

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        if (req.uri.path == '/denied') {
          req.response.statusCode = 403;
          req.response.write('<h1>403 Forbidden</h1><p>The region has been denied.</p>');
          await req.response.close();
          return;
        }
        if (req.uri.path == '/share/1') {
          req.response.headers.contentType = ContentType.html;
          req.response.write(
            '<script>var playUrl = "http:\\/\\/127.0.0.1:${server.port}\\/v\\/stream.m3u8?a=1&amp;b=2";</script>',
          );
          await req.response.close();
          return;
        }
        if (req.uri.path == '/v/stream.m3u8') {
          if (req.method == 'HEAD') {
            req.response.statusCode = 405;
            await req.response.close();
            return;
          }
          req.response.headers.contentType =
              ContentType('application', 'vnd.apple.mpegurl');
          req.response.write('#EXTM3U\n#EXTINF:5.0,\nseg0.ts\n#EXT-X-ENDLIST\n');
          await req.response.close();
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });

      await expectLater(
        () => LocalHttpServer.resolveMediaUrl('http://127.0.0.1:${server.port}/denied'),
        throwsA(
          predicate<Object>(
            (e) => e.toString().contains('HTTP 403') && e.toString().contains('地区'),
          ),
        ),
      );

      final resolved = await LocalHttpServer.resolveMediaUrl(
        'http://127.0.0.1:${server.port}/share/1',
      );
      expect(
        resolved,
        'http://127.0.0.1:${server.port}/v/stream.m3u8?a=1&b=2',
      );
    });

    testWidgets('PlayerView texture OSD renders all 3 top-left lines without truncation',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const topLeft3Lines =
          '侦战 - HD\n👽TV-暴风采集👽 · bfzym3u8\n1920 × 800 · H/W(ANGLE) · d3d11va';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerView.buildOsdLayer(
              topLeft: topLeft3Lines,
              topRight: '14:33:00',
              bottomLeft: '0:12 / 90:00',
              bottomRight: '5.2 MB/s  缓冲 12.0s',
            ),
          ),
        ),
      );
      await tester.pump();

      final textWidget = tester.widget<Text>(find.text(topLeft3Lines));
      expect(textWidget.maxLines, greaterThanOrEqualTo(3));
      final renderParagraph =
          tester.renderObject(find.text(topLeft3Lines)) as dynamic;
      expect(renderParagraph.didExceedMaxLines, false);
    });

    test('AppController.playSelectionFromModal preserves position and sameSources across line/site switches',
        () async {
      final tmp = Directory.systemTemp.createTempSync('kimbox_modal_play_');
      TvboxDb.open(p.join(tmp.path, 'tvbox.db'));
      addTearDown(() {
        TvboxDb.close();
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });
      const nativeChannel = MethodChannel('kimbox/native_mpv');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async => true);
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(nativeChannel, null);
      });

      final ctrl = _ModalPlaySpyController();
      final detailA = VideoDetail(
        vodId: 'v_a',
        vodName: '地狱大状',
        siteKey: 'site_a',
        playSources: const [
          PlaySource(
            sourceName: 'line1',
            episodes: [
              Episode(title: '第1集', url: 'https://a.example/1.m3u8'),
              Episode(title: '第2集', url: 'https://a.example/2.m3u8'),
            ],
          ),
          PlaySource(
            sourceName: 'line2',
            episodes: [
              Episode(title: '第1集', url: 'https://a2.example/1.m3u8'),
              Episode(title: '第2集', url: 'https://a2.example/2.m3u8'),
            ],
          ),
        ],
      );
      final detailB = VideoDetail(
        vodId: 'v_b',
        vodName: '地狱大状',
        siteKey: 'site_b',
        playSources: const [
          PlaySource(
            sourceName: 'bline',
            episodes: [
              Episode(title: '第1集', url: 'https://b.example/1.m3u8'),
              Episode(title: '第2集', url: 'https://b.example/2.m3u8'),
            ],
          ),
        ],
      );
      ctrl.state = ctrl.state.copyWith(
        playerOpen: true,
        currentDetail: detailA,
        currentSourceIdx: 0,
        currentEpIdx: 0,
        mpv: const MpvStateSnapshot(position: 325.0),
        sameSources: const [
          SameSourceResult(
            siteKey: 'site_a',
            siteName: '站A',
            vodId: 'v_a',
            vodName: '地狱大状',
            pic: '',
            lines: ['line1', 'line2'],
            episodes: 2,
            ms: 120,
          ),
          SameSourceResult(
            siteKey: 'site_b',
            siteName: '站B',
            vodId: 'v_b',
            vodName: '地狱大状',
            pic: '',
            lines: ['bline'],
            episodes: 2,
            ms: 210,
          ),
        ],
      );

      // 1. 同站同线同集 -> 不重播
      await ctrl.playSelectionFromModal(detailA, sourceIdx: 0, epIdx: 0);
      expect(ctrl.playCalls, isEmpty);

      // 2. 同站切线路同一集 -> 继承当前进度 325s，不清空 sameSources
      await ctrl.playSelectionFromModal(detailA, sourceIdx: 1, epIdx: 0);
      expect(ctrl.playCalls.length, 1);
      expect(ctrl.playCalls.last.url, 'https://a2.example/1.m3u8');
      expect(ctrl.playCalls.last.resumeAt, 325.0);
      expect(ctrl.state.sameSources.length, 2);

      // 3. 跨站切同集 -> 继承当前进度 325s 且保留 sameSources
      await ctrl.playSelectionFromModal(detailB, sourceIdx: 0, epIdx: 0);
      expect(ctrl.playCalls.length, 2);
      expect(ctrl.playCalls.last.url, 'https://b.example/1.m3u8');
      expect(ctrl.playCalls.last.resumeAt, 325.0);
      expect(ctrl.state.sameSources.length, 2);

      // 4. 同站切另一集 -> 使用目标历史或从 0 开始
      await ctrl.playSelectionFromModal(
        detailA,
        sourceIdx: 0,
        epIdx: 1,
        historyResumeAt: 90.0,
      );
      expect(ctrl.playCalls.length, 3);
      expect(ctrl.playCalls.last.url, 'https://a.example/2.m3u8');
      expect(ctrl.playCalls.last.resumeAt, 90.0);
    });

    testWidgets('VodDetailDialog in playbackMode auto-scrolls long episode list to active episode',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const nativeChannel = MethodChannel('kimbox/native_mpv');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async => true);
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(nativeChannel, null);
      });

      final spy = _UpdateSpyController();
      final longDetail = VideoDetail(
        vodId: 'v_long',
        vodName: '逆天至尊',
        siteKey: 's1',
        playSources: [
          PlaySource(
            sourceName: 'bfzym3u8',
            episodes: List.generate(
              250,
              (i) => Episode(
                title: '第${i + 1}集',
                url: 'https://example.com/${i + 1}.m3u8',
              ),
            ),
          ),
        ],
      );
      spy.state = spy.state.copyWith(
        playerOpen: true,
        currentEpIdx: 132,
        currentSourceIdx: 0,
        mpv: const MpvStateSnapshot(position: 70),
        currentDetail: longDetail,
      );
      final container = ProviderContainer(
        overrides: [appControllerProvider.overrideWith((_) => spy)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: VodDetailCard(
                item: VideoItem(
                  vodId: 'v_long',
                  vodName: '逆天至尊',
                  siteKey: 's1',
                ),
                preloadedDetail: longDetail,
                playbackMode: true,
                embeddedInWindow: true,
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('第133集'), findsOneWidget);
      expect(find.text('第1集'), findsNothing);
    });

    testWidgets(
        'PlayerView syncs native control bar layouts without shrinking fullscreen video and opens native overlay modals without stopping video viewport',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final nativeCalls = <({String method, Object? args})>[];
      final bridgeCalls = <({String method, Object? args})>[];
      const nativeChannel = MethodChannel('kimbox/native_mpv');
      const bridgeChannel = MethodChannel('kimbox/overlay_bridge');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
        nativeCalls.add((method: call.method, args: call.arguments));
        return true;
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(bridgeChannel, (call) async {
        bridgeCalls.add((method: call.method, args: call.arguments));
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(nativeChannel, null);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(bridgeChannel, null);
      });

      final spy = _UpdateSpyController();
      spy.mpvService.debugSetPlaybackStarted(true);
      final sampleDetail = VideoDetail(
        vodId: 'v1',
        vodName: '示例影片',
        siteKey: 's1',
        playSources: const [
          PlaySource(
            sourceName: 'lzm3u8',
            episodes: [Episode(title: 'HD中字', url: 'https://example.com/1.m3u8')],
          ),
        ],
      );
      spy.state = spy.state.copyWith(
        playerOpen: true,
        isFullscreen: false,
        currentDetail: sampleDetail,
        mpv: const MpvStateSnapshot(position: 12, duration: 120, speed: 1.0),
      );
      final container = ProviderContainer(
        overrides: [appControllerProvider.overrideWith((_) => spy)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: PlayerView())),
        ),
      );
      await tester.pump();

      // 非全屏态：顶部 32px 自定义顶栏 + 底部 54px 控制条，视频高度为 720 - 32 - 54 = 634
      final vpWindowed = nativeCalls
          .where((c) => c.method == 'setViewport')
          .last
          .args! as Map;
      expect(vpWindowed['visible'], isTrue);
      expect(vpWindowed['y'], 32);
      expect(vpWindowed['h'], 634);

      final barWindowed = nativeCalls
          .where((c) => c.method == 'setControlsLayout')
          .last
          .args! as Map;
      expect(barWindowed['visible'], isTrue);
      expect(barWindowed['fullscreenFloating'], isFalse);
      expect(barWindowed['y'], 666);
      expect(barWindowed['h'], 54);

      // 全屏态：视频占满 720px，控制条悬浮于底部（不再压缩视频）
      nativeCalls.clear();
      spy.state = spy.state.copyWith(isFullscreen: true);
      await tester.pump();

      final vpFs = nativeCalls
          .where((c) => c.method == 'setViewport')
          .last
          .args! as Map;
      expect(vpFs['h'], 720);
      final barFs = nativeCalls
          .where((c) => c.method == 'setControlsLayout')
          .last
          .args! as Map;
      expect(barFs['visible'], isTrue);
      expect(barFs['fullscreenFloating'], isTrue);

      // 按 S 打开功能弹窗，触发 kimbox/overlay_bridge openModal('settings')，视频保持 visible
      nativeCalls.clear();
      bridgeCalls.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.pump();
      final openCall =
          bridgeCalls.where((c) => c.method == 'openModal').toList();
      expect(openCall.length, 1);
      expect((openCall.first.args! as Map)['kind'], 'settings');
      expect(
        nativeCalls.any(
          (c) =>
              c.method == 'setViewport' &&
              (c.args as Map)['visible'] == false,
        ),
        isFalse,
      );

      // 弹窗打开期间，播放进度连续变化而宿主尺寸未变时，不应重复发送 updateHostBounds
      bridgeCalls.clear();
      for (final pos in [13.0, 14.0, 15.0]) {
        spy.state = spy.state.copyWith(
          mpv: MpvStateSnapshot(position: pos, duration: 120, speed: 1.0),
        );
        await tester.pump();
      }
      final tickBoundsCalls =
          bridgeCalls.where((c) => c.method == 'updateHostBounds').toList();
      expect(tickBoundsCalls.length, lessThanOrEqualTo(1));

      // 宿主尺寸真正变化时，应同步一次新的 updateHostBounds
      bridgeCalls.clear();
      tester.view.physicalSize = const Size(1440, 810);
      await tester.pump(const Duration(milliseconds: 150));
      expect(
        bridgeCalls.where((c) => c.method == 'updateHostBounds').length,
        1,
      );

      // 模拟原生层关闭弹窗，释放 PlayerView 焦点
      final codec = const StandardMethodCodec();
      final closedMsg =
          codec.encodeMethodCall(const MethodCall('onModalClosed'));
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage('kimbox/overlay_bridge', closedMsg, (_) {});
      await tester.pump();
    });

    test('OverlayBridgeCodec roundtrips AppState cleanly for overlay engine', () {
      final original = AppState(
        startedAt: DateTime(2026),
        version: '3.18.61',
        playerOpen: true,
        toastText: '缓冲已设为 600 秒（重新打开该集生效）',
        toastSeq: 7,
        activeSiteKey: 's1',
        currentSourceIdx: 1,
        currentEpIdx: 2,
        mpv: const MpvStateSnapshot(position: 145.5),
        autoNextEnabled: false,
        autoSwitchSourceEnabled: true,
        adFilterEnabled: true,
        adMode: 'skip',
        cacheSecs: 480,
        hwdecMode: 'hw',
        currentAudioId: 'a2',
        selectedExternalPlayerId: 'potplayer',
        sites: const [
          SiteInfo(key: 's1', name: 'TV-量子', type: 3, api: 'csp_Lz'),
        ],
        sitePings: const {
          's1': SitePing(ms: 210, ok: true, dex: false, unsupported: false),
        },
        sameSources: const [
          SameSourceResult(
            siteKey: 's1',
            siteName: 'TV-量子',
            vodId: 'v1',
            vodName: '测试片',
            pic: 'https://img.example/1.jpg',
            lines: ['lzm3u8'],
            episodes: 24,
            ms: 180,
          ),
        ],
        tracks: const [
          MpvTrackItem(
            type: 'audio',
            id: 'a2',
            title: '国语',
            lang: 'chi',
            codec: 'aac',
            external: false,
          ),
        ],
        externalPlayers: const [
          ExternalPlayerInfo(
            id: 'potplayer',
            name: 'PotPlayer',
            friendly: 'PotPlayer',
            hasUi: true,
            exe: 'C:/PotPlayer.exe',
          ),
        ],
        jvmStatus: const JvmStatusSnapshot(
          installed: true,
          enabled: true,
          running: true,
          port: 9276,
          java: '21',
          coldStartMs: 650,
          uptimeMs: 12000,
          lastError: '',
          spiderSites: 12,
          preloadTotal: 10,
          preloadDone: 10,
        ),
        currentDetail: VideoDetail(
          vodId: 'v1',
          vodName: '测试片',
          siteKey: 's1',
          favorited: true,
          playSources: const [
            PlaySource(
              sourceName: 'liangzi',
              episodes: [Episode(title: '第1集', url: 'https://example.com/1')],
            ),
            PlaySource(
              sourceName: 'lzm3u8',
              episodes: [
                Episode(title: '第1集', url: 'https://example.com/2/1'),
                Episode(title: '第2集', url: 'https://example.com/2/2'),
                Episode(title: '第3集', url: 'https://example.com/2/3'),
              ],
            ),
          ],
        ),
      );

      final encoded = OverlayBridgeCodec.encodeState(original);
      final decoded = OverlayBridgeCodec.decodeState(encoded);
      expect(decoded.version, '3.18.61');
      expect(decoded.playerOpen, isTrue);
      expect(decoded.toastText, '缓冲已设为 600 秒（重新打开该集生效）');
      expect(decoded.toastSeq, 7);
      final clearedEncoded = OverlayBridgeCodec.encodeState(
        decoded.copyWith(clearToast: true),
      );
      final clearedDecoded = OverlayBridgeCodec.decodeState(
        clearedEncoded,
        fallback: decoded,
      );
      expect(clearedDecoded.toastText, isNull);
      expect(decoded.activeSiteKey, 's1');
      expect(decoded.currentSourceIdx, 1);
      expect(decoded.currentEpIdx, 2);
      expect(decoded.mpv.position, 145.5);
      expect(decoded.autoNextEnabled, isFalse);
      expect(decoded.adMode, 'skip');
      expect(decoded.cacheSecs, 480);
      expect(decoded.hwdecMode, 'hw');
      expect(decoded.tracks.length, 1);
      expect(decoded.externalPlayers.first.name, 'PotPlayer');
      expect(decoded.jvmStatus.port, 9276);
      expect(decoded.currentDetail?.favorited, isTrue);
      expect(decoded.currentDetail?.playSources.length, 2);
      expect(decoded.currentDetail?.playSources[1].episodes.length, 3);
    });

    testWidgets(
        'PlayerSettingsCard renders cleanly without legacy texture options and dispatches actions through ModalActions',
        (tester) async {
      tester.view.physicalSize = const Size(760, 560);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final spy = _UpdateSpyController();
      spy.state = spy.state.copyWith(
        autoNextEnabled: true,
        adMode: 'cut',
        hwdecMode: 'auto',
      );
      final container = ProviderContainer(
        overrides: [appControllerProvider.overrideWith((_) => spy)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: PlayerSettingsCard(
                embeddedInWindow: true,
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('播放设置与功能'), findsOneWidget);
      expect(find.text('原生直出（低开销）'), findsNothing);
      expect(find.text('纹理兼容（高开销）'), findsNothing);
      expect(find.text('渲染'), findsNothing);

      final cacheDropdown =
          tester.widget<KimDropdown<int>>(find.byType(KimDropdown<int>));
      expect(
        cacheDropdown.items.map((e) => e.value).toList(),
        [120, 240, 360, 480, 600],
      );
      expect(find.text('2 分钟（120 秒，默认）'), findsOneWidget);
      expect(AppState.normalizeCacheSecs(null), 120);
      for (final legacy in const [15, 30, 60, 180, 300]) {
        expect(AppState.normalizeCacheSecs(legacy), 120);
      }
      for (final preset in const [120, 240, 360, 480, 600]) {
        expect(AppState.normalizeCacheSecs(preset), preset);
      }
    });
  });

  group('Stability & control-bar sync audit fixes', () {
    test(
        'MpvPlayerService.stop and open clear controls cache so windowed and fullscreen layouts re-sync',
        () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const nativeChannel = MethodChannel('kimbox/native_mpv');
      var layoutCalls = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
        if (call.method == 'setControlsLayout') layoutCalls++;
        if (call.method == 'open') return true;
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(nativeChannel, null);
      });

      final mpv = MpvPlayerService();
      const barRect = Rect.fromLTWH(0, 666, 1280, 54);
      await mpv.open(url: 'https://cdn.example/1.mp4', title: 'S1');
      await mpv.setControlsLayout(
        physicalRect: barRect,
        dpr: 1.0,
        visible: true,
        fullscreenFloating: false,
      );
      expect(layoutCalls, 1);

      // Same layout signature is normally deduplicated while playing.
      await mpv.setControlsLayout(
        physicalRect: barRect,
        dpr: 1.0,
        visible: true,
        fullscreenFloating: false,
      );
      expect(layoutCalls, 1);

      // Source switch stops and re-opens; windowed controls layout must re-sync.
      await mpv.stop();
      await mpv.open(url: 'https://cdn.example/2.mp4', title: 'S2');
      await mpv.setControlsLayout(
        physicalRect: barRect,
        dpr: 1.0,
        visible: true,
        fullscreenFloating: false,
      );
      expect(layoutCalls, 2);

      // Fullscreen floating mode must also re-sync after stop/open with identical geometry.
      await mpv.setControlsLayout(
        physicalRect: barRect,
        dpr: 1.0,
        visible: true,
        fullscreenFloating: true,
      );
      expect(layoutCalls, 3);
      await mpv.stop();
      await mpv.open(url: 'https://cdn.example/3.mp4', title: 'S3');
      await mpv.setControlsLayout(
        physicalRect: barRect,
        dpr: 1.0,
        visible: true,
        fullscreenFloating: true,
      );
      expect(layoutCalls, 4);
    });

    test('Auto line failover preserves episode index and playback timestamp',
        () async {
      TestWidgetsFlutterBinding.ensureInitialized();

      final opened = <({String url, double start})>[];
      const nativeChannel = MethodChannel('kimbox/native_mpv');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
        if (call.method == 'open') {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          final url = args['url']?.toString() ?? '';
          final start = (args['start'] as num?)?.toDouble() ?? 0.0;
          opened.add((url: url, start: start));
          return url.contains('good.com');
        }
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(nativeChannel, null);
      });

      final tmp = await Directory.systemTemp.createTemp('kimbox_line_keep_');
      addTearDown(() async {
        TvboxDb.close();
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      TvboxDb.open(p.join(tmp.path, 'tvbox.db'));

      final ctrl = _AutoFailoverTestController(
        detailsBySite: {
          'guazi': VideoDetail(
            vodId: 'g1',
            vodName: '保留集数测试',
            siteKey: 'guazi',
            playSources: const [
              PlaySource(
                sourceName: '主线',
                episodes: [
                  Episode(title: '01', url: 'https://bad.com/ep1.m3u8'),
                  Episode(title: '02', url: 'https://bad.com/ep2.m3u8'),
                ],
              ),
              PlaySource(
                sourceName: '备线',
                episodes: [
                  Episode(title: '01', url: 'https://good.com/ep1.m3u8'),
                  Episode(title: '02', url: 'https://good.com/ep2.m3u8'),
                ],
              ),
            ],
          ),
        },
        sameSources: const [],
      );

      await ctrl.openDetail(
        'g1',
        siteKey: 'guazi',
        targetEpIdx: 1,
        targetPos: 45.0,
        vodName: '保留集数测试',
      );
      for (var i = 0; i < 40 && opened.length < 2; i++) {
        await Future.delayed(const Duration(milliseconds: 25));
      }

      expect(opened.length, 2);
      expect(opened[0].url, 'https://bad.com/ep2.m3u8');
      expect(opened[1].url, 'https://good.com/ep2.m3u8');
      expect(opened[1].start, closeTo(45.0, 0.5));
      expect(ctrl.state.currentSourceIdx, 1);
      expect(ctrl.state.currentEpIdx, 1);

      await ctrl.closePlayer();
    });

    test('loadAllSources aborts cleanly on closePlayer without poisoning cache',
        () async {
      final prevHttpOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevHttpOverrides);
      CmsEngine.clearSearchHints();

      final tmp = await Directory.systemTemp.createTemp('kimbox_stale_src_');
      addTearDown(() async {
        TvboxDb.close();
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      TvboxDb.open(p.join(tmp.path, 'tvbox.db'));

      var hitCount = 0;
      final gate = Completer<void>();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        final pth = req.uri.path;
        if (pth == '/slow' && !gate.isCompleted) {
          await gate.future;
        }
        hitCount++;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'list': [
            {
              'vod_id': 'v_$pth',
              'vod_name': '防污染片源',
              'vod_pic': '',
            }
          ]
        }));
        await req.response.close();
      });

      final ctrl = AppController();
      final base = 'http://127.0.0.1:${server.port}';
      ctrl.state = ctrl.state.copyWith(
        sites: [
          SiteInfo(key: 'cur', name: '当前站', type: 1, api: '$base/cur'),
          SiteInfo(key: 'fast', name: '快站', type: 1, api: '$base/fast'),
          SiteInfo(key: 'slow', name: '慢站', type: 1, api: '$base/slow'),
        ],
        activeSiteKey: 'cur',
        playerOpen: true,
        currentDetail: VideoDetail(
          vodId: 'c1',
          vodName: '防污染片源',
          siteKey: 'cur',
          playSources: const [
            PlaySource(
              sourceName: '线路',
              episodes: [Episode(title: '01', url: 'https://x.com/1.mp4')],
            ),
          ],
        ),
      );

      final scanFuture = ctrl.loadAllSources('防污染片源', 'cur');
      await Future.delayed(const Duration(milliseconds: 60));
      await ctrl.closePlayer();
      gate.complete();
      await scanFuture;

      expect(ctrl.state.playerOpen, isFalse);
      final hitsAfterClose = hitCount;

      // Second run must perform a clean scan instead of reading poisoned cache.
      ctrl.state = ctrl.state.copyWith(
        playerOpen: true,
        currentDetail: VideoDetail(
          vodId: 'c1',
          vodName: '防污染片源',
          siteKey: 'cur',
          playSources: const [
            PlaySource(
              sourceName: '线路',
              episodes: [Episode(title: '01', url: 'https://x.com/1.mp4')],
            ),
          ],
        ),
      );
      await ctrl.loadAllSources('防污染片源', 'cur');
      expect(hitCount, greaterThan(hitsAfterClose));
      expect(ctrl.state.sameSources.map((e) => e.siteKey).toSet(),
          containsAll(['fast', 'slow']));
      await ctrl.closePlayer();
    });

    testWidgets(
        'VodDetailCard hides stale previous site metadata while switching to an uncached site',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final secondGate = Completer<VideoDetail>();
      final ctrl = _MultiSitePreviewController(
        sites: const [
          SiteInfo(key: 's1', name: '站1', type: 1, api: 'https://s1.example/vod'),
          SiteInfo(key: 's2', name: '站2', type: 1, api: 'https://s2.example/vod'),
        ],
        onFetchDetail: (id, siteKey) async {
          if (siteKey == 's1') {
            return (
              detail: VideoDetail(
                vodId: 'id1',
                vodName: '老片名',
                siteKey: 's1',
                content: '站点一旧简介内容',
                playSources: const [
                  PlaySource(
                    sourceName: '线路1',
                    episodes: [Episode(title: '第1集', url: 'https://s1/1.mp4')],
                  ),
                ],
              ),
              error: null,
            );
          }
          final d = await secondGate.future;
          return (detail: d, error: null);
        },
      );

      final container = ProviderContainer(
        overrides: [appControllerProvider.overrideWith((_) => ctrl)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: VodDetailCard(
                item: VideoItem(
                  vodId: 'id1',
                  vodName: '老片名',
                  siteKey: 's1',
                  siteName: '站1',
                  matchedSources: const [
                    AggregatedSiteSource(
                      siteKey: 's1',
                      siteName: '站1',
                      vodId: 'id1',
                      vodName: '老片名',
                      vodPic: '',
                      searchMs: 100,
                    ),
                    AggregatedSiteSource(
                      siteKey: 's2',
                      siteName: '站2',
                      vodId: 'id2',
                      vodName: '老片名',
                      vodPic: '',
                      searchMs: 150,
                    ),
                  ],
                ),
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('站点一旧简介内容'), findsOneWidget);

      await tester.tap(find.text('站2'));
      await tester.pump();
      expect(find.text('站点一旧简介内容'), findsNothing);
      expect(find.text('正在加载简介...'), findsOneWidget);

      secondGate.complete(VideoDetail(
        vodId: 'id2',
        vodName: '老片名',
        siteKey: 's2',
        content: '站点二新简介内容',
        playSources: const [
          PlaySource(
            sourceName: '线路2',
            episodes: [Episode(title: '第1集', url: 'https://s2/1.mp4')],
          ),
        ],
      ));
      await tester.pumpAndSettle();
      expect(find.text('站点二新简介内容'), findsOneWidget);
    });

    test(
        'ConfigParser.resolveResourceSpec resolves HTTP root-relative paths and MpvPlayerService preserves transient pollState',
        () async {
      expect(
        ConfigParser.resolveResourceSpec(
          '/jar/spider.jar;md5;abc',
          'https://cdn.example.com/sub/cfg.json',
        ),
        'https://cdn.example.com/jar/spider.jar;md5;abc',
      );

      TestWidgetsFlutterBinding.ensureInitialized();
      const nativeChannel = MethodChannel('kimbox/native_mpv');
      var pollReturnNull = false;
      var menuCallCount = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
        if (call.method == 'open') return true;
        if (call.method == 'pollState') {
          if (pollReturnNull) return null;
          return <String, dynamic>{
            'hasPosition': true,
            'position': 4.0,
            'duration': 120.0,
            'paused': false,
            'volume': 80.0,
            'muted': false,
            'speed': 1.25,
          };
        }
        if (call.method == 'showMenu') {
          menuCallCount++;
          if (menuCallCount == 1) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
            return false;
          }
          return true;
        }
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(nativeChannel, null);
      });

      final mpv = MpvPlayerService();
      await mpv.open(url: 'https://cdn.example/1.mp4', title: 'T');
      final okSnap = await mpv.pollState();
      expect(okSnap.position, closeTo(4.0, 0.1));
      expect(okSnap.paused, isFalse);

      pollReturnNull = true;
      final transientSnap = await mpv.pollState();
      expect(transientSnap.running, isTrue);
      expect(transientSnap.position, closeTo(4.0, 0.1));
      expect(transientSnap.paused, isFalse);

      // Overlapping showNativeMenu: failing first call must not dismiss the active second menu.
      final f1 = mpv.showNativeMenu(
        items: const [(label: '1x', enabled: true, selected: true)],
        physicalRect: const Rect.fromLTWH(0, 0, 60, 24),
        dpr: 1.0,
      );
      final f2 = mpv.showNativeMenu(
        items: const [(label: '2x', enabled: true, selected: false)],
        physicalRect: const Rect.fromLTWH(0, 0, 60, 24),
        dpr: 1.0,
      );
      expect(await f1, isNull);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(mpv.isNativeMenuVisible, isTrue);
      await mpv.hideNativeMenu();
      expect(await f2, isNull);
    });

    testWidgets(
      'OverlayHostPage displays and clears GlobalToastOverlay above open settings modal',
      (tester) async {
        tester.view.physicalSize = const Size(700, 420);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('kimbox/overlay_bridge'),
          (call) async => true,
        );
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
            const MethodChannel('kimbox/overlay_bridge'),
            null,
          );
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              modalStateProvider
                  .overrideWith((ref) => ref.watch(overlayProxyProvider)),
              modalActionsProvider.overrideWith(
                  (ref) => ref.read(overlayProxyProvider.notifier)),
            ],
            child: MaterialApp(
              theme: KimTheme.buildTheme(),
              home: const OverlayHostPage(),
            ),
          ),
        );
        await tester.pump();

        const codec = StandardMethodCodec();
        final openMsg = codec.encodeMethodCall(
          MethodCall('openModal', {
            'kind': 'settings',
            'payloadJson': jsonEncode(<String, dynamic>{}),
          }),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage('kimbox/overlay_bridge', openMsg, (_) {});
        await tester.pumpAndSettle();

        expect(find.text('播放设置与功能'), findsOneWidget);

        final toastMsg = codec.encodeMethodCall(
          MethodCall(
            'syncState',
            jsonEncode(
              OverlayBridgeCodec.encodeState(
                AppState(
                  startedAt: DateTime(2026),
                  playerOpen: true,
                  toastText: '缓冲已设为 600 秒（重新打开该集生效）',
                  toastSeq: 1,
                ),
              ),
            ),
          ),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage('kimbox/overlay_bridge', toastMsg, (_) {});
        await tester.pumpAndSettle();

        final overlayFinder = find.byType(GlobalToastOverlay);
        expect(overlayFinder, findsOneWidget);
        expect(
          tester.widget<GlobalToastOverlay>(overlayFinder).text,
          '缓冲已设为 600 秒（重新打开该集生效）',
        );
        final opacityBefore = tester.widget<AnimatedOpacity>(
          find.descendant(
            of: overlayFinder,
            matching: find.byType(AnimatedOpacity),
          ),
        );
        expect(opacityBefore.opacity, 1.0);

        final clearMsg = codec.encodeMethodCall(
          MethodCall(
            'syncState',
            jsonEncode(
              OverlayBridgeCodec.encodeState(
                AppState(
                  startedAt: DateTime(2026),
                  playerOpen: true,
                  toastSeq: 1,
                ),
              ),
            ),
          ),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage('kimbox/overlay_bridge', clearMsg, (_) {});
        await tester.pumpAndSettle();

        expect(tester.widget<GlobalToastOverlay>(overlayFinder).text, isNull);
        final opacityAfter = tester.widget<AnimatedOpacity>(
          find.descendant(
            of: overlayFinder,
            matching: find.byType(AnimatedOpacity),
          ),
        );
        expect(opacityAfter.opacity, 0.0);
      },
    );

    testWidgets(
      'PlayerView keeps Flutter loading toast on black stage until native onVideoReady fires',
      (tester) async {
        const nativeChannel = MethodChannel('kimbox/native_mpv');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(nativeChannel, (call) async => true);
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(nativeChannel, null);
        });

        final spy = _UpdateSpyController();
        spy.state = spy.state.copyWith(
          playerOpen: true,
          toastText: '正在加载视频...',
          toastSeq: 1,
        );
        final container = ProviderContainer(
          overrides: [appControllerProvider.overrideWith((_) => spy)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: Scaffold(body: PlayerView())),
          ),
        );
        await tester.pump();

        // open() 开始后尚未收到首帧 onVideoReady：isPlaybackStarted=true，isVideoReady=false
        await spy.mpvService.open(
          url: 'https://example.com/1.m3u8',
          title: '测试影片',
        );
        await tester.pump();
        expect(spy.mpvService.isPlaybackStarted, isTrue);
        expect(spy.mpvService.isVideoReady, isFalse);
        expect(find.text('正在加载视频...'), findsOneWidget);

        // 原生首帧就绪回调触发：isVideoReady=true，切为原生 ASS toast
        const codec = StandardMethodCodec();
        final readyMsg =
            codec.encodeMethodCall(const MethodCall('onVideoReady'));
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage('kimbox/native_mpv', readyMsg, (_) {});
        await tester.pump();
        expect(spy.mpvService.isVideoReady, isTrue);
        expect(find.text('正在加载视频...'), findsNothing);

        // stop() 后同时重置 isPlaybackStarted 与 isVideoReady
        await spy.mpvService.stop();
        expect(spy.mpvService.isPlaybackStarted, isFalse);
        expect(spy.mpvService.isVideoReady, isFalse);
      },
    );
  });

  group('Batch 1 bugfix regressions', () {
    test('LocalHttpServer.validateProxyTarget blocks encoded IPv4 and private IPv6 SSRF hosts', () {
      expect(LocalHttpServer.validateProxyTarget('http://2130706433/secret').status, 403);
      expect(LocalHttpServer.validateProxyTarget('http://0x7f.1/secret').status, 403);
      expect(LocalHttpServer.validateProxyTarget('http://127.1/secret').status, 403);
      expect(LocalHttpServer.validateProxyTarget('http://0177.0.0.1/secret').status, 403);
      expect(LocalHttpServer.validateProxyTarget('http://[::1]:8080/secret').status, 403);
      expect(LocalHttpServer.validateProxyTarget('http://[::ffff:127.0.0.1]/secret').status, 403);
      expect(LocalHttpServer.validateProxyTarget('http://[fd00::1]/secret').status, 403);
      expect(LocalHttpServer.validateProxyTarget('http://[fe80::1]/secret').status, 403);
      expect(LocalHttpServer.validateProxyTarget('https://8.8.8.8/seg.ts').status, 200);
      expect(LocalHttpServer.validateProxyTarget('https://cdn.example.com/seg.ts').status, 200);
    });

    test('HlsAdFilter.analyzeAdRanges excludes mid-roll durations from skip triggers for spliced-PTS streams', () {
      String segBlock(int count, double dur, String prefix) {
        final b = StringBuffer();
        for (var i = 0; i < count; i++) {
          b.writeln('#EXTINF:${dur.toStringAsFixed(1)},');
          b.writeln('$prefix-$i.ts');
        }
        return b.toString();
      }

      final m3u8 = StringBuffer()
        ..writeln('#EXTM3U')
        ..write(segBlock(40, 5.0, 'main1/seg')) // 200s (0..200)
        ..writeln('#EXT-X-DISCONTINUITY')
        ..write(segBlock(3, 5.0, 'ad/mid')) // 15s (trigger at 200)
        ..writeln('#EXT-X-DISCONTINUITY')
        ..write(segBlock(40, 5.0, 'main2/seg')) // 200s (PTS 200..400)
        ..writeln('#EXT-X-DISCONTINUITY')
        ..write(segBlock(3, 5.0, 'ad/mid')) // 15s (trigger at 400)
        ..writeln('#EXT-X-DISCONTINUITY')
        ..write(segBlock(40, 5.0, 'main3/seg')) // 200s (PTS 400..600)
        ..writeln('#EXT-X-DISCONTINUITY')
        ..write(segBlock(3, 5.0, 'ad/tail')) // 15s (trigger at 600)
        ..writeln('#EXT-X-ENDLIST');

      final analysis = HlsAdFilter.analyzeAdRanges(m3u8.toString());
      expect(analysis.ranges.length, 3);
      expect(analysis.ranges[0].start, 200.0);
      expect(analysis.ranges[0].end, 215.0);
      expect(analysis.ranges[1].start, 400.0);
      expect(analysis.ranges[1].end, 415.0);
      expect(analysis.ranges[1].target, 415.4);
      expect(analysis.ranges[2].start, 600.0);
      expect(analysis.ranges[2].end, 615.0);
      expect(analysis.ranges[2].isTail, true);
      expect(analysis.mainDuration, 600.0);
    });

    test('LocalHttpServer start dedup, probePlaylist variant retry, and resolveMediaUrl query preservation', () async {
      final prevHttpOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      LocalHttpServer.resetHttpClientForTest();
      addTearDown(() async {
        HttpOverrides.global = prevHttpOverrides;
        LocalHttpServer.resetHttpClientForTest();
        await LocalHttpServer.stop();
      });
      PlaybackNetwork.systemProxyOverride = () => null;

      await LocalHttpServer.stop();
      await Future.wait([LocalHttpServer.start(), LocalHttpServer.start()]);
      final boundPort = LocalHttpServer.port;
      expect(boundPort, greaterThan(0));
      await LocalHttpServer.start();
      expect(LocalHttpServer.port, boundPort);

      var failVariantOnce = true;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        if (req.uri.path == '/master.m3u8') {
          req.response.headers.contentType = ContentType('application', 'vnd.apple.mpegurl');
          req.response.write('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=800000\n/variant.m3u8\n');
          await req.response.close();
          return;
        }
        if (req.uri.path == '/variant.m3u8') {
          if (failVariantOnce) {
            failVariantOnce = false;
            req.response.statusCode = 500;
            await req.response.close();
            return;
          }
          req.response.headers.contentType = ContentType('application', 'vnd.apple.mpegurl');
          req.response.write('#EXTM3U\n#EXTINF:5.0,\nseg0.ts\n#EXTINF:5.0,\nseg1.ts\n#EXT-X-ENDLIST\n');
          await req.response.close();
          return;
        }
        if (req.uri.path == '/play') {
          req.response.headers.contentType = ContentType.html;
          req.response.write('<html><body>empty</body></html>');
          await req.response.close();
          return;
        }
        if (req.uri.path == '/play/index.m3u8' && req.uri.queryParameters['token'] == 'abc') {
          req.response.headers.contentType = ContentType('application', 'vnd.apple.mpegurl');
          req.response.write('#EXTM3U\n#EXTINF:5.0,\na.ts\n');
          await req.response.close();
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });

      final masterUrl = 'http://127.0.0.1:${server.port}/master.m3u8';
      final p1 = await LocalHttpServer.probePlaylist(masterUrl);
      expect(p1.error, isNotNull);
      final p2 = await LocalHttpServer.probePlaylist(masterUrl);
      expect(p2.error, isNull);
      expect(p2.master, isTrue);
      expect(p2.segments, 2);

      final resolved = await LocalHttpServer.resolveMediaUrl(
        'http://127.0.0.1:${server.port}/play?token=abc',
      );
      expect(resolved, 'http://127.0.0.1:${server.port}/play/index.m3u8?token=abc');
    });

    test('NativeModalBridge retries failed push, AppPaths matches any bcprov-jdk18on jar, and invalidateCatCache preserves corrupt cache', () async {
      const channel = MethodChannel('kimbox/overlay_bridge');
      var pushAttempts = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'pushState') {
          pushAttempts++;
          if (pushAttempts == 1) {
            throw PlatformException(code: 'temp_fail');
          }
        }
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final ctrl = AppController();
      addTearDown(ctrl.dispose);
      final bridge = NativeModalBridge(controller: ctrl);
      addTearDown(bridge.dispose);
      final st = AppState(startedAt: DateTime(2026));
      await bridge.pushStateNow(st);
      await bridge.pushStateNow(st);
      expect(pushAttempts, 2);

      final tmp = Directory.systemTemp.createTempSync('kimbox_b1_');
      final prevCacheDir = AppPaths.cacheDir;
      addTearDown(() {
        AppPaths.cacheDir = prevCacheDir;
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });
      final jvmDir = Directory(p.join(tmp.path, 'jvm'))..createSync();
      File(p.join(jvmDir.path, 'bcprov-jdk18on-1.79.jar')).writeAsBytesSync(const [1]);
      expect(AppPaths.hasBouncyCastleJar(jvmDir.path), isTrue);

      AppPaths.cacheDir = p.join(tmp.path, 'cache');
      Directory(AppPaths.cacheDir).createSync(recursive: true);
      final catFile = File(p.join(AppPaths.cacheDir, 'cat_scan_77.json'))
        ..writeAsStringSync('{corrupt_json');
      CategoryScanner.invalidateCatCache(77, const []);
      expect(catFile.readAsStringSync(), '{corrupt_json');
    });
  });

  group('Batch 2 lightweight performance optimizations', () {
    test('UpdateStatusSnapshot and MpvTrackItem implement value equality', () {
      const a1 = UpdateAsset(name: 'setup.exe', url: 'https://x/s.exe', size: 10);
      const a2 = UpdateAsset(name: 'setup.exe', url: 'https://x/s.exe', size: 10);
      const r1 = ReleaseInfo(
        version: '3.18.70',
        tag: 'v3.18.70',
        notes: 'ok',
        htmlUrl: '',
        publishedAt: '2026-12-09',
        assets: [a1],
      );
      const r2 = ReleaseInfo(
        version: '3.18.70',
        tag: 'v3.18.70',
        notes: 'ok',
        htmlUrl: '',
        publishedAt: '2026-12-09',
        assets: [a2],
      );
      const s1 = UpdateStatusSnapshot(
        current: '3.18.70',
        mode: 'portable',
        checking: false,
        lastCheck: 1,
        hasUpdate: true,
        latest: r1,
        asset: a1,
        downloading: true,
        progress: 42,
        error: '',
      );
      const s2 = UpdateStatusSnapshot(
        current: '3.18.70',
        mode: 'portable',
        checking: false,
        lastCheck: 1,
        hasUpdate: true,
        latest: r2,
        asset: a2,
        downloading: true,
        progress: 42,
        error: '',
      );
      expect(s1, equals(s2));
      expect(s1.hashCode, equals(s2.hashCode));

      const t1 = MpvTrackItem(
        type: 'audio',
        id: '1',
        title: '国语',
        lang: 'zh',
        codec: 'aac',
        external: false,
      );
      const t2 = MpvTrackItem(
        type: 'audio',
        id: '1',
        title: '国语',
        lang: 'zh',
        codec: 'aac',
        external: false,
      );
      expect(t1, equals(t2));
      expect(t1.hashCode, equals(t2.hashCode));
    });

    test('AppController.refreshTracks skips redundant state notifications', () async {
      const nativeChannel = MethodChannel('kimbox/native_mpv');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async {
        if (call.method == 'getTracks') {
          return {
            'tracks': [
              {
                'type': 'audio',
                'id': '1',
                'title': '国语',
                'lang': 'zh',
                'codec': 'aac',
                'external': false,
              },
            ],
            'sid': 'no',
            'aid': '1',
          };
        }
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(nativeChannel, null);
      });

      final ctrl = AppController();
      addTearDown(ctrl.dispose);
      var notifications = 0;
      final sub = ctrl.addListener((_) => notifications++, fireImmediately: false);
      addTearDown(sub);

      await ctrl.refreshTracks();
      await ctrl.refreshTracks();
      expect(notifications, 1);
    });

    test('TvboxDb.favoriteRevision tracks mutations for cache invalidation', () {
      final tmp = Directory.systemTemp.createTempSync('kimbox_fav_rev_');
      addTearDown(() {
        TvboxDb.close();
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });
      TvboxDb.open(p.join(tmp.path, 'tvbox.db'));
      final r0 = TvboxDb.favoriteRevision;
      TvboxDb.addFavorite(siteKey: 's1', vodId: 'v1', vodName: '测试片');
      final r1 = TvboxDb.favoriteRevision;
      expect(r1, greaterThan(r0));
      TvboxDb.removeFavorite('s1', 'v1');
      final r2 = TvboxDb.favoriteRevision;
      expect(r2, greaterThan(r1));
      TvboxDb.clearFavorites();
      expect(TvboxDb.favoriteRevision, greaterThan(r2));
    });
  });

  group('Frameless player titlebar', () {
    testWidgets('KimWindowTitleBar renders player chrome, pin toggle, and hides in fullscreen',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final wmCalls = <MethodCall>[];
      const wmChannel = MethodChannel('window_manager');
      const nativeChannel = MethodChannel('kimbox/native_mpv');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(wmChannel, (call) async {
        wmCalls.add(call);
        if (call.method == 'isMaximized') return false;
        return true;
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, (call) async => true);
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(wmChannel, null);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(nativeChannel, null);
      });

      var backTapped = false;
      var pinned = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: KimTheme.buildTheme(),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (_, setSt) => KimWindowTitleBar(
                title: '狂飙 - 第07集',
                playerStyle: true,
                alwaysOnTop: pinned,
                onToggleAlwaysOnTop: () => setSt(() => pinned = !pinned),
                onBack: () => backTapped = true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('狂飙 - 第07集'), findsOneWidget);
      expect(find.byTooltip('返回首页 (Esc)'), findsOneWidget);
      expect(find.byTooltip('窗口置顶'), findsOneWidget);
      expect(find.byTooltip('最小化'), findsOneWidget);
      expect(find.byTooltip('最大化'), findsOneWidget);
      expect(find.byTooltip('关闭'), findsOneWidget);

      await tester.tap(find.byTooltip('返回首页 (Esc)'));
      await tester.pump();
      expect(backTapped, true);

      await tester.tap(find.byTooltip('窗口置顶'));
      await tester.pump();
      expect(pinned, true);
      expect(find.byTooltip('取消窗口置顶'), findsOneWidget);

      final ctrl = AppController();
      ctrl.state = ctrl.state.copyWith(
        playerOpen: true,
        isFullscreen: false,
        currentDetail: VideoDetail(
          siteKey: 's1',
          vodId: 'v1',
          vodName: '狂飙',
          playSources: const [
            PlaySource(
              sourceName: '线路1',
              episodes: [
                Episode(title: '第07集', url: 'https://a.example/7.m3u8'),
              ],
            ),
          ],
        ),
        currentSourceIdx: 0,
        currentEpIdx: 0,
      );
      final container = ProviderContainer(
        overrides: [appControllerProvider.overrideWith((_) => ctrl)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: PlayerView())),
        ),
      );
      await tester.pump();

      expect(find.byType(KimWindowTitleBar), findsOneWidget);
      expect(find.text('狂飙 - 第07集'), findsOneWidget);

      await ctrl.toggleAlwaysOnTop();
      await tester.pump();
      expect(ctrl.state.alwaysOnTop, true);
      expect(BossKeyService.keepAlwaysOnTop, true);
      expect(
        wmCalls.any(
          (c) =>
              c.method == 'setAlwaysOnTop' &&
              (c.arguments as Map)['isAlwaysOnTop'] == true,
        ),
        isTrue,
      );
      await ctrl.toggleAlwaysOnTop();
      expect(ctrl.state.alwaysOnTop, false);
      expect(BossKeyService.keepAlwaysOnTop, false);

      ctrl.state = ctrl.state.copyWith(isFullscreen: true);
      await tester.pump();
      expect(find.byType(KimWindowTitleBar), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('WindowsTlsTrust & WinHTTP fallback', () {
    const validTestPem = '-----BEGIN CERTIFICATE-----\n'
        'MIICrzCCAZegAwIBAgIJAIW4AedBiOXrMA0GCSqGSIb3DQEBCwUAMBcxFTATBgNV\n'
        'BAMTDEtpbUJveFRlc3RDQTAeFw0yNjEyMDkxMDIyMTJaFw0zNjEyMTAxMDIyMTJa\n'
        'MBcxFTATBgNVBAMTDEtpbUJveFRlc3RDQTCCASIwDQYJKoZIhvcNAQEBBQADggEP\n'
        'ADCCAQoCggEBAMv6r+VuRIbtQtaRE8ZbfrE1VLzTLRXfVZhnPynmF/xXrDeglX5\n'
        'ntpdFtJUbfltWue23nFKLYpgl13C6cAMROfvcqQH/6ygs7KTDDlbALVbPVSMjwOP\n'
        '6d3hLQd6ZDE8R1Vv5ig/PFzg/Emnh4z9Wz0jeySfoG9yEj0+6BTAZVsjIz3kXT7k\n'
        'vuNG0ru9p11hOmZ1bzMK/eVvd9WH6zwgcr+nsvgm73KGiVvbxNn5n2v6cMUISu5j\n'
        'MIric+ue/TQFZAI9mXkWhinHUl2eFGRAS1n2pEsOL02bQ6FyWwRhUfrinqxCQb4p\n'
        'aGonjk5qsn0GCZYMyJHd80sTAxAiqq1BiDikCAwEAATANBgkqhkiG9w0BAQsFAAOC\n'
        'AQEAWyTtw5eCZ81+7wM0HWo+3jefba6rw1nNy7PuEr7Ck8GlIwJWvWpN7wx/TRob\n'
        'C2PQ+jT0YZYmci+97lYLPPdJC/hDt4T5zedMTSbJV6PJOuPP8a7o06zlM6M9bQCy\n'
        'B6Vrv9ZhmdkV9dUuLu6Xp4lbtNhZ/0DnX1yfuRdRJZZt7dCPU7PUYZQzcRh4VcPg\n'
        'qLtf8aa2byTo/8jMQCKWgCzhuYmVwgx1py0Y+DBJuFPOF5p1FsB9wUisosV9YwPj\n'
        'L6c7j1io/Kdwd87yKCe7/RcszZNcs4Tg8truIgTO+KoFn4x8LFLouRQvaz7wzbWs\n'
        'yaUFctwe/To1nkDnrx1S85imMQ==\n'
        '-----END CERTIFICATE-----\n';

    test('applyRootCertificatesPem skips malformed certs without dropping valid ones',
        () {
      final ctx = SecurityContext(withTrustedRoots: true);
      final loaded = WindowsTlsTrust.applyRootCertificatesPem(
        [
          '-----BEGIN CERTIFICATE-----\nNOT_VALID_BASE64\n-----END CERTIFICATE-----\n',
          validTestPem,
          '',
        ],
        ctx,
      );
      expect(loaded, 1);
    });

    test('ensureInitialized loads root certs via override cleanly', () async {
      WindowsTlsTrust.resetForTest();
      addTearDown(WindowsTlsTrust.resetForTest);
      WindowsTlsTrust.rootPemsLoaderOverride = () async => [validTestPem];
      await WindowsTlsTrust.ensureInitialized();
      expect(WindowsTlsTrust.loadedRootCount, 1);
    });

    test('detects TLS handshake errors and formats friendly summary', () {
      const tlsErr = HandshakeException(
        'Handshake error in client',
        OSError(
          'CERTIFICATE_VERIFY_FAILED: unable to get local issuer certificate(../../../flutter/third_party/boringssl/src/ssl/handshake.cc:320)',
          0,
        ),
      );
      final dioErr = DioException(
        requestOptions: RequestOptions(path: AppUpdater.apiUrl),
        type: DioExceptionType.unknown,
        error: tlsErr,
      );
      expect(WindowsTlsTrust.isTlsOrTransportFailure(tlsErr), true);
      expect(WindowsTlsTrust.isTlsOrTransportFailure(dioErr), true);
      final msg = WindowsTlsTrust.formatTlsFriendlyError(dioErr);
      expect(msg, contains('TLS 证书校验失败'));
      expect(msg, isNot(contains('handshake.cc')));
    });

    test('AppUpdater.check and download fall back to WinHTTP on TLS handshake error',
        () async {
      final tmp = Directory.systemTemp.createTempSync('kimbox_updater_tls_');
      addTearDown(() {
        AppUpdater.resetForTest();
        WindowsTlsTrust.resetForTest();
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });

      AppUpdater.resetForTest();
      WindowsTlsTrust.resetForTest();
      AppPaths.appRoot = tmp.path;
      AppPaths.dataDir = p.join(tmp.path, 'data');
      AppPaths.updatesDir = p.join(AppPaths.dataDir, 'updates');
      Directory(AppPaths.updatesDir).createSync(recursive: true);

      final fakeDio = Dio()
        ..httpClientAdapter = _FailingTlsDioAdapter(
          const HandshakeException(
            'Handshake error in client',
            OSError('CERTIFICATE_VERIFY_FAILED: unable to get local issuer certificate', 0),
          ),
        );
      AppUpdater.dioOverride = fakeDio;

      final payloadBytes = utf8.encode('fake-portable-zip-bytes');
      final payloadSha = sha256.convert(payloadBytes).toString();
      final releaseJson = jsonEncode({
        'tag_name': 'v99.0.0',
        'body': 'TLS test release',
        'html_url': 'https://github.com/jacurtwong/KimBoxTV/releases/tag/v99.0.0',
        'published_at': '2026-12-10T10:00:00Z',
        'assets': [
          {
            'name': 'KimBoxTV_v99.0.0.zip',
            'browser_download_url':
                'https://github.com/jacurtwong/KimBoxTV/releases/download/v99.0.0/KimBoxTV_v99.0.0.zip',
            'size': payloadBytes.length,
            'digest': 'sha256:$payloadSha',
          },
        ],
      });

      var winGetCalls = 0;
      WindowsTlsTrust.winHttpGetOverride = (url, headers, timeoutMs) async {
        winGetCalls++;
        return (
          statusCode: 200,
          body: Uint8List.fromList(utf8.encode(releaseJson)),
        );
      };

      var winDlCalls = 0;
      WindowsTlsTrust.winHttpDownloadOverride =
          (url, savePath, headers, timeoutMs) async {
        winDlCalls++;
        File(savePath).writeAsBytesSync(payloadBytes);
        return (statusCode: 200, bytesWritten: payloadBytes.length);
      };

      final checked = await AppUpdater.check(force: true);
      expect(winGetCalls, 1);
      expect(checked.error, isEmpty);
      expect(checked.hasUpdate, true);
      expect(checked.latest?.version, '99.0.0');
      expect(checked.asset?.name, 'KimBoxTV_v99.0.0.zip');

      final dl = await AppUpdater.download(force: true);
      expect(winDlCalls, 1);
      expect(dl.error, isEmpty);
      expect(dl.progress, 100);
      expect(dl.downloaded?.name, 'KimBoxTV_v99.0.0.zip');
      expect(File(dl.downloaded!.path).readAsBytesSync(), payloadBytes);
    });

    test('ConfigParser.load falls back to WinHTTP on TLS handshake error',
        () async {
      addTearDown(() {
        ConfigParser.dioOverride = null;
        WindowsTlsTrust.resetForTest();
      });

      WindowsTlsTrust.resetForTest();
      ConfigParser.dioOverride = Dio()
        ..httpClientAdapter = _FailingTlsDioAdapter(
          const HandshakeException(
            'Handshake error in client',
            OSError('CERTIFICATE_VERIFY_FAILED: unable to get local issuer certificate', 0),
          ),
        );

      const cfgJson = '{"sites":[{"key":"s1","name":"测试站","type":1,"api":"https://a.example/vod"}]}';
      WindowsTlsTrust.winHttpGetOverride = (url, headers, timeoutMs) async => (
            statusCode: 200,
            body: Uint8List.fromList(utf8.encode(cfgJson)),
          );

      final parsed = await ConfigParser.load('https://oktv.example/my.json');
      expect(parsed.sites.length, 1);
      expect(parsed.sites.first.name, '测试站');
    });
  });

  _registerBossKeyChannelTests();
}

class _UpdateSpyController extends AppController {
  int downloadCalls = 0;
  int skipCalls = 0;
  int applyCalls = 0;
  final bool applyResult;
  final Future<bool> Function()? onApply;

  _UpdateSpyController({
    ({String name, String path, int size})? downloaded,
    String mode = 'installer',
    this.applyResult = true,
    this.onApply,
  }) {
    state = state.copyWith(
      updateStatus: UpdateStatusSnapshot(
        current: '3.18.35',
        mode: mode,
        checking: false,
        lastCheck: 1,
        hasUpdate: true,
        latest: const ReleaseInfo(
          version: '3.18.36',
          tag: 'v3.18.36',
          notes: '支持一键下载更新与进度展示',
          htmlUrl: '',
          publishedAt: '2026-11-30',
          assets: [],
        ),
        asset: const UpdateAsset(
          name: 'KimBoxTV_v3.18.36_Setup.exe',
          url: '',
          size: 128000000,
        ),
        downloaded: downloaded,
        downloading: false,
        progress: 0,
        error: '',
      ),
    );
  }

  @override
  Future<void> startUpdateDownload() async {
    downloadCalls++;
  }

  @override
  Future<bool> applyUpdate() async {
    applyCalls++;
    if (onApply != null) return onApply!();
    return applyResult;
  }

  @override
  void skipUpdateVersion() {
    skipCalls++;
  }
}

class _DetailPlaySpyController extends AppController {
  final List<({String vodId, int sourceIdx, int epIdx, double resumeAt})> plays;
  _DetailPlaySpyController(this.plays);

  @override
  Future<void> playFromPreloadedDetail(
    VideoDetail detail, {
    required int sourceIdx,
    required int epIdx,
    double resumeAt = 0.0,
    bool preserveSameSources = false,
  }) async {
    plays.add((
      vodId: detail.vodId,
      sourceIdx: sourceIdx,
      epIdx: epIdx,
      resumeAt: resumeAt,
    ));
  }
}

class _SearchSpyController extends AppController {
  final List<String> log;
  _SearchSpyController(this.log);

  @override
  Future<void> doSearch(String rawKeyword) {
    log.add(rawKeyword);
    return super.doSearch(rawKeyword);
  }
}

class _DoubanTestController extends AppController {
  final List<String> searchLog;

  _DoubanTestController(this.searchLog) {
    state = state.copyWith(
      doubanHotEnabled: true,
      activeSiteKey: kBuiltinDoubanSiteKey,
      sites: const [
        SiteInfo(key: 's1', name: '站1', type: 1, api: 'https://a.com/vod'),
      ],
      listMode: ListMode.category,
      activeCategoryId: 'movie_hot',
      categories: const [
        CategoryItem(typeId: 'movie_hot', typeName: '热播电影'),
        CategoryItem(typeId: 'tv_hot', typeName: '热播剧集'),
      ],
      videos: [
        VideoItem(
          vodId: 'd1',
          vodName: '沙丘 (2024) 第二季',
          vodRemarks: '2024 / 美国',
          doubanScore: '8.6',
          siteKey: kBuiltinDoubanSiteKey,
        ),
      ],
    );
  }

  @override
  Future<void> loadHome({bool forceRefresh = false}) async {}

  @override
  Future<void> doSearch(String rawKeyword) async {
    searchLog.add(rawKeyword);
  }
}

class _PlaybackSiteIsolationController extends AppController {
  int loadHomeCalls = 0;

  _PlaybackSiteIsolationController() {
    state = state.copyWith(
      sites: const [
        SiteInfo(key: 'baofeng', name: 'TV-暴风', type: 1, api: 'https://a.com/vod'),
        SiteInfo(key: 'liangzi', name: 'TV-量子', type: 1, api: 'https://b.com/vod'),
      ],
      activeSiteKey: 'baofeng',
      defaultSiteKey: 'baofeng',
      listMode: ListMode.category,
      adFilterEnabled: false,
    );
  }

  @override
  Future<void> loadHome({bool forceRefresh = false}) async {
    loadHomeCalls++;
  }

  @override
  Future<void> playEpisode(
    String rawUrl, {
    double resumeAt = 0,
    Map<String, String>? extraHeaders,
    bool spiderDirect = false,
  }) async {}

  @override
  Future<void> loadAllSources(String name, String currentSiteKey) async {}
}

class _AutoFailoverTestController extends AppController {
  final Map<String, VideoDetail> detailsBySite;
  final List<SameSourceResult> sameSources;

  _AutoFailoverTestController({
    required this.detailsBySite,
    required this.sameSources,
  }) {
    state = state.copyWith(
      sites: const [
        SiteInfo(key: 'baofeng', name: 'TV-暴风', type: 1, api: 'https://bf.com/vod'),
        SiteInfo(key: 'guazi', name: '瓜子|秒播', type: 1, api: 'https://gz.com/vod'),
        SiteInfo(key: 'liangzi', name: 'TV-量子', type: 1, api: 'https://lz.com/vod'),
      ],
      activeSiteKey: 'baofeng',
      defaultSiteKey: 'baofeng',
      listMode: ListMode.category,
      adFilterEnabled: false,
    );
  }

  @override
  Future<({VideoDetail? detail, String? error})> loadDetailForPlay(
    String id, {
    String? siteKey,
    String vodName = '',
  }) async {
    final key = (siteKey != null && siteKey.isNotEmpty)
        ? siteKey
        : state.activeSiteKey;
    final detail = detailsBySite[key];
    return (detail: detail, error: detail == null ? '未找到' : null);
  }

  @override
  Future<void> loadAllSources(String name, String currentSiteKey) async {
    state = state.copyWith(sameSources: sameSources, sameSourcesLoading: false);
  }
}

class _FastSearchTestController extends AppController {
  final Future<List<VideoItem>> Function(SiteInfo site, String wd) onSearchSite;

  _FastSearchTestController({
    required List<SiteInfo> sites,
    required this.onSearchSite,
    Map<String, SitePing> sitePings = const {},
  }) {
    state = state.copyWith(
      sites: sites,
      sitePings: sitePings,
      activeSiteKey: sites.isNotEmpty ? sites.first.key : '',
      searchScope: 'all',
    );
  }

  @override
  Future<void> loadHome({bool forceRefresh = false}) async {}

  @override
  Future<List<VideoItem>> searchSingleSiteForBatch(
    SiteInfo site,
    String wd,
  ) =>
      onSearchSite(site, wd);
}

class _MultiSitePreviewController extends AppController {
  final Future<({VideoDetail? detail, String? error})> Function(
    String id,
    String siteKey,
  ) onFetchDetail;
  final Future<List<VideoItem>> Function(SiteInfo site, String wd)? onSearchSite;
  final void Function(VideoDetail detail, int sourceIdx, int epIdx)? onPlay;

  _MultiSitePreviewController({
    required List<SiteInfo> sites,
    required this.onFetchDetail,
    this.onSearchSite,
    this.onPlay,
  }) {
    state = state.copyWith(
      sites: sites,
      activeSiteKey: sites.isNotEmpty ? sites.first.key : '',
    );
  }

  @override
  Future<({VideoDetail? detail, String? error})> fetchDetailForPreview(
    String id, {
    String? siteKey,
    String vodName = '',
  }) =>
      onFetchDetail(id, (siteKey != null && siteKey.isNotEmpty) ? siteKey : state.activeSiteKey);

  @override
  Future<List<VideoItem>> searchSingleSiteForBatch(
    SiteInfo site,
    String wd,
  ) =>
      onSearchSite?.call(site, wd) ?? Future.value(const []);

  @override
  Future<void> playFromPreloadedDetail(
    VideoDetail detail, {
    required int sourceIdx,
    required int epIdx,
    double resumeAt = 0.0,
    bool preserveSameSources = false,
  }) async {
    onPlay?.call(detail, sourceIdx, epIdx);
  }
}

class _ModalPlaySpyController extends AppController {
  final List<({String url, double resumeAt})> playCalls = [];

  @override
  Future<void> playEpisode(
    String rawUrl, {
    double resumeAt = 0,
    Map<String, String>? extraHeaders,
    bool spiderDirect = false,
  }) async {
    playCalls.add((url: rawUrl, resumeAt: resumeAt));
  }

  @override
  Future<void> loadAllSources(String name, String currentSiteKey) async {}
}

class _CategoryFillTestController extends AppController {
  _CategoryFillTestController({
    required Future<CategoryResult> Function(int page) onFetchPage,
  }) : super(categoryFetcher: (_, _, page) => onFetchPage(page)) {
    state = state.copyWith(
      sites: const [
        SiteInfo(key: 's1', name: '站1', type: 1, api: 'https://s1.example/vod'),
      ],
      activeSiteKey: 's1',
      listMode: ListMode.category,
      activeCategoryId: '1',
      categories: const [CategoryItem(typeId: '1', typeName: '动作片')],
      updatePopupEnabled: false,
    );
  }

  @override
  Future<void> loadHome({bool forceRefresh = false}) async {}
}

class _FailingTlsDioAdapter implements HttpClientAdapter {
  final Object error;
  _FailingTlsDioAdapter(this.error);

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    throw DioException(
      requestOptions: options,
      type: DioExceptionType.unknown,
      error: error,
    );
  }
}

class _BossKeyTestController extends AppController {
  _BossKeyTestController({
    String shortcut = 'Alt+Q',
    bool registered = true,
    String? error,
  }) {
    state = state.copyWith(
      bossKeyShortcut: shortcut,
      bossKeyRegistered: registered,
      bossKeyError: error,
      clearBossKeyError: error == null,
      updatePopupEnabled: false,
      doubanHotEnabled: false,
    );
  }

  @override
  Future<void> loadHome({bool forceRefresh = false}) async {}
}

void _registerBossKeyChannelTests() {
  group('BossKeyService conflict prompt & auto-apply on test hide', () {
    const bossChannel = MethodChannel('kimbox/boss_key');
    const wmChannel = MethodChannel('window_manager');
    const fsChannel = MethodChannel('kimbox/window_fullscreen');

    void resetBossKeyGlobals() {
      BossKeyService.currentShortcut = 'Alt+Q';
      BossKeyService.enabled = true;
      BossKeyService.isRegistered = false;
      BossKeyService.lastError = null;
      BossKeyService.isHidden = false;
      BossKeyService.keepAlwaysOnTop = false;
    }

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(bossChannel, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(wmChannel, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fsChannel, null);
      resetBossKeyGlobals();
    });

    test('BossKeyService tracks occupied shortcut and preserves enabled flag',
        () async {
      resetBossKeyGlobals();
      final registeredVk = <int>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(bossChannel, (call) async {
        if (call.method == 'register') {
          final args = call.arguments as Map;
          final vk = args['vkCode'] as int;
          // Simulate Alt+Q (0x51) occupied by another app, Alt+W (0x57) free.
          if (vk == 0x51) return false;
          registeredVk.add(vk);
          return true;
        }
        if (call.method == 'unregister') return true;
        return null;
      });

      final initOk = await BossKeyService.loadAndRegister();
      expect(initOk, isFalse);
      expect(BossKeyService.isRegistered, isFalse);
      expect(BossKeyService.lastError, contains('Alt+Q'));
      expect(BossKeyService.enabled, isTrue);

      expect(
        AppController.shouldAutoPromptBossKeyConflict(
          playerOpen: false,
          bossKeyRegistered: false,
          bossKeyError: BossKeyService.lastError,
          sessionPrompted: false,
        ),
        isTrue,
      );
      expect(
        AppController.shouldAutoPromptBossKeyConflict(
          playerOpen: false,
          bossKeyRegistered: false,
          bossKeyError: BossKeyService.lastError,
          sessionPrompted: true,
        ),
        isFalse,
      );

      final tempOff = await BossKeyService.setEnabledTemporary(false);
      expect(tempOff, isTrue);
      final tempOnFailed = await BossKeyService.setEnabledTemporary(true);
      expect(tempOnFailed, isFalse);
      expect(BossKeyService.enabled, isTrue);

      final altWRes = await BossKeyService.setBossKey('Alt+W');
      expect(altWRes.ok, isTrue);
      expect(BossKeyService.isRegistered, isTrue);
      expect(BossKeyService.lastError, isNull);
      expect(registeredVk, contains(0x57));

      // Failing to switch back to occupied Alt+Q restores Alt+W registration.
      final occupiedRes = await BossKeyService.setBossKey('Alt+Q');
      expect(occupiedRes.ok, isFalse);
      expect(occupiedRes.shortcut, 'Alt+W');
      expect(BossKeyService.isRegistered, isTrue);
      expect(BossKeyService.currentShortcut, 'Alt+W');
    });

    testWidgets(
        'HomeView shows boss key conflict dialog when startup shortcut is occupied',
        (tester) async {
      final ctrl = _BossKeyTestController(
        shortcut: 'Alt+Q',
        registered: false,
        error: '快捷键 "Alt+Q" 已被系统或其他软件占用，当前暂未生效，请更换',
      );
      final container = ProviderContainer(
        overrides: [appControllerProvider.overrideWith((_) => ctrl)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: HomeView())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('🐟 摸鱼键已被占用'), findsOneWidget);
      expect(find.text('立即更换'), findsOneWidget);
      expect(find.text('稍后再说'), findsOneWidget);

      await tester.tap(find.text('稍后再说'));
      await tester.pumpAndSettle();
      expect(find.text('🐟 摸鱼键已被占用'), findsNothing);
    });

    testWidgets(
        'showBossKeyDialog blocks test-hide when occupied, auto-saves Alt+W before hiding, and restores on Alt+W',
        (tester) async {
      resetBossKeyGlobals();
      BossKeyService.initHandler();

      var windowVisible = true;
      final wmCalls = <String>[];
      final registeredShortcuts = <int>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(bossChannel, (call) async {
        if (call.method == 'register') {
          final args = call.arguments as Map;
          final vk = args['vkCode'] as int;
          if (vk == 0x51) return false; // Alt+Q occupied
          registeredShortcuts.add(vk);
          return true; // Alt+W available
        }
        if (call.method == 'unregister') return true;
        return null;
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(wmChannel, (call) async {
        wmCalls.add(call.method);
        if (call.method == 'isVisible') return windowVisible;
        if (call.method == 'isMinimized') return false;
        if (call.method == 'hide') {
          windowVisible = false;
          return true;
        }
        if (call.method == 'show') {
          windowVisible = true;
          return true;
        }
        return true;
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fsChannel, (call) async {
        if (call.method == 'isFullScreen') return false;
        return true;
      });

      final ctrl = _BossKeyTestController(
        shortcut: 'Alt+Q',
        registered: false,
        error: '快捷键 "Alt+Q" 已被系统或其他软件占用',
      );
      final container = ProviderContainer(
        overrides: [appControllerProvider.overrideWith((_) => ctrl)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => showBossKeyDialog(ctx),
                  child: const Text('打开摸鱼键'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开摸鱼键'));
      await tester.pumpAndSettle();

      // Shows occupied warning status inside dialog.
      expect(find.text('Alt+Q (已占用)'), findsOneWidget);

      // Clicking 立即测试隐藏 without replacing occupied Alt+Q is blocked with popup!
      await tester.tap(find.text('立即测试隐藏'));
      await tester.pumpAndSettle();
      expect(find.text('无法测试隐藏'), findsOneWidget);
      expect(wmCalls.contains('hide'), isFalse);

      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();

      // Record Alt+W in the capture box without clicking 保存并应用 first.
      await tester.tap(find.textContaining('点击此处按键修改'));
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyW);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyW);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pump();

      expect(find.text('Alt+W'), findsOneWidget);

      // Clicking 立即测试隐藏 auto-saves & registers Alt+W before hiding.
      await tester.tap(find.text('立即测试隐藏'));
      await tester.pumpAndSettle(const Duration(milliseconds: 250));

      expect(ctrl.state.bossKeyShortcut, 'Alt+W');
      expect(ctrl.state.bossKeyRegistered, isTrue);
      expect(BossKeyService.isRegistered, isTrue);
      expect(registeredShortcuts, contains(0x57));
      expect(wmCalls, contains('hide'));
      expect(windowVisible, isFalse);

      // Simulate pressing Alt+W while hidden (native WM_HOTKEY -> onBossKeyPressed).
      final codec = const StandardMethodCodec();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        'kimbox/boss_key',
        codec.encodeMethodCall(const MethodCall('onBossKeyPressed')),
        (_) {},
      );
      await tester.pumpAndSettle();

      expect(wmCalls, contains('show'));
      expect(windowVisible, isTrue);
    });
  });

  group('Backup export and import-auto-restore', () {
    test('exportBackup copies named backup and appends .db extension', () {
      final tmp = Directory.systemTemp.createTempSync('kimboxtv_export_test_');
      try {
        final dbPath = p.join(tmp.path, 'tvbox.db');
        final bakDir = p.join(tmp.path, 'backups');
        TvboxDb.open(dbPath);
        TvboxDb.addConfig('https://example.com/export.json', '导出测试源');
        final bak = TvboxDb.backup('manual', bakDir);
        expect(bak.file, isNotNull);

        final exportWithoutExt = p.join(tmp.path, 'exported', 'my-backup');
        final outPath =
            TvboxDb.exportBackup(bak.file!, exportWithoutExt, bakDir);
        expect(outPath, '$exportWithoutExt.db');
        expect(File(outPath).existsSync(), isTrue);
        expect(
          File(outPath).lengthSync(),
          File(p.join(bakDir, bak.file!)).lengthSync(),
        );

        expect(
          () => TvboxDb.exportBackup('missing.db', outPath, bakDir),
          throwsException,
        );
        TvboxDb.close();
      } finally {
        TvboxDb.close();
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      }
    });

    test(
        'importAndRestoreBackup validates file, saves manual copy, creates before-restore, and restores data',
        () {
      final tmp = Directory.systemTemp.createTempSync('kimboxtv_import_test_');
      try {
        final dbPath = p.join(tmp.path, 'tvbox.db');
        final bakDir = p.join(tmp.path, 'backups');
        final externalDir = p.join(tmp.path, 'external');
        Directory(externalDir).createSync(recursive: true);

        // 1. Create an external backup file from a populated DB.
        TvboxDb.open(dbPath);
        TvboxDb.addConfig('https://example.com/old.json', '旧源');
        TvboxDb.toggleFavorite(
          siteKey: 's1',
          vodId: 'v1',
          vodName: '外部收藏剧',
        );
        TvboxDb.saveHistory(
          siteKey: 's1',
          vodId: 'v1',
          vodName: '外部收藏剧',
          position: 88,
          duration: 600,
        );
        final created = TvboxDb.backup('manual', bakDir);
        final externalFile = p.join(externalDir, '自定义备份文件.db');
        TvboxDb.exportBackup(created.file!, externalFile, bakDir);
        TvboxDb.deleteBackup(created.file!, bakDir);
        TvboxDb.close();

        // Reset active DB with different current data.
        File(dbPath).deleteSync();
        TvboxDb.open(dbPath);
        TvboxDb.addConfig('https://example.com/cur.json', '当前源');

        // 2. Reject corrupt non-SQLite file without touching active DB.
        final badFile = p.join(externalDir, 'broken.db');
        File(badFile).writeAsStringSync('not a sqlite database at all' * 10);
        expect(
          () => TvboxDb.importAndRestoreBackup(
            badFile,
            backupsDir: bakDir,
            customDbPath: dbPath,
          ),
          throwsException,
        );
        expect(TvboxDb.listConfigs().single.name, '当前源');

        // 3. Reject unrelated SQLite DB missing KimBoxTV tables.
        final unrelatedDbPath = p.join(externalDir, 'unrelated.db');
        final otherDb = sqlite3.open(unrelatedDbPath);
        otherDb.execute('CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT)');
        otherDb.execute("INSERT INTO notes (body) VALUES ('hello')");
        otherDb.dispose();
        expect(
          () => TvboxDb.importAndRestoreBackup(
            unrelatedDbPath,
            backupsDir: bakDir,
            customDbPath: dbPath,
          ),
          throwsException,
        );
        expect(TvboxDb.listConfigs().single.name, '当前源');

        // 4. Reject importing active DB itself.
        expect(
          () => TvboxDb.importAndRestoreBackup(
            dbPath,
            backupsDir: bakDir,
            customDbPath: dbPath,
          ),
          throwsException,
        );

        // 5. Valid external backup imports as manual backup and auto-restores.
        final res = TvboxDb.importAndRestoreBackup(
          externalFile,
          backupsDir: bakDir,
          customDbPath: dbPath,
        );
        expect(res.backupName.startsWith('tvbox-manual-import-'), isTrue);
        expect(res.stats['config'], 1);
        expect(res.stats['favorite'], 1);
        expect(res.stats['history'], 1);
        expect(TvboxDb.listConfigs().single.name, '旧源');
        expect(TvboxDb.hasFavorite('s1', 'v1'), isTrue);

        final backups = TvboxDb.listBackups(bakDir);
        expect(backups.any((b) => b.name == res.backupName && b.manual), isTrue);
        expect(
          backups.any((b) => b.name.contains('before-restore') && !b.manual),
          isTrue,
        );

        // 6. Importing a file already inside backupsDir reuses it without duplicating.
        final countBefore = TvboxDb.listBackups(bakDir).length;
        final res2 = TvboxDb.importAndRestoreBackup(
          p.join(bakDir, res.backupName),
          backupsDir: bakDir,
          customDbPath: dbPath,
        );
        expect(res2.backupName, res.backupName);
        expect(
          TvboxDb.listBackups(bakDir).where((b) => b.manual).length,
          backups.where((b) => b.manual).length,
        );
        expect(TvboxDb.listBackups(bakDir).length >= countBefore, isTrue);

        TvboxDb.close();
      } finally {
        TvboxDb.close();
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      }
    });

    testWidgets(
        'showBackupPanelDialog renders backup dir, import, and per-row export buttons',
        (tester) async {
      final tmp = Directory.systemTemp.createTempSync('kimboxtv_bak_ui_test_');
      final dbPath = p.join(tmp.path, 'tvbox.db');
      final bakDir = p.join(tmp.path, 'backups');
      AppPaths.dbPath = dbPath;
      AppPaths.backupsDir = bakDir;
      TvboxDb.open(dbPath);
      TvboxDb.addConfig('https://example.com/ui.json', 'UI测试源');
      final bak = TvboxDb.backup('manual', bakDir);
      expect(bak.file, isNotNull);

      final ctrl = _BossKeyTestController();
      final container = ProviderContainer(
        overrides: [appControllerProvider.overrideWith((_) => ctrl)],
      );
      addTearDown(() {
        container.dispose();
        TvboxDb.close();
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => showBackupPanelDialog(ctx),
                  child: const Text('打开备份面板'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开备份面板'));
      await tester.pumpAndSettle();

      expect(find.text('备份与还原'), findsOneWidget);
      expect(find.text('备份目录'), findsOneWidget);
      expect(find.text('导入'), findsOneWidget);
      expect(find.text('＋ 新建备份'), findsOneWidget);
      expect(find.text('关闭'), findsOneWidget);
      expect(find.text(bak.file!), findsOneWidget);
      expect(find.text('导出'), findsOneWidget);
      expect(find.text('手动'), findsOneWidget);
      expect(find.text('还原'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
    });

    testWidgets(
        'KimButton shows scale press feedback on pointer down and UpdateAvailableCard shows launching state',
        (tester) async {
      var tapped = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: KimButton(
                label: '测试按钮',
                variant: KimButtonVariant.cyan,
                onPressed: () => tapped++,
              ),
            ),
          ),
        ),
      );

      final scaleFinder = find.descendant(
        of: find.byType(KimButton),
        matching: find.byType(AnimatedScale),
      );
      expect(tester.widget<AnimatedScale>(scaleFinder).scale, 1.0);

      final gesture =
          await tester.startGesture(tester.getCenter(find.text('测试按钮')));
      await tester.pump();
      expect(tester.widget<AnimatedScale>(scaleFinder).scale, 0.94);

      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedScale>(scaleFinder).scale, 1.0);
      expect(tapped, 1);

      final applyCompleter = Completer<bool>();
      final spy = _UpdateSpyController(
        downloaded: (
          name: 'KimBoxTV_v3.18.74_Setup.exe',
          path: 'C:/tmp/KimBoxTV_v3.18.74_Setup.exe',
          size: 123,
        ),
        mode: 'installer',
        onApply: () => applyCompleter.future,
      );
      final container = ProviderContainer(
        overrides: [appControllerProvider.overrideWith((_) => spy)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: UpdateAvailableDialog()),
          ),
        ),
      );

      expect(find.text('立即安装'), findsOneWidget);
      await tester.tap(find.text('立即安装'));
      await tester.pump();
      expect(find.text('正在启动安装…'), findsOneWidget);
      expect(find.text('立即安装'), findsNothing);

      applyCompleter.complete(false);
      await tester.pumpAndSettle();
      expect(find.text('立即安装'), findsOneWidget);
    });
  });
}
