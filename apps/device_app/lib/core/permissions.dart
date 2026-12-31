/// The permissions the device app asks for on first launch.
library;

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

class OnboardingPermission {
  const OnboardingPermission({
    required this.permission,
    required this.title,
    required this.reason,
    required this.icon,
    this.required = true,
  });

  final Permission permission;
  final String title;
  final String reason;
  final IconData icon;

  /// Optional permissions never block the app from starting.
  final bool required;
}

class AegisPermissions {
  static const List<OnboardingPermission> all = [
    OnboardingPermission(
      permission: Permission.notification,
      title: 'الإشعارات',
      reason: 'عشان توصلك تنبيهات الجهاز والطلبات الجديدة.',
      icon: Icons.notifications_active_outlined,
    ),
    OnboardingPermission(
      permission: Permission.camera,
      title: 'الكاميرا',
      reason: 'لما يطلب الأدمن صورة من الجهاز — وبموافقتك في كل مرة.',
      icon: Icons.photo_camera_outlined,
    ),
    OnboardingPermission(
      permission: Permission.microphone,
      title: 'الميكروفون',
      reason: 'لما يطلب الأدمن تسجيل صوتي — وبموافقتك في كل مرة.',
      icon: Icons.mic_none_outlined,
    ),
    OnboardingPermission(
      permission: Permission.locationWhenInUse,
      title: 'الموقع',
      reason: 'لمشاركة موقع الجهاز عند الطلب.',
      icon: Icons.location_on_outlined,
    ),
    OnboardingPermission(
      permission: Permission.photos,
      title: 'الصور والملفات',
      reason: 'لمشاركة الملفات اللي تختارها بنفسك.',
      icon: Icons.photo_library_outlined,
    ),
    OnboardingPermission(
      permission: Permission.ignoreBatteryOptimizations,
      title: 'التشغيل في الخلفية',
      reason: 'مُستحسن: عشان يفضل التطبيق شغال ومتقطعش.',
      icon: Icons.battery_charging_full_outlined,
      required: false,
    ),
  ];

  static List<OnboardingPermission> get requiredOnly =>
      all.where((p) => p.required).toList(growable: false);

  static Future<Map<Permission, PermissionStatus>> statuses() async {
    final map = <Permission, PermissionStatus>{};
    for (final item in all) {
      try {
        map[item.permission] = await item.permission.status;
      } catch (_) {
        map[item.permission] = PermissionStatus.denied;
      }
    }
    return map;
  }

  static bool allRequiredGranted(Map<Permission, PermissionStatus> statuses) {
    for (final item in requiredOnly) {
      final status = statuses[item.permission];
      if (status != null && status.isGranted) continue;
      return false;
    }
    return true;
  }
}
