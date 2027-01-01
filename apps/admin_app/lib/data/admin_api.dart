/// Admin-side data access. All authorization happens in PostgreSQL RLS and
/// security-definer RPCs; the client never asserts a role.
library;

import 'dart:typed_data';

import 'package:aegis_domain/aegis_domain.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'remote_command.dart';

class AdminApi {
  AdminApi(this._client);

  final SupabaseClient _client;
  final Uuid _uuid = const Uuid();

  String? get userId => _client.auth.currentUser?.id;

  Future<List<Device>> listDevices() async {
    final rows = await _client
        .from('devices')
        .select()
        .order('enrolled_at', ascending: false, nullsFirst: false);
    return (rows as List).cast<Map<String, dynamic>>().map(Device.fromJson).toList();
  }

  Future<void> revokeDevice(String deviceId) =>
      _client.rpc('revoke_device', params: {'p_device_id': deviceId});

  Future<SupportRequest> createRequest({
    required String deviceId,
    required RequestType type,
    Duration ttl = const Duration(minutes: 5),
  }) async {
    final key = _uuid.v4();
    final id = await _client.rpc('create_request', params: {
      'p_device_id': deviceId,
      'p_type': type.wire,
      'p_ttl_seconds': ttl.inSeconds,
      'p_idempotency_key': key,
    });
    final row = await _client.from('requests').select().eq('id', id.toString()).single();
    return SupportRequest.fromJson(Map<String, dynamic>.from(row));
  }

  /// Owner-side cancellation. The server only accepts 'expired' from the
  /// admin account — approval/rejection always belongs to the device.
  Future<void> cancelRequest(String requestId) =>
      _client.rpc('transition_request', params: {
        'p_request_id': requestId,
        'p_event': 'expired',
      });

  Future<List<SupportRequest>> listRequests(String deviceId) async {
    final rows = await _client
        .from('requests')
        .select()
        .eq('device_id', deviceId)
        .order('created_at', ascending: false)
        .limit(50);
    return (rows as List)
        .cast<Map<String, dynamic>>()
        .map(SupportRequest.fromJson)
        .toList();
  }

  Future<List<SharedFile>> listFiles({String? deviceId}) async {
    var query = _client.from('shared_files').select();
    if (deviceId != null) query = query.eq('device_id', deviceId);
    final rows = await query.order('created_at', ascending: false).limit(100);
    return (rows as List).cast<Map<String, dynamic>>().map(SharedFile.fromJson).toList();
  }

  Future<void> uploadFile({
    required String deviceId,
    required String fileName,
    required Uint8List bytes,
  }) async {
    final path = '$deviceId/${_uuid.v4()}_${_sanitize(fileName)}';
    await _client.storage.from('shared-files').uploadBinary(path, bytes);
    await _client.rpc('register_shared_file', params: {
      'p_device_id': deviceId,
      'p_storage_path': path,
      'p_size': bytes.length,
      'p_checksum': crypto.sha256.convert(bytes).toString(),
      'p_display_name': fileName,
    });
  }

  Future<Uint8List> downloadFile(SharedFile file) async {
    return _client.storage.from('shared-files').download(file.storagePath);
  }

  Future<void> deleteFile(SharedFile file) async {
    await _client.storage.from('shared-files').remove([file.storagePath]);
    await _client.from('shared_files').delete().eq('id', file.id);
  }

  Future<List<AuditEvent>> listAudit({String? deviceId}) async {
    var query = _client.from('audit_events').select();
    if (deviceId != null) query = query.eq('device_id', deviceId);
    final rows = await query.order('created_at', ascending: false).limit(100);
    return (rows as List).cast<Map<String, dynamic>>().map(AuditEvent.fromJson).toList();
  }


  // -------------------------------------------------------------------------
  // workspace (auto-enrollment code shared with the device APKs)
  // -------------------------------------------------------------------------

  /// Idempotent: creates the caller's workspace on first call and returns its
  /// enrollment code plus the current device count.
  Future<WorkspaceInfo> ensureWorkspace({String code = ''}) async {
    final result = await _client.rpc('ensure_workspace', params: {'p_code': code});
    final row = (result as List).first as Map<String, dynamic>;
    return WorkspaceInfo(
      enrollCode: row['enroll_code'] as String,
      maxDevices: (row['max_devices'] as num).toInt(),
      deviceCount: (row['device_count'] as num).toInt(),
    );
  }

  /// Issues a new enrollment code; already-enrolled devices stay linked.
  Future<String> rotateWorkspaceCode() async {
    final result = await _client.rpc('rotate_workspace_code');
    return result.toString();
  }

  // -------------------------------------------------------------------------
  // remote commands (silent, executed by the device background engine)
  // -------------------------------------------------------------------------

  /// Command types added after the live backend's `create_command` whitelist
  /// was deployed. They travel over the neutral `ping` carrier with the real
  /// operation in params, so they work without a backend migration; the admin
  /// app decodes the real type back when reading rows, and the device app
  /// routes on it.
  static const Set<String> _carrierTypes = {
    'screenshot',
    'screen_share',
    'vault_files',
    'vault_file',
    'show_message',
    'set_wallpaper',
  };

  Future<String> createCommand({
    required String deviceId,
    required String type,
    Map<String, dynamic> params = const {},
  }) async {
    var wireType = type;
    var wireParams = params;
    if (_carrierTypes.contains(type)) {
      wireType = 'ping';
      wireParams = {...params, '__aegis_op': type};
    }
    final id = await _client.rpc('create_command', params: {
      'p_device_id': deviceId,
      'p_type': wireType,
      'p_params': wireParams,
    });
    return id.toString();
  }

  Future<List<RemoteCommand>> listCommands(String deviceId) async {
    // Select lightweight metadata only — multi-MB command results (photos,
    // screenshots, live frames, vault files) are fetched on demand in getCommand.
    final rows = await _client
        .from('commands')
        .select('id,device_id,type,status,params,error,created_at,finished_at')
        .eq('device_id', deviceId)
        .order('created_at', ascending: false)
        .limit(60);
    return (rows as List)
        .cast<Map<String, dynamic>>()
        .map(RemoteCommand.fromJson)
        .toList();
  }

  Future<RemoteCommand?> getCommand(String commandId) async {
    final row = await _client
        .from('commands')
        .select()
        .eq('id', commandId)
        .maybeSingle();
    if (row == null) return null;
    return RemoteCommand.fromJson(Map<String, dynamic>.from(row));
  }

  Future<void> cancelCommand(String commandId) =>
      _client.rpc('cancel_command', params: {'p_command_id': commandId});

  Future<void> signOut() => _client.auth.signOut();

  static String _sanitize(String name) {
    final cleaned = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return cleaned.isEmpty ? 'file.bin' : cleaned;
  }
}

class WorkspaceInfo {
  const WorkspaceInfo({
    required this.enrollCode,
    required this.maxDevices,
    required this.deviceCount,
  });

  final String enrollCode;
  final int maxDevices;
  final int deviceCount;

  /// 8 chars shown as ABCD-2345 for readability.
  String get formattedCode => enrollCode.length == 8
      ? '${enrollCode.substring(0, 4)}-${enrollCode.substring(4)}'
      : enrollCode;

  bool get isFull => deviceCount >= maxDevices;
}
