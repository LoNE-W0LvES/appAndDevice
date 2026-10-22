import 'package:flutter/foundation.dart';
import '../services/mdns_discovery_service.dart';

/// Provider for local device discovery and the LOCAL / API mode per device.
class MdnsProvider with ChangeNotifier {
  final MdnsDiscoveryService _mdnsService = MdnsDiscoveryService();

  bool _isDiscovering = false;
  String? _error;
  final Set<String> _knownDeviceIds = {};

  MdnsProvider() {
    _mdnsService.onModeChanged = (_, __) => notifyListeners();
  }

  bool get isDiscovering => _isDiscovering;
  String? get error => _error;

  /// deviceId -> IP found on the local network
  Map<String, String> get discoveredDevices => _mdnsService.discoveredDevices;

  bool isUsingLocal(String deviceId) => _mdnsService.isUsingLocal(deviceId);

  /// Toggle LOCAL <-> API. Returns true if now using LOCAL.
  bool toggleMode(String deviceId) {
    final result = _mdnsService.toggleMode(deviceId);
    notifyListeners();
    return result;
  }

  String? ipForDevice(String deviceId) => _mdnsService.ipForDevice(deviceId);

  /// Tell discovery about the user's devices (and any IP the server knows)
  void registerDevices(Map<String, String?> deviceIdToServerIp) {
    deviceIdToServerIp.forEach((deviceId, ip) {
      _knownDeviceIds.add(deviceId);
      if (_mdnsService.ipForDevice(deviceId) == null) {
        _mdnsService.setDeviceIp(deviceId, ip);
      }
    });
    _mdnsService.startBackgroundChecks(_knownDeviceIds.toList());
  }

  void resetDeviceReachability(String deviceId) {
    _mdnsService.resetReachability(deviceId);
    notifyListeners();
  }

  Future<bool> checkDeviceReachability(String deviceId) async {
    final result = await _mdnsService.checkReachability(deviceId);
    notifyListeners();
    return result;
  }

  /// Find devices on the local network
  Future<void> discoverDevices() async {
    if (_isDiscovering) return;
    _isDiscovering = true;
    _error = null;
    notifyListeners();

    try {
      await _mdnsService.discoverDevices(
        timeout: const Duration(seconds: 6),
        knownDeviceIds: _knownDeviceIds.toList(),
      );
    } catch (e) {
      _error = 'Local discovery failed';
    } finally {
      _isDiscovering = false;
      notifyListeners();
    }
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
