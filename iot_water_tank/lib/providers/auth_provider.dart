import 'package:flutter/foundation.dart';
import '../services/api_client.dart';
import '../services/auth_service.dart';
import '../services/offline_mode_service.dart';
import '../utils/api_exception.dart';

/// Provider for authentication state management
class AuthProvider with ChangeNotifier {
  final AuthService _authService = AuthService();

  bool _isAuthenticated = false;
  bool _isLoading = false;
  bool _twoFactorPending = false;
  bool _offlineMode = false;
  String? _error;

  /// Using the app without an account (devices reached on the local network)
  bool get offlineMode => _offlineMode;

  bool get isAuthenticated => _isAuthenticated;
  bool get isLoading => _isLoading;

  /// True after a sign-in that needs a 2FA code
  bool get twoFactorPending => _twoFactorPending;
  String? get error => _error;

  /// Initialize the auth provider
  Future<void> initialize() async {
    _setLoading(true);
    try {
      await _authService.initialize();
      // Session expired or revoked on a signed-in request: back to login
      ApiClient().onUnauthorized = _onSessionExpired;
      _isAuthenticated = await _authService.isLoggedIn();
      _offlineMode = !_isAuthenticated && await OfflineModeService().isOfflineModeEnabled();
      _setError(null);
    } catch (e) {
      _setError('Failed to initialize authentication');
      _isAuthenticated = false;
    } finally {
      _setLoading(false);
    }
  }

  void _onSessionExpired() {
    if (!_isAuthenticated) return;
    _authService.clearSession();
    _isAuthenticated = false;
    _error = 'Your session has expired. Please sign in again.';
    notifyListeners();
  }

  /// Sign in with email and password.
  /// Returns true when signed in; false on error or when a 2FA code is needed
  /// (check [twoFactorPending]).
  Future<bool> signIn({
    required String email,
    required String password,
    bool keepLoggedIn = false,
  }) async {
    _setLoading(true);
    _setError(null);
    _twoFactorPending = false;

    try {
      final result = await _authService.signIn(
        email: email,
        password: password,
        keepLoggedIn: keepLoggedIn,
      );
      if (result == SignInResult.twoFactorRequired) {
        _twoFactorPending = true;
        // Email code is the default 2FA method
        try {
          await _authService.sendTwoFactorEmailCode();
        } catch (_) {
          // The user can still use an authenticator app code
        }
        _setLoading(false);
        return false;
      }
      await _leaveOfflineFlag();
      _isAuthenticated = true;
      _setLoading(false);
      return true;
    } on ApiException catch (e) {
      _setError(e.message);
    } catch (e) {
      _setError('An unexpected error occurred');
    }
    _isAuthenticated = false;
    _setLoading(false);
    return false;
  }

  /// Send the emailed 2FA code again
  Future<void> resendTwoFactorCode() async {
    try {
      await _authService.sendTwoFactorEmailCode();
    } on ApiException catch (e) {
      _setError(e.message);
    }
  }

  /// Finish 2FA with a code
  Future<bool> verifyTwoFactor(String code, {required bool authenticatorApp}) async {
    _setLoading(true);
    _setError(null);
    try {
      await _authService.verifyTwoFactor(code: code, authenticatorApp: authenticatorApp);
      _twoFactorPending = false;
      await _leaveOfflineFlag();
      _isAuthenticated = true;
      _setLoading(false);
      return true;
    } on ApiException catch (e) {
      _setError(e.message);
    } catch (e) {
      _setError('An unexpected error occurred');
    }
    _setLoading(false);
    return false;
  }

  /// Leave the 2FA step and go back to email/password
  void cancelTwoFactor() {
    _twoFactorPending = false;
    _error = null;
    notifyListeners();
  }

  /// Sign up with email and password
  Future<bool> signUp({
    required String email,
    required String password,
    required String name,
  }) async {
    _setLoading(true);
    _setError(null);

    try {
      await _authService.signUp(email: email, password: password, name: name);
      await _leaveOfflineFlag();
      _isAuthenticated = true;
      _setLoading(false);
      return true;
    } on ApiException catch (e) {
      _setError(e.message);
    } catch (e) {
      _setError('An unexpected error occurred');
    }
    _isAuthenticated = false;
    _setLoading(false);
    return false;
  }

  /// Sign out
  Future<void> signOut({bool keepDeviceTokens = false}) async {
    _setLoading(true);
    try {
      await _authService.signOut(keepDeviceTokens: keepDeviceTokens);
      _isAuthenticated = false;
      _setError(null);
    } catch (e) {
      _setError('Failed to sign out');
    } finally {
      _setLoading(false);
    }
  }

  /// Use the app without an account. Signs out but keeps local device tokens.
  Future<void> enterOfflineMode() async {
    await OfflineModeService().enableOfflineMode();
    await signOut(keepDeviceTokens: true);
    _offlineMode = true;
    notifyListeners();
  }

  /// Leave offline mode and go back to the sign-in screen
  Future<void> leaveOfflineMode() async {
    await OfflineModeService().disableOfflineMode();
    _offlineMode = false;
    notifyListeners();
  }

  Future<void> _leaveOfflineFlag() async {
    if (!_offlineMode && !await OfflineModeService().isOfflineModeEnabled()) return;
    await OfflineModeService().disableOfflineMode();
    _offlineMode = false;
  }

  /// Clear error message
  void clearError() {
    _setError(null);
  }

  /// Check login status
  Future<bool> checkLoginStatus() async {
    try {
      _isAuthenticated = await _authService.isLoggedIn();
    } catch (e) {
      _isAuthenticated = false;
    }
    notifyListeners();
    return _isAuthenticated;
  }

  void _setLoading(bool loading) {
    _isLoading = loading;
    notifyListeners();
  }

  void _setError(String? error) {
    _error = error;
    notifyListeners();
  }
}
