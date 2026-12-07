import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/multi_window_manager.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:window_manager/window_manager.dart';

class _QfgReleaseInfo {
  final String version;
  final String tagName;
  final String notes;
  final String downloadUrl;
  final String htmlUrl;
  final int assetSize;

  const _QfgReleaseInfo({
    required this.version,
    required this.tagName,
    required this.notes,
    required this.downloadUrl,
    required this.htmlUrl,
    required this.assetSize,
  });
}

class QfgUpdater {
  static const String _latestReleaseApi =
      'https://api.github.com/repos/HunterWangwei/QFGDesk/releases/latest';
  static const String _releasesWebUrl =
      'https://github.com/HunterWangwei/QFGDesk/releases/latest';

  static final RxBool isChecking = false.obs;
  static bool _startupChecked = false;
  static bool _dialogShowing = false;

  static void autoCheckOnStartup() {
    if (_startupChecked || isWeb || !isWindows) return;
    _startupChecked = true;
    Future.delayed(const Duration(milliseconds: 2200), () {
      checkForUpdate(silentIfLatest: true);
    });
  }

  static List<int> _parseSemver(String raw) {
    final cleaned = raw
        .trim()
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split(RegExp(r'[-+]'))
        .first;
    final parts = cleaned.split('.');
    return parts.map((p) => int.tryParse(p.trim()) ?? 0).toList();
  }

  static bool isNewerVersion(String candidate, String current) {
    final a = _parseSemver(candidate);
    final b = _parseSemver(current);
    final len = a.length > b.length ? a.length : b.length;
    for (int i = 0; i < len; i++) {
      final av = i < a.length ? a[i] : 0;
      final bv = i < b.length ? b[i] : 0;
      if (av > bv) return true;
      if (av < bv) return false;
    }
    return false;
  }

  static Future<_QfgReleaseInfo?> _fetchLatestRelease() async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(Uri.parse(_latestReleaseApi));
      req.headers.set(HttpHeaders.userAgentHeader, 'QFGDesk-Updater');
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      final resp = await req.close().timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) {
        return null;
      }
      final bodyStr = await resp.transform(utf8.decoder).join();
      final decoded = jsonDecode(bodyStr);
      if (decoded is! Map<String, dynamic>) return null;

      final tagName = (decoded['tag_name'] ?? '').toString().trim();
      if (tagName.isEmpty) return null;
      final cleanVer = tagName.replaceFirst(RegExp(r'^[vV]'), '').trim();
      final htmlUrl =
          (decoded['html_url'] ?? _releasesWebUrl).toString().trim();
      final rawNotes = (decoded['body'] ?? '').toString().trim();
      final notes =
          rawNotes.isEmpty ? '优化远程桌面稳定性、画质帧率与交互体验。' : rawNotes;

      String downloadUrl = '';
      int assetSize = 0;
      final assets = decoded['assets'];
      if (assets is List) {
        for (final item in assets) {
          if (item is Map) {
            final name = (item['name'] ?? '').toString().toLowerCase();
            final url = (item['browser_download_url'] ?? '').toString().trim();
            if (name.endsWith('.exe') && url.isNotEmpty) {
              downloadUrl = url;
              assetSize = (item['size'] is int) ? (item['size'] as int) : 0;
              break;
            }
          }
        }
      }
      return _QfgReleaseInfo(
        version: cleanVer,
        tagName: tagName,
        notes: notes,
        downloadUrl: downloadUrl,
        htmlUrl: htmlUrl,
        assetSize: assetSize,
      );
    } finally {
      client.close(force: true);
    }
  }

  static Future<void> checkForUpdate({required bool silentIfLatest}) async {
    if (isChecking.value || _dialogShowing) return;
    isChecking.value = true;
    try {
      final currentVer = (await bind.mainGetVersion()).trim();
      final latest = await _fetchLatestRelease();
      if (latest == null) {
        if (!silentIfLatest) {
          showToast('检查更新失败，请检查网络连接后重试');
        }
        return;
      }
      if (isNewerVersion(latest.version, currentVer)) {
        _showUpdateDialog(currentVer: currentVer, release: latest);
      } else if (!silentIfLatest) {
        showToast('当前已是最新版本 (v$currentVer)');
      }
    } catch (_) {
      if (!silentIfLatest) {
        showToast('检查更新失败，请检查网络连接后重试');
      }
    } finally {
      isChecking.value = false;
    }
  }

  static String _formatMb(int bytes) {
    return (bytes / (1024 * 1024)).toStringAsFixed(1);
  }

  static void _showUpdateDialog({
    required String currentVer,
    required _QfgReleaseInfo release,
  }) {
    if (_dialogShowing) return;
    _dialogShowing = true;
    final appName = bind.mainGetAppNameSync();

    bool downloading = false;
    bool cancelled = false;
    double progress = 0.0;
    String statusText = '';
    String errorText = '';
    HttpClient? dlClient;

    gFFI.dialogManager.show((setState, close, ctx) {
      final isDark = Theme.of(ctx).brightness == Brightness.dark;

      void closeDialog() {
        cancelled = true;
        dlClient?.close(force: true);
        _dialogShowing = false;
        close();
      }

      Future<void> startDownloadAndInstall() async {
        if (downloading) return;
        if (release.downloadUrl.isEmpty) {
          launchUrlString(release.htmlUrl);
          closeDialog();
          return;
        }
        setState(() {
          downloading = true;
          cancelled = false;
          errorText = '';
          progress = 0.0;
          statusText = '正在连接更新服务器...';
        });

        final saveFile = File(
            '${Directory.systemTemp.path}${Platform.pathSeparator}QFGDesk-Setup-v${release.version}.exe');
        IOSink? sink;
        dlClient = HttpClient()
          ..connectionTimeout = const Duration(seconds: 15);
        try {
          final req = await dlClient!.getUrl(Uri.parse(release.downloadUrl));
          req.headers.set(HttpHeaders.userAgentHeader, 'QFGDesk-Updater');
          final resp = await req.close();
          if (resp.statusCode != 200) {
            throw HttpException('HTTP ${resp.statusCode}');
          }
          final total = resp.contentLength > 0
              ? resp.contentLength
              : release.assetSize;
          int received = 0;
          sink = saveFile.openWrite();
          int lastUiTick = 0;

          await for (final chunk in resp) {
            if (cancelled) {
              await sink.close();
              return;
            }
            sink.add(chunk);
            received += chunk.length;
            final now = DateTime.now().millisecondsSinceEpoch;
            if (now - lastUiTick >= 80 || (total > 0 && received >= total)) {
              lastUiTick = now;
              setState(() {
                if (total > 0) {
                  progress = (received / total).clamp(0.0, 1.0);
                  final pct = (progress * 100).toStringAsFixed(0);
                  statusText =
                      '正在下载安装包... $pct% (${_formatMb(received)} MB / ${_formatMb(total)} MB)';
                } else {
                  statusText = '正在下载安装包... 已下载 ${_formatMb(received)} MB';
                }
              });
            }
          }
          await sink.flush();
          await sink.close();
          sink = null;

          if (cancelled) return;
          if (!await saveFile.exists() || await saveFile.length() < 1024 * 512) {
            throw const FileSystemException('安装包校验不完整');
          }

          setState(() {
            progress = 1.0;
            statusText = '下载完成，正在启动新版安装向导...';
          });
          await Future.delayed(const Duration(milliseconds: 250));
          await Process.start(
            saveFile.path,
            const [],
            mode: ProcessStartMode.detached,
          );
          _dialogShowing = false;
          close();
          await rustDeskWinManager.closeAllSubWindows();
          await windowManager.setPreventClose(false);
          exit(0);
        } catch (e) {
          try {
            await sink?.close();
          } catch (_) {}
          if (!cancelled) {
            setState(() {
              downloading = false;
              errorText = '直连下载中断，可点击重试或通过浏览器下载安装包。';
            });
          }
        } finally {
          dlClient?.close(force: true);
          dlClient = null;
        }
      }

      return CustomAlertDialog(
        title: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                const Icon(Icons.system_update_alt_rounded,
                    color: Color(0xFF0A70F5), size: 20),
                const SizedBox(width: 8),
                Text(
                  '发现 $appName 新版本 v${release.version}',
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            IconButton(
              splashRadius: 16,
              icon: const Icon(Icons.close_rounded, size: 20),
              onPressed: closeDialog,
            ),
          ],
        ),
        contentBoxConstraints:
            const BoxConstraints(minWidth: 440, maxWidth: 480),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF1E293B)
                    : const Color(0xFFF2F6FC),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Text(
                    '当前版本：v$currentVer',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: isDark
                          ? const Color(0xFF94A3B8)
                          : const Color(0xFF64748B),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10),
                    child: Icon(Icons.arrow_forward_rounded,
                        size: 14, color: Color(0xFF0A70F5)),
                  ),
                  Text(
                    '最新版本：v${release.version}',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0A70F5),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              '更新说明：',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Container(
              constraints: const BoxConstraints(maxHeight: 150),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF0F172A)
                    : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: isDark
                      ? const Color(0xFF334155)
                      : const Color(0xFFE2E8F0),
                ),
              ),
              child: SingleChildScrollView(
                child: Text(
                  release.notes,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.45,
                    color: isDark
                        ? const Color(0xFFCBD5E1)
                        : const Color(0xFF475569),
                  ),
                ),
              ),
            ),
            if (downloading) ...[
              const SizedBox(height: 14),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: progress > 0 ? progress : null,
                  minHeight: 6,
                  color: const Color(0xFF0A70F5),
                  backgroundColor: isDark
                      ? const Color(0xFF1E293B)
                      : const Color(0xFFE2E8F0),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                statusText,
                style: const TextStyle(
                    fontSize: 12, color: Color(0xFF0A70F5)),
              ),
            ],
            if (errorText.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                errorText,
                style: const TextStyle(fontSize: 12, color: Color(0xFFDC2626)),
              ),
            ],
          ],
        ),
        actions: [
          dialogButton(
            downloading ? '取消下载' : '暂不更新',
            onPressed: closeDialog,
            isOutline: true,
          ),
          if (errorText.isNotEmpty)
            dialogButton(
              '浏览器下载',
              onPressed: () {
                launchUrlString(release.downloadUrl.isNotEmpty
                    ? release.downloadUrl
                    : release.htmlUrl);
                closeDialog();
              },
              isOutline: true,
            ),
          if (!downloading)
            dialogButton(
              errorText.isNotEmpty ? '重试下载' : '立即更新',
              onPressed: startDownloadAndInstall,
            ),
        ],
        onCancel: closeDialog,
        onSubmit: downloading ? null : startDownloadAndInstall,
      );
    }).whenComplete(() {
      _dialogShowing = false;
    });
  }
}
