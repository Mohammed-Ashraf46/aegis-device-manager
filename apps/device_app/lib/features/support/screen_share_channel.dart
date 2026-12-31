import 'package:flutter/services.dart';

/// Bridge to the Android side of the screen-sharing prototype.
///
/// The native side is deliberately thin: it can only launch the *official*
/// MediaProjection consent dialog. It never starts capture on its own, and the
/// Dart side shows a persistent indicator plus a stop control while active.
class ScreenShareChannel {
  static const MethodChannel _channel = MethodChannel('com.aegis.device/screen_share');

  Future<bool> isSupported() async {
    try {
      final result = await _channel.invokeMethod<bool>('isSupported');
      return result ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Shows the OS consent prompt. Returns true only if the user approved it.
  Future<bool> requestConsent() async {
    try {
      final result = await _channel.invokeMethod<bool>('requestConsent');
      return result ?? false;
    } on MissingPluginException {
      throw const ScreenShareUnavailable('Screen sharing is not available in this build.');
    } on PlatformException catch (error) {
      throw ScreenShareUnavailable(error.message ?? 'Consent request failed.');
    }
  }

  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // Nothing to stop.
    } on PlatformException {
      // Stop is best-effort; the OS tears the projection down anyway.
    }
  }
}

class ScreenShareUnavailable implements Exception {
  const ScreenShareUnavailable(this.message);
  final String message;
  @override
  String toString() => message;
}
