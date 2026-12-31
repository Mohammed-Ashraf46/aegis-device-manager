import 'dart:convert';
import 'dart:io';

import 'package:aegis_design_system/aegis_design_system.dart';
import 'package:aegis_domain/aegis_domain.dart';
import 'package:cryptography/cryptography.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/device_theme.dart';
import '../../core/vault_media_channel.dart';
import '../../data/vault_repository.dart';
import '../../providers.dart';
import 'vault_media_viewer.dart';
import 'vault_thumbnail.dart';

enum _VaultFilter { all, images, videos, files }

enum _VaultViewMode { grid, large, list }

enum _VaultOpKind { importing, restoring, syncing, deleting, general }

class _VaultOpProgress {
  const _VaultOpProgress({
    required this.kind,
    required this.title,
    this.subtitle,
    this.progress,
    this.currentIndex,
    this.totalCount,
  });

  final _VaultOpKind kind;
  final String title;
  final String? subtitle;
  final double? progress;
  final int? currentIndex;
  final int? totalCount;
}

/// Encrypted local file vault. Supports constant-memory streaming import/export
/// for large videos, encrypted thumbnail previews in Grid/Large/List modes,
/// full-screen image & video preview, live popup progress, batch gallery restore,
/// and SAF backup across uninstalls.
class VaultScreen extends ConsumerStatefulWidget {
  const VaultScreen({super.key});

  @override
  ConsumerState<VaultScreen> createState() => _VaultScreenState();
}

class _VaultScreenState extends ConsumerState<VaultScreen>
    with WidgetsBindingObserver {
  bool? _initialized;
  bool _busy = false;
  bool _obscurePin = true;
  String? _error;
  String? _backupTreeUri;
  bool _hasBackupAccess = false;
  bool _hasAllFilesAccess = true;
  _VaultFilter _filter = _VaultFilter.all;
  _VaultViewMode _viewMode = _VaultViewMode.grid;
  bool _selecting = false;
  final Set<String> _selectedIds = <String>{};

  final ValueNotifier<_VaultOpProgress?> _opProgress = ValueNotifier(null);
  final TextEditingController _pin = TextEditingController();
  final TextEditingController _confirm = TextEditingController();
  final VaultThumbnailCache _thumbCache = VaultThumbnailCache();
  List<VaultEntry> _entries = const [];
  VaultRepository? _repo;

  static const _kBackupTreeKey = 'aegis.vault.backupTreeUri';
  static const _kViewModeKey = 'aegis.vault.viewMode';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadInitialized();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshAllFilesAccess();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _thumbCache.clear();
    _opProgress.dispose();
    _pin.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _refreshAllFilesAccess() async {
    final granted = await VaultMediaChannel.hasAllFilesAccess();
    if (mounted && granted != _hasAllFilesAccess) {
      setState(() => _hasAllFilesAccess = granted);
    }
  }

  Future<void> _loadInitialized() async {
    final initialized = await ref.read(keyManagerProvider).isInitialized;
    final store = ref.read(keyStoreProvider);
    final treeUri = await store.read(_kBackupTreeKey);
    final savedView = await store.read(_kViewModeKey);
    final hasAccess = treeUri != null && treeUri.isNotEmpty
        ? await VaultMediaChannel.hasTreePermission(treeUri)
        : false;
    final hasAllFiles = await VaultMediaChannel.hasAllFilesAccess();
    final repo = await ref.read(vaultRepositoryProvider.future);
    final key = ref.read(vaultKeyProvider);
    final entries = key != null ? await repo.listEntries() : const <VaultEntry>[];
    if (!mounted) return;
    setState(() {
      _initialized = initialized;
      _backupTreeUri = treeUri;
      _hasBackupAccess = hasAccess;
      _hasAllFilesAccess = hasAllFiles;
      _repo = repo;
      _entries = entries;
      _viewMode = switch (savedView) {
        'large' => _VaultViewMode.large,
        'list' => _VaultViewMode.list,
        _ => _VaultViewMode.grid,
      };
    });
  }

  Future<void> _refreshBackupStatus() async {
    final treeUri = await ref.read(keyStoreProvider).read(_kBackupTreeKey);
    final hasAccess = treeUri != null && treeUri.isNotEmpty
        ? await VaultMediaChannel.hasTreePermission(treeUri)
        : false;
    if (!mounted) return;
    setState(() {
      _backupTreeUri = treeUri;
      _hasBackupAccess = hasAccess;
    });
  }

  Future<void> _setViewMode(_VaultViewMode mode) async {
    if (_viewMode == mode) return;
    setState(() => _viewMode = mode);
    await ref.read(keyStoreProvider).write(_kViewModeKey, mode.name);
  }

  Future<void> _run(
    Future<void> Function() action, {
    _VaultOpKind kind = _VaultOpKind.general,
    required String title,
    String? subtitle,
    bool showPopup = true,
  }) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    if (showPopup) {
      _opProgress.value = _VaultOpProgress(
        kind: kind,
        title: title,
        subtitle: subtitle,
      );
    }
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => _error = _messageFor(e));
    } finally {
      _opProgress.value = null;
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  void _updateOp({
    required _VaultOpKind kind,
    required String title,
    String? subtitle,
    double? progress,
    int? currentIndex,
    int? totalCount,
  }) {
    if (!mounted) return;
    _opProgress.value = _VaultOpProgress(
      kind: kind,
      title: title,
      subtitle: subtitle,
      progress: progress,
      currentIndex: currentIndex,
      totalCount: totalCount,
    );
  }

  String _messageFor(Object error) {
    if (error is Exception) {
      final text = error.toString().replaceFirst('Exception: ', '');
      return text.isEmpty ? 'حدث خطأ غير متوقع' : text;
    }
    return 'حدث خطأ غير متوقع';
  }

  Future<VaultRepository> _getRepo() async {
    final existing = _repo;
    if (existing != null) return existing;
    final loaded = await ref.read(vaultRepositoryProvider.future);
    _repo = loaded;
    return loaded;
  }

  Future<void> _refreshEntries() async {
    final repo = await _getRepo();
    final entries = await repo.listEntries();
    if (!mounted) return;
    setState(() {
      _repo = repo;
      _entries = entries;
      final validIds = entries.map((e) => e.id).toSet();
      _selectedIds.removeWhere((id) => !validIds.contains(id));
      if (_selectedIds.isEmpty) _selecting = false;
    });
  }

  Future<void> _createVault() async {
    if (_pin.text.length < 6) {
      setState(() => _error = 'استخدم 6 أرقام أو حروف على الأقل');
      return;
    }
    if (_pin.text != _confirm.text) {
      setState(() => _error = 'الرمزين غير متطابقين');
      return;
    }
    await _run(
      () async {
        await ref.read(keyManagerProvider).initialize(_pin.text);
        final key = await ref.read(keyManagerProvider).unlock(_pin.text);
        ref.read(vaultKeyProvider.notifier).state = key;
        _pin.clear();
        _confirm.clear();
        await _refreshEntries();
        await _loadInitialized();
      },
      title: 'جاري إنشاء وتشفير الخزنة…',
      showPopup: false,
    );
  }

  Future<void> _unlock() async {
    if (_pin.text.isEmpty) {
      setState(() => _error = 'اكتب رمز الخزنة');
      return;
    }
    await _run(
      () async {
        final key = await ref.read(keyManagerProvider).unlock(_pin.text);
        if (key == null) throw Exception('الرمز غير صحيح');
        ref.read(vaultKeyProvider.notifier).state = key;
        _pin.clear();
        await _refreshEntries();
      },
      title: 'جاري فك قفل الخزنة…',
      showPopup: false,
    );
  }

  void _lock() {
    _thumbCache.clear();
    ref.read(vaultKeyProvider.notifier).state = null;
    setState(() {
      _entries = const [];
      _selecting = false;
      _selectedIds.clear();
    });
  }

  Future<void> _openAddSheet() async {
    if (_busy) return;
    final selected = await showModalBottomSheet<FileType>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        final scheme = Theme.of(sheetContext).colorScheme;
        return Directionality(
          textDirection: TextDirection.rtl,
          child: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'إضافة إلى الخزنة',
                    style: Theme.of(sheetContext).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'اختر مصدر الملفات — يتم تشفيرها محليًا ثم إخفاؤها من المعرض.',
                    style: TextStyle(
                      fontSize: 13,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 16),
                  _ImportSourceTile(
                    icon: Icons.photo_library_rounded,
                    color: DevicePalette.cyan,
                    title: 'صور من المعرض',
                    subtitle: 'اختيار صورة أو عدة صور من المعرض',
                    onTap: () => Navigator.pop(sheetContext, FileType.image),
                  ),
                  const SizedBox(height: 10),
                  _ImportSourceTile(
                    icon: Icons.video_library_rounded,
                    color: DevicePalette.amber,
                    title: 'فيديو من المعرض',
                    subtitle: 'يدعم الفيديوهات الكبيرة بسلاسة بدون تقطيع',
                    onTap: () => Navigator.pop(sheetContext, FileType.video),
                  ),
                  const SizedBox(height: 10),
                  _ImportSourceTile(
                    icon: Icons.perm_media_rounded,
                    color: scheme.primary,
                    title: 'صور وفيديو معًا',
                    subtitle: 'تصفح كل الوسائط في المعرض دفعة واحدة',
                    onTap: () => Navigator.pop(sheetContext, FileType.media),
                  ),
                  const SizedBox(height: 10),
                  _ImportSourceTile(
                    icon: Icons.folder_open_rounded,
                    color: DevicePalette.emerald,
                    title: 'ملفات ومستندات الجهاز',
                    subtitle: 'اختيار مستندات أو PDF أو أي ملف من الجهاز',
                    onTap: () => Navigator.pop(sheetContext, FileType.any),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (selected == null) return;
    await _importFromType(selected);
  }

  String _kindForFileType(FileType type) => switch (type) {
        FileType.image => 'image',
        FileType.video => 'video',
        FileType.media => 'media',
        _ => 'any',
      };

  Future<void> _enableSilentGalleryMove() async {
    final granted = await VaultMediaChannel.requestAllFilesAccess();
    if (!mounted) return;
    setState(() => _hasAllFilesAccess = granted);
    if (granted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تم تفعيل النقل التلقائي — لن تظهر رسائل حذف من النظام'),
        ),
      );
    }
  }

  Future<void> _importFromType(FileType type) async {
    final key = ref.read(vaultKeyProvider);
    if (key == null) return;

    if (VaultMediaChannel.isSupported) {
      if (!_hasAllFilesAccess) {
        final enableNow = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: const Text('تفعيل الإخفاء التلقائي من المعرض'),
              content: const Text(
                'فعّل إذن «إدارة جميع الملفات» مرة واحدة فقط ليتم نقل الصور والفيديو إلى الخزنة وإخفاؤها من المعرض تلقائيًا بدون أي رسائل حذف.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('لاحقًا'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('تفعيل الآن'),
                ),
              ],
            ),
          ),
        );
        if (enableNow == true) {
          await _enableSilentGalleryMove();
        }
      }

      final staged = await VaultMediaChannel.pickAndStage(
        _kindForFileType(type),
      );
      if (staged.isEmpty) return;

      final tempPaths = staged.map((e) => e.tempPath).toList();
      await _run(
        () async {
          try {
            final repo = await _getRepo();
            final imported = <VaultEntry>[];
            final verifiedUris = <String>[];

            for (var i = 0; i < staged.length; i++) {
              final item = staged[i];
              final f = File(item.tempPath);
              if (!await f.exists()) continue;

              final isImg = VaultMediaViewerPage.isImage(item.displayName) ||
                  item.mimeType.startsWith('image/');
              final isVid = VaultMediaViewerPage.isVideo(item.displayName) ||
                  item.mimeType.startsWith('video/');

              _updateOp(
                kind: _VaultOpKind.importing,
                title: 'جاري التشفير والحفظ في الخزنة',
                subtitle: item.displayName,
                progress: i / staged.length,
                currentIndex: i + 1,
                totalCount: staged.length,
              );

              final thumb = (isImg || isVid)
                  ? await VaultMediaChannel.generateThumbnail(
                      path: f.path,
                      isVideo: isVid,
                      maxDim: 380,
                    )
                  : null;

              final entry = await repo.importFile(
                f,
                key: key,
                displayName: item.displayName,
                thumbnailBytes: thumb,
                onProgress: (p) {
                  _updateOp(
                    kind: _VaultOpKind.importing,
                    title: 'جاري التشفير والحفظ في الخزنة',
                    subtitle: item.displayName,
                    progress: (i + p) / staged.length,
                    currentIndex: i + 1,
                    totalCount: staged.length,
                  );
                },
              );
              if (thumb != null && thumb.isNotEmpty) {
                _thumbCache.put(entry.id, thumb);
              }
              imported.add(entry);
              if (item.sourceUri.isNotEmpty) {
                verifiedUris.add(item.sourceUri);
              }
            }

            DeleteOriginalsResult? deleteResult;
            if (verifiedUris.isNotEmpty) {
              _updateOp(
                kind: _VaultOpKind.importing,
                title: 'جاري إخفاء النسخ الأصلية من المعرض',
                subtitle: _hasAllFilesAccess
                    ? 'يتم النقل والإخفاء تلقائيًا…'
                    : '${verifiedUris.length} عنصر',
                progress: null,
              );
              deleteResult = await VaultMediaChannel.deleteOriginals(
                verifiedUris,
              ).timeout(
                const Duration(seconds: 40),
                onTimeout: () => const DeleteOriginalsResult(
                  deletedCount: 0,
                  failedCount: 0,
                  cancelled: false,
                ),
              );
            }

            if (imported.isNotEmpty) {
              _updateOp(
                kind: _VaultOpKind.syncing,
                title: 'تحديث النسخة الاحتياطية…',
                progress: null,
              );
              await _syncBackupBestEffort(upsertEntries: imported);
            }
            if (mounted && _filter != _VaultFilter.all) {
              setState(() => _filter = _VaultFilter.all);
            }
            await _refreshEntries();

            if (mounted && imported.isNotEmpty) {
              final count = imported.length;
              String msg;
              if (deleteResult != null &&
                  deleteResult.deletedCount > 0 &&
                  !deleteResult.cancelled) {
                msg = count == 1
                    ? 'تم نقل الملف إلى الخزنة وإخفاؤه من المعرض'
                    : 'تم نقل $count ملفات إلى الخزنة وإخفاؤها من المعرض';
              } else if (deleteResult != null && deleteResult.cancelled) {
                msg = count == 1
                    ? 'تم حفظ الملف في الخزنة (بقيت النسخة الأصلية بالمعرض)'
                    : 'تم حفظ $count ملفات في الخزنة (بقيت النسخ الأصلية بالمعرض)';
              } else {
                msg = count == 1
                    ? 'تم تشفير وحفظ الملف في الخزنة'
                    : 'تم تشفير وحفظ $count ملفات في الخزنة';
              }
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text(msg)));
            }
          } finally {
            await VaultMediaChannel.cleanupPaths(tempPaths);
          }
        },
        kind: _VaultOpKind.importing,
        title: 'جاري التشفير والحفظ في الخزنة',
      );
      return;
    }

    // Fallback for non-Android platforms / tests.
    final result = await FilePicker.platform.pickFiles(
      type: type,
      allowMultiple: true,
      withData: false,
    );
    if (result == null || result.files.isEmpty) return;

    final files = result.files
        .where((f) => f.path != null && f.path!.isNotEmpty)
        .map((f) => File(f.path!))
        .toList();
    if (files.isEmpty) return;

    await _run(
      () async {
        final repo = await _getRepo();
        var count = 0;
        for (var i = 0; i < files.length; i++) {
          final file = files[i];
          if (await file.exists()) {
            _updateOp(
              kind: _VaultOpKind.importing,
              title: 'جاري التشفير والحفظ في الخزنة',
              subtitle: p.basename(file.path),
              progress: i / files.length,
              currentIndex: i + 1,
              totalCount: files.length,
            );
            await repo.importFile(
              file,
              key: key,
              onProgress: (prog) => _updateOp(
                kind: _VaultOpKind.importing,
                title: 'جاري التشفير والحفظ في الخزنة',
                subtitle: p.basename(file.path),
                progress: (i + prog) / files.length,
                currentIndex: i + 1,
                totalCount: files.length,
              ),
            );
            count++;
          }
        }
        await _refreshEntries();
        if (mounted && count > 0) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                count == 1
                    ? 'تم تشفير وحفظ الملف في الخزنة'
                    : 'تم تشفير وحفظ $count ملفات في الخزنة',
              ),
            ),
          );
        }
      },
      kind: _VaultOpKind.importing,
      title: 'جاري تشفير وحفظ الملفات…',
    );
  }

  Future<void> _syncBackupBestEffort({
    List<VaultEntry> upsertEntries = const [],
    List<String> deleteNames = const [],
    bool fullSync = false,
  }) async {
    try {
      await _syncBackupIfConfigured(
        upsertEntries: upsertEntries,
        deleteNames: deleteNames,
        fullSync: fullSync,
      );
    } catch (_) {
      // Do not fail primary vault import/restore/delete if external backup media was detached.
    }
  }

  Future<void> _syncBackupIfConfigured({
    List<VaultEntry> upsertEntries = const [],
    List<String> deleteNames = const [],
    bool fullSync = false,
  }) async {
    final treeUri = _backupTreeUri;
    if (!VaultMediaChannel.isSupported || treeUri == null || treeUri.isEmpty) {
      return;
    }
    final hasPerm = await VaultMediaChannel.hasTreePermission(treeUri);
    if (!hasPerm) {
      if (mounted) setState(() => _hasBackupAccess = false);
      return;
    }
    final keyBundle =
        await ref.read(keyManagerProvider).exportWrappedKeyBundle();
    if (keyBundle == null) return;

    final repo = await _getRepo();
    final manifest = await repo.buildBackupManifest(keyBundle: keyBundle);
    final tempDir = await getTemporaryDirectory();
    final manifestFile =
        File(p.join(tempDir.path, 'vault_backup_manifest.json'));
    await manifestFile.writeAsString(jsonEncode(manifest), flush: true);

    try {
      final entriesToSync =
          fullSync ? await repo.listEntries() : upsertEntries;
      final upsert = <VaultBackupSyncFile>[
        VaultBackupSyncFile(
          name: 'vault_backup_manifest.json',
          localPath: manifestFile.path,
          mimeType: 'application/json',
        ),
        for (final entry in entriesToSync)
          if (await repo.containerFile(entry).exists())
            VaultBackupSyncFile(
              name: entry.relativePath,
              localPath: repo.containerFile(entry).path,
            ),
      ];
      await VaultMediaChannel.syncToBackupTree(
        treeUri: treeUri,
        upsert: upsert,
        deleteNames: deleteNames,
      );
    } finally {
      if (await manifestFile.exists()) await manifestFile.delete();
    }
  }

  Future<void> _configureBackupFolder() async {
    final treeUri = await VaultMediaChannel.pickBackupFolder();
    if (treeUri == null || treeUri.isEmpty) return;

    await _run(
      () async {
        await ref.read(keyStoreProvider).write(_kBackupTreeKey, treeUri);
        await _refreshBackupStatus();
        await _syncBackupIfConfigured(fullSync: true);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'تم ربط مجلد النسخ الاحتياطي المشفّر ومزامنة الخزنة',
              ),
            ),
          );
        }
      },
      kind: _VaultOpKind.syncing,
      title: 'جاري مزامنة النسخة المشفّرة…',
    );
  }

  Future<void> _openBackupSheet() async {
    if (_busy) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        final scheme = Theme.of(sheetContext).colorScheme;
        return Directionality(
          textDirection: TextDirection.rtl,
          child: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        _hasBackupAccess
                            ? Icons.cloud_done_rounded
                            : Icons.backup_outlined,
                        color: _hasBackupAccess
                            ? DevicePalette.emerald
                            : scheme.primary,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        'النسخ الاحتياطي والاسترجاع',
                        style: Theme.of(sheetContext)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'عند تحديث التطبيق تبقى جميع ملفاتك محفوظة تلقائيًا. لحفظ نسخة مشفّرة خارج التطبيق تبقى حتى بعد حذفه وإعادة تثبيته، اختر مجلدًا على ذاكرة الجهاز.',
                    style: TextStyle(
                      fontSize: 13,
                      color: scheme.onSurfaceVariant,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 14),
                  BannerNote(
                    message: _hasBackupAccess
                        ? 'النسخ التلقائي المشفّر مفعّل — أي ملف جديد تتم مزامنته تلقائيًا.'
                        : 'لم يتم اختيار مجلد نسخ احتياطي خارجي بعد.',
                    tone: _hasBackupAccess
                        ? StatusTone.success
                        : StatusTone.warning,
                    icon: _hasBackupAccess
                        ? Icons.verified_rounded
                        : Icons.info_outline,
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: () {
                      Navigator.pop(sheetContext);
                      _configureBackupFolder();
                    },
                    icon: const Icon(Icons.folder_copy_rounded),
                    label: Text(
                      _hasBackupAccess
                          ? 'تغيير المجلد وإعادة المزامنة'
                          : 'اختيار مجلد النسخ الاحتياطي على الجهاز',
                    ),
                  ),
                  if (_hasBackupAccess) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () async {
                        Navigator.pop(sheetContext);
                        await _run(
                          () async {
                            await _syncBackupIfConfigured(fullSync: true);
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('تم تحديث النسخة الاحتياطية بنجاح'),
                                ),
                              );
                            }
                          },
                          kind: _VaultOpKind.syncing,
                          title: 'جاري تحديث النسخة الاحتياطية…',
                        );
                      },
                      icon: const Icon(Icons.sync_rounded),
                      label: const Text('مزامنة الآن'),
                    ),
                  ],
                  if (VaultMediaChannel.isSupported && !_hasAllFilesAccess)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
            child: Card(
              color: DevicePalette.amber.withValues(alpha: 0.1),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: [
                    const Icon(
                      Icons.auto_fix_high_rounded,
                      color: DevicePalette.amber,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'فعّل إذن إدارة الملفات مرة واحدة لنقل الصور تلقائيًا بدون رسائل حذف',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: _busy ? null : _enableSilentGalleryMove,
                      child: const Text('تفعيل'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (_entries.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(sheetContext);
                        _batchRestoreEntries(_entries);
                      },
                      icon: const Icon(Icons.unarchive_rounded),
                      label: Text(
                        'استرجاع جميع الملفات (${_entries.length}) للمعرض/الجهاز',
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _restoreFromBackupFolder() async {
    if (_busy || !VaultMediaChannel.isSupported) return;
    final treeUri = await VaultMediaChannel.pickBackupFolder();
    if (treeUri == null || treeUri.isEmpty) return;

    StagedBackupFolder? staged;
    try {
      setState(() {
        _busy = true;
        _error = null;
      });
      _opProgress.value = const _VaultOpProgress(
        kind: _VaultOpKind.restoring,
        title: 'جاري فحص النسخة الاحتياطية…',
      );
      staged = await VaultMediaChannel.stageBackupFromTree(treeUri);
      if (staged == null || !staged.hasManifest) {
        if (mounted) {
          setState(
            () => _error = 'المجلد المختار لا يحتوي على نسخة خزنة صالحة.',
          );
        }
        return;
      }

      final manifestFile =
          File(p.join(staged.dirPath, 'vault_backup_manifest.json'));
      final rawJson =
          jsonDecode(await manifestFile.readAsString()) as Map<String, dynamic>;
      final keyBundle = rawJson['keyBundle'] as Map<String, dynamic>?;
      final entriesJson = rawJson['entries'] as List<dynamic>? ?? const [];
      if (keyBundle == null) {
        if (mounted) setState(() => _error = 'ملف النسخة غير مكتمل.');
        return;
      }

      _opProgress.value = null;
      if (mounted) setState(() => _busy = false);

      final pin = await _promptRestorePin(entriesJson.length);
      if (pin == null || pin.isEmpty) return;

      await _run(
        () async {
          final key = await ref
              .read(keyManagerProvider)
              .importWrappedKeyBundle(keyBundle, pin: pin);
          if (key == null) {
            throw Exception('رمز PIN غير صحيح لهذه النسخة');
          }
          final repo = await _getRepo();
          final restored = await repo.restoreFromStagedDir(
            stagedDir: Directory(staged!.dirPath),
            entriesJson: entriesJson,
            key: key,
          );
          await ref.read(keyStoreProvider).write(_kBackupTreeKey, treeUri);
          ref.read(vaultKeyProvider.notifier).state = key;
          await _loadInitialized();
          await _refreshEntries();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('تمت استعادة $restored ملف مشفّر بنجاح'),
              ),
            );
          }
        },
        kind: _VaultOpKind.restoring,
        title: 'جاري فك قفل واستعادة الملفات…',
      );
    } catch (e) {
      if (mounted) setState(() => _error = _messageFor(e));
    } finally {
      _opProgress.value = null;
      if (mounted && _busy) {
        setState(() => _busy = false);
      }
      if (staged != null && staged.dirPath.isNotEmpty) {
        await VaultMediaChannel.cleanupPaths([staged.dirPath]);
      }
    }
  }

  Future<String?> _promptRestorePin(int fileCount) async {
    final ctrl = TextEditingController();
    var obscure = true;
    final res = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('استعادة الخزنة'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'تم العثور على $fileCount ملف مشفّر. أدخل رمز PIN الأصلي لفك القفل والاستعادة:',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: ctrl,
                  obscureText: obscure,
                  keyboardType: TextInputType.number,
                  textDirection: TextDirection.ltr,
                  decoration: InputDecoration(
                    labelText: 'رمز PIN للنسخة الاحتياطية',
                    suffixIcon: IconButton(
                      onPressed: () => setLocal(() => obscure = !obscure),
                      icon: Icon(
                        obscure
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, ctrl.text),
                child: const Text('استعادة'),
              ),
            ],
          ),
        ),
      ),
    );
    ctrl.dispose();
    return res;
  }

  Future<void> _export(VaultEntry entry) async {
    final key = ref.read(vaultKeyProvider);
    if (key == null) return;
    final target = await FilePicker.platform.saveFile(fileName: entry.displayName);
    if (target == null) return;
    await _run(
      () async {
        final repo = await _getRepo();
        await repo.exportEntry(
          entry,
          key,
          File(target),
          onProgress: (prog) => _updateOp(
            kind: _VaultOpKind.restoring,
            title: 'جاري فك التشفير والتصدير',
            subtitle: entry.displayName,
            progress: prog,
          ),
        );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('تم حفظ نسخة مفكوكة التشفير')),
          );
        }
      },
      kind: _VaultOpKind.restoring,
      title: 'جاري فك التشفير والتصدير',
      subtitle: entry.displayName,
    );
  }

  Future<void> _saveSingleToGallery(VaultEntry entry) async {
    final key = ref.read(vaultKeyProvider);
    if (key == null) return;
    await _run(
      () async {
        final repo = await _getRepo();
        final tmpDir = await getTemporaryDirectory();
        final ext = p.extension(entry.displayName);
        final tmpFile = File(p.join(tmpDir.path, 'vexp_${entry.id}$ext'));
        try {
          await repo.exportEntry(
            entry,
            key,
            tmpFile,
            onProgress: (prog) => _updateOp(
              kind: _VaultOpKind.restoring,
              title: 'جاري استرجاع الملف إلى المعرض',
              subtitle: entry.displayName,
              progress: prog,
            ),
          );
          final kind = VaultMediaViewerPage.isImage(entry.displayName)
              ? 'image'
              : VaultMediaViewerPage.isVideo(entry.displayName)
                  ? 'video'
                  : 'file';
          final saved = await VaultMediaChannel.saveBatchToGallery([
            {
              'tempPath': tmpFile.path,
              'displayName': entry.displayName,
              'kind': kind,
              'mimeType': '',
            }
          ]);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  saved > 0
                      ? 'تم حفظ «${entry.displayName}» في المعرض/التنزيلات'
                      : 'تعذّر حفظ الملف في المعرض',
                ),
              ),
            );
          }
        } finally {
          if (await tmpFile.exists()) await tmpFile.delete();
        }
      },
      kind: _VaultOpKind.restoring,
      title: 'جاري استرجاع الملف إلى المعرض',
      subtitle: entry.displayName,
    );
  }

  Future<void> _batchRestoreEntries(List<VaultEntry> targets) async {
    final key = ref.read(vaultKeyProvider);
    if (key == null || targets.isEmpty) return;

    var toGallery = VaultMediaChannel.isSupported;
    var removeFromVault = false;

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setLocal) {
          final scheme = Theme.of(sheetContext).colorScheme;
          return Directionality(
            textDirection: TextDirection.rtl,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 4, 18, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: scheme.primary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            Icons.unarchive_rounded,
                            color: scheme.primary,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'استرجاع ${targets.length} ${targets.length == 1 ? 'ملف' : 'ملفات'}',
                                style: Theme.of(sheetContext)
                                    .textTheme
                                    .titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w800),
                              ),
                              Text(
                                'اختر مكان الحفظ بعد فك التشفير',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    if (VaultMediaChannel.isSupported) ...[
                      _SelectableDestinationCard(
                        selected: toGallery,
                        icon: Icons.photo_library_rounded,
                        title: 'إلى المعرض والتنزيلات مباشرة',
                        subtitle: 'أسرع خيار — يعيد الصور والفيديو للمعرض فورًا',
                        onTap: () => setLocal(() => toGallery = true),
                      ),
                      const SizedBox(height: 8),
                      _SelectableDestinationCard(
                        selected: !toGallery,
                        icon: Icons.folder_open_rounded,
                        title: 'اختيار مجلد مخصص على الجهاز',
                        subtitle: 'استخراج كل الملفات داخل مجلد تحدده بنفسك',
                        onTap: () => setLocal(() => toGallery = false),
                      ),
                      const SizedBox(height: 8),
                    ],
                    CheckboxListTile(
                      value: removeFromVault,
                      onChanged: (v) =>
                          setLocal(() => removeFromVault = v ?? false),
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'إزالة من الخزنة بعد التأكد من الاسترجاع',
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => Navigator.pop(sheetContext, false),
                            child: const Text('إلغاء'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: FilledButton.icon(
                            onPressed: () => Navigator.pop(sheetContext, true),
                            icon: const Icon(Icons.unarchive_rounded),
                            label: const Text('بدء الاسترجاع'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    if (confirmed != true) return;

    String? customTreeUri;
    if (!toGallery && VaultMediaChannel.isSupported) {
      customTreeUri = await VaultMediaChannel.pickBackupFolder();
      if (customTreeUri == null || customTreeUri.isEmpty) return;
    }

    await _run(
      () async {
        final repo = await _getRepo();
        final tmpDir = await getTemporaryDirectory();
        final exportDir = Directory(p.join(tmpDir.path, 'vault_batch_export'));
        if (!await exportDir.exists()) await exportDir.create(recursive: true);

        var totalRestored = 0;
        final deletedNames = <String>[];
        const batchFlushSize = 8;
        final batchPayload = <Map<String, String>>[];
        final batchEntries = <VaultEntry>[];

        Future<void> flushBatch() async {
          if (batchPayload.isEmpty) return;
          int written;
          if (toGallery) {
            written = await VaultMediaChannel.saveBatchToGallery(batchPayload);
          } else if (customTreeUri != null) {
            written = await VaultMediaChannel.exportBatchToTree(
              treeUri: customTreeUri,
              items: batchPayload,
            );
          } else {
            written = 0;
          }
          totalRestored += written;
          if (removeFromVault && written == batchEntries.length) {
            for (final e in batchEntries) {
              await repo.deleteEntry(e);
              _thumbCache.evict(e.id);
              deletedNames.add(e.relativePath);
            }
          }
          batchPayload.clear();
          batchEntries.clear();
        }

        try {
          for (var i = 0; i < targets.length; i++) {
            final entry = targets[i];
            _updateOp(
              kind: _VaultOpKind.restoring,
              title: 'جاري استرجاع الملفات',
              subtitle: entry.displayName,
              progress: i / targets.length,
              currentIndex: i + 1,
              totalCount: targets.length,
            );
            final ext = p.extension(entry.displayName);
            final tmpFile = File(p.join(exportDir.path, '${entry.id}_$i$ext'));
            await repo.exportEntry(
              entry,
              key,
              tmpFile,
              onProgress: (prog) => _updateOp(
                kind: _VaultOpKind.restoring,
                title: 'جاري استرجاع الملفات',
                subtitle: entry.displayName,
                progress: (i + prog) / targets.length,
                currentIndex: i + 1,
                totalCount: targets.length,
              ),
            );
            final kind = VaultMediaViewerPage.isImage(entry.displayName)
                ? 'image'
                : VaultMediaViewerPage.isVideo(entry.displayName)
                    ? 'video'
                    : 'file';
            batchPayload.add({
              'tempPath': tmpFile.path,
              'displayName': entry.displayName,
              'kind': kind,
              'mimeType': '',
            });
            batchEntries.add(entry);

            if (batchPayload.length >= batchFlushSize) {
              _updateOp(
                kind: _VaultOpKind.restoring,
                title: 'جاري الحفظ في المعرض…',
                subtitle: '${i + 1} / ${targets.length}',
                progress: (i + 1) / targets.length,
                currentIndex: i + 1,
                totalCount: targets.length,
              );
              await flushBatch();
            }
          }
          await flushBatch();

          if (deletedNames.isNotEmpty) {
            await _syncBackupBestEffort(deleteNames: deletedNames);
          }
          await _refreshEntries();
          if (mounted) {
            setState(() {
              _selecting = false;
              _selectedIds.clear();
            });
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  totalRestored > 0
                      ? 'تم استرجاع $totalRestored من ${targets.length} ملف بنجاح'
                      : 'لم يتم استرجاع أي ملف — تأكد من الصلاحيات أو مساحة التخزين',
                ),
              ),
            );
          }
        } finally {
          if (await exportDir.exists()) {
            await exportDir.delete(recursive: true);
          }
        }
      },
      kind: _VaultOpKind.restoring,
      title: 'جاري استرجاع الملفات',
    );
  }

  Future<void> _openViewer(int index, List<VaultEntry> currentList) async {
    final key = ref.read(vaultKeyProvider);
    final repo = await _getRepo();
    if (key == null || !mounted) return;

    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => VaultMediaViewerPage(
          entries: currentList,
          initialIndex: index,
          vaultKey: key,
          repo: repo,
          thumbnailCache: _thumbCache,
          onSaveToGallery: _saveSingleToGallery,
          onExportToLocation: _export,
          onVerify: _verify,
          onDelete: _delete,
        ),
      ),
    );
  }

  Future<void> _verify(VaultEntry entry) async {
    final key = ref.read(vaultKeyProvider);
    if (key == null) return;
    final repo = await _getRepo();
    final ok = await repo.verifyEntry(entry, key);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok ? 'تم التحقق من سلامة الملف بنجاح' : 'فشل التحقق من الملف'),
      ),
    );
  }

  Future<bool> _delete(VaultEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('حذف الملف من الخزنة؟'),
          content: Text('سيتم حذف «${entry.displayName}» نهائيًا من الجهاز.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: FilledButton.styleFrom(backgroundColor: DevicePalette.danger),
              child: const Text('حذف'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return false;
    var ok = false;
    await _run(
      () async {
        final repo = await _getRepo();
        await repo.deleteEntry(entry);
        _thumbCache.evict(entry.id);
        await _syncBackupBestEffort(deleteNames: [entry.relativePath]);
        await _refreshEntries();
        ok = true;
      },
      kind: _VaultOpKind.deleting,
      title: 'جاري الحذف…',
      showPopup: false,
    );
    return ok;
  }

  Future<void> _deleteSelected(List<VaultEntry> targets) async {
    if (targets.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('حذف ${targets.length} ملف نهائيًا؟'),
          content: const Text('سيتم مسح الملفات المحددة من الخزنة نهائيًا.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: FilledButton.styleFrom(backgroundColor: DevicePalette.danger),
              child: const Text('حذف الكل'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    await _run(
      () async {
        final repo = await _getRepo();
        final removedNames = <String>[];
        for (var i = 0; i < targets.length; i++) {
          final e = targets[i];
          _updateOp(
            kind: _VaultOpKind.deleting,
            title: 'جاري حذف الملفات المحددة',
            subtitle: e.displayName,
            progress: i / targets.length,
            currentIndex: i + 1,
            totalCount: targets.length,
          );
          await repo.deleteEntry(e);
          _thumbCache.evict(e.id);
          removedNames.add(e.relativePath);
        }
        await _syncBackupBestEffort(deleteNames: removedNames);
        await _refreshEntries();
        if (mounted) {
          setState(() {
            _selecting = false;
            _selectedIds.clear();
          });
        }
      },
      kind: _VaultOpKind.deleting,
      title: 'جاري حذف الملفات المحددة',
    );
  }

  List<VaultEntry> get _filteredEntries {
    return switch (_filter) {
      _VaultFilter.all => _entries,
      _VaultFilter.images =>
        _entries.where((e) => VaultMediaViewerPage.isImage(e.displayName)).toList(),
      _VaultFilter.videos =>
        _entries.where((e) => VaultMediaViewerPage.isVideo(e.displayName)).toList(),
      _VaultFilter.files => _entries
          .where((e) =>
              !VaultMediaViewerPage.isImage(e.displayName) &&
              !VaultMediaViewerPage.isVideo(e.displayName))
          .toList(),
    };
  }

  void _toggleSelection(String id) {
    setState(() {
      _selecting = true;
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
        if (_selectedIds.isEmpty) _selecting = false;
      } else {
        _selectedIds.add(id);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_initialized == null) {
      return const DeviceLoadingView(label: 'جاري فتح الخزنة…');
    }

    final key = ref.watch(vaultKeyProvider);

    final Widget content;
    if (_initialized == false) {
      content = _setupView();
    } else if (key == null) {
      content = _unlockView();
    } else {
      content = PopScope(
        canPop: !_selecting,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _selecting) {
            setState(() {
              _selecting = false;
              _selectedIds.clear();
            });
          }
        },
        child: _unlockedView(key),
      );
    }

    return Stack(
      children: [
        content,
        ValueListenableBuilder<_VaultOpProgress?>(
          valueListenable: _opProgress,
          builder: (context, op, _) {
            if (op == null) return const SizedBox.shrink();
            return _VaultProgressOverlay(op: op);
          },
        ),
      ],
    );
  }

  Widget _pinField(
    TextEditingController controller,
    String label, {
    VoidCallback? onSubmitted,
  }) {
    return TextField(
      controller: controller,
      obscureText: _obscurePin,
      keyboardType: TextInputType.number,
      textDirection: TextDirection.ltr,
      maxLength: 12,
      onSubmitted: onSubmitted == null ? null : (_) => onSubmitted(),
      decoration: InputDecoration(
        labelText: label,
        counterText: '',
        prefixIcon: const Icon(Icons.pin_outlined, size: 20),
        suffixIcon: IconButton(
          tooltip: _obscurePin ? 'إظهار' : 'إخفاء',
          onPressed: () => setState(() => _obscurePin = !_obscurePin),
          icon: Icon(
            _obscurePin
                ? Icons.visibility_outlined
                : Icons.visibility_off_outlined,
            size: 20,
          ),
        ),
      ),
    );
  }

  Widget _setupView() {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: ListView(
          padding: const EdgeInsets.all(20),
          shrinkWrap: true,
          children: [
            Center(
              child: Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    colors: [
                      scheme.primary.withValues(alpha: 0.18),
                      DevicePalette.cyan.withValues(alpha: 0.12),
                    ],
                  ),
                  border: Border.all(color: scheme.primary.withValues(alpha: 0.3)),
                ),
                child: Icon(Icons.shield_rounded, size: 32, color: scheme.primary),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'تهيئة الخزنة المشفّرة',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            Text(
              'أنشئ رمز PIN لحماية صورك وملفاتك محليًا بتشفير AES-256-GCM.',
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13.5),
            ),
            const SizedBox(height: 18),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _pinField(_pin, 'رمز PIN جديد (6 أرقام فأكثر)'),
                    const SizedBox(height: 12),
                    _pinField(_confirm, 'تأكيد الرمز', onSubmitted: _createVault),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      BannerNote(
                        message: _error!,
                        tone: StatusTone.danger,
                        icon: Icons.error_outline,
                      ),
                    ],
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      onPressed: _busy ? null : _createVault,
                      icon: _busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.lock_open_rounded),
                      label: Text(_busy ? 'جاري التجهيز…' : 'إنشاء الخزنة'),
                    ),
                  ],
                ),
              ),
            ),
            if (VaultMediaChannel.isSupported) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _busy ? null : _restoreFromBackupFolder,
                icon: const Icon(Icons.restore_rounded),
                label: const Text('استعادة خزنة سابقة من مجلد على الجهاز'),
              ),
            ],
            const SizedBox(height: 14),
            const BannerNote(
              message:
                  'مفتاح التشفير يُحفظ محليًا على جهازك فقط. إذا نسيت رمز PIN فلن يتمكن أي طرف من استعادة المحتوى.',
              icon: Icons.info_outline,
            ),
          ],
        ),
      ),
    );
  }

  Widget _unlockView() {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: ListView(
          padding: const EdgeInsets.all(20),
          shrinkWrap: true,
          children: [
            Center(
              child: Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: scheme.primary.withValues(alpha: 0.12),
                  border: Border.all(color: scheme.primary.withValues(alpha: 0.3)),
                ),
                child: Icon(Icons.enhanced_encryption_rounded, size: 32, color: scheme.primary),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'الخزنة المشفّرة',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              'أدخل رمز PIN لفك تشفير الملفات والصور محليًا.',
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13.5),
            ),
            const SizedBox(height: 20),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _pinField(_pin, 'رمز الخزنة', onSubmitted: _unlock),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      BannerNote(
                        message: _error!,
                        tone: StatusTone.danger,
                        icon: Icons.error_outline,
                      ),
                    ],
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: _busy ? null : _unlock,
                      icon: _busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.lock_open_rounded),
                      label: Text(_busy ? 'جاري الفتح…' : 'فتح الخزنة'),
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

  Widget _unlockedView(SecretKey vaultKey) {
    final scheme = Theme.of(context).colorScheme;
    final totalBytes = _entries.fold<int>(0, (sum, e) => sum + e.sizeBytes);
    final imgCount =
        _entries.where((e) => VaultMediaViewerPage.isImage(e.displayName)).length;
    final vidCount =
        _entries.where((e) => VaultMediaViewerPage.isVideo(e.displayName)).length;
    final fileCount = _entries.length - imgCount - vidCount;
    final filtered = _filteredEntries;
    final repoFuture = _getRepo();
    final selectedTargets =
        filtered.where((e) => _selectedIds.contains(e.id)).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: DevicePalette.emerald.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: const Icon(
                          Icons.verified_user_rounded,
                          color: DevicePalette.emerald,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'الخزنة المشفّرة (${_entries.length})',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Row(
                              children: [
                                Directionality(
                                  textDirection: TextDirection.ltr,
                                  child: Text(
                                    formatBytes(totalBytes),
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: scheme.primary,
                                    ),
                                  ),
                                ),
                                Flexible(
                                  child: Text(
                                    ' · تشفير محلي آمن',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (VaultMediaChannel.isSupported) ...[
                        IconButton.outlined(
                          tooltip: _hasBackupAccess
                              ? 'النسخ الاحتياطي التلقائي مفعّل'
                              : 'النسخ الاحتياطي والحفظ',
                          visualDensity: VisualDensity.compact,
                          onPressed: _busy ? null : _openBackupSheet,
                          icon: Icon(
                            _hasBackupAccess
                                ? Icons.cloud_done_rounded
                                : Icons.backup_outlined,
                            size: 20,
                            color: _hasBackupAccess
                                ? DevicePalette.emerald
                                : null,
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      IconButton.outlined(
                        tooltip: 'قفل الخزنة',
                        visualDensity: VisualDensity.compact,
                        onPressed: _busy ? null : _lock,
                        icon: const Icon(Icons.lock_outline_rounded, size: 20),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: FilledButton.icon(
                          key: const Key('vault-add-button'),
                          onPressed: _busy ? null : _openAddSheet,
                          icon: const Icon(Icons.add_photo_alternate_rounded, size: 20),
                          label: const Text(
                            'إضافة ملفات',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      if (VaultMediaChannel.isSupported && !_hasAllFilesAccess)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
            child: Card(
              color: DevicePalette.amber.withValues(alpha: 0.1),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: [
                    const Icon(
                      Icons.auto_fix_high_rounded,
                      color: DevicePalette.amber,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'فعّل إذن إدارة الملفات مرة واحدة لنقل الصور تلقائيًا بدون رسائل حذف',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: _busy ? null : _enableSilentGalleryMove,
                      child: const Text('تفعيل'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (_entries.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: FilledButton.tonalIcon(
                            key: const Key('vault-restore-all-button'),
                            onPressed: _busy
                                ? null
                                : () => _batchRestoreEntries(
                                      filtered.isNotEmpty ? filtered : _entries,
                                    ),
                            icon: const Icon(Icons.unarchive_rounded, size: 19),
                            label: const Text(
                              'استرجاع',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        if (VaultMediaChannel.isSupported && !_hasAllFilesAccess)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
            child: Card(
              color: DevicePalette.amber.withValues(alpha: 0.1),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: [
                    const Icon(
                      Icons.auto_fix_high_rounded,
                      color: DevicePalette.amber,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'فعّل إذن إدارة الملفات مرة واحدة لنقل الصور تلقائيًا بدون رسائل حذف',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: _busy ? null : _enableSilentGalleryMove,
                      child: const Text('تفعيل'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (_entries.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 38,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        _FilterPill(
                          label: 'الكل (${_entries.length})',
                          selected: _filter == _VaultFilter.all,
                          onTap: () => setState(() => _filter = _VaultFilter.all),
                        ),
                        const SizedBox(width: 6),
                        _FilterPill(
                          label: 'صور ($imgCount)',
                          selected: _filter == _VaultFilter.images,
                          onTap: () => setState(() => _filter = _VaultFilter.images),
                        ),
                        const SizedBox(width: 6),
                        _FilterPill(
                          label: 'فيديو ($vidCount)',
                          selected: _filter == _VaultFilter.videos,
                          onTap: () => setState(() => _filter = _VaultFilter.videos),
                        ),
                        const SizedBox(width: 6),
                        _FilterPill(
                          label: 'ملفات ($fileCount)',
                          selected: _filter == _VaultFilter.files,
                          onTap: () => setState(() => _filter = _VaultFilter.files),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                if (filtered.isNotEmpty) ...[
                  Material(
                    color: _selecting ? scheme.primary : scheme.surface,
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: _busy
                          ? null
                          : () {
                              setState(() {
                                _selecting = !_selecting;
                                if (!_selecting) _selectedIds.clear();
                              });
                            },
                      child: Container(
                        height: 38,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: _selecting
                                ? scheme.primary
                                : scheme.outlineVariant,
                          ),
                        ),
                        child: Icon(
                          _selecting
                              ? Icons.close_rounded
                              : Icons.checklist_rounded,
                          size: 19,
                          color: _selecting
                              ? scheme.onPrimary
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                _ViewModeBar(
                  mode: _viewMode,
                  onChanged: _setViewMode,
                ),
              ],
            ),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: BannerNote(
              message: _error!,
              tone: StatusTone.danger,
              icon: Icons.error_outline,
            ),
          ),
        Expanded(
          child: filtered.isEmpty
              ? DeviceEmptyView(
                  icon: Icons.photo_library_outlined,
                  title: _entries.isEmpty ? 'الخزنة فارغة' : 'لا توجد عناصر في هذا التصنيف',
                  message: _entries.isEmpty
                      ? 'اضغط على «إضافة ملفات» لإخفاء صورك وفيديوهاتك وملفاتك داخل الخزنة.'
                      : 'جرّب اختيار «الكل» أو أضف ملفات جديدة.',
                  action: _entries.isEmpty
                      ? FilledButton.tonalIcon(
                          onPressed: _busy ? null : _openAddSheet,
                          icon: const Icon(Icons.add_photo_alternate_outlined),
                          label: const Text('اختيار من المعرض أو الملفات'),
                        )
                      : null,
                )
              : switch (_viewMode) {
                  _VaultViewMode.grid => GridView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        crossAxisSpacing: 8,
                        mainAxisSpacing: 8,
                        childAspectRatio: 1,
                      ),
                      itemCount: filtered.length,
                      itemBuilder: (context, index) => _buildGridTile(
                        filtered[index],
                        index,
                        filtered,
                        repoFuture,
                        vaultKey,
                      ),
                    ),
                  _VaultViewMode.large => ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                      itemCount: filtered.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 12),
                      itemBuilder: (context, index) => _buildLargeCard(
                        filtered[index],
                        index,
                        filtered,
                        repoFuture,
                        vaultKey,
                      ),
                    ),
                  _VaultViewMode.list => ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                      itemCount: filtered.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, index) => _buildListCard(
                        filtered[index],
                        index,
                        filtered,
                        repoFuture,
                        vaultKey,
                      ),
                    ),
                },
        ),
        if (_selecting)
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              decoration: BoxDecoration(
                color: scheme.surface,
                border: Border(top: BorderSide(color: scheme.outlineVariant)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    blurRadius: 12,
                    offset: const Offset(0, -3),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'محدد ${selectedTargets.length} من ${filtered.length}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          setState(() {
                            if (selectedTargets.length == filtered.length) {
                              _selectedIds.clear();
                            } else {
                              _selectedIds.addAll(filtered.map((e) => e.id));
                            }
                          });
                        },
                        child: Text(
                          selectedTargets.length == filtered.length
                              ? 'إلغاء تحديد الكل'
                              : 'تحديد الكل',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: FilledButton.icon(
                          key: const Key('vault-batch-restore-button'),
                          onPressed: (_busy || selectedTargets.isEmpty)
                              ? null
                              : () => _batchRestoreEntries(selectedTargets),
                          icon: const Icon(Icons.unarchive_rounded, size: 19),
                          label: Text('استرجاع (${selectedTargets.length})'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: FilledButton.tonalIcon(
                          key: const Key('vault-batch-delete-button'),
                          style: FilledButton.styleFrom(
                            backgroundColor:
                                DevicePalette.danger.withValues(alpha: 0.14),
                            foregroundColor: DevicePalette.danger,
                          ),
                          onPressed: (_busy || selectedTargets.isEmpty)
                              ? null
                              : () => _deleteSelected(selectedTargets),
                          icon: const Icon(Icons.delete_outline_rounded, size: 19),
                          label: const Text('حذف'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildGridTile(
    VaultEntry entry,
    int index,
    List<VaultEntry> currentList,
    Future<VaultRepository> repoFuture,
    SecretKey vaultKey,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final isImg = VaultMediaViewerPage.isImage(entry.displayName);
    final isVid = VaultMediaViewerPage.isVideo(entry.displayName);
    final isSelected = _selectedIds.contains(entry.id);

    return GestureDetector(
      onTap: () => _selecting
          ? _toggleSelection(entry.id)
          : _openViewer(index, currentList),
      onLongPress: () => _toggleSelection(entry.id),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected
                ? scheme.primary
                : scheme.outlineVariant.withValues(alpha: 0.7),
            width: isSelected ? 2.5 : 1,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Stack(
            fit: StackFit.expand,
            children: [
              VaultThumbnailView(
                entry: entry,
                repoFuture: repoFuture,
                vaultKey: vaultKey,
                cache: _thumbCache,
                isImage: isImg,
                isVideo: isVid,
                borderRadius: 12,
                iconSize: 30,
              ),
              if (isVid)
                Positioned(
                  bottom: 6,
                  right: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.68),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 16,
                    ),
                  ),
                ),
              if (!isImg && !isVid)
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    color: Colors.black.withValues(alpha: 0.62),
                    child: Text(
                      entry.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 10.5),
                    ),
                  ),
                ),
              if (_selecting)
                Positioned(
                  top: 6,
                  left: 6,
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isSelected
                          ? scheme.primary
                          : Colors.black.withValues(alpha: 0.45),
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                    child: isSelected
                        ? const Icon(Icons.check, size: 15, color: Colors.white)
                        : null,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLargeCard(
    VaultEntry entry,
    int index,
    List<VaultEntry> currentList,
    Future<VaultRepository> repoFuture,
    SecretKey vaultKey,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final isImg = VaultMediaViewerPage.isImage(entry.displayName);
    final isVid = VaultMediaViewerPage.isVideo(entry.displayName);
    final isSelected = _selectedIds.contains(entry.id);

    return Card(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: isSelected ? scheme.primary : scheme.outlineVariant,
          width: isSelected ? 2 : 1,
        ),
      ),
      child: InkWell(
        onTap: () => _selecting
            ? _toggleSelection(entry.id)
            : _openViewer(index, currentList),
        onLongPress: () => _toggleSelection(entry.id),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 16 / 10,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  VaultThumbnailView(
                    entry: entry,
                    repoFuture: repoFuture,
                    vaultKey: vaultKey,
                    cache: _thumbCache,
                    isImage: isImg,
                    isVideo: isVid,
                    borderRadius: 0,
                    iconSize: 44,
                    decodeCacheWidth: 720,
                  ),
                  if (isVid)
                    Center(
                      child: Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.black.withValues(alpha: 0.62),
                          border: Border.all(color: Colors.white, width: 1.5),
                        ),
                        child: const Icon(
                          Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 32,
                        ),
                      ),
                    ),
                  if (_selecting)
                    Positioned(
                      top: 10,
                      left: 10,
                      child: CircleAvatar(
                        radius: 14,
                        backgroundColor: isSelected
                            ? scheme.primary
                            : Colors.black.withValues(alpha: 0.55),
                        child: isSelected
                            ? const Icon(Icons.check, size: 16, color: Colors.white)
                            : const SizedBox.shrink(),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14.5,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Directionality(
                              textDirection: TextDirection.ltr,
                              child: Text(
                                formatBytes(entry.sizeBytes),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: scheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Text(
                              ' · ${formatRelativeTime(entry.importedAt, DateTime.now())}',
                              style: TextStyle(
                                fontSize: 12,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (VaultMediaChannel.isSupported)
                    IconButton(
                      tooltip: 'استرجاع للمعرض',
                      onPressed: _busy ? null : () => _saveSingleToGallery(entry),
                      icon: const Icon(Icons.unarchive_rounded, size: 21),
                    ),
                  _entryMenu(entry),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildListCard(
    VaultEntry entry,
    int index,
    List<VaultEntry> currentList,
    Future<VaultRepository> repoFuture,
    SecretKey vaultKey,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final isImg = VaultMediaViewerPage.isImage(entry.displayName);
    final isVid = VaultMediaViewerPage.isVideo(entry.displayName);
    final isSelected = _selectedIds.contains(entry.id);

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: isSelected ? scheme.primary : scheme.outlineVariant,
          width: isSelected ? 2 : 1,
        ),
      ),
      child: ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        leading: SizedBox(
          width: 54,
          height: 54,
          child: Stack(
            fit: StackFit.expand,
            children: [
              VaultThumbnailView(
                entry: entry,
                repoFuture: repoFuture,
                vaultKey: vaultKey,
                cache: _thumbCache,
                isImage: isImg,
                isVideo: isVid,
                borderRadius: 12,
                iconSize: 24,
              ),
              if (isVid)
                Center(
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.black.withValues(alpha: 0.65),
                    ),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 16,
                    ),
                  ),
                ),
            ],
          ),
        ),
        title: Text(
          entry.displayName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Row(
            children: [
              Directionality(
                textDirection: TextDirection.ltr,
                child: Text(
                  formatBytes(entry.sizeBytes),
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                ' · ${formatRelativeTime(entry.importedAt, DateTime.now())}',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        onTap: () => _selecting
            ? _toggleSelection(entry.id)
            : _openViewer(index, currentList),
        onLongPress: () => _toggleSelection(entry.id),
        trailing: _selecting
            ? Checkbox(
                value: isSelected,
                onChanged: (_) => _toggleSelection(entry.id),
              )
            : _entryMenu(entry),
      ),
    );
  }

  Widget _entryMenu(VaultEntry entry) {
    return PopupMenuButton<String>(
      onSelected: (value) {
        switch (value) {
          case 'gallery':
            _saveSingleToGallery(entry);
          case 'export':
            _export(entry);
          case 'verify':
            _verify(entry);
          case 'delete':
            _delete(entry);
        }
      },
      itemBuilder: (context) => [
        if (VaultMediaChannel.isSupported)
          const PopupMenuItem(
            value: 'gallery',
            child: Text('استرجاع للمعرض والتنزيلات'),
          ),
        const PopupMenuItem(value: 'export', child: Text('تصدير لمكان آخر')),
        const PopupMenuItem(value: 'verify', child: Text('التحقق من السلامة')),
        const PopupMenuItem(value: 'delete', child: Text('حذف من الخزنة')),
      ],
    );
  }
}

class _VaultProgressOverlay extends StatelessWidget {
  const _VaultProgressOverlay({required this.op});

  final _VaultOpProgress op;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (icon, accent) = switch (op.kind) {
      _VaultOpKind.importing => (Icons.enhanced_encryption_rounded, scheme.primary),
      _VaultOpKind.restoring => (Icons.unarchive_rounded, DevicePalette.emerald),
      _VaultOpKind.syncing => (Icons.cloud_sync_rounded, DevicePalette.cyan),
      _VaultOpKind.deleting => (Icons.delete_sweep_rounded, DevicePalette.danger),
      _VaultOpKind.general => (Icons.shield_rounded, scheme.primary),
    };
    final pct = op.progress != null ? (op.progress!.clamp(0.0, 1.0) * 100).round() : null;

    return Positioned.fill(
      child: AbsorbPointer(
        child: Container(
          color: Colors.black.withValues(alpha: 0.52),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Card(
              elevation: 8,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(22),
                side: BorderSide(color: scheme.outlineVariant),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 54,
                        height: 54,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: accent.withValues(alpha: 0.14),
                        ),
                        child: Icon(icon, color: accent, size: 28),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      op.title,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15.5,
                      ),
                    ),
                    if (op.subtitle != null && op.subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        op.subtitle!,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: op.progress,
                        minHeight: 8,
                        color: accent,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          op.totalCount != null && op.currentIndex != null
                              ? '${op.currentIndex} من ${op.totalCount} ملف'
                              : 'جاري التنفيذ…',
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (pct != null)
                          Text(
                            '$pct%',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: accent,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SelectableDestinationCard extends StatelessWidget {
  const _SelectableDestinationCard({
    required this.selected,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final bool selected;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected
          ? scheme.primary.withValues(alpha: 0.08)
          : scheme.surfaceContainerHighest.withValues(alpha: 0.35),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? scheme.primary : scheme.outlineVariant,
              width: selected ? 1.8 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(icon, color: selected ? scheme.primary : scheme.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_unchecked_rounded,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ViewModeBar extends StatelessWidget {
  const _ViewModeBar({
    required this.mode,
    required this.onChanged,
  });

  final _VaultViewMode mode;
  final ValueChanged<_VaultViewMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget btn(_VaultViewMode target, IconData icon, String tip) {
      final active = mode == target;
      return InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => onChanged(target),
        child: Tooltip(
          message: tip,
          child: Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: active ? scheme.primary : Colors.transparent,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(
              icon,
              size: 17,
              color: active ? scheme.onPrimary : scheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          btn(_VaultViewMode.grid, Icons.grid_view_rounded, 'عرض شبكة'),
          btn(_VaultViewMode.large, Icons.view_agenda_outlined, 'صور كبيرة'),
          btn(_VaultViewMode.list, Icons.view_list_rounded, 'قائمة'),
        ],
      ),
    );
  }
}

class _ImportSourceTile extends StatelessWidget {
  const _ImportSourceTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: color, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
      showCheckmark: false,
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
        color: selected ? scheme.onPrimary : scheme.onSurface,
      ),
      selectedColor: scheme.primary,
      backgroundColor: scheme.surface,
      side: BorderSide(color: selected ? scheme.primary : scheme.outlineVariant),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
    );
  }
}
