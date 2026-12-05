import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/device.dart';
import '../utils/api_exception.dart';
import '../config/app_config.dart';
import 'device_service.dart';
import 'local_access_service.dart';
import 'mdns_discovery_service.dart';
import 'offline_mode_service.dart';
import 'section_source.dart';

/// Local device info from GET /device (token needed)
class LocalDeviceInfo {
  final bool hasKey;
  final String? deviceId;
  final String? hardwareId;
  final String? firmware;

  LocalDeviceInfo({required this.hasKey, this.deviceId, this.hardwareId, this.firmware});
}

/// Device data with LOCAL first, then the cloud API, plus an offline cache.
///
/// All data lives in the project's sections. Locally that is GET /s on the
/// device, using the section definitions last received from the server.
/// Saving goes through a SectionSource (see section_view.dart).
class OfflineDeviceService {
  final DeviceService _deviceService = DeviceService();
  final OfflineModeService _offlineModeService = OfflineModeService();
  final MdnsDiscoveryService _mdns = MdnsDiscoveryService();
  final LocalAccessService _local = LocalAccessService();

  Future<void> initialize() async {
    await _deviceService.initialize();
    await _offlineModeService.initialize();
    // Offline change queues of the old fixed-data API: nothing can replay them
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('sync_queue');
    await prefs.remove('sync_queue_v2');
  }

  /// Local IP to use for this device right now, or null to use the API.
  /// Needs the section definitions (from the server, cached).
  String? _localHost(Device device) {
    if (device.sections.isEmpty || !_mdns.shouldTryLocal(device.deviceId)) return null;
    return _mdns.ipForDevice(device.deviceId) ?? device.effectiveLocalAddress;
  }

  /// Is this device being reached locally?
  bool isUsingLocal(Device device) => _localHost(device) != null;

  // ---------------------------------------------------------------------------
  // Reading
  // ---------------------------------------------------------------------------

  /// Fresh data for a device: LOCAL, else server, else cache
  Future<Device> getDeviceLiveData(Device device) async {
    final isOffline = await _offlineModeService.isOfflineModeEnabled();
    // The device list has no sections: take the cached ones so the device's
    // own API (GET /s) can be used before the server was reached
    if (device.sections.isEmpty) {
      final cached = await getCachedDevice(device.deviceId);
      if (cached != null && !cached.sections.isEmpty) device = device.copyWith(sections: cached.sections);
    }
    final host = _localHost(device);

    if (host != null) {
      try {
        final fresh = await _getFromLocal(device, host);
        _mdns.recordLocalSuccess(device.deviceId);
        await _cacheDeviceData(fresh);
        return fresh;
      } on ApiException catch (e) {
        if (e.statusCode == 401) rethrow; // needs pairing, tell the user
        _mdns.recordLocalFailure(device.deviceId);
      } catch (_) {
        _mdns.recordLocalFailure(device.deviceId);
      }
    }

    if (!isOffline) {
      try {
        final fresh = await _deviceService.getDevice(device.id);
        _mdns.setDeviceIp(fresh.deviceId, fresh.localIp);
        await _cacheDeviceData(fresh);
        return fresh;
      } on ApiException catch (e) {
        if (e.statusCode == 401 || e.statusCode == 403 || e.statusCode == 404) rethrow;
      }
    }

    final cached = await getCachedDevice(device.deviceId);
    if (cached != null) return cached.copyWith(online: false);
    throw ApiException(message: 'Device not reachable and no saved data available');
  }

  /// GET /s on the device (it also gets the phone's clock), merged into the
  /// cached section definitions
  Future<Device> _getFromLocal(Device device, String host) async {
    final merged = await LocalSectionSource(host: host, deviceId: device.deviceId).load(device.sections);
    return device.copyWith(sections: merged, localIp: host, online: true);
  }

  /// GET /device: activation state ({hasKey, deviceId, hardwareId, firmware})
  Future<LocalDeviceInfo?> getLocalDeviceInfo(String host, {String? deviceId}) async {
    try {
      final r = await _local.request(host, deviceId, 'GET', 'device');
      final data = r.data;
      if (r.statusCode == 200 && data is Map) {
        return LocalDeviceInfo(
          hasKey: data['hasKey'] == true,
          deviceId: data['deviceId'] as String?,
          hardwareId: data['hardwareId']?.toString(),
          firmware: data['firmware']?.toString(),
        );
      }
    } catch (_) {}
    return null;
  }

  // ---------------------------------------------------------------------------
  // Cache
  // ---------------------------------------------------------------------------

  Future<void> _cacheDeviceData(Device device) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('device_cache_${device.deviceId}', jsonEncode(device.toJson()));
  }

  Future<Device?> getCachedDevice(String deviceId) async {
    final prefs = await SharedPreferences.getInstance();
    final json = prefs.getString('device_cache_$deviceId');
    if (json == null) return null;
    try {
      return Device.fromJson(jsonDecode(json) as Map<String, dynamic>);
    } catch (e) {
      AppConfig.errorLog('Error parsing cached device data', error: e);
      return null;
    }
  }

  /// Clear all cached data and pending changes
  Future<void> clearAllCache() async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in prefs.getKeys().toList()) {
      if (key.startsWith('device_cache_') || key.startsWith('device_config_') || key.startsWith('sections_v1_')) {
        await prefs.remove(key);
      }
    }
  }

  /// Clear cache for a specific device
  Future<void> clearDeviceCache(String deviceId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('device_cache_$deviceId');
    await prefs.remove('device_config_$deviceId');
  }
}
