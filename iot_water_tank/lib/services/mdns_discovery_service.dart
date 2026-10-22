import 'dart:async';
import 'package:dio/dio.dart';
import 'package:nsd/nsd.dart';
import '../config/app_config.dart';

/// Finds devices on the local network and decides LOCAL vs API per device.
///
/// Discovery: browse the _http._tcp service (the hostname prefix, e.g.
/// "watertank-<chip id>", is set per project, so it is not hard-coded),
/// then ask each host GET /status (open, no token) for its deviceId.
/// Older firmware only answers /<deviceId>/status, so known device IDs are
/// also tried against hosts that did not identify themselves.
///
/// Connection order: LOCAL first (if found), then the cloud HTTPS API.
/// After [AppConfig.mdnsMaxFailures] local failures the device uses the API
/// until a background check finds it locally again.
class MdnsDiscoveryService {
  static final MdnsDiscoveryService _instance = MdnsDiscoveryService._internal();
  factory MdnsDiscoveryService() => _instance;
  MdnsDiscoveryService._internal();

  static const String serviceType = '_http._tcp';

  /// deviceId -> IP address
  final Map<String, String> _deviceIps = {};

  /// mDNS service name -> IP address (hosts not yet matched to a device)
  final Map<String, String> _hostIps = {};

  final Map<String, bool> _localReachable = {};
  final Map<String, int> _consecutiveFailures = {};
  final Map<String, bool> _forcedApiMode = {};

  /// Called when a device switches between LOCAL and API
  void Function(String deviceId, bool isUsingLocal)? onModeChanged;

  Timer? _backgroundCheckTimer;
  Discovery? _discovery;
  bool _isDiscovering = false;

  final Dio _dio = Dio(BaseOptions(
    connectTimeout: Duration(seconds: AppConfig.mdnsHealthCheckTimeout),
    receiveTimeout: Duration(seconds: AppConfig.mdnsHealthCheckTimeout + 1),
    validateStatus: (status) => status != null && status < 500,
  ));

  int get maxConsecutiveFailures => AppConfig.mdnsMaxFailures;
  Duration get backgroundCheckInterval => Duration(minutes: AppConfig.mdnsBackgroundCheckMinutes);

  // ---------------------------------------------------------------------------
  // Mode (LOCAL vs API)
  // ---------------------------------------------------------------------------

  /// True when the app should talk to the device locally
  bool isUsingLocal(String deviceId) {
    if (_forcedApiMode[deviceId] == true) return false;
    if (ipForDevice(deviceId) == null) return false;
    return _localReachable[deviceId] ?? true;
  }

  bool shouldTryLocal(String deviceId) => isUsingLocal(deviceId);
  bool isLocalReachable(String deviceId) => isUsingLocal(deviceId);

  /// Toggle LOCAL <-> API. Returns true if now using LOCAL.
  bool toggleMode(String deviceId) {
    if (isUsingLocal(deviceId)) {
      _forcedApiMode[deviceId] = true;
      onModeChanged?.call(deviceId, false);
      return false;
    }
    _forcedApiMode[deviceId] = false;
    _consecutiveFailures[deviceId] = 0;
    _localReachable[deviceId] = true;
    onModeChanged?.call(deviceId, true);
    return isUsingLocal(deviceId);
  }

  void recordLocalSuccess(String deviceId) {
    _localReachable[deviceId] = true;
    _consecutiveFailures[deviceId] = 0;
  }

  void recordLocalFailure(String deviceId) {
    final failures = (_consecutiveFailures[deviceId] ?? 0) + 1;
    _consecutiveFailures[deviceId] = failures;
    if (failures >= maxConsecutiveFailures && _localReachable[deviceId] != false) {
      _localReachable[deviceId] = false;
      _forcedApiMode[deviceId] = true;
      AppConfig.offlineLog('[MODE] $deviceId: LOCAL failed $failures times, using API');
      onModeChanged?.call(deviceId, false);
    }
  }

  void resetReachability(String deviceId) {
    _localReachable.remove(deviceId);
    _consecutiveFailures.remove(deviceId);
    _forcedApiMode.remove(deviceId);
  }

  void resetAllReachability() {
    _localReachable.clear();
    _consecutiveFailures.clear();
    _forcedApiMode.clear();
  }

  // ---------------------------------------------------------------------------
  // Addresses
  // ---------------------------------------------------------------------------

  /// Known local IP of a device (from discovery or set by the user/server)
  String? ipForDevice(String deviceId) => _deviceIps[deviceId];

  /// Set a device's IP (from the server's localIp field or the user)
  void setDeviceIp(String deviceId, String? ip) {
    if (ip != null && ip.isNotEmpty) _deviceIps[deviceId] = ip;
  }

  /// All deviceId -> IP matches found so far
  Map<String, String> get discoveredDevices => Map.unmodifiable(_deviceIps);

  /// Resolve an address: an IP stays as is, "name.local" uses discovery
  Future<String> resolveAddress(String address) async {
    if (RegExp(r'^(\d{1,3}\.){3}\d{1,3}$').hasMatch(address)) return address;
    if (address.endsWith('.local')) {
      final name = address.substring(0, address.length - '.local'.length);
      final cached = _hostIps[name];
      if (cached != null) return cached;
      await discoverDevices(timeout: const Duration(seconds: 3));
      return _hostIps[name] ?? address;
    }
    return address;
  }

  // ---------------------------------------------------------------------------
  // Discovery
  // ---------------------------------------------------------------------------

  /// Browse the network, then match hosts to device IDs.
  /// [knownDeviceIds] are tried against hosts that did not identify
  /// themselves (older firmware). Returns deviceId -> IP.
  Future<Map<String, String>> discoverDevices({
    Duration timeout = const Duration(seconds: 5),
    List<String> knownDeviceIds = const [],
  }) async {
    if (_isDiscovering) return discoveredDevices;
    _isDiscovering = true;

    try {
      _discovery = await startDiscovery(serviceType, ipLookupType: IpLookupType.v4);
      _discovery!.addServiceListener((service, status) {
        if (status != ServiceStatus.found || service.name == null) return;
        final ip = (service.addresses?.isNotEmpty ?? false)
            ? service.addresses!.first.address
            : service.host;
        if (ip != null && ip.isNotEmpty) _hostIps[service.name!] = ip;
      });
      await Future.delayed(timeout);
    } catch (e) {
      AppConfig.errorLog('[mDNS] Discovery failed', error: e);
    } finally {
      await _stopDiscovery();
      _isDiscovering = false;
    }

    await _identifyHosts(knownDeviceIds);
    return discoveredDevices;
  }

  /// Ask each discovered host which device it is
  Future<void> _identifyHosts(List<String> knownDeviceIds) async {
    final unmatched = <String>[];
    await Future.wait(_hostIps.values.toSet().map((ip) async {
      final id = await _askDeviceId(ip);
      if (id != null) {
        _deviceIps[id] = ip;
      } else {
        unmatched.add(ip);
      }
    }));

    // Older firmware: only /<deviceId>/status answers
    for (final deviceId in knownDeviceIds) {
      if (_deviceIps.containsKey(deviceId)) continue;
      for (final ip in unmatched) {
        if (await _answersAs(ip, deviceId)) {
          _deviceIps[deviceId] = ip;
          break;
        }
      }
    }
  }

  Future<String?> _askDeviceId(String ip) async {
    try {
      final response = await _dio.get('http://$ip/status');
      final data = response.data;
      if (response.statusCode == 200 && data is Map && data['deviceId'] is String) {
        final id = data['deviceId'] as String;
        return id.isEmpty ? null : id;
      }
    } catch (_) {}
    return null;
  }

  Future<bool> _answersAs(String ip, String deviceId) async {
    try {
      final response = await _dio.get('http://$ip/$deviceId/status');
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<void> _stopDiscovery() async {
    if (_discovery != null) {
      try {
        await stopDiscovery(_discovery!);
      } catch (_) {}
      _discovery = null;
    }
  }

  // ---------------------------------------------------------------------------
  // Background checks
  // ---------------------------------------------------------------------------

  /// Check a device that is on API mode now and then; switch back to LOCAL
  /// when it answers again.
  void startBackgroundChecks(List<String> deviceIds) {
    _backgroundCheckTimer?.cancel();
    _backgroundCheckTimer = Timer.periodic(backgroundCheckInterval, (_) async {
      for (final deviceId in deviceIds) {
        if (_forcedApiMode[deviceId] != true) continue;
        if (await checkReachability(deviceId)) {
          _forcedApiMode[deviceId] = false;
          onModeChanged?.call(deviceId, true);
        }
      }
    });
  }

  void stopBackgroundChecks() {
    _backgroundCheckTimer?.cancel();
    _backgroundCheckTimer = null;
  }

  /// Is the device answering at its known IP?
  Future<bool> checkReachability(String deviceId) async {
    final ip = ipForDevice(deviceId);
    if (ip == null) return false;
    final ok = await _answersAs(ip, deviceId) || (await _askDeviceId(ip)) == deviceId;
    if (ok) recordLocalSuccess(deviceId);
    return ok;
  }

  void clearCache() {
    _hostIps.clear();
    _deviceIps.clear();
  }

  Future<void> dispose() async {
    stopBackgroundChecks();
    await _stopDiscovery();
  }
}
