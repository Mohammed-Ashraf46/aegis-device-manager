import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:device_app/data/vault_crypto.dart';
import 'package:device_app/data/vault_key_manager.dart';
import 'package:device_app/data/vault_repository.dart';
import 'package:device_app/local_db.dart';

void main() {
  test('VaultKeyManager initializes and unlocks in background isolate', () async {
    final store = InMemoryKeyValueStore();
    final manager = VaultKeyManager(store, iterations: 1000);

    expect(await manager.isInitialized, isFalse);
    await manager.initialize('123456');
    expect(await manager.isInitialized, isTrue);

    final unlocked = await manager.unlock('123456');
    expect(unlocked, isNotNull);

    final wrong = await manager.unlock('000000');
    expect(wrong, isNull);
  });

  test('VaultCrypto seals and opens both small and isolate-sized payloads', () async {
    final store = InMemoryKeyValueStore();
    final manager = VaultKeyManager(store, iterations: 1000);
    await manager.initialize('654321');
    final key = (await manager.unlock('654321'))!;

    final crypto = VaultCrypto();

    // Small payload (< 32 KB)
    final small = Uint8List.fromList([1, 2, 3, 4, 5]);
    final sealedSmall = await crypto.seal(plaintext: small, key: key);
    expect(await crypto.open(container: sealedSmall, key: key), small);

    // Large payload (>= 32 KB, offloaded via Isolate.run)
    final large = Uint8List.fromList(List<int>.generate(40 * 1024, (i) => i % 251));
    final sealedLarge = await crypto.seal(plaintext: large, key: key);
    expect(await crypto.open(container: sealedLarge, key: key), large);

    // Tamper check
    final tampered = Uint8List.fromList(sealedLarge);
    tampered[tampered.length - 1] ^= 0xFF;
    await expectLater(
      crypto.open(container: tampered, key: key),
      throwsA(isA<VaultAuthException>()),
    );
  });

  test('VaultKeyManager exports & restores wrapped key bundle across fresh store', () async {
    final originalStore = InMemoryKeyValueStore();
    final originalManager = VaultKeyManager(originalStore, iterations: 1500);
    await originalManager.initialize('246810');
    final bundle = await originalManager.exportWrappedKeyBundle();
    expect(bundle, isNotNull);

    final freshStore = InMemoryKeyValueStore();
    final freshManager = VaultKeyManager(freshStore, iterations: 120000);

    // Wrong PIN must not initialize or unlock.
    expect(await freshManager.importWrappedKeyBundle(bundle!, pin: '111111'), isNull);
    expect(await freshManager.isInitialized, isFalse);

    // Correct PIN restores using the bundle's kdfIterations.
    final restoredKey =
        await freshManager.importWrappedKeyBundle(bundle, pin: '246810');
    expect(restoredKey, isNotNull);
    expect(await freshManager.isInitialized, isTrue);
    expect(await freshManager.unlock('246810'), isNotNull);
  });

  test('VaultRepository verifies imports on disk and restores staged backup', () async {
    final root = await Directory.systemTemp.createTemp('vault_backup_test_');
    final srcVaultDir = Directory(p.join(root.path, 'src_vault'));
    final stagedDir = Directory(p.join(root.path, 'staged'));
    final dstVaultDir = Directory(p.join(root.path, 'dst_vault'));
    await stagedDir.create(recursive: true);

    final srcDb = LocalDatabase.memory();
    try {
      final km1 = VaultKeyManager(InMemoryKeyValueStore(), iterations: 1000);
      await km1.initialize('135790');
      final key1 = (await km1.unlock('135790'))!;
      final bundle = (await km1.exportWrappedKeyBundle())!;

      final srcRepo = VaultRepository(db: srcDb, vaultDir: srcVaultDir);
      final payload = Uint8List.fromList(List<int>.generate(1024, (i) => i % 97));
      final entry = await srcRepo.importBytes(
        payload,
        displayName: 'photo.jpg',
        key: key1,
      );
      expect(await srcRepo.verifyEntry(entry, key1), isTrue);

      final manifest = await srcRepo.buildBackupManifest(keyBundle: bundle);
      await srcRepo
          .containerFile(entry)
          .copy(p.join(stagedDir.path, entry.relativePath));
      await srcDb.close();

      final dstDb = LocalDatabase.memory();
      try {
        final km2 = VaultKeyManager(InMemoryKeyValueStore(), iterations: 1000);
        final key2 = (await km2.importWrappedKeyBundle(
          manifest['keyBundle'] as Map<String, dynamic>,
          pin: '135790',
        ))!;
        final dstRepo = VaultRepository(db: dstDb, vaultDir: dstVaultDir);
        final count = await dstRepo.restoreFromStagedDir(
          stagedDir: stagedDir,
          entriesJson: manifest['entries'] as List<dynamic>,
          key: key2,
        );
        expect(count, 1);

        final restoredEntries = await dstRepo.listEntries();
        expect(restoredEntries.length, 1);
        expect(restoredEntries.first.displayName, 'photo.jpg');
        expect(await dstRepo.readEntry(restoredEntries.first, key2), payload);
      } finally {
        await dstDb.close();
      }
    } finally {
      await srcDb.close();
      if (await root.exists()) await root.delete(recursive: true);
    }
  });

  test('VaultCrypto v2 streams multi-chunk files with constant-RAM progress and tamper checks', () async {
    final root = await Directory.systemTemp.createTemp('vault_stream_test_');
    final db = LocalDatabase.memory();
    try {
      final km = VaultKeyManager(InMemoryKeyValueStore(), iterations: 1000);
      await km.initialize('987654');
      final key = (await km.unlock('987654'))!;

      final cryptoEngine = VaultCrypto();
      final srcFile = File(p.join(root.path, 'large_sample.mp4'));
      final dstFile = File(p.join(root.path, 'restored_sample.mp4'));

      // 1.3 MiB sample with 256 KiB chunks => 6 chunks cleanly.
      final original = Uint8List.fromList(
        List<int>.generate(1300 * 1024, (i) => (i * 31) & 0xFF),
      );
      await srcFile.writeAsBytes(original, flush: true);

      final container = File(p.join(root.path, 'sealed.aegv'));
      final progressValues = <double>[];
      final digest = await cryptoEngine.sealFile(
        source: srcFile,
        destination: container,
        key: key,
        chunkSize: 256 * 1024,
        onProgress: progressValues.add,
      );

      expect(progressValues, isNotEmpty);
      expect(progressValues.last, closeTo(1.0, 0.001));
      expect(
        await cryptoEngine.verifyFile(
          containerFile: container,
          key: key,
          expectedChecksum: digest,
        ),
        isTrue,
      );

      final outDigest = await cryptoEngine.openFileToPath(
        containerFile: container,
        destination: dstFile,
        key: key,
      );
      expect(outDigest, digest);
      expect(await dstFile.readAsBytes(), original);

      // Tampering a ciphertext byte inside v2 container must fail verification.
      final corrupted = await container.readAsBytes();
      corrupted[corrupted.length - 10] ^= 0x55;
      await container.writeAsBytes(corrupted, flush: true);
      expect(
        await cryptoEngine.verifyFile(
          containerFile: container,
          key: key,
          expectedChecksum: digest,
        ),
        isFalse,
      );

      // Empty file + encrypted thumbnail lifecycle check via VaultRepository.
      final emptyFile = File(p.join(root.path, 'empty.txt'));
      await emptyFile.writeAsBytes(const [], flush: true);
      final repo = VaultRepository(db: db, vaultDir: Directory(p.join(root.path, 'vault')));
      final thumbSample = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]);
      final entry = await repo.importFile(
        emptyFile,
        key: key,
        thumbnailBytes: thumbSample,
      );
      expect(await repo.verifyEntry(entry, key), isTrue);
      expect(await repo.readThumbnailBytes(entry, key), thumbSample);
      await repo.deleteEntry(entry);
      expect(await repo.thumbnailFile(entry).exists(), isFalse);
    } finally {
      await db.close();
      if (await root.exists()) await root.delete(recursive: true);
    }
  });
}
