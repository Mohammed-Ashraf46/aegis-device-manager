/// Shared-file metadata and audit records.
library;

class SharedFile {
  const SharedFile({
    required this.id,
    required this.deviceId,
    required this.ownerId,
    required this.storagePath,
    required this.sizeBytes,
    required this.checksum,
    required this.createdAt,
    this.displayName,
  });

  final String id;
  final String deviceId;
  final String ownerId;
  final String storagePath;
  final int sizeBytes;
  final String checksum;
  final DateTime createdAt;
  final String? displayName;

  factory SharedFile.fromJson(Map<String, dynamic> json) => SharedFile(
        id: json['id'] as String,
        deviceId: json['device_id'] as String,
        ownerId: json['owner_id'] as String,
        storagePath: json['storage_path'] as String,
        sizeBytes: (json['size_bytes'] as num).toInt(),
        checksum: json['checksum'] as String,
        createdAt: DateTime.parse(json['created_at'] as String).toLocal(),
        displayName: json['display_name'] as String?,
      );
}

class AuditEvent {
  const AuditEvent({
    required this.id,
    required this.deviceId,
    required this.actorId,
    required this.action,
    required this.outcome,
    required this.createdAt,
  });

  final String id;
  final String? deviceId;
  final String? actorId;
  final String action;
  final String outcome;
  final DateTime createdAt;

  factory AuditEvent.fromJson(Map<String, dynamic> json) => AuditEvent(
        id: json['id'] as String,
        deviceId: json['device_id'] as String?,
        actorId: json['actor_id'] as String?,
        action: json['action'] as String,
        outcome: json['outcome'] as String,
        createdAt: DateTime.parse(json['created_at'] as String).toLocal(),
      );
}

class EnrollmentInvitation {
  const EnrollmentInvitation({
    required this.id,
    required this.token,
    required this.expiresAt,
    this.deviceId,
  });

  final String id;
  final String token;
  final DateTime expiresAt;
  final String? deviceId;
}
