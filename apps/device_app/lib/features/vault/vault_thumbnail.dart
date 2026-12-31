import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/device_theme.dart';
import '../../core/vault_media_channel.dart';
import '../../data/vault_repository.dart';

/// Session-only LRU cache + concurrency-limited loader for encrypted vault
/// thumbnails. Cleared immediately whenever the vault is locked.
class VaultThumbnailCache {
  VaultThumbnailCache({this.maxEntries = 120, this.maxConcurrentBackfill = 3});

  final int maxEntries;
  final int maxConcurrentBackfill;

  final LinkedHashMap<String, Uint8List> _lru = LinkedHashMap();
  final Map<String, Future<Uint8List?>> _inFlight = {};
  int _activeBackfills = 0;
  final List<Completer<void>> _waiters = [];

  Uint8List? peek(String entryId) {
    final hit = _lru.remove(entryId);
    if (hit != null) _lru[entryId] = hit;
    return hit;
  }

  void put(String entryId, Uint8List bytes) {
    _lru.remove(entryId);
    _lru[entryId] = bytes;
    while (_lru.length > maxEntries) {
      _lru.remove(_lru.keys.first);
    }
  }

  void evict(String entryId) {
    _lru.remove(entryId);
  }

  void clear() {
    _lru.clear();
    _inFlight.clear();
  }

  Future<Uint8List?> load({
    required VaultEntry entry,
    required VaultRepository repo,
    required SecretKey key,
    required bool isImage,
    required bool isVideo,
  }) {
    final cached = peek(entry.id);
    if (cached != null) return Future.value(cached);

    return _inFlight.putIfAbsent(entry.id, () async {
      try {
        final existing = await repo.readThumbnailBytes(entry, key);
        if (existing != null && existing.isNotEmpty) {
          put(entry.id, existing);
          return existing;
        }
        if (!isImage && !isVideo) return null;

        await _acquireSlot();
        try {
          // Double-check cache after waiting.
          final again = await repo.readThumbnailBytes(entry, key);
          if (again != null && again.isNotEmpty) {
            put(entry.id, again);
            return again;
          }

          if (!VaultMediaChannel.isSupported) {
            if (isImage && entry.sizeBytes <= 8 * 1024 * 1024) {
              final raw = await repo.readEntry(entry, key);
              await repo.saveThumbnailBytes(
                entry,
                thumbnailBytes: raw,
                key: key,
              );
              put(entry.id, raw);
              return raw;
            }
            return null;
          }

          final tmpDir = await getTemporaryDirectory();
          final ext = p.extension(entry.displayName);
          final tmpFile = File(
            p.join(tmpDir.path, 'vthumb_${entry.id}$ext'),
          );
          try {
            await repo.exportEntry(entry, key, tmpFile);
            final thumb = await VaultMediaChannel.generateThumbnail(
              path: tmpFile.path,
              isVideo: isVideo,
              maxDim: 380,
            );
            if (thumb != null && thumb.isNotEmpty) {
              await repo.saveThumbnailBytes(
                entry,
                thumbnailBytes: thumb,
                key: key,
              );
              put(entry.id, thumb);
              return thumb;
            }
            return null;
          } finally {
            if (await tmpFile.exists()) {
              await tmpFile.delete();
            }
          }
        } finally {
          _releaseSlot();
        }
      } catch (_) {
        return null;
      } finally {
        _inFlight.remove(entry.id);
      }
    });
  }

  Future<void> _acquireSlot() async {
    if (_activeBackfills < maxConcurrentBackfill) {
      _activeBackfills++;
      return;
    }
    final completer = Completer<void>();
    _waiters.add(completer);
    await completer.future;
    _activeBackfills++;
  }

  void _releaseSlot() {
    if (_activeBackfills > 0) _activeBackfills--;
    if (_waiters.isNotEmpty) {
      _waiters.removeAt(0).complete();
    }
  }
}

class VaultThumbnailView extends StatefulWidget {
  const VaultThumbnailView({
    super.key,
    required this.entry,
    required this.repoFuture,
    required this.vaultKey,
    required this.cache,
    required this.isImage,
    required this.isVideo,
    this.borderRadius = 12,
    this.iconSize = 26,
    this.decodeCacheWidth = 360,
  });

  final VaultEntry entry;
  final Future<VaultRepository> repoFuture;
  final SecretKey vaultKey;
  final VaultThumbnailCache cache;
  final bool isImage;
  final bool isVideo;
  final double borderRadius;
  final double iconSize;
  final int decodeCacheWidth;

  @override
  State<VaultThumbnailView> createState() => _VaultThumbnailViewState();
}

class _VaultThumbnailViewState extends State<VaultThumbnailView> {
  Uint8List? _bytes;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _bytes = widget.cache.peek(widget.entry.id);
    if (_bytes != null) {
      _loaded = true;
    } else if (widget.isImage || widget.isVideo) {
      _fetch();
    } else {
      _loaded = true;
    }
  }

  @override
  void didUpdateWidget(covariant VaultThumbnailView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.id != widget.entry.id ||
        oldWidget.vaultKey != widget.vaultKey) {
      _bytes = widget.cache.peek(widget.entry.id);
      _loaded = _bytes != null || (!widget.isImage && !widget.isVideo);
      if (!_loaded) _fetch();
    }
  }

  Future<void> _fetch() async {
    try {
      final repo = await widget.repoFuture;
      final result = await widget.cache.load(
        entry: widget.entry,
        repo: repo,
        key: widget.vaultKey,
        isImage: widget.isImage,
        isVideo: widget.isVideo,
      );
      if (!mounted) return;
      setState(() {
        _bytes = result;
        _loaded = true;
      });
    } catch (_) {
      if (mounted) setState(() => _loaded = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final badgeColor = widget.isImage
        ? DevicePalette.cyan
        : widget.isVideo
            ? DevicePalette.amber
            : scheme.primary;
    final icon = widget.isImage
        ? Icons.image_rounded
        : widget.isVideo
            ? Icons.videocam_rounded
            : Icons.description_rounded;

    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.borderRadius),
      child: ColoredBox(
        color: badgeColor.withValues(alpha: 0.11),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_bytes != null)
              Image.memory(
                _bytes!,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                cacheWidth: widget.decodeCacheWidth,
                errorBuilder: (_, __, ___) => Center(
                  child: Icon(icon, color: badgeColor, size: widget.iconSize),
                ),
              )
            else
              Center(
                child: !_loaded && (widget.isImage || widget.isVideo)
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: badgeColor.withValues(alpha: 0.7),
                        ),
                      )
                    : Icon(icon, color: badgeColor, size: widget.iconSize),
              ),
          ],
        ),
      ),
    );
  }
}
