import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/animated_rotation_widget.dart';
import 'package:flutter_hbb/common/widgets/login.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:flutter_hbb/desktop/pages/desktop_tab_page.dart';
import 'package:flutter_hbb/models/ab_model.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';

class QfgDeviceListPage extends StatefulWidget {
  const QfgDeviceListPage({Key? key}) : super(key: key);

  @override
  State<QfgDeviceListPage> createState() => _QfgDeviceListPageState();
}

class _QfgDeviceListPageState extends State<QfgDeviceListPage> {
  final TextEditingController _searchCtrl = TextEditingController();
  final RxString _searchQuery = ''.obs;
  final RxBool _expandLan = true.obs;
  final RxBool _expandRecent = false.obs;
  final RxBool _expandMyDevices = true.obs;
  final RxBool _showLocalPwd = false.obs;
  final RxBool _scanningLan = false.obs;
  final RxString _localLanIp = ''.obs;

  /// null 代表当前选中「本设备」，非空代表选中的远端 Peer
  final Rxn<Peer> _selectedPeer = Rxn<Peer>();
  final RxList<Peer> _recentPeers = <Peer>[].obs;
  final RxList<Peer> _lanPeers = <Peer>[].obs;

  String get _localHostname {
    try {
      final h = Platform.localHostname;
      return h.isEmpty ? 'Windows-PC' : h;
    } catch (_) {
      return 'Windows-PC';
    }
  }

  void _onLanModelChanged() {
    if (!mounted) return;
    _lanPeers.assignAll(gFFI.lanPeersModel.peers);
    final sel = _selectedPeer.value;
    if (sel != null) {
      final updated =
          _lanPeers.firstWhereOrNull((p) => p.id == sel.id);
      if (updated != null) {
        _selectedPeer.value = updated;
      }
    }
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

  Future<void> _scanLanDevices({bool showTip = false}) async {
    if (isWeb || _scanningLan.value) return;
    _scanningLan.value = true;
    try {
      await bind.mainLoadLanPeers();
      await bind.mainDiscover();
      if (showTip) {
        showToast('正在扫描同一局域网内的在线设备...');
      }
      await Future.delayed(const Duration(milliseconds: 1200));
      _lanPeers.assignAll(gFFI.lanPeersModel.peers);
    } catch (_) {
    } finally {
      _scanningLan.value = false;
    }
  }

  @override
  void initState() {
    super.initState();
    gFFI.lanPeersModel.addListener(_onLanModelChanged);
    _lanPeers.assignAll(gFFI.lanPeersModel.peers);
    _refreshLocalLanIp();
    _reloadLists();
    _scanLanDevices();
  }

  @override
  void dispose() {
    gFFI.lanPeersModel.removeListener(_onLanModelChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _reloadLists() async {
    try {
      bind.mainLoadRecentPeers();
      final loadStr = await bind.mainLoadRecentPeersForAb(filter: '[]');
      if (loadStr.isNotEmpty) {
        final decoded = jsonDecode(loadStr);
        if (decoded is List) {
          _recentPeers.assignAll(decoded
              .whereType<Map<String, dynamic>>()
              .map(Peer.fromJson)
              .toList());
        }
      } else if (gFFI.recentPeersModel.peers.isNotEmpty) {
        _recentPeers.assignAll(gFFI.recentPeersModel.peers);
      }
    } catch (_) {
      if (gFFI.recentPeersModel.peers.isNotEmpty) {
        _recentPeers.assignAll(gFFI.recentPeersModel.peers);
      }
    }
    if (gFFI.userModel.userName.value.isNotEmpty) {
      gFFI.abModel.pullAb(force: ForcePullAb.listAndCurrent, quiet: true);
    }
  }

  bool _matchesSearch(String text) {
    final q = _searchQuery.value.trim().toLowerCase();
    if (q.isEmpty) return true;
    return text.toLowerCase().contains(q);
  }

  bool _peerMatches(Peer p) {
    final q = _searchQuery.value.trim().toLowerCase();
    if (q.isEmpty) return true;
    return p.id.toLowerCase().contains(q) ||
        p.alias.toLowerCase().contains(q) ||
        p.hostname.toLowerCase().contains(q) ||
        p.username.toLowerCase().contains(q) ||
        p.note.toLowerCase().contains(q);
  }

  void _showAddDeviceDialog() {
    if (gFFI.userModel.userName.value.isEmpty) {
      showToast('请先登录账号后再向云端设备列表添加主机');
      loginDialog();
      return;
    }
    final idCtrl = TextEditingController();
    final aliasCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    String? idErr;

    gFFI.dialogManager.show((setState, close, ctx) {
      Future<void> submit() async {
        final id = idCtrl.text.replaceAll(' ', '').trim();
        if (id.isEmpty) {
          setState(() => idErr = '请输入设备代码');
          return;
        }
        final err = await gFFI.abModel.addIdToCurrent(
          id,
          aliasCtrl.text.trim(),
          '',
          const [],
          noteCtrl.text.trim(),
        );
        if (err != null && err.isNotEmpty) {
          setState(() => idErr = err);
          return;
        }
        showToast('已添加至我的设备列表');
        close();
        _reloadLists();
      }

      return CustomAlertDialog(
        title: const Text('添加设备到我的列表',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        contentBoxConstraints:
            const BoxConstraints(minWidth: 360, maxWidth: 400),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            TextField(
              controller: idCtrl,
              autofocus: true,
              decoration: InputDecoration(
                labelText: '远程设备代码',
                hintText: '例如 928127597',
                errorText: idErr,
                prefixIcon: const Icon(Icons.desktop_windows_rounded, size: 18),
              ),
            ).workaroundFreezeLinuxMint(),
            const SizedBox(height: 12),
            TextField(
              controller: aliasCtrl,
              decoration: const InputDecoration(
                labelText: '设备别名（选填）',
                hintText: '例如 办公室主机 / 财务电脑',
                prefixIcon: Icon(Icons.badge_outlined, size: 18),
              ),
            ).workaroundFreezeLinuxMint(),
            const SizedBox(height: 12),
            TextField(
              controller: noteCtrl,
              onSubmitted: (_) => submit(),
              decoration: const InputDecoration(
                labelText: '备注说明（选填）',
                prefixIcon: Icon(Icons.notes_rounded, size: 18),
              ),
            ).workaroundFreezeLinuxMint(),
          ],
        ),
        actions: [
          dialogButton('取消', onPressed: close, isOutline: true),
          dialogButton('保存设备', onPressed: submit),
        ],
        onCancel: close,
        onSubmit: submit,
      );
    });
  }

  void _copyLocalInvite(ServerModel model) {
    final appName = bind.mainGetAppNameSync();
    final id = model.serverId.text.trim();
    final pwd = model.serverPasswd.text.trim();
    final lanIp = _localLanIp.value.trim();
    final lanLine = lanIp.isNotEmpty ? '局域网直连 IP：$lanIp（免服务端）\n' : '';
    final text = '【$appName 远程协助邀请】\n'
        '设备名称：$_localHostname\n'
        '设备代码：$id\n'
        '$lanLine'
        '临时密码：$pwd';
    Clipboard.setData(ClipboardData(text: text));
    showToast('已复制邀请信息，可直接粘贴发送给协助方');
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final borderCol =
        isDark ? const Color(0xFF1E293B) : const Color(0xFFEDF0F5);

    return ChangeNotifierProvider.value(
      value: gFFI.serverModel,
      child: Consumer<ServerModel>(
        builder: (context, serverModel, _) {
          return Container(
            color: bg,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 左列：搜索 + 最近连接 + 我的设备树（对应 ToDesk 图2 中间列）
                Container(
                  width: 285,
                  decoration: BoxDecoration(
                    border:
                        Border(right: BorderSide(color: borderCol, width: 1)),
                  ),
                  child: _buildDeviceTreePane(context, serverModel),
                ),
                // 右列：当前选中设备的详情与辅助工具面板（对应 ToDesk 图2 右侧列）
                Expanded(
                  child: Obx(() {
                    final peer = _selectedPeer.value;
                    if (peer == null) {
                      return _buildLocalDeviceDetail(context, serverModel);
                    }
                    return _buildRemotePeerDetail(context, peer);
                  }),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildDeviceTreePane(BuildContext context, ServerModel serverModel) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final muted =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF4E5969);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 搜索框 + 刷新 + 蓝色「+」按钮
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 14, 12),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 32,
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (v) => _searchQuery.value = v,
                    style: const TextStyle(fontSize: 13),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: isDark
                          ? const Color(0xFF1E293B)
                          : const Color(0xFFF3F5F9),
                      hintText: '搜索',
                      hintStyle: const TextStyle(
                          fontSize: 12.5, color: Color(0xFF94A3B8)),
                      prefixIcon: const Icon(Icons.search_rounded,
                          size: 17, color: Color(0xFF86909C)),
                      prefixIconConstraints:
                          const BoxConstraints(minWidth: 34, maxHeight: 32),
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 8),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: BorderSide.none,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: BorderSide.none,
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: const BorderSide(
                            color: Color(0xFF0A70F5), width: 1),
                      ),
                    ),
                  ).workaroundFreezeLinuxMint(),
                ),
              ),
              const SizedBox(width: 8),
              Tooltip(
                message: '刷新云端与局域网设备列表',
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () {
                    _refreshLocalLanIp();
                    _reloadLists();
                    _scanLanDevices(showTip: true);
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(5),
                    child: Icon(Icons.sync_rounded, size: 17, color: muted),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Tooltip(
                message: '添加新设备',
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: _showAddDeviceDialog,
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: const Color(0xFF0A70F5),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.add_rounded,
                        size: 18, color: Colors.white),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: Obx(() {
            final lanPeers = _lanPeers.where(_peerMatches).toList();
            final abPeers =
                gFFI.abModel.currentAbPeers.where(_peerMatches).toList();
            final recPeers = _recentPeers.where(_peerMatches).toList();
            final showLocal = _matchesSearch(_localHostname) ||
                _matchesSearch(serverModel.serverId.text) ||
                _matchesSearch(_localLanIp.value);
            final myTotal = abPeers.length + (showLocal ? 1 : 0);

            return ListView(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              children: [
                // 分组 0：局域网设备（免服务端 / 免登录自动发现）
                _groupHeader(
                  expanded: _expandLan.value,
                  title: '局域网设备 (${lanPeers.length})',
                  onTap: () => _expandLan.value = !_expandLan.value,
                  trailing: InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => _scanLanDevices(showTip: true),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.radar_rounded,
                            size: 13.5,
                            color: _scanningLan.value
                                ? const Color(0xFF94A3B8)
                                : const Color(0xFF0A70F5),
                          ),
                          const SizedBox(width: 3),
                          Text(
                            _scanningLan.value ? '扫描中' : '扫描',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: _scanningLan.value
                                  ? const Color(0xFF94A3B8)
                                  : const Color(0xFF0A70F5),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (_expandLan.value) ...[
                  if (lanPeers.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(26, 4, 12, 10),
                      child: Text(
                        _scanningLan.value
                            ? '正在搜索同一网段主机...'
                            : '暂未发现同网段其他主机（也可在主页直输 IP 远控）',
                        style: TextStyle(fontSize: 11.5, color: muted),
                      ),
                    )
                  else
                    ...lanPeers
                        .map((p) => _buildPeerListTile(context, p, isLan: true)),
                ],
                const SizedBox(height: 4),
                // 分组 1：最近连接
                _groupHeader(
                  expanded: _expandRecent.value,
                  title: '最近连接 (${recPeers.length})',
                  onTap: () => _expandRecent.value = !_expandRecent.value,
                ),
                if (_expandRecent.value) ...[
                  if (recPeers.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(26, 6, 12, 10),
                      child: Text('暂无最近连接记录',
                          style: TextStyle(fontSize: 12, color: muted)),
                    )
                  else
                    ...recPeers.map((p) => _buildPeerListTile(context, p)),
                ],
                const SizedBox(height: 4),
                // 分组 2：我的设备（含置顶「本设备」+ 云端地址簿）
                _groupHeader(
                  expanded: _expandMyDevices.value,
                  title: '我的设备 ($myTotal)',
                  onTap: () =>
                      _expandMyDevices.value = !_expandMyDevices.value,
                ),
                if (_expandMyDevices.value) ...[
                  if (showLocal) _buildLocalDeviceTile(context),
                  ...abPeers.map((p) => _buildPeerListTile(context, p)),
                  if (gFFI.userModel.userName.value.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: loginDialog,
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF1E293B)
                                : const Color(0xFFF2F6FC),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Row(
                            children: [
                              Icon(Icons.cloud_sync_outlined,
                                  size: 16, color: Color(0xFF0A70F5)),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '登录账号同步云端设备簿',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF0A70F5),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ],
            );
          }),
        ),
      ],
    );
  }

  Widget _groupHeader({
    required bool expanded,
    required String title,
    required VoidCallback onTap,
    Widget? trailing,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
        child: Row(
          children: [
            Icon(
              expanded
                  ? Icons.keyboard_arrow_down_rounded
                  : Icons.keyboard_arrow_right_rounded,
              size: 17,
              color: isDark
                  ? const Color(0xFF94A3B8)
                  : const Color(0xFF4E5969),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: isDark ? Colors.white : const Color(0xFF1D2129),
                ),
              ),
            ),
            if (trailing != null) trailing,
          ],
        ),
      ),
    );
  }

  Widget _buildLocalDeviceTile(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Obx(() {
      final selected = _selectedPeer.value == null;
      return InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => _selectedPeer.value = null,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? (isDark
                    ? const Color(0xFF1E293B)
                    : const Color(0xFFF2F5FA))
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: const BoxDecoration(
                  color: Color(0xFF22C55E),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 9),
              const Icon(Icons.desktop_windows_rounded,
                  size: 19, color: Color(0xFF0A70F5)),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  _localHostname,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white : const Color(0xFF1D2129),
                  ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF0A70F5).withOpacity(0.22)
                      : const Color(0xFFE6F0FF),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Text(
                  '本设备',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF0A70F5),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    });
  }

  Widget _buildPeerListTile(BuildContext context, Peer peer,
      {bool isLan = false}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final title = peer.alias.isNotEmpty
        ? peer.alias
        : (peer.hostname.isNotEmpty ? peer.hostname : peer.id);

    return Obx(() {
      final selected = _selectedPeer.value?.id == peer.id;
      return InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => _selectedPeer.value = peer,
        onDoubleTap: () => connect(context, peer.id),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: selected
                ? (isDark
                    ? const Color(0xFF1E293B)
                    : const Color(0xFFF2F5FA))
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: peer.online
                      ? const Color(0xFF22C55E)
                      : const Color(0xFF94A3B8),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 9),
              Icon(
                isLan ? Icons.lan_rounded : Icons.desktop_windows_rounded,
                size: 18,
                color: peer.online
                    ? const Color(0xFF0A70F5)
                    : const Color(0xFF64748B),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w400,
                        color: isDark ? Colors.white : const Color(0xFF1D2129),
                      ),
                    ),
                    if (isLan && peer.id != title)
                      Text(
                        peer.id,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF86909C),
                        ),
                      ),
                  ],
                ),
              ),
              if (isLan)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF0E7490).withOpacity(0.25)
                        : const Color(0xFFE0F2FE),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Text(
                    '内网',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF0284C7),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    });
  }

  Widget _buildLocalDeviceDetail(
      BuildContext context, ServerModel serverModel) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleCol = isDark ? Colors.white : const Color(0xFF1D2129);
    final labelCol = const Color(0xFF86909C);
    final dividerCol =
        isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F4F9);
    final RxBool refreshHover = false.obs;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(32, 16, 32, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 标题行：主机名 + 本设备蓝底标签
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  _localHostname,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: titleCol,
                  ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF0A70F5).withOpacity(0.22)
                      : const Color(0xFFE6F0FF),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Text(
                  '本设备',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF0A70F5),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // 在线徽章 + 系统标识
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                decoration: BoxDecoration(
                  color: const Color(0xFF16A34A).withOpacity(0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.circle, size: 7, color: Color(0xFF16A34A)),
                    SizedBox(width: 5),
                    Text(
                      '在线',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF16A34A),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              const Icon(Icons.window_rounded,
                  size: 15, color: Color(0xFF0A70F5)),
              const SizedBox(width: 5),
              Text('Windows',
                  style: TextStyle(fontSize: 12.5, color: titleCol)),
            ],
          ),
          const SizedBox(height: 22),
          Divider(height: 1, color: dividerCol),
          // 设备代码行
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 15),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('设备代码', style: TextStyle(fontSize: 13.5, color: labelCol)),
                Row(
                  children: [
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: serverModel.serverId,
                      builder: (_, val, __) => SelectableText(
                        val.text.isEmpty ? '正在获取...' : val.text,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0A70F5),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      borderRadius: BorderRadius.circular(4),
                      onTap: () {
                        Clipboard.setData(
                            ClipboardData(text: serverModel.serverId.text));
                        showToast('已复制设备代码');
                      },
                      child: const Padding(
                        padding: EdgeInsets.all(4),
                        child: Icon(Icons.content_copy_rounded,
                            size: 16, color: Color(0xFF0A70F5)),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Divider(height: 1, color: dividerCol),
          // 局域网直连 IP 行
          Obx(() {
            final lanIp = _localLanIp.value;
            if (lanIp.isEmpty) return const SizedBox.shrink();
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('局域网直连 IP（免服务端）',
                          style: TextStyle(fontSize: 13.5, color: labelCol)),
                      Row(
                        children: [
                          SelectableText(
                            lanIp,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0A70F5),
                            ),
                          ),
                          const SizedBox(width: 8),
                          InkWell(
                            borderRadius: BorderRadius.circular(4),
                            onTap: () {
                              Clipboard.setData(ClipboardData(text: lanIp));
                              showToast('已复制局域网直连 IP: $lanIp');
                            },
                            child: const Padding(
                              padding: EdgeInsets.all(4),
                              child: Icon(Icons.content_copy_rounded,
                                  size: 16, color: Color(0xFF0A70F5)),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: dividerCol),
              ],
            );
          }),
          // 临时密码行
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 15),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('临时密码', style: TextStyle(fontSize: 13.5, color: labelCol)),
                Row(
                  children: [
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: serverModel.serverPasswd,
                      builder: (_, val, __) => Obx(() => SelectableText(
                            _showLocalPwd.value ? val.text : '********',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 1.1,
                              color: titleCol,
                            ),
                          )),
                    ),
                    const SizedBox(width: 8),
                    Obx(() => InkWell(
                          borderRadius: BorderRadius.circular(4),
                          onTap: () =>
                              _showLocalPwd.value = !_showLocalPwd.value,
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Icon(
                              _showLocalPwd.value
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              size: 16,
                              color: labelCol,
                            ),
                          ),
                        )),
                    AnimatedRotationWidget(
                      onPressed: () => bind.mainUpdateTemporaryPassword(),
                      onHover: (v) => refreshHover.value = v,
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(Icons.refresh_rounded,
                            size: 16, color: labelCol),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Divider(height: 1, color: dividerCol),
          const SizedBox(height: 22),
          // 居中「复制邀请信息」蓝色主按钮（1:1 还原截图 2）
          Center(
            child: SizedBox(
              width: 146,
              height: 38,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0A70F5),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                onPressed: () => _copyLocalInvite(serverModel),
                child: const Text(
                  '复制邀请信息',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ),
          const SizedBox(height: 34),
          // 辅助工具 3 卡片区（1:1 还原截图 2 下半部）
          Row(
            children: [
              Text(
                '辅助工具',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: titleCol,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                decoration: BoxDecoration(
                  color: const Color(0xFFE6F0FF),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Text(
                  'Pro',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF0A70F5),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _toolSquareCard(
                  context,
                  icon: Icons.folder_rounded,
                  iconColor: const Color(0xFFF59E0B),
                  label: '文件传输设置',
                  onTap: () => DesktopTabPage.onAddSetting(
                      initialPage: SettingsTabKey.general),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _toolSquareCard(
                  context,
                  icon: Icons.sports_esports_rounded,
                  iconColor: const Color(0xFFF97316),
                  label: '高帧画质中心',
                  onTap: () => DesktopTabPage.onAddSetting(
                      initialPage: SettingsTabKey.display),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _toolSquareCard(
                  context,
                  icon: Icons.shield_rounded,
                  iconColor: const Color(0xFF0A70F5),
                  label: '安全防护配置',
                  onTap: () => DesktopTabPage.onAddSetting(
                      initialPage: SettingsTabKey.safety),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRemotePeerDetail(BuildContext context, Peer peer) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleCol = isDark ? Colors.white : const Color(0xFF1D2129);
    final labelCol = const Color(0xFF86909C);
    final dividerCol =
        isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F4F9);
    final displayTitle = peer.alias.isNotEmpty
        ? peer.alias
        : (peer.hostname.isNotEmpty ? peer.hostname : peer.id);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(32, 16, 32, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  displayTitle,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: titleCol,
                  ),
                ),
              ),
              if (gFFI.abModel.idContainByCurrent(peer.id))
                IconButton(
                  tooltip: '从我的设备移除',
                  splashRadius: 16,
                  icon: const Icon(Icons.delete_outline_rounded,
                      size: 18, color: Colors.redAccent),
                  onPressed: () async {
                    await gFFI.abModel.deletePeers([peer.id]);
                    _selectedPeer.value = null;
                    showToast('已从我的设备列表移除');
                  },
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                decoration: BoxDecoration(
                  color: (peer.online
                          ? const Color(0xFF16A34A)
                          : const Color(0xFF64748B))
                      .withOpacity(0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.circle,
                      size: 7,
                      color: peer.online
                          ? const Color(0xFF16A34A)
                          : const Color(0xFF64748B),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      peer.online ? '在线' : '就绪/待连',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: peer.online
                            ? const Color(0xFF16A34A)
                            : const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              if (peer.platform.isNotEmpty) ...[
                const SizedBox(width: 12),
                const Icon(Icons.devices_rounded,
                    size: 15, color: Color(0xFF0A70F5)),
                const SizedBox(width: 5),
                Text(peer.platform,
                    style: TextStyle(fontSize: 12.5, color: titleCol)),
              ],
            ],
          ),
          const SizedBox(height: 22),
          Divider(height: 1, color: dividerCol),
          _kvRow(
            peer.id.contains('.') || peer.id.contains(':')
                ? '局域网直连 IP'
                : '设备代码',
            peer.id,
            titleCol,
            labelCol,
            copyable: true,
          ),
          Divider(height: 1, color: dividerCol),
          if ((peer.id.contains('.') || peer.id.contains(':')) &&
              peer.note.isNotEmpty &&
              peer.note != peer.id) ...[
            _kvRow('设备代码', peer.note, titleCol, labelCol, copyable: true),
            Divider(height: 1, color: dividerCol),
          ],
          if (peer.hostname.isNotEmpty) ...[
            _kvRow('主机名称', peer.hostname, titleCol, labelCol),
            Divider(height: 1, color: dividerCol),
          ],
          if (peer.username.isNotEmpty) ...[
            _kvRow('系统用户', peer.username, titleCol, labelCol),
            Divider(height: 1, color: dividerCol),
          ],
          const SizedBox(height: 24),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            children: [
              SizedBox(
                height: 38,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0A70F5),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () => connect(context, peer.id),
                  icon: const Icon(Icons.desktop_windows_rounded, size: 16),
                  label: const Text('远程控制',
                      style:
                          TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                ),
              ),
              SizedBox(
                height: 38,
                child: OutlinedButton.icon(
                  onPressed: () =>
                      connect(context, peer.id, isFileTransfer: true),
                  icon: const Icon(Icons.folder_copy_outlined, size: 16),
                  label: const Text('互传文件', style: TextStyle(fontSize: 13)),
                ),
              ),
              SizedBox(
                height: 38,
                child: OutlinedButton.icon(
                  onPressed: () => connect(context, peer.id, isTerminal: true),
                  icon: const Icon(Icons.terminal_rounded, size: 16),
                  label: const Text('远程终端', style: TextStyle(fontSize: 13)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _kvRow(String k, String v, Color titleCol, Color labelCol,
      {bool copyable = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(k, style: TextStyle(fontSize: 13.5, color: labelCol)),
          Row(
            children: [
              SelectableText(
                v,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: copyable ? const Color(0xFF0A70F5) : titleCol,
                ),
              ),
              if (copyable) ...[
                const SizedBox(width: 8),
                InkWell(
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: v));
                    showToast('已复制设备代码');
                  },
                  child: const Icon(Icons.content_copy_rounded,
                      size: 15, color: Color(0xFF0A70F5)),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _toolSquareCard(
    BuildContext context, {
    required IconData icon,
    required Color iconColor,
    required String label,
    required VoidCallback onTap,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        height: 98,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF162033) : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isDark ? const Color(0xFF28354C) : const Color(0xFFE8ECF3),
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 32, color: iconColor),
            const SizedBox(height: 9),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                color: isDark
                    ? const Color(0xFFCBD5E1)
                    : const Color(0xFF4E5969),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
