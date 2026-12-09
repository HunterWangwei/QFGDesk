import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/widgets/animated_rotation_widget.dart';
import 'package:flutter_hbb/common/widgets/autocomplete.dart';
import 'package:flutter_hbb/common/widgets/custom_password.dart';
import 'package:flutter_hbb/common/widgets/login.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/connection_page.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:flutter_hbb/desktop/pages/desktop_tab_page.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:flutter_hbb/utils/multi_window_manager.dart';
import 'package:flutter_hbb/utils/platform_channel.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/window_manager.dart';
import 'package:window_size/window_size.dart' as window_size;

/// 连接模式枚举：0=远程控制, 1=文件传输, 2=终端, 3=观看模式, 4=远程摄像头
enum QfgConnectMode {
  remoteControl,
  fileTransfer,
  terminal,
  viewOnly,
  camera,
}

class DesktopHomePage extends StatefulWidget {
  const DesktopHomePage({Key? key}) : super(key: key);

  @override
  State<DesktopHomePage> createState() => _DesktopHomePageState();
}

const borderColor = Color(0xFF0A70F5);

class _DesktopHomePageState extends State<DesktopHomePage>
    with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  @override
  bool get wantKeepAlive => true;

  var systemError = '';
  StreamSubscription? _uniLinksSubscription;
  var svcStopped = false.obs;
  var watchIsCanScreenRecording = false;
  var watchIsProcessTrust = false;
  var watchIsInputMonitoring = false;
  var watchIsCanRecordAudio = false;
  Timer? _updateTimer;

  final RxBool _block = false.obs;
  final GlobalKey _childKey = GlobalKey();

  // ToDesk 主页交互状态
  final RxBool _hideMyId = false.obs;
  final RxBool _showMyPwd = false.obs;
  final Rx<QfgConnectMode> _connectMode = QfgConnectMode.remoteControl.obs;
  final IDTextEditingController _remoteIdCtrl = IDTextEditingController();
  final TextEditingController _remoteFieldCtrl = TextEditingController();
  final FocusNode _remoteFocusNode = FocusNode();
  final RxBool _remoteFocused = false.obs;
  final RxString _remoteRawInput = ''.obs;
  final RxString _localLanIp = ''.obs;
  int _lanIpTick = 0;
  final AllPeersLoader _allPeersLoader = AllPeersLoader();
  Iterable<Peer> _autocompleteOpts = const [];

  String get _localHostname {
    try {
      return Platform.localHostname;
    } catch (_) {
      return '';
    }
  }

  Widget _buildBlock({required Widget child}) {
    return buildRemoteBlock(
        block: _block, mask: true, use: canBeBlocked, child: child);
  }

  Future<void> _updateConnStatus() async {
    try {
      final status =
          jsonDecode(await bind.mainGetConnectStatus()) as Map<String, dynamic>;
      final statusNum = status['status_num'] as int;
      if (statusNum == 0) {
        stateGlobal.svcStatus.value = SvcStatus.connecting;
      } else if (statusNum == 1) {
        stateGlobal.svcStatus.value = SvcStatus.ready;
      } else {
        stateGlobal.svcStatus.value = SvcStatus.notReady;
      }
      if (status['video_conn_count'] is int) {
        stateGlobal.videoConnCount.value = status['video_conn_count'] as int;
      }
    } catch (_) {}
  }

  Future<void> _refreshLocalLanIp() async {
    if (isWeb) return;
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
        includeLinkLocal: false,
      );
      String? primary;
      String? fallback;
      for (final iface in interfaces) {
        final lower = iface.name.toLowerCase();
        final isVirtual = lower.contains('vethernet') ||
            lower.contains('wsl') ||
            lower.contains('vmware') ||
            lower.contains('virtualbox') ||
            lower.contains('vbox') ||
            lower.contains('loopback') ||
            lower.contains('docker');
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (ip.startsWith('127.') || ip.startsWith('169.254.')) continue;
          if (!isVirtual &&
              (ip.startsWith('192.168.') ||
                  ip.startsWith('10.') ||
                  RegExp(r'^172\.(1[6-9]|2\d|3[0-1])\.').hasMatch(ip))) {
            primary ??= ip;
          }
          fallback ??= ip;
        }
      }
      _localLanIp.value = primary ?? fallback ?? '';
    } catch (_) {}
  }

  bool _isLanOrDirectTarget(String target) {
    final t = target.trim();
    if (t.isEmpty) return false;
    if (t.contains('.') || t.contains(':')) {
      return true;
    }
    return gFFI.lanPeersModel.peers
        .any((p) => p.online && (p.id == t || p.note == t));
  }

  void _copyInvitation(ServerModel model) {
    final id = model.serverId.text.trim();
    final pwd = model.serverPasswd.text.trim();
    final lanIp = _localLanIp.value.trim();
    final appName = bind.mainGetAppNameSync();
    final lanLine = lanIp.isNotEmpty ? '局域网直连 IP：$lanIp（免服务端）\n' : '';
    final text = '【$appName 远程协助邀请】\n'
        '设备名称：$_localHostname\n'
        '设备代码：$id\n'
        '$lanLine'
        '临时密码：$pwd';
    Clipboard.setData(ClipboardData(text: text));
    showToast('已复制本机远程协助邀请信息');
  }

  Future<void> _onTriggerConnect() async {
    final targetId = _remoteIdCtrl.id.trim();
    if (targetId.isEmpty) {
      _remoteFocusNode.requestFocus();
      showToast('请输入远程设备代码或局域网 IP');
      return;
    }
    final isLanDirect = _isLanOrDirectTarget(targetId);
    if (!isLanDirect &&
        gFFI.userModel.userName.value.isEmpty &&
        bind.mainGetLocalOption(key: 'access_token').isEmpty) {
      showToast('公网设备代码连接需先登录账号（局域网可直接输入对方 IP 免登连接）');
      final ok = await loginDialog();
      if (ok != true || gFFI.userModel.userName.value.isEmpty) {
        return;
      }
    }
    final mode = _connectMode.value;
    if (mode == QfgConnectMode.viewOnly) {
      await bind.mainSetUserDefaultOption(
          key: kOptionToggleViewOnly, value: 'Y');
    }
    await connect(
      context,
      targetId,
      isFileTransfer: mode == QfgConnectMode.fileTransfer,
      isTerminal: mode == QfgConnectMode.terminal,
      isViewCamera: mode == QfgConnectMode.camera,
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (bind.isIncomingOnly()) {
      return _buildBlock(child: _buildIncomingOnlyCompact(context));
    }
    return _buildBlock(
      child: ChangeNotifierProvider.value(
        value: gFFI.serverModel,
        child: Consumer<ServerModel>(
          builder: (context, model, _) => _buildToDeskMainBody(context, model),
        ),
      ),
    );
  }

  Widget _buildIncomingOnlyCompact(BuildContext context) {
    final model = gFFI.serverModel;
    return Container(
      key: _childKey,
      padding: const EdgeInsets.all(20),
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('本机受控终端',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          SelectableText('设备代码：${model.serverId.text}',
              style:
                  const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          SelectableText('临时密码：${model.serverPasswd.text}',
              style: const TextStyle(fontSize: 15)),
          const SizedBox(height: 12),
          const OnlineStatusWidget(),
        ],
      ),
    );
  }

  Widget _buildToDeskMainBody(BuildContext context, ServerModel model) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgCol = isDark ? const Color(0xFF0F172A) : Colors.white;

    return Container(
      color: bgCol,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(44, 22, 44, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1. 允许控制本设备 + 蓝色拨动开关 + 安全保护胶囊
            if (!bind.isOutgoingOnly()) ...[
              _buildAllowControlHeader(context, model),
              const SizedBox(height: 16),
              // 2. 左右双栏合一浅灰本机信息大卡片（设备代码 + 连接模式/临时密码）
              _buildLocalDeviceCard(context, model),
              const SizedBox(height: 12),
              _buildPasswordPolicyCheckRow(context, model),
              const SizedBox(height: 32),
            ],

            // 3. 远程控制设备标题 + 实时绿色就绪提示
            _buildRemoteSectionHeader(context),
            const SizedBox(height: 14),

            // 4. 等高圆角胶囊远程设备代码输入框 + 蓝色圆角胶囊「连接」按钮
            _buildRemoteInputAndButtonRow(context),
            const SizedBox(height: 14),

            // 5. 五项连接模式单选按钮行
            _buildModeRadioRow(context),
            const SizedBox(height: 28),

            // 6. 底部状态与账号/能力横幅卡片
            _buildBottomBanner(context),
          ],
        ),
      ),
    );
  }

  Widget _buildAllowControlHeader(BuildContext context, ServerModel model) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Row(
      children: [
        Text(
          '允许控制本设备',
          style: TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w700,
            color: isDark ? Colors.white : const Color(0xFF1D2129),
          ),
        ),
        const SizedBox(width: 10),
        // ToDesk 风格紧凑蓝色拨动开关
        Obx(() {
          final allowed = !svcStopped.value;
          return GestureDetector(
            onTap: () async {
              await start_service(!allowed);
              svcStopped.value = allowed;
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              width: 38,
              height: 21,
              padding: const EdgeInsets.all(2.5),
              decoration: BoxDecoration(
                color: allowed
                    ? const Color(0xFF0A70F5)
                    : (isDark
                        ? const Color(0xFF334155)
                        : const Color(0xFFCBD5E1)),
                borderRadius: BorderRadius.circular(12),
              ),
              alignment:
                  allowed ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                width: 16,
                height: 16,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          );
        }),
        const SizedBox(width: 14),
        // 安全密码保护提示胶囊
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setPasswordDialog(),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
            decoration: BoxDecoration(
              color: isDark
                  ? const Color(0xFF423616)
                  : const Color(0xFFFFF6D8),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.verified_user_rounded,
                    size: 13.5, color: Color(0xFFB58105)),
                SizedBox(width: 5),
                Text(
                  '配置固定安全密码保护',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF946800),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLocalDeviceCard(BuildContext context, ServerModel model) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF162033) : const Color(0xFFF6F8FB);
    final dividerCol =
        isDark ? const Color(0xFF28354C) : const Color(0xFFE5E9F2);
    final titleCol = isDark ? Colors.white : const Color(0xFF1D2129);
    final subCol =
        isDark ? const Color(0xFF86909C) : const Color(0xFF86909C);
    final iconCol =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF4E5969);
    final RxBool refreshHover = false.obs;

    final showOneTime = model.approveMode != 'click' &&
        model.verificationMethod != kUsePermanentPassword;
    String modeLabel = '连接模式-临时密码';
    if (model.verificationMethod == kUsePermanentPassword) {
      modeLabel = '连接模式-固定密码';
    } else if (model.verificationMethod == kUseBothPasswords) {
      modeLabel = '连接模式-双重密码';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 22),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // 左栏：设备代码 + 设备别名
          Expanded(
            flex: 11,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '设备代码',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: titleCol,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        _localHostname.isEmpty ? '本机终端' : _localHostname,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: subCol),
                      ),
                    ),
                    Obx(() {
                      final ip = _localLanIp.value;
                      if (ip.isEmpty) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Tooltip(
                          message: '点击复制本机局域网 IP（同局域网免服务端直接输入此 IP 即可远控）',
                          child: InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () {
                              Clipboard.setData(ClipboardData(text: ip));
                              showToast('已复制本机局域网直连 IP: $ip');
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? const Color(0xFF0A70F5).withOpacity(0.2)
                                    : const Color(0xFFE6F0FF),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.lan_outlined,
                                      size: 11.5, color: Color(0xFF0A70F5)),
                                  const SizedBox(width: 4),
                                  Text(
                                    ip,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF0A70F5),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Flexible(
                      child: ValueListenableBuilder<TextEditingValue>(
                        valueListenable: model.serverId,
                        builder: (_, val, __) {
                          final rawId = val.text.trim();
                          return Obx(() => FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: SelectableText(
                                  _hideMyId.value
                                      ? '*** *** ***'
                                      : (rawId.isEmpty ? '正在获取...' : rawId),
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontSize: 27,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.6,
                                    color: titleCol,
                                  ),
                                ),
                              ));
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    _inlineActionIcon(
                      tooltip: '复制设备代码',
                      icon: Icons.content_copy_rounded,
                      color: iconCol,
                      onTap: () {
                        if (model.serverId.text.isNotEmpty) {
                          Clipboard.setData(
                              ClipboardData(text: model.serverId.text));
                          showToast('已复制本机设备代码');
                        }
                      },
                    ),
                    _inlineActionIcon(
                      tooltip: '复制远程协助邀请口令（含代码与密码）',
                      icon: Icons.qr_code_2_rounded,
                      color: iconCol,
                      onTap: () => _copyInvitation(model),
                    ),
                    Obx(() => _inlineActionIcon(
                          tooltip: _hideMyId.value ? '显示设备代码' : '隐藏设备代码',
                          icon: _hideMyId.value
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                          color: iconCol,
                          onTap: () => _hideMyId.value = !_hideMyId.value,
                        )),
                  ],
                ),
              ],
            ),
          ),
          // 中间竖向分隔线
          Container(
            width: 1,
            height: 60,
            margin: const EdgeInsets.symmetric(horizontal: 22),
            color: dividerCol,
          ),
          // 右栏：连接模式下拉 + 临时密码遮罩与刷新
          Expanded(
            flex: 9,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                PopupMenuButton<String>(
                  tooltip: '切换受控验证模式',
                  popUpAnimationStyle: AnimationStyle.noAnimation,
                  offset: const Offset(0, 28),
                  onSelected: (method) {
                    if (method == 'set_perm') {
                      setPasswordDialog();
                    } else {
                      model.setVerificationMethod(method);
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: kUseTemporaryPassword,
                      child:
                          Text('仅使用临时密码验证', style: TextStyle(fontSize: 13)),
                    ),
                    PopupMenuItem(
                      value: kUseBothPasswords,
                      child:
                          Text('同时启用临时与固定密码', style: TextStyle(fontSize: 13)),
                    ),
                    PopupMenuItem(
                      value: kUsePermanentPassword,
                      child:
                          Text('仅使用固定安全密码', style: TextStyle(fontSize: 13)),
                    ),
                    PopupMenuDivider(),
                    PopupMenuItem(
                      value: 'set_perm',
                      child:
                          Text('设置 / 修改固定密码...', style: TextStyle(fontSize: 13)),
                    ),
                  ],
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        modeLabel,
                        style: TextStyle(fontSize: 13.5, color: subCol),
                      ),
                      const SizedBox(width: 2),
                      Icon(Icons.keyboard_arrow_down_rounded,
                          size: 17, color: subCol),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: ValueListenableBuilder<TextEditingValue>(
                        valueListenable: model.serverPasswd,
                        builder: (_, val, __) {
                          final pwd = val.text.trim();
                          return Obx(() {
                            final display = !showOneTime
                                ? '已启用固定密码'
                                : (_showMyPwd.value ? pwd : '********');
                            return SelectableText(
                              display,
                              style: TextStyle(
                                fontSize: showOneTime ? 21 : 15,
                                fontWeight: FontWeight.w700,
                                letterSpacing: showOneTime ? 1.4 : 0.2,
                                color: titleCol,
                              ),
                            );
                          });
                        },
                      ),
                    ),
                    if (showOneTime)
                      Obx(() => _inlineActionIcon(
                            tooltip: _showMyPwd.value ? '隐藏临时密码' : '查看临时密码',
                            icon: _showMyPwd.value
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            color: iconCol,
                            onTap: () =>
                                _showMyPwd.value = !_showMyPwd.value,
                          )),
                    if (showOneTime)
                      AnimatedRotationWidget(
                        onPressed: () => bind.mainUpdateTemporaryPassword(),
                        onHover: (v) => refreshHover.value = v,
                        child: Tooltip(
                          message: '刷新临时密码',
                          child: Obx(() => Padding(
                                padding: const EdgeInsets.all(6),
                                child: Icon(
                                  Icons.refresh_rounded,
                                  size: 19,
                                  color: refreshHover.value
                                      ? const Color(0xFF0A70F5)
                                      : iconCol,
                                ),
                              )),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _inlineActionIcon({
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
          padding: const EdgeInsets.all(6),
          child: Icon(icon, size: 18, color: color),
        ),
      ),
    );
  }

  Widget _buildPasswordPolicyCheckRow(
      BuildContext context, ServerModel model) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final permOnly = model.verificationMethod == kUsePermanentPassword;
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: () {
        if (!permOnly) {
          setPasswordDialog(notEmptyCallback: () {
            model.setVerificationMethod(kUsePermanentPassword);
          });
        } else {
          model.setVerificationMethod(kUseBothPasswords);
        }
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 18,
            height: 18,
            child: Checkbox(
              value: permOnly,
              activeColor: const Color(0xFF0A70F5),
              onChanged: (v) {
                if (v == true) {
                  setPasswordDialog(notEmptyCallback: () {
                    model.setVerificationMethod(kUsePermanentPassword);
                  });
                } else {
                  model.setVerificationMethod(kUseBothPasswords);
                }
              },
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '控制本设备仅限使用固定安全密码校验',
            style: TextStyle(
              fontSize: 13,
              color: isDark
                  ? const Color(0xFF94A3B8)
                  : const Color(0xFF86909C),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRemoteSectionHeader(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          '远程控制设备',
          style: TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w700,
            color: isDark ? Colors.white : const Color(0xFF1D2129),
          ),
        ),
        const SizedBox(width: 12),
        Obx(() {
          final stopped = svcStopped.value;
          final status = stateGlobal.svcStatus.value;
          final lanIp = _localLanIp.value;
          final isReady = !stopped && status == SvcStatus.ready;
          final isConnecting = !stopped && status == SvcStatus.connecting;
          final lanReadyOffline = !stopped && !isReady && lanIp.isNotEmpty;

          final color = isReady
              ? const Color(0xFF16A34A)
              : (lanReadyOffline
                  ? const Color(0xFF0A70F5)
                  : (isConnecting
                      ? const Color(0xFFD97706)
                      : const Color(0xFFDC2626)));
          final icon = isReady
              ? Icons.check_circle_rounded
              : (lanReadyOffline
                  ? Icons.lan_rounded
                  : (isConnecting
                      ? Icons.sync_rounded
                      : Icons.error_rounded));
          final text = isReady
              ? '已准备好连接 (端到端加密 · 支持设备代码与局域网 IP 直连)'
              : (stopped
                  ? '本机受控服务已关闭'
                  : (lanReadyOffline
                      ? '局域网免服务端直连已就绪 (输内网 IP 或在设备列表扫描即可远控)'
                      : (isConnecting
                          ? '正在连接加密信令节点...'
                          : '网络未就绪，请检查服务器或局域网连接')));

          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15.5, color: color),
              const SizedBox(width: 5),
              Text(
                text,
                style: TextStyle(
                  fontSize: 12.5,
                  color: isReady
                      ? (isDark
                          ? const Color(0xFF94A3B8)
                          : const Color(0xFF86909C))
                      : color,
                ),
              ),
            ],
          );
        }),
      ],
    );
  }

  Widget _inputSuffixBtn({
    required String tooltip,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
    double size = 18.5,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(15),
        onTap: onTap,
        child: SizedBox(
          width: 30,
          height: 30,
          child: Center(
            child: Icon(icon, size: size, color: color),
          ),
        ),
      ),
    );
  }

  Widget _buildRemoteInputAndButtonRow(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final inputBorderCol =
        isDark ? const Color(0xFF334155) : const Color(0xFFD9DFE8);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: RawAutocomplete<Peer>(
            focusNode: _remoteFocusNode,
            textEditingController: _remoteFieldCtrl,
            optionsBuilder: (TextEditingValue textEditingValue) {
              if (_allPeersLoader.needLoad) {
                _allPeersLoader.getAllPeers();
              }
              final mergedPeers = <Peer>[
                ...gFFI.lanPeersModel.peers,
                ..._allPeersLoader.peers.where(
                    (p) => !gFFI.lanPeersModel.peers.any((lp) => lp.id == p.id)),
              ];
              final query = textEditingValue.text.replaceAll(' ', '').trim();
              if (query.isEmpty) {
                _autocompleteOpts = mergedPeers.take(8).toList();
              } else {
                final q = query.toLowerCase();
                _autocompleteOpts = mergedPeers
                    .where((peer) =>
                        peer.id.toLowerCase().contains(q) ||
                        peer.note.toLowerCase().contains(q) ||
                        peer.alias.toLowerCase().contains(q) ||
                        peer.hostname.toLowerCase().contains(q) ||
                        peer.username.toLowerCase().contains(q))
                    .toList();
              }
              _allPeersLoader.queryOnlines(_autocompleteOpts);
              return _autocompleteOpts;
            },
            fieldViewBuilder: (ctx, fieldCtrl, focusNode, _) {
              updateTextAndPreserveSelection(fieldCtrl, _remoteIdCtrl.text);
              return Obx(() {
                final focused = _remoteFocused.value;
                final hasText = _remoteRawInput.value.isNotEmpty;
                return Container(
                  height: 46,
                  padding: const EdgeInsets.only(left: 22, right: 10),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF162033) : Colors.white,
                    borderRadius: BorderRadius.circular(23),
                    border: Border.all(
                      color: focused
                          ? const Color(0xFF0A70F5)
                          : inputBorderCol,
                      width: focused ? 1.5 : 1.1,
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: fieldCtrl,
                          focusNode: focusNode,
                          autocorrect: false,
                          enableSuggestions: false,
                          keyboardType: TextInputType.visiblePassword,
                          inputFormatters: [IDTextInputFormatter()],
                          textAlignVertical: TextAlignVertical.center,
                          strutStyle: const StrutStyle(
                            fontSize: 16.5,
                            height: 1.15,
                            forceStrutHeight: true,
                          ),
                          style: TextStyle(
                            fontSize: 16.5,
                            height: 1.15,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.4,
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF1D2129),
                          ),
                          onChanged: (v) {
                            _remoteIdCtrl.id = v;
                            _remoteRawInput.value = _remoteIdCtrl.id;
                          },
                          onSubmitted: (_) => _onTriggerConnect(),
                          decoration: const InputDecoration(
                            isCollapsed: true,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            contentPadding: EdgeInsets.zero,
                            hintText: '请输入远程设备代码 / 局域网 IP (支持免服务端直连)',
                            hintStyle: TextStyle(
                              fontSize: 14,
                              height: 1.15,
                              fontWeight: FontWeight.w400,
                              color: Color(0xFFA8B0BD),
                            ),
                          ),
                        ).workaroundFreezeLinuxMint(),
                      ),
                      if (hasText)
                        _inputSuffixBtn(
                          tooltip: '清空',
                          icon: Icons.clear_rounded,
                          size: 16.5,
                          color: const Color(0xFF94A3B8),
                          onTap: () {
                            _remoteIdCtrl.id = '';
                            fieldCtrl.clear();
                            _remoteRawInput.value = '';
                          },
                        ),
                      _inputSuffixBtn(
                        tooltip: '打开设备列表',
                        icon: Icons.star_border_rounded,
                        size: 18.5,
                        color: const Color(0xFF86909C),
                        onTap: () => qfgMainNavIndex.value = 1,
                      ),
                      _inputSuffixBtn(
                        tooltip: '最近连接记录',
                        icon: Icons.keyboard_arrow_down_rounded,
                        size: 20,
                        color: const Color(0xFF86909C),
                        onTap: () {
                          if (_allPeersLoader.needLoad) {
                            _allPeersLoader.getAllPeers();
                          }
                          if (!isWeb) {
                            bind.mainLoadLanPeers();
                            bind.mainDiscover();
                          }
                          focusNode.requestFocus();
                        },
                      ),
                    ],
                  ),
                );
              });
            },
            onSelected: (peer) {
              setState(() {
                _remoteIdCtrl.id = peer.id;
                _remoteRawInput.value = peer.id;
                FocusScope.of(context).unfocus();
              });
            },
            optionsViewBuilder: (ctx, onSelected, options) {
              final list = options.toList();
              if (list.isEmpty) return const SizedBox.shrink();
              return Align(
                alignment: Alignment.topLeft,
                child: Material(
                  elevation: 6,
                  borderRadius: BorderRadius.circular(12),
                  child: ConstrainedBox(
                    constraints:
                        const BoxConstraints(maxHeight: 220, maxWidth: 440),
                    child: ListView.builder(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      shrinkWrap: true,
                      itemCount: list.length,
                      itemBuilder: (_, idx) => AutocompletePeerTile(
                        peer: list[idx],
                        onSelect: () => onSelected(list[idx]),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(width: 16),
        // 与输入框严格等高（46px）且相同胶囊圆角（23px）的「连接」按钮
        Obx(() {
          final hasId = _remoteRawInput.value.trim().isNotEmpty;
          return Material(
            color:
                hasId ? const Color(0xFF0A70F5) : const Color(0xFF8ABCF9),
            borderRadius: BorderRadius.circular(23),
            child: InkWell(
              borderRadius: BorderRadius.circular(23),
              onTap: _onTriggerConnect,
              child: Container(
                width: 138,
                height: 46,
                alignment: Alignment.center,
                child: const Text(
                  '连接',
                  strutStyle: StrutStyle(
                    fontSize: 15.5,
                    height: 1.0,
                    forceStrutHeight: true,
                  ),
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 15.5,
                    height: 1.0,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildModeRadioRow(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Obx(() {
      final cur = _connectMode.value;
      return Wrap(
        spacing: 26,
        runSpacing: 8,
        children: [
          _modeRadio(isDark, cur, QfgConnectMode.remoteControl, '远程控制'),
          _modeRadio(isDark, cur, QfgConnectMode.fileTransfer, '文件传输'),
          _modeRadio(isDark, cur, QfgConnectMode.terminal, '终端'),
          _modeRadio(isDark, cur, QfgConnectMode.viewOnly, '观看模式'),
          _modeRadio(isDark, cur, QfgConnectMode.camera, '摄像头'),
        ],
      );
    });
  }

  Widget _modeRadio(
      bool isDark, QfgConnectMode current, QfgConnectMode val, String label) {
    final selected = current == val;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => _connectMode.value = val,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected
                      ? const Color(0xFF0A70F5)
                      : const Color(0xFFC5CDD8),
                  width: selected ? 4.5 : 1.4,
                ),
              ),
            ),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                fontSize: 13.5,
                color: selected
                    ? (isDark ? Colors.white : const Color(0xFF1D2129))
                    : (isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF4E5969)),
                fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomBanner(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final appName = bind.mainGetAppNameSync();

    return Obx(() {
      final isLogin = gFFI.userModel.userName.value.isNotEmpty;
      if (!isLogin) {
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            gradient: LinearGradient(
              colors: isDark
                  ? [const Color(0xFF172554), const Color(0xFF1E3A8A)]
                  : [const Color(0xFFEAF2FF), const Color(0xFFF3F8FF)],
            ),
            border: Border.all(
              color: isDark
                  ? const Color(0xFF1D4ED8)
                  : const Color(0xFFCCE0FF),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: const Color(0xFF0A70F5).withOpacity(0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.verified_user_rounded,
                    color: Color(0xFF0A70F5), size: 21),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '登录 $appName 账号以解锁远程主控与云端设备列表',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white : const Color(0xFF1D2129),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '本机作为被控端无需登录 · 主动控制远端主机与多端同步需验证账号',
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark
                            ? const Color(0xFF93C5FD)
                            : const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF0A70F5),
                  backgroundColor:
                      isDark ? Colors.transparent : Colors.white,
                  side: const BorderSide(color: Color(0xFF0A70F5)),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                ),
                onPressed: () => registerDialog(),
                child: const Text('免费注册',
                    style:
                        TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0A70F5),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                ),
                onPressed: () => loginDialog(),
                child: const Text('立即登录',
                    style:
                        TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        );
      }

      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 15),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          gradient: const LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [Color(0xFF0A58CA), Color(0xFF0A70F5)],
          ),
        ),
        child: Row(
          children: [
            const Icon(Icons.hd_rounded, color: Colors.white, size: 28),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '原生 4K 高清画质 · 最高 120 FPS 显卡硬件加速已就绪',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '已登录账号：${gFFI.userModel.displayNameOrUserName} · 云端设备地址簿已自动同步',
                    style: TextStyle(
                      color: Colors.white.withOpacity(0.86),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF0A58CA),
                elevation: 0,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
              onPressed: () => qfgMainNavIndex.value = 1,
              child: const Text(
                '打开设备列表',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      );
    });
  }

  @override
  void initState() {
    super.initState();
    _remoteFocusNode.addListener(() {
      _remoteFocused.value = _remoteFocusNode.hasFocus;
    });
    // 启动软件后默认自动开启后台远程服务
    if (!bind.isIncomingOnly() && !bind.isOutgoingOnly()) {
      Future.microtask(() async {
        if (await mainGetBoolOption(kOptionStopService)) {
          await start_service(true);
          svcStopped.value = false;
        }
      });
    }
    _refreshLocalLanIp();
    if (!isWeb && !bind.isIncomingOnly()) {
      bind.mainLoadLanPeers();
      bind.mainDiscover();
    }
    _allPeersLoader.init(setState);
    _updateTimer = periodic_immediate(const Duration(seconds: 1), () async {
      _lanIpTick = (_lanIpTick + 1) % 10;
      if (_lanIpTick == 0) {
        _refreshLocalLanIp();
      }
      await gFFI.serverModel.fetchID();
      await _updateConnStatus();
      final error = await bind.mainGetError();
      if (systemError != error) {
        systemError = error;
        if (mounted) setState(() {});
      }
      final v = await mainGetBoolOption(kOptionStopService);
      if (v != svcStopped.value) {
        svcStopped.value = v;
        if (mounted) setState(() {});
      }
      if (watchIsCanScreenRecording) {
        if (bind.mainIsCanScreenRecording(prompt: false)) {
          watchIsCanScreenRecording = false;
          if (mounted) setState(() {});
        }
      }
      if (watchIsProcessTrust) {
        if (bind.mainIsProcessTrusted(prompt: false)) {
          watchIsProcessTrust = false;
          if (mounted) setState(() {});
        }
      }
      if (watchIsInputMonitoring) {
        if (bind.mainIsCanInputMonitoring(prompt: false)) {
          watchIsInputMonitoring = false;
          if (mounted) setState(() {});
        }
      }
      if (watchIsCanRecordAudio) {
        if (isMacOS) {
          Future.microtask(() async {
            if ((await osxCanRecordAudio() ==
                PermissionAuthorizeType.authorized)) {
              watchIsCanRecordAudio = false;
              if (mounted) setState(() {});
            }
          });
        } else {
          watchIsCanRecordAudio = false;
          if (mounted) setState(() {});
        }
      }
    });
    Get.put<RxBool>(svcStopped, tag: 'stop-service');
    rustDeskWinManager.registerActiveWindowListener(onActiveWindowChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final lastRemoteId = await bind.mainGetLastRemoteId();
      if (lastRemoteId.isNotEmpty && _remoteIdCtrl.id.isEmpty && mounted) {
        setState(() {
          _remoteIdCtrl.id = lastRemoteId;
          _remoteFieldCtrl.text = _remoteIdCtrl.text;
          _remoteRawInput.value = lastRemoteId;
        });
      }
    });

    screenToMap(window_size.Screen screen) => {
          'frame': {
            'l': screen.frame.left,
            't': screen.frame.top,
            'r': screen.frame.right,
            'b': screen.frame.bottom,
          },
          'visibleFrame': {
            'l': screen.visibleFrame.left,
            't': screen.visibleFrame.top,
            'r': screen.visibleFrame.right,
            'b': screen.visibleFrame.bottom,
          },
          'scaleFactor': screen.scaleFactor,
        };

    bool isChattyMethod(String methodName) {
      switch (methodName) {
        case kWindowBumpMouse:
          return true;
      }
      return false;
    }

    rustDeskWinManager.setMethodHandler((call, fromWindowId) async {
      if (!isChattyMethod(call.method)) {
        debugPrint(
            "[Main] call ${call.method} with args ${call.arguments} from window $fromWindowId");
      }
      if (call.method == kWindowMainWindowOnTop) {
        windowOnTop(null);
      } else if (call.method == kWindowRefreshCurrentUser) {
        gFFI.userModel.refreshCurrentUser();
      } else if (call.method == kWindowGetScreenList) {
        return jsonEncode(
            (await window_size.getScreenList()).map(screenToMap).toList());
      } else if (call.method == kWindowActionRebuild) {
        reloadCurrentWindow();
      } else if (call.method == kWindowEventShow) {
        await rustDeskWinManager.registerActiveWindow(call.arguments["id"]);
      } else if (call.method == kWindowEventHide) {
        await rustDeskWinManager.unregisterActiveWindow(call.arguments['id']);
      } else if (call.method == kWindowConnect) {
        await connectMainDesktop(
          call.arguments['id'],
          isFileTransfer: call.arguments['isFileTransfer'],
          isViewCamera: call.arguments['isViewCamera'],
          isTerminal: call.arguments['isTerminal'],
          isTcpTunneling: call.arguments['isTcpTunneling'],
          isRDP: call.arguments['isRDP'],
          password: call.arguments['password'],
          forceRelay: call.arguments['forceRelay'],
          connToken: call.arguments['connToken'],
          loginMethod: call.arguments['loginMethod'] ?? '',
        );
      } else if (call.method == kWindowBumpMouse) {
        return RdPlatformChannel.instance
            .bumpMouse(dx: call.arguments['dx'], dy: call.arguments['dy']);
      } else if (call.method == kWindowEventMoveTabToNewWindow) {
        final args = call.arguments.split(',');
        int? windowId;
        try {
          windowId = int.parse(args[0]);
        } catch (e) {
          debugPrint("Failed to parse window id '${call.arguments}': $e");
        }
        WindowType? windowType;
        try {
          windowType = WindowType.values.byName(args[3]);
        } catch (e) {
          debugPrint("Failed to parse window type '${call.arguments}': $e");
        }
        if (windowId != null && windowType != null) {
          await rustDeskWinManager.moveTabToNewWindow(
              windowId, args[1], args[2], windowType);
        }
      } else if (call.method == kWindowEventOpenMonitorSession) {
        final args = jsonDecode(call.arguments);
        final windowId = args['window_id'] as int;
        final peerId = args['peer_id'] as String;
        final display = args['display'] as int;
        final displayCount = args['display_count'] as int;
        final windowType = args['window_type'] as int;
        final screenRect = parseParamScreenRect(args);
        await rustDeskWinManager.openMonitorSession(
            windowId, peerId, display, displayCount, screenRect, windowType);
      } else if (call.method == kWindowEventRemoteWindowCoords) {
        final windowId = int.tryParse(call.arguments);
        if (windowId != null) {
          return jsonEncode(
              await rustDeskWinManager.getOtherRemoteWindowCoords(windowId));
        }
      }
    });
    _uniLinksSubscription = listenUniLinks();

    if (bind.isIncomingOnly()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _updateWindowSize();
      });
    }
    WidgetsBinding.instance.addObserver(this);
  }

  _updateWindowSize() {
    RenderObject? renderObject = _childKey.currentContext?.findRenderObject();
    if (renderObject == null) {
      return;
    }
    if (renderObject is RenderBox) {
      final size = renderObject.size;
      if (size != imcomingOnlyHomeSize) {
        imcomingOnlyHomeSize = size;
        windowManager.setSize(getIncomingOnlyHomeSize());
      }
    }
  }

  @override
  void dispose() {
    _allPeersLoader.clear();
    _remoteIdCtrl.dispose();
    _remoteFieldCtrl.dispose();
    _remoteFocusNode.dispose();
    _uniLinksSubscription?.cancel();
    Get.delete<RxBool>(tag: 'stop-service');
    _updateTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      shouldBeBlocked(_block, canBeBlocked);
    }
  }
}

void setPasswordDialog({VoidCallback? notEmptyCallback}) async {
  final p0 = TextEditingController(text: "");
  final p1 = TextEditingController(text: "");
  var errMsg0 = "";
  var errMsg1 = "";
  final localPasswordSet =
      (await bind.mainGetCommon(key: "local-permanent-password-set")) == "true";
  final permanentPasswordSet =
      (await bind.mainGetCommon(key: "permanent-password-set")) == "true";
  final presetPassword = permanentPasswordSet && !localPasswordSet;
  var canSubmit = false;
  final RxString rxPass = "".obs;
  final rules = [
    DigitValidationRule(),
    UppercaseValidationRule(),
    LowercaseValidationRule(),
    MinCharactersValidationRule(8),
  ];
  final maxLength = bind.mainMaxEncryptLen();
  final statusTip = localPasswordSet
      ? translate('password-hidden-tip')
      : (presetPassword ? translate('preset-password-in-use-tip') : '');
  final showStatusTipOnMobile =
      statusTip.isNotEmpty && !isDesktop && !isWebDesktop;

  gFFI.dialogManager.show((setState, close, context) {
    updateCanSubmit() {
      canSubmit = p0.text.trim().isNotEmpty || p1.text.trim().isNotEmpty;
    }

    submit() async {
      if (!canSubmit) {
        return;
      }
      setState(() {
        errMsg0 = "";
        errMsg1 = "";
      });
      final pass = p0.text.trim();
      if (pass.isNotEmpty) {
        final Iterable violations = rules.where((r) => !r.validate(pass));
        if (violations.isNotEmpty) {
          setState(() {
            errMsg0 =
                '${translate('Prompt')}: ${violations.map((r) => r.name).join(', ')}';
          });
          return;
        }
      }
      if (p1.text.trim() != pass) {
        setState(() {
          errMsg1 =
              '${translate('Prompt')}: ${translate("The confirmation is not identical.")}';
        });
        return;
      }
      final ok = await bind.mainSetPermanentPasswordWithResult(password: pass);
      if (!ok) {
        setState(() {
          errMsg0 = '${translate('Prompt')}: ${translate("Failed")}';
        });
        return;
      }
      if (pass.isNotEmpty) {
        notEmptyCallback?.call();
      }
      close();
    }

    return CustomAlertDialog(
      title: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.key, color: Color(0xFF0A70F5)),
          Text(translate("Set Password")).paddingOnly(left: 10),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 500),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: showStatusTipOnMobile ? 0.0 : 6.0,
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    obscureText: true,
                    decoration: InputDecoration(
                        labelText: translate('Password'),
                        errorText: errMsg0.isNotEmpty ? errMsg0 : null),
                    controller: p0,
                    autofocus: true,
                    onChanged: (value) {
                      rxPass.value = value.trim();
                      setState(() {
                        errMsg0 = '';
                        updateCanSubmit();
                      });
                    },
                    maxLength: maxLength,
                  ).workaroundFreezeLinuxMint(),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(child: PasswordStrengthIndicator(password: rxPass)),
              ],
            ).marginOnly(top: 2, bottom: showStatusTipOnMobile ? 2 : 8),
            SizedBox(
              height: showStatusTipOnMobile ? 0.0 : 8.0,
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    obscureText: true,
                    decoration: InputDecoration(
                        labelText: translate('Confirmation'),
                        errorText: errMsg1.isNotEmpty ? errMsg1 : null),
                    controller: p1,
                    onChanged: (value) {
                      setState(() {
                        errMsg1 = '';
                        updateCanSubmit();
                      });
                    },
                    maxLength: maxLength,
                  ).workaroundFreezeLinuxMint(),
                ),
              ],
            ),
            if (statusTip.isNotEmpty)
              Row(
                children: [
                  const Icon(Icons.info, color: Colors.amber, size: 18)
                      .marginOnly(right: 6),
                  Expanded(
                      child: Text(
                    statusTip,
                    style: const TextStyle(fontSize: 13, height: 1.1),
                  ))
                ],
              ).marginOnly(top: 6, bottom: 2),
            SizedBox(
              height: showStatusTipOnMobile ? 0.0 : 8.0,
            ),
            Obx(() => Wrap(
                  runSpacing: showStatusTipOnMobile ? 2.0 : 8.0,
                  spacing: 4,
                  children: rules.map((e) {
                    var checked = e.validate(rxPass.value.trim());
                    return Chip(
                        label: Text(
                          e.name,
                          style: TextStyle(
                              color: checked
                                  ? const Color(0xFF0A9471)
                                  : const Color.fromARGB(255, 198, 86, 157)),
                        ),
                        backgroundColor: checked
                            ? const Color(0xFFD0F7ED)
                            : const Color.fromARGB(255, 247, 205, 232));
                  }).toList(),
                ))
          ],
        ),
      ),
      actions: (() {
        final cancelButton = dialogButton(
          "Cancel",
          icon: const Icon(Icons.close_rounded),
          onPressed: close,
          isOutline: true,
        );
        final removeButton = dialogButton(
          "Remove",
          icon: const Icon(Icons.delete_outline_rounded),
          onPressed: () async {
            setState(() {
              errMsg0 = "";
              errMsg1 = "";
            });
            final ok =
                await bind.mainSetPermanentPasswordWithResult(password: "");
            if (!ok) {
              setState(() {
                errMsg0 = '${translate('Prompt')}: ${translate("Failed")}';
              });
              return;
            }
            close();
          },
          buttonStyle: const ButtonStyle(
              backgroundColor: MaterialStatePropertyAll(Colors.red)),
        );
        final okButton = dialogButton(
          "OK",
          icon: const Icon(Icons.done_rounded),
          onPressed: canSubmit ? submit : null,
        );
        if (!isDesktop && !isWebDesktop && localPasswordSet) {
          return [
            Align(
              alignment: Alignment.centerRight,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    cancelButton,
                    const SizedBox(width: 4),
                    removeButton,
                    const SizedBox(width: 4),
                    okButton,
                  ],
                ),
              ),
            ),
          ];
        }
        return [
          cancelButton,
          if (localPasswordSet) removeButton,
          okButton,
        ];
      })(),
      onSubmit: canSubmit ? submit : null,
      onCancel: close,
    );
  });
}
