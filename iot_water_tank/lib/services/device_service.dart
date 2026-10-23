import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import '../models/device.dart';
import '../models/device_config_parameter.dart';
import 'api_client.dart';
import 'offline_mode_service.dart';
import '../utils/api_exception.dart';

/// Signed-in device API (IoT Hub, HTTPS, cookie session).
///
/// - GET   /api/devices?page=&limit=&search=&projectId=&assignedOnly=true
///         -> {data: [device], page, totalPages}
/// - GET   /api/devices/{id}  ({id} = Mongo id, the device's "id" field)
/// - PATCH /api/devices/{id}  {controlData|deviceConfig: {key: {value}}}
///         merges per key and returns the updated device. The server pushes
///         the change to the device over MQTT itself.
class DeviceService {
  final ApiClient _apiClient = ApiClient();
  final OfflineModeService _offlineModeService = OfflineModeService();

  static const int _pageSize = 50;
  static const int _maxPages = 20;

  /// Initialize the device service
  Future<void> initialize() async {
    await _apiClient.initialize();
    await _offlineModeService.initialize();
  }

  Future<void> _ensureOnline() async {
    if (await _offlineModeService.isOfflineModeEnabled()) {
      throw ApiException(message: 'Not available in offline mode', statusCode: 0);
    }
  }

  /// Fetch all devices (all pages)
  Future<List<Device>> getDevices({
    bool assignedOnly = true,
    String? projectId,
    String? search,
  }) async {
    await _ensureOnline();

    final devices = <Device>[];
    var page = 1;
    var totalPages = 1;
    do {
      final response = await _apiClient.get(
        AppConfig.devicesEndpoint,
        queryParameters: {
          'page': page,
          'limit': _pageSize,
          if (assignedOnly) 'assignedOnly': 'true',
          if (projectId != null && projectId.isNotEmpty) 'projectId': projectId,
          if (search != null && search.isNotEmpty) 'search': search,
        },
      );

      final data = response.data;
      final List<dynamic> list;
      if (data is Map && data['data'] is List) {
        list = data['data'] as List;
        totalPages = (data['totalPages'] as num?)?.toInt() ?? 1;
      } else if (data is List) {
        list = data;
        totalPages = 1;
      } else {
        throw ApiException(message: 'Unexpected response from server', statusCode: response.statusCode);
      }

      for (final item in list) {
        if (item is Map) {
          devices.add(Device.fromJson(Map<String, dynamic>.from(item)));
        }
      }
      page++;
    } while (page <= totalPages && page <= _maxPages);

    return devices;
  }

  /// Get a single device. [id] is the Mongo id (Device.id).
  Future<Device> getDevice(String id) async {
    await _ensureOnline();
    final response = await _apiClient.get('${AppConfig.devicesEndpoint}/$id');
    final device = _parseDevice(response.data);
    await _cacheDeviceConfig(device.deviceId, device.deviceConfig);
    return device;
  }

  /// PATCH only the given fields. Values are wrapped as {key: {value}}.
  Future<Device> patchDevice(
    String id, {
    Map<String, dynamic>? controlValues,
    Map<String, dynamic>? configValues,
  }) async {
    await _ensureOnline();
    final body = <String, dynamic>{
      if (controlValues != null && controlValues.isNotEmpty)
        'controlData': controlValues.map((k, v) => MapEntry(k, {'value': v})),
      if (configValues != null && configValues.isNotEmpty)
        'deviceConfig': configValues.map((k, v) => MapEntry(k, {'value': v})),
    };
    final response = await _apiClient.patch('${AppConfig.devicesEndpoint}/$id', data: body);
    return _parseDevice(response.data);
  }

  /// Update a single control value
  Future<Device> updateSingleControl(String id, String controlKey, dynamic value) {
    return patchDevice(id, controlValues: {controlKey: value});
  }

  /// Update the changed config fields only
  Future<Device> updateDeviceConfig(
    String id,
    Map<String, DeviceConfigParameter> changedConfig,
  ) {
    return patchDevice(
      id,
      configValues: changedConfig.map((k, v) => MapEntry(k, v.value)),
    );
  }

  Device _parseDevice(dynamic data) {
    if (data is Map && data['deviceId'] != null) {
      return Device.fromJson(Map<String, dynamic>.from(data));
    }
    if (data is Map && data['data'] is Map) {
      return Device.fromJson(Map<String, dynamic>.from(data['data'] as Map));
    }
    throw ApiException(message: 'Unexpected response from server');
  }

  /// Unique projects in a device list: projectId -> display name
  Map<String, String> getProjects(List<Device> devices) {
    final projects = <String, String>{};
    for (final device in devices) {
      final id = device.projectId;
      if (id == null) continue;
      projects[id] = device.projectName ?? device.projectCode ?? id;
    }
    return projects;
  }

  /// Claim a device by its full Device ID (e.g. wt001-DEV-01-<24 hex>)
  Future<Map<String, dynamic>> claimDevice(String deviceId) async {
    final response = await _apiClient.post(
      '${AppConfig.devicesEndpoint}/claim',
      data: {'deviceId': deviceId.trim()},
    );
    final data = response.data;
    return data is Map<String, dynamic> ? data : <String, dynamic>{};
  }

  /// Add a device to the signed-in account with its QR app code (ac_...).
  /// The QR proves the user has the device. Returns the server message.
  Future<String> claimByAppCode(String appCode) async {
    try {
      final response = await _apiClient.post(
        '${AppConfig.devicesEndpoint}/claim',
        data: {'appCode': appCode},
      );
      final data = response.data;
      final msg = data is Map ? data['message']?.toString() : null;
      return msg ?? 'Added to your devices';
    } on ApiException catch (e) {
      switch (e.statusCode) {
        case 404:
          throw ApiException(message: "This QR code isn't valid anymore.", statusCode: 404);
        case 429:
          throw ApiException(message: 'Too many tries. Wait a minute and try again.', statusCode: 429);
        case 409:
          // Server explains who owns it; keep its message
          throw ApiException(
            message: e.data is Map ? e.message : 'This device already belongs to another account.',
            statusCode: 409,
          );
      }
      rethrow;
    }
  }

  /// Unclaim a device (remove from account)
  Future<Map<String, dynamic>> unclaimDevice(String deviceId) async {
    final response = await _apiClient.post(
      '${AppConfig.devicesEndpoint}/unclaim',
      data: {'deviceId': deviceId.trim()},
    );
    final data = response.data;
    return data is Map<String, dynamic> ? data : <String, dynamic>{};
  }

  /// Cache device config for offline use
  Future<void> _cacheDeviceConfig(String deviceId, Map<String, DeviceConfigParameter> config) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final configJson = config.map((key, value) => MapEntry(key, value.toJson()));
      await prefs.setString('device_config_$deviceId', jsonEncode(configJson));
    } catch (e) {
      AppConfig.errorLog('Failed to cache device config', error: e);
    }
  }
}
