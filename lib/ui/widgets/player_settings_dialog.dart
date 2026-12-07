import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/app_controller.dart';
import '../theme.dart';
import 'common_widgets.dart';

/// Opens the player settings & tools modal dialog (`S` shortcut).
Future<void> showPlayerSettingsModal(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.72),
    builder: (_) => const PlayerSettingsDialog(),
  );
}

class PlayerSettingsDialog extends ConsumerStatefulWidget {
  const PlayerSettingsDialog({super.key});

  @override
  ConsumerState<PlayerSettingsDialog> createState() =>
      _PlayerSettingsDialogState();
}

class _PlayerSettingsDialogState extends ConsumerState<PlayerSettingsDialog> {
  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (ModalRoute.of(context)?.isCurrent == false) {
      return KeyEventResult.ignored;
    }
    final hw = HardwareKeyboard.instance;
    if (hw.isControlPressed || hw.isAltPressed || hw.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyS) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(appControllerProvider);
    final ctrl = ref.read(appControllerProvider.notifier);
    final mq = MediaQuery.sizeOf(context);
    final width = math.min(mq.width - 48, 700.0);
    final maxHeight = math.max(240.0, mq.height - 48);

    final playerItems = st.externalPlayers.isEmpty
        ? const [KimSelectItem<String>(value: '', label: '未装播放器')]
        : st.externalPlayers
            .map((p) => KimSelectItem<String>(
                  value: p.id,
                  label: p.name + (p.hasUi ? '' : '（无界面）'),
                ))
            .toList();
    final auds = st.tracks.where((t) => t.type == 'audio').toList();
    final jvm = st.jvmStatus;
    final plText = jvm.preloadTotal > 0
        ? '｜预加载 ${jvm.preloadDone}/${jvm.preloadTotal}${jvm.preloadRunning ? '…' : (jvm.preloadFailed > 0 ? '（失败 ${jvm.preloadFailed}）' : '（完成）')}'
        : '';
    final jvmStatusText = (jvm.running
            ? '运行中（端口 ${jvm.port}，冷启动 ${(jvm.coldStartMs / 1000).toStringAsFixed(1)}s）'
            : (jvm.installed
                ? '未启动（首次使用虫包站源时自动启动）'
                : '运行时缺失（需 jvm/ 与 runtime/jre/）')) +
        plText;

    return Focus(
      autofocus: true,
      onKeyEvent: _handleKey,
      child: Dialog(
        backgroundColor: KimTheme.toolbarBg,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(20),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: KimTheme.border),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: width,
            maxHeight: maxHeight,
          ),
          child: SizedBox(
            width: width,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 14, 12),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.tune_rounded,
                        size: 18,
                        color: KimTheme.cyan,
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        '播放设置与功能',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      const Spacer(),
                      KimButton(
                        variant: KimButtonVariant.ghost,
                        tooltip: '关闭 (S / Esc)',
                        padding: const EdgeInsets.all(6),
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Icon(
                          Icons.close_rounded,
                          size: 19,
                          color: KimTheme.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: KimTheme.border),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '播放行为与画质引擎',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: KimTheme.textMuted,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 20,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _SettingsCheckOption(
                              value: st.autoNextEnabled,
                              label: '自动连播下一集',
                              onChanged: ctrl.saveAutoNext,
                            ),
                            _SettingsCheckOption(
                              value: st.autoSwitchSourceEnabled,
                              label: '异常自动换源',
                              onChanged: ctrl.toggleAutoSwitchSource,
                            ),
                            _SettingsCheckOption(
                              value: st.adFilterEnabled,
                              label: '拦截插播广告',
                              onChanged: ctrl.toggleAdFilter,
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 14,
                          runSpacing: 10,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            KimDropdown<String>(
                              value: st.adMode,
                              items: const [
                                KimSelectItem(value: 'cut', label: '广告：剪辑'),
                                KimSelectItem(value: 'skip', label: '广告：跳过'),
                              ],
                              fontSize: 12,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 4),
                              tooltip:
                                  '广告处理方式：\n· 剪辑：直接删掉广告分片、重算播放列表（默认）\n· 跳过：保留源列表，播到广告处自动跳走',
                              onChanged: (v) {
                                if (v != null) ctrl.changeAdMode(v);
                              },
                            ),
                            _LabeledSettingsDropdown<int>(
                              label: '缓冲',
                              value: st.cacheSecs,
                              items: const [
                                KimSelectItem(value: 15, label: '小（15 秒）'),
                                KimSelectItem(value: 30, label: '中（30 秒）'),
                                KimSelectItem(value: 60, label: '大（60 秒）'),
                                KimSelectItem(
                                    value: 120, label: '超大（120 秒，默认）'),
                                KimSelectItem(value: 180, label: '3 分钟（180 秒）'),
                                KimSelectItem(value: 240, label: '4 分钟（240 秒）'),
                                KimSelectItem(value: 300, label: '5 分钟（300 秒）'),
                              ],
                              onChanged: (v) {
                                if (v != null) ctrl.saveCacheLevel(v);
                              },
                            ),
                            _LabeledSettingsDropdown<String>(
                              label: '解码',
                              value: st.hwdecMode,
                              items: const [
                                KimSelectItem(value: 'auto', label: '自动（推荐）'),
                                KimSelectItem(value: 'hw', label: '强制硬解'),
                                KimSelectItem(value: 'sw', label: '软解（CPU）'),
                              ],
                              onChanged: (v) {
                                if (v != null) ctrl.saveHwdecMode(v);
                              },
                            ),
                            _LabeledSettingsDropdown<String>(
                              label: '引擎',
                              value: st.renderEngine,
                              items: const [
                                KimSelectItem(
                                    value: 'native', label: '原生直出（低开销）'),
                                KimSelectItem(
                                    value: 'texture', label: '纹理兼容（高开销）'),
                              ],
                              onChanged: (v) {
                                if (v != null) {
                                  unawaited(ctrl.saveRenderEngine(v));
                                }
                              },
                            ),
                            if (st.renderEngine == 'texture')
                              _LabeledSettingsDropdown<String>(
                                label: '渲染',
                                value: st.renderResMode,
                                items: const [
                                  KimSelectItem(value: 'auto', label: '跟随窗口'),
                                  KimSelectItem(
                                      value: '720', label: '720p（省 CPU）'),
                                  KimSelectItem(value: '1080', label: '1080p'),
                                ],
                                onChanged: (v) {
                                  if (v != null) ctrl.saveRenderRes(v);
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        const Divider(height: 1, color: KimTheme.border),
                        const SizedBox(height: 14),
                        const Text(
                          '音轨与外部播放器',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: KimTheme.textMuted,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            KimDropdown<String>(
                              value: auds.any((a) => a.id == st.currentAudioId)
                                  ? st.currentAudioId
                                  : (auds.isNotEmpty ? auds.first.id : ''),
                              items: auds.isEmpty
                                  ? const [
                                      KimSelectItem(
                                          value: '', label: '（无音轨）'),
                                    ]
                                  : auds
                                      .map((t) => KimSelectItem(
                                            value: t.id,
                                            label: t.title.isNotEmpty
                                                ? t.title
                                                : (t.lang.isNotEmpty
                                                    ? t.lang
                                                    : '音轨 ${t.id}'),
                                          ))
                                      .toList(),
                              minWidth: 150,
                              maxWidth: 260,
                              fontSize: 12,
                              tooltip: '音轨',
                              onChanged: auds.isEmpty
                                  ? null
                                  : (v) {
                                      if (v != null && v.isNotEmpty) {
                                        ctrl.changeAudioTrack(v);
                                      }
                                    },
                            ),
                            KimDropdown<String>(
                              value: st.selectedExternalPlayerId,
                              items: playerItems,
                              fontSize: 12,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 5),
                              tooltip: '选择外部播放器',
                              onChanged: st.externalPlayers.isEmpty
                                  ? null
                                  : (v) {
                                      if (v != null) ctrl.setExternalPlayer(v);
                                    },
                            ),
                            KimButton(
                              label: '🚀 用 PC 播放器播放',
                              variant: KimButtonVariant.primary,
                              hoverBorderColor: Colors.white,
                              fontSize: 12,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 6),
                              onPressed: () {
                                Navigator.of(context).pop();
                                unawaited(ctrl.playWithExternalPlayer());
                              },
                            ),
                          ],
                        ),
                        if (jvm.spiderSites > 0) ...[
                          const SizedBox(height: 16),
                          const Divider(height: 1, color: KimTheme.border),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '站源服务（JVM 虫包）：$jvmStatusText',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: KimTheme.textMuted,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              KimButton(
                                label: '重启服务',
                                variant: KimButtonVariant.secondary,
                                fontSize: 12,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 4),
                                onPressed: ctrl.restartJvm,
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 16),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 9),
                          decoration: BoxDecoration(
                            color: KimTheme.cardBg,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: KimTheme.border),
                          ),
                          child: const Text(
                            '快捷键：空格 播放/暂停 · ←/→ 快退/快进 10 秒 · ↑/↓ 音量 · E 选集 · S 功能 · F 全屏 · I 信息层 · D 调试 · Esc 返回/关闭',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: KimTheme.textMuted,
                              height: 1.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsCheckOption extends StatelessWidget {
  final bool value;
  final String label;
  final ValueChanged<bool> onChanged;

  const _SettingsCheckOption({
    required this.value,
    required this.label,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return ExcludeFocus(
      child: GestureDetector(
        onTap: () => onChanged(!value),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: Checkbox(
                  value: value,
                  onChanged: (v) => onChanged(v ?? false),
                  activeColor: KimTheme.accent,
                  side: const BorderSide(color: KimTheme.textMuted),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: const TextStyle(fontSize: 12, color: KimTheme.text),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LabeledSettingsDropdown<T> extends StatelessWidget {
  final String label;
  final T value;
  final List<KimSelectItem<T>> items;
  final ValueChanged<T?> onChanged;

  const _LabeledSettingsDropdown({
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: KimTheme.textMuted),
        ),
        const SizedBox(width: 6),
        KimDropdown<T>(
          value: value,
          items: items,
          fontSize: 12,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          onChanged: onChanged,
        ),
      ],
    );
  }
}
