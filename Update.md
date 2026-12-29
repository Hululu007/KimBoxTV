# 更新记录（Update.md）

本文档遵循「发布工程与文档纪律」，**每次改动均倒序追加一条**（最新在最前），格式统一为：
`版本 / 日期 / 标题 / 背景 / 改动 / 验证 / 已知边界（或回滚方式）`。

---

## v3.18.82
- **版本**：`3.18.82`
- **日期**：`2026-12-29`
- **标题**：修复播放页打开选集/设置浮层弹窗后，遥控器按返回键穿透直接退出回主页
- **背景**：播放页中的「选集播放」「播放设置与功能」运行在独立浮层引擎（`overlay_main.dart`），与主窗口属于两个独立的 Dart Isolate；当蓝牙/2.4G 遥控器按一次返回键同时产生 `WM_KEYDOWN(VK_BROWSER_BACK)` 与 `WM_APPCOMMAND(APPCOMMAND_BROWSER_BACKWARD)` 两个消息时，第一条消息关闭浮层并把焦点交回主窗口，第二条消息在 1~10ms 后落到主窗口，因两边的 `RemoteInputService` 去重时间戳不互通，主窗口 `PlayerView` 误判为又按了一次返回键而直接退出播放返回主页。
- **改动**：
  - **原生层跨 Isolate 返回键防穿透（`windows/runner/remote_input_channel.*`、`windows/runner/native_modal_host.*`、`windows/runner/flutter_window.cpp`）**：
    - `RemoteInputHost` 新增 `SuppressBackForMs(260)`，在派发任意 `back` 动作或 `NativeModalHost::HideModal` 关闭浮层时统一抑制 260ms 内的重复 `back` 派发，彻底拦截蓝牙/2.4G 遥控器双事件穿透。
  - **播放页弹窗关闭同步标记与兜底拦截（`lib/core/remote_input_service.dart`、`lib/ui/player_view.dart`）**：
    - `RemoteInputService` 新增 `markBackConsumed()` 并将防抖窗口放宽至 260ms；`_openEpisodesModal` 与 `_openSettingsModal` 关闭瞬间立即标记返回已消费；同时在 `_modalOpen == true` 时兜底拦截 `RemoteAction.back` 仅关闭弹窗而不退出播放。
  - 同步递增版本号至 `3.18.82`（`pubspec.yaml`、`lib/main.dart`、`lib/core/app_controller.dart`、`lib/core/updater.dart`）。
- **验证**：新增 `markBackConsumed` 防穿透单测，运行 `flutter analyze --no-fatal-infos` 与全量 `flutter test` 全部通过，并完成 Windows Release 构建与实机「选集/设置弹窗按返回仅关弹窗、停留在播放页」自检。
- **已知边界 / 回滚方式**：260ms 内连续双按返回键会合并为一次（先关弹窗，间隔 >260ms 再按返回退出播放回主页）；回退本提交即可恢复。

---

## v3.18.81
- **版本**：`3.18.81`
- **日期**：`2026-12-29`
- **标题**：主窗口新增全屏显示；修复设置下拉菜单偶发黑影与退出播放放大窗口残留控制条
- **背景**：
  1. 电视大屏/遥控器浏览首页时用户希望主窗口支持一键全屏显示，且全屏首页进出播放页时保持全屏连贯性。
  2. 在全屏播放中通过遥控器修改「播放设置与功能」里的「缓冲」等下拉选项时，Flutter 内置 `PopupMenuItem.handleTap()` 无条件调用 `Navigator.pop()` 且未检查菜单路由是否仍处于激活态；若遥控器按键抖动或在菜单 200ms 退场动画期间连按确认键，会触发第二次 `Navigator.pop()` 将浮层窗口根路由 `OverlayHostPage` 弹出，导致弹窗只剩纯黑矩形与半透明遮罩卡在视频中央。
  3. 退出播放返回首页后，若最大化或调整主窗口大小，`WM_SIZE` 会调用 `NativeMpvHost::RestoreControlsIfVisible()`；由于 `HideControls()` 与 `StopPlayback()` 未同步将 `controls_layout_.visible` 置为 `false`，导致原本已隐藏的原生播放控制条被重新拉起残留在首页底部。
- **改动**：
  - **主窗口全屏显示与播放页无缝衔接（`lib/ui/widgets/window_title_bar.dart`、`lib/ui/home_view.dart`、`lib/ui/player_view.dart`、`lib/core/app_controller.dart`）**：
    - 在主窗口自定义标题栏右侧（置顶与最小化之间）新增「全屏显示 (`F11`)」按钮，支持 `F11`、手柄 `Start` 键（`RemoteAction.fullscreen`）切换全屏，全屏状态下按 `Esc` / 遥控返回键退出全屏；播放页同步兼容 `F11`。
    - 主窗口全屏时隐藏 32px 顶部窗口标题栏实现无边框大屏视图，并在首页顶栏最右侧显示可聚焦的「退出全屏」按钮，兼顾键鼠点击与遥控器导航。
    - `AppController` 记录进入播放前的全屏状态（`_wasFullscreenBeforePlayer`）：首页全屏时进出播放页自动保持全屏不跳回窗口；首页窗口态下播放页全屏后退出仍恢复窗口态。
    - 播放页全屏状态下按返回键（`Esc` / 遥控返回 / 手柄 `B`）直接退出播放返回首页（无需先退出全屏再按第二次返回），切换全屏/窗口仍由 `F` / `F11` / `↑` / 双击 / `Start` 完成。
    - 在「管理」弹窗新增可勾选的「程序启动全屏」选项（持久化键 `tvbox_launch_fullscreen`），勾选后每次启动软件自动进入全屏显示，兼顾键鼠与遥控器操作。
  - **防二次弹出根路由与防菜单重入（`lib/ui/widgets/common_widgets.dart`）**：
    - 为 `KimDropdown` 引入 `_SafePopupMenuItem`，在 `handleTap()` 中校验 `ModalRoute.of(context)?.isCurrent == true` 且 `Navigator.canPop()`，彻底杜绝退场动画期间二次 `Navigator.pop()` 弹出根页面（同时保护播放浮层与主窗口所有下拉菜单）。
    - 为 `KimDropdown` 增加 `_flutterMenuOpen` 防重入状态，避免连续触发确认键叠加弹出双层菜单路由。
  - **浮层路由清理与重绘加固（`lib/overlay_main.dart`、`windows/runner/native_modal_host.cpp`）**：
    - 为 `_OverlayApp` 绑定 `_overlayNavigatorKey`，遥控返回键优先稳定关闭顶层下拉菜单；打开或关闭浮层（含点击遮罩关闭）时自动清理残留子路由（`popUntil((r) => r.isFirst)`）。
    - 在 `NativeModalHost` 的 `WM_SIZE` 中补充 `ForceRedraw()`，确保弹窗尺寸变化后立即触发 Flutter 重绘。
  - **退出播放清理原生控制条可见状态（`windows/runner/native_mpv_host.*`、`windows/runner/flutter_window.cpp`）**：
    - 为 `NativeMpvHost::HideControls(bool clear_layout = true)` 区分显式隐藏（`hideControls` / `StopPlayback` 时同步将 `controls_layout_.visible = false`）与主窗口最小化/隐藏时的临时挂起（`clear_layout = false`），避免返回首页后放大/缩放主窗口误恢复播放控制条。
  - **修复窗口最大化误写 `window-state.json` 导致“向下还原”失效（`lib/core/boss_key_service.dart`）**：
    - `WindowStateService` 缓存最后一次正常窗口态尺寸与位置：窗口最大化保存时仅更新 `maximized: true`，不再用最大化尺寸覆盖 `width / height / x / y`；同时在 `load()` 中自动自愈旧版本已写入负边框最大化坐标（`x/y <= -4`）的 `window-state.json`，确保下次启动后「向下还原」立即可用。
  - 同步递增版本号至 `3.18.81`（`pubspec.yaml`、`lib/main.dart`、`lib/core/app_controller.dart`、`lib/core/updater.dart`）。
- **验证**：新增 `test/dropdown_remote_safety_test.dart` 与 `test/home_fullscreen_test.dart` 覆盖下拉菜单防双 pop、主窗口全屏按钮/快捷键/遥控导航及进出播放页全屏保持逻辑；运行 `flutter analyze --no-fatal-infos` 与全量 `flutter test` 全部通过，并完成 Windows Release 构建与实机操控截图自检。
- **已知边界 / 回滚方式**：主窗口全屏为会话态切换，重启后按原窗口尺寸启动；回退本提交即可恢复。

---

## v3.18.80
- **版本**：`3.18.80`
- **日期**：`2026-12-29`
- **标题**：播放控制条新增「画面比例」设置并支持持久化记忆
- **背景**：不同片源存在超宽银幕黑边、4:3 老片或拉伸变形等场景，用户希望在底部播放控制条直接切换画面比例并自动记忆偏好，下次启动或切集时无需重复设置。
- **改动**：
  - **原生底部控制条与 libmpv 画面比例支持（`windows/runner/native_controls_overlay.*`、`windows/runner/native_mpv_host.*`）**：
    - 在播放控制条倍速按钮左侧新增「画面比例」下拉胶囊按钮（显示当前模式：`适应 / 填充 / 裁剪 / 16:9 / 4:3`），鼠标点击弹出原生菜单展示 5 项（`适应`、`填充`、`裁剪`、`16:9`、`4:3`，当前生效项高亮标记），遥控器/手柄焦点导航自动纳入水平链路且按确认键可循环切换。
    - 在 `NativeMpvHost` 实现 `SetAspectMode` 与 `ApplyAspectLocked`，实时组合设置 libmpv 的 `keepaspect`、`panscan` 与 `video-aspect-override` 属性，并在初始化与切流后自动保持生效。
  - **持久化记忆与状态联动（`lib/core/app_controller.dart`、`lib/core/mpv_player_service.dart`、`lib/ui/player_view.dart`、`lib/ui/widgets/modals.dart`）**：
    - 使用本地偏好键 `tvbox_video_aspect` 持久化记忆用户选择（默认 `fit` 适应），启动时自动恢复并同步下发至 libmpv 与控制条状态；同步更新「遥控/手柄说明」中控制条确认键说明。
  - 同步递增版本号至 `3.18.80`（`pubspec.yaml`、`lib/main.dart`、`lib/core/app_controller.dart`、`lib/core/updater.dart`）。
- **验证**：新增 `test/video_aspect_test.dart` 覆盖 5 种画面比例规范化、中文标签、MethodChannel 下发、控制条状态去重及重开流自动记忆恢复；运行 `flutter analyze` 与 `flutter test` 全部通过，并完成 Windows Release 构建与实机自检。
- **已知边界 / 回滚方式**：画面比例为全局记忆设置（跨影片/跨集生效），随时可切回「适应」恢复原始比例；回退本提交即可恢复。

---

## v3.18.79
- **版本**：`3.18.79`
- **日期**：`2026-12-28`
- **标题**：遥控器/手柄操作说明弹窗改为左右双栏一屏完整展示
- **背景**：在 v3.18.78 中「🎮 遥控/手柄说明」弹窗采用单列竖排，4 个按键分区超出弹窗可视高度且在纯遥控器/手柄模式下无法滚动查看底部内容。
- **改动**：
  - **双栏一屏全显布局（`lib/ui/widgets/modals.dart`）**：将 `showRemoteControlHelpDialog` 调整为最大宽度 `1060px` 的左右双栏 2×2 卡片布局（左栏：全局浏览与搜索 + 播放页直觉播控；右栏：底部控制条导航 + Xbox/XInput 手柄一键直达），紧凑排版后无需滚动即可一屏完整查看全部按键说明（窄窗自动回落单列）。
  - 同步递增版本号至 `3.18.79`（`pubspec.yaml`、`lib/main.dart`、`lib/core/app_controller.dart`、`lib/core/updater.dart`）。
- **验证**：运行 `flutter analyze --no-fatal-infos` 与 `flutter test` 全部通过，并完成 Windows Release 构建。
- **已知边界 / 回滚方式**：窄窗口（可用宽 `< 760px`）自动回落为单列滚动；回退本提交即可恢复。

---

## v3.18.78
- **版本**：`3.18.78`
- **日期**：`2026-12-28`
- **标题**：全面兼容蓝牙/2.4G 遥控器与 Xbox/XInput 手柄无鼠标操作
- **背景**：用户将电脑接入电视后希望摆脱鼠标，直接通过蓝牙/2.4G 遥控器或游戏手柄在客厅完成选片、换源、选集与视频播控；此前仅播放页具备基础桌面键盘快捷键，首页与各弹窗缺少焦点导航与手柄输入支持，且原生播放控制栏与 Overlay 弹窗窗口尚未接入遥控器焦点。
- **改动**：
  - **Windows 原生 XInput 手柄与 `WM_APPCOMMAND` 遥控器输入层（`windows/runner/remote_input_channel.*`、`flutter_window.*`、`native_modal_host.*`、`CMakeLists.txt`）**：
    - 动态加载 `xinput1_4.dll` / `xinput9_1_0.dll`（零额外静态依赖），以 16ms 轮询 4 路手柄十字键、左/右摇杆（含防漂移死区与 380ms/110ms 长按连发）、A/B/X/Y/LB/RB/LT/RT/Start/Back 按键，并内置前台进程窗口守卫（后台玩游戏绝不误触）。
    - 拦截 `WM_APPCOMMAND`（返回、播放/暂停、上/下一曲、快进/快退），并根据 Overlay 模态窗是否激活自动在主 Flutter 引擎与 Overlay 引擎间智能路由。
  - **原生底部播放控制栏焦点导航（`windows/runner/native_controls_overlay.*`、`native_mpv_host.cpp`、`lib/core/mpv_player_service.dart`）**：
    - 为 `NativeControlsOverlay` 增加 `focused_id_` 亮青色外发光焦点框、自动 Tooltip 展示与 `FocusEnter / FocusMove / FocusActivate / FocusClear` 接口；通过遥控器/手柄激活倍速按钮时自动循环切换 `0.5x ~ 2.0x` 倍速，鼠标移动时自动清除焦点环。
  - **统一输入服务、无感键鼠切换与全界面焦点适配（`lib/core/remote_input_service.dart`、`lib/ui/widgets/kim_focusable.dart`、`main.dart`、`overlay_main.dart`、`common_widgets.dart`、`home_view.dart`、`vod_detail_dialog.dart`、`player_settings_dialog.dart`、`modals.dart`）**：
    - 实现键鼠无感切换：按下方向键、遥控器或手柄时自动亮起 `KimTheme.cyan` 焦点框并平滑滚动居中，真实鼠标移动（>4px）或点击时自动隐藏，零桌面视觉干扰。
    - 全面适配 `KimButton`、`KimDropdown`、首页分类/筛选/海报网格（获焦 1.03x 微缩放）、详情跨站换源/线路/剧集网格、播放设置复选框及次级弹窗；遥控器/手柄聚焦搜索框按确认自动呼出应用内「遥控器搜索键盘」（左侧 6×6 首拼/数字键盘 + 右侧实时首拼联想列表，手柄 X 退格 / Y 清空 / Start 搜索，鼠标点击搜索框仍保持桌面直输体验）。
  - **播放页「直觉播控 ↔ 底部控制栏导航」双态交互（`lib/ui/player_view.dart`）**：
    - 遥控器/手柄点开视频自动全屏播放（鼠标点开保持窗口）；窗口和全屏下按左右快进退 10 秒、确认/A 暂停/播放、按「↑」一键切换全屏、按「↓」直接唤醒并进入底部按钮焦点导航（左右切换、确认触发、上键或返回退出焦点）；音量由手柄右摇杆或遥控器自带音量键控制；手柄 `X`（选集）、`Y`（设置）、`LB/RB`（上下集）、`LT/RT`（快退/进 30 秒）、`Start`（全屏）、`View`（OSD）随时一键直达。
  - **管理面板内置遥控器/手柄操作说明（`lib/ui/widgets/modals.dart`）**：在「系统与配置管理」顶部新增「🎮 遥控/手柄说明」入口，分组展示全局浏览与虚拟键盘、播放页直觉播控、底部控制条导航与 Xbox/XInput 手柄一键直达按键速查表。
  - 同步递增版本号至 `3.18.78`（`pubspec.yaml`、`lib/main.dart`、`lib/core/app_controller.dart`、`lib/core/updater.dart`）。
- **验证**：新增 `test/remote_input_service_test.dart` 覆盖键鼠无感切换、栈式事件拦截、遥控器键码识别及 `KimFocusable` 确认激活与方向空间导航，运行 `flutter analyze --no-fatal-infos`、`flutter test` 全部通过，并完成 Windows Release 构建。
- **已知边界 / 回滚方式**：当前手柄原生支持 XInput 标准（Xbox / 8BitDo X 模式及绝大多数 PC 手柄），非 XInput 的纯 DirectInput 手柄暂未内置映射；文字搜索输入仍需实体键盘或语音遥控器（搜索建议与历史词支持纯遥控点选）；回退本提交即可恢复。

---

## v3.18.77
- **版本**：`3.18.77`
- **日期**：`2026-12-24`
- **标题**：广告调试面板升级为可交互、可一键复制的原生浮层卡片
- **背景**：此前广告调试面板通过 libmpv ASS 字幕层渲染，仅支持只读展示，无法划词选中或一键复制调试信息（如标题、源主机、剪辑明细与分块列表），排查广告规则或反馈问题时不够方便。
- **改动**：
  - **可交互广告调试卡片（`lib/ui/widgets/ad_debug_card.dart`）**：参照紧凑暗色调试面板设计重构 UI，完整展示标题（含站点/线路）、源主机、中转代理、处理方式、片长前后对比、续播点、已删除/检测广告段明细（含分片数）与分块总览（`序号:块时长/分片数，★ = 判定为广告`）；底部实时显示当前播放进度与状态，并提供「复制」按钮一键复制完整纯文本调试报告（含源地址），同时支持全文划词自由选择复制及右上角 `×` / `按 D 开关` 关闭。
  - **数据补齐（`lib/core/models.dart`、`lib/core/hls_ad_filter.dart`、`lib/core/app_controller.dart`）**：为 `AdCutRange` 补充删除段分片数 `segments`，为 `AdDebugSnapshot` 补充 `siteName`、`sourceName`、`playUrl`、`sourceDuration`、`resumeAt`、`resumeAdjusted`。
  - **非遮罩浮层模式与桥接同步（`windows/runner/native_modal_host.*`、`windows/runner/flutter_window.cpp`、`lib/core/overlay_bridge.dart`、`lib/overlay_main.dart`、`lib/ui/player_view.dart`）**：扩展 `NativeModalHost` 支持无暗色遮罩（`scrim: false`）、右上角 OSD 时间下方锚定（`anchor: 'topRight'`）与不抢占播放焦点模式；`PlayerView` 切换为通过原生浮层托管广告调试卡片，切集或弹出选集/设置弹窗时自动同步高度与显隐状态，并清除旧版 ASS 字幕层。
  - 同步递增版本号至 `3.18.77`（`pubspec.yaml`、`lib/main.dart`、`lib/core/app_controller.dart`、`lib/core/updater.dart`）。
- **验证**：新增 `test/ad_debug_card_test.dart` 覆盖纯文本复制格式与 `OverlayBridgeCodec` 序列化往返，运行 `flutter analyze` 与 `flutter test` 全部通过，并完成 Windows Release 构建。
- **已知边界 / 回滚方式**：打开选集（`E`）或设置（`S`）等遮罩弹窗时会暂时让位，关闭弹窗后自动恢复广告调试卡片显示；回退本提交即可恢复旧版 ASS 字幕调试层。

---

## v3.18.76
- **版本**：`3.18.76`
- **日期**：`2026-12-23`
- **标题**：移除 Windows 10/11 已自带的 46 个 UCRT 冗余 DLL
- **背景**：此前为兼容未安装 KB2999226 的旧版 Windows 7/8，CMake 与打包脚本会额外打入 `ucrtbase.dll` 及 45 个 `api-ms-win-core/crt-*.dll`（共 46 个文件、约 2.37 MB）。但项目 `runner.exe.manifest` 与 Flutter 3.x 本身均仅支持 Windows 10/11，且 Win10/11 已原生内置 Universal CRT，随包分发旧版 app-local UCRT 仅造成安装目录冗余。
- **改动**：
  - **`windows/CMakeLists.txt`**：将 `CMAKE_INSTALL_UCRT_LIBRARIES` 改为 `FALSE`，继续保留 MSVC CRT（`vcruntime140*`、`msvcp140*`、`concrt140`）随包分发以保障纯净 Win10/11 开箱即用。
  - **`tools/_stage-release.ps1`**：移除 UCRT 运行库兜底复制逻辑及 `$must` 中的 `ucrtbase.dll` / `api-ms-win-crt-*.dll` 校验；在 `$xf` 排除列表与干净度校验中加入 `ucrtbase.dll` 和 `api-ms-win-*.dll`，防止增量构建残留旧文件混入安装包或便携包。
  - 同步递增版本号至 `3.18.76`（`pubspec.yaml`、`lib/main.dart`、`lib/core/app_controller.dart`、`lib/core/updater.dart`）。
- **验证**：运行 `flutter analyze --no-fatal-infos`、`flutter test`，清理 Release 目录历史残留 UCRT DLL 后执行 `flutter build windows --release` 并核验根目录不再生成任何 `ucrtbase.dll` / `api-ms-win-*.dll`。
- **已知边界 / 回滚方式**：不再随包分发 Win7/8 专用的 app-local UCRT（若极少数老系统提示缺少 UCRT，可自行安装微软官方 KB2999226 或 VC++ Redistributable）；回退本提交即可恢复。

---

## v3.18.75
- **版本**：`3.18.75`
- **日期**：`2026-12-15`
- **标题**：新增打开备份目录、导出/导入自动还原备份功能，并补齐全局按钮按压反馈
- **背景**：（1）此前「备份与还原」面板仅支持在默认目录内新建、还原与删除本地备份，用户无法直接定位备份文件夹、导出单份 `.db` 备份到外部路径，也无法直接导入外部备份文件并自动完成还原；（2）全局 `KimButton` 仅支持悬停高亮而缺少按下形变与深色反馈，更新弹窗点击「立即安装」后按钮文字也不会切换，导致用户难以确认是否已成功点中。
- **改动**：
  - **数据库备份目录、导出与导入校验还原能力（`lib/core/db/tvbox_db.dart`）**：
    - 新增 `TvboxDb.openBackupsDir()`：自动确保 `backups` 目录存在后通过 `explorer.exe` 打开备份目录。
    - 新增 `TvboxDb.exportBackup()`：校验备份文件名安全后将目标备份复制至用户指定导出路径（自动补全 `.db` 后缀，源与目标一致时安全跳过）。
    - 新增 `TvboxDb.importAndRestoreBackup()`：导入前先以只读模式打开目标 `.db` 并执行 `PRAGMA quick_check` 与核心表（`config`、`history`、`favorite`）校验，拦截损坏文件、非 SQLite 文件、无关数据库及正在使用的主库文件；校验通过后将外部备份以 `tvbox-manual-import-<timestamp>.db` 形式存入 `backups` 目录（若已在备份目录且命名合规或直接复用），并在覆盖主库前自动生成 `before-restore` 安全备份后立即执行还原。
  - **备份与还原面板交互扩展（`lib/ui/widgets/modals.dart`）**：
    - 面板顶部新增「备份目录」与「导入」按钮，点击「导入」选择 `.db` 备份文件后自动校验、导入并立即还原生效且刷新当前配置与列表。
    - 每一条备份记录在状态标签前新增「导出」按钮，支持通过系统保存弹窗导出任意备份文件；复用统一的 `_applyRestoredStats()` 还原后状态同步与结果弹窗，并增加 `_busy` 防重复点击保护。
  - **全局按钮按压反馈与更新安装状态反馈（`lib/ui/widgets/common_widgets.dart`、`lib/ui/widgets/update_dialog.dart`）**：
    - 为 `KimButton` 增加 `_pressed` 按下态（`onTapDown` / `onTapUp` / `onTapCancel`）：按下时触发 `0.94` 缩放下沉动画、加深按钮底色、收敛外发光阴影并微调边框与文字透明度，松开后回弹，全应用所有按钮均获得明确的点击按压手感。
    - `UpdateAvailableCard` 改为有状态组件：点击「立即安装」/「打开更新目录」后立即切换为「正在启动安装…」/「正在打开…」并防止重复点击；若执行失败则恢复按钮可重试。
- **验证**：运行 `flutter analyze --no-fatal-infos`、`flutter test`（覆盖备份导出、外部备份导入自动还原、损坏/无关数据库拦截、备份面板按钮渲染、`KimButton` 按压缩放反馈与更新弹窗启动状态切换测试）及 Windows Release 构建验证。
- **已知边界 / 回滚方式**：导入操作会先校验文件并自动保存一份 `before-restore` 备份，如导入后需回退可在面板中直接还原该自动备份；回退本提交即可恢复。

---

## v3.18.74
- **版本**：`3.18.74`
- **日期**：`2026-12-15`
- **标题**：修复摸鱼键被占用无弹窗提示及测试隐藏前未保存新快捷键导致无法按新键恢复的问题
- **背景**：用户反馈两部分问题：（1）默认或已保存的摸鱼快捷键被系统或其他软件占用时，启动与设置界面没有明确的弹窗提示；（2）在摸鱼键设置窗中录制新快捷键（如 `Alt+W`）后，若未先点击「确认应用」保存就直接点击「立即测试隐藏」，弹窗关闭后窗口会被直接隐藏，但系统注册的仍是旧快捷键（甚至因旧键被占用而未注册任何热键），导致再按 `Alt+W` 无法唤醒窗口。
- **改动**：
  - **摸鱼键注册状态追踪与防重入（`lib/core/boss_key_service.dart`、`lib/core/app_controller.dart`）**：
    - `BossKeyService` 持续追踪 `isRegistered`、当前已向系统注册的 `_registeredShortcut` 与冲突说明 `lastError`，并在 `loadAndRegister()`、`setBossKey()`、`setEnabledTemporary()` 同步更新状态；修复 `setEnabledTemporary(true)` 在注册失败时误将 `enabled` 置为 `false` 的问题，并为 `toggle()` 增加防重入保护。
    - `AppState` 新增 `bossKeyRegistered` 与 `bossKeyError` 字段，`AppController` 新增 `syncBossKeyState()`、`ensureBossKeyRegistered()` 与 `consumeShouldShowBossKeyConflictPopup()`。
  - **摸鱼键冲突弹窗提示与测试隐藏前自动保存校验（`lib/ui/home_view.dart`、`lib/ui/widgets/modals.dart`）**：
    - 启动后若检测到当前摸鱼快捷键被占用，首页自动弹出「🐟 摸鱼键已被占用」提示框，并提供「立即更换」直达摸鱼键设置面板；系统管理面板按钮同步显示冲突状态标记。
    - 摸鱼键设置面板顶部实时展示当前快捷键是否已生效（含占用红色警示），将「确认应用」更名为更直观的「保存并应用」并在存在未保存录制按键时高亮显示；点击「保存并应用」或预设若遇热键被占用，同步弹出提示框。
    - 点击「立即测试隐藏」时，若输入框中存在已录制但尚未保存的新组合键，会自动先保存并向系统注册生效；若当前/新快捷键仍被占用或录制不完整，则弹窗提示并阻止隐藏窗口，彻底避免隐藏后无可用热键恢复；仅在确认系统热键已注册且弹窗关闭后才执行隐藏。
- **验证**：运行 `flutter analyze --no-fatal-infos`、`flutter test`（覆盖热键占用弹窗、未先保存直接测试隐藏自动保存生效、`Alt+W` 唤醒恢复及冲突拦截测试）与 Windows Release 构建验证。
- **已知边界 / 回滚方式**：如本机有其他软件占用所选热键，仍需在面板中更换未被占用的组合键；回退本提交即可恢复。

---

## v3.18.73
- **版本**：`3.18.73`
- **日期**：`2026-12-11`
- **标题**：修复 WinHTTP 通道在窗口显示/缩放时被误卸载导致 `window destroyed` 的问题
- **背景**：在排查另一台 Win10 机器的 `update.log` 时发现，`v3.18.72` 在触发 `Dio 检查触发回退，改用 WinHTTP` 仅 1 毫秒后即报 `PlatformException(shutdown, window destroyed, null, null)`。根因是 `windows/runner/flutter_window.cpp` 中误将 `windows_tls_handler_->Detach(); windows_tls_handler_.reset();` 写入了 `WM_SHOWWINDOW` 与 `WM_SIZE` 分支，导致主窗口首次显示或缩放时就提前销毁了 WinHTTP 通道，后续真正进入 TLS 回退时句柄已不可用。
- **改动**：
  - **修复 `FlutterWindow` 生命周期清理位置（`windows/runner/flutter_window.cpp`）**：移除 `WM_SHOWWINDOW` 与 `WM_SIZE` 中误放的 `windows_tls_handler_->Detach(); windows_tls_handler_.reset();`，仅在 `OnDestroy()` 窗口销毁时清理。
  - **避免 WinHTTP 重复 `User-Agent`（`windows/runner/windows_tls_channel.cpp`）**：从请求头提取 `User-Agent` 传给 `WinHttpOpen`，其余请求头通过 `WinHttpSendRequest` 下发，保持请求头整洁。
- **验证**：运行 `flutter analyze --no-fatal-infos`、`flutter test`（113 项全部通过）与 Windows Release 构建验证。
- **已知边界 / 回滚方式**：如无其他异常，在触发 TLS 回退的机器上 WinHTTP 将正常接管请求；回退本提交即可恢复。

---

## v3.18.72
- **版本**：`3.18.72`
- **日期**：`2026-12-10`
- **标题**：同步 Windows 系统根证书库并新增 WinHTTP Schannel 更新回退，兼容各类代理/杀软 HTTPS 环境
- **背景**：部分 Win10 机器在开启代理工具、企业网关或杀毒软件 HTTPS 扫描时，会把自签根证书写入 Windows 系统根证书库，而 Dart `HttpClient` 默认仅信任 BoringSSL 内置 Mozilla 根证书库且不支持 Schannel 的 CTL 自动补全与 AIA 中间证书拉取，导致检查更新报 `CERTIFICATE_VERIFY_FAILED: unable to get local issuer certificate`。
- **改动**：
  - **Windows 根证书与 WinHTTP 原生通道（`windows/runner/windows_tls_channel.h` / `.cpp`、`windows/runner/CMakeLists.txt`、`windows/runner/flutter_window.h` / `.cpp`）**：
    - 链接 `crypt32.lib` 与 `winhttp.lib` 并注册 `kimbox/windows_tls` 通道；
    - 启动时通过 CryptoAPI（`CertOpenSystemStoreW` 合并读取当前用户与本机 `ROOT` 存储，过滤过期并去重）导出系统受信任根证书 PEM 列表；
    - 实现异步非阻塞的 `winHttpGet` 与 `winHttpDownload`（`WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY` 支持手动/PAC/WPAD 代理，原生 Schannel 严格校验证书链与域名，工作线程完成后通过 `PostMessageW` 安全回传平台线程）。
  - **全局系统根信任注入与平滑回退（`lib/core/windows_tls_trust.dart`、`lib/main.dart`、`lib/core/updater.dart`、`lib/core/config_parser.dart`）**：
    - 在 `main()` 启动初始化阶段调用 `WindowsTlsTrust.ensureInitialized()`，将 Windows `ROOT` 证书合并写入 `SecurityContext.defaultContext`（保留内置 Mozilla 根证书，单条异常证书自动跳过），使全应用 `Dio` / `HttpClient`（配置拉取、站源请求、更新检查、海报加载等）均直接兼容系统信任根；
    - 当 `AppUpdater.check()`、`AppUpdater.download()` 或 `ConfigParser.load()` 的 `Dio` 请求仍遇到 TLS 握手/代理传输异常（如缺失 AIA 中间证书、未同步 CTL 根或 PAC 代理）时，自动无缝回退至 WinHTTP（Schannel）完成请求，下载继续执行大小与 SHA-256 校验并实时轮询进度；若双重路径均失败，则保留原始日志并向界面展示精简中文诊断提示。
  - **回归测试（`test/widget_test.dart`）**：新增 5 项单测验证系统根证书容错加载、TLS 异常识别与友好提示格式化，以及 `AppUpdater` 检查/下载和 `ConfigParser.load` 的 WinHTTP 回退链路。
- **验证**：运行 `flutter analyze --no-fatal-infos`、`flutter test`（113 项全部通过）与 Windows Release 构建验证。
- **已知边界 / 回滚方式**：全程保留严格的证书与域名校验，未绕过 TLS 安全检查；若远端根证书既不在 Mozilla 内置库也不在 Windows 受信任根证书库中（如未安装根证书的抓包代理），仍会拒绝连接并提示检查代理/杀软设置；回退本提交即可恢复。

---

## v3.18.71
- **版本**：`3.18.71`
- **日期**：`2026-12-09`
- **标题**：无系统边框播放器风格自绘顶栏（解决失焦发灰、新增置顶与播放返回）
- **背景**：Windows 原生深色标题栏在窗口失去焦点（如点击桌面或其他应用）时会自动变灰，紧贴播放器上方黑边时观感割裂；改用无系统边框的自绘顶栏，让桌面端从首页到播放窗口彻底统一为深色播放器视觉风格。
- **改动**：
  - **隐藏原生标题栏并保留顶部缩边缩放（`lib/main.dart`、`windows/runner/flutter_window.cpp`）**：启用 `TitleBarStyle.hidden` 隐藏 Windows 原生标题栏，保留 `WS_OVERLAPPEDWINDOW` 贴边分屏与 Win11 圆角；在 `FlutterWindow::MessageHandler` 补充非全屏/非最大化时的 `WM_NCHITTEST` 顶部边缘命中检测（`HTTOP`/`HTTOPLEFT`/`HTTOPRIGHT`），确保窗口顶边依然可直接拖拽调整高度。
  - **播放器风格自定义顶栏（`lib/ui/widgets/window_title_bar.dart`、`lib/ui/home_view.dart`、`lib/ui/player_view.dart`）**：
    - 首页采用 `32px` 深黑顶栏（`#0C0F14`）衔接导航区，提供宽松可拖拽区、双击最大化/还原、窗口置顶、最小化/最大化/关闭三键；
    - 播放窗口采用纯黑影院风顶栏（`#000000`），左侧展示返回首页按钮（`Esc`）与当前影片/剧集名（与 OSD 共用 `PlayerView.formatPlayingTitle`），全屏态自动隐藏，非全屏时原生视频视口顺延至顶栏下方互不遮挡。
  - **窗口置顶与老板键协同（`lib/core/app_controller.dart`、`lib/core/boss_key_service.dart`）**：新增 `toggleAlwaysOnTop()` 与 `BossKeyService.keepAlwaysOnTop` 状态同步，确保老板键隐藏后唤醒不会误清用户已开启的窗口置顶。
  - **回归测试（`test/widget_test.dart`）**：更新窗口化播放器视口偏移断言（`y=32, h=634`），并新增 `Frameless player titlebar` 测试覆盖播放顶栏、置顶联动与全屏自动隐藏。
- **验证**：运行 `flutter analyze --no-fatal-infos`、`flutter test` 与 Windows Release 构建验证。
- **已知边界 / 回滚方式**：如需恢复系统原生标题栏，移除 `WindowOptions.titleBarStyle` 及 `KimWindowTitleBar` 并回退上一提交即可。

---

## v3.18.70
- **版本**：`3.18.70`
- **日期**：`2026-12-09`
- **标题**：第二批轻量性能优化（减少无效全树刷新、收藏全表扫描与同步阻塞）
- **背景**：在 `v3.18.69` 修复第一批稳定性 Bug 并确认实机正常后，落地方案中低风险、高收益的轻量性能优化项，避免高开销架构大改带来的状态漂移风险。
- **改动**：
  - **消除冗余状态通知（`lib/core/updater.dart`、`lib/core/mpv_player_service.dart`、`lib/core/app_controller.dart`）**：为 `UpdateStatusSnapshot`/`ReleaseInfo`/`UpdateAsset` 及 `MpvTrackItem` 实现值相等判断；下载更新 300ms 轮询与起播 `refreshTracks()` 仅在快照实际变化时触发 `state` 更新。
  - **收藏集合进程内缓存（`lib/core/db/tvbox_db.dart`、`lib/core/app_controller.dart`）**：`TvboxDb` 维护 `favoriteRevision` 并在 `open`/`addFavorite`/`removeFavorite`/`clearFavorites` 时递增，`AppController._favoriteKeySet()` 按版本号复用内存 `Set`，消除每次分类翻页/搜索时的同步 SQLite 全表扫描。
  - **HLS 过滤正则提升（`lib/core/hls_ad_filter.dart`）**：将 `splitByDiscontinuity`、`absolutizePlaylist`、`buildCutPlaylist`、`proxyUris` 循环内反复构造的 `RegExp` 全部提升为 `static final` 复用。
  - **开播代理与 JVM 探测去阻塞（`lib/core/playback_network.dart`、`lib/core/app_controller.dart`、`lib/core/jvm_bridge.dart`）**：启动时异步预热 Windows 系统代理且过期后后台刷新，`open()` 读取代理不再阻塞 UI isolate；`JvmBridge.ensureStarted()` 改用异步 `resolveJavaAsync()`。
  - **图片缓存精准淘汰（`lib/core/local_http_server.dart`）**：`_imgCache` 写入前先清理过期条目，且仅在键不存在且满额时按队列头淘汰，避免刷新已存在图片时误逐有效缓存。
  - **回归测试（`test/widget_test.dart`）**：新增值相等、音轨防重通知及 `favoriteRevision` 增量失效测试。
- **验证**：运行 `flutter analyze --no-fatal-infos`、`flutter test` 与 Windows Release 构建验证。
- **已知边界 / 回滚方式**：模态窗口差分推送与 `HomeView` 粒度拆分涉及跨 isolate 编解码协议暂保留原样；如需回退可恢复上一提交。

---

## v3.18.69
- **版本**：`3.18.69`
- **日期**：`2026-12-09`
- **标题**：回退 HLS `skip` 模式时间轴改动，恢复对拼接型 PTS 片源（如 `lzm3u8`）的准确跳过时机
- **背景**：实机验收 `v3.18.68` 时发现「广告：跳过」模式在多中插片源（`lzm3u8`）下第 2 段广告未在起点跳过、反而等播完广告后再跳转。经本地 `libmpv-2.dll` 实测确认：此类插播流的正片分块保留原片连续 MPEG-TS PTS，插播广告分块 PTS 归零；跳过第 1 段广告进入第 2 段正片后，`mpv` 上报的 `time-pos` 仍沿用原正片时间轴（`dramaAcc`，不含前序中插时长）。`v3.18.68` 改为累计含广告的流时间轴后，导致第 2 段触发点后移约一段广告时长、错过起点。
- **改动**：
  - **恢复 `analyzeAdRanges` 的 `dramaAcc` 累计逻辑（`lib/core/hls_ad_filter.dart`）**：恢复中插广告不计入 `chunkPtsStarts`（`if (!isMidAd) dramaAcc += metas[i].dur`），保留片头广告计入起点偏移的原有设计，并确认审查报告中该项为误判。
  - **更新测试与版本号（`test/widget_test.dart`、4 处版本号）**：更新多中插 `skip` 用例断言并递增版本至 `3.18.69`。
- **验证**：运行 `flutter analyze --no-fatal-infos`、`flutter test` 与 Windows Release 构建验证。
- **已知边界 / 回滚方式**：日常仍推荐默认「广告：剪辑」模式（完全消除插播与 PTS 跳变）；如需回退可恢复上一提交。

---

## v3.18.68
- **版本**：`3.18.68`
- **日期**：`2026-12-09`
- **标题**：修复本地代理、HLS 跳过时间轴、状态竞态与缓存鲁棒性等多项稳定性 Bug
- **背景**：对照代码审查结论实机源码核验后，针对确认存在的第一批安全、播放与状态竞态 Bug 集中修复（同时排除了误报项 `ProcessStartMode.detached` 管道问题与同步 `saveHistory` 假阳性项）。
- **改动**：
  - **本地 HTTP 代理加固与修复（`lib/core/local_http_server.dart`）**：
    - 增强 `_isPrivateHost` 并新增 `_ensureSafeResolvedHost`，拦截十进制/十六进制/短写 IPv4（如 `2130706433`、`0x7f.1`、`127.1`）、IPv6 回环/内网映射地址及 DNS 解析落入私网的域名（防 SSRF/DNS 重绑定）；
    - 为 `_dio` 的 `BaseOptions` 补充 `connectTimeout`（10s），防止黑洞主机 TCP 建连挂起；
    - 为 `start()` / `stop()` 补充共享 `_starting` Future 与 `_serverEpoch` 去重，避免并发绑定孤儿端口；
    - 修复 `probePlaylist` 变体探测失败时未早退而将全零结果写入 `_probeCache` 的问题；
    - 修复 `resolveMediaUrl` 兜底拼接 `/index.m3u8` 时破坏原有 query 参数的问题。
  - **HLS `skip` 模式多中插广告时间轴修正（`lib/core/hls_ad_filter.dart`）**：`analyzeAdRanges` 计算 `chunkPtsStarts` 改用含全部片段的完整流时间轴（保留 `mainDuration` 净正片时长不变），修复第 2 个及后续中插/尾插广告跳过区间前移错位的问题。
  - **状态竞态与关闭链路（`lib/core/overlay_bridge.dart`、`lib/core/app_controller.dart`、`lib/main.dart`、`lib/core/mpv_player_service.dart`）**：
    - `NativeModalBridge.pushStateNow` 改为 `invokeMethod` 成功后才更新去重缓存并附带序号防护；
    - `loadHome` 增加 `catSeqAtStart != _catSeq` 守卫，防止慢切站后覆盖用户已切换的分类；配置指纹变更时同步清理 `_sitePingCache` 与 `_siteSearchStats`；
    - 关窗路径在 `saveHistory` / `TvboxDb.close()` 前先调用 `stopMpvPolling()`；
    - `MpvPlayerService.open` 并发竞态下失败时补发原生 `stop` 并隔离过期 op，`dispose` 解绑通道且加异常保护；
  - **插件/弹窗/缓存细节修复（`lib/core/spider_jar_resolver.dart`、`lib/core/category_filter.dart`、`lib/core/boss_key_service.dart`、`lib/ui/widgets/modals.dart`、`lib/core/paths.dart`、`lib/core/jvm_bridge.dart`）**：
    - 虫包重试 `Referer` 改用 `uri.origin` 保留非默认端口；
    - 分类扫描缓存改用 `.tmp` 原子替换且损坏时拒绝被空缓存覆盖；
    - 摸鱼键弹窗使用 `try/finally` 并依据 `register` 返回值回写 `enabled`；
    - BouncyCastle Jar 校验改用 `bcprov-jdk18on-*.jar` 前缀匹配（同步修复 `AppPaths` 与 `JvmBridge` 两处）。
  - **回归测试（`test/widget_test.dart`）**：新增 SSRF 编码绕过拦截、多中插 `skip` 时间轴对齐、`start()` 并发去重、`probePlaylist` 失败不误缓存、`resolveMediaUrl` query 保留、弹层重推、Jar 匹配及损坏缓存保护测试。
- **验证**：运行 `flutter analyze --no-fatal-infos`、`flutter test` 与 Windows Release 构建验证。
- **已知边界 / 回滚方式**：本批仅包含稳定性与正确性修复，P2 轻量性能优化待本批验收通过后再推进；如需回退可恢复上一提交。

---

## v3.18.67
- **版本**：`3.18.67`
- **日期**：`2026-12-09`
- **标题**：将播放器缓冲档位调整为 120s（默认）至 600s 共 5 档
- **背景**：原有缓冲预设包含 `15s / 30s / 60s / 120s / 180s / 240s / 300s` 共 7 档，前几档过短容易在网络波动或高码率片源下频繁卡顿，且 300 秒上限在长片或弱网场景下预缓冲裕量不足。结合原生 `NativeMpvHost` 已支持的 `[5, 600]` 秒区间，精简并拉高为步长一致的 5 档以提升长缓冲观影稳定性。
- **改动**：
  - **统一缓冲预设白名单与归一化（`lib/core/app_controller.dart`）**：在 `AppState` 新增 `defaultCacheSecs = 120`、`cachePresetLevels = [120, 240, 360, 480, 600]` 与 `normalizeCacheSecs`，`AppController.load()` 读取历史配置或 `saveCacheLevel()` 保存时自动将旧档位（如 `15 / 30 / 60 / 180 / 300`）或非法值回退至默认 `120` 秒。
  - **更新播放设置弹窗下拉选项（`lib/ui/widgets/player_settings_dialog.dart`）**：将「播放设置与功能」→「缓冲」下拉框调整为 `2 分钟（120 秒，默认）`、`4 分钟（240 秒）`、`6 分钟（360 秒）`、`8 分钟（480 秒）`、`10 分钟（600 秒）` 共 5 档（`NativeMpvHost` 已支持 `cache-secs` 至 `600`，无需改动原生内核）。
  - **更新回归测试（`test/widget_test.dart`）**：更新 `OverlayBridgeCodec` / `OverlayHostPage` 中的缓冲测试用例，并在 `PlayerSettingsCard` 测试中补充 5 档列表、默认文案及 `AppState.normalizeCacheSecs` 旧值回退断言。
- **验证**：运行 `flutter analyze --no-fatal-infos`、`flutter test` 与 Windows Release 构建验证。
- **已知边界 / 回滚方式**：已保存过旧档位（`15 / 30 / 60 / 180 / 300`）的用户升级后首次启动将自动重置为默认 `120` 秒；修改缓冲档位后仍需重新打开当前剧集生效；如需回退可恢复上一提交。

---

## v3.18.66
- **版本**：`3.18.66`
- **日期**：`2026-12-07`
- **标题**：将播放器控制条底色改为纯黑，并消除起播进入视频前的灰屏闪烁
- **背景**：① 窗口模式下底部原生控制条使用 `#0F1317` 深灰底色与 `#242A32` 灰蓝顶边线，与纯黑视频舞台对比显灰；② 调用 `mpvService.open` 起播时，`NativeMpvHost` 在 `libmpv` 完成 `vo=gpu (d3d11)` SwapChain 初始化、着色器编译及首帧渲染前即提前显示 `host_hwnd_` / `mpv_hwnd_`，导致进入视频画面前短暂闪烁未呈帧的灰色背景。
- **改动**：
  - **控制条纯黑化（`windows/runner/native_controls_overlay.cpp`）**：将窗口模式控制条填充色由 `Color(255, 15, 19, 23)` 改为纯黑 `Color(255, 0, 0, 0)`，顶边分隔线调整为极淡中性暗线 `Color(255, 24, 24, 24)`；并先执行 `Render()` 再显示窗口，避免显隐瞬间残留旧像素。
  - **起播首帧门禁与纯黑兜底（`windows/runner/native_mpv_host.h`、`native_mpv_host.cpp`、`win32_window.cpp`、`lib/core/mpv_player_service.dart`、`lib/ui/player_view.dart`）**：
    - `NativeMpvHost` 新增 `video_ready_` 状态门禁：起播 `OpenMedia` 与 `StopPlayback` 时隐藏 `host_hwnd_` 并保留 Flutter 纯黑底舞台，`SetViewport` 在 `!video_ready_` 期间保持目标尺寸同步但不提前 `SWP_SHOWWINDOW`；待 `libmpv` 输出首帧（`first video frame after restart shown` 或 `MPV_EVENT_PLAYBACK_RESTART` 后 300ms 含视频尺寸兜底）再显示 `host_hwnd_` 并通知 Dart `onVideoReady`；
    - 为 `libmpv` 显式设置 `background=#000000`，为 `HostWndProc` 补全 `WM_PAINT` 纯黑填充并将 `Win32Window` 窗口类背景刷设为 `BLACK_BRUSH`；
    - `MpvPlayerService` 新增 `isVideoReady` 与 `onVideoReady` 回调，`PlayerView` 在首帧显示前持续在黑底上展示居中加载提示，首帧就绪后无缝切换。
  - **版本与测试**：版本号同步升级至 `3.18.66`，并在 `test/widget_test.dart` 新增 `onVideoReady` 与加载提示/状态复位回归测试。
- **验证**：运行 `flutter analyze --no-fatal-infos`、`flutter test` 与 Windows Release 构建验证。
- **已知边界 / 回滚方式**：音频无视频轨流保持纯黑舞台与控制条操作；如需回退可恢复上一提交。

---

## v3.18.65
- **版本**：`3.18.65`
- **日期**：`2026-12-07`
- **标题**：修复播放页原生弹窗（「播放设置与功能」/「选集」/「更新」）打开时功能切换提示被遮挡不可见的问题
- **背景**：在播放页开启原生模态窗口（如按 `S` 或点击设置图标打开「播放设置与功能」调整缓冲大小、广告拦截/模式、解码方式、自动连播、异常自动换源或音轨）时，主窗口侧 `GlobalToastOverlay` 已在 `st.playerOpen` 下被禁用，提示文案仅通过 `MpvPlayerService.buildNativeToastAss` 绘制在底层 libmpv 视频中心 `(640,360)`，导致其完全被压在上层原生 `HWND` 居中弹窗及遮罩之后无法看到。
- **改动**：
  - **跨引擎同步 Toast 状态（`lib/core/overlay_bridge.dart`）**：在 `OverlayBridgeCodec.encodeState` 与 `decodeState` 中补充 `toastText` 与 `toastSeq` 序列化及清空同步逻辑，确保相同文案重复触发时也能更新、计时器到期后能够同步淡出。
  - **原生弹窗顶层渲染 Toast（`lib/overlay_main.dart`、`lib/ui/widgets/common_widgets.dart`）**：为 `GlobalToastOverlay` 增加可选 `padding`、`maxWidth` 与 `borderColor` 参数；在 `OverlayHostPage` 弹窗打开期间（`_kind.isNotEmpty`）于内容 `Stack` 顶层叠加 `IgnorePointer` 的 `GlobalToastOverlay`，以高对比度样式显示来自主引擎的即时操作提示，既清晰可见又不阻塞下方按钮与下拉框点击。
  - **版本与测试**：版本号同步升级至 `3.18.65`，并在 `test/widget_test.dart` 补充 `OverlayBridgeCodec` Toast 编解码与 `OverlayHostPage` 弹窗打开态显示/清除 `GlobalToastOverlay` 的回归测试。
- **验证**：运行 `flutter analyze --no-fatal-infos`、`flutter test`（99/99 通过）与 Windows Release 构建验证。
- **已知边界 / 回滚方式**：弹窗关闭瞬间仍在有效期内的提示将继续由底层视频区 `ASS OSD` 接力显示至超时；如需回退可恢复上一提交。

---

## v3.18.64
- **版本**：`3.18.64`
- **日期**：`2026-12-07`
- **标题**：修复播放页窗口与全屏模式下换源/最小化丢失底部控制条，并修复全量体检检出的高优并发与状态缺陷
- **背景**：全量体检及实机复现显示：在播放页窗口或全屏模式下从选集弹窗切换片源时，`playFromPreloadedDetail`/`openDetail` 调用的 `mpvService.stop()` 会触发 C++ `NativeMpvHost::StopPlayback()` 隐藏底部控制条，而 Dart 侧 `MpvPlayerService._lastControlsLayoutSig` 未同步清空，导致窗口几何未变或全屏未重刷时永久跳过 `setControlsLayout`；同时全屏换源切流期间若处于初始暂停态或弹窗关闭竞态，自动隐藏计时器也不会重启。同步发现并收敛了同源切线丢集数、弹窗切未缓存站点旧详情残留、全站扫描退播污染热缓存、代理分片转发压缩 `Content-Length`、Win32 最小化/提示框 Z 序与模态焦点恢复等多处隐患。
- **改动**：
  - **窗口/全屏换源及最小化后控制条丢失彻底修复（`lib/core/mpv_player_service.dart`、`lib/ui/player_view.dart`、`windows/runner/native_mpv_host.h`、`native_mpv_host.cpp`、`native_controls_overlay.cpp`、`flutter_window.cpp`）**：
    - 移除 `NativeMpvHost::StopPlayback()` 中对 `controls_overlay_->Hide()` 的误隐藏（控制条隐藏收口至 `HideControls()` 与 `disposeEngine`）；并在 `MpvPlayerService.stop()`、`open()` 及 `hideControls()` 中强制清空 `_lastControlsLayoutSig` / `_lastControlsStateSig`；
    - 新增 `NativeMpvHost::RestoreControlsIfVisible()`，在窗口从最小化/隐藏恢复时自动重建控制条显示与 Z 序，同时增强 `NativeControlsOverlay::SetLayout` 对 `!IsWindowVisible(hwnd_)` 的兜底自愈；
    - `NativeControlsOverlay::SetState` 的 `label_changed` 补齐 `can_prev`、`can_next`、`favorited` 与当前时长文本宽度变更检测，换源后实时刷新上/下一集可用态与收藏提示；
    - `PlayerView` 关闭弹窗 `finally` 后刷新控制条布局签名缓存并调度帧末同步，同时修复进入全屏或起播后 2.5s 自动隐藏计时器未触发问题；并在 `lib/main.dart` 为隐藏态 `HomeView` 增加 `ExcludeFocus`，防止播放中按 `Tab` 焦点逃逸到主页搜索框。
  - **播放器内核、缓存并发、本地代理与 Win32 弹窗健壮性修复（`lib/core/app_controller.dart`、`local_http_server.dart`、`overlay_bridge.dart`、`vod_detail_dialog.dart`、`native_modal_host.cpp`）**：
    - `AppController._handlePlaybackFailure` 自动切线路前写入 `_pendingEpIdx` 与 `_pendingPos`，保留当前集数与续播进度；
    - `AppController.closePlayer` 递增 `_allSourcesSeq`，`loadAllSources` 先校验 `isStale()` 再写入 `_sourceCache`，防止退播续扫及半截缓存污染；为 `_warmJvmIfNeeded`、`_preloadSpiderSites` 与 `playEpisode` 补全 `mounted` 守卫，并在 `loadHome`/`loadCategory`/`showFavorites`/`showHistory`/`_runSearch` 间双向隔离序列号；
    - `VodDetailCard` 修复 `displayDetail` 左右分支同为 `_detail` 的旧详情残留 Bug，未缓存站点加载/失败时不再误用或误收藏上一站数据；
    - `LocalHttpServer._handleSeg` 检测到上游含 `Content-Encoding` 时跳过复制压缩后失真的 `content-length`，`_getPlaylistTextGuarded` 与 `probePlaylist` 拒绝缓存 HTTP 4xx/5xx 异常响应；
    - `NativeModalBridge.openModal` 引入打开序列防竞态与重入悬空；Win32 `NativeMpvHost` 气泡/菜单弹窗避免压过模态遮罩，`NativeModalHost::HideModal` 在 `SW_HIDE` 前记录前台句柄以正确归还主窗体焦点，`FlutterWindow` 在 `WM_ACTIVATE` 将主窗体焦点回引至可见模态窗并过滤最小化期间 `WM_MOVE`，`NativeModalHost::HandleOverlayCall(modalReady)` 修正兜底定时器先行触发后的重绘隐藏问题。
  - **全量体检低频边缘项一并收敛（`mpv_player_service.dart`、`config_parser.dart`、`boss_key_service.dart`、`jvm_bridge.dart`、`modals.dart`、`common_widgets.dart`、`update_dialog.dart`、`overlay_main.dart`、`player_settings_dialog.dart`、`window_fullscreen.h/.cpp`）**：
    - `MpvPlayerService.pollState` 在底层瞬时返回 `null`/异常时保留上一帧已知进度与暂停状态，修复 `showNativeMenu` 连续重入误关新菜单；
    - `ConfigParser.resolveResourceSpec` 支持以 `/` 开头的 HTTP(S) 站点根相对路径基于 `baseUrl` 拼接；
    - `BossKeyService.toggle` 为原生全屏通道调用补充异常兜底，`WindowStateService.saveNow` 跳过最小化与老板键隐藏状态防止写入 `-32000` 失效坐标；`JvmBridge` 禁止旧进程晚到 `exitCode` 覆盖重启后新进程状态；
    - `_BossKeyDialogState` 改用 `Focus(onKeyEvent)` 消费组合键，按 `Esc` / `Tab` 正常录入不误关对话框；`PosterImage` 异步回写前校验 `rawUrl`/`cacheWidth` 防列表复用图错位；`UpdateAvailableCard` 异步 `applyUpdate` 后补充 `context.mounted` 保护；`overlay_main` 与 `PlayerSettingsCard` 使用 `OverflowBox(maxHeight: 720)` 允许设置浮窗内容超出 380px 时自动撑高；`WindowFullscreen` 改用 `WINDOWPLACEMENT` 还原最大化全屏前状态。
  - **版本与测试**：版本号同步升级至 `3.18.64`，补充控制条换源布局重同步、自动切线路保留集数进度、退播中止不污染同源缓存、详情弹窗站源切换隔离、HTTP 根相对路径与 `pollState`/并发菜单回归测试。
- **验证**：运行 `flutter analyze --no-fatal-infos`、`flutter test` 与 Windows Release 构建验证。
- **已知边界 / 回滚方式**：播放断层流手动 `seekAbsolute` 跳过 `#EXT-X-DISCONTINUITY` 后的 PTS 偏移重标因依赖外部实流特性未作激进猜测；如需回退可恢复上一提交。

---

## v3.18.63
- **版本**：`3.18.63`
- **日期**：`2026-12-07`
- **标题**：修复播放界面选集弹窗片源站点等待数十秒才显示的问题，实现与主页一致的秒出与流式回填
- **背景**：在主页打开选集弹窗（`discoverSiteSourcesForPreview`）时，片源站点可复用内存缓存并用 16 路并发轻量标题搜索流式秒出结果；但进入播放界面后后台调用的 `AppController.loadAllSources` 存在多处性能瓶颈：① 即使此前在主页搜索或详情弹窗已缓存全部站点（`_knownSourcesByTitle` / `_allSearchCache`），仍先清空 `state.sameSources` 重扫；② 混用 6 个无优先级 worker，未区分散装 CMS 与高耗时虫包站点；③ 对每个命中站点串行执行重型 `getDetail`（最长 45 秒超时）与 `LocalHttpServer.probePlaylist` 后才在所有站点扫描完成时一次性更新状态，期间 `VodDetailCard(playbackMode: true)` 又因 `st.sameSourcesLoading == true` 跳过独立发现，导致播放页选集弹窗长时间仅显示 `共 1 个` 且转圈数十秒。
- **改动**：
  - **统一内存热缓存预填充与分池流式全站发现（`lib/core/app_controller.dart`）**：
    - 抽取 `_mergeCachedSourcesInto` 与 `_runPrioritizedSitePool`（CMS 16 并发 + 虫包 3 并发，结合 `_prioritizeSitesForSearch` 健康低延迟优先）；
    - 重写 `AppController.loadAllSources`：启动即秒填 `_sourceCache` / `_knownSourcesByTitle` / `_allSearchCache` 中已命中的站点，仅对剩余未命中站点执行轻量搜索（移除阻塞式的 `getDetail` 与无人读取的 `probePlaylist` 探测），记录站点延迟统计并以 160ms 节流+尾刷定时器实时流式回填 `state.sameSources`，同时修复无详情首播失败回切分支的陈旧状态判定条件；
    - 为 `discoverSiteSourcesForPreview` 补齐 160ms 尾刷定时器，防止尾部零星命中等待慢站超时。
  - **延迟展示打磨、刷新全量重扫与版本同步（`lib/ui/widgets/vod_detail_dialog.dart`、`pubspec.yaml`、`lib/main.dart`、`lib/core/updater.dart`）**：
    - `VodDetailCard` 映射 `SameSourceResult.ms` 时将 `0` 视作未测，优雅回退展示站源延迟（`sitePings`）；
    - 点击弹窗“重新检索全站可用源”刷新按钮时，改为仅保留当前正在浏览/播放的站源，清理旧缓存（`_knownSourcesByTitle` / `_sourceCache`）与失效错误，并真正全站重扫且同步刷新 `state.sameSources`；
    - 版本号递增至 `3.18.63`。
- **验证**：新增 `loadAllSources` 预填充缓存秒出与流式并发回填单测（验证快站在慢站阻塞时即刻出结果且零 `ids=` 详情请求），以及 `VodDetailDialog` 手动刷新按钮全量重扫 Widget 测试；运行 `flutter analyze --no-fatal-infos`、`flutter test` 与 Windows Release 构建验证。
- **已知边界 / 回滚方式**：播放自动容灾失败切换站源时若遇仅搜到片名但详情无可用线路的站源，仍由 `openDetail` 连续回退下一候选站点处理；如需回退可恢复上一提交。

---

## v3.18.62
- **版本**：`3.18.62`
- **日期**：`2026-12-07`
- **标题**：彻底消除播放与暂停期间选集/功能弹窗持续闪烁及主窗口标题栏变灰问题
- **背景**：升级独立分层弹窗后存在两项表现问题：① 无论视频处于播放还是暂停状态，打开选集（`episodes`）或功能（`settings`）弹窗均会持续闪烁。排查发现 `_mpvPollTimer`（1 秒）与 `_mpvMetaTimer`（2 秒）在暂停时仍无条件重建 `AppState`，触发 `PlayerView` 反复调用无去重的 `updateHostBounds`，进而导致 `NativeModalHost::ApplyModalBounds(true)` 在矩形未变时重复把遮罩 `scrim_hwnd_` 提到 `HWND_TOP`、带 `SWP_NOCOPYBITS` 丢弃位图缓存并 `ForceRedraw()`，且 `Win32Window` 的 `WM_ACTIVATE` 未过滤 `WA_INACTIVE`；② 首次进入播放预热 `overlayMain`（`EnsureOverlayCreated` 创建次级 `FlutterViewController`）及弹出独立弹窗激活 `modal_hwnd_` 时，主窗口收到失活消息导致标题栏变为非激活灰色，直至关闭弹窗切回前台才恢复黑色。
- **改动**：
  - **C++ 原生弹窗矩形/可见状态去重、Z 序修正与标题栏激活态同步（`windows/runner/native_modal_host.h` / `.cpp`、`windows/runner/flutter_window.cpp`、`windows/runner/win32_window.cpp`）**：
    - `NativeModalHost::ApplyModalBounds` 缓存已应用的 `scrim_hwnd_` / `modal_hwnd_` 屏幕矩形、圆角尺寸与可见状态；矩形与可见性未变时直接返回，不再重复 `SetWindowPos`、`ForceRedraw()`、`ApplyRoundedCorners` 或焦点操作；
    - 移除无谓的 `SWP_NOCOPYBITS`，并调整为先定位 `modal_hwnd_`、再将 `scrim_hwnd_` 插入 `modal_hwnd_` 正下方（`insert_after = modal_hwnd_`），彻底杜绝遮罩瞬时盖顶与位图擦除闪烁；仅首次由隐转显时触发 `SetForegroundWindow`/`SetFocus` 与 `on_zorder_changed_()`；
    - `EnsureOverlayCreated` 与 `overlayReady` 在预热阶段（弹窗尚未打开）若前台/焦点被次级 `FlutterViewController` 意外带离主窗口，立即恢复主窗口前台与焦点；
    - `FlutterWindow` 的 `WM_NCACTIVATE`/`WM_ACTIVATEAPP` 与 `NativeModalHost` 的 `WM_ACTIVATE` 联动：弹窗激活期间主窗口标题栏保持黑色激活态，切到外部应用时仍正常转为灰色非激活态；
    - 修复 `Win32Window::MessageHandler` 中 `WM_ACTIVATE` 仅在 `LOWORD(wparam) != WA_INACTIVE` 时才将焦点设回 `child_content_`，避免主窗口失活时与原生弹窗抢焦点。
  - **Dart 侧边界去重与轮询快照判等（`lib/ui/player_view.dart`、`lib/core/mpv_player_service.dart`、`lib/core/app_controller.dart`）**：
    - `PlayerView._syncNativeStage` 按宿主原点、尺寸与 DPR 签名去重 `updateHostBounds`，宿主几何未变时不再空转通道；
    - 为 `MpvStateSnapshot` 与 `MpvMetaSnapshot` 实现值语义 `operator ==` / `hashCode`，`_mpvPollTimer` 与 `_refreshMpvMetaOnce` 在快照未变化时不更新 `AppState`，消除暂停态每秒无意义的 UI 重建；
    - 同步递增版本号至 `3.18.62`。
- **验证**：新增 `PlayerView` 弹窗开启期间进度变化不重复触发 `updateHostBounds` 且宿主尺寸变化才同步的 Widget 回归测试；执行 `flutter analyze --no-fatal-infos`、`flutter test` 全量测试及 Windows Release 编译验证。
- **已知边界 / 回滚方式**：仅在原生弹窗宿主矩形/可见状态真正变化时同步 Win32 窗口位置；如需回退可恢复上一提交。

---

## v3.18.61
- **版本**：`3.18.61`
- **日期**：`2026-12-07`
- **标题**：播放控制条与弹窗全面升级为原生独立分层，正式移除纹理兼容模式
- **背景**：此前仅悬停提示（`tooltip_hwnd_`）与倍速下拉菜单（`menu_hwnd_`）采用了原生独立分层；控制条全屏呼出时仍需将 `mpv` 视频视口向上压缩 54px 造成缩放抖动，选集弹窗（`VodDetailDialog`）与功能弹窗（`PlayerSettingsDialog`）打开时仍依赖 `_ModalVideoObscurer` 静态抓帧并隐藏原生视频窗口导致画面冻结闪屏，且维护「原生直出 + 纹理兼容」双渲染引擎带来大量冗余代码与包体积开销。
- **改动**：
  - **C++ 原生独立分层控制条（`windows/runner/native_controls_overlay.h` / `.cpp`、`windows/runner/native_mpv_host.h` / `.cpp`）**：
    - 新增 Owned `WS_POPUP | WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE` 控制条窗口 `controls_hwnd_`（GDI+ `PixelFormat32bppPARGB` 每像素绘制）；
    - 非全屏窗口态保持停靠在视频下方 54px 预留槽位内，不遮挡视频底边字幕；全屏态 `host_hwnd_` 始终占满全屏不收缩，`controls_hwnd_` 以底部渐隐透明梯度悬浮覆盖于实时画面之上，零缩放抖动；
    - 内置全部控制按钮、缓冲与已播进度条、鼠标悬停时间预览气泡、`1.0x` 原生倍速下拉菜单、片头/片尾左键打点与右键/长按清除，高频拖拽直连 `mpv_handle*` 零延迟。
  - **独立分层弹窗容器（`windows/runner/native_modal_host.h` / `.cpp`、`lib/core/modal_actions.dart`、`lib/core/overlay_bridge.dart`、`lib/overlay_main.dart`）**：
    - 新增纯硬件 72% 暗化遮罩层 `scrim_hwnd_`（点击关闭，透出背后实时流畅播放的视频）与 Owned `WS_POPUP` 弹窗窗口 `modal_hwnd_`（由 `lib/main.dart` 直接暴露 `overlayMain` 入口承载次级轻量 Flutter UI，不挂载第三方插件，由 DWM 统一绘制单层圆角与暗色边框；`embeddedInWindow` 模式去掉弹窗内层重复圆角边框与外层滚动容器，等待 `modalReady` 测量终值并完成下一帧渲染后再同步显隐，消除二次闪烁与裁剪；`WM_LBUTTONUP` 优先快照状态避免 `ReleaseCapture` 同步触发 `WM_CAPTURECHANGED` 误清）；
    - 通过 `kimbox/overlay_bridge` 与主 Isolate 的 `AppController` 双向同步状态与异步操作，`VodDetailCard`、`PlayerSettingsCard` 与 `UpdateAvailableCard` 实现与主页共用同一份 Dart 组件代码且零抓帧冻结；
    - 与老板键、`WM_SHOWWINDOW`、`WM_SIZE`、`WM_MOVE`、`WM_ACTIVATEAPP` 联动，所有独立分层窗口支持瞬隐与同步跟随。
  - **全量下线纹理兼容模式与独立托管 `libmpv-2.dll`（`pubspec.yaml`、`windows/CMakeLists.txt`、`tools/_stage-release.ps1`、`lib/core/mpv_player_service.dart`、`lib/core/app_controller.dart`、`lib/ui/player_view.dart`、`lib/main.dart`）**：
    - 从 `pubspec.yaml` 彻底移除 `media_kit`、`media_kit_video`、`media_kit_libs_windows_video`，改为 `windows/CMakeLists.txt` 独立下载并校验仅打包 `libmpv-2.dll`，剔除冗余的 `media_kit_*.dll`、`libEGL.dll`、`libGLESv2.dll`、`d3dcompiler_47.dll`、`vulkan-1.dll`、`vk_swiftshader.dll` 与 `volume_controller_plugin.dll`；
    - 在 `NativeMpvHost::EnsureMpvCreated()` 增加 `vo=gpu (d3d11)` → `vo=gpu (auto)` → `vo=direct3d` 回退链；彻底删除 `_ModalVideoObscurer`、`CaptureFrame()`、`render_probe_channel.*`、`renderEngine` / `renderResMode` 及 `PlayerView` 重复 Flutter 控制条与纹理路径。
- **验证**：`flutter analyze --no-fatal-infos`（0 error / 0 warning）与 `flutter test`（91 项单测与 Widget 测试全部通过，含原生控制条布局同步、`OverlayBridgeCodec` 往返序列化、`VodDetailCard`/`PlayerSettingsCard` 弹窗复用及老旧纹理设置项移除验证）；Win32 独立探针实测 `NativeControlsOverlay` 点击派发与 `overlayMain` 次级引擎 `overlayReady`/`resizeSelf` 正常触发；Windows Release 编译生成干净 `KimBoxTV.exe` 通过。
- **已知边界 / 回滚方式**：播放器已统一收敛至原生直出（`vo=gpu` + `vo=direct3d` 回退）及 Win32 独立分层架构；如需恢复旧双引擎方案需回退本提交。

---

## v3.18.60
- **版本**：`3.18.60`
- **日期**：`2026-12-07`
- **标题**：倍速菜单改用原生独立分层弹窗并修复提示状态切换导致的菜单跑位问题
- **背景**：此前控制条上的 `1.0x` 倍速下拉框使用 Flutter `PopupMenuButton`；打开时会推入新路由并触发 `_ModalVideoObscurer` 隐藏原生视频窗口抓帧替换，不仅引起播放画面短暂冻结抖动，且 `KimTooltip` 在 `enabled` 状态切换时改变了包裹树结构导致 `PopupMenuButton` 锚点失效跑位至左上角 `(8, 8)`。
- **改动**：
  - **稳定 `KimTooltip` 组件树结构（`lib/ui/widgets/common_widgets.dart`）**：
    - 始终保留同一层 `Tooltip(..., triggerMode: nativeActive ? TooltipTriggerMode.manual : null)` 结构，状态切换不再卸载重建内部 `PopupMenuButton` 等有状态子控件，彻底消除 Flutter 弹窗模式下的左上角跑位风险。
  - **原生直出独立分层菜单窗口（`windows/runner/native_mpv_host.h` / `.cpp`、`windows/runner/flutter_window.cpp`、`lib/core/mpv_player_service.dart`、`lib/ui/player_view.dart`）**：
    - 在 `NativeMpvHost` 新增 `showMenu` / `hideMenu` 及 `onMenuSelected` / `onMenuDismissed` 回调，使用带 `WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE` 的独立分层窗口 `menu_hwnd_` 在倍速按钮正上方精准渲染菜单项（含当前倍速红底高亮与鼠标悬停白框），支持点击选定、点击空白或视频区关闭、按 `Esc` 优先关闭以及失焦/最小化/移动自动收起；
    - 全程不推入 Flutter 路由、不隐藏原生视频 `HWND`，呼出与收起倍速菜单时视频保持零卡顿、零抖动连续播放。
- **验证**：在 `test/widget_test.dart` 新增倍速 `KimDropdown` 测试（验证原生模式调用 `showMenu` 且坐标位于右下按钮上方、`videoObscured == false`、`Esc` 收起菜单、`onMenuSelected` 生效，以及非原生模式 `PopupMenu` 仍正确锚定右侧而不跑位）；`dart analyze` 与 `flutter test` 全通过。
- **已知边界 / 回滚方式**：原生分层下拉菜单仅在原生直出起播且控制条激活期间启用；纹理模式及设置弹窗继续使用稳定后的 Flutter 菜单；回滚本提交即可恢复。

---

## v3.18.59
- **版本**：`3.18.59`
- **日期**：`2026-12-07`
- **标题**：修复原生直出模式下播放控制条悬停提示被视频窗口遮挡的问题
- **背景**：在移除播放页底部折叠状态栏后，控制条紧贴窗口底边，Flutter 原生 `Tooltip` 向上弹出进入视频舞台区域；在「原生直出（`vo=gpu` + Win32 `HWND`）」模式下，Flutter 浮层位于原生视频子窗口 Z 轴之下，导致悬停提示仅露出一截底边、主体被视频遮挡。
- **改动**：
  - **原生直出独立分层悬停提示窗口（`windows/runner/native_mpv_host.h` / `.cpp`、`windows/runner/flutter_window.cpp`、`windows/runner/CMakeLists.txt`）**：
    - 在 `NativeMpvHost` 中新增 `showTooltip` / `hideTooltip` 通道命令，基于 GDI+ + `UpdateLayeredWindow` 绘制与 `KimTheme.tooltipTheme` 一致的半透明深色圆角提示窗（`WS_POPUP | WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TRANSPARENT`），既可越过原生视频 `HWND` 在最前显示，又不抢夺焦点或拦截鼠标点击，并在窗口失焦、最小化、移动或隐藏视口时自动收起。
  - **自适应提示组件（`lib/ui/widgets/common_widgets.dart`、`lib/ui/player_view.dart`、`lib/core/mpv_player_service.dart`）**：
    - 新增 `NativeTooltipScope` 与 `KimTooltip`，统一接入控制条按钮（`_CtrlIconButton` / `_CtrlTextButton` / `_CtrlLabelButton` / `_MarkButton` / `KimDropdown`）与 `KimButton`；
    - 仅在原生直出实际播放且未被弹窗遮罩时（450ms 悬停后）经原生层显示提示并随点击/移出/弹窗/隐藏控制栏即时销毁，其余场景（纹理兼容、主页、弹窗内、加载态）保持标准 Flutter `Tooltip`。
- **验证**：在 `test/widget_test.dart` 新增原生模式转调 `showTooltip`/`hideTooltip` 与纹理模式恢复 Flutter `Tooltip` 的 Widget 测试；运行 `dart analyze`、`flutter test` 全通过，并在 Windows Release 实机验证原生与纹理双模式。
- **已知边界 / 回滚方式**：原生直出悬停提示仅在 Windows 原生宿主层触发，回滚本提交即可恢复纯 Flutter `Tooltip`。

---

## v3.18.58
- **版本**：`3.18.58`
- **日期**：`2026-12-07`
- **标题**：控制条右侧「功能」按钮改用图标呈现，保持工具栏视觉一致性
- **背景**：上一版本将「功能」设置弹窗入口置于右侧 `ⓘ` 与全屏按钮之间时采用了文字胶囊样式，与同排其余 32x32 图标按钮（刷新、调试、收藏、信息层、全屏）视觉风格不够统一。
- **改动**：
  - 将 `lib/ui/player_view.dart` 控制条右侧的 `_CtrlLabelButton(label: '功能')` 替换为 `_CtrlIconButton(icon: Icons.tune_rounded)`（保留 Tooltip `播放设置与功能 (S)` 与快捷键 `S`），并统一间距使其与相邻图标按钮视觉对齐。
- **验证**：更新 `test/widget_test.dart` 对应按钮查找、悬停高亮与弹窗触发断言；运行 `dart analyze` 与 `flutter test` 全通过。
- **已知边界 / 回滚方式**：点击控制条右侧调节图标或按 `S` 均可呼出播放设置与功能弹窗；回滚本提交即可恢复文字胶囊按钮。

---

## v3.18.57
- **版本**：`3.18.57`
- **日期**：`2026-12-07`
- **标题**：播放页底部选集与功能区全面弹窗化，支持窗口与全屏快捷呼出（`E` / `S`）
- **背景**：此前 `PlayerView` 视频下方挂接了可折叠底部面板，窗口模式下收起仍占用底部状态栏、展开会压缩视频舞台，且在全屏模式下完全不可见，换集、换源或调整解码/广告设置都必须退回窗口模式操作。
- **改动**：
  - **移除播放页底部静态面板与折叠状态栏（`lib/ui/player_view.dart`、`lib/core/app_controller.dart`）**：
    - 彻底取消 `PlayerView` 视频下方的折叠栏与展开面板（移除 `AppState.panelCollapsed` / `togglePanel`），窗口与全屏统一聚焦纯视频舞台 + 54px 控制条。
  - **控制条集成「选集」并复用增强 `VodDetailDialog`（`lib/ui/player_view.dart`、`lib/ui/widgets/vod_detail_dialog.dart`、`lib/core/app_controller.dart`）**：
    - 在控制条左侧「主页」旁新增 `选集` 按钮（快捷键 `E`），以 `playbackMode: true` 复用桌面双栏选集详情弹窗；
    - 打开即预填当前内存详情与后台已聚合站点 `sameSources`（同时监听增量扫描结果），左侧状态栏实时显示在播信息；打开与切换站点/线路时，长剧集网格自动定位滚动至当前在播集或上次观看集数并显示右侧滚动条；同站/跨站切换同一集时自动继承当前播放进度并保留已扫描同片源列表。
  - **新建独立「功能」设置弹窗（`lib/ui/widgets/player_settings_dialog.dart`、`lib/ui/player_view.dart`）**：
    - 在控制条右侧 `ⓘ` 与全屏按钮之间新增 `功能` 按钮（快捷键 `S`），完整收纳自动连播、异常换源、广告拦截与剪辑/跳过模式、缓冲、硬/软解、渲染引擎与分辨率、音轨、外部 PC 播放器、JVM 服务状态与完整快捷键说明。
  - **原生全屏模态适配与焦点防穿透（`lib/ui/player_view.dart`）**：
    - 两个弹窗均经 `showDialog` 弹出以触发 `_ModalVideoObscurer` 抓帧隐藏底层原生 HWND，确保 `native` 与 `texture` 引擎的全屏下均可无遮挡交互；
    - 修复弹窗打开期间 `_handleKey` 在特定焦点下拦截键盘事件的问题，并支持再按一次 `E` / `S` 或 `Esc` 关闭对应弹窗并恢复播放器焦点。
  - **增强定期 `#EXT-X-DISCONTINUITY` 片源的插播广告识别（`lib/core/hls_ad_filter.dart`）**：
    - 针对部分站点（如 `TV-量子` 老切片）每隔 ~40 秒插入 `#EXT-X-DISCONTINUITY` 导致单块邻接不足 `180s` 而漏检插播广告的问题，新增分片编号连续性归并（`N -> N+1` 同前缀正片跨块逻辑聚合）与正片跨广告桥接检测，精准识别并剔除如 `249179..249185.ts` 类的中途插播广告分片，同时保证无广告周期切片流零误杀。
- **验证**：更新并补充 `test/widget_test.dart`（控制条新按钮与悬停样式、`E`/`S` 弹窗呼出与切换关闭、在播站点高亮、功能状态联动及 `playSelectionFromModal` 跨站续播等测试）；`dart analyze` 零问题，`flutter test` 全通过。
- **已知边界 / 回滚方式**：选集/功能区统一通过控制条按钮或 `E` / `S` 快捷键弹窗操作；回滚本提交即可恢复底部静态面板布局。

---

## v3.18.56
- **版本**：`3.18.56`
- **日期**：`2026-12-06`
- **标题**：修复纹理兼容模式下左上角 OSD 丢失第 3 行分辨率与渲染后端信息的问题
- **背景**：切换到「纹理兼容 (ANGLE)」模式按 `i` 打开信息层（OSD）时，左上角仅显示片名与站源两行，第 3 行分辨率、渲染后端（`H/W(ANGLE)`）与解码方式被截断丢失，而原生直出模式（ASS 叠层）正常显示 3 行。排查发现 `lib/ui/player_view.dart` 中纹理模式 `_buildOsd()` 给 `osd.topLeft` 硬编码了 `maxLines: 2`，导致包含 3 行的文本被 `TextOverflow.ellipsis` 裁掉第 3 行。
- **改动**：
  - **放宽纹理模式 OSD 左上角行数限制（`lib/ui/player_view.dart`）**：
    - 抽出 `PlayerView.buildOsdLayer()` 并将其左上角 `Text` 的 `maxLines` 从 `2` 调整为 `4`，完整展示片名、站源线路与分辨率/渲染后端/硬解状态 3 行信息（兼顾较长片名折行时不挤掉第 3 行）。
- **验证**：在 `test/widget_test.dart` 新增纹理 OSD 3 行完整渲染与 `didExceedMaxLines == false` Widget 测试；`dart analyze` 零问题，`flutter test` 全通过。
- **已知边界 / 回滚方式**：仅调整纹理模式 Flutter OSD 叠层行数上限，不影响原生直出 ASS 叠层；回滚本提交即可恢复原行为。

---

## v3.18.55
- **版本**：`3.18.55`
- **日期**：`2026-12-06`
- **标题**：增强网页播放地址解析器的 HTTP 403 地区限制诊断、转义链接提取与 HEAD 405 回退
- **背景**：在《昏头转向》等站源实测中，`TV-量子`/`TV-如意` 因 CDN 地域封禁返回 `HTTP 403 (The region has been denied.)` 时，`LocalHttpServer.resolveMediaUrl()` 未检查页面 HTTP 状态码而笼统抛出“页面中未找到可播放的视频地址”，易误判为解析器失效；同时原提取正则 `[^'"\s<>\\)]` 排除了反斜杠导致 `https:\/\/...` 转义直链无法匹配，且 `_probeMedia` 缺少 `Referer` 与 `405` 回退。
- **改动**：
  - **状态码识别与错误透传（`lib/core/local_http_server.dart`）**：
    - `resolveMediaUrl()` 在拉取解析页或探测媒体地址遇到 `HTTP 403`（含 `The region has been denied`）及 `>=400` 响应时直接抛出明确的地区/防盗链拒绝提示，避免错误归因于页面未提取到地址；
  - **转义 URL 提取与探测增强（`lib/core/local_http_server.dart`）**：
    - 先将页面中的 `\/` 归一化为 `/` 再匹配 `m3u8/mp4/flv` 地址并处理 `&amp;` 与去重；
    - `_probeMedia()` 携带来源页 `Referer` 并在上游拒绝 `HEAD`（`405`）时自动降级为 `Range` `GET` 探测。
- **验证**：在 `test/widget_test.dart` 新增 `resolveMediaUrl` 地区封禁 403 报错、JS 转义 `\/` 与 `&amp;` 提取以及 `HEAD 405` 回退单测；`dart analyze` 零问题，`flutter test` 全通过。
- **已知边界 / 回滚方式**：上游 CDN 自身实施地域拦截（如 `The region has been denied`）仍需切换线路/节点或更换站源；回滚本提交即可恢复原解析行为。

---

## v3.18.54
- **版本**：`3.18.54`
- **日期**：`2026-12-06`
- **标题**：全量体检修复代理关闭残留、HLS 跨域重定向凭据剥离、窗口退出落盘与异步生命周期防护
- **背景**：全量体检排查出 5 类稳定性与安全隐患：（1）系统代理开启后在运行期间关闭时，`libmpv` 全局 `http-proxy` 未清空导致远端流持续走失效代理失败；（2）`LocalHttpServer._fetchPlaylistMaybeMaster` 未剥离跨域重定向 `Cookie`/`Authorization` 且 `analyzeAdsFallback` 未先绝对化相对 URI；（3）`onWindowClose` 与安装更新 `exit(0)` 未拦截/同步等待收尾，存在状态与 WAL checkpoint 被截断风险；（4）`AppController` 多处定时器/异步回调缺少 `mounted` 校验且 `resetAll()` 未清空部分内存缓存；（5）更新器与海报下载器未跟随 Windows 系统代理。
- **改动**：
  - **系统代理动态重置与统一代理路由（`lib/core/playback_network.dart`、`lib/core/mpv_player_service.dart`、`lib/core/updater.dart`、`lib/ui/widgets/poster_image_provider.dart`）**：
    - `MpvPlayerService.open` 在无系统代理或回环地址时均显式下发空字符串 `httpProxy`/`http-proxy` 清除历史代理；
    - 抽出 `PlaybackNetwork.findProxyForUri` / `configureHttpClientProxy` 供 `LocalHttpServer`、`AppUpdater._dio` 与 `_sharedPosterClient` 统一接入 Windows 系统代理。
  - **HLS 列表重定向凭据防护与跳过兜底绝对化（`lib/core/local_http_server.dart`、`lib/core/app_controller.dart`）**：
    - 新增 `_getPlaylistTextGuarded` 在跨域重定向时剥离 `Cookie`/`Authorization` 并拦截公网向内网重定向，同时返回准确的重定向后 `finalUrl` 供 `headerOriginUrl` 使用；
    - `analyzeAdsFallback` 在分析广告前先执行 `HlsAdFilter.absolutizePlaylist`，保留相对分片路径的目录签名识别能力。
  - **窗口安全关闭与控制器生命周期/重置加固（`lib/main.dart`、`lib/core/app_controller.dart`）**：
    - 启动启用 `windowManager.setPreventClose(true)`，在 `onWindowClose` 与安装更新退出前完整执行历史落盘、窗口状态保存、播放器销毁、JVM/HTTP 服务停止及 `TvboxDb.close()`后再调用 `windowManager.destroy()`；
    - 补齐 `_tailSkipTimer`、`_startCatScanWatcher`、`_refreshMpvMetaOnce`、`refreshTracks`、`pingSites`、`measureSpiderLatencies` 等回调的 `mounted`/配置一致性守卫，并在 `resetAll()` 中同步清理残留内存缓存与状态字段。
- **验证**：在 `test/widget_test.dart` 新增代理关闭清空 `httpProxy`、`PlaybackNetwork.findProxyForUri`、HLS 跨域重定向剥离凭据及 `analyzeAdsFallback` 相对 URI 绝对化广告识别单测；`dart analyze` 零问题，`flutter test` 全通过。
- **已知边界 / 回滚方式**：测试中使用 `127.0.0.1` 与 `localhost` 模拟跨域跳转，依赖本机回环解析；回滚本提交即可恢复原行为。

---

## v3.18.53
- **版本**：`3.18.53`
- **日期**：`2026-12-06`
- **标题**：对齐起播请求头兜底、免分片中转与原生 libmpv 缓冲参数，提升 Seek 与缓冲吞吐
- **背景**：同源同剧对比 KimBoKu 时，拖进度条或缓冲期网络速度在 KimBoKu 可跑满 `10 MB/s`，而在 KimBoxTV 常被限制在 `< 2 MB/s`。排查发现三类原因：（1）无显式请求头的站源会以 `Lavf` 默认 UA 且无 `Referer` 请求 CDN，易触发限速；（2）带非凭据头（仅 UA/Referer）的 HLS 会触发 `HlsAdFilter.proxyUris` 把所有 `.ts` 分片重写走 Dart `/api/seg`（`Dio` 单线程拷贝转发）而非 `mpv` 原生直连；（3）原生 `NativeMpvHost` 缺少 `demuxer-lavf-o`（`seg_max_retry=5` 与 `httpproxy` 白名单）、`cache-on-disk=yes`、`network-timeout=60`、`hr-seek=yes` 及系统代理 `http-proxy` 下发。
- **改动**：
  - **浏览器请求头兜底与系统代理识别（`lib/core/playback_network.dart`、`lib/core/mpv_player_service.dart`、`lib/core/app_controller.dart`）**：
    - 对远端 HTTP/HTTPS 起播（即使经本地 `.m3u8` 代理，仍按原始源地址推导）在站点未指定时自动补齐 Chrome `User-Agent` 与来源站 `Referer`；
    - 读取 Windows 系统代理并按本地回环清空 / 远端下发 `http-proxy`，开启系统代理时远端 HLS 自动绕过本地 `.m3u8` 回环代理并保留 `analyzeAdsFallback` 跳过兜底；同步让 `LocalHttpServer._dio` 适配器跟随系统代理。
  - **非凭据 HLS 分片免 Dart 中转（`lib/core/local_http_server.dart`）**：
    - `LocalHttpServer.prepareHls()` 仍完整执行广告识别与 `.m3u8` 剪辑，仅在请求头包含 `Cookie` / `Authorization` 时走 `/api/seg` 分片代理以保障跨域凭据剥离，常规带 UA/Referer 源的分片一律保持 CDN 直连；同时本地 `.m3u8` 显式输出 `Content-Length` 并关闭 `autoCompress`。
  - **对齐原生 `NativeMpvHost` 与纹理引擎 `libmpv` 参数（`windows/runner/native_mpv_host.h`、`windows/runner/native_mpv_host.cpp`、`lib/core/mpv_player_service.dart`）**：
    - 补齐 `cache=yes`、`cache-on-disk=yes`、`cache-pause-wait=1`、`hr-seek=yes`、`hr-seek-framedrop=no`、`network-timeout=60`、`demuxer-lavf-o`（含 `seg_max_retry=5` 与 `httpproxy` 协议白名单），将 `demuxer-max-bytes` 下限抬升至 `64 MiB`，并在 `open` 通道支持 `httpProxy` 下发。
- **验证**：在 `test/widget_test.dart` 新增浏览器头兜底、系统代理、非凭据 HLS 免 `/api/seg` 中转且保持广告剪辑、以及 `MpvPlayerService.open` 通道转发单测；`flutter analyze` 无告警，`flutter test` 83 项全通过；Release 构建验证 C++ 与 Flutter 链路编译通过。
- **已知边界 / 回滚方式**：带 `Cookie`/`Authorization` 的少数源仍会走 `/api/seg` 以防止跨域泄露凭据；开启系统代理时 `mpv` 全局 `http-proxy` 会自动避开回环 `.m3u8` 代理并改走跳过检测兜底。回滚本提交即可恢复原行为。

---

## v3.18.52
- **版本**：`3.18.52`
- **日期**：`2026-12-05`
- **标题**：优化分类首屏网格密度与自动续页填充，补齐假分页去重收口保护
- **背景**：普通 CMS 站源分类接口默认每页仅返回 20 条影片，在 `1080p` / `2K` 等宽屏桌面下原网格可排至 9 列以上（第 3 行仅余 2 张海报），同时首屏自动补页仅在 `maxScrollExtent <= 100` 时触发，导致大屏进入分类后常停在 20 张且底部留白；此外非豆瓣站源 `loadMore()` 缺少按条目去重与假分页收口逻辑。
- **改动**：
  - **网格列数上限与首屏自动续页（`lib/ui/home_view.dart`）**：
    - 抽出 `HomeView.gridColumnCountForWidth()` 将桌面网格列数封顶为 `8` 列（`1..8` 响应式），改善大屏海报尺寸与 40 张满行对齐；
    - 抽出 `HomeView.categoryLoadMoreExtent()` 统一滚动监听与 `_scheduleMaybeLoadMore()` 的触发余量（至少 `600px`，高分屏按半屏高度自适应），首屏加载完第 1 页后若余量未满缓冲区即自动预拉第 2 页补满可视区（通常为 40 张 = 5 整行）。
  - **分类翻页去重、假分页收口与 `total` 推断（`lib/core/app_controller.dart`）**：
    - 新增 `_categoryItemKey()` 与 `_effectiveCategoryPageCount()`：对 `loadMore()` 返回结果按站点+影片 ID 去重；当接口忽略 `pg` 返回整页重复或空页时立即将 `pagecount` 收口停止请求，避免自动补页/触底监听无限空转；
    - 对少数仅返回 `total`、未填 `pagecount`（默认 `1`）的站源允许合理尝试下一页并受单分类最大 `50` 页上限约束。
- **验证**：在 `test/widget_test.dart` 新增桌面网格列数/余量阈值、假分页去重收口与 `1920×1080` 首屏自动补满 40 张 Widget 测试；`flutter analyze` 与 `flutter test` 全通过。
- **已知边界 / 回滚方式**：若站源自身一共不足 2 页或无有效第 2 页，仅尝试一次即自动收口；回滚本提交即可恢复原 9+ 列及 `100px` 触发阈值。

---

## v3.18.51
- **版本**：`3.18.51`
- **日期**：`2026-12-05`
- **标题**：影片海报左上角新增年份角标展示（兼容 CMS / Spider / 豆瓣 / 收藏 / 历史）
- **背景**：浏览片单或全站搜索结果时，许多同片名或翻拍作品需点开详情才能确认上映年份；海报左上角原本在非悬停状态下完全留空，适合展示轻量年份信息帮助快速辨识。
- **改动**：
  - **年份提取与持久化（`lib/core/models.dart`、`cms_engine.dart`、`spider_engine.dart`、`douban_repository.dart`、`tvbox_db.dart`、`app_controller.dart`）**：
    - 为 `VideoItem`、`AggregatedSiteSource`、`HistoryItem`、`FavoriteItem` 新增 `vodYear` 字段及 `normalizeVodYear()` 统一校验（仅提取合理 4 位年份 `19xx/20xx`，过滤 `0` / `未知` 等无效值）；
    - 从 CMS（JSON/XML 列表）、Spider 列表与豆瓣榜单（`year` 及 `card_subtitle` 首段）提取年份并在全站搜索多源聚合时优先补全；
    - 本地数据库 `history` / `favorite` 表平滑迁移新增 `vod_year` 列，并在收藏/记录播放进度时保存年份；
  - **海报左上角角标渲染（`lib/ui/home_view.dart`）**：
    - 在海报左上角叠加 `#2F71E3` 蓝底白字圆角年份标签（`13px` 加粗，无有效年份时自动隐藏）；
    - 在「收藏 / 历史」页卡片悬停显示左上角删除按钮（`✕`）时，年份角标自动让位隐藏避免遮挡。
- **验证**：在 `test/widget_test.dart` 新增年份正则提取、临时目录 SQLite 读写与海报左上角角标/悬停让位 Widget 测试；`flutter analyze` 与 `flutter test`（75 项）全通过。
- **已知边界 / 回滚方式**：少数仅提供极简字段的 `ac=list` 站或精简 JAR 爬虫列表未返回 `vod_year` 时，不会额外批量拉取详情接口，卡片自动不显示年份标签。

---

## v3.18.50
- **版本**：`3.18.50`
- **日期**：`2026-12-05`
- **标题**：按窗口比例响应式放大详情弹窗并自适应 5 列选集网格，充分展示多站源与剧集
- **背景**：此前详情弹窗采用固定 `1020 × 660` 上限，在 `1080p` / `2K` 等大屏桌面窗口中仅占画面中央较小一块区域；当展示 20~30 个片源站点及 20+ 条播放线路时，站点区与线路区仍需滚动且下方 3 列选集仅可见少量集数。
- **改动**：
  - **详情弹窗尺寸与内部分区按比例缩放（`lib/ui/widgets/vod_detail_dialog.dart`）**：
    - 弹窗尺寸升级为响应式比例：`width = clamp(1020, 1640, mq.width * 0.84)`、`height = clamp(660, 980, mq.height * 0.86)`（并兼容更小窗口不溢出）；在 `1920×1080` 下自动展开为约 `1613 × 929`；
    - 同步按高度比例放大「片源站点」容器上限（`height * 0.27`，最高 `260px`）与「播放线路」容器上限（`height * 0.20`，最高 `200px`），宽度 `>= 1360` 时适度加宽左侧元信息栏与海报；
    - 选集网格根据右侧可用宽度自适应列数（`3 / 4 / 5` 列），大屏下常规 30 集电视剧可同屏展示免翻滚。
- **验证**：在 `test/widget_test.dart` 新增 `1920×1080` 响应式大弹窗 Widget 测试（校验 5 列选集布局与尺寸扩展）；`flutter analyze` 与 `flutter test` 全通过。
- **已知边界 / 回滚方式**：在窄窗口（如 `1280×720`）下自动收敛至适配尺寸与 3 列网格，不会出现截断或溢出。

---

## v3.18.49
- **版本**：`3.18.49`
- **日期**：`2026-12-05`
- **标题**：全站聚合卡片与详情弹窗展示全部可用片源站点并支持自由切换
- **背景**：全站搜索（如《谷雨》）会在首页聚合卡片显示 `29 个源`，但此前 `_searchAllSites` 仅累加了 `sources` 计数而丢弃其余站点的 `siteKey`/`vodId`，导致点开详情弹窗后仅加载并展示排在第一的单个站点（如 `TV-鲸鱼`），用户无法在选集起播前查看并自由挑选所有命中的片源站点；从单站分类或豆瓣进入详情时也无法看到其他站点。
- **改动**：
  - **保留全站聚合站源元数据（`lib/core/models.dart`、`lib/core/app_controller.dart`、`lib/ui/home_view.dart`）**：
    - 新增 `AggregatedSiteSource` 并为 `VideoItem` 增加 `matchedSources` 字段；全站搜索聚合阶段按 `siteKey` 严格去重保留所有命中站点的 `siteKey`/`siteName`/`vodId`/`searchMs` 并按健康度与测速排序，`sources` 与 `matchedSources.length` 1:1 对齐；
    - 新增 `discoverSiteSourcesForPreview`（从非全站卡片进入详情时先复用全站/同片源缓存，再高并发轻量检索片名、实时补充其余可用站点）及 `primeKnownSameSources`（直接将已知站源透传给播放页 `loadAllSources` 免二次搜索）。
  - **详情弹窗支持「片源站点 → 播放线路 → 选集」三级自由切换（`lib/ui/widgets/vod_detail_dialog.dart`）**：
    - 详情弹窗上方新增「片源站点（共 N 个）」多行平铺/可滚动切换栏，显示延迟耗时并标注失效率；内置按 `siteKey|vodId` 缓存已加载详情（切回站点瞬间零等待），且单站获取失败仅局部报错、不关闭弹窗，可立即点选其他源；
    - 点选任意剧集后直接从当前选中的站点起播。
- **验证**：在 `test/widget_test.dart` 新增 `Multi-site aggregation & detail switching` 3 项回归测试（4 站去重保留、29 个站点展示/切换/缓存/失败隔离/起播、单站卡片后台自动发现同片源）；`flutter analyze` 与 `flutter test` 全通过。
- **已知边界 / 回滚方式**：站源首次仅按搜索标题聚合（为保证 0ms 开窗速度），部分站可能存在暂无有效线路的情况，点击提示无源后可随时在弹窗内一键改选其余站点。

---

## v3.18.48
- **版本**：`3.18.48`
- **日期**：`2026-12-05`
- **标题**：详情弹窗播放线路改为多行自动换行展示，修复多线路右侧裁切展示不全
- **背景**：此前详情弹窗（`_VodDetailDialog`）的播放线路栏使用单行横向 `SingleChildScrollView + Row`，无换行也无明显滚动指示；当站点返回 7 条以上线路时，右侧线路会被弹窗边界直接裁切，桌面鼠标也难以横滑查看后续线路。
- **改动**：
  - **详情弹窗线路自动换行与滚动上限（`lib/ui/widgets/vod_detail_dialog.dart`）**：
    - 将单行横向 `Row` 替换为 `Wrap(spacing: 8, runSpacing: 8)`，使 7~18 条常见线路在弹窗内多行完整展开、一眼可见；
    - 外层限制最大高度 `116px` 并配合垂直 `Scrollbar` + `SingleChildScrollView`（及独立 `_sourceScrollCtrl` 并在 `dispose` 释放），在超多线路（20+ 条）时支持滚轮/滚动条上下浏览，避免挤压下方选集网格空间；
    - 为 `_SourcePill` 文本增加 `Flexible` 单行省略兜底，防止超长线路名导致横向溢出。
- **验证**：在 `test/widget_test.dart` 新增 `VodDetailDialog route wrapping` 2 项 Widget 测试，覆盖 12 条线路自动换行完整显示切换及 32 条线路高度受限+纵向滚动切换；`flutter analyze` 与 `flutter test` 全通过。
- **已知边界 / 回滚方式**：播放页右侧面板（`PlayerView`）此前已采用 `Wrap` 展示线路，不受影响。

---

## v3.18.47
- **版本**：`3.18.47`
- **日期**：`2026-12-05`
- **标题**：同片源聚合改用精确片名匹配，彻底消除子串误切异名片问题
- **背景**：此前 `loadAllSources` 在规范化全等未命中时采用双向 `.contains()` 子串匹配，导致播放《千王之王重出江湖粤语》时误将《重出江湖》等含部分子串的异名影片纳入「同片源」，造成手动切换或自动换源跳错剧集。
- **改动**：
  - **同片源精准匹配（`lib/core/app_controller.dart`）**：
    - 新增 `AppController.matchSameSourceCandidate` 与标题签名解析（`_extractTitleSignature`）：优先匹配 `normName` 完全一致的条目；次优仅在剥离括号及常见版本/语种/画质/年份后缀（`粤语版`、`国语版`、`双语`、`4K`、`HD`、`(1996)` 等）后**核心主片名 100% 相等且语种不冲突**时才匹配；
    - 彻底移除 `.contains()` 任意子串模糊匹配；将 `_sourceCache` 键值升级为 `v2|...` 以隔离旧误匹配缓存。
  - **同片源卡片悬浮提示补全（`lib/ui/player_view.dart`）**：在 `_SameSourceChip` 的 Tooltip 中追加显示目标站点实际匹配到的 `片名`，便于核对。
- **验证**：在 `test/widget_test.dart` 新增 `Same-source exact matching` 3 项回归测试覆盖《千王之王重出江湖粤语》拒绝误匹配《重出江湖》/《千王之王》/《千王之王重出江湖国语》、命中括号及版本变体、以及真实 `loadAllSources` 过滤；`flutter analyze` 无告警，`flutter test` 全通过。
- **已知边界 / 回滚方式**：当原片名明确携带「粤语」或「国语」标签时，仅匹配相同语种、双语或版本变体，不跨语种匹配。

---

## v3.18.46
- **版本**：`3.18.46`
- **日期**：`2026-12-04`
- **标题**：全站搜索极速首屏直出、消除死站重发与测速优先调度
- **背景**：此前全站搜索需要等待全部站源与慢速/超时站点跑完后才一次性刷新列表，且 CMS 站点在遇到死站超时或明确返回空数组 `[]` 时仍会冗余二次请求 `ac=list`，导致常见搜索需等待 3~10 秒以上才看到结果。
- **改动**：
  - **消除冗余 HTTP 往返并收紧批量超时（`lib/core/cms_engine.dart`、`lib/core/spider_engine.dart`）**：
    - 新增全站批量搜索专用 `_searchDio`（4s 连接 / 6s 接收），通过 `_getWithStatus` 区分传输层异常与合法空列表响应：在 `fastBatch` 模式下遇到超时/报错或合法空 `[]` 时立即返回，不再二次请求 `ac=list`；若站点不支持 `ac=videolist` 而通过 `ac=list` 成功返回，则记住站点偏好供后续直连。
    - 为 `SpiderEngine.search` 增加可配置超时与重试次数参数，全站批量搜索收紧为 `12s`、单次尝试；同片源聚合 `loadAllSources` 同步启用 `fastBatch`。
  - **流式首屏渲染、高并发测速调度与结果缓存（`lib/core/app_controller.dart`）**：
    - 全站搜索（`_searchAllSites`）支持流式去重合并：首个命中站点返回后立即渲染海报网格，后续命中按 `180ms` 节流增量合入并优先置顶多源/精确匹配结果，彻底告别长时间黑屏等待；
    - 依据 `sitePings` 与会话搜索耗时统计 `_siteSearchStats` 优先调度健康快站，将 CMS 搜索并发从 `8` 提升至 `24`（单站超时收紧至 `6s`）；
    - 新增 3 分钟全站搜索短期内存缓存（同名重复搜索 0ms 瞬出），并在 `reloadHome()` 中支持点击刷新图标携带 `forceRefresh` 重新搜索当前词。
  - **首页搜索进行中轻量进度指示（`lib/ui/home_view.dart`）**：首屏海报已出但后台仍有站点扫描时，顶部工具栏下方叠加 2px 青色细进度条并在底部实时显示扫描进度，不阻塞卡片点击操作。
- **验证**：在 `test/widget_test.dart` 新增 4 项测试覆盖 `CmsEngine.search(..., fastBatch: true)` 防重发与偏好记忆、流式首屏返回与 3 分钟缓存及强刷绕过、速度优先调度与取消防串扰、`HomeView` 流式进度条渲染；`flutter analyze` 无告警，`flutter test` 全通过。
- **已知边界 / 回滚方式**：结果缓存保留 3 分钟或于配置站点列表变更时自动失效，点击首页右上角刷新按钮可立即强制重新拉取全站。

---

## v3.18.45
- **版本**：`3.18.45`
- **日期**：`2026-12-04`
- **标题**：精简播放页底部选项栏文字，移除复选框括号说明
- **背景**：播放页底部「自动连播下一集」「异常自动换源」「拦截插播广告」三项复选框后缀括号说明（如「（默认开启…）」）较冗长，按用户反馈移除括号补充文本，使控制栏更简洁清爽。
- **改动**：
  - **播放器控制栏文案精简（`lib/ui/player_view.dart`）**：将三个 `_CheckOption` 文案统一精简为 `自动连播下一集`、`异常自动换源`、`拦截插播广告`。
- **验证**：同步更新 `test/widget_test.dart` 控件文本断言并校验全部三项精简标签渲染，`flutter analyze` 与 `flutter test` 全通过。
- **已知边界 / 回滚方式**：纯 UI 文案精简，不改变任何默认开启状态或持久化行为。

---

## v3.18.44
- **版本**：`3.18.44`
- **日期**：`2026-12-04`
- **标题**：新增播放无画面 / 起播失败自动检测与二级备用换源
- **背景**：部分站源偶发详情空线路、提示横幅伪线路（如「免费分享！切勿上当！」）、蜘蛛解析不支持网页/返回空地址、或流加载报错/死链超时/仅有进度却无视频画面，此前播放器停留在黑屏 `0:00 / --:--` 等待用户手动点击换源。
- **改动**：
  - **底层错误与结束原因透传（`lib/core/mpv_player_service.dart`）**：在 `MpvStateSnapshot` 新增 `endReason` 与 `errorMessage`，原生直出模式接收 `onEndFile(reason)`（区分正常 EOF 与 `4=ERROR` 加载报错），纹理模式监听 `Player.stream.error`。
  - **首帧健康监控与二级自动换源（`lib/core/app_controller.dart`）**：
    - `openDetail` / `playEpisode` 捕获详情空/Spider异常/解析异常/`mpv.open` 异常；`_startMpvPolling` 每秒调用 `evaluateStartupHealth` 检测是否拿到有效视频宽高（`width > 0 && height > 0` 即锁定正常播放，未出画时若遇报错/未进正片即 EOF/有进度无画面/10s 无缓冲超时/14s 缓冲总超时则判失败，暂停状态不误触发）；
    - 自动优先过滤明显提示横幅线路并尝试当前站点其余备用线路，当前站全部线路失败后自动等待并挑选「同片源（`sameSources`）」中集数覆盖当前集且延迟最低的备用站点接力起播（单轮最多跨站尝试 5 次，绝不改动首页已选/默认站点）。
  - **播放器开关（`lib/ui/player_view.dart`）**：在底部控制栏新增「异常自动换源（默认开启，起播失败或无画面时自动切备用源）」复选框（`tvbox_autoswitch` 持久化）。
- **验证**：新增 `evaluateStartupHealth`、`pickNextLineIndex`、`pickNextSameSource`、端到端 `_AutoFailoverTestController` 自动切换线路/同片源状态机测试及 `PlayerView` 开关交互测试；`flutter analyze` 与 `flutter test` 全通过。
- **已知边界 / 回滚方式**：跨站自动换源依赖配置源中的可搜索站点返回同名「同片源」；在底部取消勾选「异常自动换源」即可恢复纯手动换源控制。

---

## v3.18.43
- **版本**：`3.18.43`
- **日期**：`2026-12-04`
- **标题**：播放页内切换同片源不再改动首页已选/默认站点
- **背景**：此前 `AppController.openDetail` 与 `playFromPreloadedDetail` 在加载影片详情后会顺带把全局 `activeSiteKey` 覆写为 `detail.siteKey`。当用户在首页选中或设为默认某个站源（如 `TV-暴风`）或处于「豆瓣热播」时，点进影片后若通过「同片源」切换到其他站点（如 `TV-量子`），不仅顶部站源下拉栏会被连带改写成量子、导致「★ 已是默认」消失，关闭播放器返回首页时还会触发 `shouldReloadHome` 重载首页列表，造成首页选中站点跳动。
- **改动**：
  - **解耦播放站点与首页浏览站点（`lib/core/app_controller.dart`、`lib/ui/player_view.dart`）**：
    - 移除 `playFromPreloadedDetail` 与 `openDetail` 中修改 `activeSiteKey` 的逻辑，使 `activeSiteKey` 专职维护用户在首页顶部栏主动切换的浏览/默认站点；
    - 在 `AppState` 新增只读计算属性 `playingSiteKey`（优先取 `currentDetail?.siteKey`，未加载详情时回退到 `activeSiteKey`），并将播放器 OSD 站点名与底部面板「同片源」当前高亮判断统一切换至 `st.playingSiteKey`（而起播、历史记录保存、收藏判定原本即基于 `detail.siteKey`，行为保持一致）。
- **验证**：新增 `playingSiteKey` 隔离性单测、`playFromPreloadedDetail`/`closePlayer` 首页站点不变测试及 `PlayerView` 同片源高亮测试；执行 `flutter analyze` 与 `flutter test` 全通过。
- **已知边界 / 回滚方式**：首页站点仅在用户主动切换站点、修改配置源或关闭豆瓣开关时变更，不受播放页换源影响；如需回退可恢复至 `v3.18.42`。

---

## v3.18.42
- **版本**：`3.18.42`
- **日期**：`2026-12-04`
- **标题**：放开非豆瓣站源海报下载并发限制，仅保留豆瓣图床 6 并发限流
- **背景**：`v3.18.41` 统一将豆瓣与站源海报纳入磁盘持久化缓存并施加了全站并发限制（`_siteDownloadGate` 与 `HttpClient.maxConnectionsPerHost = 6`）。对于风控较宽松的第三方视频站源图床，保持原有不限并发拉取更能发挥首轮加载速度优势，仅需对豆瓣图床保留并发保护。
- **改动**：
  - **海报下载并发策略调整（`lib/ui/widgets/poster_image_provider.dart`）**：移除 `_siteDownloadGate` 与 `_sharedPosterClient.maxConnectionsPerHost = 6` 全局限制，抽离 `_fetchWithPosterPolicy` 仅对豆瓣图床（`*.douban.com` / `*.doubanio.com`）保留 `_doubanDownloadGate`（最多 6 并发），非豆瓣普通/自定义站源海报恢复完全放开并发下载，并完整保留统一磁盘缓存（`500 MB / 30 天`）及已缓存图片 0 排队直读解码机制。
- **验证**：新增 `loadPosterBytesWithCache` 并发策略测试，验证豆瓣 URL 并发峰值严格受限于 6、非豆瓣 URL 可全并发拉取；`flutter analyze` 无报错，`flutter test` 全通过。
- **已知边界 / 回滚方式**：如需对特定站点也限流可随时恢复信号量或主机连接上限；如需代码回退可恢复至 `v3.18.41`。

---

## v3.18.41
- **版本**：`3.18.41`
- **日期**：`2026-12-03`
- **标题**：全站海报磁盘持久化缓存（可自定义自动清理策略）与豆瓣片单实时拉取＋离线快照降级保护
- **背景**：此前 `DoubanPosterImage` 与站源普通海报均仅依赖进程内 `imageCache`，每次关闭软件即清空缓存并在下次启动时重新向图床并发全量拉图，既影响二次打开加载速度，也增加豆瓣图床频控风险；同时 `DoubanRepository` 采用 8 分钟固定内存缓存，未能兼顾「每次重开实时拉取最新片单」与「限流/断网时不白屏」的双重需求。
- **改动**：
  - **全站海报磁盘缓存与并发限流（`lib/core/poster_disk_cache.dart`、`lib/ui/widgets/poster_image_provider.dart`、`lib/ui/widgets/common_widgets.dart`）**：新增 `PosterDiskCache`，统一将豆瓣海报与全部普通站源海报按 URL SHA-256 原子落盘至 `data/cache/posters/`（仅在图片解码合法后写盘，避免防盗链错误页污染；坏文件解码失败自动剔除重下），命中缓存时 0 网络请求直接解码并刷新访问时间戳；将 `posterImageProvider` 普通直连地址统一收口至 `SitePosterImage`（保留失败后同域 `Referer` 自动回退），并为 `_sharedPosterClient` 配置 `maxConnectionsPerHost = 6` 及豆瓣/站源并发下载信号量防止突发并发触发风控；
  - **豆瓣片单启动实时拉取＋兜底快照（`lib/core/douban_repository.dart`、`lib/core/app_controller.dart`）**：移除跨重启固定过期时效，每次打开软件首次加载榜单均实时向豆瓣请求最新片单（单次运行内切换分类仍复用内存缓存、手动点刷新仍强制直连）；成功数据自动持久化至 `data/cache/douban/lists/`，若遭遇断网或 `403/418/429` 频控则自动进入 10 分钟冷却保护并无缝降级展示上次缓存片单（底部标注「离线缓存」并轻提示）；
  - **自定义自动清理策略与管理面板设置（`lib/core/app_controller.dart`、`lib/ui/widgets/modals.dart`）**：新增 `posterCacheMaxDays`（默认 `30 天`，`tvbox_poster_cache_days`）与 `posterCacheMaxMb`（默认 `500 MB`，`tvbox_poster_cache_max_mb`）持久化配置，启动 5 秒后后台低优先级自动按保留天数及最久未访问（LRU）淘汰超限海报（压回 90% 安全水位）；在「系统与配置管理」弹窗提供 `7天/15天/30天/90天/不限/自定义` 与 `200MB/500MB/1GB/2GB/不限/自定义` 选项，并保持与「清理缓存」一键清空联动。
- **验证**：更新 `PosterImageProvider` 路由断言，新增 `PosterDiskCache` 命中/淘汰单测、`DoubanRepository` 跨重启实时拉取与 403/429 降级快照测试，以及「管理」弹窗海报保留天数/容量上限交互控件测试；`flutter analyze` 与 `flutter test` 全通过。
- **已知边界 / 回滚方式**：磁盘缓存全部隔离于 `data/cache/` 下，可在「管理 → 清理缓存」随时手动一键清空；将「海报保留」或「海报上限」设为 `不限` 即停用对应维度的自动淘汰；如需代码回退可恢复至 `v3.18.40`。

---

## v3.18.40
- **版本**：`3.18.40`
- **日期**：`2026-12-03`
- **标题**：新增无大厅「豆瓣热播」内置入口（点击海报直进全站搜索），并在「管理」弹窗提供功能开关（默认开启）
- **背景**：此前 KimBoxTV 仅支持按配置站源分类浏览，未内置豆瓣热榜发现入口；参考 KimBoKu 单分类视图，去掉 Netflix 风格推荐大厅，让用户启动即可直接逛豆瓣热播榜单，点击海报自动清洗片名并直进全站资源搜索。
- **改动**：
  - **豆瓣热播数据源（`lib/core/douban_repository.dart`、`lib/core/models.dart`）**：新增 `DoubanRepository`，接入豆瓣 `rexxar` 榜单接口（覆盖实测可用的 **24 类榜单**：`近期热门电影` 499 部、`豆瓣热门` 322 部、`影院热映`、`热播电影`、`Top250`、`热播剧集`、国产/美/韩/日剧、`热门动漫`、`纪录片`、热播/国内/国外综艺，以及电影/剧集口碑榜、实时榜与科幻/喜剧/动作/爱情片榜），提供 8 分钟内存分页缓存、并发请求合并与 `searchKeyword` 片名清洗；为 `VideoItem` 新增 `doubanScore` 字段展示豆瓣评分；
  - **控制流与默认落点（`lib/core/app_controller.dart`）**：新增内置虚拟站 `builtin://douban` 与 `doubanHotEnabled` 持久化开关（默认开启）；未设固定默认站点或尚未添加配置源时自动进入「豆瓣热播」，若已将具体资源站设为默认则优先尊重该站点；支持下滑无限续页加载及豆瓣态强制全站搜索（无配置源时保持当前榜单并 Toast 提示先添加配置源）；
  - **管理弹窗开关与首页卡片交互（`lib/ui/widgets/modals.dart`、`lib/ui/home_view.dart`）**：在「管理」弹窗新增「豆瓣热播：开启（默认）/ 关闭」开关；开启时顶部站点下拉首位固定显示 `🔥 豆瓣热播`（支持设为默认），卡片隐藏不可用收藏按钮、展示金色 `★ 评分`、列表上方展示「点海报即在已启用站点搜索该片，不进豆瓣详情」提示条，点击海报自动清洗片名填入搜索框并触发全站搜索。
- **验证**：新增 `DoubanRepository` 解析/清洗/缓存单测、`AppController` 豆瓣虚拟站及开关状态流转测试，以及 `HomeView`（含 `1.6x` 字体缩放防溢出与点击直进搜索）和 `showConfigManagerDialog` 开关控件测试；`flutter analyze` 无报错，`flutter test` 全通过。
- **已知边界 / 回滚方式**：豆瓣榜单依赖公开移动端接口，若短时频控或断网会在网格区显示错误提示并可通过右上角刷新重试；在「管理」弹窗中关闭「豆瓣热播」开关即可即时退回原站点行为，或代码层面回退至 `v3.18.39`。

---

## v3.18.39
- **版本**：`3.18.39`
- **日期**：`2026-11-30`
- **标题**：全界面统一按钮、弹窗、分类筛选标签、下拉菜单与详情选集的鼠标悬停白色边框焦点效果
- **背景**：此前白色悬停边框仅覆盖首页影片海报与播放页部分控制区，系统管理与更新弹窗按钮、首页分类/筛选标签、站点下拉选择器菜单项以及详情选集弹窗仍采用深灰底色或青色悬停框，桌面鼠标游走时的视觉焦点规范尚未完全拉齐。
- **改动**：
  - **全局通用按钮与弹窗统一（`common_widgets.dart`、`update_dialog.dart`）**：将 `KimButton.hoverBorderColor` 默认值设为 `Colors.white`，覆盖系统与配置管理、更新弹窗及全部内置弹窗按钮，并将 `UpdateAvailableDialog` 右上角关闭按钮替换为 `KimButton`；
  - **下拉选择框与菜单项补全（`common_widgets.dart`）**：将 `KimDropdown` 升级为有状态控件并抽离 `_KimDropdownItemTile`，下拉触发框及展开后的站点/参数列表每一条启用项在鼠标悬停时均绘制圆角白色边框与柔和白光；
  - **首页分类与筛选标签统一（`home_view.dart`）**：为 `_TabPill`（`⭐ 收藏`、`🕘 历史`、全部分类）及 `_FilterChip`（虫包站源筛选项）接入白色悬停边框与柔和白光（零尺寸抖动）；
  - **详情与选集弹窗统一（`vod_detail_dialog.dart`）**：将右侧面板 `_SourcePill`（播放线路）、`_EpisodeTile`（剧集网格）及右上角收藏/关闭按钮统一改为鼠标悬停白色边框反馈，并完整保留历史剧集与当前线路的青色选中态。
- **验证**：新增 `UpdateAvailableDialog`、`HomeView` 分类/筛选标签、`KimDropdown` 展开菜单及 `VodDetailDialog` 右侧面板 4 组悬停白边控件测试；`flutter analyze --no-fatal-infos` 无问题、`flutter test`（41/41）全通过，Windows Release 实机验收通过。
- **已知边界 / 回滚方式**：纯前端桌面悬停视觉一致性优化，无接口或数据格式变更；如需回退版本可还原至 `v3.18.38`。

---

## v3.18.38
- **版本**：`3.18.38`
- **日期**：`2026-11-30`
- **标题**：播放器「展开」按钮改为红底白字，并统一播放页核心按钮与展开面板控件的鼠标悬停白色边框高亮
- **背景**：播放页信息栏「展开 ▾」按钮此前沿用灰底样式，与左侧红底白字「主页」按钮视觉主次不够呼应；同时「主页」「展开」以及展开面板内的播放源线路、选集、同片源卡片和「用 PC 播放器播放」缺少统一的白色悬停外框焦点反馈。
- **改动**：
  - **共享悬停白框辅助样式（`common_widgets.dart`）**：抽离 `kimHoverBorderShadow` 与 `kimHoverBorderForeground` 辅助函数，在鼠标悬停时通过 `foregroundDecoration` 绘制不引发尺寸跳变的 `1.5px` 白色边框与柔和白光，并为 `KimButton` 增加可选 `hoverBorderColor` 参数；
  - **「展开」改红底白字及播放页悬停高亮统一（`player_view.dart`）**：将信息栏「展开 ▾ / 收起 ▴」切换为 `KimButtonVariant.primary`（`#E50914` 红底白字），并为「主页」（`_CtrlLabelButton`）、「展开 ▾」、播放源线路（`_SourceChip`）、选集列表（`_EpisodeChip`）、同片源卡片（抽离 `_SameSourceChip`）及「🚀 用 PC 播放器播放」统一接入白色悬停边框反馈。
- **验证**：新增 `PlayerView` 主页/展开按钮与展开面板 4 类按钮/卡片的鼠标悬停白边控件测试；`flutter analyze --no-fatal-infos` 无问题、`flutter test`（37/37）全通过，Windows Release 实机验收通过。
- **已知边界 / 回滚方式**：纯 UI 视觉交互增强，无接口或数据格式变更；如需回退版本可还原至 `v3.18.37`。

---

## v3.18.37
- **版本**：`3.18.37`
- **日期**：`2026-11-30`
- **标题**：全面体检修复播放状态并发竞争、本地代理 SSRF/内存边界、Win32 双击误暂停与 UI 生命周期缺陷
- **背景**：在 `v3.18.36` 后的全仓代码体检中，发现多处跨异步竞态、Win32 原生消息时序、本地 HTTP 代理安全/内存与 UI 生命周期边界隐患（包含切集/停播错乱、退出播放后历史偶发回写、双击全屏后误暂停、重定向绕过私网限制与大字体下卡片溢出等）。
- **改动**：
  - **播放控制与状态并发收敛（`app_controller.dart`、`mpv_player_service.dart`、`jvm_bridge.dart`）**：为加载链路与播放器操作引入 `_catSeq` 与 `_opSeq` 序号守卫；在 `playEpisode`、`closePlayer` 与 `_maybeAutoNext` 中完整重置计时器、`_eofHandled` 与详情/轨道/调试状态，并为 `saveHistory()` 增加 `playerOpen` 守卫；修复 `JvmBridge` 并发启停导致的状态标识与孤儿进程残留问题，并为异步更新/刷新链路补齐 `mounted` 与 `applyUpdate()` 异常兜底；
  - **Win32 原生宿主交互与事件隔离（`native_mpv_host.h`、`native_mpv_host.cpp`）**：新增 `suppress_next_lbutton_up_` 屏蔽双击全屏（`WM_LBUTTONDBLCLK`）后随附 `WM_LBUTTONUP` 触发的误单击暂停；新增 `expecting_start_file_` 与 `media_gen_` 隔离旧片源迟到的 `MPV_EVENT_END_FILE` 切集事件；
  - **本地 HTTP 代理与解析加固（`local_http_server.dart`、`hls_ad_filter.dart`、`config_parser.dart`）**：为 `/api/seg` 与 `/api/img` 新增首跳及 5 跳内重定向目标私网/环回校验与跨站凭据（`Cookie`/`Authorization`）剥离，`/api/img` 改用流式分块读取并强制 6 MB 上限，`sniffMedia` 超时保留已读前段字节；正确解析协议相对 URI（`//...`）并防护畸形配置与异常 `sites` 类型；
  - **更新弹窗与界面生命周期优化（`modals.dart`、`update_dialog.dart`、`home_view.dart`、`player_view.dart`）**：增加 `cleanUpdateCache()` 同步清除角标状态，弹窗应用更新失败时不误关对话框；关闭弹窗/下拉菜单后通过 `!videoObscured` 补触发更新提醒；全屏控制栏计时器避开模态弹窗遮挡，卡片 Grid 信息区高度随系统字体缩放适配。
- **验证**：新增 6 项核心与控件回归测试覆盖上述修复，`flutter analyze --no-fatal-infos` 无问题、`flutter test`（35/35）全通过，Windows Release 构建验收通过。
- **已知边界 / 回滚方式**：本次为缺陷修复与稳定性加固版本，不涉及数据库结构变更；如需回退版本可还原至 `v3.18.36`。

---

## v3.18.36
- **版本**：`3.18.36`
- **日期**：`2026-11-30`
- **标题**：新增发现新版本自动弹窗与一站式下载安装弹窗，管理面板支持「弹窗提醒」开关并记忆
- **背景**：此前后台检测到 GitHub Release 新版本时仅弹出顶部 7 秒轻提示与「管理」按钮小红点，用户若未注意或重启后便会因为被记入 `tvbox_upd_seen` 而不再提示，且观看版本更新日志、下载进度和触发安装必须额外点进「管理」面板。
- **改动**：
  - **自动弹窗配置记忆与触发控制（`app_controller.dart`、`home_view.dart`）**：新增 `updatePopupEnabled`（持久化于 `data/settings.json` 的 `tvbox_upd_popup`，默认开启）；调整为仅用户主动点击「忽略此版本」才持久化跳过，点击「稍后再说」仅本次启动不再重弹；正在播放影片（`playerOpen == true`）或打开了其他弹窗时不抢占画面，退回首页后再自动弹出；
  - **「管理」面板切换开关（`modals.dart`）**：在「管理 → 版本更新」栏增加 **`弹窗提醒：开启 / 关闭`** 按钮，随时切换并即时记忆保存（关闭时仍保留红点与轻提示）；
  - **一站式更新弹窗（`update_dialog.dart`）**：展示当前/新版本号、安装形态、包体积、可滚动 Release 更新日志，支持直接在弹窗内点「立即更新」实时显示下载百分比与进度条，校验完成后安装版直接拉起安装程序并退出旧版（便携版打开 `data\updates` 目录）。
- **验证**：新增 `shouldAutoPromptUpdate` / `shouldShowUpdateBadge` / `tvbox_upd_popup` 持久化单元测试及 `UpdateAvailableDialog` 下载/忽略交互控件测试；`flutter analyze` 无报错、`flutter test`（29/29）全通过，Windows Release 验证后打包发布。
- **已知边界 / 回滚方式**：便携版仍保持打开更新目录手动解压覆盖以防误删运行中的 `data/` 目录；如需回退版本可还原至 `v3.18.35`。

---

## v3.18.35
- **版本**：`3.18.35`
- **日期**：`2026-11-29`
- **标题**：影片海报卡片新增鼠标悬停 `2px` 白色边框高亮效果
- **背景**：网格列表中的影片卡片在鼠标悬停时原先仅切换 `1px` 深灰边框，在深色海报矩阵背景上不够醒目，鼠标当前指向的影片位置不够直观。
- **改动**：
  - **白色悬停边框与微光（`home_view.dart`）**：在 `_VideoCard` 悬停态通过 `foregroundDecoration` 绘制完整 `2px` 白色外框（覆盖四边不被海报封面遮挡），并在阴影层叠加柔和白色微光，配合上浮 `4px` 动效让桌面端悬停焦点一目了然。
- **验证**：`flutter analyze` 无报错、`flutter test`（27/27）全通过，Windows Release 实机验收悬停视觉效果后打包发布。
- **已知边界 / 回滚方式**：纯 UI 悬停样式优化，无逻辑或接口变更；如需回退版本可还原至 `v3.18.34`。

---

## v3.18.34
- **版本**：`3.18.34`
- **日期**：`2026-11-29`
- **标题**：统一详情与选集弹窗的 `KimTheme.cyan`（`#22D3EE`）主题配色及悬停蓝框高亮
- **背景**：在 `v3.18.33` 新增双栏详情弹窗后，选中的播放线路标签仍采用浅灰白底色，普通剧集悬停时底色变亮而历史集与软件主状态标签（如「更新至第25集」所用的 `KimTheme.cyan`）配色不够统一，视觉层次需要进一步对齐。
- **改动**：
  - **统一 `KimTheme.cyan`（`#22D3EE`）主题高亮（`vod_detail_dialog.dart`）**：将已选播放线路标签改为 `KimTheme.cyan` 实心底色 + 深色文字（与「管理」高亮按钮一致），历史所在剧集改为 `KimTheme.cyan` 半透底色 + `1.5px` 同色边框与播放箭头，同步对齐左侧历史记录框与线路圆点配色；
  - **悬停仅亮边框不变底色（`_EpisodeTile`、`_SourcePill`）**：鼠标悬停在未选中线路或普通剧集上时保持原卡片底色（`KimTheme.cardBg`）不变，仅显示 `KimTheme.cyan` 高亮边框。
- **验证**：`flutter analyze` 无报错、`flutter test`（27/27）全通过，Windows Release 实机确认弹窗配色一致与悬停手感后打包发布。
- **已知边界 / 回滚方式**：纯 UI 配色微调，无接口或数据格式变更；如需回退版本可还原至 `v3.18.33`。

---

## v3.18.33
- **版本**：`3.18.33`
- **日期**：`2026-11-29`
- **标题**：新增双栏影片信息与选集弹窗（含历史剧集高亮）及管理面板「播放设置」切换
- **背景**：此前点击影片卡片会直接进入全屏/内嵌播放器并自动开播，用户无法在起播前先预览剧名、海报、状态、导演/主演、完整剧情简介与多线路分集列表；同时部分场景仍希望保留一键直接开播的速度，且观看历史列表点击后需要始终直接续播。
- **改动**：
  - **双栏影片详情与选集弹窗（`vod_detail_dialog.dart`）**：左栏展示海报、片名、年份/地区/类型、更新状态、上次播放进度条（若有历史记录）、导演/主演与可滚动简介；右栏展示 `选集播放 · 共 N 集`、收藏星标与关闭按钮、播放线路切换与 3 列剧集网格；自动定位并高亮上次播放所在线路与集数（蓝灰底色 + 青色边框），点击高亮集带断点续播，点击其他集从头起播且不重复请求详情接口；
  - **播放模式配置与持久化（`app_controller.dart`、`modals.dart`、`home_view.dart`）**：在 `AppState` 与 `settings.json`（`tvbox_click_play_mode`）新增 `播放设置：信息（默认）/ 直接播放`，并在「管理」弹窗中随时切换即时记忆；首页/分类/搜索/收藏卡片点击遵循「播放设置」，而「观看历史」列表始终保持点击直接续播。
- **验证**：新增 `clickPlayMode` 持久化、`resolveInitialSourceIndex`/`resolveHistoryEpisodeMatch` 与 `VodDetailDialog` 第 3 集高亮点击续播控件测试；`flutter analyze` 无报错、`flutter test`（27/27）全通过，Windows Release 实机验收配色与交互通过后打包发布。
- **已知边界 / 回滚方式**：播放器内部切换「同片源/换源」仍保持直接切流播放，不额外弹窗；如需回退版本可还原至 `v3.18.32`。

---

## v3.18.32
- **版本**：`3.18.32`
- **日期**：`2026-11-29`
- **标题**：清理影片详情简介中的 HTML 实体（如 `&nbsp;`）与富文本多余空白
- **背景**：部分 CMS / 虫包站源返回的 `vod_content`（剧情简介）直接源自网页富文本（夹杂 `<p>&nbsp;&nbsp;&nbsp;&nbsp;...</p>`、`<br/>`、`&ldquo;`、`&#39;` 等），此前详情解析仅剥离 `<...>` 标签而未解码 HTML 实体，导致播放页简介中充斥大段 `&nbsp;` 字样影响阅读。
- **改动**：
  - **共享 HTML 富文本清洗工具（`models.dart`）**：新增 `cleanHtmlText`，先将 `<br>`、`</p>`、`</div>` 等块级闭合标签保留为换行，剥离剩余 HTML 标签后执行两轮命名/十进制/十六进制（含双重转义 `&amp;nbsp;`）HTML 实体解码，最后合并连续 `&nbsp;` / 全角空格 / 多余空白并保留清晰分段；
  - **统一详情解析入口（`cms_engine.dart`、`spider_engine.dart`）**：将 `CmsEngine.getDetail` 与 `SpiderEngine.getDetail` 的 `vod_content` 清洗逻辑统一切换为 `cleanHtmlText`。
- **验证**：在 `widget_test.dart` 补全 `cleanHtmlText` 标签剥离、命名/数字/双重实体解码与 `&nbsp;` 折叠单元测试；`flutter analyze` 无报错、`flutter test`（25/25）全通过，Windows Release 实机验证简介展示清爽后打包发布。
- **已知边界 / 回滚方式**：如源站本身简介文本中包含人为重复粘贴的两段文字，仅规范空白与段落格式、不擅自删减正文句段；如需回退版本可还原至 `v3.18.31`。

---

## v3.18.31
- **版本**：`3.18.31`
- **日期**：`2026-11-29`
- **标题**：搜索框新增在线影视片名联想下拉候选，支持拼音首拼 / 全拼转中文搜索
- **背景**：本地客户端未保存全网影视片库索引，绝大多数直连 CMS 站点与虫包仅支持中文片名关键词搜索；用户在搜索框直接输入片名首拼（如 `swkhrml`、`lldq`、`qyn`）直接提交搜索往往无结果，亟需在搜索输入阶段将首拼即时联想为对应中文正片片名。
- **改动**：
  - **双源并行片名联想服务（`search_suggest_service.dart`）**：并行查询优酷搜库与爱奇艺在线联想接口，支持中文关键词、全拼及拼音首字母缩写；`parseAndMerge` 自动去重合并、保留剧种与年份标签（如 `电视剧 · 2026`），并对「深度解读 / 解说 / 花絮 / 直播 / 预告 / 开播时间 / 全集」等衍生噪音词降权，优先展示纯净正片片名，内置 10 分钟内存缓存与 2.5 秒单源超时降级；
  - **搜索栏悬浮候选浮层与防失焦点击交互（`home_view.dart`）**：输入时防抖 220ms 自动展示候选片名下拉列表，支持鼠标点击选词、方向键 `↑ / ↓` 切换高亮、`Enter` 提交及 `Esc` 收起；通过共享 `TapRegion(groupId: 'search_suggest')` 接管输入框与浮层的失焦行为，避免鼠标按下候选条目时因 `TextField` 默认 `onTapOutside` 提前关闭浮层导致仍按原首拼搜索。
- **验证**：补充 `SearchSuggestService.parseAndMerge` 首拼排序与去重单元测试，以及 `HomeView` 模拟输入 `swkhrml` 并点击「十万狂花入梦来」替换搜索全流程组件测试；`flutter analyze` 无报错、`flutter test`（24/24）全通过，Windows Release 实机验收通过后打包发布。
- **已知边界 / 回滚方式**：在线联想依赖外网访问，离线或两处联想接口不可达时会自动静默退回普通直接搜索模式；如需回退版本可还原至 `v3.18.30`。

---

## v3.18.30
- **版本**：`3.18.30`
- **日期**：`2026-11-29`
- **标题**：完善无后缀 / `.txt` / Base64 配置源与伪装图片后缀（`.jpg`/`.png`）虫包加载兼容
- **背景**：大量第三方 TVBox/FongMi 配置接口不带 `.json`/`.txt` 后缀、夹杂注释/尾随逗号、采用换行/URL-Safe Base64 或伪装二进制头 + `**`；同时大量数据源会将 `spider` 甚至单个站点的 `jar` 伪装成 `.jpg`/`.png` 等图片后缀或拼接真实图片头，导致单站独立 `jar` 丢失、Java 下载器被图床/UA 拦截超时，或 `looksLikeZip` 校验失败无法加载虫包。
- **改动**：
  - **全字节配置解析与文案更新（`config_parser.dart`、`home_view.dart`、`modals.dart`）**：`ConfigParser.load` 改按原始字节拉取并新增 `parseBytes` / `_extractAfterDoubleStarBytes` / `_decodeBase64Text` / `stripTrailingCommas`，通吃无后缀、`.txt`、`.json`、带换行/无填充 URL-Safe Base64 与二进制头 + `**` 配置；同步更新「添加配置源」提示文案；
  - **单站 `jar` 与相对路径补全（`models.dart`、`config_parser.dart`、`app_controller.dart`）**：为 `SiteInfo` 增加 `jar` 与 `effectiveJar`，自动按配置 `baseUrl` 解析相对路径 `spider` 与单站 `jar`（保留 `;md5;` 后缀），并将所有虫包预热/首页/分类/搜索/详情/同片源/起播切换为 `site.effectiveJar(state.spiderJar)`；带查询参数的 `.js?v=...` 也不再误判为 DEX 虫包；
  - **伪装虫包预拉取、图头剥离与本地标准 `.jar` 中转（`spider_jar_resolver.dart`、`local_http_server.dart`、`spider_engine.dart`）**：Dart 侧以 FongMi UA（失败自动回退桌面浏览器 UA + Referer）下载并缓存至 `data/cache/spiders/`，通过 ZIP EOCD 偏移校验精确剥离图包前缀字节，再经本地回环服务（`/api/spider-jar/<token>.jar`）以标准 `.jar` + 实测 MD5 提供给 JVM 伴侣，兼顾防拦截、防删包与加壳解密流程。
- **验证**：新增 `ConfigParser`、`SpiderJarResolver` 等 3 组单元测试，`flutter analyze` 零报错、`flutter test`（22/22）全通过，Windows Release 实机验证 `https://ys.cxkjg.cn/api/provide/tvbox` 与 `https://szyyds.cn/tv/x.json` 均验收通过后打包发布。
- **已知边界 / 回滚方式**：如预拉取遇网络异常会自动回退原始 `spider` 地址由 JVM 伴侣直接尝试；如需回退版本可还原至 `v3.18.29`。

---

## v3.18.29
- **版本**：`3.18.29`
- **日期**：`2026-11-28`
- **标题**：播放页「主页」返回按钮增加醒目主色背景，方便一眼定位
- **背景**：在 `v3.18.26` 移除播放页顶栏并将 `主页` 返回按钮合入底部播控栏最左侧后，该按钮采用与普通文字标签相同的半透明深灰底色，在深色播控栏与全屏控制条上不够突出，视觉定位不够直观。
- **改动**：
  - **支持自定义背景与悬停高亮（`player_view.dart`）**：扩展 `_CtrlLabelButton` 支持 `backgroundColor`、`hoverBackgroundColor` 与 `borderColor` 并改用 `AnimatedContainer` 平滑过渡；
  - **「主页」按钮主色着重（`PlayerView`）**：为播控栏左下角 `主页` 按钮启用 `KimTheme.accent`（`#E50914`）背景与 `KimTheme.accentHover`（`#F40612`）悬停高亮，无论在窗口模式还是全屏悬浮条下均可一眼识别。
- **验证**：`flutter analyze` 无报错、`flutter test`（19/19）全通过，Windows Release 实测确认视觉效果后打包发布。
- **已知边界 / 回滚方式**：无已知回归；如需回退版本可还原至 `v3.18.28`。

---

## v3.18.28
- **版本**：`3.18.28`
- **日期**：`2026-11-28`
- **标题**：新增可视化「分类过滤关键字管理」弹窗，免去手动编辑配置文件
- **背景**：此前管理弹窗仅提供 `打开文件`（跳资源管理器打开 `category-filter.json`）和 `重新加载` 两个按钮，普通用户增删屏蔽分类词必须手工改 JSON，门槛较高且占用了管理面板独立一行。
- **改动**：
  - **规则保存接口（`CategoryFilterService.saveBlockList`）**：支持在保留已有 `allow` 与 `sites` 站点级覆盖规则的前提下，将去重后的过滤关键字写回 `category-filter.json` 并即时刷新内存缓存；
  - **可视化关键字管理弹窗（`modals.dart`）**：移除原「打开文件 / 重新加载」整行，在底栏「系统工具」新增 `分类过滤` 按钮并弹出「分类过滤关键字管理」窗口——支持回车或逗号/顿号批量添加关键字、列表点击 `×` 单个移除、`🗑 清空全部`、`↺ 恢复系统默认 (16 个)`，点 `保存` 后立即落盘并自动刷新首页分类标签栏（Spider 虫包站依然一律不过滤）。
- **验证**：在 `widget_test.dart` 补全 `CategoryFilterService.saveBlockList` 持久化、大小写空白去重与空列表行为校验；`flutter analyze` 与 `flutter test`（19/19）全通过，构建 Release 实测弹窗编辑与首页分类即时生效均验收通过后打包发布。
- **已知边界 / 回滚方式**：手动编辑过 `category-filter.json` 中 `allow` 或 `sites` 字段的配置将被原样保留；如需回退版本可还原至 `v3.18.27`。

---

## v3.18.27
- **版本**：`3.18.27`
- **日期**：`2026-11-28`
- **标题**：首页顶栏极简化收纳与「系统与配置管理」工具集成
- **背景**：首页顶栏原先平铺了配置源操作、站点切换、搜索框以及低频维护工具（备份、清理缓存、初始化、摸鱼键），在桌面窗口下略显拥挤；同时「备份与还原」弹窗顶栏还额外保留了一个重复的 `🧹 清理缓存` 入口。
- **改动**：
  - **首页顶栏收简（`HomeView`）**：移除顶栏中的 `备份`、`清理缓存`、`初始化` 与 `🐟 摸鱼键` 按钮，只保留核心高频操作（配置源选择/添加/管理、站点选择/设为默认、全站/本站搜索与刷新）；
  - **集中式「系统与配置管理」（`modals.dart`）**：弹窗标题调整为「系统与配置管理」，底部新增「系统工具」区域集中放置 `备份`、`清理缓存`、`🐟 摸鱼键 (快捷键)` 与 `初始化`（确认初始化后自动关闭管理弹窗返回首页）；同时移除「备份与还原」弹窗顶栏多余的 `🧹 清理缓存` 按钮。
- **验证**：`flutter analyze` 与 `flutter test`（19/19）全通过，Windows Release 实测首页顶栏布局、嵌套备份/摸鱼键弹窗、清理缓存及初始化流程均验收通过后打包发布。
- **已知边界 / 回滚方式**：无已知回归；如需回退版本可还原至 `v3.18.26`。

---

## v3.18.26
- **版本**：`3.18.26`
- **日期**：`2026-11-28`
- **标题**：播放页界面精简重构、广告设置切换自动重载及构建图标缓存防护
- **背景**：播放页原先保留了独立顶部操作栏，与控制条和底部功能区功能分散且占高度；同时切换「拦截插播广告」或「广告：剪辑/跳过」后需要用户手工点重载才生效、Flutter 增量打包 `MaterialIcons-Regular.otf` 时未同步刷新导致新增图标空白，且引擎选项中的「兜底」文案与「低开销」不够直观对称。
- **改动**：
  - **播放页极简化重组（`PlayerView`）**：移除顶部 A 区操作栏让视频区直抵窗顶，将片名与年份/地区/类型元信息并入底部选集折叠标题行；播放控制条最左端新增「主页」按钮返回列表，右下角 `ⓘ` 旁新增带状态高亮的调试与收藏图标并去除多余的顶栏「全屏 (F)」；广告拦截模式与外部播放器选择/启动移入下方功能区，并移除无用的字幕下拉及「＋ 外挂字幕」按钮，原生直出与纹理兼容双引擎完全共用；
  - **广告开关与模式即时生效（`AppController`）**：抽取共用 `_reloadActiveEpisodeWithLabel` 辅助逻辑，切换「拦截插播广告」或在拦截开启时切换「广告：剪辑/跳过」自动保存当前进度并原地重载生效；同步将引擎选项与提示由「纹理兼容（兜底）」统一调整为「纹理兼容（高开销）」；
  - **发布打包字体缓存防护（`tools/_stage-release.ps1`）**：打包执行 Release 编译前自动清理 `build\flutter_assets`、`Release\data\flutter_assets` 与 `.dart_tool\flutter_build`，杜绝增量图标裁剪漏掉新字形（`bug_report` / `fullscreen_exit`）。
- **验证**：更新 `PlayerView` 单测在最小窗口 `1024×640` 下校验「主页」与调试图标无溢出及安全销毁；`flutter analyze` 与 `flutter test`（19/19）全通过，构建 Release 实测所有图标、即时重载与双引擎切换均验收通过后正式打包发布。
- **已知边界 / 回滚方式**：无已知回归；如需回退版本可还原至 `v3.18.25`。

---

## v3.18.25
- **版本**：`3.18.25`
- **日期**：`2026-11-28`
- **标题**：修复原生直出模式下打开下拉选单时误调出纹理模式调试面板与 OSD 的问题
- **背景**：在 `v3.18.24` 原生直出（`vo=gpu / D3D11`）模式下，当打开 `I` 键 OSD 或 `D` 键广告调试后，点击顶栏/底栏任意下拉选单（如「广告：剪辑」「PotPlayer」「1.0x」「引擎」等）隐藏原生子窗口让位给菜单时，`PlayerView` 仍会按旧兜底逻辑弹出纹理模式的带框 `_AdDebugPanel` 与 Flutter OSD，同时此前 `screenshot-raw video` 抓帧不含屏幕已叠加的 ASS 文字，造成菜单弹出瞬间视觉跳变。
- **改动**：
  - **包含 ASS 浮层的窗口抓帧（`NativeMpvHost.CaptureFrame`）**：将 `mpv_command_node` `screenshot-raw` 目标优先调整为 `"window"`（失败再回退 `"video"`），把当前画面与原生 ASS 四角 OSD、纯白字细黑边调试信息及字幕一并保留在承接帧中；
  - **禁用原生模式下的纹理浮层回退（`PlayerView`）**：原生引擎启用期间关闭下拉菜单遮挡触发的 `_AdDebugPanel` 方框与 `_buildOsd` 渲染，起播前中心轻提示也仅在 `!isPlaybackStarted` 阶段由 Flutter 绘制，确保弹出任意菜单时始终保持原生界面风格一致。
- **验证**：`flutter analyze` 无报错、`flutter test`（19/19）全通过，Windows Release 实测开启调试与 OSD 后点开所有下拉选单均保持原生 ASS 浮层样式且不跳出纹理调试框，用户验收通过后正式打包发布。
- **已知边界 / 回滚方式**：下拉选单开启期间承接帧保持弹出时刻的 OSD 与调试文本快照，关闭菜单后立即恢复每秒实时刷新；如需回退版本可还原至 `v3.18.24`。

---

## v3.18.24
- **版本**：`3.18.24`
- **日期**：`2026-11-28`
- **标题**：新增原生 `libmpv` 窗口直出引擎（`--wid + vo=gpu / D3D11`）及方案 C 全屏停靠控制栏
- **背景**：此前播放引擎仅使用 `media_kit` 纹理模式（`vo=libmpv` + ANGLE OpenGL→D3D11 + 共享纹理拷贝），在部分核显/老机器或软解回退路径下存在额外 GPU/CPU 拷贝与合成开销。同时嵌入原生 Win32 子窗口直出面临 Airspace 遮挡、弹窗/菜单点击拦截、切入首帧白屏、退出生命周期销毁以及 ASS 浮层样式可读性等一系列问题。
- **改动**：
  - **双引擎播放与原生直出（`NativeMpvHost` / `MpvPlayerService`）**：新增基于动态加载 `libmpv-2.dll` 的 Win32 `KIMBOX_NATIVE_MPV_HOST` + 纯黑 `KIMBOX_NATIVE_MPV_SURFACE` 子窗口直出架构，默认优先启用 `vo=gpu` + `gpu-api=d3d11`（失败自动回退 `auto`），彻底绕开 ANGLE 与纹理拷贝；底栏新增「引擎」开关（`原生直出（低开销）` / `纹理兼容（兜底）`），并保证先完成 `MpvPlayerService.setRenderEngine` 再刷新 UI 树以避免空指针；
  - **方案 C 全屏控制栏与 ASS 浮层**：原生直出全屏呼出控制栏时在底部让出 54px 实底停靠栏，完全消除控制栏被原生子窗口遮挡问题；四角 OSD（`I`）、中央 Toast 与广告调试面板（`D`）通过 `osd-overlay`（`ass-events`）以 `Microsoft YaHei UI` 纯白字细黑描边（无阴影）渲染；
  - **菜单定格承接、闪白修复与生命周期加固**：打开下拉菜单或弹窗遮挡原生窗口时通过 `mpv_command_node`（`screenshot-raw video`）抓帧由 `RawImage` 承接显示，避免黑屏并兼容 Flutter 原生暗色菜单；使用纯黑自定义窗口类消除进场首帧白屏；修复 `_PlayerViewState.dispose()` 提前 `ref.read` 抛异常导致原生子窗口与双击全屏回调残留到首页/管理弹窗的隐患。
- **验证**：新增 ASS 浮层转义/排版测试及 `PlayerView` 卸载与定时器清理回归测试；`flutter analyze` 与 `flutter test`（19/19）全通过；构建 Release 实测原生直出、引擎兜底切换、全屏停靠栏、无阴影 ASS 浮层与弹窗定格切换均验收通过后打包发布。
- **已知边界 / 回滚方式**：原生直出模式下弹出菜单期间画面将短暂定格当前帧（音频与播放进度持续推进），关闭菜单立即恢复实时画面；如偏好菜单叠在动态画面上，可随时在底栏「引擎」切换至 `纹理兼容（兜底）`。如需回退版本可还原至 `v3.18.23`。

---

## v3.18.23
- **版本**：`3.18.23`
- **日期**：`2026-11-27`
- **标题**：全源 HLS 广告过滤准确率加固与 Spider 代理请求头 / 无后缀探测修复
- **背景**：对全部 28 个配置源（21 个 CMS + 7 个 Spider）逐一采样实测后，发现多类此前漏拦或误拒场景：长剧超过 6 段广告被整集拒杀（魔都）、首尾正片不足 180 秒或中间夹短片段导致边缘广告漏检（暴风、爱奇艺、量子、非凡、神马云、1080、ikun）、交替片尾物料与首行空断流占位（神马云、非凡）、多断流正片内的重复广告片（ikun、如意）、`WexAiYueYue` 自定义鉴权头被白名单剥离，以及无 `.m3u8` 后缀的 Spider 流跳过嗅探/调试探测。
- **改动**：
  - **广告检测增强（`HlsAdFilter`）**：忽略首尾空 `#EXT-X-DISCONTINUITY` 块进行邻接与边缘判断；新增单侧短片头 + 目录隔离/邻接匹配、精确重复片段 URI 序列识别，以及按片长动态调整的广告数量上限与短片占比阈值，并支持片尾交替广告物料；剪辑模式下第 0 块被切除时仅保留全局列表头标签并忽略末尾空断流块；
  - **代理与探测兼容性修复（`LocalHttpServer` / `AppController`）**：`sanitizeHeaders` 改为安全的 hop-by-hop 黑名单以透传 `Badci` 等自定义 Spider 请求头；Master Playlist 自动选择最高 `BANDWIDTH` 分支；放宽有效短片 `< 30s` 代理门槛；非直链容器 HTTP 流统一进行 HLS 嗅探，并将调试面板 `ProbeResult` 直接复用 `hlsResult` 或通过 `forceHls` 探测无 `.m3u8` 后缀地址。
- **验证**：新增覆盖空首行断流、短边缘主片段、交替片尾、长剧 >6 段广告、多断流重复 URI 与自定义头透传的单测；`flutter analyze` 与 `flutter test`（17/17）全通过，实测 Release 版本验收通过后打包发布。
- **已知边界 / 回滚方式**：无已知回归；如需回退可直接还原至 `v3.18.22`。

---

## v3.18.22
- **版本**：`3.18.22`
- **日期**：`2026-11-27`
- **标题**：全模块稳定性与交互体检修复（并发竞态、播放控制条/进度条、`CacheCleaner` 与边界防护）
- **背景**：对全代码库进行系统性静态排查，发现一批影响日常看片体验与长运行稳定性的真实隐患：分类加载失败会无限自动重试、已缓存配置切换导致扫描状态锁死、快速点片/关播放器或空线路触发 `RangeError`、往回快退触发时间轴跳变误判、全屏控制栏在暂停/恢复时反相隐藏、进度条被拖动中断锁死、「忽略更新版本」红点失效、`JvmBridge` 启停互斥竞态、`CacheCleaner` 未清理实际 `data\cache` 等。
- **改动**：
  - **并发与状态锁死修复**：修复 `CategoryScanner.scanConfigCategories` 提前自增 `_scanSeq` 导致 `_running` 永久卡死问题；为 `AppController` 补全 `openDetail`/`loadHome`/`loadMore`/`loadAllSources`/`playEpisode`/`_maybeAutoNext` 请求序列号与空线路边界保护，并重构 `_applyConfig` 清理旧站点及串行重置 JVM；修正 `_syncUpdateBadge` 布尔表达式使「忽略更新」持久生效；补全 `JvmBridge` 启动中止、进程比对与 stdout 缓冲上限控制；
  - **播放器与 UI 修复**：修复 `MpvPlayerService.seekAbsolute` 往回定位时被误判 HLS 时间跳变及 `dispose()` 未复位 `_initialized` 问题；修正全屏控制栏暂停/恢复隐藏判断、`KeyRepeatEvent` 长按连发与快进/音量乐观累加、`ExcludeFocus` 防选项抢走空格键、`_CustomSeekSlider` `onHorizontalDragCancel` 与 `onTapUp`；修复 `KimDropdown` 禁用态仍可点开、左上角 OSD 超长标题防遮挡时钟、确认弹窗补 `mounted` 防护与全屏关窗不覆盖正常窗口尺寸；
  - **代理与缓存治理**：`CacheCleaner` 纳入 `AppPaths.cacheDir` 并显示真实目录；修复 `LocalHttpServer._handleSeg` 上游错误透传及头部已发后再改状态码异常，`HlsAdFilter.proxyUris` 放行 `data:` 密钥；`CategoryFilterService.load` 尊重用户显式清空 `"block": []`。
- **验证**：新增过滤空黑名单、`data:` URI 放行、请求头大小写去重与 `CacheCleaner` 回归测试，全部单元测试与 `flutter analyze` 通过后构建 Release 交付验收。
- **已知边界 / 回滚方式**：涉及多模块协同加固，如遇个别流行为差异可通过对应模块 git 提交精准定位或回退至 `v3.18.21`。

---

## v3.18.21
- **版本**：`3.18.21`
- **日期**：`2026-11-27`
- **标题**：修复点击全量重扫后关闭弹窗导致后台分类扫描异常中止的问题
- **背景**：用户在配置源管理弹窗点击「全量重扫」并关闭弹窗去播放影片后，后台分类扫描停止在第 5 个站。从 `app.log` 定位到崩溃栈：`Bad state: Cannot use "ref" after the widget was disposed.`——原 `_ConfigManagerDialogState._startCatScan` 把弹窗局部 `WidgetRef` 捕获进 `currentConfigId: () => ref.read(...)` 传给了脱离弹窗生命周期的后台扫描协程，弹窗销毁后工作线程立即抛异常退出。
- **改动**：
  - 在 `AppController` 新增 `startCatScan(String mode)`，统一使用全局控制器自身的 `() => state.currentConfigId` 启动手动扫描；
  - 修改 `_ConfigManagerDialogState._startCatScan` 直接委托 `AppController.startCatScan(mode)`，彻底消除已销毁 `ref` 被后台任务访问的生命周期漏洞。
- **验证**：审计全 UI 层 `unawaited` / `ref.read` 调用均安全无同类问题，`flutter analyze && flutter test` 通过后构建 Release 交付验收。
- **已知边界 / 回滚方式**：弹窗关闭去播放或浏览其它页面期间全量/补漏扫描将持续完成直至全部入盘；回退直接还原对应提交。

---

## v3.18.20
- **版本**：`3.18.20`
- **日期**：`2026-11-27`
- **标题**：修复配置管理弹窗分类扫描状态不刷新、同步漏载基线及补齐第 21 站哈希基线
- **背景**：初始化/导入配置后，因基线只收录了 20 个站点而第 21 个站点（`jyzyapi.com`）进入 3 秒错峰后台扫描；若在扫描期间打开「配置源管理」弹窗，`initState()` 只取了一次快照而未启动 `_catPollTimer` 轮询，导致后台早已扫完后弹窗仍一直停在 `扫描中 0/1`。同时 `syncConfig()` 同步后也未调用 `seedFromBaseline`。
- **改动**：
  - 在 `_ConfigManagerDialogState` 抽出共用 `_ensureCatPollTimer()`，弹窗打开或单条同步触发后台扫描时自动轮询并在完成后即时刷新分类统计与首页视图；
  - `AppController.syncConfig` 在 `invalidateCatCache` 后补全 `seedFromBaseline` 调用；
  - 将第 21 个站点的分类探测结果以 SHA-256 哈希形式补充写入 `assets/category-baseline.json`（依然零明文 URL / 站名）。
- **验证**：验证 `assets/category-baseline.json` 含 21 条 SHA-256 哈希且无任何明文地址，`flutter analyze && flutter test` 全部通过后构建 Release 交付验收。
- **已知边界 / 回滚方式**：若配置中后续出现新的第 22+ 个未收录站点，仍会在 3 秒错峰后后台现扫并在弹窗内实时刷新至完成；回退可直接还原本次提交。

---

## v3.18.19
- **版本**：`3.18.19`
- **日期**：`2026-11-26`
- **标题**：消除 `%APPDATA%\KimBoxTV\KimBoxTV` 嵌套空目录并完善安装器卸载清理
- **背景**：卸载后在 `%APPDATA%\KimBoxTV` 内残留了 `KimBoxTV` 空子目录、`category-filter.json` 与 `data\` 文件夹。排查根因有二：（1）`shared_preferences` / `path_provider_windows` 会依据 `Runner.rc` 的 `CompanyName` 与 `ProductName` 自动在 `%APPDATA%\KimBoxTV\KimBoxTV\` 建出支持目录，恰好与默认安装目录 `%APPDATA%\KimBoxTV` 重合嵌套；（2）安装脚本 `[UninstallDelete]` 漏清程序首次运行释放的 `{app}\category-filter.json`，且缺少交互式“是否同时清理个人数据 `data\`”选项。
- **改动**：
  - 新增 `LocalSettingsStore`（统一持久化至 `data\settings.json`），移除 `shared_preferences` 与 `path_provider` 依赖；首次加载时自动迁移旧 `shared_preferences.json` 配置并清理遗留的空嵌套 `KimBoxTV\KimBoxTV` 目录；
  - 更新 `tools/build-installer.ps1`：`[UninstallDelete]` 补齐 `{app}\category-filter.json`、`{app}\category-baseline.json` 与遗留 `{userappdata}\KimBoxTV\KimBoxTV`；新增卸载完成前确认弹窗（非静默卸载时询问是否一并删除 `data\` 配置源/收藏/历史/备份，选“是”则彻底清空整个应用目录）；
  - 更新 `tools/_stage-release.ps1` 排除 `settings.json` 避免打包带出本机开发设置。
- **验证**：新增 `LocalSettingsStore` 持久化、旧配置迁移与空目录清理单测，`flutter pub get && flutter analyze && flutter test` 全部通过；构建安装包实测交互卸载可彻底清除目录。
- **已知边界 / 回滚方式**：静默卸载（如脚本覆盖更新场景）不会触发弹窗删除 `data\`，确保升级不丢数据；如需恢复 `shared_preferences` 可回退本提交。

---

## v3.18.18
- **版本**：`3.18.18`
- **日期**：`2026-11-26`
- **标题**：`category-baseline.json` SHA-256 哈希脱敏、清理 Git 历史与优化后台分类扫描
- **背景**：合规审计发现内置 `assets/category-baseline.json` 含有 20 条明文 CMS 采集接口地址与站名，且已从早期提交起进入 Git 历史，与“纯空壳聚合播放器”定位不符；同时原后台分类扫描采用跨站与站内双层纯串行，每个空分类连试两次长超时请求且无负缓存与错峰避让，全量首扫动辄耗时 2~4 分钟并可能和首屏播放/频控冲突。另 `windows/runner/Runner.rc` 仍残留旧 `MIT License.` 版权字符串。
- **改动**：
  - **基线脱敏与历史清理**：将 `assets/category-baseline.json` 重构为 `version: 2` 仅保留 `_normalizeApi(api)` 的单向 SHA-256 摘要（0 条明文 URL / 站名），并同步重写 Git 全历史与远端标签（`filter-branch` + `git push --force`）彻底清除旧历史中的明文地址；`CategoryScanner.seedFromBaseline` 按 `hashApi` 精确命中，继续保持秒开免扫描加速；
  - **优化后台分类扫描**：新增 `CmsEngine.probeCategoryHasItems`（6 秒短超时优先探测轻量 `ac=list` 并在网络失败时返回 `null`，避免死站拖慢队列或误判整站空分类）；`CategoryScanner.scanConfigCategories` 升级为**跨站 3 并发 + 站内 40ms 微节流 + 自动后台扫描 3 秒延迟错峰**（手动扫描立即唤醒执行），失败站点记 1 小时短时负缓存且不计入已缓存统计；
  - **协议声明一致性**：将 `windows/runner/Runner.rc` 中 `LegalCopyright` 统一为 `GPL-3.0 License.`。
- **验证**：验证全历史 `git log --all` 与新 `assets/category-baseline.json` 均无明文采集 URL；新增 `CategoryScanner hashed baseline & negative cache` 单元测试并通过 `flutter analyze && flutter test`。
- **已知边界 / 回滚方式**：哈希匹配依赖规范化后的精确 API 地址（去尾部 `/`、小写），用户自带完全未出现过的新 CMS 接口会在首次导入 3 秒后后台并发探测一次；旧 GitHub Releases（`v3.18.11`~`v3.18.17`）二进制附件仍含历史压缩包，可在 `v3.18.18` 验收发布后按需下架清理。

---

## v3.18.17（文档与开源合规补充）
- **版本**：`v3.18.17`（文档提交，未变更二进制构建号）
- **日期**：`2026-11-26`
- **标题**：完善 README、确立 GPL v3 开源协议与建立 `Update.md` 发布变更纪律
- **背景**：项目公开发布到 GitHub 后，原仓库只有默认 Flutter 模板 `README.md` 且缺少正式 `LICENSE` 与第三方组件声明；随 Release 一并分发的 `companion-service.jar`（GPL v3）、`libmpv` 与 OpenJDK 21 等运行库需要清晰的合规说明与上游致谢，同时后续迭代需要结构化的可追溯更新记录，避免仅靠 commit 标题无法判断“为什么改”。
- **改动**：
  - 重写 `README.md`，说明产品定位（Windows 空壳聚合播放器）、核心特性、安装与 `data/` 数据目录规范，并加入上游来源致谢与免责声明；
  - 新增根目录 `LICENSE`（采用 GNU GPL v3.0，与随包分发的 GPL 组件保持兼容）及 `THIRD-PARTY-NOTICES.md`（按 Dart/Flutter 插件、原生运行库、JVM 运行时分类列明许可证）；
  - 新建 `Update.md` 回溯并固化历史版本记录，同时将该文档更新要求写入 `AGENTS.md` 硬性发布流程。
- **验证**：核对 `pubspec.yaml`、Pub 缓存许可证及 Release 阶段 `jvm/NOTICE.txt`、`runtime/jre/legal/` 后提交推送 `origin/main`（无代码行为变更）。
- **已知边界 / 回滚方式**：纯文档与规范改动，不影响既有安装包运行；如需调整开源协议文案或回滚，直接 `git revert` 对应文档提交即可。

---

## v3.18.17
- **版本**：`3.18.17`（GitHub Release `v3.18.17` / commit `64fc982`）
- **日期**：`2026-11-26`
- **标题**：海报墙直连分流与 512px 缩略解码性能优化
- **背景**：用户反馈海报墙加载与滚动刷新明显慢于同机对比项目 `KimBoKu`。排查根因发现两点：（1）`PosterImage` 未传解码宽度约束，大图按原图全尺寸解码进内存与纹理并迅速挤满默认 100 MB `imageCache`；（2）所有海报沿用早期 Electron 代理路径，一律绕行本地 `LocalHttpServer` `/api/img` 进行内存缓存拷贝、同域名并发轮询限流和串行试错重试，失败后还要 `302` 重定向回直连。
- **改动**：
  - 新增 `poster_image_provider.dart` 并改造 `PosterImage`：普通 HTTP/HTTPS 图床直接走 `ResizeImage(NetworkImage, width: 512)` 跳过本地代理；豆瓣图床直连 `DoubanPosterImage`（`.webp` 优先 + 复用 `HttpClient` + `headers.set` 防双 UA 403 + `TargetImageSize` 缩略解码）；带 `@Referer=` / `@Headers=` / `@Cookie=` 或中转 `?url=` 参数的海报由 `SitePosterImage` 直取；普通直连触发防盗链失败时再自动回落带同域 `Referer` 重试；
  - 在 `main.dart` 将 `imageCache` 调整为 `maximumSize = 500`、`maximumSizeBytes = 256 MiB`；
  - 为首页 `CustomScrollView` 设置 `scrollCacheExtent: ScrollCacheExtent.pixels(800)` 提前预加载下屏海报，并用 `RepaintBoundary` 隔离 `_VideoCard` 悬停动画重绘。
- **验证**：`flutter analyze` 零问题；`flutter test` 9 项全部通过（含新增的 `PosterImageProvider` 路由、头解析与尺寸缩放测试）；用户运行 Release 实测后确认“验收通过”，完成 `Setup.exe` 与便携 `.zip` 双打包及 GitHub Release 发布。
- **已知边界 / 回滚方式**：默认 `512px` 解码针对网格海报卡片优化，若后续新增全屏超清大图场景需显式传入更大 `cacheWidth`；出现兼容问题可通过将 `PosterImage` 切回 `LocalHttpServer.imageUrl` 或回退至 `v3.18.16` 恢复旧链路。

---

## v3.18.16
- **版本**：`3.18.16`（GitHub Release `v3.18.16` / commit `9eec8ad`）
- **日期**：`2026-11-26`
- **标题**：调整安装包默认安装路径为 `%APPDATA%\KimBoxTV`
- **背景**：此前 Inno Setup 安装脚本沿用默认用户目录，未与用户预期的 `%APPDATA%\KimBoxTV` 一致，导致覆盖旧版/定位配置数据路径不够直观。
- **改动**：将 `tools/build-installer.ps1` 中 `DefaultDirName` 调整为 `{userappdata}\KimBoxTV`（即 `%APPDATA%\KimBoxTV`），保持 `PrivilegesRequired=lowest` 免管理员权限安装与同级 `data/` 数据目录结构。
- **验证**：重建安装包并安装验证路径与升级保留数据逻辑，用户确认“验收通过”后发布 GitHub Release `v3.18.16`。
- **已知边界 / 回滚方式**：已安装到其它自定义目录的用户会因 `UsePreviousAppDir=yes` 优先沿用原路径；修改 `DefaultDirName` 即可回退默认目录设置。

---

## v3.18.15
- **版本**：`3.18.15`（GitHub Release `v3.18.15` / commit `e4e6cbb`）
- **日期**：`2026-11-26`
- **标题**：修复打包脚本误删或遗漏预设分类基线与过滤配置的问题
- **背景**：用户反馈此前预设好的默认分类基准与过滤能力在打包后的发行版中缺失，经查发布暂存脚本未完整保留并随包提供干净的 `category-baseline.json` 与内置过滤资源。
- **改动**：调整打包暂存与资源加载逻辑，保留 `data\flutter_assets\assets\` 内置 `category-baseline.json` 与 `category-filter.json` 默认资源，并在发布根目录随包输出干净的预设 `category-baseline.json`，避免测试覆盖文件污染安装包同时保证开箱即用。
- **验证**：`flutter analyze && flutter test` 全部通过；校验暂存与成品包中资源文件齐备，用户确认“验收通过”并发布 `v3.18.15`。
- **已知边界 / 回滚方式**：若用户在根目录手动放置了自定义 `category-baseline.json`，优先读取外部文件；可删除外部覆盖文件回退到内置资源。

---

## v3.18.14
- **版本**：`3.18.14`（GitHub Release `v3.18.14` / commit `b3afe25`）
- **日期**：`2026-11-26`
- **标题**：将常规聚合大类名称补充至 `category-filter` 默认屏蔽列表
- **背景**：部分 HTTP/CMS 采集站会把 `"电影"`、`"电影片"`、`"连续剧"`、`"综艺片"`、`"动漫片"` 作为冗余汇总大类或空壳聚合分类下发，干扰用户直接定位细分子分类。
- **改动**：将上述 5 个分类名纳入 `CategoryFilterService.defaultBlock` 与默认 `assets/category-filter.json` 预设列表中（仅作用于 HTTP/CMS API 站点，`csp_` 虫包站点仍按规则自动豁免）。
- **验证**：`widget_test.dart` 中 `CategoryFilterService` 测试断言 `defaultBlock` 包含全部 5 项且对 `csp_` 站点放行，`flutter test` 全绿，用户“验收通过”并发布 `v3.18.14`。
- **已知边界 / 回滚方式**：用户若希望在 CMS 站点中恢复显示这些大类，可直接编辑程序目录 `category-filter.json` 移除对应项或加入白名单后重载，无需回退代码。

---

## v3.18.13
- **版本**：`3.18.13`（GitHub Release `v3.18.13` / commit `e7d600b`）
- **日期**：`2026-11-26`
- **标题**：通过 `Media.start` 传入续播起点，解决 `media_kit` 卸载阶段清空进度的问题
- **背景**：即使应用层记录了上次播放位置，在重新打开播放器或切换播放配置时播放进度仍偶尔清零。根因是 `media_kit` / `libmpv` 在内部卸载旧媒体（`on_unload`）或重新打开流时会把异步上报位置重置为 `0`，如果在 `open()` 之后异步再 `seek()`，竞态下容易丢进度甚至被 `0` 覆盖持久化记录。
- **改动**：将续播秒数直接通过 `Media(..., start: Duration(...))` 注入起播参数，并配合有效进度防呆保护，从底层起播指令层面避免 `on_unload` 与延时 `seek` 竞态导致的进度归零。
- **验证**：`flutter analyze && flutter test` 全部通过；构建 Release 实测切换/重开播放可从断点直接续播，用户确认后发布 `v3.18.13`。
- **已知边界 / 回滚方式**：依赖 `libmpv` 对 `start` 选项的流定位支持，若少数直播流不支持 seek 仍从头播放；回滚可撤销 `Media.start` 参数改回起播后延时定位。

---

## v3.18.12
- **版本**：`3.18.12`（GitHub Release `v3.18.12` / commit `4b207b9`）
- **日期**：`2026-11-26`
- **标题**：修复切换软硬解或重开当前集时丢失播放进度的问题
- **背景**：用户在播放过程中切换解码方式（`hwdec`）或重开当前集数时，界面重建或播放器重启期间 `position` 短暂回报为 `0`，导致内存状态及数据库里的断点被误覆盖，无法继续从原位置播放。
- **改动**：抽取 `AppController.resolveActivePlaybackPosition` 等状态保护逻辑，在切换软硬解及重开当前集时优先保留最后一次有效播放秒数，过滤切流瞬间上报的瞬态 `0` 值。
- **验证**：新增 `AppController playback resume helper` 单元测试并通过 `flutter analyze && flutter test`；交付 Release 验证，随后并入 `v3.18.13` 一并解决底层 `Media.start` 问题。
- **已知边界 / 回滚方式**：当集数刚开播 `<1s` 且尚未形成有效进度时仍视作从头开始；如需回滚可执行 `git revert 4b207b9`。

---

## v3.18.11
- **版本**：`3.18.11`（GitHub Release `v3.18.11` / commit `98fdc27`, `0608200`）
- **日期**：`2026-11-26`
- **标题**：将自动更新源切换至 `jacurtwong/KimBoxTV` 并固化四步发布规范
- **背景**：应用内核从 Electron 迁至 Flutter 后，更新检测仍需明确指向独立仓库 `jacurtwong/KimBoxTV` 才能匹配安装包（`_Setup.exe`）与便携版（`.zip`）资产；同时需要统一后续修改、版本号递增、验收后再打包发布的流程。
- **改动**：更新 `AppUpdater.repo` 指向 `jacurtwong/KimBoxTV` 并将应用版本同步递增至 `3.18.11`；新增 `AGENTS.md` 固化“改动提交 → 构建验收 → 等待确认 → 打包发布”四步流程及核心约束。
- **验证**：`flutter analyze && flutter test` 通过，并在 GitHub Release `v3.18.11` 首次完成安装包与便携版双产物校验与发布。
- **已知边界 / 回滚方式**：更新检测依赖 GitHub API 连通性与速率限制；若切换发布仓库仅需修改 `AppUpdater.repo`。

---

## v3.18.10
- **版本**：`3.18.10`（commits `f893ec7`, `be97cf0`）
- **日期**：`2026-11-26`
- **标题**：建立 KimBoxTV Flutter Windows 客户端基线并豁免 `csp_` 虫包站点的分类过滤
- **背景**：将原本基于 Electron 的桌面客户端 1:1 重构为原生 Flutter + `media_kit` (`libmpv`) + JVM Companion 架构，去除 Chromium 内存与磁盘缓存包袱并解决全量 DLL 运行库自包含打包；同时修复 `category-filter.json` 误屏蔽 `type:3` / `csp_` 虫包站点分类的问题（虫包站点的分类名常与 CMS 黑名单重合但不应被全局屏蔽）。
- **改动**：
  - 落地 Flutter 版桌面端核心模块（SQLite WAL、JVM Companion、HLS 广告剪辑/跳过、片头片尾、老板键、多源搜索、`libmpv` 渲染与安装/便携打包脚本）；
  - 修改 `CategoryFilterService.isBlockedCategoryName`，对 `isDexSpider` 或 `api` 以 `csp_` 开头的站点自动跳过过滤。
- **验证**：`CategoryFilterService` 单元测试验证 CMS 站点拦截与 `csp_` 站点豁免均符合预期，`flutter test` 通过。
- **已知边界 / 回滚方式**：作为 Flutter 版初始发布基线，所有包内运行时依赖须通过 `tools\_stage-release.ps1` 检查；后续问题通过递增版本增量修复或切回 `f893ec7` 重建基线。
