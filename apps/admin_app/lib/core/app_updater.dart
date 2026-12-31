import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';

class AppVersionInfo {
  const AppVersionInfo({
    required this.versionName,
    required this.buildNumber,
    required this.platform,
    required this.packageName,
  });

  final String versionName;
  final int buildNumber;
  final String platform;
  final String packageName;
}

class AppReleaseInfo {
  const AppReleaseInfo({
    required this.versionName,
    required this.buildNumber,
    required this.downloadUrl,
    required this.releaseNotes,
    required this.mandatory,
    required this.source,
    this.fileSizeBytes,
    this.sha256,
  });

  final String versionName;
  final int buildNumber;
  final String downloadUrl;
  final String releaseNotes;
  final bool mandatory;
  final String source; // 'supabase' | 'github'
  final int? fileSizeBytes;
  final String? sha256;

  bool get isDirectApk => downloadUrl.toLowerCase().contains('.apk');
  bool get isDirectIpa => downloadUrl.toLowerCase().contains('.ipa');
  bool get isIosPlist =>
      downloadUrl.toLowerCase().startsWith('itms-services://') ||
      downloadUrl.toLowerCase().endsWith('.plist');

  String get iosInstallUri {
    if (downloadUrl.toLowerCase().startsWith('itms-services://')) {
      return downloadUrl;
    }
    if (downloadUrl.toLowerCase().endsWith('.plist')) {
      return 'itms-services://?action=download-manifest&url=${Uri.encodeComponent(downloadUrl)}';
    }
    return downloadUrl;
  }
}

class UpdateDownloadProgress {
  const UpdateDownloadProgress({
    required this.receivedBytes,
    this.totalBytes,
    this.filePath,
  });

  final int receivedBytes;
  final int? totalBytes;
  final String? filePath;

  double? get fraction =>
      totalBytes != null && totalBytes! > 0
          ? (receivedBytes / totalBytes!).clamp(0.0, 1.0)
          : null;

  bool get isDone => filePath != null;
}

/// Checks Supabase `app_releases` and GitHub Releases for newer builds of
/// `admin_app`, streams the update package with progress, verifies SHA-256 when
/// available, and triggers Android APK installation or iOS OTA/Safari handoff.
class AppUpdater {
  AppUpdater({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('aegis/updater');

  final MethodChannel _channel;

  Future<AppVersionInfo> getCurrentVersion() async {
    final fallbackPlatform = Platform.isIOS
        ? 'ios'
        : Platform.isAndroid
            ? 'android'
            : Platform.operatingSystem;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('getAppInfo');
      if (raw != null) {
        return AppVersionInfo(
          versionName: (raw['versionName'] as String?) ?? '0.2.0',
          buildNumber: (raw['buildNumber'] as num?)?.toInt() ?? 2,
          platform: (raw['platform'] as String?) ?? fallbackPlatform,
          packageName: (raw['packageName'] as String?) ?? 'com.aegis.admin_app',
        );
      }
    } on MissingPluginException {
      // Tests / desktop fallback
    } catch (_) {}
    return AppVersionInfo(
      versionName: '0.2.0',
      buildNumber: 2,
      platform: fallbackPlatform,
      packageName: 'com.aegis.admin_app',
    );
  }

  Future<AppReleaseInfo?> checkForUpdate({SupabaseClient? supabase}) async {
    final current = await getCurrentVersion();

    if (supabase != null) {
      final sbRelease = await _checkSupabase(supabase, current);
      if (sbRelease != null && isNewerVersion(sbRelease, current)) {
        return sbRelease;
      }
    }

    if (AdminConfig.githubRepo.trim().isNotEmpty) {
      final ghRelease = await _checkGitHub(current);
      if (ghRelease != null && isNewerVersion(ghRelease, current)) {
        return ghRelease;
      }
    }

    return null;
  }

  Future<AppReleaseInfo?> _checkSupabase(
    SupabaseClient client,
    AppVersionInfo current,
  ) async {
    try {
      final res = await client.rpc('get_latest_app_release', params: {
        'p_app_id': 'admin_app',
        'p_platform': current.platform,
      }).timeout(const Duration(seconds: 8));

      final rows = (res as List?)?.cast<Map<String, dynamic>>() ?? const [];
      if (rows.isEmpty) return null;
      final row = rows.first;
      final url = (row['download_url'] as String?)?.trim() ?? '';
      if (url.isEmpty) return null;

      return AppReleaseInfo(
        versionName: (row['version_name'] as String?) ?? '0.0.0',
        buildNumber: (row['build_number'] as num?)?.toInt() ?? 0,
        downloadUrl: url,
        releaseNotes: (row['release_notes'] as String?) ?? '',
        mandatory: row['mandatory'] == true,
        fileSizeBytes: (row['file_size_bytes'] as num?)?.toInt(),
        sha256: row['sha256'] as String?,
        source: 'supabase',
      );
    } catch (_) {
      return null;
    }
  }

  Future<AppReleaseInfo?> _checkGitHub(AppVersionInfo current) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final uri = Uri.parse(
        'https://api.github.com/repos/${AdminConfig.githubRepo}/releases/latest',
      );
      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      req.headers.set(HttpHeaders.userAgentHeader, 'Aegis-Admin-App');
      final resp = await req.close().timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return null;

      final body = await utf8.decoder.bind(resp).join();
      final json = jsonDecode(body);
      if (json is! Map<String, dynamic>) return null;

      final tag = (json['tag_name'] as String?) ?? '';
      final parsed = parseTagVersion(tag);
      if (parsed == null) return null;

      final assets = (json['assets'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();

      String? downloadUrl;
      int? fileSize;
      if (current.platform == 'android') {
        final apk = _pickAsset(assets, ext: '.apk', preferredKeyword: 'admin');
        if (apk != null) {
          downloadUrl = apk['browser_download_url'] as String?;
          fileSize = (apk['size'] as num?)?.toInt();
        }
      } else if (current.platform == 'ios') {
        final plist = _pickAsset(assets, ext: '.plist', preferredKeyword: 'admin');
        final ipa = _pickAsset(assets, ext: '.ipa', preferredKeyword: 'admin');
        final chosen = plist ?? ipa;
        if (chosen != null) {
          downloadUrl = chosen['browser_download_url'] as String?;
          fileSize = (chosen['size'] as num?)?.toInt();
        }
      }

      downloadUrl ??= json['html_url'] as String?;
      if (downloadUrl == null || downloadUrl.isEmpty) return null;

      return AppReleaseInfo(
        versionName: parsed.versionName,
        buildNumber: parsed.buildNumber,
        downloadUrl: downloadUrl,
        releaseNotes: ((json['body'] as String?) ?? '').trim(),
        mandatory: false,
        fileSizeBytes: fileSize,
        source: 'github',
      );
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Map<String, dynamic>? _pickAsset(
    List<Map<String, dynamic>> assets, {
    required String ext,
    required String preferredKeyword,
  }) {
    Map<String, dynamic>? fallback;
    for (final a in assets) {
      final name = ((a['name'] as String?) ?? '').toLowerCase();
      if (!name.endsWith(ext)) continue;
      if (name.contains(preferredKeyword)) return a;
      fallback ??= a;
    }
    return fallback;
  }

  /// Parses tags like `v0.3.0+3`, `0.3.0`, or `admin-v1.2.0+12`.
  @visibleForTesting
  static ({String versionName, int buildNumber})? parseTagVersion(String tag) {
    final match = RegExp(r'(\d+\.\d+\.\d+)(?:\+(\d+))?').firstMatch(tag.trim());
    if (match == null) return null;
    final versionName = match.group(1)!;
    final explicitBuild = int.tryParse(match.group(2) ?? '');
    final parts = versionName.split('.').map(int.parse).toList();
    // Fallback build number derived monotonically from semver if +N is omitted.
    final fallbackBuild = parts[0] * 10000 + parts[1] * 100 + parts[2];
    return (
      versionName: versionName,
      buildNumber: explicitBuild ?? fallbackBuild,
    );
  }

  /// Returns true when [remote] is strictly newer than [current].
  @visibleForTesting
  static bool isNewerVersion(AppReleaseInfo remote, AppVersionInfo current) {
    final semverCmp = _compareSemver(remote.versionName, current.versionName);
    if (semverCmp > 0) return true;
    if (semverCmp < 0) return false;
    return remote.buildNumber > current.buildNumber;
  }

  static int _compareSemver(String a, String b) {
    List<int> parse(String v) {
      final clean = v.split('+').first.replaceAll(RegExp(r'^[^0-9]+'), '');
      final nums = clean.split('.').map((p) => int.tryParse(p) ?? 0).toList();
      while (nums.length < 3) {
        nums.add(0);
      }
      return nums.take(3).toList();
    }

    final pa = parse(a);
    final pb = parse(b);
    for (var i = 0; i < 3; i++) {
      if (pa[i] != pb[i]) return pa[i].compareTo(pb[i]);
    }
    return 0;
  }

  /// Downloads [release.downloadUrl] to a temporary file under
  /// `<systemTemp>/updates/`, following redirects and verifying SHA-256 if set.
  Stream<UpdateDownloadProgress> downloadUpdate(
    AppReleaseInfo release, {
    void Function(HttpClient client)? onClientCreated,
  }) async* {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    onClientCreated?.call(client);

    final updatesDir = Directory('${Directory.systemTemp.path}/updates');
    if (!await updatesDir.exists()) {
      await updatesDir.create(recursive: true);
    }

    final ext = release.isDirectIpa ? 'ipa' : 'apk';
    final outFile = File(
      '${updatesDir.path}/aegis_admin_${release.buildNumber}.$ext',
    );
    if (await outFile.exists()) {
      await outFile.delete();
    }

    IOSink? sink;
    try {
      final response = await _getFollowingRedirects(
        client,
        Uri.parse(release.downloadUrl),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'Server returned HTTP ${response.statusCode}',
          uri: Uri.parse(release.downloadUrl),
        );
      }

      final total = response.contentLength > 0
          ? response.contentLength
          : release.fileSizeBytes;
      sink = outFile.openWrite();
      final digestSink = _SingleDigestSink();
      final hasher = crypto.sha256.startChunkedConversion(digestSink);

      var received = 0;
      var lastEmitMs = 0;
      yield UpdateDownloadProgress(receivedBytes: 0, totalBytes: total);

      await for (final chunk in response) {
        sink.add(chunk);
        hasher.add(chunk);
        received += chunk.length;
        final now = DateTime.now().millisecondsSinceEpoch;
        if (now - lastEmitMs >= 120) {
          lastEmitMs = now;
          yield UpdateDownloadProgress(receivedBytes: received, totalBytes: total);
        }
      }

      hasher.close();
      await sink.flush();
      await sink.close();
      sink = null;

      final expectedSha = release.sha256?.trim().toLowerCase();
      if (expectedSha != null && expectedSha.isNotEmpty) {
        final actualSha = digestSink.value?.toString().toLowerCase();
        if (actualSha != expectedSha) {
          if (await outFile.exists()) await outFile.delete();
          throw StateError('Update integrity check failed (SHA-256 mismatch).');
        }
      }

      yield UpdateDownloadProgress(
        receivedBytes: received,
        totalBytes: total ?? received,
        filePath: outFile.path,
      );
    } catch (e) {
      await sink?.close();
      if (await outFile.exists()) {
        await outFile.delete().catchError((_) => outFile);
      }
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  Future<HttpClientResponse> _getFollowingRedirects(
    HttpClient client,
    Uri initialUri, {
    int maxRedirects = 6,
  }) async {
    var uri = initialUri;
    for (var i = 0; i <= maxRedirects; i++) {
      final req = await client.getUrl(uri);
      req.followRedirects = false;
      req.headers.set(HttpHeaders.userAgentHeader, 'Aegis-Admin-App');
      final res = await req.close();
      if (const [301, 302, 303, 307, 308].contains(res.statusCode)) {
        final location = res.headers.value(HttpHeaders.locationHeader);
        await res.drain<void>();
        if (location == null || location.isEmpty) return res;
        uri = uri.resolve(location);
        continue;
      }
      return res;
    }
    throw HttpException('Too many redirects', uri: initialUri);
  }

  Future<bool> canRequestPackageInstalls() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('canRequestPackageInstalls') ??
          true;
    } on MissingPluginException {
      return true;
    }
  }

  Future<void> openInstallPermissionSettings() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('openInstallPermissionSettings');
    } on MissingPluginException {
      // Non-Android / unit tests
    }
  }

  Future<void> installApk(String filePath) async {
    await _channel.invokeMethod('installApk', {'path': filePath});
  }

  Future<bool> openExternalUrl(String url) async {
    try {
      return await _channel.invokeMethod<bool>('openExternalUrl', {'url': url}) ??
          false;
    } on MissingPluginException {
      return false;
    }
  }
}

class _SingleDigestSink implements Sink<crypto.Digest> {
  crypto.Digest? value;
  @override
  void add(crypto.Digest data) => value = data;
  @override
  void close() {}
}
