import 'dart:io';

import 'package:flutter/services.dart';

class StagedMediaItem {
  const StagedMediaItem({
    required this.tempPath,
    required this.displayName,
    required this.sourceUri,
    required this.mimeType,
  });

  final String tempPath;
  final String displayName;
  final String sourceUri;
  final String mimeType;
}

class DeleteOriginalsResult {
  const DeleteOriginalsResult({
    required this.deletedCount,
    required this.failedCount,
    required this.cancelled,
  });

  final int deletedCount;
  final int failedCount;
  final bool cancelled;
}

class StagedBackupFolder {
  const StagedBackupFolder({
    required this.dirPath,
    required this.hasManifest,
    required this.fileCount,
  });

  final String dirPath;
  final bool hasManifest;
  final int fileCount;
}

class VaultBackupSyncFile {
  const VaultBackupSyncFile({
    required this.name,
    required this.localPath,
    this.mimeType = 'application/vnd.aegis.vault',
  });

  final String name;
  final String localPath;
  final String mimeType;

  Map<String, String> toMap() => {
        'name': name,
        'localPath': localPath,
        'mimeType': mimeType,
      };
}

/// Bridge to Android MediaStore / Photo Picker / SAF so the Vault can:
/// - pick media from the system Gallery and retain deletable URIs,
/// - remove original gallery files AFTER verified encryption, and
/// - persist & restore encrypted vault backups across app reinstalls.
class VaultMediaChannel {
  static const _channel = MethodChannel('aegis/vault_media');

  static bool get isSupported => Platform.isAndroid;

  static Future<bool> hasAllFilesAccess() async {
    if (!isSupported) return true;
    try {
      return await _channel.invokeMethod<bool>('hasAllFilesAccess') ?? false;
    } on MissingPluginException {
      return true;
    }
  }

  static Future<bool> requestAllFilesAccess() async {
    if (!isSupported) return true;
    try {
      return await _channel.invokeMethod<bool>('requestAllFilesAccess') ?? false;
    } on MissingPluginException {
      return true;
    }
  }

  static Future<List<StagedMediaItem>> pickAndStage(String kind) async {
    if (!isSupported) return const [];
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'pickAndStage',
        {'kind': kind},
      );
      if (raw == null) return const [];
      return raw
          .whereType<Map<dynamic, dynamic>>()
          .map(
            (m) => StagedMediaItem(
              tempPath: (m['tempPath'] ?? '').toString(),
              displayName: (m['displayName'] ?? 'file').toString(),
              sourceUri: (m['sourceUri'] ?? '').toString(),
              mimeType: (m['mimeType'] ?? '').toString(),
            ),
          )
          .where((item) => item.tempPath.isNotEmpty)
          .toList();
    } on MissingPluginException {
      return const [];
    }
  }

  static Future<DeleteOriginalsResult> deleteOriginals(
    List<String> sourceUris,
  ) async {
    final clean = sourceUris.where((u) => u.isNotEmpty).toList();
    if (!isSupported || clean.isEmpty) {
      return const DeleteOriginalsResult(
        deletedCount: 0,
        failedCount: 0,
        cancelled: false,
      );
    }
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'deleteOriginals',
        {'uris': clean},
      );
      return DeleteOriginalsResult(
        deletedCount: (raw?['deletedCount'] as num?)?.toInt() ?? 0,
        failedCount: (raw?['failedCount'] as num?)?.toInt() ?? 0,
        cancelled: (raw?['cancelled'] as bool?) ?? false,
      );
    } on MissingPluginException {
      return const DeleteOriginalsResult(
        deletedCount: 0,
        failedCount: 0,
        cancelled: false,
      );
    }
  }

  static Future<void> cleanupPaths(List<String> paths) async {
    if (paths.isEmpty) return;
    if (!isSupported) {
      for (final p in paths) {
        final f = File(p);
        if (await f.exists()) await f.delete();
      }
      return;
    }
    try {
      await _channel.invokeMethod<void>('cleanupPaths', {'paths': paths});
    } on MissingPluginException {
      // Ignore under unit/widget tests.
    }
  }

  static Future<String?> pickBackupFolder() async {
    if (!isSupported) return null;
    try {
      return await _channel.invokeMethod<String>('pickBackupFolder');
    } on MissingPluginException {
      return null;
    }
  }

  static Future<bool> hasTreePermission(String treeUri) async {
    if (!isSupported || treeUri.isEmpty) return false;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'hasTreePermission',
        {'treeUri': treeUri},
      );
      return ok ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<int> syncToBackupTree({
    required String treeUri,
    required List<VaultBackupSyncFile> upsert,
    List<String> deleteNames = const [],
  }) async {
    if (!isSupported || treeUri.isEmpty) return 0;
    final synced = await _channel.invokeMethod<int>(
      'syncToBackupTree',
      {
        'treeUri': treeUri,
        'upsert': upsert.map((e) => e.toMap()).toList(),
        'deleteNames': deleteNames,
      },
    );
    return synced ?? 0;
  }

  static Future<StagedBackupFolder?> stageBackupFromTree(
    String treeUri,
  ) async {
    if (!isSupported || treeUri.isEmpty) return null;
    final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'stageBackupFromTree',
      {'treeUri': treeUri},
    );
    if (raw == null) return null;
    return StagedBackupFolder(
      dirPath: (raw['dirPath'] ?? '').toString(),
      hasManifest: (raw['hasManifest'] as bool?) ?? false,
      fileCount: (raw['fileCount'] as num?)?.toInt() ?? 0,
    );
  }

  static Future<Uint8List?> generateThumbnail({
    required String path,
    required bool isVideo,
    int maxDim = 360,
  }) async {
    if (!isSupported || path.isEmpty) return null;
    try {
      return await _channel.invokeMethod<Uint8List>('generateThumbnail', {
        'path': path,
        'isVideo': isVideo,
        'maxDim': maxDim,
      });
    } on MissingPluginException {
      return null;
    }
  }

  static Future<void> playTempVideo({
    required String path,
    required String title,
  }) async {
    if (!isSupported || path.isEmpty) return;
    await _channel.invokeMethod<void>('playTempVideo', {
      'path': path,
      'title': title,
    });
  }

  static Future<int> saveBatchToGallery(
    List<Map<String, String>> items,
  ) async {
    if (!isSupported || items.isEmpty) return 0;
    final count = await _channel.invokeMethod<int>('saveBatchToGallery', {
      'items': items,
    });
    return count ?? 0;
  }

  static Future<int> exportBatchToTree({
    required String treeUri,
    required List<Map<String, String>> items,
  }) async {
    if (!isSupported || treeUri.isEmpty || items.isEmpty) return 0;
    final count = await _channel.invokeMethod<int>('exportBatchToTree', {
      'treeUri': treeUri,
      'items': items,
    });
    return count ?? 0;
  }
}
