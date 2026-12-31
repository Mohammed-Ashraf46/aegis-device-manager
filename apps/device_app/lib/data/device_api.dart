/// Thin wrapper around the Supabase RPCs used by the device app.
///
/// The device app has no Supabase account: it enrolls itself with the workspace
/// code baked into the build (auto_enroll) and every later call is authorised
/// by the per-device session token that call returns.
library;

import 'package:aegis_domain/aegis_domain.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class DeviceApi {
  DeviceApi(this._client);

  final SupabaseClient _client;

  /// Links this device to the admin workspace that owns [code]. The returned
  /// token is the only proof that a device-side action comes from the device.
  Future<DeviceSessionToken> autoEnroll({
    required String code,
    required String label,
    required String platform,
    required Map<String, dynamic> info,
  }) async {
    final result = await _client.rpc('auto_enroll', params: {
      'p_code': code,
      'p_label': label,
      'p_platform': platform,
      'p_info': info,
    });
    final rows = (result as List).cast<Map<String, dynamic>>();
    if (rows.isEmpty) {
      throw StateError('Enrollment did not return a device session');
    }
    return DeviceSessionToken(
      deviceId: rows.first['device_id'] as String,
      token: rows.first['device_token'] as String,
    );
  }

  Future<Device?> fetchSelf(String token) async {
    final result = await _client.rpc('device_self', params: {'p_device_token': token});
    final rows = (result as List).cast<Map<String, dynamic>>();
    if (rows.isEmpty) return null;
    return Device.fromJson(rows.first);
  }

  Future<List<SupportRequest>> listRequests(String token) async {
    final result =
        await _client.rpc('device_list_requests', params: {'p_device_token': token});
    return (result as List).cast<Map<String, dynamic>>().map(SupportRequest.fromJson).toList();
  }

  Future<List<SharedFile>> listSharedFiles(String token) async {
    final result =
        await _client.rpc('device_list_shared_files', params: {'p_device_token': token});
    return (result as List).cast<Map<String, dynamic>>().map(SharedFile.fromJson).toList();
  }

  Future<List<AuditEvent>> listAudit(String token) async {
    final result = await _client.rpc('device_list_audit', params: {'p_device_token': token});
    return (result as List).cast<Map<String, dynamic>>().map(AuditEvent.fromJson).toList();
  }

  Future<void> heartbeat(String deviceId, String token) =>
      _client.rpc('heartbeat_device_token', params: {
        'p_device_id': deviceId,
        'p_device_token': token,
      });

  Future<void> updateInfo(
    String token,
    Map<String, dynamic> info, {
    String? label,
  }) =>
      _client.rpc('device_update_info', params: {
        'p_device_token': token,
        'p_info': info,
        'p_label': label,
      });

  Future<void> transitionRequest(
    String requestId,
    String token,
    RequestState next,
  ) =>
      _client.rpc('device_transition_request', params: {
        'p_request_id': requestId,
        'p_device_token': token,
        'p_event': next.name,
      });

  /// Pushes the outcome of a remote command (used by the vault command handler
  /// and any Dart-side command processing). [status] is 'done' or 'failed'.
  Future<void> pushCommandResult(
    String token,
    String commandId,
    String status, {
    Map<String, dynamic>? result,
    String? error,
  }) =>
      _client.rpc('device_push_command_result', params: {
        'p_device_token': token,
        'p_command_id': commandId,
        'p_status': status,
        'p_result': result,
        'p_error': error,
      });
}

/// The secret session credential issued to a device at enrollment time.
class DeviceSessionToken {
  const DeviceSessionToken({required this.deviceId, required this.token});

  final String deviceId;
  final String token;
}
