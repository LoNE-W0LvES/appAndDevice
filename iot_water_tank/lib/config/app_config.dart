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

  /// Server URL (without trailing slash)
  /// Examples:
  ///   - Production: 'https://your-domain.com'
  ///   - Local dev:  'http://192.168.1.100:3000'
  ///   - Emulator:   'http://10.0.2.2:3000'
  static const String baseUrl = 'http://103.136.236.16';

  /// App display name (shown in UI)
  static const String appName = 'IoT Water Tank';

  /// App version
  static const String appVersion = '1.0.0';

  /// Project ID filter - filters devices by project
  /// Set to null to show ALL projects
  /// Set to a string like 'wt001' to show only that project's devices
  static const String? projectId = 'wt001';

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
  // 📡 MQTT CONFIGURATION
  // ============================================================

  /// MQTT Broker URL (without protocol prefix)
  /// Examples:
  ///   - Production: 'your-mqtt-broker.com'
  ///   - Local: '192.168.1.100'
  static const String mqttBrokerUrl = '103.136.236.16';

  /// MQTT Broker Port
  static const int mqttBrokerPort = 1883;

  /// MQTT Keep Alive period (seconds)
  static const int mqttKeepAlive = 60;

  /// MQTT Auto Reconnect
  static const bool mqttAutoReconnect = true;

  /// MQTT QoS level (0 = at most once, 1 = at least once, 2 = exactly once)
  static const int mqttQos = 1;

  /// Enable MQTT logging
  static const bool logMqtt = true;

  // ============================================================
  // 🐛 DEBUG CONFIGURATION
  // ============================================================

  /// Master debug flag - set to false to disable ALL console logging
  static const bool enableDebugMode = true;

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

  // Device endpoints
  static const String devicesEndpoint = '$apiPrefix/devices';
  static const String deviceConfigEndpoint = '$apiPrefix/device/config';
  static const String deviceControlEndpoint = '$apiPrefix/device/control';
  static const String deviceTelemetryEndpoint = '$apiPrefix/device/telemetry';

  // ============================================================
  // 🔐 SESSION & STORAGE KEYS (Do not modify unless you know what you're doing)
  // ============================================================

  /// Cookie name used by better-auth for session tokens
  static const String sessionCookieName = 'better-auth.session_token';

  /// Local storage keys
  static const String sessionStorageKey = 'user_session';
  static const String keepLoggedInKey = 'keep_logged_in';
  static const String dashboardUsernameKey = 'dashboard_username';
  static const String dashboardPasswordKey = 'dashboard_password';
  static const String offlineModeKey = 'offline_mode_enabled';
  static const String offlineDevicesKey = 'offline_devices';

  // ============================================================
  // ⚙️ SYSTEM CONTROL KEYS
  // ============================================================

  /// Control keys that are system-managed (not user-editable in UI)
  static const List<String> systemControlKeys = [
    'force_update',
    'config_update',
  ];

  /// Check if a control key is a system key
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

  /// MQTT debug print
  static void mqttLog(String message) {
    if (enableDebugMode && logMqtt) {
      // ignore: avoid_print
      print('[MQTT] $message');
    }
  }

  /// Error log - always prints regardless of enableDebugMode
  static void errorLog(String message, {dynamic error, StackTrace? stackTrace}) {
    // ignore: avoid_print
    print('[ERROR] $message');
    if (error != null) {
      // ignore: avoid_print
      print('Error details: $error');
    }
    if (stackTrace != null && enableDebugMode) {
      // ignore: avoid_print
      print('Stack trace: $stackTrace');
    }
  }
}
