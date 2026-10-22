import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import 'api_client.dart';
import 'local_access_service.dart';
import '../utils/api_exception.dart';

/// Result of a sign-in attempt
enum SignInResult {
  /// Signed in, session cookie stored
  success,

  /// Password was right but the account has 2FA: a code is needed
  twoFactorRequired,
}

/// Authentication service (Better Auth over HTTPS, cookie session).
///
/// The session cookie (named __Secure-better-auth.session_token over HTTPS)
/// is kept by the cookie jar; the app never reads or matches its name.
/// The password is never stored on the phone.
class AuthService {
  final ApiClient _apiClient = ApiClient();
  SharedPreferences? _prefs;

  /// Initialize the auth service
  Future<void> initialize() async {
    _prefs = await SharedPreferences.getInstance();
    await _apiClient.initialize();

    // Older app versions stored the login password in plain text. Remove it.
    await _prefs?.remove(AppConfig.legacyDashboardUsernameKey);
    await _prefs?.remove(AppConfig.legacyDashboardPasswordKey);
  }

  /// Sign in with email and password
  Future<SignInResult> signIn({
    required String email,
    required String password,
    bool keepLoggedIn = false,
  }) async {
    final response = await _apiClient.post(
      AppConfig.signInEndpoint,
      data: {'email': email, 'password': password},
    );

    final data = response.data;
    await _saveKeepLoggedIn(keepLoggedIn);

    if (data is Map && data['twoFactorRedirect'] == true) {
      return SignInResult.twoFactorRequired;
    }

    if (await _hasValidSession()) {
      await _saveSessionState(true);
      return SignInResult.success;
    }

    throw ApiException(
      message: _serverMessage(data) ?? 'Login failed. Please try again.',
      statusCode: response.statusCode,
    );
  }

  /// Ask the server to email a 2FA code
  Future<void> sendTwoFactorEmailCode() async {
    await _apiClient.post(AppConfig.sendOtpEndpoint, data: {});
  }

  /// Finish 2FA sign-in with a code.
  /// [authenticatorApp] true = code from an authenticator app (TOTP),
  /// false = code sent by email (OTP).
  Future<void> verifyTwoFactor({
    required String code,
    required bool authenticatorApp,
  }) async {
    await _apiClient.post(
      authenticatorApp ? AppConfig.verifyTotpEndpoint : AppConfig.verifyOtpEndpoint,
      data: {'code': code.trim()},
    );
    if (!await _hasValidSession()) {
      throw ApiException(message: 'Code accepted but no session was created. Please sign in again.');
    }
    await _saveSessionState(true);
  }

  /// Sign up with email and password
  Future<void> signUp({
    required String email,
    required String password,
    required String name,
  }) async {
    final response = await _apiClient.post(
      AppConfig.signUpEndpoint,
      data: {'email': email, 'password': password, 'name': name},
    );

    if (await _hasValidSession()) {
      await _saveSessionState(true);
      return;
    }

    // Email verification is on: the account exists but has no session yet.
    throw ApiException(
      message: _serverMessage(response.data) ??
          'Account created. Check your email to verify it, then sign in.',
      statusCode: response.statusCode,
    );
  }

  /// Sign out. [keepDeviceTokens] keeps local device tokens (used when
  /// switching to offline mode, which still talks to devices locally).
  Future<void> signOut({bool keepDeviceTokens = false}) async {
    try {
      await _apiClient.post(AppConfig.signOutEndpoint, data: {});
    } catch (_) {
      // Ignore: the local session is cleared anyway
    }
    await clearSession();
    await _saveKeepLoggedIn(false);
    if (!keepDeviceTokens) await LocalAccessService().clearAll();
  }

  /// Check if user is logged in (asks the server)
  Future<bool> isLoggedIn() async {
    _prefs ??= await SharedPreferences.getInstance();

    final keepLoggedIn = _prefs?.getBool(AppConfig.keepLoggedInKey) ?? false;
    final hadSession = _prefs?.getBool(AppConfig.sessionStorageKey) ?? false;
    if (!keepLoggedIn || !hadSession) {
      await _saveSessionState(false);
      return false;
    }

    try {
      final valid = await _hasValidSession();
      if (!valid) await clearSession();
      return valid;
    } on ApiException catch (e) {
      // No network: trust the stored session so cached/offline data still works
      if (e.statusCode == null || e.statusCode == 0) return true;
      return false;
    }
  }

  /// GET /api/auth/get-session returns the session, or null when signed out
  Future<bool> _hasValidSession() async {
    final response = await _apiClient.get(AppConfig.getSessionEndpoint);
    final data = response.data;
    return data is Map && data['session'] != null;
  }

  /// Clear all session data
  Future<void> clearSession() async {
    await _apiClient.clearCookies();
    await _saveSessionState(false);
  }

  Future<void> _saveSessionState(bool isLoggedIn) async {
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setBool(AppConfig.sessionStorageKey, isLoggedIn);
  }

  Future<void> _saveKeepLoggedIn(bool keepLoggedIn) async {
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setBool(AppConfig.keepLoggedInKey, keepLoggedIn);
  }

  /// Get keep logged in preference
  Future<bool> getKeepLoggedIn() async {
    _prefs ??= await SharedPreferences.getInstance();
    return _prefs?.getBool(AppConfig.keepLoggedInKey) ?? false;
  }

  static String? _serverMessage(dynamic data) {
    if (data is Map) {
      final m = data['message'] ?? data['error'];
      if (m is String && m.isNotEmpty) return m;
      if (m is Map && m['message'] is String) return m['message'] as String;
    }
    return null;
  }
}
