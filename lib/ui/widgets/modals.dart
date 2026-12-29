import 'dart:async';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/app_controller.dart';
import '../../core/boss_key_service.dart';
import '../../core/category_filter.dart';
import '../../core/db/tvbox_db.dart';
import '../../core/models.dart';
import '../../core/updater.dart';
import '../theme.dart';
import 'common_widgets.dart';
import 'kim_focusable.dart';

Future<({String value, String value2})?> showAskTextDialog(
  BuildContext context, {
  required String title,
  required String hint,
  required String placeholder,
  String? secondPlaceholder,
  String prefill = '',
}) {
  return showDialog<({String value, String value2})>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.72),
    builder: (ctx) => _AskTextDialog(
      title: title,
      hint: hint,
      placeholder: placeholder,
      secondPlaceholder: secondPlaceholder,
      prefill: prefill,
    ),
  );
}

class _AskTextDialog extends StatefulWidget {
  final String title;
  final String hint;
  final String placeholder;
  final String? secondPlaceholder;
  final String prefill;

  const _AskTextDialog({
    required this.title,
    required this.hint,
    required this.placeholder,
    this.secondPlaceholder,
    this.prefill = '',
  });

  @override
  State<_AskTextDialog> createState() => _AskTextDialogState();
}

class _AskTextDialogState extends State<_AskTextDialog> {
  late final TextEditingController _c1;
  late final TextEditingController _c2;

  @override
  void initState() {
    super.initState();
    _c1 = TextEditingController(text: widget.prefill);
    _c2 = TextEditingController();
    if (widget.prefill.isNotEmpty) {
      _c1.selection = TextSelection(
        baseOffset: 0,
        extentOffset: widget.prefill.length,
      );
    }
  }

  @override
  void dispose() {
    _c1.dispose();
    _c2.dispose();
    super.dispose();
  }

  void _submit() {
    Navigator.of(context).pop((
      value: _c1.text.trim(),
      value2: _c2.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: KimTheme.cardBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: KimTheme.border),
      ),
      child: Container(
        width: 520,
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.title,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            if (widget.hint.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                widget.hint,
                style: const TextStyle(
                  fontSize: 12,
                  color: KimTheme.textMuted,
                  height: 1.5,
                ),
              ),
            ],
            const SizedBox(height: 10),
            _askInput(_c1, widget.placeholder, autofocus: true, onSubmit: _submit),
            if (widget.secondPlaceholder != null) ...[
              const SizedBox(height: 8),
              _askInput(_c2, widget.secondPlaceholder!, onSubmit: _submit),
            ],
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                KimButton(
                  label: '取消',
                  variant: KimButtonVariant.ghost,
                  onPressed: () => Navigator.of(context).pop(null),
                ),
                const SizedBox(width: 8),
                KimButton(
                  label: '确定',
                  variant: KimButtonVariant.primary,
                  onPressed: _submit,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _askInput(
    TextEditingController controller,
    String placeholder, {
    bool autofocus = false,
    required VoidCallback onSubmit,
  }) {
    return TextField(
      controller: controller,
      autofocus: autofocus,
      onSubmitted: (_) => onSubmit(),
      style: const TextStyle(fontSize: 13, color: KimTheme.text),
      decoration: InputDecoration(
        hintText: placeholder,
        hintStyle: const TextStyle(color: KimTheme.textMuted, fontSize: 13),
        filled: true,
        fillColor: KimTheme.inputBg,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: KimTheme.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: KimTheme.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: KimTheme.accent),
        ),
      ),
    );
  }
}

Future<bool> showKimConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = '确定',
  String cancelLabel = '取消',
  bool alertOnly = false,
}) async {
  final res = await showDialog<bool>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.72),
    builder: (ctx) => Dialog(
      backgroundColor: KimTheme.cardBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: KimTheme.border),
      ),
      child: Container(
        width: 440,
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            Text(
              message,
              style: const TextStyle(
                fontSize: 13,
                color: Color(0xFFD0D8E0),
                height: 1.55,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (!alertOnly) ...[
                  KimButton(
                    label: cancelLabel,
                    variant: KimButtonVariant.ghost,
                    onPressed: () => Navigator.of(ctx).pop(false),
                  ),
                  const SizedBox(width: 8),
                ],
                KimButton(
                  label: confirmLabel,
                  variant: KimButtonVariant.primary,
                  onPressed: () => Navigator.of(ctx).pop(true),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
  return res == true;
}

/* ==================== 配置源管理面板 ==================== */

Future<void> showConfigManagerDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.72),
    builder: (_) => const _ConfigManagerDialog(),
  );
}

class _ConfigManagerDialog extends ConsumerStatefulWidget {
  const _ConfigManagerDialog();

  @override
  ConsumerState<_ConfigManagerDialog> createState() =>
      _ConfigManagerDialogState();
}

class _ConfigManagerDialogState extends ConsumerState<_ConfigManagerDialog> {
  final Map<int, ({bool loading, String? hint, Color color})> _syncHints = {};
  late CatScanSummary _catSummary;
  late CategoryFilterStatus _catFilter;
  late ({int files, int totalBytes}) _updCache;
  Timer? _catPollTimer;

  @override
  void initState() {
    super.initState();
    _refreshLocalStats();
    if (_catSummary.running) {
      _ensureCatPollTimer();
    }
    Future.microtask(() {
      if (!mounted) return;
      ref.read(appControllerProvider.notifier).refreshUpdateStatus(force: false);
    });
  }

  void _ensureCatPollTimer({bool notifyWhenDone = false}) {
    _catPollTimer?.cancel();
    _catPollTimer =
        Timer.periodic(const Duration(milliseconds: 1000), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(_refreshLocalStats);
      if (!_catSummary.running) {
        t.cancel();
        if (notifyWhenDone) {
          ref
              .read(appControllerProvider.notifier)
              .showToast('分类扫描完成：${_catSummary.cached} 个源已缓存', 4000);
        }
        if (!ref.read(appControllerProvider).playerOpen) {
          ref.read(appControllerProvider.notifier).loadHome();
        }
      }
    });
  }

  @override
  void dispose() {
    _catPollTimer?.cancel();
    super.dispose();
  }

  void _refreshLocalStats() {
    final st = ref.read(appControllerProvider);
    _catSummary = CategoryScanner.summary(st.currentConfigId, st.sites);
    _catFilter = CategoryFilterService.status();
    _updCache = AppUpdater.cacheInfo();
  }

  Future<void> _syncOne(ConfigRecord c) async {
    setState(() {
      _syncHints[c.id] = (
        loading: true,
        hint: '正在连接远程服务器并比对站点指纹…',
        color: KimTheme.textMuted,
      );
    });
    final res = await ref.read(appControllerProvider.notifier).syncConfig(c.id);
    if (!mounted) return;
    if (res.error != null) {
      setState(() {
        _syncHints[c.id] = (
          loading: false,
          hint: '❌ 同步失败: ${res.error}',
          color: KimTheme.danger,
        );
      });
      ref
          .read(appControllerProvider.notifier)
          .showToast('❌ 同步失败: ${res.error}', 4000);
    } else if (res.hasChanged) {
      final diffText = res.diffCount > 0
          ? '（新增 ${res.diffCount} 站，共 ${res.siteCount} 站）'
          : '（站点已变更，共 ${res.siteCount} 站）';
      setState(() {
        _syncHints[c.id] = (
          loading: false,
          hint: '✨ 已更新至最新$diffText',
          color: const Color(0xFF4ADE80),
        );
        _refreshLocalStats();
      });
      if (_catSummary.running) {
        _ensureCatPollTimer();
      }
      ref
          .read(appControllerProvider.notifier)
          .showToast('✨ 「${c.displayName}」已更新至最新$diffText', 3200);
    } else {
      setState(() {
        _syncHints[c.id] = (
          loading: false,
          hint: '✅ 已是最新版本（共 ${res.siteCount} 站，暂无更新）',
          color: const Color(0xFF38BDF8),
        );
      });
      ref
          .read(appControllerProvider.notifier)
          .showToast('✅ 「${c.displayName}」已是最新版本（共 ${res.siteCount} 站，暂无更新）', 2600);
    }
  }

  Future<void> _startCatScan(String mode) async {
    final st = ref.read(appControllerProvider);
    if (st.currentConfigId == null) return;
    if (mode == 'all') {
      final ok = await showKimConfirmDialog(
        context,
        title: '全量重扫',
        message: '将重新扫描全部直连源的分类（可能耗时几分钟，期间可继续使用）。继续？',
      );
      if (!ok || !mounted) return;
    }
    ref.read(appControllerProvider.notifier).startCatScan(mode);
    ref.read(appControllerProvider.notifier).showToast(
          mode == 'missing'
              ? '开始补扫新源（没有记录的分类）'
              : '开始全量重扫（可继续使用，扫完自动更新标签）',
          4000,
        );
    setState(_refreshLocalStats);
    _ensureCatPollTimer(notifyWhenDone: true);
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(appControllerProvider);
    final ctrl = ref.read(appControllerProvider.notifier);
    final upd = st.updateStatus;
    final modeTxt = upd.mode == 'installer' ? '安装版' : '便携版';
    final curTxt = '当前 v${upd.current}（$modeTxt）';
    final showSkip =
        upd.hasUpdate && upd.downloaded == null && !upd.downloading;

    String updStatusLine;
    String updBtnLabel;
    bool updHighlight = false;
    String updProgressSuffix = '';

    if (upd.downloading) {
      updStatusLine = '$curTxt｜正在下载 ${upd.progress}%';
      updBtnLabel = '下载中…';
    } else if (upd.downloaded != null) {
      updStatusLine = '$curTxt｜新版本 v${upd.latest?.version ?? ''} 已下载';
      updBtnLabel = upd.mode == 'installer' ? '立即更新（弹出安装程序）' : '打开下载文件夹';
      updHighlight = true;
    } else if (upd.hasUpdate && upd.latest != null) {
      updStatusLine = '$curTxt → 新版本 v${upd.latest!.version}';
      updBtnLabel = '下载更新';
      updHighlight = true;
      if (upd.asset != null) {
        updProgressSuffix = '（${(upd.asset!.size / 1048576).round()} MB）';
      }
    } else {
      final tail = upd.error.isNotEmpty
          ? '｜检查失败：${upd.error}'
          : (upd.latest != null ? '｜已是最新' : '｜尚未检查');
      updStatusLine = '$curTxt$tail';
      updBtnLabel = '检查更新';
      if (upd.lastCheck > 0) {
        final t = DateTime.fromMillisecondsSinceEpoch(upd.lastCheck);
        updProgressSuffix =
            '上次检查 ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';
      }
    }

    final updMb = (_updCache.totalBytes / 1048576).round();
    final updCacheText = _updCache.files > 0
        ? '｜缓存 $updMb MB（${_updCache.files} 个包）'
        : '｜缓存 0 MB';

    final jvm = st.jvmStatus;
    final plText = jvm.preloadTotal > 0
        ? '｜预加载 ${jvm.preloadDone}/${jvm.preloadTotal}${jvm.preloadRunning ? '…' : (jvm.preloadFailed > 0 ? '（失败 ${jvm.preloadFailed}）' : '（完成）')}'
        : '';
    final jvmText = (jvm.running
            ? '运行中（端口 ${jvm.port}）'
            : (jvm.installed
                ? '未启动（首次使用虫包站源时自动启动）'
                : '运行时缺失（需 jvm/ 与 runtime/jre/）')) +
        plText;

    return Dialog(
      backgroundColor: KimTheme.cardBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: KimTheme.border),
      ),
      child: Container(
        width: 620,
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.78,
        ),
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Text(
                    '系统与配置管理',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  KimButton(
                    label: '🎮 遥控/手柄说明',
                    variant: KimButtonVariant.ghost,
                    fontSize: 13,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 6),
                    onPressed: () => showRemoteControlHelpDialog(context),
                  ),
                  const SizedBox(width: 8),
                  KimButton(
                    label: '＋ 添加',
                    variant: KimButtonVariant.ghost,
                    fontSize: 13,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 6),
                    onPressed: () async {
                      final ans = await showAskTextDialog(
                        context,
                        title: '添加配置源',
                        hint:
                            '第一行填 http/https 链接或本地文件路径（自动识别无后缀 / .json / .txt / Base64）；第二行可自定义名称（首页显示用，可留空）',
                        placeholder: 'https://example.com/tvbox 或本地路径',
                        secondPlaceholder: '自定义名称（可选，例如：我的源）',
                      );
                      if (ans != null && ans.value.isNotEmpty) {
                        await ctrl.addConfig(ans.value, ans.value2);
                      }
                    },
                  ),
                  const SizedBox(width: 8),
                  KimButton(
                    label: '关闭',
                    variant: KimButtonVariant.ghost,
                    fontSize: 13,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 6),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                '点「启用」切换到该配置源，点「删除」只删除这一条（不影响收藏与历史）。',
                style: TextStyle(fontSize: 12, color: KimTheme.textMuted),
              ),
              const SizedBox(height: 10),
              if (st.configs.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    '还没有配置源，点右上角「＋ 添加」。',
                    style: TextStyle(fontSize: 12, color: KimTheme.textMuted),
                  ),
                )
              else
                ...st.configs.map((c) {
                  final isCurrent = st.currentConfigId == c.id;
                  final hint = _syncHints[c.id];
                  return Container(
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    decoration: const BoxDecoration(
                      border:
                          Border(bottom: BorderSide(color: KimTheme.border)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                c.name.isNotEmpty ? c.name : c.url,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                c.url,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: KimTheme.textMuted,
                                ),
                              ),
                              if (hint != null && hint.hint != null) ...[
                                const SizedBox(height: 3),
                                Text(
                                  hint.hint!,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: hint.color,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        if (isCurrent)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFF16291A),
                              borderRadius: BorderRadius.circular(4),
                              border:
                                  Border.all(color: const Color(0xFF2E5D33)),
                            ),
                            child: const Text(
                              '当前使用',
                              style: TextStyle(
                                fontSize: 11,
                                color: KimTheme.green,
                              ),
                            ),
                          )
                        else
                          KimButton(
                            label: '启用',
                            variant: KimButtonVariant.secondary,
                            fontSize: 12,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 11, vertical: 5),
                            onPressed: () => ctrl.activateConfig(c.id),
                          ),
                        const SizedBox(width: 8),
                        KimButton(
                          label: hint?.loading == true ? '检测中…' : '🔄 同步',
                          variant: KimButtonVariant.secondary,
                          fontSize: 12,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 11, vertical: 5),
                          onPressed:
                              hint?.loading == true ? null : () => _syncOne(c),
                        ),
                        const SizedBox(width: 8),
                        KimButton(
                          label: '改名',
                          variant: KimButtonVariant.secondary,
                          fontSize: 12,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 11, vertical: 5),
                          onPressed: () async {
                            final ans = await showAskTextDialog(
                              context,
                              title: '重命名配置源',
                              hint: '这个名字会显示在顶部下拉里，可用中文',
                              placeholder: '新的名称',
                              prefill: c.name,
                            );
                            if (ans != null && ans.value.isNotEmpty) {
                              ctrl.renameConfig(c.id, ans.value);
                            }
                          },
                        ),
                        const SizedBox(width: 8),
                        KimButton(
                          label: '删除',
                          variant: KimButtonVariant.ghost,
                          fontSize: 12,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 11, vertical: 5),
                          onPressed: () async {
                            final ok = await showKimConfirmDialog(
                              context,
                              title: '删除配置源',
                              message:
                                  '确定删除配置源「${c.name.isNotEmpty ? c.name : c.url}」吗？\n（不会删除收藏和播放历史）',
                            );
                            if (ok) await ctrl.deleteConfig(c.id);
                          },
                        ),
                      ],
                    ),
                  );
                }),
              const SizedBox(height: 14),
              // 版本更新
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '版本更新：$updStatusLine',
                    style: const TextStyle(
                        fontSize: 12, color: KimTheme.textMuted),
                  ),
                  KimButton(
                    label: updBtnLabel,
                    variant: updHighlight
                        ? KimButtonVariant.cyan
                        : KimButtonVariant.ghost,
                    fontSize: 12,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 5),
                    onPressed: upd.downloading
                        ? null
                        : () async {
                            if (upd.downloaded != null) {
                              final ok = await showKimConfirmDialog(
                                context,
                                title: '应用更新',
                                message: upd.mode == 'installer'
                                    ? '点「确定」后会退出程序并弹出安装程序（能看到安装进度），装完自动启动新版本；配置/收藏/历史都会保留。继续？'
                                    : '便携版不会自动覆盖：点「确定」打开下载文件夹，把 zip 解压覆盖当前程序目录后重新打开即可（data/ 不受影响）。继续？',
                              );
                              if (ok) await ctrl.applyUpdate();
                            } else if (upd.hasUpdate) {
                              await ctrl.startUpdateDownload();
                            } else {
                              ctrl.showToast('正在检查更新…', 2000);
                              final fresh =
                                  await ctrl.refreshUpdateStatus(force: true);
                              ctrl.showToast(
                                fresh.hasUpdate
                                    ? '发现新版本 v${fresh.latest?.version ?? ''}'
                                    : (fresh.error.isNotEmpty
                                        ? '检查失败：${fresh.error}'
                                        : '已是最新版本'),
                                3500,
                              );
                            }
                          },
                  ),
                  if (showSkip)
                    KimButton(
                      label: '忽略此版本',
                      variant: KimButtonVariant.ghost,
                      fontSize: 12,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      onPressed: ctrl.skipUpdateVersion,
                    ),
                  KimButton(
                    label: 'GitHub 发布页 ↗',
                    variant: KimButtonVariant.ghost,
                    fontSize: 12,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 5),
                    onPressed: () {
                      launchUrl(Uri.parse(AppUpdater.releasesUrl),
                          mode: LaunchMode.externalApplication);
                    },
                  ),
                  KimButton(
                    label: '清理更新缓存',
                    variant: KimButtonVariant.ghost,
                    fontSize: 12,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 5),
                    onPressed: () {
                      ctrl.cleanUpdateCache();
                      setState(_refreshLocalStats);
                    },
                  ),
                  KimButton(
                    label: st.updatePopupEnabled ? '弹窗提醒：开启' : '弹窗提醒：关闭',
                    variant: st.updatePopupEnabled
                        ? KimButtonVariant.cyan
                        : KimButtonVariant.ghost,
                    fontSize: 12,
                    tooltip: '发现新版本时自动弹出更新提示框（默认开启）',
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 5),
                    onPressed: () =>
                        ctrl.setUpdatePopupEnabled(!st.updatePopupEnabled),
                  ),
                  Text(
                    '$updCacheText $updProgressSuffix',
                    style: const TextStyle(
                        fontSize: 12, color: KimTheme.textMuted),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              // 分类扫描
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '分类扫描：${_catSummary.running ? '扫描中 ${_catSummary.scanned}/${_catSummary.total}${_catSummary.current.isNotEmpty ? '（${_catSummary.current}）' : ''}' : '已缓存 ${_catSummary.cached}/${_catSummary.cms} 个直连源'}',
                    style: const TextStyle(
                        fontSize: 12, color: KimTheme.textMuted),
                  ),
                  KimButton(
                    label: '只扫新源',
                    variant: KimButtonVariant.ghost,
                    fontSize: 12,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 5),
                    onPressed: _catSummary.running
                        ? null
                        : () => _startCatScan('missing'),
                  ),
                  KimButton(
                    label: _catSummary.running ? '扫描中…' : '全量重扫',
                    variant: KimButtonVariant.ghost,
                    fontSize: 12,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 5),
                    onPressed: _catSummary.running
                        ? null
                        : () => _startCatScan('all'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // 站源服务 (JVM)
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '站源服务（JVM 虫包）：$jvmText',
                    style: const TextStyle(
                        fontSize: 12, color: KimTheme.textMuted),
                  ),
                  KimButton(
                    label: '重启服务',
                    variant: KimButtonVariant.ghost,
                    fontSize: 12,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 5),
                    onPressed: ctrl.restartJvm,
                  ),
                  const Text(
                    '虫包首次加载 10~20 秒，之后走缓存',
                    style: TextStyle(fontSize: 12, color: KimTheme.textMuted),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // 播放设置
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    '播放设置：',
                    style: TextStyle(fontSize: 12, color: KimTheme.textMuted),
                  ),
                  KimButton(
                    label: '信息',
                    variant: st.clickPlayMode == 'info'
                        ? KimButtonVariant.cyan
                        : KimButtonVariant.ghost,
                    fontSize: 12,
                    tooltip: '点击影片先弹出简介与选集弹窗（默认）',
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 5),
                    onPressed: () => ctrl.setClickPlayMode('info'),
                  ),
                  KimButton(
                    label: '直接播放',
                    variant: st.clickPlayMode == 'direct'
                        ? KimButtonVariant.cyan
                        : KimButtonVariant.ghost,
                    fontSize: 12,
                    tooltip: '点击影片跳过详情弹窗直接进入播放',
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 5),
                    onPressed: () => ctrl.setClickPlayMode('direct'),
                  ),
                  Text(
                    st.clickPlayMode == 'info'
                        ? '点击影片先看简介选集（历史列表始终直接续播）'
                        : '点击影片直接进入播放',
                    style: const TextStyle(
                        fontSize: 12, color: KimTheme.textMuted),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // 启动窗口全屏选项
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    '启动窗口：',
                    style: TextStyle(fontSize: 12, color: KimTheme.textMuted),
                  ),
                  KimFocusable(
                    borderRadius: 6,
                    onActivate: () =>
                        ctrl.setLaunchFullscreen(!st.launchFullscreen),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () =>
                          ctrl.setLaunchFullscreen(!st.launchFullscreen),
                      child: MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 4, vertical: 2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ExcludeFocus(
                                child: SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: Checkbox(
                                    value: st.launchFullscreen,
                                    onChanged: (v) =>
                                        ctrl.setLaunchFullscreen(v ?? false),
                                    activeColor: KimTheme.accent,
                                    side: const BorderSide(
                                        color: KimTheme.textMuted),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Text(
                                '程序启动全屏',
                                style: TextStyle(
                                    fontSize: 12, color: KimTheme.text),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const Text(
                    '勾选后每次打开软件自动进入全屏显示（按 F11 或 Esc 可随时退出）',
                    style: TextStyle(fontSize: 12, color: KimTheme.textMuted),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // 豆瓣热播入口开关
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    '豆瓣热播：',
                    style: TextStyle(fontSize: 12, color: KimTheme.textMuted),
                  ),
                  KimButton(
                    label: st.doubanHotEnabled ? '开启（默认）' : '已关闭',
                    variant: st.doubanHotEnabled
                        ? KimButtonVariant.cyan
                        : KimButtonVariant.ghost,
                    fontSize: 12,
                    tooltip: '是否在站点下拉首位提供「豆瓣热播」并在未设默认站时自动进入（默认开启）',
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 5),
                    onPressed: () =>
                        ctrl.setDoubanHotEnabled(!st.doubanHotEnabled),
                  ),
                  Text(
                    st.doubanHotEnabled
                        ? '站点下拉首位显示「豆瓣热播」，未设默认站点时自动进入'
                        : '已隐藏「豆瓣热播」，启动时使用默认或首个可用站点',
                    style: const TextStyle(
                        fontSize: 12, color: KimTheme.textMuted),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // 海报缓存自动清理：保留天数
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    '海报保留：',
                    style: TextStyle(fontSize: 12, color: KimTheme.textMuted),
                  ),
                  for (final preset in const [
                    (7, '7天'),
                    (15, '15天'),
                    (30, '30天'),
                    (90, '90天'),
                    (0, '不限'),
                  ])
                    KimButton(
                      label: preset.$2,
                      variant: st.posterCacheMaxDays == preset.$1
                          ? KimButtonVariant.cyan
                          : KimButtonVariant.ghost,
                      fontSize: 12,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      onPressed: () => ctrl.setPosterCacheMaxDays(preset.$1),
                    ),
                  KimButton(
                    label: const {0, 7, 15, 30, 90}
                            .contains(st.posterCacheMaxDays)
                        ? '自定义'
                        : '自定义(${st.posterCacheMaxDays}天)',
                    variant: const {0, 7, 15, 30, 90}
                            .contains(st.posterCacheMaxDays)
                        ? KimButtonVariant.ghost
                        : KimButtonVariant.cyan,
                    fontSize: 12,
                    tooltip: '自定义本地海报缓存保留天数（0 表示不按天数清理）',
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 5),
                    onPressed: () async {
                      final ans = await showAskTextDialog(
                        context,
                        title: '自定义海报保留天数',
                        hint: '输入保留天数（1～3650 天，输入 0 表示不按天数清理）',
                        placeholder: '例如 45',
                        prefill: '${st.posterCacheMaxDays}',
                      );
                      if (ans == null || !context.mounted) return;
                      final parsed = int.tryParse(ans.value.trim());
                      if (parsed == null || parsed < 0 || parsed > 3650) {
                        ctrl.showToast('请输入 0～3650 的整数天数', 2600);
                        return;
                      }
                      await ctrl.setPosterCacheMaxDays(parsed);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // 海报缓存自动清理：容量上限
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    '海报上限：',
                    style: TextStyle(fontSize: 12, color: KimTheme.textMuted),
                  ),
                  for (final preset in const [
                    (200, '200MB'),
                    (500, '500MB'),
                    (1024, '1GB'),
                    (2048, '2GB'),
                    (0, '不限'),
                  ])
                    KimButton(
                      label: preset.$2,
                      variant: st.posterCacheMaxMb == preset.$1
                          ? KimButtonVariant.cyan
                          : KimButtonVariant.ghost,
                      fontSize: 12,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      onPressed: () => ctrl.setPosterCacheMaxMb(preset.$1),
                    ),
                  KimButton(
                    label: const {0, 200, 500, 1024, 2048}
                            .contains(st.posterCacheMaxMb)
                        ? '自定义'
                        : '自定义(${st.posterCacheMaxMb}MB)',
                    variant: const {0, 200, 500, 1024, 2048}
                            .contains(st.posterCacheMaxMb)
                        ? KimButtonVariant.ghost
                        : KimButtonVariant.cyan,
                    fontSize: 12,
                    tooltip: '自定义本地海报磁盘容量上限（50～51200 MB，或 0 表示不限）',
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 5),
                    onPressed: () async {
                      final ans = await showAskTextDialog(
                        context,
                        title: '自定义海报缓存上限 (MB)',
                        hint: '输入磁盘上限（50～51200 MB，或输入 0 表示不限容量）',
                        placeholder: '例如 800',
                        prefill: '${st.posterCacheMaxMb}',
                      );
                      if (ans == null || !context.mounted) return;
                      final parsed = int.tryParse(ans.value.trim());
                      if (parsed == null ||
                          (parsed != 0 && (parsed < 50 || parsed > 51200))) {
                        ctrl.showToast('请输入 0 或 50～51200 的整数 MB', 2600);
                        return;
                      }
                      await ctrl.setPosterCacheMaxMb(parsed);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.only(top: 12),
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: KimTheme.border)),
                ),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text(
                      '系统工具：',
                      style: TextStyle(fontSize: 12, color: KimTheme.textMuted),
                    ),
                    KimButton(
                      label: '备份',
                      variant: KimButtonVariant.secondary,
                      fontSize: 12,
                      tooltip: '备份与还原',
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      onPressed: () => showBackupPanelDialog(context),
                    ),
                    KimButton(
                      label: '清理缓存',
                      variant: KimButtonVariant.secondary,
                      fontSize: 12,
                      tooltip: '清理本地海报图片与临时缓存（不影响收藏与历史）',
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      onPressed: () async {
                        final info = ctrl.getAppCacheInfo();
                        final locText =
                            info.path.isNotEmpty ? info.path : r'data\cache';
                        final daysDesc = st.posterCacheMaxDays == 0
                            ? '不限天数'
                            : '${st.posterCacheMaxDays} 天';
                        final mbDesc = st.posterCacheMaxMb == 0
                            ? '不限大小'
                            : (st.posterCacheMaxMb >= 1024 &&
                                    st.posterCacheMaxMb % 1024 == 0
                                ? '${st.posterCacheMaxMb ~/ 1024} GB'
                                : '${st.posterCacheMaxMb} MB');
                        final ok = await showKimConfirmDialog(
                          context,
                          title: '清理缓存',
                          message:
                              '检测到当前图片与运行缓存：${info.sizeMB} MB。\n\n• 存放位置：$locText\n• 自动策略：$daysDesc / $mbDesc\n• 说明：将清理本地海报磁盘缓存、豆瓣兜底快照、分类快照及内存图片缓存（及旧版遗留缓存），绝不影响您的配置源、收藏和播放历史。\n\n确定要立即清理缓存吗？',
                        );
                        if (ok && context.mounted) {
                          final freed = ctrl.cleanAppCacheNow();
                          await showKimConfirmDialog(
                            context,
                            title: '清理完成',
                            message: '缓存清理完成！已释放约 $freed MB 磁盘空间。',
                            alertOnly: true,
                          );
                        }
                      },
                    ),
                    KimButton(
                      label: st.bossKeyRegistered
                          ? '🐟 摸鱼键 (${st.bossKeyShortcut})'
                          : '⚠️ 摸鱼键冲突 (${st.bossKeyShortcut})',
                      variant: KimButtonVariant.secondary,
                      fontSize: 12,
                      tooltip: st.bossKeyRegistered
                          ? '摸鱼快捷键: ${st.bossKeyShortcut} (点击设置)'
                          : '快捷键 ${st.bossKeyShortcut} 已被占用，当前暂未生效，点击更换',
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      onPressed: () => showBossKeyDialog(context),
                    ),
                    KimButton(
                      label: '分类过滤',
                      variant: KimButtonVariant.secondary,
                      fontSize: 12,
                      tooltip:
                          '当前 ${_catFilter.blockCount} 条屏蔽关键字（仅 API 站点生效，点击可视化管理）',
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      onPressed: () async {
                        final saved = await showCategoryFilterDialog(context);
                        if (saved == true && mounted) {
                          setState(_refreshLocalStats);
                        }
                      },
                    ),
                    KimButton(
                      label: '初始化',
                      variant: KimButtonVariant.ghost,
                      fontSize: 12,
                      tooltip: '初始化：清空所有配置源、收藏与历史',
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      onPressed: () async {
                        final ok = await showKimConfirmDialog(
                          context,
                          title: '初始化',
                          message:
                              '初始化将清空：\n· 所有配置源\n· 所有收藏\n· 所有播放历史\n\n确定继续吗？',
                        );
                        if (ok) {
                          ctrl.resetAll();
                          if (context.mounted) Navigator.of(context).pop();
                        }
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/* ==================== 分类过滤关键字管理弹窗 ==================== */

Future<bool?> showCategoryFilterDialog(BuildContext context) {
  return showDialog<bool>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.72),
    builder: (_) => const _CategoryFilterDialog(),
  );
}

class _CategoryFilterDialog extends ConsumerStatefulWidget {
  const _CategoryFilterDialog();

  @override
  ConsumerState<_CategoryFilterDialog> createState() =>
      _CategoryFilterDialogState();
}

class _CategoryFilterDialogState extends ConsumerState<_CategoryFilterDialog> {
  final TextEditingController _inputCtrl = TextEditingController();
  late List<String> _draft;

  @override
  void initState() {
    super.initState();
    _draft = List<String>.from(CategoryFilterService.load(force: true).block);
  }

  @override
  void dispose() {
    _inputCtrl.dispose();
    super.dispose();
  }

  void _addFromInput() {
    final raw = _inputCtrl.text.trim();
    if (raw.isEmpty) return;
    final parts = raw
        .split(RegExp(r'[,，、\r\n]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty);
    final existing = _draft
        .map((e) => e.replaceAll(RegExp(r'\s+'), '').toLowerCase())
        .toSet();
    var added = 0;
    setState(() {
      for (final p in parts) {
        final key = p.replaceAll(RegExp(r'\s+'), '').toLowerCase();
        if (existing.add(key)) {
          _draft.add(p);
          added++;
        }
      }
      _inputCtrl.clear();
    });
    if (added == 0) {
      ref.read(appControllerProvider.notifier).showToast('该关键字已在过滤名单中', 1800);
    }
  }

  void _removeAt(int index) {
    setState(() => _draft.removeAt(index));
  }

  void _clearAll() {
    setState(() => _draft.clear());
  }

  void _restoreDefault() {
    setState(() {
      _draft = List<String>.from(CategoryFilterService.defaultBlock);
    });
  }

  void _save() {
    final st = CategoryFilterService.saveBlockList(_draft);
    final ctrl = ref.read(appControllerProvider.notifier);
    if (!st.ok) {
      ctrl.showToast(st.error ?? '保存分类过滤失败', 3500);
      return;
    }
    ctrl.showToast('已保存 ${st.blockCount} 条分类过滤规则', 2500);
    ctrl.loadHome();
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: KimTheme.cardBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: KimTheme.border),
      ),
      child: Container(
        width: 600,
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  '分类过滤关键字管理',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () => Navigator.of(context).pop(false),
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(Icons.close, size: 18, color: KimTheme.textMuted),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'CMS/JSON 站点的分类名称只要包含以下任一关键字（忽略大小写与空格），将被自动隐藏。您可点击标签右上角「×」单独删除、清空或恢复系统默认。Spider 虫包站一律不过滤。',
              style: TextStyle(
                fontSize: 12,
                color: KimTheme.textMuted,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _inputCtrl,
                    onSubmitted: (_) => _addFromInput(),
                    style: const TextStyle(fontSize: 13, color: KimTheme.text),
                    decoration: InputDecoration(
                      hintText: '输入要屏蔽的分类关键字（如：少儿、综艺，多个可用逗号分隔）',
                      hintStyle: const TextStyle(
                          color: KimTheme.textMuted, fontSize: 12),
                      filled: true,
                      fillColor: KimTheme.inputBg,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 11),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(color: KimTheme.border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(color: KimTheme.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(color: KimTheme.accent),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                KimButton(
                  label: '＋ 添加',
                  variant: KimButtonVariant.secondary,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  onPressed: _addFromInput,
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Text(
                  '生效中的过滤名单 (${_draft.length} 个)',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: KimTheme.text,
                  ),
                ),
                const Spacer(),
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: _draft.isEmpty ? null : _clearAll,
                    child: Text(
                      '🗑 清空全部',
                      style: TextStyle(
                        fontSize: 12,
                        color: _draft.isEmpty
                            ? KimTheme.textMuted
                            : KimTheme.starGold,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              height: 220,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: KimTheme.inputBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: KimTheme.border),
              ),
              child: _draft.isEmpty
                  ? const Center(
                      child: Text(
                        '当前无过滤关键字（将显示 API 站点的全部分类）',
                        style:
                            TextStyle(fontSize: 12, color: KimTheme.textMuted),
                      ),
                    )
                  : SingleChildScrollView(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (var i = 0; i < _draft.length; i++)
                            _FilterKeywordChip(
                              label: _draft[i],
                              onRemove: () => _removeAt(i),
                            ),
                        ],
                      ),
                    ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: _restoreDefault,
                    child: Text(
                      '↺ 恢复系统默认 (${CategoryFilterService.defaultBlock.length} 个)',
                      style: const TextStyle(
                        fontSize: 12,
                        color: KimTheme.starGold,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const Spacer(),
                KimButton(
                  label: '取消',
                  variant: KimButtonVariant.ghost,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  onPressed: () => Navigator.of(context).pop(false),
                ),
                const SizedBox(width: 8),
                KimButton(
                  label: '保存',
                  variant: KimButtonVariant.primary,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  onPressed: _save,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterKeywordChip extends StatefulWidget {
  final String label;
  final VoidCallback onRemove;

  const _FilterKeywordChip({
    required this.label,
    required this.onRemove,
  });

  @override
  State<_FilterKeywordChip> createState() => _FilterKeywordChipState();
}

class _FilterKeywordChipState extends State<_FilterKeywordChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return KimFocusable(
      borderRadius: 6,
      onActivate: widget.onRemove,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onRemove,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: _hovered
                  ? const Color(0xFF28303B)
                  : const Color(0xFF1A2028),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: _hovered
                    ? const Color(0xFF566375)
                    : const Color(0xFF39424E),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.label,
                  style: const TextStyle(fontSize: 12, color: Colors.white),
                ),
                const SizedBox(width: 6),
                const Icon(Icons.close, size: 13, color: KimTheme.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/* ==================== 遥控器与手柄操作说明 ==================== */

Future<void> showRemoteControlHelpDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.72),
    builder: (ctx) => FocusScope(
      autofocus: true,
      child: Dialog(
        backgroundColor: KimTheme.toolbarBg,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: KimTheme.border),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1060, maxHeight: 680),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.sports_esports_rounded,
                      size: 20,
                      color: KimTheme.cyan,
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      '遥控器与手柄操作说明',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        '兼容蓝牙/2.4G 遥控器与 Xbox/XInput 手柄 · 按方向键自动亮框、动鼠标自动隐藏 · 仅前台响应不误触',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: KimTheme.textMuted,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    KimButton(
                      label: '关闭',
                      variant: KimButtonVariant.ghost,
                      fontSize: 13,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      onPressed: () => Navigator.of(ctx).maybePop(),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: SingleChildScrollView(
                    child: LayoutBuilder(
                      builder: (_, constraints) {
                        final leftCol = Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _buildRemoteHelpSection(
                              title: '🏠 全局浏览与搜索',
                              rows: const [
                                ('方向键 / 左摇杆', '移动焦点并自动滚动居中（分类/筛选/海报/详情/弹窗）'),
                                ('确认 / A', '打开详情、选集播放或触发当前高亮按钮'),
                                ('返回 / B / Esc', '关闭弹窗；首页退出搜索或回到顶部'),
                                ('搜索框按确认', '呼出首拼虚拟键盘（右栏实时联想；X 退格 / Y 清空 / Start 搜索）'),
                              ],
                            ),
                            const SizedBox(height: 10),
                            _buildRemoteHelpSection(
                              title: '🎬 播放页直觉播控（窗口 & 全屏）',
                              rows: const [
                                ('点开即全屏', '遥控器/手柄点开自动全屏；鼠标点开保持窗口'),
                                ('← / →', '快退 / 快进 10 秒（长按连续快进退）'),
                                ('确认 / A', '暂停 / 继续播放'),
                                ('↑', '一键切换全屏 / 窗口'),
                                ('↓', '立即唤醒并进入底部控制条按钮导航'),
                                ('返回 / B', '关闭菜单 / 直接退出播放返回首页'),
                                ('音量调节', '手柄右摇杆（上下）或遥控器自带音量键'),
                              ],
                            ),
                          ],
                        );
                        final rightCol = Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _buildRemoteHelpSection(
                              title: '🎛️ 底部控制条导航（播放中按「↓」进入）',
                              rows: const [
                                ('← / →', '按从左到右顺序依次切换控制条全部按钮'),
                                ('确认 / A', '触发高亮按钮（聚焦「倍速 / 画面比例」按确认循环切换）'),
                                ('↑ / 返回 / B', '退出控制条导航，回到直觉播控'),
                              ],
                            ),
                            const SizedBox(height: 10),
                            _buildRemoteHelpSection(
                              title: '🎮 Xbox / XInput 手柄一键直达（播放中随时生效）',
                              rows: const [
                                ('X / 菜单键', '打开 / 关闭选集弹窗'),
                                ('Y', '打开 / 关闭播放设置弹窗'),
                                ('LB / RB', '上一集 / 下一集'),
                                ('LT / RT', '快退 / 快进 30 秒'),
                                ('Start', '一键切换全屏 / 窗口'),
                                ('Back / View', '开关右上角 OSD 信息与时间'),
                                ('右摇杆上下', '调节播放器音量'),
                              ],
                            ),
                          ],
                        );
                        if (constraints.maxWidth >= 760) {
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: leftCol),
                              const SizedBox(width: 12),
                              Expanded(child: rightCol),
                            ],
                          );
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            leftCol,
                            const SizedBox(height: 10),
                            rightCol,
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

Widget _buildRemoteHelpSection({
  required String title,
  required List<(String, String)> rows,
}) {
  return Container(
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
    decoration: BoxDecoration(
      color: KimTheme.cardBg,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: KimTheme.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: KimTheme.cyanLight,
          ),
        ),
        const SizedBox(height: 6),
        ...rows.map(
          (r) => Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 112,
                  child: Text(
                    r.$1,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: KimTheme.text,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    r.$2,
                    style: const TextStyle(
                      fontSize: 12,
                      color: KimTheme.textMuted,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

/* ==================== 备份与还原面板 ==================== */

Future<void> showBackupPanelDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.72),
    builder: (_) => const _BackupDialog(),
  );
}

class _BackupDialog extends ConsumerStatefulWidget {
  const _BackupDialog();

  @override
  ConsumerState<_BackupDialog> createState() => _BackupDialogState();
}

class _BackupDialogState extends ConsumerState<_BackupDialog> {
  late List<BackupInfo> _list;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    _list = TvboxDb.listBackups();
  }

  Future<void> _applyRestoredStats(
    AppController ctrl,
    Map<String, int> stats, {
    String title = '还原成功',
    String? prefix,
  }) async {
    final saved = TvboxDb.listConfigs();
    if (saved.isNotEmpty) {
      await ctrl.activateConfig(saved.first.id);
    } else {
      ctrl.resetAll();
    }
    if (!mounted) return;
    final summary =
        '配置源 ${stats['config']} 条 / 收藏 ${stats['favorite']} 条 / 历史 ${stats['history']} 条';
    await showKimConfirmDialog(
      context,
      title: title,
      message: prefix == null ? '还原成功！\n$summary' : '$prefix\n$summary',
      alertOnly: true,
    );
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _handleOpenBackupsDir() async {
    try {
      await TvboxDb.openBackupsDir();
    } catch (e) {
      if (!mounted) return;
      await showKimConfirmDialog(
        context,
        title: '打开目录失败',
        message: e.toString().replaceFirst('Exception: ', ''),
        alertOnly: true,
      );
    }
  }

  Future<void> _handleImportAndRestore(AppController ctrl) async {
    setState(() => _busy = true);
    try {
      final picked = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(label: 'KimBoxTV 备份文件', extensions: ['db']),
        ],
        confirmButtonText: '导入并还原',
      );
      if (picked == null || !mounted) return;
      final res = TvboxDb.importAndRestoreBackup(picked.path);
      if (mounted) setState(_reload);
      await _applyRestoredStats(
        ctrl,
        res.stats,
        title: '导入并还原成功',
        prefix: '导入并还原成功！已保存为手动备份：${res.backupName}',
      );
    } catch (e) {
      if (!mounted) return;
      await showKimConfirmDialog(
        context,
        title: '导入失败',
        message: e.toString().replaceFirst('Exception: ', ''),
        alertOnly: true,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleExportBackup(BackupInfo b, AppController ctrl) async {
    setState(() => _busy = true);
    try {
      final location = await getSaveLocation(
        suggestedName: b.name,
        acceptedTypeGroups: const [
          XTypeGroup(label: 'KimBoxTV 备份文件', extensions: ['db']),
        ],
        confirmButtonText: '导出',
      );
      if (location == null || !mounted) return;
      TvboxDb.exportBackup(b.name, location.path);
      ctrl.showToast('已导出备份文件', 2000);
    } catch (e) {
      if (!mounted) return;
      await showKimConfirmDialog(
        context,
        title: '导出失败',
        message: e.toString().replaceFirst('Exception: ', ''),
        alertOnly: true,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = ref.read(appControllerProvider.notifier);
    final autoCount = _list.where((b) => !b.manual).length;
    final manualCount = _list.where((b) => b.manual).length;

    return Dialog(
      backgroundColor: KimTheme.cardBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: KimTheme.border),
      ),
      child: Container(
        width: 640,
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.74,
        ),
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('备份与还原',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                const Spacer(),
                KimButton(
                  label: '备份目录',
                  variant: KimButtonVariant.ghost,
                  fontSize: 13,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  onPressed: _busy ? null : _handleOpenBackupsDir,
                ),
                const SizedBox(width: 8),
                KimButton(
                  label: '导入',
                  variant: KimButtonVariant.ghost,
                  fontSize: 13,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  onPressed:
                      _busy ? null : () => _handleImportAndRestore(ctrl),
                ),
                const SizedBox(width: 8),
                KimButton(
                  label: '＋ 新建备份',
                  variant: KimButtonVariant.ghost,
                  fontSize: 13,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  onPressed: _busy
                      ? null
                      : () async {
                          final r = TvboxDb.backup('manual');
                          if (r.error != null) {
                            await showKimConfirmDialog(context,
                                title: '备份失败',
                                message: r.error!,
                                alertOnly: true);
                          } else if (r.skipped) {
                            await showKimConfirmDialog(context,
                                title: '提示',
                                message: '当前数据库为空（没有配置源/收藏/历史），无需备份。',
                                alertOnly: true);
                          } else {
                            setState(_reload);
                            ctrl.showToast('已创建手动备份', 2000);
                          }
                        },
                ),
                const SizedBox(width: 8),
                KimButton(
                  label: '关闭',
                  variant: KimButtonVariant.ghost,
                  fontSize: 13,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '自动备份保留最新 ${TvboxDb.autoKeep} 份（当前 $autoCount 份）；手动备份永不自动删除（当前 $manualCount 份）。',
              style: const TextStyle(fontSize: 12, color: KimTheme.textMuted),
            ),
            const SizedBox(height: 12),
            if (_list.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Text('还没有备份。',
                    style: TextStyle(fontSize: 12, color: KimTheme.textMuted)),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _list.length,
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, color: KimTheme.border),
                  itemBuilder: (_, idx) {
                    final b = _list[idx];
                    final kb = (b.size / 1024).round();
                    final t = b.time.toLocal();
                    final timeStr =
                        '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')} '
                        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  b.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '$timeStr · $kb KB',
                                  style: const TextStyle(
                                      fontSize: 11, color: KimTheme.textMuted),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          KimButton(
                            label: '导出',
                            variant: KimButtonVariant.ghost,
                            fontSize: 12,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 11, vertical: 5),
                            onPressed: _busy
                                ? null
                                : () => _handleExportBackup(b, ctrl),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: b.manual
                                  ? const Color(0xFF16291A)
                                  : KimTheme.toolbarBg,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: b.manual
                                    ? const Color(0xFF2E5D33)
                                    : KimTheme.border,
                              ),
                            ),
                            child: Text(
                              b.manual ? '手动' : '自动',
                              style: TextStyle(
                                fontSize: 11,
                                color: b.manual
                                    ? KimTheme.green
                                    : const Color(0xFF9FB3C0),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          KimButton(
                            label: '还原',
                            variant: KimButtonVariant.secondary,
                            fontSize: 12,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 11, vertical: 5),
                            onPressed: _busy
                                ? null
                                : () async {
                                    final ok = await showKimConfirmDialog(
                                      context,
                                      title: '还原备份',
                                      message:
                                          '确定用这个备份还原吗？\n\n${b.name}\n\n还原前会自动先生成一份「还原前」备份，可再回退。',
                                    );
                                    if (!ok || !mounted) return;
                                    setState(() => _busy = true);
                                    try {
                                      final stats =
                                          TvboxDb.restoreBackup(b.name);
                                      await _applyRestoredStats(ctrl, stats);
                                    } catch (e) {
                                      if (!context.mounted) return;
                                      await showKimConfirmDialog(
                                        context,
                                        title: '还原失败',
                                        message: e
                                            .toString()
                                            .replaceFirst('Exception: ', ''),
                                        alertOnly: true,
                                      );
                                    } finally {
                                      if (mounted) {
                                        setState(() => _busy = false);
                                      }
                                    }
                                  },
                          ),
                          const SizedBox(width: 8),
                          KimButton(
                            label: '删除',
                            variant: KimButtonVariant.ghost,
                            fontSize: 12,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 11, vertical: 5),
                            onPressed: _busy
                                ? null
                                : () async {
                                    final ok = await showKimConfirmDialog(
                                      context,
                                      title: '删除备份',
                                      message:
                                          '确定删除这个备份吗？此操作不可恢复。\n\n${b.name}',
                                    );
                                    if (!ok || !mounted) return;
                                    TvboxDb.deleteBackup(b.name);
                                    setState(_reload);
                                  },
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/* ==================== 摸鱼键设置面板 ==================== */

Future<void> showBossKeyDialog(BuildContext context) async {
  final container = ProviderScope.containerOf(context, listen: false);
  await BossKeyService.setEnabledTemporary(false);
  var shouldTestHide = false;
  try {
    if (context.mounted) {
      shouldTestHide = await showDialog<bool>(
            context: context,
            barrierColor: Colors.black.withValues(alpha: 0.72),
            builder: (_) => const _BossKeyDialog(),
          ) ??
          false;
    }
  } finally {
    final ok = await container
        .read(appControllerProvider.notifier)
        .ensureBossKeyRegistered();
    if (shouldTestHide && ok && BossKeyService.isRegistered) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await BossKeyService.toggle();
    }
  }
}

class _BossKeyDialog extends ConsumerStatefulWidget {
  const _BossKeyDialog();

  @override
  ConsumerState<_BossKeyDialog> createState() => _BossKeyDialogState();
}

class _BossKeyDialogState extends ConsumerState<_BossKeyDialog> {
  final FocusNode _recorderFocus = FocusNode();
  String _recorded = '';
  String _hint = '';
  Color _hintColor = KimTheme.textMuted;

  @override
  void dispose() {
    _recorderFocus.dispose();
    super.dispose();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final mods = HardwareKeyboard.instance.logicalKeysPressed;
    final hasCtrl = mods.contains(LogicalKeyboardKey.controlLeft) ||
        mods.contains(LogicalKeyboardKey.controlRight);
    final hasAlt = mods.contains(LogicalKeyboardKey.altLeft) ||
        mods.contains(LogicalKeyboardKey.altRight);
    final hasShift = mods.contains(LogicalKeyboardKey.shiftLeft) ||
        mods.contains(LogicalKeyboardKey.shiftRight);

    if (key == LogicalKeyboardKey.controlLeft ||
        key == LogicalKeyboardKey.controlRight ||
        key == LogicalKeyboardKey.altLeft ||
        key == LogicalKeyboardKey.altRight ||
        key == LogicalKeyboardKey.shiftLeft ||
        key == LogicalKeyboardKey.shiftRight ||
        key == LogicalKeyboardKey.metaLeft ||
        key == LogicalKeyboardKey.metaRight) {
      final parts = [
        if (hasCtrl) 'Ctrl',
        if (hasAlt) 'Alt',
        if (hasShift) 'Shift',
      ];
      setState(() => _recorded = '${parts.join('+')}+...');
      return KeyEventResult.handled;
    }

    var label = key.keyLabel.toUpperCase();
    if (key == LogicalKeyboardKey.space) label = 'Space';
    if (key == LogicalKeyboardKey.escape) label = 'Esc';

    final parts = [
      if (hasCtrl) 'Ctrl',
      if (hasAlt) 'Alt',
      if (hasShift) 'Shift',
    ];
    final isFn = RegExp(r'^F([1-9]|1[0-2])$').hasMatch(label);
    if (parts.isEmpty && !isFn) {
      parts.add('Alt');
      _hintColor = const Color(0xFFF59E0B);
      _hint = '单按普通字母易与日常输入冲突，已自动组合 Alt+$label';
    } else {
      _hintColor = const Color(0xFF38BDF8);
      _hint = '已捕获按键组合，请点击「保存并应用」或「立即测试隐藏」生效';
    }
    parts.add(label);
    setState(() => _recorded = parts.join('+'));
    return KeyEventResult.handled;
  }

  Future<bool> _apply(
    String shortcut, {
    bool showConflictPopup = true,
  }) async {
    final clean = shortcut.replaceAll(RegExp(r'\+\.\.\.$'), '').trim();
    if (clean.isEmpty) {
      setState(() {
        _hintColor = const Color(0xFFF59E0B);
        _hint = '请先在输入框中按下键盘组合键';
      });
      return false;
    }
    final res =
        await ref.read(appControllerProvider.notifier).updateBossKey(clean);
    if (!mounted) return res.ok;
    setState(() {
      if (res.ok) {
        _hintColor = const Color(0xFF22C55E);
        _hint = '快捷键 ${res.shortcut} 已成功保存并生效！';
      } else {
        _hintColor = const Color(0xFFEF4444);
        _hint = res.error ?? '设置失败';
      }
    });
    if (!res.ok && showConflictPopup && mounted) {
      await showKimConfirmDialog(
        context,
        title: '快捷键已被占用',
        message: res.error ?? '快捷键设置失败，请更换其他组合键。',
        alertOnly: true,
      );
    }
    return res.ok;
  }

  Future<void> _testHide(String current) async {
    final raw = _recorded.trim();
    if (raw.endsWith('+...')) {
      const msg = '请先按下完整组合键（例如 Alt+W）后再测试隐藏';
      setState(() {
        _hintColor = const Color(0xFFF59E0B);
        _hint = msg;
      });
      await showKimConfirmDialog(
        context,
        title: '按键组合未完成',
        message: msg,
        alertOnly: true,
      );
      return;
    }

    if (raw.isNotEmpty && raw != current) {
      final applied = await _apply(raw, showConflictPopup: true);
      if (!applied || !mounted) return;
    } else {
      final ok = await ref
          .read(appControllerProvider.notifier)
          .ensureBossKeyRegistered();
      if (!mounted) return;
      if (!ok) {
        setState(() {
          _hintColor = const Color(0xFFEF4444);
          _hint = BossKeyService.lastError ??
              '快捷键「$current」已被占用，暂未生效';
        });
        await showKimConfirmDialog(
          context,
          title: '无法测试隐藏',
          message:
              '当前快捷键「$current」已被系统或其他软件占用，暂未生效。\n\n为避免窗口隐藏后无法通过快捷键恢复，已阻止本次测试隐藏，请先更换为可用快捷键。',
          alertOnly: true,
        );
        return;
      }
    }

    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(appControllerProvider);
    final current = st.bossKeyShortcut;
    final hasUnsaved = _recorded.isNotEmpty &&
        !_recorded.endsWith('+...') &&
        _recorded.trim() != current;

    return Dialog(
      backgroundColor: KimTheme.cardBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: KimTheme.border),
      ),
      child: Container(
        width: 520,
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  '🐟 摸鱼键设置 (Boss Key)',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                KimButton(
                  label: '关闭',
                  variant: KimButtonVariant.ghost,
                  fontSize: 13,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              '按下全局快捷键快速隐藏窗口并自动暂停音视频；再次按下唤醒窗口（保持暂停，需手动点击播放）。',
              style: TextStyle(fontSize: 12, color: KimTheme.textMuted),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.03),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: KimTheme.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('当前全局快捷键',
                              style: TextStyle(
                                  fontWeight: FontWeight.w600, fontSize: 14)),
                          const SizedBox(height: 2),
                          Text(
                            st.bossKeyRegistered
                                ? '任意程序窗口下均有效'
                                : '已被系统或其他程序占用（未生效，请更换）',
                            style: TextStyle(
                              fontSize: 11,
                              color: st.bossKeyRegistered
                                  ? KimTheme.textMuted
                                  : const Color(0xFFEF4444),
                            ),
                          ),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 4),
                        decoration: BoxDecoration(
                          color: (st.bossKeyRegistered
                                  ? KimTheme.cyan
                                  : const Color(0xFFEF4444))
                              .withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: (st.bossKeyRegistered
                                    ? KimTheme.cyan
                                    : const Color(0xFFEF4444))
                                .withValues(alpha: 0.45),
                          ),
                        ),
                        child: Text(
                          st.bossKeyRegistered ? current : '$current (已占用)',
                          style: TextStyle(
                            color: st.bossKeyRegistered
                                ? KimTheme.cyanText
                                : const Color(0xFFFCA5A5),
                            fontFamily: 'Consolas',
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    '自定义快捷键录制（点击输入框后按下键盘组合键）：',
                    style: TextStyle(fontSize: 12, color: KimTheme.textMuted),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: Focus(
                          focusNode: _recorderFocus,
                          onKeyEvent: _handleKey,
                          child: GestureDetector(
                            onTap: () => _recorderFocus.requestFocus(),
                            child: AnimatedBuilder(
                              animation: _recorderFocus,
                              builder: (_, _) => Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 9),
                                decoration: BoxDecoration(
                                  color: KimTheme.deepBg,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: _recorderFocus.hasFocus
                                        ? KimTheme.accent
                                        : KimTheme.border,
                                  ),
                                ),
                                child: Text(
                                  _recorded.isNotEmpty
                                      ? _recorded
                                      : (_recorderFocus.hasFocus
                                          ? '请在键盘上按下组合键...'
                                          : '当前: $current，点击此处按键修改...'),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontFamily: 'Consolas',
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: _recorded.isNotEmpty
                                        ? Colors.white
                                        : KimTheme.textMuted,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      KimButton(
                        label: '保存并应用',
                        variant: hasUnsaved
                            ? KimButtonVariant.primary
                            : KimButtonVariant.secondary,
                        onPressed: () => _apply(_recorded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 18),
                    child: Text(
                      _hint,
                      style: TextStyle(fontSize: 12, color: _hintColor),
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text('快速预设：',
                      style: TextStyle(fontSize: 12, color: KimTheme.textMuted)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final p in const [
                        ('Alt+Q', 'Alt + Q (推荐默认)'),
                        ('Alt+W', 'Alt + W'),
                        ('Ctrl+Q', 'Ctrl + Q'),
                        ('Ctrl+Shift+H', 'Ctrl + Shift + H'),
                        ('F9', 'F9'),
                        ('F11', 'F11'),
                      ])
                        KimButton(
                          label: p.$2,
                          variant: KimButtonVariant.ghost,
                          fontSize: 12,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 5),
                          onPressed: () {
                            setState(() => _recorded = p.$1);
                            _apply(p.$1);
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                KimButton(
                  label: '立即测试隐藏',
                  variant: KimButtonVariant.secondary,
                  onPressed: () => _testHide(current),
                ),
                Row(
                  children: [
                    KimButton(
                      label: '恢复默认 (Alt+Q)',
                      variant: KimButtonVariant.ghost,
                      onPressed: () => _apply('Alt+Q'),
                    ),
                    const SizedBox(width: 8),
                    KimButton(
                      label: '完成',
                      variant: KimButtonVariant.ghost,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
