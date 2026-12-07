import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/login.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart';

class QfgScreenWallPage extends StatefulWidget {
  const QfgScreenWallPage({Key? key}) : super(key: key);

  @override
  State<QfgScreenWallPage> createState() => _QfgScreenWallPageState();
}

class _WallItem {
  final String id;
  final String alias;

  const _WallItem({required this.id, required this.alias});

  Map<String, String> toJson() => {'id': id, 'alias': alias};

  factory _WallItem.fromJson(Map<String, dynamic> map) => _WallItem(
        id: (map['id'] ?? '').toString(),
        alias: (map['alias'] ?? '').toString(),
      );
}

class _QfgScreenWallPageState extends State<QfgScreenWallPage> {
  static const _kWallStorageKey = 'qfg_screen_wall_items';
  final RxList<_WallItem> _wallItems = <_WallItem>[].obs;
  final RxString _sortMode = '按首字母正序'.obs;

  @override
  void initState() {
    super.initState();
    _loadWall();
  }

  void _loadWall() {
    try {
      final raw = bind.getLocalFlutterOption(k: _kWallStorageKey);
      if (raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          _wallItems.assignAll(decoded
              .whereType<Map>()
              .map((e) => _WallItem.fromJson(Map<String, dynamic>.from(e))));
        }
      }
    } catch (_) {}
  }

  void _saveWall() {
    final raw = jsonEncode(_wallItems.map((e) => e.toJson()).toList());
    bind.setLocalFlutterOption(k: _kWallStorageKey, v: raw);
  }

  List<_WallItem> get _sortedItems {
    final copy = _wallItems.toList();
    copy.sort((a, b) {
      final ka = (a.alias.isEmpty ? a.id : a.alias).toLowerCase();
      final kb = (b.alias.isEmpty ? b.id : b.alias).toLowerCase();
      return _sortMode.value == '按首字母倒序' ? kb.compareTo(ka) : ka.compareTo(kb);
    });
    return copy;
  }

  Future<void> _showAddWallDeviceDialog() async {
    if (gFFI.userModel.userName.value.isEmpty) {
      showToast('请先登录账号后再使用屏幕墙功能');
      loginDialog();
      return;
    }

    List<Peer> candidates = [...gFFI.abModel.currentAbPeers];
    try {
      bind.mainLoadRecentPeers();
      final loadStr = await bind.mainLoadRecentPeersForAb(filter: '[]');
      final List<Peer> rec = [];
      if (loadStr.isNotEmpty) {
        final decoded = jsonDecode(loadStr);
        if (decoded is List) {
          rec.addAll(
              decoded.whereType<Map<String, dynamic>>().map(Peer.fromJson));
        }
      } else {
        rec.addAll(gFFI.recentPeersModel.peers);
      }
      for (final p in rec) {
        if (!candidates.any((e) => e.id == p.id)) {
          candidates.add(p);
        }
      }
    } catch (_) {}

    final idCtrl = TextEditingController();
    final aliasCtrl = TextEditingController();
    final selectedIds = <String>{..._wallItems.map((e) => e.id)};

    gFFI.dialogManager.show((setState, close, ctx) {
      void saveSelection() {
        final manualId = idCtrl.text.replaceAll(' ', '').trim();
        if (manualId.isNotEmpty) {
          selectedIds.add(manualId);
        }
        final next = <_WallItem>[];
        for (final id in selectedIds) {
          final existing = _wallItems.firstWhereOrNull((e) => e.id == id);
          final fromPeer = candidates.firstWhereOrNull((e) => e.id == id);
          String alias = existing?.alias ??
              (fromPeer != null
                  ? (fromPeer.alias.isNotEmpty
                      ? fromPeer.alias
                      : fromPeer.hostname)
                  : '');
          if (id == manualId && aliasCtrl.text.trim().isNotEmpty) {
            alias = aliasCtrl.text.trim();
          }
          next.add(_WallItem(id: id, alias: alias));
        }
        _wallItems.assignAll(next);
        _saveWall();
        close();
      }

      return CustomAlertDialog(
        title: const Text('添加 / 管理屏幕墙设备',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        contentBoxConstraints:
            const BoxConstraints(minWidth: 420, maxWidth: 460),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('手动输入设备代码添加：',
                style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  flex: 6,
                  child: TextField(
                    controller: idCtrl,
                    decoration: const InputDecoration(
                      hintText: '远程设备代码',
                      isDense: true,
                    ),
                  ).workaroundFreezeLinuxMint(),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 5,
                  child: TextField(
                    controller: aliasCtrl,
                    decoration: const InputDecoration(
                      hintText: '设备名称（选填）',
                      isDense: true,
                    ),
                  ).workaroundFreezeLinuxMint(),
                ),
              ],
            ),
            if (candidates.isNotEmpty) ...[
              const SizedBox(height: 16),
              const Text('或从已有设备列表中勾选：',
                  style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 200),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: candidates.length,
                  itemBuilder: (_, idx) {
                    final p = candidates[idx];
                    final checked = selectedIds.contains(p.id);
                    final label = p.alias.isNotEmpty
                        ? '${p.alias} (${p.id})'
                        : (p.hostname.isNotEmpty
                            ? '${p.hostname} (${p.id})'
                            : p.id);
                    return CheckboxListTile(
                      dense: true,
                      activeColor: const Color(0xFF0A70F5),
                      value: checked,
                      title: Text(label, style: const TextStyle(fontSize: 13)),
                      onChanged: (v) {
                        setState(() {
                          if (v == true) {
                            selectedIds.add(p.id);
                          } else {
                            selectedIds.remove(p.id);
                          }
                        });
                      },
                    );
                  },
                ),
              ),
            ],
          ],
        ),
        actions: [
          dialogButton('取消', onPressed: close, isOutline: true),
          dialogButton('确认保存', onPressed: saveSelection),
        ],
        onCancel: close,
        onSubmit: saveSelection,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final titleCol = isDark ? Colors.white : const Color(0xFF1D2129);

    return Container(
      color: bg,
      padding: const EdgeInsets.fromLTRB(36, 12, 36, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 顶部栏：xxx的屏幕墙 + 排序下拉 + 管理屏幕墙蓝按钮（1:1 还原截图 3）
          Row(
            children: [
              Obx(() {
                final u = gFFI.userModel.displayNameOrUserName;
                return Text(
                  u.isEmpty ? '我的屏幕墙' : '$u 的屏幕墙',
                  style: TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w700,
                    color: titleCol,
                  ),
                );
              }),
              const Spacer(),
              const Text('排序方式',
                  style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
              const SizedBox(width: 8),
              Obx(() => Container(
                    height: 32,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: isDark
                            ? const Color(0xFF334155)
                            : const Color(0xFFDCE1EB),
                      ),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _sortMode.value,
                        style: TextStyle(fontSize: 12.5, color: titleCol),
                        items: const [
                          DropdownMenuItem(
                              value: '按首字母正序', child: Text('按首字母正序')),
                          DropdownMenuItem(
                              value: '按首字母倒序', child: Text('按首字母倒序')),
                        ],
                        onChanged: (v) {
                          if (v != null) _sortMode.value = v;
                        },
                      ),
                    ),
                  )),
              const SizedBox(width: 12),
              SizedBox(
                height: 32,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0A70F5),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6)),
                  ),
                  onPressed: _showAddWallDeviceDialog,
                  child: const Text('管理屏幕墙',
                      style:
                          TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: Obx(() {
              if (_wallItems.isEmpty) {
                return _buildEmptyWallState(context);
              }
              return _buildWallGrid(context, _sortedItems);
            }),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyWallState(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleCol = isDark ? Colors.white : const Color(0xFF1D2129);

    return Column(
      children: [
        const Spacer(),
        // 显示器微缩插画
        Container(
          width: 96,
          height: 66,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: isDark
                  ? [const Color(0xFF1E293B), const Color(0xFF334155)]
                  : [const Color(0xFFEAF1FB), const Color(0xFFF6F9FE)],
            ),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isDark
                  ? const Color(0xFF475569)
                  : const Color(0xFFD6E2F5),
              width: 2,
            ),
          ),
          child: const Icon(Icons.grid_view_rounded,
              size: 28, color: Color(0xFF93B8F5)),
        ),
        Container(
          width: 24,
          height: 8,
          color: isDark ? const Color(0xFF334155) : const Color(0xFFD6E2F5),
        ),
        Container(
          width: 48,
          height: 4,
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFD6E2F5),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(height: 18),
        Text(
          '未添加设备',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: titleCol,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          '点击“添加设备”按钮，添加需要集中巡检或快速调度的屏幕墙设备',
          style: TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
        ),
        const SizedBox(height: 18),
        SizedBox(
          width: 132,
          height: 36,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0A70F5),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: _showAddWallDeviceDialog,
            icon: const Icon(Icons.add_rounded, size: 17),
            label: const Text('添加设备',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
          ),
        ),
        const Spacer(),
        // 底部四大应用场景展示卡片（还原截图 3 底部 4 张场景卡）
        Row(
          children: [
            _scenarioCard(Icons.video_settings_rounded, '工作室矩阵与多机中控',
                const [Color(0xFF0F295C), Color(0xFF1D4ED8)]),
            const SizedBox(width: 12),
            _scenarioCard(Icons.dns_rounded, '机房服务器与终端巡检',
                const [Color(0xFF134E4A), Color(0xFF0D9488)]),
            const SizedBox(width: 12),
            _scenarioCard(Icons.school_rounded, '远程教学与办公集中查看',
                const [Color(0xFF312E81), Color(0xFF4F46E5)]),
            const SizedBox(width: 12),
            _scenarioCard(Icons.support_agent_rounded, '跨区域技术支持与值守',
                const [Color(0xFF1E293B), Color(0xFF0A70F5)]),
          ],
        ),
      ],
    );
  }

  Widget _scenarioCard(IconData icon, String title, List<Color> gradient) {
    return Expanded(
      child: Container(
        height: 92,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: gradient,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Icon(icon, color: Colors.white.withOpacity(0.85), size: 22),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWallGrid(BuildContext context, List<_WallItem> items) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return GridView.builder(
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 260,
        mainAxisSpacing: 14,
        crossAxisSpacing: 14,
        childAspectRatio: 1.32,
      ),
      itemCount: items.length,
      itemBuilder: (_, idx) {
        final item = items[idx];
        final title = item.alias.isEmpty ? item.id : item.alias;
        return Container(
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF162033) : const Color(0xFFF6F8FB),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isDark
                  ? const Color(0xFF28354C)
                  : const Color(0xFFE5E9F2),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: InkWell(
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(12)),
                  onTap: () => connect(context, item.id),
                  child: Container(
                    decoration: const BoxDecoration(
                      borderRadius:
                          BorderRadius.vertical(top: Radius.circular(11)),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFF0F172A), Color(0xFF1E3A8A)],
                      ),
                    ),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.desktop_windows_rounded,
                              color: Color(0xFF60A5FA), size: 30),
                          const SizedBox(height: 6),
                          Text(
                            item.id,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ),
                    Tooltip(
                      message: '仅观看监控',
                      child: InkWell(
                        onTap: () async {
                          await bind.mainSetUserDefaultOption(
                              key: kOptionToggleViewOnly, value: 'Y');
                          if (context.mounted) connect(context, item.id);
                        },
                        child: const Padding(
                          padding: EdgeInsets.all(4),
                          child: Icon(Icons.visibility_outlined,
                              size: 16, color: Color(0xFF0A70F5)),
                        ),
                      ),
                    ),
                    Tooltip(
                      message: '远程控制',
                      child: InkWell(
                        onTap: () => connect(context, item.id),
                        child: const Padding(
                          padding: EdgeInsets.all(4),
                          child: Icon(Icons.open_in_new_rounded,
                              size: 16, color: Color(0xFF0A70F5)),
                        ),
                      ),
                    ),
                    Tooltip(
                      message: '移出屏幕墙',
                      child: InkWell(
                        onTap: () {
                          _wallItems.removeWhere((e) => e.id == item.id);
                          _saveWall();
                        },
                        child: const Padding(
                          padding: EdgeInsets.all(4),
                          child: Icon(Icons.close_rounded,
                              size: 16, color: Color(0xFF94A3B8)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
