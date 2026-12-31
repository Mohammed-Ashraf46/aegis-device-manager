import 'dart:io';

import 'package:admin_app/core/app_updater.dart';
import 'package:admin_app/theme/admin_theme.dart';
import 'package:admin_app/widgets/update_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppUpdater version parsing & comparison', () {
    test('parses tag with explicit +buildNumber', () {
      final parsed = AppUpdater.parseTagVersion('v0.3.0+5');
      expect(parsed, isNotNull);
      expect(parsed!.versionName, '0.3.0');
      expect(parsed.buildNumber, 5);
    });

    test('parses prefixed tag without +buildNumber', () {
      final parsed = AppUpdater.parseTagVersion('admin-v1.2.4');
      expect(parsed, isNotNull);
      expect(parsed!.versionName, '1.2.4');
      expect(parsed.buildNumber, 10204);
    });

    test('detects newer semver or higher build number', () {
      const current = AppVersionInfo(
        versionName: '0.2.0',
        buildNumber: 2,
        platform: 'android',
        packageName: 'com.aegis.admin_app',
      );

      expect(
        AppUpdater.isNewerVersion(
          const AppReleaseInfo(
            versionName: '0.3.0',
            buildNumber: 3,
            downloadUrl: 'https://example.test/app.apk',
            releaseNotes: 'New',
            mandatory: false,
            source: 'github',
          ),
          current,
        ),
        isTrue,
      );

      expect(
        AppUpdater.isNewerVersion(
          const AppReleaseInfo(
            versionName: '0.2.0',
            buildNumber: 3,
            downloadUrl: 'https://example.test/app.apk',
            releaseNotes: 'Patch build',
            mandatory: false,
            source: 'supabase',
          ),
          current,
        ),
        isTrue,
      );

      expect(
        AppUpdater.isNewerVersion(
          const AppReleaseInfo(
            versionName: '0.2.0',
            buildNumber: 2,
            downloadUrl: 'https://example.test/app.apk',
            releaseNotes: 'Same',
            mandatory: false,
            source: 'supabase',
          ),
          current,
        ),
        isFalse,
      );
    });
  });

  testWidgets('showAppUpdateDialog displays release info and changelog', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AegisAdminTheme.build(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showAppUpdateDialog(
                  context,
                  release: const AppReleaseInfo(
                    versionName: '0.3.0',
                    buildNumber: 3,
                    downloadUrl: 'https://example.test/Aegis-Admin.apk',
                    releaseNotes: '- Added iOS support\n- Added OTA updater',
                    mandatory: true,
                    fileSizeBytes: 52428800,
                    source: 'github',
                  ),
                  current: const AppVersionInfo(
                    versionName: '0.2.0',
                    buildNumber: 2,
                    platform: 'android',
                    packageName: 'com.aegis.admin_app',
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('Update Available · v0.3.0'), findsOneWidget);
    expect(find.text('REQUIRED'), findsOneWidget);
    expect(find.textContaining('Added iOS support'), findsOneWidget);
    expect(find.text('Later'), findsNothing);
    expect(
      find.text(Platform.isAndroid ? 'Download & Install' : 'Open Update'),
      findsOneWidget,
    );
  });
}
