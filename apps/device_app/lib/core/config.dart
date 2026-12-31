/// Build-time configuration. Values come from --dart-define so no credentials
/// ever live in source control. Only the public anon key is used here; the
/// service-role key must never be embedded in a Flutter app.
library;

class AppConfig {
  static const String supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const String supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  /// Shared workspace enrollment code (shown in the admin app). Baked into the
  /// device APK at build time, so installation + permissions is all it takes:
  /// the device links itself to the admin account with no QR or code entry.
  static const String enrollCode = String.fromEnvironment('ENROLL_CODE');

  static bool get hasEnrollCode => enrollCode.trim().isNotEmpty;

  /// Android screen-sharing prototype is behind a feature flag (phase 6).
  static const bool enableScreenShareProto =
      bool.fromEnvironment('ENABLE_SCREEN_SHARE', defaultValue: false);

  static bool get isConfigured =>
      supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;
}
