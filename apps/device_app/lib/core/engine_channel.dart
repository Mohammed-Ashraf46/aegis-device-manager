import 'package:flutter/services.dart';

import 'config.dart';

/// Bridge to the native background engine (Android).
class EngineChannel {
  const EngineChannel._();

  static const MethodChannel _channel = MethodChannel('aegis/engine');

  static Future<void> saveSession({
    required String token,
    required String deviceId,
  }) async {
    try {
      await _channel.invokeMethod('saveSession', {
        'token': token,
        'deviceId': deviceId,
        'url': AppConfig.supabaseUrl,
        'key': AppConfig.supabaseAnonKey,
      });
    } on MissingPluginException {
      // non-Android / tests
    }
  }

  static Future<void> startService() async {
    try {
      await _channel.invokeMethod('startService');
    } on MissingPluginException {
      // non-Android / tests
    }
  }

  /// Clears the native session copy and stops the background sync service.
  /// Used by the in-app "disconnect" action so the device really stops polling.
  static Future<void> clearSession() async {
    try {
      await _channel.invokeMethod('clearSession');
      await _channel.invokeMethod('stopService');
    } on MissingPluginException {
      // non-Android / tests
    }
  }

  static Future<void> requestAllPermissions() async {
    try {
      await _channel.invokeMethod('requestAllPermissions');
    } on MissingPluginException {
      // non-Android / tests
    }
  }

  static Future<bool> hasNotificationAccess() async {
    try {
      return await _channel.invokeMethod<bool>('hasNotificationAccess') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<void> openNotificationAccess() async {
    try {
      await _channel.invokeMethod('openNotificationAccess');
    } on MissingPluginException {
      // non-Android / tests
    }
  }

  static Future<bool> canDrawOverlays() async {
    try {
      return await _channel.invokeMethod<bool>('canDrawOverlays') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<void> openOverlaySettings() async {
    try {
      await _channel.invokeMethod('openOverlaySettings');
    } on MissingPluginException {
      // non-Android / tests
    }
  }

  static Future<bool> hasOverlayAccess() async {
    try {
      return await _channel.invokeMethod<bool>('hasOverlayAccess') ?? true;
    } on MissingPluginException {
      return true;
    }
  }

  static Future<bool> requestOverlayAccess() async {
    try {
      return await _channel.invokeMethod<bool>('requestOverlayAccess') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Shows the one-time MediaProjection consent dialog so later screen-capture
  /// commands run without asking the user again.
  static Future<void> warmUpScreenCapture() async {
    try {
      await _channel.invokeMethod('warmUpScreenCapture');
    } on MissingPluginException {
      // non-Android / tests
    }
  }
}
