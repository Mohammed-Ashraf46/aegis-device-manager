/// Handles `vault_files` remote commands forwarded from the native SyncService.
///
/// The device app has no Supabase account, so command results are pushed with
/// the per-device session token. Vault entries are listed with their metadata
/// and — when the accessible vault key is available — the decrypted contents
/// are included inline (base64) so the admin console can browse and download
/// them without a separate storage round-trip.
library;

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'device_api.dart';
import 'vault_key_manager.dart';
import 'vault_repository.dart';

class VaultCommandHandler {
  VaultCommandHandler({
    required DeviceApi api,
    required VaultRepository repository,
    required VaultKeyManager keyManager,
    required KeyValueStore store,
  })  : _api = api,
        _repository = repository,
        _keyManager = keyManager,
        _store = store;

  static const MethodChannel _channel = MethodChannel('aegis/vault');

  /// Inline content caps: big enough to preview full photos in the admin app
  /// (most photos are 1–2 MB). A file above the per-file cap is fetched on
  /// demand with a `vault_file` command (single mode, higher cap).
  static const int _maxInlineBytes = 3500000;
  static const int _maxTotalInlineBytes = 5000000;
  static const int _maxSingleBytes = 12000000;

  final DeviceApi _api;
  final VaultRepository _repository;
  final VaultKeyManager _keyManager;
  final KeyValueStore _store;

  /// Registers the method-channel handler. Call once during app startup.
  void register() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'vaultCommand') {
        final args = (call.arguments as Map?)?.cast<String, dynamic>() ?? const {};
        await _handleVaultCommand(args);
      }
      return null;
    });
  }

  Future<void> _handleVaultCommand(Map<String, dynamic> args) async {
    final commandId = args['command_id'] as String?;
    if (commandId == null || commandId.isEmpty) return;

    final token = await _store.read('aegis.device.token');
    if (token == null || token.isEmpty) {
      await _api.pushCommandResult(
        token ?? '',
        commandId,
        'failed',
        error: 'Device is not enrolled yet — open the device app first.',
      );
      return;
    }

    try {
      final entries = await _repository.listEntries();
      final key = await _keyManager.readAccessibleKey();
      final params = (args['params'] as Map?)?.cast<String, dynamic>() ?? const {};
      final wantName = (params['name'] as String?) ?? '';
      final wantChecksum = (params['checksum'] as String?) ?? '';
      final singleMode = wantName.isNotEmpty || wantChecksum.isNotEmpty;

      final items = <Map<String, dynamic>>[];
      var totalBytes = 0;
      var inlineBytes = 0;
      for (final entry in entries) {
        if (singleMode) {
          final matchName = wantName.isEmpty || wantName == entry.displayName;
          final matchChecksum = wantChecksum.isEmpty || wantChecksum == entry.checksum;
          if (!(matchName && matchChecksum)) continue;
        }
        String? contentBase64;
        final maxFile = singleMode ? _maxSingleBytes : _maxInlineBytes;
        final maxTotal = singleMode ? _maxSingleBytes : _maxTotalInlineBytes;
        if (key != null &&
            entry.sizeBytes <= maxFile &&
            inlineBytes + entry.sizeBytes <= maxTotal) {
          try {
            final content = await _repository.readEntry(entry, key);
            contentBase64 = base64Encode(content);
            inlineBytes += content.length;
          } catch (_) {
            // Keep metadata even if this entry fails to decrypt.
          }
        }
        items.add({
          'name': entry.displayName,
          'size': entry.sizeBytes,
          'checksum': entry.checksum,
          'imported_at': entry.importedAt.toUtc().toIso8601String(),
          'mime': _mimeFromName(entry.displayName),
          'content_base64': contentBase64,
          'inline': contentBase64 != null,
        });
        totalBytes += entry.sizeBytes;
      }

      try {
        await _api.pushCommandResult(
          token,
          commandId,
          'done',
          result: {
            'items': items,
            'count': items.length,
            'total_bytes': totalBytes,
            'vault_ready': key != null,
            if (singleMode) 'single': true,
          },
        );
      } catch (pushErr) {
        // Fallback: retry with metadata-only so the command never gets stuck in RUNNING.
        final metaItems = items
            .map((m) => {
                  ...m,
                  'content_base64': null,
                  'inline': false,
                })
            .toList();
        try {
          await _api.pushCommandResult(
            token,
            commandId,
            'done',
            result: {
              'items': metaItems,
              'count': metaItems.length,
              'total_bytes': totalBytes,
              'vault_ready': key != null,
              'inline_omitted_error': pushErr.toString(),
            },
          );
        } catch (err2) {
          await _api.pushCommandResult(
            token,
            commandId,
            'failed',
            error: err2.toString(),
          );
        }
      }
    } catch (e) {
      await _api.pushCommandResult(
        token,
        commandId,
        'failed',
        error: e.toString(),
      );
    }
  }

  static String _mimeFromName(String name) {
    final ext = p.extension(name).toLowerCase();
    return switch (ext) {
      '.jpg' || '.jpeg' => 'image/jpeg',
      '.png' => 'image/png',
      '.gif' => 'image/gif',
      '.webp' => 'image/webp',
      '.bmp' => 'image/bmp',
      '.mp4' => 'video/mp4',
      '.mkv' => 'video/x-matroska',
      '.mp3' => 'audio/mpeg',
      '.wav' => 'audio/wav',
      '.m4a' => 'audio/mp4',
      '.ogg' => 'audio/ogg',
      '.pdf' => 'application/pdf',
      '.txt' => 'text/plain',
      '.json' => 'application/json',
      '.csv' => 'text/csv',
      _ => 'application/octet-stream',
    };
  }
}