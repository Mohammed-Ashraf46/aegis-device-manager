/// Support-request entity. There is deliberately no generic "command" type:
/// every request maps to a specific, consent-gated capability.
library;

enum RequestType {
  screenShare,
  cameraSnapshot,
  audioClip,
  filePull,
  locationPing;

  static RequestType fromWire(String value) => switch (value) {
        'screen_share' => RequestType.screenShare,
        'camera_snapshot' => RequestType.cameraSnapshot,
        'audio_clip' => RequestType.audioClip,
        'file_pull' => RequestType.filePull,
        'location_ping' => RequestType.locationPing,
        _ => throw ArgumentError.value(value, 'type', 'unsupported request type'),
      };

  String get wire => switch (this) {
        RequestType.screenShare => 'screen_share',
        RequestType.cameraSnapshot => 'camera_snapshot',
        RequestType.audioClip => 'audio_clip',
        RequestType.filePull => 'file_pull',
        RequestType.locationPing => 'location_ping',
      };

  String get label => switch (this) {
        RequestType.screenShare => 'Share screen',
        RequestType.cameraSnapshot => 'Take a photo',
        RequestType.audioClip => 'Record audio clip',
        RequestType.filePull => 'Share a selected file',
        RequestType.locationPing => 'Share location',
      };

  /// Whether the device app can actually fulfil this request today.
  /// Types that are not implemented are never offered as working features.
  bool get isAvailable => this == RequestType.screenShare;
}

enum RequestState {
  created,
  delivered,
  accepted,
  rejected,
  expired,
  completed,
  failed;

  bool get isTerminal =>
      this == RequestState.rejected ||
      this == RequestState.expired ||
      this == RequestState.completed ||
      this == RequestState.failed;
}

class SupportRequest {
  const SupportRequest({
    required this.id,
    required this.deviceId,
    required this.actorId,
    required this.type,
    required this.state,
    required this.createdAt,
    required this.expiresAt,
    required this.idempotencyKey,
  });

  final String id;
  final String deviceId;
  final String actorId;
  final RequestType type;
  final RequestState state;
  final DateTime createdAt;
  final DateTime expiresAt;
  final String idempotencyKey;

  factory SupportRequest.fromJson(Map<String, dynamic> json) => SupportRequest(
        id: json['id'] as String,
        deviceId: json['device_id'] as String,
        actorId: json['actor_id'] as String,
        type: RequestType.fromWire(json['type'] as String),
        state: RequestState.values.byName(json['state'] as String),
        createdAt: DateTime.parse(json['created_at'] as String).toLocal(),
        expiresAt: DateTime.parse(json['expires_at'] as String).toLocal(),
        idempotencyKey: json['idempotency_key'] as String,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'device_id': deviceId,
        'actor_id': actorId,
        'type': type.wire,
        'state': state.name,
        'created_at': createdAt.toUtc().toIso8601String(),
        'expires_at': expiresAt.toUtc().toIso8601String(),
        'idempotency_key': idempotencyKey,
      };

  bool isExpiredAt(DateTime now) =>
      !state.isTerminal && !now.isBefore(expiresAt) && state != RequestState.accepted;
}
