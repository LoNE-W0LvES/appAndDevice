import 'dart:async';
import 'package:dio/dio.dart';
import '../config/app_config.dart';
import 'mqtt_service.dart';

/// Connection mode - priority: LOCAL > MQTT > API
enum ConnectionMode {
  local,  // Direct device connection via local webserver (best)
  mqtt,   // Real-time via MQTT broker (default)
  api,    // Cloud REST API (fallback)
}

/// Manages device connections with smart fallback:
///
/// Default: MQTT (real-time updates)
/// Background: Check LOCAL every 30s, switch if available
/// Fallback: MQTT disconnects → API
///
/// Priority when available: LOCAL > MQTT > API
class ConnectionManager {
  static final ConnectionManager _instance = ConnectionManager._internal();
  factory ConnectionManager() => _instance;
  ConnectionManager._internal();

  final MqttService _mqttService = MqttService();
  Dio? _localDio;

  // Current mode per device
  final Map<String, ConnectionMode> _currentMode = {};

  // LOCAL failure tracking
  final Map<String, int> _localFailures = {};
  final Map<String, DateTime> _lastLocalCheck = {};

  // Device local IPs
  final Map<String, String> _deviceLocalIps = {};

  // Callbacks
  void Function(String deviceId, ConnectionMode mode)? onModeChanged;

  // Config
  static const int maxLocalFailures = 3;
  static const Duration localCheckInterval = Duration(seconds: 30);
  static const Duration localTimeout = Duration(seconds: 3);

  // Background check timer
  Timer? _backgroundCheckTimer;

  /// Initialize the connection manager
  Future<void> initialize() async {
    _localDio = Dio(BaseOptions(
      connectTimeout: localTimeout,
      receiveTimeout: const Duration(seconds: 5),
      sendTimeout: const Duration(seconds: 5),
    ));

    // Connect to MQTT broker
    await _mqttService.connect();

    // Start background LOCAL checks
    _startBackgroundChecks();
  }

  /// Get MQTT service for subscriptions
  MqttService get mqttService => _mqttService;

  /// Check if MQTT is connected
  bool get isMqttConnected => _mqttService.isConnected;

  /// Register a device with its local IP
  void registerDevice(String deviceId, String? localIp) {
    if (localIp != null && localIp.isNotEmpty) {
      _deviceLocalIps[deviceId] = localIp;
    }
    // Default to MQTT mode (real-time), background check will find LOCAL
    _currentMode[deviceId] = _mqttService.isConnected
        ? ConnectionMode.mqtt
        : ConnectionMode.api;
  }

  /// Get current connection mode for a device
  ConnectionMode getMode(String deviceId) {
    return _currentMode[deviceId] ?? ConnectionMode.api;
  }

  /// Check if should use LOCAL for a device
  bool shouldUseLocal(String deviceId) {
    return getMode(deviceId) == ConnectionMode.local;
  }

  /// Check if should use MQTT for a device
  bool shouldUseMqtt(String deviceId) {
    final mode = getMode(deviceId);
    return mode == ConnectionMode.mqtt && _mqttService.isConnected;
  }

  /// Check if should use API for a device
  bool shouldUseApi(String deviceId) {
    final mode = getMode(deviceId);
    return mode == ConnectionMode.api ||
           (mode == ConnectionMode.mqtt && !_mqttService.isConnected);
  }

  /// Record LOCAL success - reset failure count
  void recordLocalSuccess(String deviceId) {
    final previousMode = _currentMode[deviceId];
    _localFailures[deviceId] = 0;
    _currentMode[deviceId] = ConnectionMode.local;

    if (previousMode != ConnectionMode.local) {
      AppConfig.offlineLog('[CONN] $deviceId: Switched to LOCAL');
      onModeChanged?.call(deviceId, ConnectionMode.local);
    }
  }

  /// Record LOCAL failure - switch to MQTT/API after max failures
  void recordLocalFailure(String deviceId) {
    final failures = (_localFailures[deviceId] ?? 0) + 1;
    _localFailures[deviceId] = failures;

    if (failures >= maxLocalFailures) {
      // Fall back to MQTT if connected, otherwise API
      final newMode = _mqttService.isConnected ? ConnectionMode.mqtt : ConnectionMode.api;

      if (_currentMode[deviceId] != newMode) {
        _currentMode[deviceId] = newMode;
        AppConfig.offlineLog('[CONN] $deviceId: LOCAL failed $failures times → ${newMode.name.toUpperCase()}');
        onModeChanged?.call(deviceId, newMode);
      }
    }
  }

  /// Manual mode toggle (user tap on badge)
  /// Cycles: MQTT → LOCAL → API → MQTT
  ConnectionMode toggleMode(String deviceId) {
    final current = getMode(deviceId);
    ConnectionMode next;

    switch (current) {
      case ConnectionMode.mqtt:
        // Try LOCAL (reset failures)
        _localFailures[deviceId] = 0;
        next = ConnectionMode.local;
        break;
      case ConnectionMode.local:
        next = ConnectionMode.api;
        break;
      case ConnectionMode.api:
        next = _mqttService.isConnected ? ConnectionMode.mqtt : ConnectionMode.local;
        break;
    }

    _currentMode[deviceId] = next;
    AppConfig.offlineLog('[CONN] $deviceId: User switched to ${next.name.toUpperCase()}');
    onModeChanged?.call(deviceId, next);
    return next;
  }

  /// Check if LOCAL is available (non-blocking background check)
  Future<bool> checkLocalAvailability(String deviceId) async {
    final localIp = _deviceLocalIps[deviceId];
    if (localIp == null || localIp.isEmpty) return false;

    try {
      final url = 'http://$localIp/$deviceId/status';
      final response = await _localDio!.get(url);

      if (response.statusCode == 200) {
        // LOCAL is available
        _localFailures[deviceId] = 0;
        _lastLocalCheck[deviceId] = DateTime.now();
        return true;
      }
    } catch (e) {
      // LOCAL not available
    }

    _lastLocalCheck[deviceId] = DateTime.now();
    return false;
  }

  /// Start background LOCAL availability checks
  /// Runs every 30s to check if LOCAL device is reachable
  /// When found, switches from MQTT/API to LOCAL (non-blocking)
  void _startBackgroundChecks() {
    _backgroundCheckTimer?.cancel();
    _backgroundCheckTimer = Timer.periodic(localCheckInterval, (timer) async {
      for (final deviceId in _deviceLocalIps.keys) {
        final mode = getMode(deviceId);

        // Check LOCAL availability when using MQTT or API
        if (mode != ConnectionMode.local) {
          // Non-blocking check
          checkLocalAvailability(deviceId).then((isAvailable) {
            if (isAvailable && _currentMode[deviceId] != ConnectionMode.local) {
              // LOCAL is available - switch to it (best mode)
              _currentMode[deviceId] = ConnectionMode.local;
              _localFailures[deviceId] = 0;
              AppConfig.offlineLog('[CONN] $deviceId: LOCAL discovered → switching to LOCAL');
              onModeChanged?.call(deviceId, ConnectionMode.local);
            }
          });
        }
      }
    });
  }

  /// Stop background checks
  void stopBackgroundChecks() {
    _backgroundCheckTimer?.cancel();
    _backgroundCheckTimer = null;
  }

  /// Update mode when MQTT connection changes
  void onMqttConnectionChanged(bool connected) {
    for (final deviceId in _currentMode.keys) {
      final mode = _currentMode[deviceId];

      if (mode == ConnectionMode.mqtt && !connected) {
        // MQTT disconnected → fall back to API
        _currentMode[deviceId] = ConnectionMode.api;
        AppConfig.offlineLog('[CONN] $deviceId: MQTT disconnected → API');
        onModeChanged?.call(deviceId, ConnectionMode.api);
      } else if (mode == ConnectionMode.api && connected) {
        // MQTT reconnected while in API mode → switch back to MQTT
        _currentMode[deviceId] = ConnectionMode.mqtt;
        AppConfig.offlineLog('[CONN] $deviceId: MQTT reconnected → MQTT');
        onModeChanged?.call(deviceId, ConnectionMode.mqtt);
      }
      // Note: LOCAL mode is not affected by MQTT connection changes
      // (LOCAL is best, keep using it)
    }
  }

  /// Dispose resources
  void dispose() {
    stopBackgroundChecks();
    _mqttService.dispose();
  }
}
