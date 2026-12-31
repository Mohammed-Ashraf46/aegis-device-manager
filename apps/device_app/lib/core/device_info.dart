/// Collects the basic device facts shown in the admin app (model, Android
/// version, battery…). Nothing here is sensitive on its own and everything is
/// best-effort: a failing plugin simply leaves that key out.
library;

import 'dart:io';

import 'package:battery_plus/battery_plus.dart';
import 'package:device_info_plus/device_info_plus.dart';

class DeviceInfoCollector {
  static Future<Map<String, dynamic>> collect() async {
    final info = <String, dynamic>{
      'app_version': '0.1.0',
      'platform': Platform.operatingSystem,
      'collected_at': DateTime.now().toUtc().toIso8601String(),
    };

    try {
      final plugin = DeviceInfoPlugin();
      if (Platform.isAndroid) {
        final android = await plugin.androidInfo;
        info['manufacturer'] = android.manufacturer;
        info['brand'] = android.brand;
        info['model'] = android.model;
        info['device'] = android.device;
        info['android_version'] = android.version.release;
        info['sdk_int'] = android.version.sdkInt;
        info['is_physical'] = android.isPhysicalDevice;
      } else if (Platform.isIOS) {
        final ios = await plugin.iosInfo;
        info['model'] = ios.utsname.machine;
        info['ios_version'] = ios.systemVersion;
        info['is_physical'] = ios.isPhysicalDevice;
      } else {
        final generic = await plugin.deviceInfo;
        info['model'] = generic.data['model'] ?? generic.data['productName'];
      }
    } catch (_) {
      // leave the keys out; the heartbeat still works
    }

    try {
      final battery = Battery();
      info['battery_level'] = await battery.batteryLevel;
      info['battery_state'] = (await battery.batteryState).name;
    } catch (_) {}

    return info;
  }

  /// Short human label for new device rows: "samsung SM-G991B".
  static String labelFrom(Map<String, dynamic> info) {
    final brand = (info['brand'] ?? info['manufacturer'] ?? '').toString().trim();
    final model = (info['model'] ?? '').toString().trim();
    final combined = [brand, model].where((s) => s.isNotEmpty).join(' ');
    return combined.isEmpty ? 'Android device' : combined;
  }
}
