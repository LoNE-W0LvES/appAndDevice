import 'dart:async';
import 'package:dio/dio.dart';
import 'package:nsd/nsd.dart';
import '../config/app_config.dart';

/// Service for discovering ESP32 devices via mDNS (Bonjour/Zeroconf)
/// Resolves .local hostnames to actual IP addresses on Android
///
/// Connection logic:
/// - Default: Try local first, fallback to API
/// - If local fails 3 times: Switch to API mode
/// - Background check every 2 min: If local available, switch back to LOCAL
/// - Tap badge to manually toggle between LOCAL and API
class MdnsDiscoveryService {
  static final MdnsDiscoveryService _instance = MdnsDiscoveryService._internal();
  factory MdnsDiscoveryService() => _instance;
  MdnsDiscoveryService._internal();

  // In-memory cache of discovered IPs (cleared on app restart)
  final Map<String, String> _discoveredIps = {};

  // Reachability tracking per device
  final Map<String, bool> _localReachable = {};
  final Map<String, int> _consecutiveFailures = {};

  // Track if user manually forced API mode (tap to toggle)
  final Map<String, bool> _forcedApiMode = {};

  // Callback for mode changes (to notify UI)
  void Function(String deviceId, bool isUsingLocal)? onModeChanged;

  // Background check timer
  Timer? _backgroundCheckTimer;

  // Dio instance for health checks
  Dio? _healthCheckDio;

  Discovery? _discovery;
  bool _isDiscovering = false;

  // Configuration (from AppConfig)
  int get maxConsecutiveFailures => AppConfig.mdnsMaxFailures;
  Duration get backgroundCheckInterval => Duration(minutes: AppConfig.mdnsBackgroundCheckMinutes);
  Duration get healthCheckTimeout => Duration(seconds: AppConfig.mdnsHealthCheckTimeout);

  /// Check if currently using local mode for a device
  bool isUsingLocal(String deviceId) {
    // If user forced API mode, not using local
    if (_forcedApiMode[deviceId] == true) {
      return false;
    }
    // Otherwise, use local if it's reachable
    return _localReachable[deviceId] ?? true;
  }

  /// Toggle between LOCAL and API mode
  /// Returns true if now using LOCAL, false if using API
  bool toggleMode(String deviceId) {
    final currentlyLocal = isUsingLocal(deviceId);

    if (currentlyLocal) {
      // Switch to API
      _forcedApiMode[deviceId] = true;
      AppConfig.offlineLog('[MODE] Device $deviceId: Switched to API');
      onModeChanged?.call(deviceId, false);
      return false;
    } else {
      // Switch to LOCAL - reset failure count and mark as reachable
      _forcedApiMode[deviceId] = false;
      _consecutiveFailures[deviceId] = 0;
      _localReachable[deviceId] = true;
      AppConfig.offlineLog('[MODE] Device $deviceId: Switched to LOCAL');
      onModeChanged?.call(deviceId, true);
      return true;
    }
  }

  /// Check if should try local connection
  bool shouldTryLocal(String deviceId) {
    return isUsingLocal(deviceId);
  }

  /// Check if local device is reachable
  bool isLocalReachable(String deviceId) {
    return isUsingLocal(deviceId);
  }

  /// Get the resolved IP for a device (if available)
  String? getResolvedIp(String deviceId) {
    return _discoveredIps[deviceId];
  }

  /// Record a successful local connection
  void recordLocalSuccess(String deviceId) {
    final wasUnreachable = _localReachable[deviceId] == false;
    _localReachable[deviceId] = true;
    _consecutiveFailures[deviceId] = 0;
    // Only log when device becomes reachable again
    if (wasUnreachable) {
      AppConfig.offlineLog('[LOCAL] Device $deviceId is now reachable');
    }
  }

  /// Record a failed local connection
  void recordLocalFailure(String deviceId) {
    final failures = (_consecutiveFailures[deviceId] ?? 0) + 1;
    _consecutiveFailures[deviceId] = failures;

    if (failures >= maxConsecutiveFailures && _localReachable[deviceId] != false) {
      _localReachable[deviceId] = false;
      _forcedApiMode[deviceId] = true;  // Auto-switch to API
      AppConfig.offlineLog('[MODE] Device $deviceId: LOCAL failed $failures times - switching to API');
      onModeChanged?.call(deviceId, false);
    }
  }

  /// Start background reachability checks
  void startBackgroundChecks(List<String> deviceIds, Map<String, String> deviceLocalIps) {
    _backgroundCheckTimer?.cancel();

    _healthCheckDio ??= Dio(BaseOptions(
      connectTimeout: healthCheckTimeout,
      receiveTimeout: healthCheckTimeout,
    ));

    _backgroundCheckTimer = Timer.periodic(backgroundCheckInterval, (timer) async {
      for (final deviceId in deviceIds) {
        final isUsingApi = _forcedApiMode[deviceId] == true;

        // Check local reachability if currently using API
        if (isUsingApi) {
          final localIp = deviceLocalIps[deviceId];
          if (localIp != null && localIp.isNotEmpty) {
            final isReachable = await _checkDeviceReachability(deviceId, localIp);

            // If local became available, auto-switch to LOCAL
            if (isReachable) {
              _forcedApiMode[deviceId] = false;
              AppConfig.offlineLog('[MODE] Device $deviceId: LOCAL is now available - switching to LOCAL');
              onModeChanged?.call(deviceId, true);
            }
          }
        }
      }
    });
  }

  /// Stop background checks
  void stopBackgroundChecks() {
    _backgroundCheckTimer?.cancel();
    _backgroundCheckTimer = null;
  }

  /// Check if a specific device is reachable
  Future<bool> _checkDeviceReachability(String deviceId, String localIp) async {
    try {
      // Resolve address if needed
      String resolvedIp = localIp;
      if (localIp.endsWith('.local')) {
        final cached = _discoveredIps[localIp.replaceAll('.local', '')];
        if (cached != null) {
          resolvedIp = cached;
        } else {
          final discovered = await discoverDevice(localIp, timeout: const Duration(seconds: 2));
          if (discovered != null) {
            resolvedIp = discovered;
          } else {
            return false;
          }
        }
      }

      // Try to reach the device status endpoint
      final url = 'http://$resolvedIp/$deviceId/status';
      final response = await _healthCheckDio!.get(url);

      if (response.statusCode == 200) {
        _localReachable[deviceId] = true;
        _consecutiveFailures[deviceId] = 0;
        AppConfig.offlineLog('[LOCAL] Device $deviceId is now reachable');
        return true;
      }
    } catch (e) {
      // Silent - device still unreachable
    }

    return false;
  }

  /// Force check reachability for a device (manual refresh)
  Future<bool> checkReachability(String deviceId, String localIp) async {
    return await _checkDeviceReachability(deviceId, localIp);
  }

  /// Get discovered IP for a hostname
  String? getDiscoveredIp(String hostname) {
    final cleanHostname = hostname.replaceAll('.local', '');
    return _discoveredIps[cleanHostname];
  }

  /// Discover all ESP32 devices on the network
  /// Returns a map of hostname -> IP address
  Future<Map<String, String>> discoverDevices(
      {Duration timeout = const Duration(seconds: 5)}) async {
    if (_isDiscovering) {
      AppConfig.offlineLog('[mDNS] Discovery already in progress, skipping...');
      return _discoveredIps;
    }

    _isDiscovering = true;

    final completer = Completer<Map<String, String>>();
    Timer? timeoutTimer;

    try {
      _discovery = await startDiscovery('_http._tcp');
      _discovery!.addServiceListener((service, status) {
        if (status == ServiceStatus.found &&
            service.name != null &&
            service.host != null) {
          final cleanHostname = service.name!.replaceAll('._http._tcp', '');
          _discoveredIps[cleanHostname] = service.host!;
        }
      });

      timeoutTimer = Timer(timeout, () {
        if (!completer.isCompleted) {
          _stopDiscovery();
          completer.complete(_discoveredIps);
        }
      });

      return await completer.future;
    } catch (e) {
      AppConfig.errorLog('[mDNS] Discovery failed', error: e);
      return _discoveredIps;
    } finally {
      _isDiscovering = false;
    }
  }

  Future<void> _stopDiscovery() async {
    if (_discovery != null) {
      await stopDiscovery(_discovery!);
      _discovery = null;
    }
  }

  /// Discover a specific device by hostname
  Future<String?> discoverDevice(String hostname,
      {Duration timeout = const Duration(seconds: 3)}) async {
    final cleanHostname = hostname.replaceAll('.local', '');

    if (_discoveredIps.containsKey(cleanHostname)) {
      return _discoveredIps[cleanHostname];
    }

    await discoverDevices(timeout: timeout);
    return _discoveredIps[cleanHostname];
  }

  void clearCache() {
    _discoveredIps.clear();
  }

  /// Reset reachability status for a device (force retry)
  void resetReachability(String deviceId) {
    _localReachable.remove(deviceId);
    _consecutiveFailures.remove(deviceId);
  }

  /// Reset all reachability statuses
  void resetAllReachability() {
    _localReachable.clear();
    _consecutiveFailures.clear();
  }

  Future<void> dispose() async {
    stopBackgroundChecks();
    await _stopDiscovery();
    _discoveredIps.clear();
    _localReachable.clear();
    _consecutiveFailures.clear();
  }
}
