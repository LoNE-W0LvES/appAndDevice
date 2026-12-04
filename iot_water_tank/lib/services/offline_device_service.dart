import 'dart:async';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/device.dart';
import '../models/device_config_parameter.dart';
import '../models/control_data.dart';
import '../models/telemetry_data.dart';
import '../utils/api_exception.dart';
import '../config/app_config.dart';
import 'device_service.dart';
import 'local_access_service.dart';
import 'mdns_discovery_service.dart';
import 'offline_mode_service.dart';

/// Where a change was sent
enum UpdateTarget { local, server, queued }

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
/// Local API (same shapes as the server): GET /<deviceId>/telemetry|control|config
/// return {key: {value, lastModified, ...}}; POST /control and /config take
/// {key: {value, lastModified}} (ms; the newer one wins).
class OfflineDeviceService {
  final DeviceService _deviceService = DeviceService();
  final OfflineModeService _offlineModeService = OfflineModeService();
  final MdnsDiscoveryService _mdns = MdnsDiscoveryService();
  final LocalAccessService _local = LocalAccessService();

  static const String _queueKey = 'sync_queue_v2';

  Future<void> initialize() async {
    await _deviceService.initialize();
    await _offlineModeService.initialize();
    // Old queue format (whole objects, by deviceId only) cannot be replayed
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('sync_queue');
  }

  /// Local IP to use for this device right now, or null to use the API
  String? _localHost(Device device) {
    if (!_mdns.shouldTryLocal(device.deviceId)) return null;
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
    final host = _localHost(device);

    if (host != null) {
      try {
        final fresh = await _getFromLocal(device, host);
        _mdns.recordLocalSuccess(device.deviceId);
        // Device has no battery clock: give it the phone's time (throttled)
        unawaited(_local.syncTime(host, device.deviceId));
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

  Future<Device> _getFromLocal(Device device, String host) async {
    final id = device.deviceId;
    final results = await Future.wait([
      _local.request(host, id, 'GET', 'telemetry'),
      _local.request(host, id, 'GET', 'control'),
      _local.request(host, id, 'GET', 'config'),
    ]);
    for (final r in results) {
      if (r.statusCode != 200) {
        throw ApiException(message: 'Device returned ${r.statusCode}', statusCode: r.statusCode);
      }
    }

    final telemetryJson = _extract(results[0].data, 'telemetryData');
    final controlJson = _extract(results[1].data, 'controlData');
    final configJson = _extract(results[2].data, 'deviceConfig');

    // Parse with the same rules as server data, keep name/project/etc.
    final parsed = Device.fromJson({
      'id': device.id,
      'deviceId': id,
      'name': device.name,
      'telemetryData': telemetryJson,
      'controlData': controlJson,
      'deviceConfig': configJson,
    });

    return device.copyWith(
      telemetryData: _mergeLabels(parsed.telemetryData, device.telemetryData),
      controlData: _mergeControlLabels(parsed.controlData, device.controlData),
      deviceConfig: _mergeConfigLabels(parsed.deviceConfig, device.deviceConfig),
      localIp: host,
      online: true,
    );
  }

  /// Device data may be raw {key:{...}} or wrapped {success, data:{[key]:{...}}}
  Map<String, dynamic> _extract(dynamic body, String dataKey) {
    if (body is! Map) return {};
    if (body['data'] is Map && (body['data'] as Map)[dataKey] is Map) {
      return Map<String, dynamic>.from((body['data'] as Map)[dataKey] as Map);
    }
    if (body[dataKey] is Map) return Map<String, dynamic>.from(body[dataKey] as Map);
    final result = Map<String, dynamic>.from(body);
    result.remove('timestamp');
    result.remove('success');
    result.remove('message');
    return result;
  }

  // The device may send only values; keep labels/units known from the server
  Map<String, TelemetryData> _mergeLabels(Map<String, TelemetryData> fresh, Map<String, TelemetryData> known) {
    return fresh.map((k, v) {
      final old = known[k];
      return MapEntry(
        k,
        TelemetryData(
          key: k,
          type: v.type,
          value: v.value,
          label: v.label ?? old?.label,
          unit: v.unit ?? old?.unit,
          timestamp: v.timestamp,
        ),
      );
    });
  }

  Map<String, ControlData> _mergeControlLabels(Map<String, ControlData> fresh, Map<String, ControlData> known) {
    return fresh.map((k, v) {
      final old = known[k];
      if (old == null) return MapEntry(k, v);
      return MapEntry(
        k,
        v.copyWith(
          label: v.label == k ? old.label : v.label,
          type: old.type,
          options: v.options ?? old.options,
          unit: v.unit ?? old.unit,
        ),
      );
    });
  }

  Map<String, DeviceConfigParameter> _mergeConfigLabels(
      Map<String, DeviceConfigParameter> fresh, Map<String, DeviceConfigParameter> known) {
    return fresh.map((k, v) {
      final old = known[k];
      if (old == null) return MapEntry(k, v);
      return MapEntry(
        k,
        v.copyWith(
          label: v.label == k ? old.label : v.label,
          type: old.type,
          options: v.options ?? old.options,
          description: v.description ?? old.description,
        ),
      );
    });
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
  // Writing
  // ---------------------------------------------------------------------------

  /// Change one control: LOCAL, else PATCH server, else queue for later
  Future<UpdateTarget> updateControl(Device device, String key, dynamic value) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final host = _localHost(device);

    if (host != null) {
      try {
        final r = await _local.request(host, device.deviceId, 'POST', 'control', data: {
          key: {'value': value, 'lastModified': now},
        });
        if (r.statusCode == 200) {
          _mdns.recordLocalSuccess(device.deviceId);
          return UpdateTarget.local;
        }
      } on ApiException catch (e) {
        if (e.statusCode == 401) rethrow;
      } catch (_) {}
      _mdns.recordLocalFailure(device.deviceId);
    }

    if (!await _offlineModeService.isOfflineModeEnabled()) {
      try {
        await _deviceService.patchDevice(device.id, controlValues: {key: value});
        return UpdateTarget.server;
      } on ApiException catch (e) {
        // Rejected by the server: report it, don't queue it
        if (e.statusCode != null && e.statusCode! > 0) rethrow;
      }
    }

    await _queue(device, 'controlData', key, value, now);
    return UpdateTarget.queued;
  }

  /// Change config fields: LOCAL, else PATCH server (changed fields only)
  Future<UpdateTarget> updateConfig(Device device, Map<String, dynamic> changedValues) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final host = _localHost(device);

    if (host != null) {
      try {
        final r = await _local.request(host, device.deviceId, 'POST', 'config',
            data: changedValues.map((k, v) => MapEntry(k, {'value': v, 'lastModified': now})));
        if (r.statusCode == 200) {
          _mdns.recordLocalSuccess(device.deviceId);
          return UpdateTarget.local;
        }
      } on ApiException catch (e) {
        if (e.statusCode == 401) rethrow;
      } catch (_) {}
      _mdns.recordLocalFailure(device.deviceId);
    }

    if (await _offlineModeService.isOfflineModeEnabled()) {
      throw ApiException(message: 'Device not reachable on this network');
    }
    await _deviceService.patchDevice(device.id, configValues: changedValues);
    return UpdateTarget.server;
  }

  // ---------------------------------------------------------------------------
  // Offline queue (replayed with PATCH, changed fields only)
  // ---------------------------------------------------------------------------

  Future<List<Map<String, dynamic>>> _readQueue() async {
    final prefs = await SharedPreferences.getInstance();
    final json = prefs.getString(_queueKey);
    if (json == null) return [];
    try {
      return List<Map<String, dynamic>>.from(jsonDecode(json) as List);
    } catch (_) {
      return [];
    }
  }

  Future<void> _writeQueue(List<Map<String, dynamic>> queue) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_queueKey, jsonEncode(queue));
  }

  Future<void> _queue(Device device, String section, String key, dynamic value, int ts) async {
    final queue = await _readQueue();
    queue.removeWhere((i) => i['id'] == device.id && i['section'] == section && i['key'] == key);
    queue.add({'id': device.id, 'section': section, 'key': key, 'value': value, 'ts': ts});
    await _writeQueue(queue);
  }

  /// Send queued changes. Per device: one GET to compare times, then one
  /// PATCH with only the fields that are newer here than on the server.
  /// A 401 stops the sync and keeps the queue (the user must sign in again).
  Future<SyncResult> syncPendingChanges() async {
    final queue = await _readQueue();
    if (queue.isEmpty) return SyncResult(synced: 0, failed: 0);

    final byDevice = <String, List<Map<String, dynamic>>>{};
    for (final item in queue) {
      byDevice.putIfAbsent(item['id'] as String, () => []).add(item);
    }

    var synced = 0;
    final remaining = <Map<String, dynamic>>[];
    var stop = false;

    for (final entry in byDevice.entries) {
      if (stop) {
        remaining.addAll(entry.value);
        continue;
      }
      try {
        final server = await _deviceService.getDevice(entry.key);
        final control = <String, dynamic>{};
        final config = <String, dynamic>{};
        for (final item in entry.value) {
          final key = item['key'] as String;
          final ts = item['ts'] as int;
          final serverTs = item['section'] == 'controlData'
              ? server.controlData[key]?.lastModified
              : server.deviceConfig[key]?.lastModified;
          if (serverTs != null && serverTs >= ts) continue; // server is newer
          (item['section'] == 'controlData' ? control : config)[key] = item['value'];
        }
        if (control.isNotEmpty || config.isNotEmpty) {
          await _deviceService.patchDevice(entry.key, controlValues: control, configValues: config);
        }
        synced += entry.value.length;
      } on ApiException catch (e) {
        if (e.statusCode == 401) stop = true;
        // 403/404: the change can never be applied, drop it
        if (e.statusCode != 403 && e.statusCode != 404) remaining.addAll(entry.value);
      } catch (_) {
        remaining.addAll(entry.value);
      }
    }

    await _writeQueue(remaining);
    return SyncResult(synced: synced, failed: remaining.length, needsLogin: stop);
  }

  Future<int> getPendingChangesCount() async => (await _readQueue()).length;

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
      if (key.startsWith('device_cache_') || key.startsWith('device_config_') || key == _queueKey) {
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

/// Result of sync operation
class SyncResult {
  final int synced;
  final int failed;
  final bool needsLogin;

  SyncResult({required this.synced, required this.failed, this.needsLogin = false});

  bool get hasFailures => failed > 0;
  bool get allSynced => failed == 0 && synced > 0;
}
