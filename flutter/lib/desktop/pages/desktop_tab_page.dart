import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/login.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/desktop_home_page.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:flutter_hbb/desktop/pages/qfg_device_list_page.dart';
import 'package:flutter_hbb/desktop/pages/qfg_screen_wall_page.dart';
import 'package:flutter_hbb/desktop/widgets/qfg_updater.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:flutter_hbb/utils/multi_window_manager.dart';
import 'package:get/get.dart';
import 'package:window_manager/window_manager.dart';

import '../../common/shared_state.dart';

/// 全局主导航索引：0=主页, 1=设备列表, 2=屏幕墙, 3=高级设置
final RxInt qfgMainNavIndex = 0.obs;

class DesktopTabPage extends StatefulWidget {
  const DesktopTabPage({Key? key}) : super(key: key);

  @override
  State<DesktopTabPage> createState() => _DesktopTabPageState();

  static void onAddSetting(
      {SettingsTabKey initialPage = SettingsTabKey.general}) {
    if (bind.isIncomingOnly()) {
      try {
        DesktopTabController tabController = Get.find<DesktopTabController>();
        tabController.add(TabInfo(
            key: kTabLabelSettingPage,
            label: kTabLabelSettingPage,
            selectedIcon: Icons.build_sharp,
            unselectedIcon: Icons.build_outlined,
            page: DesktopSettingPage(
              key: const ValueKey(kTabLabelSettingPage),
              initialTabkey: initialPage,
            )));
      } catch (e) {
        debugPrintStack(label: '$e');
      }
      return;
    }
    qfgMainNavIndex.value = 3;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      DesktopSettingPage.switch2pageInstant(initialPage);
    });
  }
}

class _DesktopTabPageState extends State<DesktopTabPage> with WindowListener {
  final tabController = DesktopTabController(tabType: DesktopTabType.main);
  final RxString _appVersion = '1.6.0'.obs;
  final RxString _sceneMode = '通用场景'.obs;
  final GlobalKey _sceneBtnKey = GlobalKey();
  bool _closeDialogShowing = false;

  _DesktopTabPageState() {
    RemoteCountState.init();
    Get.put<DesktopTabController>(tabController);
    tabController.add(TabInfo(
        key: kTabLabelHomePage,
        label: kTabLabelHomePage,
        selectedIcon: Icons.home_sharp,
        unselectedIcon: Icons.home_outlined,
        closable: false,
        page: const DesktopHomePage(
          key: ValueKey(kTabLabelHomePage),
        )));
    if (bind.isIncomingOnly()) {
      tabController.onSelected = (key) {
        if (key == kTabLabelHomePage) {
          windowManager.setSize(getIncomingOnlyHomeSize());
          setResizable(false);
        } else {
          windowManager.setSize(getIncomingOnlySettingsSize());
          setResizable(true);
        }
      };
    }
  }

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    bind.mainGetVersion().then((v) {
      if (v.isNotEmpty) _appVersion.value = v;
    });
    if (!bind.isIncomingOnly()) {
      QfgUpdater.autoCheckOnStartup();
    }
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    Get.delete<DesktopTabController>();
    super.dispose();
  }

  @override
  void onWindowFocus() {
    stateGlobal.isFocused.value = true;
  }

  @override
  void onWindowBlur() {
    stateGlobal.isFocused.value = false;
  }

  @override
  void onWindowMinimize() {
    stateGlobal.setMinimized(true);
    if (!isLinux) {
      stateGlobal.setMaximized(false);
    }
    super.onWindowMinimize();
  }

  @override
  void onWindowMaximize() {
    stateGlobal.setMinimized(false);
    stateGlobal.setMaximized(true);
    saveWindowPosition(WindowType.Main);
    super.onWindowMaximize();
  }

  @override
  void onWindowUnmaximize() {
    stateGlobal.setMinimized(false);
    stateGlobal.setMaximized(false);
    saveWindowPosition(WindowType.Main);
    super.onWindowUnmaximize();
  }

  @override
  void onWindowMoved() {
    saveWindowPosition(WindowType.Main);
    super.onWindowMoved();
  }

  @override
  void onWindowResized() {
    saveWindowPosition(WindowType.Main);
    super.onWindowResized();
  }

  @override
  void onWindowClose() async {
    if (bind.isIncomingOnly()) {
      await bind.mainOnMainWindowClose();
      await windowManager.setPreventClose(false);
      await windowManager.close();
      return;
    }
    _showCloseConfirmDialog();
  }

  void _showCloseConfirmDialog() {
    if (_closeDialogShowing) return;
    _closeDialogShowing = true;
    final appName = bind.mainGetAppNameSync();
    int closeChoice = 0; // 0: 最小化到托盘, 1: 直接退出并停止服务

    gFFI.dialogManager.show((setState, close, ctx) {
      final isDark = Theme.of(ctx).brightness == Brightness.dark;

      void dismiss() {
        _closeDialogShowing = false;
        close();
      }

      Future<void> confirmAction() async {
        dismiss();
        await saveWindowPosition(WindowType.Main, flush: true);
        if (closeChoice == 0) {
          await bind.mainOnMainWindowClose();
          await windowManager.hide();
        } else {
          await start_service(false);
          await rustDeskWinManager.closeAllSubWindows();
          await windowManager.setPreventClose(false);
          exit(0);
        }
      }

      Widget optionTile({
        required int value,
        required IconData icon,
        required String title,
        required String subtitle,
      }) {
        final selected = closeChoice == value;
        final borderCol = selected
            ? const Color(0xFF0A70F5)
            : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0));
        final bgCol = selected
            ? (isDark
                ? const Color(0xFF0A70F5).withOpacity(0.16)
                : const Color(0xFFF0F6FF))
            : (isDark ? const Color(0xFF162033) : const Color(0xFFF8FAFC));

        return InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => setState(() => closeChoice = value),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: bgCol,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: borderCol, width: selected ? 1.5 : 1.0),
            ),
            child: Row(
              children: [
                Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selected
                          ? const Color(0xFF0A70F5)
                          : const Color(0xFF94A3B8),
                      width: selected ? 5 : 1.5,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Icon(
                  icon,
                  size: 20,
                  color: selected
                      ? const Color(0xFF0A70F5)
                      : (isDark
                          ? const Color(0xFF94A3B8)
                          : const Color(0xFF64748B)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: isDark
                              ? Colors.white
                              : const Color(0xFF1D2129),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      }

      return CustomAlertDialog(
        title: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('关闭 $appName',
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            IconButton(
              splashRadius: 16,
              icon: const Icon(Icons.close_rounded, size: 20),
              onPressed: dismiss,
            ),
          ],
        ),
        contentBoxConstraints:
            const BoxConstraints(minWidth: 400, maxWidth: 440),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            optionTile(
              value: 0,
              icon: Icons.inbox_rounded,
              title: '最小化到系统托盘',
              subtitle: '隐藏主窗口至右下角托盘，保持后台远程服务运行',
            ),
            const SizedBox(height: 10),
            optionTile(
              value: 1,
              icon: Icons.power_settings_new_rounded,
              title: '直接退出软件',
              subtitle: '退出客户端并停止后台远程服务',
            ),
          ],
        ),
        actions: [
          dialogButton('取消', onPressed: dismiss, isOutline: true),
          dialogButton('确定', onPressed: confirmAction),
        ],
        onCancel: dismiss,
        onSubmit: confirmAction,
      );
    }).whenComplete(() {
      _closeDialogShowing = false;
    });
  }

  Future<void> _openSceneMenuInstant(BuildContext context) async {
    final RenderBox? btnBox =
        _sceneBtnKey.currentContext?.findRenderObject() as RenderBox?;
    final RenderBox? overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (btnBox == null || overlay == null) return;
    final Offset topLeft =
        btnBox.localToGlobal(Offset.zero, ancestor: overlay);
    final Offset bottomRight = btnBox.localToGlobal(
        btnBox.size.bottomRight(Offset.zero),
        ancestor: overlay);
    final RelativeRect position = RelativeRect.fromRect(
      Rect.fromPoints(
          Offset(topLeft.dx, bottomRight.dy + 4),
          Offset(bottomRight.dx, bottomRight.dy + 4)),
      Offset.zero & overlay.size,
    );

    final selected = await showMenu<String>(
      context: context,
      position: position,
      popUpAnimationStyle: AnimationStyle.noAnimation,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      elevation: 6,
      items: const [
        PopupMenuItem(
          value: 'office',
          height: 38,
          child: Text('通用场景（均衡 · 30 FPS）', style: TextStyle(fontSize: 13)),
        ),
        PopupMenuItem(
          value: 'hd60',
          height: 38,
          child: Text('高清设计（高清 · 60 FPS）', style: TextStyle(fontSize: 13)),
        ),
        PopupMenuItem(
          value: 'uhd120',
          height: 38,
          child:
              Text('超清电竞（原画 · 最高 120 FPS）', style: TextStyle(fontSize: 13)),
        ),
      ],
    );
    if (selected == 'office') {
      _applyScenePreset('通用场景', '30', 'balanced');
    } else if (selected == 'hd60') {
      _applyScenePreset('高清流畅 (60帧)', '60', 'good');
    } else if (selected == 'uhd120') {
      _applyScenePreset('原画电竞 (120帧)', '120', 'best');
    }
  }

  void _applyScenePreset(String label, String fps, String quality) {
    _sceneMode.value = label;
    bind.mainSetUserDefaultOption(key: 'custom-fps', value: fps);
    bind.mainSetUserDefaultOption(key: 'image_quality', value: quality);
    showToast('已切换至：$label（目标帧率 $fps FPS）');
  }

  void _showQuickGuideDialog(BuildContext context) {
    final appName = bind.mainGetAppNameSync();
    gFFI.dialogManager.show((setState, close, ctx) {
      return CustomAlertDialog(
        title: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                const Icon(Icons.menu_book_rounded,
                    color: Color(0xFF0A70F5), size: 20),
                const SizedBox(width: 8),
                Text('$appName 快速上手指南',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w700)),
              ],
            ),
            IconButton(
              splashRadius: 16,
              icon: const Icon(Icons.close_rounded, size: 20),
              onPressed: close,
            ),
          ],
        ),
        contentBoxConstraints:
            const BoxConstraints(minWidth: 420, maxWidth: 460),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _guideStep('1', '本机接受远程协助（免登录）',
                '确保主页开启「允许控制本设备」，将设备代码与临时密码复制发给协助方即可立即建立加密连接。'),
            const SizedBox(height: 12),
            _guideStep('2', '主动控制其他设备（需登录）',
                '点击左侧头像下方的「立即登录」或「注册账号」，在弹窗内完成认证后，输入对方设备代码点击「连接」即可。'),
            const SizedBox(height: 12),
            _guideStep('3', '开启开机自启与锁屏无人值守',
                '点击左侧底部「安装系统服务」，部署为 Windows 系统级守护进程，支持重启后免登录锁屏远控。'),
            const SizedBox(height: 12),
            _guideStep('4', '切换高画质与 60 / 120 帧模式',
                '点击窗口左上角「通用场景」下拉框，可一键切换办公、60FPS 游戏高清或 4K/120FPS 超清原画预设。'),
          ],
        ),
        actions: [
          dialogButton('我知道了', onPressed: close),
        ],
        onCancel: close,
        onSubmit: close,
      );
    });
  }

  Widget _guideStep(String num, String title, String desc) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          margin: const EdgeInsets.only(top: 1, right: 10),
          decoration: BoxDecoration(
            color: const Color(0xFF0A70F5).withOpacity(0.12),
            shape: BoxShape.circle,
          ),
          child: Text(
            num,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: Color(0xFF0A70F5),
            ),
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: const TextStyle(
                      fontSize: 13.5, fontWeight: FontWeight.w700)),
              const SizedBox(height: 3),
              Text(desc,
                  style: const TextStyle(
                      fontSize: 12.5, color: Color(0xFF64748B), height: 1.4)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildLeftSidebar(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sidebarBg =
        isDark ? const Color(0xFF141B2D) : const Color(0xFFF2F5FA);
    final borderCol =
        isDark ? const Color(0xFF1E293B) : const Color(0xFFE6ECF5);
    final appName = bind.mainGetAppNameSync();

    return Container(
      width: 196,
      decoration: BoxDecoration(
        color: sidebarBg,
        border: Border(right: BorderSide(color: borderCol, width: 1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 顶部可拖拽版本号区
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onPanStart: (_) => windowManager.startDragging(),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
              child: Obx(() => Text(
                    'V${_appVersion.value}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: isDark
                          ? const Color(0xFF64748B)
                          : const Color(0xFF86909C),
                    ),
                  )),
            ),
          ),
          // 头像 + 用户名 + 等级标签 + 双按钮胶囊
          Obx(() {
            final isLogin = gFFI.userModel.userName.value.isNotEmpty;
            final displayName = isLogin
                ? gFFI.userModel.displayNameOrUserName
                : '未登录账号';
            return Column(
              children: [
                const SizedBox(height: 6),
                InkWell(
                  borderRadius: BorderRadius.circular(32),
                  onTap: () {
                    if (!isLogin) {
                      loginDialog();
                    } else {
                      DesktopTabPage.onAddSetting(
                          initialPage: SettingsTabKey.account);
                    }
                  },
                  child: Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFF1E293B), Color(0xFF0A70F5)],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF0A70F5).withOpacity(0.22),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    alignment: Alignment.center,
                    child: isLogin
                        ? Text(
                            displayName.substring(0, 1).toUpperCase(),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                            ),
                          )
                        : const Icon(Icons.person_rounded,
                            color: Colors.white, size: 28),
                  ),
                ),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : const Color(0xFF1D2129),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: isLogin
                            ? const Color(0xFFDFF6F4)
                            : (isDark
                                ? const Color(0xFF1E293B)
                                : const Color(0xFFE5EAF3)),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        isLogin ? '已认证版' : '受控免登',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: isLogin
                              ? const Color(0xFF0E9F94)
                              : const Color(0xFF64748B),
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFFFFF1CC), Color(0xFFFFE299)],
                        ),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.bolt_rounded,
                              size: 11, color: Color(0xFF9A6700)),
                          Text(
                            isLogin ? '专线' : '主控需登录',
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF8A5A00),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // 双操作白色圆角胶囊按钮 (切换/个人中心 或 登录/注册)
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 14),
                  height: 30,
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF1E293B) : Colors.white,
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(
                      color: isDark
                          ? const Color(0xFF334155)
                          : const Color(0xFFE2E8F0),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          borderRadius: const BorderRadius.horizontal(
                              left: Radius.circular(15)),
                          onTap: () {
                            if (isLogin) {
                              DesktopTabPage.onAddSetting(
                                  initialPage: SettingsTabKey.account);
                            } else {
                              loginDialog();
                            }
                          },
                          child: Center(
                            child: Text(
                              isLogin ? '个人中心' : '立即登录',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: isLogin
                                    ? FontWeight.w500
                                    : FontWeight.w600,
                                color: isLogin
                                    ? (isDark
                                        ? const Color(0xFFCBD5E1)
                                        : const Color(0xFF4E5969))
                                    : const Color(0xFF0A70F5),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Container(
                        width: 1,
                        height: 13,
                        color: isDark
                            ? const Color(0xFF334155)
                            : const Color(0xFFE5E9F2),
                      ),
                      Expanded(
                        child: InkWell(
                          borderRadius: const BorderRadius.horizontal(
                              right: Radius.circular(15)),
                          onTap: () {
                            if (isLogin) {
                              logOutConfirmDialog();
                            } else {
                              registerDialog();
                            }
                          },
                          child: Center(
                            child: Text(
                              isLogin ? '退出登录' : '注册账号',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                                color: isDark
                                    ? const Color(0xFFCBD5E1)
                                    : const Color(0xFF4E5969),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          }),
          const SizedBox(height: 18),
          // 垂直主导航菜单
          _buildNavItem(context, 0, Icons.desktop_windows_rounded, '主页'),
          _buildNavItem(context, 1, Icons.devices_rounded, '设备列表'),
          _buildNavItem(context, 2, Icons.grid_view_rounded, '屏幕墙'),
          if (!bind.isDisableSettings())
            _buildNavItem(context, 3, Icons.settings_outlined, '高级设置'),
          const Spacer(),
          // 未安装或旧版本系统服务时的深蓝便捷升级横幅
          if (isWindows &&
              !bind.isDisableInstallation() &&
              (!bind.mainIsInstalled() || bind.mainIsInstalledLowerVersion()))
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () async {
                  await rustDeskWinManager.closeAllSubWindows();
                  bind.mainGotoInstall();
                },
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF0A2458), Color(0xFF0A70F5)],
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.16),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(Icons.rocket_launch_rounded,
                            color: Colors.white, size: 16),
                      ),
                      const SizedBox(width: 9),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '升级完整版服务',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            SizedBox(height: 1),
                            Text(
                              '同步更新后台守护服务',
                              style: TextStyle(
                                color: Color(0xFFBFDBFE),
                                fontSize: 10.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          // 左下角品牌标识（光学垂直居中对齐菜单轴线）
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 18),
            child: SizedBox(
              height: 26,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 22,
                    height: 22,
                    child: Center(child: loadIcon(22)),
                  ),
                  const SizedBox(width: 8),
                  Transform.translate(
                    offset: const Offset(0, -0.5),
                    child: Text(
                      appName,
                      strutStyle: const StrutStyle(
                        fontSize: 17,
                        height: 1.0,
                        forceStrutHeight: true,
                      ),
                      style: TextStyle(
                        fontSize: 17,
                        height: 1.0,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.3,
                        color: isDark ? Colors.white : const Color(0xFF0A70F5),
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

  Widget _buildNavItem(
      BuildContext context, int index, IconData icon, String label) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Obx(() {
      final active = qfgMainNavIndex.value == index;
      final activeBg = isDark
          ? const Color(0xFF0A70F5).withOpacity(0.22)
          : const Color(0xFFE1ECFE);
      final activeColor =
          isDark ? const Color(0xFF60A5FA) : const Color(0xFF0A70F5);
      final inactiveColor =
          isDark ? const Color(0xFF94A3B8) : const Color(0xFF4E5969);

      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            qfgMainNavIndex.value = index;
          },
          child: Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: active ? activeBg : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox(
                  width: 22,
                  height: 22,
                  child: Center(
                    child: Icon(
                      icon,
                      size: 18,
                      color: active ? activeColor : inactiveColor,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  label,
                  strutStyle: const StrutStyle(
                    fontSize: 13.5,
                    height: 1.15,
                    forceStrutHeight: true,
                  ),
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.15,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                    color: active ? activeColor : inactiveColor,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }

  Widget _buildRightTopBar(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final iconCol = isDark ? const Color(0xFFCBD5E1) : const Color(0xFF4E5969);

    return Container(
      height: 44,
      color: isDark ? const Color(0xFF0F172A) : Colors.white,
      child: Row(
        children: [
          // 左侧场景下拉（移出双击手势竞争区，点击 0 延迟瞬开）
          const SizedBox(width: 38),
          Obx(() => qfgMainNavIndex.value == 0
              ? InkWell(
                  key: _sceneBtnKey,
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => _openSceneMenuInstant(context),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _sceneMode.value,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color:
                                isDark ? Colors.white : const Color(0xFF1D2129),
                          ),
                        ),
                        const SizedBox(width: 3),
                        Icon(Icons.keyboard_arrow_down_rounded,
                            size: 18, color: iconCol),
                      ],
                    ),
                  ),
                )
              : const SizedBox.shrink()),
          // 顶部可拖拽及双击最大化空白区
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onPanStart: (_) => windowManager.startDragging(),
              onDoubleTap: () async {
                if (await windowManager.isMaximized()) {
                  windowManager.unmaximize();
                } else {
                  windowManager.maximize();
                }
              },
              child: const SizedBox(height: 44),
            ),
          ),
          // 快速上手浅蓝胶囊按钮
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _showQuickGuideDialog(context),
            child: Container(
              height: 26,
              padding: const EdgeInsets.symmetric(horizontal: 11),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF0A70F5).withOpacity(0.18)
                    : const Color(0xFFEDF4FF),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.menu_book_rounded,
                      size: 13.5, color: Color(0xFF0A70F5)),
                  SizedBox(width: 5),
                  Text(
                    '快速上手',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF0A70F5),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          _topIconBtn(
            tooltip: '安全与密码设置',
            icon: Icons.lock_outline_rounded,
            color: iconCol,
            onTap: () => DesktopTabPage.onAddSetting(
                initialPage: SettingsTabKey.safety),
          ),
          _topIconBtn(
            tooltip: '显示与帧率设置',
            icon: Icons.tune_rounded,
            color: iconCol,
            onTap: () => DesktopTabPage.onAddSetting(
                initialPage: SettingsTabKey.display),
          ),
          _topIconBtn(
            tooltip: isDark ? '切换为亮色模式' : '切换为深色模式',
            icon: isDark
                ? Icons.light_mode_outlined
                : Icons.dark_mode_outlined,
            color: iconCol,
            onTap: () async {
              final next = isDark ? ThemeMode.light : ThemeMode.dark;
              await MyTheme.changeDarkMode(next);
            },
          ),
          PopupMenuButton<String>(
            tooltip: '更多菜单',
            popUpAnimationStyle: AnimationStyle.noAnimation,
            offset: const Offset(0, 36),
            icon: Icon(Icons.menu_rounded, size: 18, color: iconCol),
            splashRadius: 16,
            onSelected: (v) {
              if (v == 'about') {
                DesktopTabPage.onAddSetting(initialPage: SettingsTabKey.about);
              } else if (v == 'network') {
                DesktopTabPage.onAddSetting(
                    initialPage: SettingsTabKey.network);
              } else if (v == 'login') {
                loginDialog();
              } else if (v == 'register') {
                registerDialog();
              }
            },
            itemBuilder: (_) => [
              if (gFFI.userModel.userName.value.isEmpty) ...[
                const PopupMenuItem(
                    value: 'login',
                    child: Text('登录账号', style: TextStyle(fontSize: 13))),
                const PopupMenuItem(
                    value: 'register',
                    child: Text('注册新账号', style: TextStyle(fontSize: 13))),
              ],
              const PopupMenuItem(
                  value: 'network',
                  child: Text('网络代理设置', style: TextStyle(fontSize: 13))),
              const PopupMenuItem(
                  value: 'about',
                  child: Text('关于软件', style: TextStyle(fontSize: 13))),
            ],
          ),
          if (!isMacOS && !kUseCompatibleUiMode) ...[
            Container(
              width: 1,
              height: 14,
              margin: const EdgeInsets.symmetric(horizontal: 4),
              color: isDark ? const Color(0xFF334155) : const Color(0xFFE5E9F2),
            ),
            _winCaptionBtn(
              icon: Icons.remove_rounded,
              color: iconCol,
              onTap: () => windowManager.minimize(),
            ),
            Obx(() => _winCaptionBtn(
                  icon: stateGlobal.isMaximized.isTrue
                      ? Icons.filter_none_rounded
                      : Icons.crop_square_rounded,
                  iconSize: stateGlobal.isMaximized.isTrue ? 14 : 16,
                  color: iconCol,
                  onTap: () async {
                    if (await windowManager.isMaximized()) {
                      windowManager.unmaximize();
                    } else {
                      windowManager.maximize();
                    }
                  },
                )),
            _winCaptionBtn(
              icon: Icons.close_rounded,
              color: iconCol,
              isClose: true,
              onTap: _showCloseConfirmDialog,
            ),
          ],
        ],
      ),
    );
  }

  Widget _topIconBtn({
    required String tooltip,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(7),
          child: Icon(icon, size: 17.5, color: color),
        ),
      ),
    );
  }

  Widget _winCaptionBtn({
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
    double iconSize = 17,
    bool isClose = false,
  }) {
    final RxBool hovered = false.obs;
    return MouseRegion(
      onEnter: (_) => hovered.value = true,
      onExit: (_) => hovered.value = false,
      child: GestureDetector(
        onTap: onTap,
        child: Obx(() => Container(
              width: 40,
              height: 44,
              color: hovered.value
                  ? (isClose
                      ? const Color(0xFFE81123)
                      : color.withOpacity(0.1))
                  : Colors.transparent,
              alignment: Alignment.center,
              child: Icon(
                icon,
                size: iconSize,
                color: hovered.value && isClose ? Colors.white : color,
              ),
            )),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (bind.isIncomingOnly()) {
      final legacy = Scaffold(
        backgroundColor: Theme.of(context).colorScheme.background,
        body: DesktopTab(controller: tabController),
      );
      return isMacOS || kUseCompatibleUiMode
          ? legacy
          : Obx(() => DragToResizeArea(
                resizeEdgeSize: stateGlobal.resizeEdgeSize.value,
                enableResizeEdges: windowManagerEnableResizeEdges,
                child: legacy,
              ));
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final shell = Scaffold(
      backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildLeftSidebar(context),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildRightTopBar(context),
                Expanded(
                  child: Obx(() => IndexedStack(
                        index: qfgMainNavIndex.value,
                        children: [
                          const DesktopHomePage(
                              key: ValueKey(kTabLabelHomePage)),
                          const QfgDeviceListPage(),
                          const QfgScreenWallPage(),
                          DesktopSettingPage(
                            key: const ValueKey(kTabLabelSettingPage),
                            initialTabkey: SettingsTabKey.general,
                          ),
                        ],
                      )),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    return shell;
  }
}
