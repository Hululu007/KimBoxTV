import 'package:flutter_test/flutter_test.dart';
import 'package:kimbox_tv/core/app_controller.dart';
import 'package:kimbox_tv/core/models.dart';
import 'package:kimbox_tv/core/mpv_player_service.dart';
import 'package:kimbox_tv/core/overlay_bridge.dart';
import 'package:kimbox_tv/ui/widgets/ad_debug_card.dart';

void main() {
  test('AdDebugCard.formatCopyText formats cut mode with segments and chunks',
      () {
    final dbg = AdDebugSnapshot(
      title: '神拳赌约 - HD',
      siteName: 'TV-暴风采集',
      sourceName: 'bfzym3u8',
      url: 'https://v.fengbao15.com/2026/index.m3u8',
      playUrl: 'http://127.0.0.1:49201/hls/abc.m3u8',
      proxy: true,
      duration: 7592,
      sourceDuration: 7669,
      ranges: const [],
      chunks: const [
        AdChunkInfo(d: 300, n: 100, ad: false),
        AdChunkInfo(d: 25.8, n: 9, ad: true),
        AdChunkInfo(d: 2103, n: 700, ad: false),
      ],
      mode: 'cut',
      wantCut: true,
      cut: true,
      cuts: const [
        AdCutRange(300, 325.8, segments: 9),
      ],
      removed: 25.8,
      resumeAt: 20,
      resumeAdjusted: true,
    );
    final st = AppState(
      startedAt: DateTime(2026),
      adDebug: dbg,
      mpv: const MpvStateSnapshot(position: 23, duration: 7592),
    );

    final text = AdDebugCard.formatCopyText(st);
    expect(text, contains('广告调试 已剪辑'));
    expect(text, contains('标题：神拳赌约 - HD (TV-暴风采集 - bfzym3u8)'));
    expect(text, contains('源主机：v.fengbao15.com'));
    expect(text, contains('中转：本地代理 127.0.0.1'));
    expect(text, contains('剪辑（删除 1 段 / 25.8s）'));
    expect(text, contains('片长：2:07:49 → 2:06:32'));
    expect(text, contains('续播点：已换算到 0:20'));
    expect(text, contains('#1 5:00 – 5:26（25.8s，9片）'));
    expect(text, contains('分块 3 个'));
    expect(text, contains('1:26s/9★'));
    expect(text, contains('0:23 / 2:06:32 · 剪辑模式：列表里已无广告'));
    expect(text, contains('源地址：https://v.fengbao15.com/2026/index.m3u8'));
  });

  test('OverlayBridgeCodec round-trips AdDebugSnapshot', () {
    final orig = AdDebugSnapshot(
      title: '测试剧集 - 第1集',
      siteName: '测试站',
      sourceName: '线路1',
      url: 'https://cdn.example.com/a.m3u8',
      playUrl: 'http://127.0.0.1:8888/hls/1.m3u8',
      proxy: true,
      duration: 1200,
      sourceDuration: 1230,
      ranges: const [AdRange(start: 100, end: 130, target: 130.5)],
      chunks: const [AdChunkInfo(d: 30, n: 10, ad: true)],
      mode: 'cut',
      wantCut: true,
      cut: true,
      cuts: const [AdCutRange(100, 130, segments: 10)],
      removed: 30,
      resumeAt: 45,
      resumeAdjusted: true,
    );
    final decoded =
        OverlayBridgeCodec.decodeAdDebug(OverlayBridgeCodec.encodeAdDebug(orig));
    expect(decoded.title, orig.title);
    expect(decoded.siteName, orig.siteName);
    expect(decoded.sourceName, orig.sourceName);
    expect(decoded.url, orig.url);
    expect(decoded.playUrl, orig.playUrl);
    expect(decoded.sourceDuration, orig.sourceDuration);
    expect(decoded.cuts.single.segments, 10);
    expect(decoded.resumeAt, 45);
    expect(decoded.resumeAdjusted, true);
  });
}
