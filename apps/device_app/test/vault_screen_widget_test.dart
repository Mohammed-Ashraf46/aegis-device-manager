import 'dart:io';
import 'dart:typed_data';

import 'package:device_app/core/device_theme.dart';
import 'package:device_app/data/vault_key_manager.dart';
import 'package:device_app/data/vault_repository.dart';
import 'package:device_app/features/vault/vault_screen.dart';
import 'package:device_app/local_db.dart';
import 'package:device_app/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// Valid 1x1 transparent PNG so Image.memory decodes cleanly in widget tests.
final Uint8List _kTinyPng = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

void main() {
  testWidgets(
    'VaultScreen shows add button, view modes, selection, and restore sheet cleanly',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      late Directory root;
      late LocalDatabase db;
      late InMemoryKeyValueStore store;
      late VaultKeyManager km;
      late dynamic key;
      late VaultRepository repo;

      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('vault_widget_test_');
        db = LocalDatabase.memory();
        store = InMemoryKeyValueStore();
        km = VaultKeyManager(store, iterations: 1000);
        await km.initialize('123456');
        key = (await km.unlock('123456'))!;
        repo = VaultRepository(db: db, vaultDir: root);

        await repo.importBytes(
          _kTinyPng,
          displayName: 'sample_photo.png',
          key: key,
          thumbnailBytes: _kTinyPng,
        );
        await repo.importBytes(
          Uint8List.fromList([0x00, 0x00, 0x00, 0x18]),
          displayName: 'sample_clip.mp4',
          key: key,
          thumbnailBytes: _kTinyPng,
        );
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            keyStoreProvider.overrideWithValue(store),
            keyManagerProvider.overrideWithValue(km),
            vaultRepositoryProvider.overrideWith((_) async => repo),
            vaultKeyProvider.overrideWith((_) => key),
          ],
          child: MaterialApp(
            theme: DeviceTheme.light(),
            home: const Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(body: VaultScreen()),
            ),
          ),
        ),
      );

      // Let async Drift/File reads complete in the real async zone.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pump();

      // Add & Restore buttons must both be visible and laid out without overflow.
      expect(find.byKey(const Key('vault-add-button')), findsOneWidget);
      expect(find.byKey(const Key('vault-restore-all-button')), findsOneWidget);

      // Tapping Add opens the media source bottom sheet cleanly.
      await tester.tap(find.byKey(const Key('vault-add-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('صور من المعرض'), findsOneWidget);
      expect(find.text('فيديو من المعرض'), findsOneWidget);
      await tester.tapAt(const Offset(20, 20));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      // Switch through Large and List views cleanly.
      await tester.tap(find.byIcon(Icons.view_agenda_outlined));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await tester.pump();
      expect(find.text('sample_clip.mp4'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('sample_photo.png'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('sample_photo.png'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.view_list_rounded));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await tester.pump();
      expect(find.text('sample_clip.mp4'), findsOneWidget);

      // Enter selection mode, select all, and tap batch restore.
      await tester.tap(find.byIcon(Icons.checklist_rounded));
      await tester.pump();
      expect(find.byKey(const Key('vault-batch-restore-button')), findsOneWidget);

      await tester.tap(find.text('تحديد الكل'));
      await tester.pump();
      expect(find.text('استرجاع (2)'), findsOneWidget);

      await tester.tap(find.byKey(const Key('vault-batch-restore-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('استرجاع 2 ملفات'), findsOneWidget);
      expect(find.text('بدء الاسترجاع'), findsOneWidget);

      await tester.tap(find.text('إلغاء'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() async {
        await db.close();
        try {
          if (await root.exists()) await root.delete(recursive: true);
        } catch (_) {}
      });
    },
  );
}
