import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aegis_domain/aegis_domain.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../../data/admin_api.dart';
import '../../data/remote_command.dart';
import '../../theme/admin_palette.dart';
import '../../theme/glass.dart';
import '../../widgets/admin_widgets.dart';

class CommandResultScreen extends StatefulWidget {
  const CommandResultScreen({
    super.key,
    required this.api,
    required this.deviceId,
    required this.command,
  });

  final AdminApi api;
  final String deviceId;
  final RemoteCommand command;

  @override
  State<CommandResultScreen> createState() => _CommandResultScreenState();
}

class _CommandResultScreenState extends State<CommandResultScreen> {
  late RemoteCommand _command = widget.command;
  Timer? _timer;
  Timer? _playbackTimer;
  Timer? _vaultFetchTimer;
  bool _playing = false;
  bool _cancelling = false;
  bool _refreshing = false;
  bool _loadingResult = false;
  bool _screenPlaying = true;
  int _screenFrameIndex = 0;
  int _vaultTabIndex = 0;
  // Checksums currently being fetched with a follow-up `vault_file` command
  // (files above the inline cap are pulled on demand).
  final Set<String> _loadingVault = <String>{};
  // Checksum -> follow-up command id awaiting the device answer.
  final Map<String, String> _fetchingVault = <String, String>{};
  // Active in-app video preview (disposed when the sheet closes).
  VideoPlayerController? _vaultVideo;
  String? _vaultVideoKey;
  String? _vaultVideoError;
  final Map<String, Uint8List> _vaultBytesCache = <String, Uint8List>{};
  final Map<String, Uint8List> _mediaBytesCache = <String, Uint8List>{};

  static const MethodChannel _player = MethodChannel('aegis/player');

  @override
  void initState() {
    super.initState();
    if (_command.isPending) {
      _timer = Timer.periodic(
        const Duration(milliseconds: 2500),
        (_) => _refresh(),
      );
    } else if (_command.status == 'done' && _command.result == null) {
      _loadingResult = true;
      _refresh();
    }
    if (_command.type == 'screen_share') {
      _startScreenPlayback();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _playbackTimer?.cancel();
    _vaultFetchTimer?.cancel();
    _player.invokeMethod('stop').catchError((_) {});
    _disposeVaultVideo();
    super.dispose();
  }

  void _disposeVaultVideo() {
    _vaultVideo?.pause();
    _vaultVideo?.dispose();
    _vaultVideo = null;
    _vaultVideoKey = null;
    _vaultVideoError = null;
  }

  void _startScreenPlayback() {
    _playbackTimer?.cancel();
    _playbackTimer = Timer.periodic(const Duration(milliseconds: 1100), (_) {
      if (!mounted || !_screenPlaying) return;
      final frames = _command.result?['frames'] as List?;
      if (frames == null || frames.length <= 1) return;
      setState(() {
        _screenFrameIndex = (_screenFrameIndex + 1) % frames.length;
      });
    });
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final updated = await widget.api.getCommand(_command.id);
      if (updated == null || !mounted) return;
      setState(() {
        _command = updated;
        _loadingResult = false;
      });
      if (!_command.isPending) {
        _timer?.cancel();
        _timer = null;
      }
    } catch (_) {
      if (mounted && _loadingResult) {
        setState(() => _loadingResult = false);
      }
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _cancel() async {
    setState(() => _cancelling = true);
    try {
      await widget.api.cancelCommand(_command.id);
      await _refresh();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not cancel command.')),
        );
      }
    } finally {
      if (mounted) setState(() => _cancelling = false);
    }
  }

  Future<void> _playAudio(String base64, String ext) async {
    try {
      await _player.invokeMethod('play', {'base64': base64, 'ext': ext});
      if (mounted) setState(() => _playing = true);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Audio playback failed.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = _command.result;

    return Scaffold(
      appBar: AppBar(
        title: Text(commandLabel(_command.type)),
        actions: [
          if (_command.isPending)
            TextButton(
              onPressed: _cancelling ? null : _cancel,
              child: const Text('Cancel'),
            ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _refresh,
          ),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1),
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(context),
            const SizedBox(height: 14),
            Expanded(child: _buildContent(context, result)),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final tone = switch (_command.status) {
      'done' => AdminTone.success,
      'failed' => AdminTone.danger,
      'cancelled' => AdminTone.neutral,
      _ => AdminTone.warning,
    };
    final label = switch (_command.status) {
      'done' => 'COMPLETED',
      'failed' => 'FAILED',
      'cancelled' => 'CANCELLED',
      'running' => 'RUNNING',
      _ => 'PENDING',
    };
    return GlassPanel(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      radius: AdminPalette.radiusMd,
      child: Row(
        children: [
          AdminStatusChip(
            label: label,
            tone: tone,
            pulse: _command.status == 'running',
          ),
          const Spacer(),
          Text(
            formatRelativeTime(_command.createdAt, DateTime.now()),
            style: AdminMono.code(
              context,
              color: AdminPalette.textMuted,
              size: 11.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(BuildContext context, Map<String, dynamic>? result) {
    if (_command.isPending) {
      return const AdminLoadingBlock(label: 'Awaiting endpoint response…');
    }

    if (_loadingResult && result == null) {
      return const AdminLoadingBlock(label: 'Loading command result…');
    }

    if (_command.status == 'failed' || result == null) {
      return Align(
        alignment: Alignment.topCenter,
        child: AdminBannerNote(
          message: _command.error?.isNotEmpty == true
              ? _command.error!
              : 'Command did not return a result.',
          tone: AdminTone.danger,
          icon: Icons.error_outline,
        ),
      );
    }

    switch (_command.type) {
      case 'contacts':
        return _lazyList(
          result,
          title: (item) => '${item['name'] ?? ''}',
          subtitle: (item) => '${item['phone'] ?? ''}',
        );
      case 'sms':
        return _lazyList(
          result,
          title: (item) => '${item['address'] ?? ''}',
          subtitle: (item) => '${item['body'] ?? ''}',
          trailing: (item) => _dateFromMs(item['date']),
        );
      case 'call_log':
        return _lazyList(
          result,
          title: (item) => '${item['name'] ?? ''} ${item['number'] ?? ''}'.trim(),
          subtitle: (item) => '${_callType(item['type'])} · ${item['duration'] ?? 0}s',
          trailing: (item) => _dateFromMs(item['date']),
        );
      case 'apps':
        return _lazyList(
          result,
          title: (item) => '${item['name'] ?? ''}',
          subtitle: (item) => '${item['package'] ?? ''}',
        );
      case 'files':
        return _lazyList(
          result,
          title: (item) => '${item['name'] ?? ''}',
          subtitle: (item) =>
              '${formatBytes((item['size'] as num?)?.toInt() ?? 0)} · ${item['mime'] ?? ''}',
        );
      case 'notifications':
        return _lazyList(
          result,
          title: (item) => '${item['title'] ?? ''}',
          subtitle: (item) => '${item['text'] ?? ''} · ${item['pkg'] ?? ''}',
        );
      case 'device_info':
        return SingleChildScrollView(child: _kv(result['info'] as Map? ?? result));
      case 'location':
        return SingleChildScrollView(
          child: _locationCard(result['location'] as Map? ?? result),
        );
      case 'photos':
        return _photos(context, result);
      case 'clipboard':
        return SingleChildScrollView(
          child: AdminSectionCard(
            title: 'Clipboard Contents',
            eyebrow: 'PAYLOAD',
            child: SelectableText(
              '${result['text'] ?? result['error'] ?? ''}',
              style: AdminMono.code(context, color: AdminPalette.textPrimary, size: 13),
            ),
          ),
        );
      case 'record_mic':
      case 'call_recording':
        return SingleChildScrollView(child: _audioCard(context, result));
      case 'screenshot':
        return _screenshotViewer(context, result);
      case 'screen_share':
        return _screenShareViewer(context, result);
      case 'vault_files':
        return _vaultFilesViewer(context, result);
      case 'show_message':
        return SingleChildScrollView(child: _messageCard(context, result));
      case 'set_wallpaper':
        return SingleChildScrollView(child: _wallpaperCard(context, result));
      default:
        return SingleChildScrollView(
          child: AdminSectionCard(
            title: 'Raw Output',
            eyebrow: 'JSON PAYLOAD',
            child: SelectableText(
              const JsonEncoder.withIndent('  ').convert(result),
              style: AdminMono.code(context, color: AdminPalette.textPrimary, size: 12),
            ),
          ),
        );
    }
  }

  /// Lazily renders large result sets with [ListView.builder] to keep scrolling smooth.
  Widget _lazyList(
    Map<String, dynamic> result, {
    required String Function(Map<String, dynamic>) title,
    required String Function(Map<String, dynamic>) subtitle,
    String Function(Map<String, dynamic>)? trailing,
  }) {
    final items = (result['items'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .take(2000)
        .toList();

    if (items.isEmpty) {
      return const AdminStatePlaceholder(
        icon: Icons.inbox_outlined,
        title: 'No entries returned',
        message: 'The endpoint returned an empty dataset.',
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            '${items.length} RECORDS',
            style: AdminMono.code(
              context,
              color: AdminPalette.textMuted,
              size: 11,
              weight: FontWeight.w700,
              letterSpacing: 1.0,
            ),
          ),
        ),
        Expanded(
          child: ListView.separated(
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final item = items[index];
              final t = trailing?.call(item);
              return GlassPanel(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                radius: AdminPalette.radiusMd,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title(item).isEmpty ? '(Untitled)' : title(item),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AdminPalette.textPrimary,
                              fontWeight: FontWeight.w600,
                              fontSize: 13.5,
                            ),
                          ),
                          if (subtitle(item).isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(
                              subtitle(item),
                              maxLines: 4,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AdminPalette.textMuted,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (t != null && t.isNotEmpty) ...[
                      const SizedBox(width: 10),
                      Text(
                        t,
                        style: AdminMono.code(
                          context,
                          color: AdminPalette.textMuted,
                          size: 10.5,
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _kv(Map info) {
    return AdminSectionCard(
      title: 'Device Telemetry',
      eyebrow: 'SYSTEM INFO',
      child: Column(
        children: [
          for (final e in info.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${e.key}',
                      style: const TextStyle(color: AdminPalette.textSecondary, fontSize: 13),
                    ),
                  ),
                  const SizedBox(width: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 190),
                    child: Text(
                      '${e.value}',
                      textAlign: TextAlign.end,
                      overflow: TextOverflow.ellipsis,
                      style: AdminMono.code(
                        context,
                        color: AdminPalette.cyan,
                        size: 12,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _locationCard(Map loc) {
    final lat = loc['lat'];
    final lng = loc['lng'];
    final hasLoc = lat != null && lng != null;
    return AdminSectionCard(
      title: 'Endpoint Coordinates',
      eyebrow: 'GEOLOCATION',
      accentBorder: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!hasLoc)
            Text(
              '${loc['error'] ?? 'No location available.'}',
              style: const TextStyle(color: AdminPalette.textMuted),
            )
          else ...[
            SelectableText(
              '$lat, $lng',
              style: AdminMono.code(
                context,
                color: AdminPalette.cyan,
                size: 18,
                weight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Accuracy: ${loc['accuracy'] ?? '?'} m · Provider: ${loc['provider'] ?? 'unknown'}',
              style: const TextStyle(color: AdminPalette.textMuted, fontSize: 12.5),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              icon: const Icon(Icons.copy, size: 17),
              label: const Text('Copy Coordinates'),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: '$lat,$lng'));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Coordinates copied to clipboard')),
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _photos(BuildContext context, Map<String, dynamic> result) {
    final thumbs = (result['thumbnails'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'TOTAL IMAGES: ${result['count'] ?? 0} · SHOWING ${thumbs.length} THUMBNAILS',
          style: AdminMono.code(
            context,
            color: AdminPalette.textMuted,
            size: 11,
            weight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 12),
        if (thumbs.isEmpty)
          const Expanded(
            child: AdminStatePlaceholder(
              icon: Icons.photo_library_outlined,
              title: 'No thumbnails available',
              message: 'No images were returned from the device gallery.',
            ),
          )
        else
          Expanded(
            child: GridView.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
              ),
              itemCount: thumbs.length,
              itemBuilder: (context, index) {
                final item = thumbs[index];
                try {
                  final bytes = base64Decode('${item['b64']}');
                  return ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border.all(color: AdminPalette.glassBorder),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Image.memory(bytes, fit: BoxFit.cover),
                    ),
                  );
                } catch (_) {
                  return const Icon(Icons.broken_image_outlined);
                }
              },
            ),
          ),
      ],
    );
  }

  Widget _audioCard(BuildContext context, Map<String, dynamic> result) {
    final b64 = result['audio_base64'] as String?;
    final seconds = result['seconds'] ?? '?';
    final source = result['source'];

    return AdminSectionCard(
      title: 'Audio Recording',
      eyebrow: 'AUDIO PAYLOAD',
      accentBorder: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Duration: $seconds seconds',
            style: const TextStyle(color: AdminPalette.textPrimary, fontWeight: FontWeight.w600),
          ),
          if (source != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Capture source: $source',
                style: AdminMono.code(context, color: AdminPalette.textMuted, size: 12),
              ),
            ),
          if (result['number'] != null && '${result['number']}'.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Number: ${result['number']}',
                style: AdminMono.code(context, color: AdminPalette.cyan, size: 12),
              ),
            ),
          const SizedBox(height: 16),
          if (b64 == null || b64.isEmpty)
            const Text(
              'No audio stream present in result.',
              style: TextStyle(color: AdminPalette.textMuted),
            )
          else
            FilledButton.icon(
              icon: Icon(_playing ? Icons.stop : Icons.play_arrow, size: 18),
              label: Text(_playing ? 'Stop Playback' : 'Play Recording'),
              onPressed: () async {
                if (_playing) {
                  await _player.invokeMethod('stop');
                  if (mounted) setState(() => _playing = false);
                } else {
                  await _playAudio(b64, 'm4a');
                }
              },
            ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------- screen + vault

  Uint8List? _cachedBase64(String cacheKey, String? b64) {
    if (b64 == null || b64.isEmpty) return null;
    return _mediaBytesCache.putIfAbsent(
      '${cacheKey}_${b64.length}',
      () => base64Decode(b64),
    );
  }

  Widget _screenshotViewer(BuildContext context, Map<String, dynamic> result) {
    final bytes = _cachedBase64('screenshot_${_command.id}', result['image_base64'] as String?);
    if (bytes == null) {
      return const AdminStatePlaceholder(
        icon: Icons.screenshot_outlined,
        title: 'No screenshot captured',
        message: 'The device did not return an image for this capture.',
      );
    }
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AdminSectionCard(
            title: 'Screen Capture',
            eyebrow: 'SCREENSHOT',
            accentBorder: true,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.memory(
                bytes,
                fit: BoxFit.contain,
                gaplessPlayback: true,
              ),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            icon: const Icon(Icons.download_outlined, size: 18),
            label: const Text('Download Screenshot'),
            onPressed: () => _shareImage(bytes, 'screenshot.jpg', 'image/jpeg'),
          ),
        ],
      ),
    );
  }

  Widget _screenShareViewer(BuildContext context, Map<String, dynamic> result) {
    final frames = (result['frames'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .where((e) => (e['image_base64'] as String?)?.isNotEmpty == true)
        .toList();
    if (frames.isEmpty) {
      return const AdminStatePlaceholder(
        icon: Icons.screen_share_outlined,
        title: 'No frames captured',
        message: 'The screen session did not return any frames.',
      );
    }
    final activeIdx = _screenFrameIndex.clamp(0, frames.length - 1);
    final activeFrame = frames[activeIdx];
    final activeBytes = _cachedBase64(
      'frame_${_command.id}_$activeIdx',
      activeFrame['image_base64'] as String?,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'FRAME ${activeIdx + 1}/${frames.length} · ${_dateFromMs(activeFrame['captured_at'])}',
                style: AdminMono.code(
                  context,
                  color: AdminPalette.textMuted,
                  size: 11,
                  weight: FontWeight.w700,
                  letterSpacing: 0.9,
                ),
              ),
            ),
            if (frames.length > 1)
              IconButton(
                tooltip: _screenPlaying ? 'Pause playback' : 'Play session',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  _screenPlaying ? Icons.pause_circle_outline : Icons.play_circle_outline,
                  color: AdminPalette.cyan,
                ),
                onPressed: () => setState(() => _screenPlaying = !_screenPlaying),
              ),
            if (activeBytes != null)
              IconButton(
                tooltip: 'Download frame',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.download_outlined, size: 20),
                onPressed: () => _shareImage(
                  activeBytes,
                  'screen_frame_${activeIdx + 1}.jpg',
                  'image/jpeg',
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: GlassPanel(
            padding: const EdgeInsets.all(8),
            radius: AdminPalette.radiusMd,
            child: activeBytes == null
                ? const Center(child: Icon(Icons.broken_image_outlined))
                : ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: InteractiveViewer(
                      minScale: 1.0,
                      maxScale: 4.0,
                      child: Center(
                        child: Image.memory(
                          activeBytes,
                          fit: BoxFit.contain,
                          gaplessPlayback: true,
                        ),
                      ),
                    ),
                  ),
          ),
        ),
        if (frames.length > 1) ...[
          const SizedBox(height: 10),
          SizedBox(
            height: 76,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: frames.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final bytes = _cachedBase64(
                  'frame_${_command.id}_$index',
                  frames[index]['image_base64'] as String?,
                );
                final selected = index == activeIdx;
                return GestureDetector(
                  onTap: () => setState(() {
                    _screenPlaying = false;
                    _screenFrameIndex = index;
                  }),
                  child: Container(
                    width: 56,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: selected ? AdminPalette.cyan : AdminPalette.glassBorder,
                        width: selected ? 2 : 1,
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: bytes == null
                          ? const Center(child: Icon(Icons.image_outlined, size: 18))
                          : Image.memory(
                              bytes,
                              fit: BoxFit.cover,
                              cacheWidth: 160,
                              gaplessPlayback: true,
                            ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  bool _isTextMime(String mime) {
    return mime.startsWith('text/') ||
        mime == 'application/json' ||
        mime == 'application/xml';
  }

  // ------------------------------------------------------------------ vault

  /// Tabbed vault browser: All / Images / Videos / Audio / Documents, each with
  /// a live count. Files above the device's inline cap are loaded on demand.
  Widget _vaultFilesViewer(BuildContext context, Map<String, dynamic> result) {
    final items = (result['items'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList();
    final vaultReady = result['vault_ready'] == true;

    if (items.isEmpty) {
      return const AdminStatePlaceholder(
        icon: Icons.lock_open_outlined,
        title: 'No vault files',
        message: 'The device vault is empty or has not been set up yet.',
      );
    }

    final counts = <String, int>{};
    for (final item in items) {
      final cat = _vaultCategory(
        item['mime'] as String? ?? '',
        item['name'] as String? ?? '',
      );
      counts[cat] = (counts[cat] ?? 0) + 1;
    }
    if (_vaultTabIndex >= _vaultTabs.length) _vaultTabIndex = 0;

    final tab = _vaultTabs[_vaultTabIndex];
    final visible = tab == 'all'
        ? items
        : items
            .where((item) =>
                _vaultCategory(
                  item['mime'] as String? ?? '',
                  item['name'] as String? ?? '',
                ) ==
                tab)
            .toList();

    String tabLabel(String t) => switch (t) {
          'all' => 'All',
          'image' => 'Images',
          'video' => 'Videos',
          'audio' => 'Audio',
          _ => 'Docs',
        };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!vaultReady)
          const Padding(
            padding: EdgeInsets.only(bottom: 10),
            child: AdminBannerNote(
              message:
                  'Vault key not available on the device — showing file metadata only.',
              tone: AdminTone.warning,
              icon: Icons.lock_outline,
            ),
          ),
        SizedBox(
          height: 34,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _vaultTabs.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, i) {
              final t = _vaultTabs[i];
              final count = t == 'all' ? items.length : (counts[t] ?? 0);
              final selected = i == _vaultTabIndex;
              return GestureDetector(
                onTap: () => setState(() => _vaultTabIndex = i),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected
                        ? AdminPalette.cyan.withValues(alpha: 0.16)
                        : AdminPalette.cyan.withValues(alpha: 0.04),
                    borderRadius: BorderRadius.circular(17),
                    border: Border.all(
                      color: selected
                          ? AdminPalette.cyan
                          : AdminPalette.glassBorder,
                    ),
                  ),
                  child: Text(
                    '$tabLabel(t) $count',
                    style: AdminMono.code(
                      context,
                      color:
                          selected ? AdminPalette.cyan : AdminPalette.textMuted,
                      size: 11,
                      weight: FontWeight.w700,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: visible.isEmpty
              ? const AdminStatePlaceholder(
                  icon: Icons.folder_off_outlined,
                  title: 'Nothing here',
                  message: 'No files in this category.',
                )
              : GridView.builder(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    childAspectRatio: 0.8,
                  ),
                  itemCount: visible.length,
                  itemBuilder: (context, index) =>
                      _vaultGridTile(context, visible[index]),
                ),
        ),
      ],
    );
  }

  Widget _vaultGridTile(BuildContext context, Map<String, dynamic> item) {
    final name = item['name'] as String? ?? '(untitled)';
    final size = (item['size'] as num?)?.toInt() ?? 0;
    final mime = item['mime'] as String? ?? '';
    final category = _vaultCategory(mime, name);
    final bytes = _ensureVaultBytes(item);

    return GlassPanel(
      padding: EdgeInsets.zero,
      radius: AdminPalette.radiusMd,
      onTap: () => _openVaultPreview(context, item),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AdminPalette.radiusMd),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (category == 'image' && bytes != null)
              Image.memory(
                bytes,
                fit: BoxFit.cover,
                cacheWidth: 240,
                gaplessPlayback: true,
                errorBuilder: (_, __, ___) => const Center(
                  child: Icon(Icons.broken_image_outlined,
                      color: AdminPalette.textMuted),
                ),
              )
            else
              Center(
                child: Icon(
                  _vaultIcon(category),
                  color: AdminPalette.cyan,
                  size: 30,
                ),
              ),
            if (bytes == null)
              Positioned(
                top: 4,
                right: 4,
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    shape: BoxShape.circle,
                  ),
                  child: const SizedBox(
                    width: 10,
                    height: 10,
                    child: CircularProgressIndicator(strokeWidth: 1.6),
                  ),
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                color: Colors.black.withValues(alpha: 0.72),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      formatBytes(size),
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.7),
                        fontSize: 9.5,
                      ),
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

  void _openVaultPreview(BuildContext context, Map<String, dynamic> item) {
    _disposeVaultVideo();
    final mime = item['mime'] as String? ?? '';
    final name = item['name'] as String? ?? '';
    final category = _vaultCategory(mime, name);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            final bytes = _ensureVaultBytes(item);
            Widget body;
            if (bytes == null) {
              body = Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 12),
                    Text(
                      'Loading full file from the device...',
                      style: AdminMono.code(
                        sheetContext,
                        color: AdminPalette.textMuted,
                        size: 11.5,
                      ),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.download_outlined, size: 18),
                      label: const Text('Retry now'),
                      onPressed: () {
                        _loadVaultFile(item);
                        setSheetState(() {});
                      },
                    ),
                  ],
                ),
              );
            } else if (category == 'image') {
              body = InteractiveViewer(
                minScale: 1.0,
                maxScale: 4.0,
                child: Center(
                  child: Image.memory(bytes, fit: BoxFit.contain),
                ),
              );
            } else if (category == 'video') {
              body = _vaultVideoPlayer(bytes, name, setSheetState);
            } else if (category == 'audio') {
              body = Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.graphic_eq_outlined,
                      size: 56,
                      color: AdminPalette.cyan.withValues(alpha: 0.8),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: AdminPalette.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      icon: const Icon(Icons.play_arrow, size: 20),
                      label: const Text('Play audio'),
                      onPressed: () async {
                        final ext = name.contains('.')
                            ? name.substring(name.lastIndexOf('.') + 1)
                            : 'm4a';
                        Navigator.pop(sheetContext);
                        // Prefer the item's inline base64; fall back to the
                        // on-demand fetched bytes (re-encoded).
                        final b64 = item['content_base64'] as String?;
                        await _playAudio(
                          b64 ?? base64Encode(bytes),
                          ext,
                        );
                      },
                    ),
                  ],
                ),
              );
            } else if (_isTextMime(mime)) {
              body = SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: SelectableText(
                  utf8.decode(bytes, allowMalformed: true),
                  style: AdminMono.code(
                    sheetContext,
                    color: AdminPalette.textPrimary,
                    size: 12.5,
                  ),
                ),
              );
            } else {
              body = Center(
                child: AdminStatePlaceholder(
                  icon: Icons.insert_drive_file_outlined,
                  title: name,
                  message: 'Preview not available — use Download.',
                ),
              );
            }

            return SizedBox(
              height: MediaQuery.of(sheetContext).size.height * 0.86,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AdminPalette.textPrimary,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                ),
                              ),
                              Text(
                                '${formatBytes((item['size'] as num?)?.toInt() ?? 0)} · $mime',
                                style: AdminMono.code(
                                  sheetContext,
                                  color: AdminPalette.textMuted,
                                  size: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.download_outlined),
                          tooltip: 'Download',
                          onPressed: bytes != null
                              ? () => _downloadVaultFile(item, bytes)
                              : null,
                        ),
                        IconButton(
                          icon: const Icon(Icons.close),
                          tooltip: 'Close',
                          onPressed: () {
                            _disposeVaultVideo();
                            Navigator.pop(sheetContext);
                          },
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(child: body),
                ],
              ),
            );
          },
        );
      },
    ).whenComplete(_disposeVaultVideo);
  }

  /// Builds (once) a [VideoPlayerController] for [bytes] and returns the player
  /// widget. The controller is cached in [_vaultVideo] and disposed when the
  /// preview sheet closes.
  Widget _vaultVideoPlayer(
    Uint8List bytes,
    String name,
    StateSetter setSheetState,
  ) {
    final ext = name.contains('.')
        ? name.substring(name.lastIndexOf('.') + 1).toLowerCase()
        : 'mp4';
    final key = '$name-${bytes.length}.$ext';
    if (_vaultVideoKey == key && _vaultVideo != null) {
      if (_vaultVideoError != null) {
        return Center(
          child: Text(
            _vaultVideoError!,
            style: const TextStyle(color: AdminPalette.textMuted),
          ),
        );
      }
      final ctrl = _vaultVideo!;
      return Column(
        children: [
          AspectRatio(
            aspectRatio: ctrl.value.aspectRatio > 0
                ? ctrl.value.aspectRatio
                : 16 / 9,
            child: VideoPlayer(ctrl),
          ),
          const SizedBox(height: 12),
          VideoProgressIndicator(
            ctrl,
            allowScrubbing: true,
            colors: VideoProgressColors(
              playedColor: AdminPalette.cyan,
              bufferedColor: AdminPalette.glassBorder,
              backgroundColor: Colors.white12,
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                icon: Icon(
                  ctrl.value.isPlaying
                      ? Icons.pause_circle_outline
                      : Icons.play_circle_outline,
                  size: 34,
                  color: AdminPalette.cyan,
                ),
                onPressed: () {
                  ctrl.value.isPlaying ? ctrl.pause() : ctrl.play();
                  setSheetState(() {});
                },
              ),
              IconButton(
                icon: const Icon(Icons.volume_off_outlined, size: 22),
                tooltip: 'Mute',
                onPressed: () {
                  ctrl.setVolume(ctrl.value.volume > 0 ? 0 : 1);
                  setSheetState(() {});
                },
              ),
              IconButton(
                icon: const Icon(Icons.fullscreen, size: 24),
                tooltip: 'Fullscreen',
                onPressed: () => _showVaultVideoFullscreen(ctrl),
              ),
            ],
          ),
        ],
      );
    }
    // Start asynchronous initialization once; the rebuild shows the spinner
    // until `isInitializedCompleted` flips the controller into ready state.
    if (_vaultVideoKey != key) {
      _disposeVaultVideo();
      _vaultVideoKey = key;
      _vaultVideoError = null;
      () async {
        try {
          final dir = await Directory.systemTemp.createTemp('aegis_vid_');
          final safe = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
          final file = File('${dir.path}/$safe');
          await file.writeAsBytes(bytes);
          final ctrl = VideoPlayerController.file(file);
          await ctrl.initialize();
          await ctrl.setLooping(true);
          if (_vaultVideoKey == key) {
            _vaultVideo = ctrl;
            setSheetState(() {});
          } else {
            await ctrl.dispose();
          }
        } catch (e) {
          if (_vaultVideoKey == key) {
            _vaultVideoError = 'Video playback failed: $e';
            setSheetState(() {});
          }
        }
      }();
    }
    return const Center(child: CircularProgressIndicator());
  }

  /// Opens the current vault video in a fullscreen dark route, reusing the
  /// same [VideoPlayerController] so playback continues seamlessly.
  void _showVaultVideoFullscreen(VideoPlayerController ctrl) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (routeContext) => Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            children: [
              Center(
                child: AspectRatio(
                  aspectRatio: ctrl.value.aspectRatio > 0
                      ? ctrl.value.aspectRatio
                      : 16 / 9,
                  child: VideoPlayer(ctrl),
                ),
              ),
              SafeArea(
                child: Align(
                  alignment: Alignment.topLeft,
                  child: IconButton(
                    icon: const Icon(Icons.fullscreen_exit, color: Colors.white),
                    tooltip: 'Exit fullscreen',
                    onPressed: () => Navigator.of(routeContext).pop(),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        icon: Icon(
                          ctrl.value.isPlaying
                              ? Icons.pause_circle_outline
                              : Icons.play_circle_outline,
                          size: 40,
                          color: Colors.white,
                        ),
                        onPressed: () {
                          ctrl.value.isPlaying ? ctrl.pause() : ctrl.play();
                        },
                      ),
                      IconButton(
                        icon: Icon(
                          ctrl.value.volume > 0
                              ? Icons.volume_up_outlined
                              : Icons.volume_off_outlined,
                          size: 26,
                          color: Colors.white,
                        ),
                        onPressed: () {
                          ctrl.setVolume(ctrl.value.volume > 0 ? 0 : 1);
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _downloadVaultFile(Map<String, dynamic> item, Uint8List bytes) async {
    await _shareImage(
      bytes,
      item['name'] as String? ?? 'vault_file',
      item['mime'] as String? ?? 'application/octet-stream',
    );
  }

  // ------------------------------------------------------------------ vault

  /// Category used by the vault tabs. 'all' keeps the unfiltered list.
  static const List<String> _vaultTabs = ['all', 'image', 'video', 'audio', 'doc'];

  static String _vaultCategory(String mime, String name) {
    final m = mime.toLowerCase();
    final ext = name.contains('.') ? name.substring(name.lastIndexOf('.') + 1).toLowerCase() : '';
    if (m.startsWith('image/') ||
        const ['jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic'].contains(ext)) {
      return 'image';
    }
    if (m.startsWith('video/') || const ['mp4', 'mkv', 'mov', 'avi', 'webm', '3gp'].contains(ext)) {
      return 'video';
    }
    if (m.startsWith('audio/') || const ['mp3', 'wav', 'm4a', 'aac', 'ogg', 'flac', 'amr'].contains(ext)) {
      return 'audio';
    }
    return 'doc';
  }

  IconData _vaultIcon(String category) => switch (category) {
        'image' => Icons.image_outlined,
        'video' => Icons.videocam_outlined,
        'audio' => Icons.graphic_eq_outlined,
        _ => Icons.insert_drive_file_outlined,
      };

  Uint8List? _decodedVaultBytes(Map<String, dynamic> item) {
    final b64 = item['content_base64'] as String?;
    if (b64 == null || b64.isEmpty) return null;
    final key = (item['checksum'] as String?) ?? '${item['name']}_${b64.length}';
    return _vaultBytesCache.putIfAbsent(key, () => base64Decode(b64));
  }

  /// Requests the full content of a file that was too large to inline. Sends a
  /// `vault_file` command and polls it; when it completes the decoded bytes are
  /// cached and the UI rebuilds.
  Future<void> _loadVaultFile(Map<String, dynamic> item) async {
    final checksum = item['checksum'] as String? ?? '';
    final key = checksum.isNotEmpty ? checksum : '${item['name']}_fetch';
    if (_loadingVault.contains(key) || _fetchingVault.containsKey(key)) return;
    _loadingVault.add(key);
    try {
      final id = await widget.api.createCommand(
        deviceId: widget.deviceId,
        type: 'vault_file',
        params: {
          'name': item['name'] ?? '',
          if (checksum.isNotEmpty) 'checksum': checksum,
        },
      );
      if (!mounted) return;
      setState(() {});
      _fetchingVault[key] = id;
      _vaultFetchTimer ??= Timer.periodic(
        const Duration(milliseconds: 1500),
        (_) => _pollVaultFetches(),
      );
    } catch (err) {
      _loadingVault.remove(key);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not request file: $err')),
      );
    }
  }

  /// Polls any in-flight per-file fetch commands and caches finished results.
  Future<void> _pollVaultFetches() async {
    if (_fetchingVault.isEmpty) return;
    for (final entry in _fetchingVault.entries.toList()) {
      try {
        final cmd = await widget.api.getCommand(entry.value);
        if (cmd == null || !mounted) return;
        if (cmd.isPending) continue;
        _fetchingVault.remove(entry.key);
        final content = cmd.result?['content_base64'] as String?;
        if (cmd.status == 'done' && content != null && content.isNotEmpty) {
          setState(() {
            _vaultBytesCache[entry.key] = base64Decode(content);
            _loadingVault.remove(entry.key);
          });
        } else {
          setState(() => _loadingVault.remove(entry.key));
          if (cmd.status == 'failed' || cmd.error?.isNotEmpty == true) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(cmd.error ?? 'File could not be loaded.')),
            );
          }
        }
      } catch (_) {
        // Network hiccup — retried on the next poll tick.
      }
    }
    if (_fetchingVault.isEmpty) {
      _vaultFetchTimer?.cancel();
      _vaultFetchTimer = null;
    }
  }

  /// Fetches missing bytes for [item], returning them when they are ready.
  /// When absent, kicks off a background `vault_file` fetch so the tile shows
  /// a spinner until the content lands in the cache.
  Uint8List? _ensureVaultBytes(Map<String, dynamic> item) {
    final bytes = _decodedVaultBytes(item);
    if (bytes != null) return bytes;
    final checksum = item['checksum'] as String? ?? '';
    final key = checksum.isNotEmpty ? checksum : '${item['name']}_fetch';
    if (!_loadingVault.contains(key) && !_fetchingVault.containsKey(key)) {
      // Schedule (not await) — the caller is inside a build path.
      Future<void>.microtask(() => _loadVaultFile(item));
    }
    return null;
  }

  /// Writes [bytes] to a temporary file and opens the system share sheet so the
  /// admin can save or send it — this is the "download" action for captured
  /// screenshots and vault files.
  Future<void> _shareImage(Uint8List bytes, String name, String mime) async {
    try {
      final dir = await Directory.systemTemp.createTemp('aegis_share_');
      final safeName = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final file = File('${dir.path}/$safeName');
      await file.writeAsBytes(bytes);
      final box = mounted ? context.findRenderObject() as RenderBox? : null;
      final origin = box != null && box.hasSize
          ? (box.localToGlobal(Offset.zero) & box.size)
          : const Rect.fromLTWH(0, 0, 1, 1);
      await Share.shareXFiles(
        [XFile(file.path, mimeType: mime)],
        sharePositionOrigin: origin,
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not share the file.')),
        );
      }
    }
  }

  String _callType(dynamic raw) {
    return switch (raw) {
      1 => 'Incoming',
      2 => 'Outgoing',
      3 => 'Missed',
      4 => 'Voicemail',
      5 => 'Rejected',
      6 => 'Blocked',
      _ => 'Call',
    };
  }

  /// Result card for the `show_message` command.
  Widget _messageCard(BuildContext context, Map<String, dynamic> result) {
    final shown = result['shown'] as String? ?? 'none';
    final message = result['message'] as String? ?? '';
    final seconds = result['duration_seconds'];
    final position = result['position'] as String? ?? 'top';
    return AdminSectionCard(
      title: 'Screen Message',
      eyebrow: 'MESSAGE',
      accentBorder: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (shown == 'none')
            const AdminBannerNote(
              message: 'The device could not display the message.',
              tone: AdminTone.warning,
              icon: Icons.warning_amber_rounded,
            )
          else ...[
            AdminBannerNote(
              message: shown == 'overlay'
                  ? 'Shown as a silent overlay (no app icon).'
                  : 'Shown as a heads-up notification.',
              tone: AdminTone.success,
              icon: Icons.mark_chat_read_outlined,
            ),
            const SizedBox(height: 14),
            Text(
              message,
              style: const TextStyle(
                color: AdminPalette.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Position: $position · Duration: ${seconds ?? 6}s',
              style: AdminMono.code(
                context,
                color: AdminPalette.textMuted,
                size: 11.5,
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Result card for the `set_wallpaper` command, with a preview when the
  /// request included the image bytes.
  Widget _wallpaperCard(BuildContext context, Map<String, dynamic> result) {
    final set = result['set'] == true;
    final width = result['width'];
    final height = result['height'];
    final scope = result['scope'] as String? ?? 'both';
    final bytes = _cachedBase64(
      'wallpaper_${_command.id}',
      _command.params['image_base64'] as String?,
    );
    return AdminSectionCard(
      title: 'Set Wallpaper',
      eyebrow: 'WALLPAPER',
      accentBorder: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AdminBannerNote(
            message: set
                ? 'Wallpaper applied on the device (scope: $scope).'
                : 'Wallpaper was not applied.',
            tone: set ? AdminTone.success : AdminTone.warning,
            icon: set ? Icons.check_circle_outline : Icons.error_outline,
          ),
          if (width != null && height != null) ...[
            const SizedBox(height: 8),
            Text(
              '$width × $height px',
              style: AdminMono.code(
                context,
                color: AdminPalette.textMuted,
                size: 11.5,
              ),
            ),
          ],
          if (bytes != null) ...[
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(AdminPalette.radiusMd),
              child: Image.memory(bytes, fit: BoxFit.cover, cacheWidth: 480),
            ),
          ],
        ],
      ),
    );
  }

  String _dateFromMs(dynamic raw) {
    if (raw == null) return '';
    final ms = raw is num ? raw.toInt() : int.tryParse('$raw') ?? 0;
    if (ms <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
  }
}
