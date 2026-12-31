import 'dart:io';
import 'dart:typed_data';

import 'package:aegis_domain/aegis_domain.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../providers.dart';
import '../../theme/admin_palette.dart';
import '../../theme/glass.dart';
import '../../widgets/admin_widgets.dart';

class FilesScreen extends ConsumerStatefulWidget {
  const FilesScreen({super.key});

  @override
  ConsumerState<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends ConsumerState<FilesScreen> {
  bool _uploading = false;

  Future<void> _refresh() async {
    await ref.refresh(filesProvider.future).catchError((_) => const <SharedFile>[]);
  }

  Future<void> _upload() async {
    if (_uploading) return;
    final api = ref.read(adminApiProvider);
    if (api == null) return;

    final devices = await api.listDevices();
    if (!mounted) return;
    if (devices.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enroll a device before sharing files.')),
      );
      return;
    }

    final device = await showDialog<Device>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Select Target Device'),
        children: [
          for (final d in devices)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, d),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(d.publicLabel),
              ),
            ),
        ],
      ),
    );
    if (device == null) return;

    final picked = await FilePicker.platform.pickFiles(withData: true);
    final pickedFile = picked?.files.single;
    if (pickedFile == null) return;

    Uint8List? bytes = pickedFile.bytes;
    if (bytes == null && pickedFile.path != null) {
      bytes = await File(pickedFile.path!).readAsBytes();
    }
    if (bytes == null) return;

    setState(() => _uploading = true);
    try {
      await api.uploadFile(deviceId: device.id, fileName: pickedFile.name, bytes: bytes);
      ref.invalidate(filesProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Uploaded "${pickedFile.name}"')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('File upload failed.')),
        );
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final files = ref.watch(filesProvider);

    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _uploading ? null : _upload,
        icon: _uploading
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: AdminPalette.textPrimary),
              )
            : const Icon(Icons.upload_file, size: 20),
        label: Text(_uploading ? 'Uploading…' : 'Upload File'),
      ),
      body: files.when(
        loading: () => const AdminLoadingBlock(label: 'Loading shared vault…'),
        error: (_, __) => AdminStatePlaceholder(
          icon: Icons.error_outline,
          title: 'Could not load shared files',
          message: 'Verify your network connection and try again.',
          isError: true,
          action: OutlinedButton.icon(
            onPressed: () => ref.invalidate(filesProvider),
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('Retry'),
          ),
        ),
        data: (list) {
          if (list.isEmpty) {
            return const AdminStatePlaceholder(
              icon: Icons.folder_shared_outlined,
              title: 'No shared files',
              message: 'Upload a file to register and share it with an enrolled device.',
            );
          }

          final totalBytes = list.fold<int>(
            0,
            (sum, f) => sum + (f.sizeBytes as num).toInt(),
          );

          return RefreshIndicator(
            onRefresh: _refresh,
            color: AdminPalette.neonRed,
            backgroundColor: AdminPalette.bgSecondary,
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 92),
              itemCount: list.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Row(
                      children: [
                        Expanded(
                          child: AdminMetricTile(
                            label: 'Stored Objects',
                            value: '${list.length}',
                            icon: Icons.insert_drive_file_outlined,
                            accent: AdminPalette.cyan,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: AdminMetricTile(
                            label: 'Total Volume',
                            value: formatBytes(totalBytes),
                            icon: Icons.storage_outlined,
                            accent: AdminPalette.neonRed,
                          ),
                        ),
                      ],
                    ),
                  );
                }
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _FileTile(file: list[index - 1]),
                );
              },
            ),
          );
        },
      ),
    );
  }
}

class _FileTile extends ConsumerWidget {
  const _FileTile({required this.file});

  final SharedFile file;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = DateTime.now();
    return GlassPanel(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      radius: AdminPalette.radiusMd,
      hoverable: true,
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: AdminPalette.cyan.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AdminPalette.cyan.withValues(alpha: 0.35)),
            ),
            child: const Icon(
              Icons.insert_drive_file_outlined,
              color: AdminPalette.cyan,
              size: 18,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  file.displayName ?? file.storagePath,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AdminPalette.textPrimary,
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '${formatBytes(file.sizeBytes)} · ${formatRelativeTime(file.createdAt, now)}',
                  style: AdminMono.code(
                    context,
                    color: AdminPalette.textMuted,
                    size: 11,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Download',
            onPressed: () => _download(context, ref, file),
            icon: const Icon(Icons.download_outlined, size: 20, color: AdminPalette.cyan),
          ),
          IconButton(
            tooltip: 'Delete',
            onPressed: () => _delete(context, ref, file),
            icon: const Icon(Icons.delete_outline, size: 20, color: AdminPalette.neonRed),
          ),
        ],
      ),
    );
  }

  Future<void> _download(BuildContext context, WidgetRef ref, SharedFile file) async {
    final api = ref.read(adminApiProvider);
    if (api == null) return;
    try {
      final bytes = await api.downloadFile(file);
      final fileName = file.displayName ?? 'file.bin';
      if (Platform.isIOS) {
        final dir = await Directory.systemTemp.createTemp('aegis_dl_');
        final safe = fileName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
        final out = File('${dir.path}/$safe');
        await out.writeAsBytes(bytes, flush: true);
        final box = context.mounted ? context.findRenderObject() as RenderBox? : null;
        final origin = box != null && box.hasSize
            ? (box.localToGlobal(Offset.zero) & box.size)
            : const Rect.fromLTWH(0, 0, 1, 1);
        await Share.shareXFiles([XFile(out.path)], sharePositionOrigin: origin);
        return;
      }
      final target = await FilePicker.platform.saveFile(
        fileName: fileName,
        bytes: bytes,
      );
      if (target == null) return;
      if (!Platform.isAndroid) {
        await File(target).writeAsBytes(bytes, flush: true);
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('File saved')),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Download failed.')),
        );
      }
    }
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, SharedFile file) async {
    final api = ref.read(adminApiProvider);
    if (api == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete shared file?'),
        content: Text(
          '“${file.displayName ?? file.storagePath}” will be removed permanently.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await api.deleteFile(file);
    ref.invalidate(filesProvider);
  }
}
