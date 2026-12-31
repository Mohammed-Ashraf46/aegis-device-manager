/// Device inventory models.
library;

enum DevicePlatform {
  android,
  ios,
  windows,
  linux,
  macos;

  static DevicePlatform fromWire(String value) =>
      DevicePlatform.values.firstWhere(
        (p) => p.name == value,
        orElse: () => DevicePlatform.android,
      );
}

enum DeviceStatus {
  /// Never redeemed an enrollment invitation.
  pending,

  /// Enrolled and seen recently.
  online,

  /// Enrolled but heartbeat is older than the staleness window.
  stale,

  /// Owner revoked access; no new sessions may be created.
  revoked,
}

class Device {
  const Device({
    required this.id,
    required this.ownerId,
    required this.publicLabel,
    required this.platform,
    this.enrolledAt,
    this.revokedAt,
    this.lastSeenAt,
    this.deviceInfo = const {},
  });

  final String id;
  final String ownerId;
  final String publicLabel;
  final DevicePlatform platform;
  final DateTime? enrolledAt;
  final DateTime? revokedAt;
  final DateTime? lastSeenAt;

  /// Structured info reported by the device: model, android_version, sdk_int,
  /// battery_level, … Free-form JSON; unknown keys are ignored by the UI.
  final Map<String, dynamic> deviceInfo;

  /// A device is considered stale when the last heartbeat is older than
  /// [staleAfter]. Online/stale is a UI hint only: realtime delivery is not
  /// guaranteed, so the server remains the source of truth for every write.
  DeviceStatus statusAt(DateTime now, {Duration staleAfter = const Duration(minutes: 2)}) {
    if (revokedAt != null) return DeviceStatus.revoked;
    if (enrolledAt == null || lastSeenAt == null) return DeviceStatus.pending;
    final age = now.difference(lastSeenAt!);
    if (age.isNegative || age <= staleAfter) return DeviceStatus.online;
    return DeviceStatus.stale;
  }

  factory Device.fromJson(Map<String, dynamic> json) => Device(
        id: json['id'] as String,
        ownerId: json['owner_id'] as String,
        publicLabel: (json['public_label'] as String?) ?? 'Unnamed device',
        platform: DevicePlatform.fromWire((json['platform'] as String?) ?? 'android'),
        enrolledAt: _parseDate(json['enrolled_at']),
        revokedAt: _parseDate(json['revoked_at']),
        lastSeenAt: _parseDate(json['last_seen_at']),
        deviceInfo: (json['device_info'] as Map?)?.cast<String, dynamic>() ?? const {},
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'owner_id': ownerId,
        'public_label': publicLabel,
        'platform': platform.name,
        'enrolled_at': enrolledAt?.toUtc().toIso8601String(),
        'revoked_at': revokedAt?.toUtc().toIso8601String(),
        'last_seen_at': lastSeenAt?.toUtc().toIso8601String(),
        'device_info': deviceInfo,
      };

  Device copyWith({
    String? publicLabel,
    DateTime? enrolledAt,
    DateTime? revokedAt,
    DateTime? lastSeenAt,
    Map<String, dynamic>? deviceInfo,
  }) =>
      Device(
        id: id,
        ownerId: ownerId,
        publicLabel: publicLabel ?? this.publicLabel,
        platform: platform,
        enrolledAt: enrolledAt ?? this.enrolledAt,
        revokedAt: revokedAt ?? this.revokedAt,
        lastSeenAt: lastSeenAt ?? this.lastSeenAt,
        deviceInfo: deviceInfo ?? this.deviceInfo,
      );
}

DateTime? _parseDate(Object? value) {
  if (value == null) return null;
  if (value is DateTime) return value;
  return DateTime.tryParse(value.toString())?.toLocal();
}
