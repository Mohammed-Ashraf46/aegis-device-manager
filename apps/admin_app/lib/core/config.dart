/// Build-time configuration for the admin app. Only the public anon key is
/// ever embedded — the service-role key must stay on the server.
library;

class AdminConfig {
  static const String supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const String supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  /// Optional: the enrollment code baked into the device APKs. When set, the
  /// first sign-in claims exactly this code for the workspace.
  static const String enrollCode = String.fromEnvironment('ENROLL_CODE');

  static bool get isConfigured =>
      supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;
}
