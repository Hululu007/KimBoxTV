import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'paths.dart';

/// 统一海报磁盘缓存：负责所有站源与豆瓣海报的原字节持久化、命中刷新与按天/按容量自动淘汰。
class PosterDiskCache {
  PosterDiskCache({
    Directory? directory,
    DateTime Function()? now,
  })  : _overrideDir = directory,
        _now = now ?? DateTime.now;

  static final PosterDiskCache instance = PosterDiskCache();

  static const int defaultMaxAgeDays = 30;
  static const int defaultMaxSizeMb = 500;
  static const int maxEntryBytes = 8 * 1024 * 1024;
  static const Duration _touchInterval = Duration(hours: 12);

  final Directory? _overrideDir;
  final DateTime Function() _now;
  Future<({int removedFiles, int freedBytes, int remainingBytes})>?
      _inflightPrune;

  Directory? _resolveDir() {
    if (_overrideDir != null) return _overrideDir;
    try {
      final root = AppPaths.cacheDir;
      if (root.isEmpty) return null;
      return Directory(p.join(root, 'posters'));
    } catch (_) {
      return null;
    }
  }

  File _fileForUrl(Directory dir, String url) {
    final hash = sha256.convert(utf8.encode(url)).toString();
    return File(p.join(dir.path, '$hash.img'));
  }

  Future<Uint8List?> read(String url) async {
    if (url.isEmpty) return null;
    final dir = _resolveDir();
    if (dir == null) return null;
    final file = _fileForUrl(dir, url);
    try {
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      if (bytes.length < 16 || bytes.length > maxEntryBytes) {
        await file.delete();
        return null;
      }
      final now = _now();
      final mtime = await file.lastModified();
      if (now.difference(mtime) >= _touchInterval) {
        await file.setLastModified(now);
      }
      return bytes;
    } catch (_) {
      return null;
    }
  }

  Future<void> write(String url, Uint8List bytes) async {
    if (url.isEmpty || bytes.length < 16 || bytes.length > maxEntryBytes) {
      return;
    }
    final dir = _resolveDir();
    if (dir == null) return;
    File? tmp;
    try {
      await dir.create(recursive: true);
      final target = _fileForUrl(dir, url);
      tmp = File('${target.path}.tmp.${_now().microsecondsSinceEpoch}');
      await tmp.writeAsBytes(bytes, flush: false);
      try {
        await tmp.rename(target.path);
      } catch (_) {
        if (await target.exists()) await target.delete();
        await tmp.rename(target.path);
      }
    } catch (_) {
      try {
        if (tmp != null && await tmp.exists()) {
          await tmp.delete();
        }
      } catch (_) {}
    }
  }

  Future<void> evict(String url) async {
    if (url.isEmpty) return;
    final dir = _resolveDir();
    if (dir == null) return;
    try {
      final file = _fileForUrl(dir, url);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  /// 按保留天数与磁盘上限（最久未访问 LRU）清理海报缓存；保留 90% 水位以防临界抖动。
  Future<({int removedFiles, int freedBytes, int remainingBytes})> prune({
    int maxAgeDays = defaultMaxAgeDays,
    int maxSizeMb = defaultMaxSizeMb,
    @visibleForTesting int? maxBytesOverride,
  }) {
    final active = _inflightPrune;
    if (active != null) return active;
    final future = _pruneImpl(
      maxAgeDays: maxAgeDays,
      maxSizeMb: maxSizeMb,
      maxBytesOverride: maxBytesOverride,
    );
    _inflightPrune = future;
    return future.whenComplete(() => _inflightPrune = null);
  }

  Future<({int removedFiles, int freedBytes, int remainingBytes})> _pruneImpl({
    required int maxAgeDays,
    required int maxSizeMb,
    int? maxBytesOverride,
  }) async {
    final dir = _resolveDir();
    if (dir == null || !await dir.exists()) {
      return (removedFiles: 0, freedBytes: 0, remainingBytes: 0);
    }

    final now = _now();
    final cutoff =
        maxAgeDays > 0 ? now.subtract(Duration(days: maxAgeDays)) : null;
    final entries = <_PosterCacheEntry>[];
    var removedFiles = 0;
    var freedBytes = 0;

    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        try {
          final stat = await entity.stat();
          if (name.contains('.tmp.')) {
            if (now.difference(stat.modified) > const Duration(hours: 1)) {
              await entity.delete();
            }
            continue;
          }
          if (!name.endsWith('.img')) continue;
          if (cutoff != null && stat.modified.isBefore(cutoff)) {
            await entity.delete();
            removedFiles++;
            freedBytes += stat.size;
            continue;
          }
          entries.add(_PosterCacheEntry(
            file: entity,
            size: stat.size,
            modified: stat.modified,
          ));
        } catch (_) {}
      }
    } catch (_) {}

    var totalBytes = entries.fold<int>(0, (sum, e) => sum + e.size);
    final capBytes =
        maxBytesOverride ?? (maxSizeMb > 0 ? maxSizeMb * 1024 * 1024 : 0);

    if (capBytes > 0 && totalBytes > capBytes) {
      final targetBytes = (capBytes * 9) ~/ 10;
      entries.sort((a, b) => a.modified.compareTo(b.modified));
      for (final entry in entries) {
        if (totalBytes <= targetBytes) break;
        try {
          await entry.file.delete();
          totalBytes -= entry.size;
          removedFiles++;
          freedBytes += entry.size;
        } catch (_) {}
      }
    }

    return (
      removedFiles: removedFiles,
      freedBytes: freedBytes,
      remainingBytes: totalBytes < 0 ? 0 : totalBytes,
    );
  }
}

class _PosterCacheEntry {
  final File file;
  final int size;
  final DateTime modified;

  const _PosterCacheEntry({
    required this.file,
    required this.size,
    required this.modified,
  });
}
