/// Reads optional Supabase configuration strictly from compile-time
/// `--dart-define` values (`SUPABASE_URL`, `SUPABASE_ANON_KEY`).
///
/// Security rules:
/// - Never embed a `service_role` key in client code.
/// - Never read or commit `.env` secrets inside the Flutter bundle.
/// - When either value is missing, the app boots and operates 100% locally in
///   offline owner mode (`OFF-05`).
class SupabaseConfig {
  const SupabaseConfig({required this.url, required this.anonKey});

  final String url;
  final String anonKey;

  static const String _envUrl = String.fromEnvironment('SUPABASE_URL');
  static const String _envAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  /// Loads config from `--dart-define` flags.
  factory SupabaseConfig.fromEnvironment() {
    return const SupabaseConfig(url: _envUrl, anonKey: _envAnonKey);
  }

  /// True when both a non-empty HTTPS/HTTP URL and public anon key are set.
  bool get isConfigured {
    final trimmedUrl = url.trim();
    final trimmedKey = anonKey.trim();
    if (trimmedUrl.isEmpty || trimmedKey.isEmpty) return false;
    final uri = Uri.tryParse(trimmedUrl);
    return uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty;
  }

  /// Guards against accidentally passing a JWT `service_role` key or newer
  /// `sb_secret_` server key in a `--dart-define`. Returns false if the key
  /// matches either pattern.
  bool get isSafeClientKey {
    final trimmed = anonKey.trim();
    final lower = trimmed.toLowerCase();
    // Lightweight guard only; full validation happens server-side via RLS.
    return !lower.contains('service_role') && !lower.startsWith('sb_secret_');
  }
}
