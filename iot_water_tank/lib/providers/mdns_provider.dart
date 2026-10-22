import 'package:flutter/foundation.dart';
import '../services/mdns_discovery_service.dart';

/// Provider for managing mDNS device discovery and connection mode
///
/// Connection logic:
/// - Default: Try local first, fallback to API
/// - If local fails 3 times: Auto-switch to API
/// - Background check: If local available, auto-switch to LOCAL
/// - Tap badge to manually toggle between LOCAL and API
class MdnsProvider with ChangeNotifier {
  final MdnsDiscoveryService _mdnsService = MdnsDiscoveryService();

  bool _isDiscovering = false;
  Map<String, String> _discoveredDevices = {};
  String? _error;

  // Track devices for background checks
  final Map<String, String> _deviceLocalIps = {};

  MdnsProvider() {
    // Listen for mode changes from the service
    _mdnsService.onModeChanged = (deviceId, isUsingLocal) {
      notifyListeners();
    };
  }

  bool get isDiscovering => _isDiscovering;
  Map<String, String> get discoveredDevices => _discoveredDevices;
  String? get error => _error;

  /// Check if currently using local mode for a device
  bool isUsingLocal(String deviceId) {
    return _mdnsService.isUsingLocal(deviceId);
  }

  /// Toggle between LOCAL and API mode
  /// Returns true if now using LOCAL, false if using API
  bool toggleMode(String deviceId) {
    final result = _mdnsService.toggleMode(deviceId);
    notifyListeners();
    return result;
  }

  /// Check if should try local for a device
  bool shouldTryLocal(String deviceId) {
    return _mdnsService.shouldTryLocal(deviceId);
  }

  /// Check if a device is locally reachable
  bool isDeviceReachable(String deviceId) {
    return _mdnsService.isLocalReachable(deviceId);
  }

  /// Register a device for background reachability checks
  void registerDevice(String deviceId, String? localIp) {
    if (localIp != null && localIp.isNotEmpty) {
      _deviceLocalIps[deviceId] = localIp;

      // Start background checks if we have devices
      if (_deviceLocalIps.isNotEmpty) {
        _mdnsService.startBackgroundChecks(
          _deviceLocalIps.keys.toList(),
          _deviceLocalIps,
        );
      }
    }
  }

  /// Unregister a device from background checks
  void unregisterDevice(String deviceId) {
    _deviceLocalIps.remove(deviceId);
  }

  /// Force retry local connection for a device
  void resetDeviceReachability(String deviceId) {
    _mdnsService.resetReachability(deviceId);
    notifyListeners();
  }

  /// Force retry for all devices
  void resetAllReachability() {
    _mdnsService.resetAllReachability();
    notifyListeners();
  }

  /// Manually check if a device is reachable
  Future<bool> checkDeviceReachability(String deviceId, String localIp) async {
    final result = await _mdnsService.checkReachability(deviceId, localIp);
    notifyListeners();
    return result;
  }

  /// Discover all devices on the network
  Future<void> discoverDevices() async {
    if (_isDiscovering) return;

    _isDiscovering = true;
    _error = null;
    notifyListeners();

    try {
      final discovered = await _mdnsService.discoverDevices(
        timeout: const Duration(seconds: 10),
      );
      _discoveredDevices = discovered;
    } catch (e) {
      _error = e.toString();
    } finally {
      _isDiscovering = false;
      notifyListeners();
    }
  }

  /// Get IP for a specific hostname
  String? getIpForHostname(String hostname) {
    final cleanHostname = hostname.replaceAll('.local', '');
    return _mdnsService.getDiscoveredIp(cleanHostname);
  }

  /// Clear cache and rediscover
  Future<void> refresh() async {
    _mdnsService.clearCache();
    _mdnsService.resetAllReachability();
    await discoverDevices();
  }

  @override
  void dispose() {
    _mdnsService.dispose();
    super.dispose();
  }
}
