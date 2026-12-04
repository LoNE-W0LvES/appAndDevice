import 'package:flutter/foundation.dart' show kDebugMode;

/// ============================================================
/// APPLICATION CONFIGURATION
/// ============================================================
/// Modify the values below to customize the app for your project.
/// All configurable settings are grouped at the top for easy access.
/// ============================================================

class AppConfig {
  // ============================================================
  // 🔧 QUICK SETTINGS - MODIFY THESE FOR YOUR PROJECT
  // ============================================================

  /// IoT Hub server URL (HTTPS only, without trailing slash)
  static const String baseUrl = 'https://iot-hub.mooo.com';

  /// App display name (shown in UI)
  static const String appName = 'IoT Hub';

  /// App version
  static const String appVersion = '1.0.0';

  // Projects: the server is multi-project. The project of each device comes
  // from the device itself (device.projectId), never from app config.

  // ============================================================
  // ⏱️ TIMING CONFIGURATION
  // ============================================================

  /// Connection timeout for API requests (seconds)
  static const int connectionTimeout = 30;

  /// Response timeout for API requests (seconds)
  static const int receiveTimeout = 30;

  /// Auto-refresh interval for device list (seconds)
  static const int autoRefreshInterval = 30;

  /// Device is considered inactive after this many seconds without update
  static const int deviceActiveThreshold = 300; // 5 minutes

  /// Maximum retry attempts for failed requests
  static const int maxRetryAttempts = 3;

  // ============================================================
  // 📡 LOCAL/MDNS CONFIGURATION
  // ============================================================

  /// Max consecutive failures before marking device as unreachable
  /// After this many failures, app will use API only (no local attempts)
  static const int mdnsMaxFailures = 3;

  /// Background check interval for unreachable devices (minutes)
  /// App will ping unreachable devices at this interval to see if they come back
  static const int mdnsBackgroundCheckMinutes = 2;

  /// Health check timeout for pinging local devices (seconds)
  static const int mdnsHealthCheckTimeout = 2;

  // ============================================================
  // 🔄 POLLING (live data comes from the HTTPS API, not MQTT)
  // ============================================================
  //
  // The app does not connect to the MQTT broker: the broker is TLS-only and
  // only devices and the server have logins. Live data is polled instead.

  /// Poll interval while a device screen is open (seconds)
  static const int livePollSeconds = 4;

  /// Poll interval for the device list (seconds)
  static const int listPollSeconds = 60;

  /// Poll interval for the no-account QR view (seconds); 429 doubles it
  static const int appCodePollSeconds = 5;


  // ============================================================
  // 🐛 DEBUG CONFIGURATION
  // ============================================================

  /// Master debug flag - logging is only on in debug builds.
  /// Never log passwords, cookies, app codes or tokens.
  static const bool enableDebugMode = kDebugMode;

  /// Enable/disable specific log categories (only works if enableDebugMode = true)
  static const bool logApiCalls = true;
  static const bool logOfflineMode = true;
  static const bool logDeviceUpdates = true;
  static const bool logAuth = true;
  static const bool logTheme = true;
  static const bool logConfig = true;

  // ============================================================
  // 🌐 API ENDPOINTS (Usually no need to modify)
  // ============================================================

  static const String apiPrefix = '/api';

  // Auth endpoints
  static const String signInEndpoint = '$apiPrefix/auth/sign-in/email';
  static const String signUpEndpoint = '$apiPrefix/auth/sign-up/email';
  static const String signOutEndpoint = '$apiPrefix/auth/sign-out';
  static const String getSessionEndpoint = '$apiPrefix/auth/get-session';
  static const String sendOtpEndpoint = '$apiPrefix/auth/two-factor/send-otp';
  static const String verifyOtpEndpoint = '$apiPrefix/auth/two-factor/verify-otp';
  static const String verifyTotpEndpoint = '$apiPrefix/auth/two-factor/verify-totp';

  // Device endpoints (signed in)
  static const String devicesEndpoint = '$apiPrefix/devices';

  /// GET /api/devices/{id}/local-access -> {deviceId, localToken, apPassword}
  static String localAccessEndpoint(String id) => '$devicesEndpoint/$id/local-access';

  // No-account QR mode (header: "Authorization: AppCode ac_...")
  static const String appDeviceEndpoint = '$apiPrefix/app/device';
  static const String appDeviceControlEndpoint = '$apiPrefix/app/device/control';
  static const String appDeviceSchedulesEndpoint = '$apiPrefix/app/device/schedules';
  static String appDeviceScheduleEndpoint(String id) => '$appDeviceSchedulesEndpoint/$id';
  static const String appDeviceRunsEndpoint = '$apiPrefix/app/device/runs';
  static const String appDeviceConfigEndpoint = '$apiPrefix/app/device/config';

  /// Device settings for on-device schedules (names agreed with the firmware)
  static const String pumpModeKey = 'pumpMode'; // level | schedule | both
  static const String scheduleLevelKey = 'scheduleLevel'; // % for "both"
  static const String scheduleLongRunKey = 'scheduleLongRun'; // scheduled runs skip the 45-min cap

  // ============================================================
  // 🔐 SESSION & STORAGE KEYS (Do not modify unless you know what you're doing)
  // ============================================================

  /// Local storage keys
  static const String sessionStorageKey = 'user_session';
  static const String keepLoggedInKey = 'keep_logged_in';
  /// Old keys: the app used to store the login password in plain text.
  /// Only used to delete those values on startup.
  static const String legacyDashboardUsernameKey = 'dashboard_username';
  static const String legacyDashboardPasswordKey = 'dashboard_password';
  static const String appCodesKey = 'app_codes';
  static const String offlineModeKey = 'offline_mode_enabled';
  static const String offlineDevicesKey = 'offline_devices';

  // ============================================================
  // ⚙️ SYSTEM CONTROL KEYS
  // ============================================================

  /// Keys that are system-managed and never shown in the UI
  static const List<String> systemControlKeys = [
    'force_update',
    'config_update',
    'auto_update',
    'Status',
  ];

  /// Check if a key is a system key (hidden from the UI)
  static bool isSystemControl(String key) {
    return systemControlKeys.contains(key);
  }

  // ============================================================
  // 🔗 HELPER METHODS
  // ============================================================

  /// Get full URL for an endpoint
  static String getUrl(String endpoint) {
    return '$baseUrl$endpoint';
  }

  // ============================================================
  // 📝 LOGGING METHODS
  // ============================================================

  /// General debug print
  static void debugPrint(String message, {String? tag}) {
    if (enableDebugMode) {
      final prefix = tag != null ? '[$tag] ' : '';
      // ignore: avoid_print
      print('$prefix$message');
    }
  }

  /// API debug print
  static void apiLog(String message) {
    if (enableDebugMode && logApiCalls) {
      // ignore: avoid_print
      print('[API] $message');
    }
  }

  /// Offline mode debug print
  static void offlineLog(String message) {
    if (enableDebugMode && logOfflineMode) {
      // ignore: avoid_print
      print('[OFFLINE] $message');
    }
  }

  /// Device update debug print
  static void deviceLog(String message) {
    if (enableDebugMode && logDeviceUpdates) {
      // ignore: avoid_print
      print('[DEVICE] $message');
    }
  }

  /// Auth debug print
  static void authLog(String message) {
    if (enableDebugMode && logAuth) {
      // ignore: avoid_print
      print('[AUTH] $message');
    }
  }

  /// Theme debug print
  static void themeLog(String message) {
    if (enableDebugMode && logTheme) {
      // ignore: avoid_print
      print('[THEME] $message');
    }
  }

  /// Config debug print
  static void configLog(String message) {
    if (enableDebugMode && logConfig) {
      // ignore: avoid_print
      print('[CONFIG] $message');
    }
  }

  /// Error log - always prints regardless of enableDebugMode
  static void errorLog(String message, {dynamic error, StackTrace? stackTrace}) {
    // ignore: avoid_print
    print('[ERROR] $message');
    if (error != null && enableDebugMode) {
      // ignore: avoid_print
      print('Error details: $error');
    }
    if (stackTrace != null && enableDebugMode) {
      // ignore: avoid_print
      print('Stack trace: $stackTrace');
    }
  }
}
