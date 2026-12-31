import 'dart:async';
import 'dart:io';

import 'package:aegis_domain/aegis_domain.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../core/app_updater.dart';
import '../theme/admin_palette.dart';
import 'admin_widgets.dart';

Future<void> showAppUpdateDialog(
  BuildContext context, {
  required AppReleaseInfo release,
  required AppVersionInfo current,
  AppUpdater? updater,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: !release.mandatory,
    builder: (context) => _UpdateDialog(
      release: release,
      current: current,
      updater: updater ?? AppUpdater(),
    ),
  );
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({
    required this.release,
    required this.current,
    required this.updater,
  });

  final AppReleaseInfo release;
  final AppVersionInfo current;
  final AppUpdater updater;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

enum _UpdatePhase { ready, downloading, needsPermission, downloadedReady, error }

class _UpdateDialogState extends State<_UpdateDialog> {
  _UpdatePhase _phase = _UpdatePhase.ready;
  UpdateDownloadProgress? _progress;
  String? _downloadedPath;
  String? _error;
  StreamSubscription<UpdateDownloadProgress>? _sub;
  HttpClient? _activeClient;

  @override
  void dispose() {
    _sub?.cancel();
    _activeClient?.close(force: true);
    super.dispose();
  }

  bool get _supportsInAppDownload {
    if (Platform.isAndroid) return widget.release.isDirectApk;
    if (Platform.isIOS) return widget.release.isDirectIpa && !widget.release.isIosPlist;
    return false;
  }

  Future<void> _startAction() async {
    if (Platform.isIOS && widget.release.isIosPlist) {
      await _openUrl(widget.release.iosInstallUri);
      return;
    }

    if (!_supportsInAppDownload) {
      await _openUrl(widget.release.downloadUrl);
      return;
    }

    setState(() {
      _phase = _UpdatePhase.downloading;
      _progress = UpdateDownloadProgress(
        receivedBytes: 0,
        totalBytes: widget.release.fileSizeBytes,
      );
      _error = null;
    });

    _sub?.cancel();
    _sub = widget.updater
        .downloadUpdate(
          widget.release,
          onClientCreated: (client) => _activeClient = client,
        )
        .listen(
      (prog) async {
        if (!mounted) return;
        if (prog.isDone && prog.filePath != null) {
          _downloadedPath = prog.filePath;
          setState(() {
            _progress = prog;
            _phase = _UpdatePhase.downloadedReady;
          });
          await _handleDownloadedFile(prog.filePath!);
        } else {
          setState(() => _progress = prog);
        }
      },
      onError: (Object e) {
        if (!mounted) return;
        setState(() {
          _phase = _UpdatePhase.error;
          _error = 'Download failed: $e';
        });
      },
    );
  }

  Future<void> _handleDownloadedFile(String path) async {
    if (Platform.isAndroid) {
      final allowed = await widget.updater.canRequestPackageInstalls();
      if (!allowed) {
        if (mounted) setState(() => _phase = _UpdatePhase.needsPermission);
        return;
      }
      try {
        await widget.updater.installApk(path);
      } catch (e) {
        if (mounted) {
          setState(() {
            _phase = _UpdatePhase.error;
            _error = 'Could not launch installer: $e';
          });
        }
      }
      return;
    }

    if (Platform.isIOS) {
      try {
        final box = mounted ? context.findRenderObject() as RenderBox? : null;
        final origin = box != null && box.hasSize
            ? (box.localToGlobal(Offset.zero) & box.size)
            : const Rect.fromLTWH(0, 0, 1, 1);
        await Share.shareXFiles(
          [XFile(path)],
          sharePositionOrigin: origin,
        );
      } catch (e) {
        if (mounted) {
          setState(() {
            _phase = _UpdatePhase.error;
            _error = 'Could not open share sheet for .ipa: $e';
          });
        }
      }
    }
  }

  Future<void> _openUrl(String url) async {
    final ok = await widget.updater.openExternalUrl(url);
    if (!ok && mounted) {
      setState(() {
        _phase = _UpdatePhase.error;
        _error = 'Could not open update URL.';
      });
    } else if (ok && mounted && !widget.release.mandatory) {
      Navigator.of(context).pop();
    }
  }

  void _cancelDownload() {
    _sub?.cancel();
    _sub = null;
    _activeClient?.close(force: true);
    _activeClient = null;
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final release = widget.release;
    final current = widget.current;
    final prog = _progress;
    final fraction = prog?.fraction;
    final pct = fraction != null ? (fraction * 100).round() : null;

    return PopScope(
      canPop: !release.mandatory && _phase != _UpdatePhase.downloading,
      child: AlertDialog(
        titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
        contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AdminPalette.neonRed.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: AdminPalette.neonRed.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Text(
                    'OTA UPDATE',
                    style: AdminMono.code(
                      context,
                      color: AdminPalette.neonRed,
                      size: 10.5,
                      weight: FontWeight.w700,
                      letterSpacing: 1.0,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (release.mandatory)
                  const AdminStatusChip(
                    label: 'REQUIRED',
                    tone: AdminTone.danger,
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Text('Update Available · v${release.versionName}'),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'v${current.versionName} (${current.buildNumber})  →  v${release.versionName} (${release.buildNumber})',
                style: AdminMono.code(
                  context,
                  color: AdminPalette.cyan,
                  size: 12,
                  weight: FontWeight.w700,
                ),
              ),
              if (release.fileSizeBytes != null) ...[
                const SizedBox(height: 4),
                Text(
                  'Package size: ${formatBytes(release.fileSizeBytes!)} · Source: ${release.source.toUpperCase()}',
                  style: AdminMono.code(
                    context,
                    color: AdminPalette.textMuted,
                    size: 11,
                  ),
                ),
              ],
              if (release.releaseNotes.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  constraints: const BoxConstraints(maxHeight: 150),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AdminPalette.bgPrimary.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(AdminPalette.radiusMd),
                    border: Border.all(color: AdminPalette.glassBorder),
                  ),
                  child: SingleChildScrollView(
                    child: Text(
                      release.releaseNotes,
                      style: const TextStyle(
                        color: AdminPalette.textSecondary,
                        fontSize: 12.5,
                        height: 1.45,
                      ),
                    ),
                  ),
                ),
              ],
              if (Platform.isIOS && !release.isIosPlist) ...[
                const SizedBox(height: 12),
                const AdminBannerNote(
                  message:
                      'iPhone security prevents direct in-app .ipa installation. '
                      'Tap below to download the .ipa (to Files / AltStore / SideStore) '
                      'or open the release page in Safari.',
                  tone: AdminTone.info,
                  icon: Icons.phone_iphone_outlined,
                ),
              ],
              if (_phase == _UpdatePhase.downloading) ...[
                const SizedBox(height: 16),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: fraction,
                    minHeight: 8,
                    color: AdminPalette.cyan,
                    backgroundColor: AdminPalette.bgElevated,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      prog?.totalBytes != null
                          ? '${formatBytes(prog!.receivedBytes)} / ${formatBytes(prog.totalBytes!)}'
                          : formatBytes(prog?.receivedBytes ?? 0),
                      style: AdminMono.code(
                        context,
                        color: AdminPalette.textMuted,
                        size: 11.5,
                      ),
                    ),
                    Text(
                      pct != null ? '$pct%' : 'DOWNLOADING…',
                      style: AdminMono.code(
                        context,
                        color: AdminPalette.cyan,
                        size: 12,
                        weight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ],
              if (_phase == _UpdatePhase.needsPermission) ...[
                const SizedBox(height: 14),
                const AdminBannerNote(
                  message:
                      'Enable "Install unknown apps" for Aegis Admin in Android Settings, '
                      'then tap Install Now.',
                  tone: AdminTone.warning,
                  icon: Icons.security_update_warning_outlined,
                ),
              ],
              if (_phase == _UpdatePhase.downloadedReady) ...[
                const SizedBox(height: 14),
                AdminBannerNote(
                  message: Platform.isIOS
                      ? 'Package downloaded. Choose AltStore / SideStore / Save to Files in the share sheet.'
                      : 'Package ready. Tap Install Now if the Android installer did not appear.',
                  tone: AdminTone.success,
                  icon: Icons.check_circle_outline,
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 14),
                AdminBannerNote(
                  message: _error!,
                  tone: AdminTone.danger,
                  icon: Icons.error_outline,
                ),
              ],
            ],
          ),
        ),
        actions: _buildActions(context),
      ),
    );
  }

  List<Widget> _buildActions(BuildContext context) {
    final mandatory = widget.release.mandatory;

    if (_phase == _UpdatePhase.downloading) {
      return [
        if (!mandatory)
          TextButton(
            onPressed: _cancelDownload,
            child: const Text('Cancel'),
          ),
      ];
    }

    if (_phase == _UpdatePhase.needsPermission) {
      return [
        if (!mandatory)
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Later'),
          ),
        OutlinedButton(
          onPressed: () => widget.updater.openInstallPermissionSettings(),
          child: const Text('Open Settings'),
        ),
        FilledButton(
          onPressed: _downloadedPath == null
              ? null
              : () => _handleDownloadedFile(_downloadedPath!),
          child: const Text('Install Now'),
        ),
      ];
    }

    if (_phase == _UpdatePhase.downloadedReady && _downloadedPath != null) {
      return [
        if (!mandatory)
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        FilledButton(
          onPressed: () => _handleDownloadedFile(_downloadedPath!),
          child: Text(Platform.isIOS ? 'Share / Save .ipa' : 'Install Now'),
        ),
      ];
    }

    return [
      if (!mandatory)
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Later'),
        ),
      FilledButton.icon(
        onPressed: _startAction,
        icon: Icon(
          _supportsInAppDownload ? Icons.download_rounded : Icons.open_in_new,
          size: 18,
        ),
        label: Text(
          _phase == _UpdatePhase.error
              ? 'Retry'
              : _supportsInAppDownload
                  ? (Platform.isIOS ? 'Download .ipa' : 'Download & Install')
                  : (Platform.isIOS && widget.release.isIosPlist
                      ? 'Install OTA'
                      : 'Open Update'),
        ),
      ),
    ];
  }
}
