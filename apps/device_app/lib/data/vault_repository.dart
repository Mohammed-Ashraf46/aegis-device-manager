/// Local encrypted vault: encrypted containers live on disk, metadata lives in
/// Drift, and nothing is decrypted until the vault is unlocked.
library;

import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../local_db.dart';
import 'vault_crypto.dart';

class VaultEntry {
  const VaultEntry({
    required this.id,
    required this.displayName,
    required this.sizeBytes,
    required this.checksum,
    required this.importedAt,
    required this.relativePath,
  });

  final String id;
  final String displayName;
  final int sizeBytes;
  final String checksum;
  final DateTime importedAt;
  final String relativePath;
}

class VaultRepository {
  VaultRepository({
    required LocalDatabase db,
    required Directory vaultDir,
    VaultCrypto? crypto,
  })  : _db = db,
        _dir = vaultDir,
        _crypto = crypto ?? VaultCrypto();

  final LocalDatabase _db;
  final Directory _dir;
  final VaultCrypto _crypto;
  final Uuid _uuid = const Uuid();

  Directory get vaultDir => _dir;

  File containerFile(VaultEntry entry) =>
      File(p.join(_dir.path, entry.relativePath));

  Directory get thumbsDir => Directory(p.join(_dir.path, 'thumbs'));

  File thumbnailFile(VaultEntry entry) =>
      File(p.join(thumbsDir.path, '${entry.id}.aegvt'));

  Future<void> ensureDir() async {
    if (!await _dir.exists()) await _dir.create(recursive: true);
    if (!await thumbsDir.exists()) await thumbsDir.create(recursive: true);
  }

  Future<List<VaultEntry>> listEntries() async {
    final rows = await (_db.select(_db.vaultFiles)
          ..orderBy([(t) => OrderingTerm.desc(t.importedAt)]))
        .get();
    return rows
        .map((r) => VaultEntry(
              id: r.id,
              displayName: r.displayName,
              sizeBytes: r.sizeBytes,
              checksum: r.checksum,
              importedAt: r.importedAt,
              relativePath: r.relativePath,
            ))
        .toList();
  }

  /// Streams [source] into a chunked v2 `.aegv` container using constant RAM,
  /// optionally seals [thumbnailBytes] into an encrypted thumbnail cache,
  /// verifies the on-disk container, and records metadata in Drift.
  Future<VaultEntry> importFile(
    File source, {
    required SecretKey key,
    String? displayName,
    Uint8List? thumbnailBytes,
    void Function(double progress)? onProgress,
  }) async {
    await ensureDir();
    final id = _uuid.v4();
    final relativePath = '$id.aegv';
    final name = displayName ?? p.basename(source.path);
    final sizeBytes = await source.length();
    final target = File(p.join(_dir.path, relativePath));
    final thumbTarget = File(p.join(thumbsDir.path, '$id.aegvt'));

    try {
      final checksum = await _crypto.sealFile(
        source: source,
        destination: target,
        key: key,
        onProgress: onProgress,
      );

      final verified = await _crypto.verifyFile(
        containerFile: target,
        key: key,
        expectedChecksum: checksum,
      );
      if (!verified) {
        if (await target.exists()) await target.delete();
        throw StateError('Vault container integrity verification failed');
      }

      if (thumbnailBytes != null && thumbnailBytes.isNotEmpty) {
        final sealedThumb = await _crypto.seal(
          plaintext: thumbnailBytes,
          key: key,
        );
        await thumbTarget.writeAsBytes(sealedThumb, flush: true);
      }

      final entry = VaultEntry(
        id: id,
        displayName: name,
        sizeBytes: sizeBytes,
        checksum: checksum,
        importedAt: DateTime.now(),
        relativePath: relativePath,
      );
      await _db.into(_db.vaultFiles).insert(VaultFilesCompanion.insert(
            id: id,
            displayName: name,
            sizeBytes: sizeBytes,
            checksum: checksum,
            importedAt: entry.importedAt,
            relativePath: relativePath,
          ));
      return entry;
    } catch (_) {
      if (await target.exists()) await target.delete();
      if (await thumbTarget.exists()) await thumbTarget.delete();
      rethrow;
    }
  }

  Future<VaultEntry> importBytes(
    Uint8List plaintext, {
    required String displayName,
    required SecretKey key,
    Uint8List? thumbnailBytes,
  }) async {
    await ensureDir();
    final id = _uuid.v4();
    final relativePath = '$id.aegv';
    final sealed = await _crypto.seal(plaintext: plaintext, key: key);
    final checksum = crypto.sha256.convert(plaintext).toString();
    final target = File(p.join(_dir.path, relativePath));
    await target.writeAsBytes(sealed, flush: true);

    final verified = await _crypto.verifyFile(
      containerFile: target,
      key: key,
      expectedChecksum: checksum,
    );
    if (!verified) {
      if (await target.exists()) await target.delete();
      throw StateError('Vault container integrity verification failed');
    }

    if (thumbnailBytes != null && thumbnailBytes.isNotEmpty) {
      final thumbTarget = File(p.join(thumbsDir.path, '$id.aegvt'));
      final sealedThumb = await _crypto.seal(
        plaintext: thumbnailBytes,
        key: key,
      );
      await thumbTarget.writeAsBytes(sealedThumb, flush: true);
    }

    final entry = VaultEntry(
      id: id,
      displayName: displayName,
      sizeBytes: plaintext.length,
      checksum: checksum,
      importedAt: DateTime.now(),
      relativePath: relativePath,
    );
    await _db.into(_db.vaultFiles).insert(VaultFilesCompanion.insert(
          id: id,
          displayName: displayName,
          sizeBytes: plaintext.length,
          checksum: checksum,
          importedAt: entry.importedAt,
          relativePath: relativePath,
        ));
    return entry;
  }

  /// Seals and saves a thumbnail for an existing entry (lazy backfill for
  /// older entries).
  Future<void> saveThumbnailBytes(
    VaultEntry entry, {
    required Uint8List thumbnailBytes,
    required SecretKey key,
  }) async {
    if (thumbnailBytes.isEmpty) return;
    await ensureDir();
    final sealed = await _crypto.seal(plaintext: thumbnailBytes, key: key);
    await thumbnailFile(entry).writeAsBytes(sealed, flush: true);
  }

  /// Reads the cached encrypted thumbnail for [entry], or null if missing.
  Future<Uint8List?> readThumbnailBytes(
    VaultEntry entry,
    SecretKey key,
  ) async {
    final file = thumbnailFile(entry);
    if (!await file.exists()) return null;
    try {
      final container = await file.readAsBytes();
      return await _crypto.open(container: container, key: key);
    } on VaultAuthException {
      return null;
    } on VaultFormatException {
      return null;
    }
  }

  /// Builds a portable JSON manifest referencing all encrypted `.aegv`
  /// containers alongside the PIN-wrapped key bundle.
  Future<Map<String, dynamic>> buildBackupManifest({
    required Map<String, dynamic> keyBundle,
  }) async {
    final entries = await listEntries();
    return {
      'format': 1,
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
      'keyBundle': keyBundle,
      'entries': entries
          .map((e) => {
                'id': e.id,
                'displayName': e.displayName,
                'sizeBytes': e.sizeBytes,
                'checksum': e.checksum,
                'importedAt': e.importedAt.toUtc().toIso8601String(),
                'relativePath': e.relativePath,
              })
          .toList(),
    };
  }

  /// Restores verified `.aegv` containers and SQLite metadata rows from a
  /// staged backup directory into the app's private vault directory.
  Future<int> restoreFromStagedDir({
    required Directory stagedDir,
    required List<dynamic> entriesJson,
    required SecretKey key,
  }) async {
    await ensureDir();
    final existingIds = (await listEntries()).map((e) => e.id).toSet();
    var restored = 0;

    for (final raw in entriesJson) {
      if (raw is! Map<String, dynamic>) continue;
      final id = raw['id'] as String?;
      final displayName = raw['displayName'] as String?;
      final sizeBytes = (raw['sizeBytes'] as num?)?.toInt();
      final checksum = raw['checksum'] as String?;
      final importedAtRaw = raw['importedAt'] as String?;
      final relPath = raw['relativePath'] as String?;
      if (id == null ||
          displayName == null ||
          sizeBytes == null ||
          checksum == null ||
          relPath == null ||
          existingIds.contains(id)) {
        continue;
      }

      var sourceFile = File(p.join(stagedDir.path, p.basename(relPath)));
      if (!await sourceFile.exists()) {
        sourceFile = File(p.join(stagedDir.path, '${p.basename(relPath)}.bin'));
      }
      if (!await sourceFile.exists()) continue;

      final valid = await _crypto.verifyFile(
        containerFile: sourceFile,
        key: key,
        expectedChecksum: checksum,
      );
      if (!valid) continue;

      final safeRel = '$id.aegv';
      final destFile = File(p.join(_dir.path, safeRel));
      await sourceFile.copy(destFile.path);

      final importedAt =
          DateTime.tryParse(importedAtRaw ?? '')?.toLocal() ?? DateTime.now();
      await _db.into(_db.vaultFiles).insert(VaultFilesCompanion.insert(
            id: id,
            displayName: displayName,
            sizeBytes: sizeBytes,
            checksum: checksum,
            importedAt: importedAt,
            relativePath: safeRel,
          ));
      existingIds.add(id);
      restored++;
    }

    return restored;
  }

  /// Decrypts a vault entry. Throws [VaultAuthException] if the container was
  /// tampered with, or [VaultFormatException] if it is not a vault container.
  Future<Uint8List> readEntry(VaultEntry entry, SecretKey key) async {
    final file = File(p.join(_dir.path, entry.relativePath));
    final bytes = await file.readAsBytes();
    return _crypto.open(container: bytes, key: key);
  }

  Future<void> exportEntry(
    VaultEntry entry,
    SecretKey key,
    File destination, {
    void Function(double progress)? onProgress,
  }) async {
    final container = File(p.join(_dir.path, entry.relativePath));
    await _crypto.openFileToPath(
      containerFile: container,
      destination: destination,
      key: key,
      onProgress: onProgress,
    );
  }

  Future<void> deleteEntry(VaultEntry entry) async {
    final file = File(p.join(_dir.path, entry.relativePath));
    if (await file.exists()) await file.delete();
    final thumb = thumbnailFile(entry);
    if (await thumb.exists()) await thumb.delete();
    await (_db.delete(_db.vaultFiles)..where((t) => t.id.equals(entry.id))).go();
  }

  /// Used by the "verify integrity" action: confirms the on-disk container
  /// still authenticates and matches the recorded checksum.
  Future<bool> verifyEntry(VaultEntry entry, SecretKey key) async {
    final file = File(p.join(_dir.path, entry.relativePath));
    if (!await file.exists()) return false;
    return _crypto.verifyFile(
      containerFile: file,
      key: key,
      expectedChecksum: entry.checksum,
    );
  }
}
