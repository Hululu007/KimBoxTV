import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/modal_actions.dart';
import '../../core/updater.dart';
import '../theme.dart';
import 'common_widgets.dart';

/// Opens the release notes & one-click update dialog.
Future<void> showUpdateAvailableDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.72),
    builder: (_) => const UpdateAvailableDialog(),
  );
}

class UpdateAvailableDialog extends StatelessWidget {
  const UpdateAvailableDialog({super.key});

  @override
  Widget build(BuildContext context) => const UpdateAvailableCard();
}

class UpdateAvailableCard extends ConsumerStatefulWidget {
  final bool embeddedInWindow;
  final VoidCallback? onClose;

  const UpdateAvailableCard({
    super.key,
    this.embeddedInWindow = false,
    this.onClose,
  });

  @override
  ConsumerState<UpdateAvailableCard> createState() =>
      _UpdateAvailableCardState();
}

class _UpdateAvailableCardState extends ConsumerState<UpdateAvailableCard> {
  bool _applying = false;

  @override
  Widget build(BuildContext context) {
    final upd = ref.watch(modalStateProvider.select((s) => s.updateStatus));
    final ctrl = ref.read(modalActionsProvider);
    void closeModal() {
      if (widget.onClose != null) {
        widget.onClose!.call();
      } else {
        Navigator.of(context).pop();
      }
    }
    final latest = upd.latest;
    final version = latest?.version ?? '';
    final modeTxt = upd.mode == 'installer' ? '安装版' : '便携版';
    final sizeMb = upd.asset != null && upd.asset!.size > 0
        ? ' · 约 ${(upd.asset!.size / 1048576).round()} MB'
        : '';
    final notes = (latest?.notes.trim().isNotEmpty ?? false)
        ? latest!.notes.trim()
        : '包含问题修复与体验优化，建议更新至最新版本。';

    final String primaryLabel;
    VoidCallback? primaryAction;
    if (upd.downloading) {
      primaryLabel = '下载中 ${upd.progress}%';
      primaryAction = null;
    } else if (_applying) {
      primaryLabel = upd.mode == 'installer' ? '正在启动安装…' : '正在打开…';
      primaryAction = null;
    } else if (upd.downloaded != null) {
      primaryLabel = upd.mode == 'installer' ? '立即安装' : '打开更新目录';
      primaryAction = () async {
        setState(() => _applying = true);
        final ok = await ctrl.applyUpdate();
        if (!mounted) return;
        if (!ok) {
          setState(() => _applying = false);
          return;
        }
        if (upd.mode != 'installer') {
          setState(() => _applying = false);
          closeModal();
        }
      };
    } else {
      primaryLabel = upd.error.isNotEmpty ? '重试下载' : '立即更新';
      primaryAction = upd.hasUpdate ? () => ctrl.startUpdateDownload() : null;
    }

    final cardBody = ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: widget.embeddedInWindow ? double.infinity : 560,
        maxHeight: widget.embeddedInWindow ? double.infinity : 540,
      ),
      child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: KimTheme.cyan.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.system_update_rounded,
                      size: 20,
                      color: KimTheme.cyan,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          version.isNotEmpty ? '发现新版本 v$version' : '发现新版本',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '当前 v${upd.current}（$modeTxt）$sizeMb',
                          style: const TextStyle(
                            fontSize: 12,
                            color: KimTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  KimButton(
                    variant: KimButtonVariant.ghost,
                    tooltip: '关闭',
                    padding: const EdgeInsets.all(6),
                    onPressed: closeModal,
                    child: const Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: KimTheme.textMuted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Text(
                '更新内容',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: KimTheme.textMuted,
                ),
              ),
              const SizedBox(height: 6),
              Flexible(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: KimTheme.cardBg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: KimTheme.border),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      notes,
                      style: const TextStyle(
                        fontSize: 13,
                        color: KimTheme.text,
                        height: 1.55,
                      ),
                    ),
                  ),
                ),
              ),
              if (upd.downloading) ...[
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: (upd.progress.clamp(0, 100)) / 100.0,
                    minHeight: 6,
                    color: KimTheme.cyan,
                    backgroundColor: KimTheme.border,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '正在下载新版本安装包… ${upd.progress}%',
                  style: const TextStyle(fontSize: 12, color: KimTheme.cyan),
                ),
              ] else if (upd.error.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: KimTheme.danger.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: KimTheme.danger.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Text(
                    '下载失败：${upd.error}',
                    style:
                        const TextStyle(fontSize: 12, color: KimTheme.danger),
                  ),
                ),
              ] else if (upd.downloaded != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: KimTheme.cyan.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: KimTheme.cyan.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Text(
                    upd.mode == 'installer'
                        ? '安装包已就绪，点击「立即安装」后将自动退出并启动安装程序（保留全部配置、收藏与历史）。'
                        : '便携包已下载到 data\\updates，点击「打开更新目录」将 zip 解压覆盖当前程序目录后重启即可（data/ 不受影响）。',
                    style: const TextStyle(fontSize: 12, color: KimTheme.text),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  KimButton(
                    label: 'GitHub 发布页 ↗',
                    variant: KimButtonVariant.ghost,
                    fontSize: 12,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    onPressed: () {
                      final url = (latest?.htmlUrl.isNotEmpty ?? false)
                          ? latest!.htmlUrl
                          : AppUpdater.releasesUrl;
                      ctrl.openExternalUrl(url);
                    },
                  ),
                  if (upd.hasUpdate &&
                      upd.downloaded == null &&
                      !upd.downloading) ...[
                    const SizedBox(width: 6),
                    KimButton(
                      label: '忽略此版本',
                      variant: KimButtonVariant.ghost,
                      fontSize: 12,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 7),
                      onPressed: () {
                        ctrl.skipUpdateVersion();
                        closeModal();
                      },
                    ),
                  ],
                  const Spacer(),
                  KimButton(
                    label: '稍后再说',
                    variant: KimButtonVariant.secondary,
                    fontSize: 13,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    onPressed: closeModal,
                  ),
                  const SizedBox(width: 8),
                  KimButton(
                    label: primaryLabel,
                    variant: KimButtonVariant.cyan,
                    fontSize: 13,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 8),
                    onPressed: primaryAction,
                  ),
                ],
              ),
            ],
          ),
        ),
      );

    if (widget.embeddedInWindow) {
      return ColoredBox(
        color: KimTheme.toolbarBg,
        child: cardBody,
      );
    }

    return Dialog(
      backgroundColor: KimTheme.toolbarBg,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: KimTheme.border),
      ),
      child: cardBody,
    );
  }
}
