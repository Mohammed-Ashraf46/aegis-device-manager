import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:aegis_domain/aegis_domain.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/device_theme.dart';
import '../../core/vault_media_channel.dart';
import '../../data/vault_repository.dart';
import 'vault_thumbnail.dart';

/// Full-screen gallery viewer with swipe navigation across vault items,
/// pinch-to-zoom for images, native hardware playback for encrypted videos,
/// and quick restore/export/delete actions.
class VaultMediaViewerPage extends StatefulWidget {
  const VaultMediaViewerPage({
    super.key,
    required this.entries,
    required this.initialIndex,
    required this.vaultKey,
    required this.repo,
    required this.thumbnailCache,
    required this.onSaveToGallery,
    required this.onExportToLocation,
    required this.onVerify,
    required this.onDelete,
  });

  final List<VaultEntry> entries;
  final int initialIndex;
  final SecretKey vaultKey;
  final VaultRepository repo;
  final VaultThumbnailCache thumbnailCache;
  final Future<void> Function(VaultEntry entry) onSaveToGallery;
  final Future<void> Function(VaultEntry entry) onExportToLocation;
  final Future<void> Function(VaultEntry entry) onVerify;
  final Future<bool> Function(VaultEntry entry) onDelete;

  static bool isImage(String name) {
    final lower = name.toLowerCase();
    return lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.bmp') ||
        lower.endsWith('.heic') ||
        lower.endsWith('.heif');
  }

  static bool isVideo(String name) {
    final lower = name.toLowerCase();
    return lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.webm') ||
        lower.endsWith('.m4v') ||
        lower.endsWith('.avi') ||
        lower.endsWith('.3gp');
  }

  @override
  State<VaultMediaViewerPage> createState() => _VaultMediaViewerPageState();
}

class _VaultMediaViewerPageState extends State<VaultMediaViewerPage> {
  late List<VaultEntry> _entries;
  late PageController _pageController;
  late int _currentIndex;
  bool _showOverlay = true;
  bool _busy = false;
  double? _progress;
  String? _busyText;

  @override
  void initState() {
    super.initState();
    _entries = List<VaultEntry>.from(widget.entries);
    _currentIndex = widget.initialIndex.clamp(0, _entries.length - 1);
    _pageController = PageController(initialPage: _currentIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  VaultEntry get _current => _entries[_currentIndex];

  Future<void> _playVideo(VaultEntry entry) async {
    if (_busy) return;
    if (!VaultMediaChannel.isSupported) {
      await widget.onExportToLocation(entry);
      return;
    }

    setState(() {
      _busy = true;
      _progress = 0;
      _busyText = 'جاري تجهيز الفيديو للتشغيل…';
    });

    File? playFile;
    try {
      final tmpRoot = await getTemporaryDirectory();
      final playDir = Directory(p.join(tmpRoot.path, 'vault_play'));
      if (!await playDir.exists()) await playDir.create(recursive: true);
      final ext = p.extension(entry.displayName);
      playFile = File(
        p.join(
          playDir.path,
          '${entry.id}_${DateTime.now().millisecondsSinceEpoch}${ext.isEmpty ? '.mp4' : ext}',
        ),
      );

      await widget.repo.exportEntry(
        entry,
        widget.vaultKey,
        playFile,
        onProgress: (v) {
          if (mounted) setState(() => _progress = v);
        },
      );

      if (!mounted) {
        if (await playFile.exists()) await playFile.delete();
        return;
      }
      await VaultMediaChannel.playTempVideo(
        path: playFile.path,
        title: entry.displayName,
      );
      // Native VideoPreviewActivity deletes playFile on close.
    } catch (e) {
      if (playFile != null && await playFile.exists()) {
        await playFile.delete();
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذّر تشغيل الفيديو: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
          _busyText = null;
        });
      }
    }
  }

  Future<void> _handleDelete(VaultEntry entry) async {
    if (_busy) return;
    final deleted = await widget.onDelete(entry);
    if (!deleted || !mounted) return;

    setState(() {
      _entries.removeWhere((e) => e.id == entry.id);
      if (_entries.isEmpty) {
        Navigator.of(context).pop();
        return;
      }
      if (_currentIndex >= _entries.length) {
        _currentIndex = _entries.length - 1;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_entries.isEmpty) return const SizedBox.shrink();
    final entry = _current;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => setState(() => _showOverlay = !_showOverlay),
              child: PageView.builder(
                controller: _pageController,
                itemCount: _entries.length,
                onPageChanged: (idx) => setState(() => _currentIndex = idx),
                itemBuilder: (context, index) {
                  final item = _entries[index];
                  if (VaultMediaViewerPage.isImage(item.displayName)) {
                    return _DecryptedImagePage(
                      entry: item,
                      repo: widget.repo,
                      vaultKey: widget.vaultKey,
                      thumbnailCache: widget.thumbnailCache,
                    );
                  }
                  if (VaultMediaViewerPage.isVideo(item.displayName)) {
                    return _VideoPosterPage(
                      entry: item,
                      repo: widget.repo,
                      vaultKey: widget.vaultKey,
                      thumbnailCache: widget.thumbnailCache,
                      onPlay: () => _playVideo(item),
                    );
                  }
                  return _DocumentPreviewPage(
                    entry: item,
                    repo: widget.repo,
                    vaultKey: widget.vaultKey,
                    onExport: () => widget.onExportToLocation(item),
                  );
                },
              ),
            ),

            // Top overlay bar
            AnimatedPositioned(
              duration: const Duration(milliseconds: 180),
              top: _showOverlay ? 0 : -110,
              left: 0,
              right: 0,
              child: Container(
                padding: EdgeInsets.fromLTRB(
                  8,
                  MediaQuery.of(context).padding.top + 8,
                  8,
                  12,
                ),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.78),
                      Colors.transparent,
                    ],
                  ),
                ),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            entry.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                          ),
                          Text(
                            '${formatBytes(entry.sizeBytes)} · ${_currentIndex + 1} / ${_entries.length}',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.75),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Busy stream overlay
            if (_busy)
              Container(
                color: Colors.black.withValues(alpha: 0.65),
                alignment: Alignment.center,
                child: Container(
                  width: 280,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: const Color(0xFF141B2D),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: 14),
                      Text(
                        _busyText ?? 'جاري التجهيز…',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (_progress != null) ...[
                        const SizedBox(height: 12),
                        LinearProgressIndicator(value: _progress),
                        const SizedBox(height: 6),
                        Text(
                          '${(_progress! * 100).round()}%',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.8),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

            // Bottom action bar
            AnimatedPositioned(
              duration: const Duration(milliseconds: 180),
              bottom: _showOverlay ? 0 : -110,
              left: 0,
              right: 0,
              child: Container(
                padding: EdgeInsets.fromLTRB(
                  12,
                  14,
                  12,
                  MediaQuery.of(context).padding.bottom + 12,
                ),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.84),
                      Colors.transparent,
                    ],
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    if (VaultMediaChannel.isSupported)
                      _ViewerActionButton(
                        icon: Icons.photo_library_outlined,
                        label: 'استرجاع للمعرض',
                        onTap: _busy ? null : () => widget.onSaveToGallery(entry),
                      ),
                    _ViewerActionButton(
                      icon: Icons.download_rounded,
                      label: 'تصدير لمجلد',
                      onTap: _busy ? null : () => widget.onExportToLocation(entry),
                    ),
                    _ViewerActionButton(
                      icon: Icons.verified_outlined,
                      label: 'تحقق',
                      onTap: _busy ? null : () => widget.onVerify(entry),
                    ),
                    _ViewerActionButton(
                      icon: Icons.delete_outline_rounded,
                      label: 'حذف',
                      color: const Color(0xFFFF6B6B),
                      onTap: _busy ? null : () => _handleDelete(entry),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ViewerActionButton extends StatelessWidget {
  const _ViewerActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color = Colors.white,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}

class _DecryptedImagePage extends StatefulWidget {
  const _DecryptedImagePage({
    required this.entry,
    required this.repo,
    required this.vaultKey,
    required this.thumbnailCache,
  });

  final VaultEntry entry;
  final VaultRepository repo;
  final SecretKey vaultKey;
  final VaultThumbnailCache thumbnailCache;

  @override
  State<_DecryptedImagePage> createState() => _DecryptedImagePageState();
}

class _DecryptedImagePageState extends State<_DecryptedImagePage> {
  final TransformationController _transform = TransformationController();
  Uint8List? _fullBytes;
  File? _largeFile;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadFull();
  }

  @override
  void didUpdateWidget(covariant _DecryptedImagePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.id != widget.entry.id) {
      _cleanupTempFile();
      _fullBytes = null;
      _error = null;
      _transform.value = Matrix4.identity();
      _loadFull();
    }
  }

  @override
  void dispose() {
    _transform.dispose();
    _cleanupTempFile();
    super.dispose();
  }

  void _cleanupTempFile() {
    final f = _largeFile;
    _largeFile = null;
    if (f != null) {
      f.exists().then((ok) {
        if (ok) f.delete();
      });
    }
  }

  Future<void> _loadFull() async {
    try {
      if (widget.entry.sizeBytes <= 18 * 1024 * 1024) {
        final bytes = await widget.repo.readEntry(widget.entry, widget.vaultKey);
        if (mounted) setState(() => _fullBytes = bytes);
      } else {
        final tmpDir = await getTemporaryDirectory();
        final ext = p.extension(widget.entry.displayName);
        final out = File(p.join(tmpDir.path, 'vview_${widget.entry.id}$ext'));
        await widget.repo.exportEntry(widget.entry, widget.vaultKey, out);
        if (!mounted) {
          if (await out.exists()) await out.delete();
          return;
        }
        setState(() => _largeFile = out);
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'تعذّر عرض الصورة');
    }
  }

  void _toggleZoom() {
    final current = _transform.value.getMaxScaleOnAxis();
    _transform.value = current > 1.2
        ? Matrix4.identity()
        : Matrix4.diagonal3Values(2.2, 2.2, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final thumb = widget.thumbnailCache.peek(widget.entry.id);

    if (_error != null) {
      return Center(
        child: Text(_error!, style: const TextStyle(color: Colors.white70)),
      );
    }

    Widget? imageWidget;
    if (_fullBytes != null) {
      imageWidget = Image.memory(_fullBytes!, fit: BoxFit.contain, gaplessPlayback: true);
    } else if (_largeFile != null) {
      imageWidget = Image.file(_largeFile!, fit: BoxFit.contain, gaplessPlayback: true);
    } else if (thumb != null) {
      imageWidget = Stack(
        alignment: Alignment.center,
        children: [
          Image.memory(thumb, fit: BoxFit.contain),
          const CircularProgressIndicator(color: Colors.white70),
        ],
      );
    } else {
      imageWidget = const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    }

    return GestureDetector(
      onDoubleTap: _toggleZoom,
      child: InteractiveViewer(
        transformationController: _transform,
        minScale: 1.0,
        maxScale: 4.5,
        child: Center(child: imageWidget),
      ),
    );
  }
}

class _VideoPosterPage extends StatelessWidget {
  const _VideoPosterPage({
    required this.entry,
    required this.repo,
    required this.vaultKey,
    required this.thumbnailCache,
    required this.onPlay,
  });

  final VaultEntry entry;
  final VaultRepository repo;
  final SecretKey vaultKey;
  final VaultThumbnailCache thumbnailCache;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 96),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: AspectRatio(
              aspectRatio: 16 / 10,
              child: VaultThumbnailView(
                entry: entry,
                repoFuture: Future.value(repo),
                vaultKey: vaultKey,
                cache: thumbnailCache,
                isImage: false,
                isVideo: true,
                borderRadius: 20,
                iconSize: 64,
                decodeCacheWidth: 720,
              ),
            ),
          ),
        ),
        Material(
          color: Colors.black.withValues(alpha: 0.62),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPlay,
            child: Container(
              width: 82,
              height: 82,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.85),
                  width: 2,
                ),
              ),
              child: const Icon(
                Icons.play_arrow_rounded,
                color: Colors.white,
                size: 46,
              ),
            ),
          ),
        ),
        Positioned(
          bottom: 112,
          child: FilledButton.icon(
            onPressed: onPlay,
            icon: const Icon(Icons.play_circle_fill_rounded),
            label: Text('تشغيل الفيديو (${formatBytes(entry.sizeBytes)})'),
          ),
        ),
      ],
    );
  }
}

class _DocumentPreviewPage extends StatefulWidget {
  const _DocumentPreviewPage({
    required this.entry,
    required this.repo,
    required this.vaultKey,
    required this.onExport,
  });

  final VaultEntry entry;
  final VaultRepository repo;
  final SecretKey vaultKey;
  final VoidCallback onExport;

  @override
  State<_DocumentPreviewPage> createState() => _DocumentPreviewPageState();
}

class _DocumentPreviewPageState extends State<_DocumentPreviewPage> {
  String? _textPreview;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      if (widget.entry.sizeBytes <= 512 * 1024) {
        final bytes = await widget.repo.readEntry(widget.entry, widget.vaultKey);
        final decoded = utf8.decode(bytes, allowMalformed: true);
        final printable = decoded.runes.where((r) => r == 10 || r == 13 || r >= 32).length;
        if (decoded.isNotEmpty && printable / decoded.runes.length > 0.85) {
          if (mounted) {
            setState(() {
              _textPreview = decoded.length > 16000 ? decoded.substring(0, 16000) : decoded;
              _loading = false;
            });
          }
          return;
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(color: Colors.white));
    }
    if (_textPreview != null) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 72, 16, 86),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF111726),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                _textPreview!,
                textDirection: TextDirection.ltr,
                style: const TextStyle(
                  color: Colors.white,
                  fontFamily: 'monospace',
                  fontSize: 13,
                  height: 1.45,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                color: DevicePalette.accent.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(22),
              ),
              child: const Icon(
                Icons.description_rounded,
                size: 44,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              widget.entry.displayName,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              formatBytes(widget.entry.sizeBytes),
              style: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: widget.onExport,
              icon: const Icon(Icons.download_rounded),
              label: const Text('تصدير لفتح الملف على الجهاز'),
            ),
          ],
        ),
      ),
    );
  }
}
