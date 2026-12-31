/// Enrollment invitation metadata (never stores the raw token server-side).
library;

class EnrollmentRecord {
  const EnrollmentRecord({
    required this.id,
    required this.tokenHash,
    required this.expiresAt,
    this.deviceId,
    this.consumedAt,
  });

  final String id;
  final String tokenHash;
  final String? deviceId;
  final DateTime expiresAt;
  final DateTime? consumedAt;

  factory EnrollmentRecord.fromJson(Map<String, dynamic> json) => EnrollmentRecord(
        id: json['id'] as String,
        tokenHash: json['token_hash'] as String,
        deviceId: json['device_id'] as String?,
        expiresAt: DateTime.parse(json['expires_at'] as String).toLocal(),
        consumedAt: json['consumed_at'] == null
            ? null
            : DateTime.parse(json['consumed_at'] as String).toLocal(),
      );

  bool isRedeemableAt(DateTime now) => consumedAt == null && now.isBefore(expiresAt);
}
