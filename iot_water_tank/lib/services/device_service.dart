import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import '../models/device.dart';
import '../models/control_data.dart';
import '../models/device_config_parameter.dart';
import 'api_client.dart';
import 'offline_mode_service.dart';
import '../utils/api_exception.dart';

/// Service for managing devices and their control/telemetry data
class DeviceService {
  final ApiClient _apiClient = ApiClient();
  final OfflineModeService _offlineModeService = OfflineModeService();

  /// Initialize the device service
  Future<void> initialize() async {
    await _apiClient.initialize();
    await _offlineModeService.initialize();
  }

  /// Convert full format data to simplified format (value + options only)
  /// Full format: {key: "foo", label: "Foo", type: "number", value: 42}
  /// Simplified format: {value: 42} or {value: "x", options: ["x", "y"]}
  Map<String, dynamic> _convertToSimplifiedFormat(Map<String, dynamic> data) {
    final simplified = <String, dynamic>{};

    data.forEach((key, value) {
      if (value is Map<String, dynamic>) {
        final simplifiedValue = <String, dynamic>{};

        // Keep only 'value' and 'options' fields
        if (value.containsKey('value')) {
          simplifiedValue['value'] = value['value'];
        }
        if (value.containsKey('options')) {
          simplifiedValue['options'] = value['options'];
        }

        simplified[key] = simplifiedValue;
      }
    });

    return simplified;
  }

  /// Fetch all devices
  Future<List<Device>> getDevices({
    bool assignedOnly = true,
    String? projectId,
  }) async {
    // Check if offline mode is enabled - prevent server calls
    final isOffline = await _offlineModeService.isOfflineModeEnabled();
    if (isOffline) {
      AppConfig.offlineLog('DeviceService: Skipping getDevices server call in offline mode');
      throw ApiException(
        message: 'Cannot fetch devices in offline mode. Use DeviceProvider which loads offline devices.',
        statusCode: 0,
      );
    }

    try {
      final queryParams = <String, dynamic>{};
      if (assignedOnly) {
        queryParams['assignedOnly'] = 'true';
      }
      if (projectId != null && projectId.isNotEmpty) {
        queryParams['projectId'] = projectId;
      }

      final response = await _apiClient.get(
        AppConfig.devicesEndpoint,
        queryParameters: queryParams,
      );

      if (response.statusCode == 200) {
        final data = response.data;

        // Handle both {data: [...]} and direct array response
        List<dynamic> deviceList;
        if (data is Map && data.containsKey('data')) {
          deviceList = data['data'] as List<dynamic>;
        } else if (data is List) {
          deviceList = data;
        } else {
          throw ApiException(
            message: 'Unexpected response format',
            statusCode: response.statusCode,
            data: data,
          );
        }

        return deviceList.map((json) {
          final deviceData = json as Map<String, dynamic>;

          // Convert to simplified format (value + options only)
          if (deviceData.containsKey('deviceConfig') && deviceData['deviceConfig'] is Map<String, dynamic>) {
            deviceData['deviceConfig'] = _convertToSimplifiedFormat(deviceData['deviceConfig'] as Map<String, dynamic>);
          }
          if (deviceData.containsKey('controlData') && deviceData['controlData'] is Map<String, dynamic>) {
            deviceData['controlData'] = _convertToSimplifiedFormat(deviceData['controlData'] as Map<String, dynamic>);
          }
          if (deviceData.containsKey('telemetryData') && deviceData['telemetryData'] is Map<String, dynamic>) {
            deviceData['telemetryData'] = _convertToSimplifiedFormat(deviceData['telemetryData'] as Map<String, dynamic>);
          }

          return Device.fromJson(deviceData);
        }).toList();
      }

      throw ApiException(
        message: 'Failed to fetch devices',
        statusCode: response.statusCode,
      );
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromError(e);
    }
  }

  /// Get a single device by ID using simplified endpoints
  Future<Device> getDevice(String deviceId) async {
    // Check if offline mode is enabled - prevent server calls
    final isOffline = await _offlineModeService.isOfflineModeEnabled();
    if (isOffline) {
      AppConfig.offlineLog('DeviceService: Skipping getDevice server call in offline mode');
      throw ApiException(
        message: 'Cannot fetch device in offline mode. Use OfflineDeviceService instead.',
        statusCode: 0,
      );
    }

    try {
      // Fetch config, control, and telemetry in parallel using simplified endpoints
      final results = await Future.wait([
        _apiClient.get(
          '${AppConfig.deviceConfigEndpoint}?deviceId=$deviceId&fields=value,options',
        ),
        _apiClient.get(
          '${AppConfig.deviceControlEndpoint}?deviceId=$deviceId&fields=value',
        ),
        _apiClient.get(
          '${AppConfig.deviceTelemetryEndpoint}?deviceId=$deviceId&fields=value',
        ),
      ]);

      final configResponse = results[0];
      final controlResponse = results[1];
      final telemetryResponse = results[2];

      // Extract data from {success: true, data: {...}} wrapper
      final configWrapper = configResponse.data as Map<String, dynamic>;
      final controlWrapper = controlResponse.data as Map<String, dynamic>;
      final telemetryWrapper = telemetryResponse.data as Map<String, dynamic>;

      final configDataObj = configWrapper['data'] as Map<String, dynamic>;
      final controlDataObj = controlWrapper['data'] as Map<String, dynamic>;
      final telemetryDataObj = telemetryWrapper['data'] as Map<String, dynamic>;

      // Extract simplified data (value, options only) - already in simplified format!
      final configData = configDataObj['deviceConfig'] as Map<String, dynamic>? ?? {};
      final controlData = controlDataObj['controlData'] as Map<String, dynamic>? ?? {};
      final telemetryData = telemetryDataObj['telemetryData'] as Map<String, dynamic>? ?? {};

      // Get device name from config response
      final deviceName = configDataObj['name'] as String? ?? 'Unknown Device';

      final deviceData = <String, dynamic>{
        'id': deviceId,
        'name': deviceName,
        'deviceId': deviceId,
        'projectId': AppConfig.projectId,
        'telemetryData': telemetryData,
        'controlData': controlData,
        'deviceConfig': configData,
      };

      final device = Device.fromJson(deviceData);

      // Cache device config for offline use
      await _cacheDeviceConfig(deviceId, device.deviceConfig);

      return device;
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromError(e);
    }
  }

  /// Update device control data
  Future<Device> updateControlData(
    String deviceId,
    Map<String, ControlData> controlData,
  ) async {
    try {
      // Convert control data to simplified format {key: {value: x}}
      final controlUpdates = controlData.map(
        (key, value) => MapEntry(key, {'value': value.value}),
      );

      // Use simplified control endpoint
      await _apiClient.post(
        '${AppConfig.deviceControlEndpoint}?deviceId=$deviceId',
        data: controlUpdates,
      );

      // Fetch updated device using simplified endpoints
      return await getDevice(deviceId);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromError(e);
    }
  }

  /// Update a single control value
  Future<Device> updateSingleControl(
    String deviceId,
    String controlKey,
    dynamic value,
    String type,
  ) async {
    try {
      // Use simplified control endpoint
      await _apiClient.post(
        '${AppConfig.deviceControlEndpoint}?deviceId=$deviceId',
        data: {
          controlKey: {'value': value},
        },
      );

      // Fetch updated device using simplified endpoints
      return await getDevice(deviceId);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromError(e);
    }
  }

  /// Get unique project IDs from devices list (for filtering)
  Set<String> getProjectIds(List<Device> devices) {
    return devices
        .where((device) => device.projectId != null)
        .map((device) => device.projectId!)
        .toSet();
  }

  /// Get unique project names from devices list (for filtering)
  Map<String, String> getProjects(List<Device> devices) {
    final projects = <String, String>{};
    for (final device in devices) {
      if (device.projectId != null && device.projectName != null) {
        projects[device.projectId!] = device.projectName!;
      }
    }
    return projects;
  }

  /// Claim a device by Device ID
  Future<Map<String, dynamic>> claimDevice(String deviceId) async {
    try {
      final response = await _apiClient.post(
        '${AppConfig.devicesEndpoint}/claim',
        data: {'deviceId': deviceId.trim()},
      );

      if (response.statusCode == 200) {
        return response.data as Map<String, dynamic>;
      }

      throw ApiException(
        message: 'Failed to claim device',
        statusCode: response.statusCode,
      );
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromError(e);
    }
  }

  /// Unclaim a device (remove from account)
  Future<Map<String, dynamic>> unclaimDevice(String deviceId) async {
    try {
      final response = await _apiClient.post(
        '${AppConfig.devicesEndpoint}/unclaim',
        data: {'deviceId': deviceId.trim()},
      );

      if (response.statusCode == 200) {
        return response.data as Map<String, dynamic>;
      }

      throw ApiException(
        message: 'Failed to remove device',
        statusCode: response.statusCode,
      );
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromError(e);
    }
  }

  /// Update device configuration (config_update flag disabled)
  Future<Device> updateDeviceConfig(
    String deviceId,
    Map<String, DeviceConfigParameter> deviceConfig,
  ) async {
    // Check if offline mode is enabled - prevent server calls
    final isOffline = await _offlineModeService.isOfflineModeEnabled();
    if (isOffline) {
      AppConfig.offlineLog('DeviceService: Cannot update device config in offline mode. Use OfflineDeviceService instead.');
      throw ApiException(
        message: 'Cannot update device config in offline mode. Use local device endpoint.',
        statusCode: 0,
      );
    }

    try {
      // Use simplified config endpoint
      // Convert deviceConfig to simplified format {key: {value: x}}
      final configUpdates = deviceConfig.map(
        (key, value) => MapEntry(key, {'value': value.value}),
      );

      await _apiClient.post(
        AppConfig.deviceConfigEndpoint,
        data: {
          'deviceId': deviceId,
          'configUpdates': configUpdates,
        },
      );

      // Fetch updated device using simplified endpoints
      return await getDevice(deviceId);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException.fromError(e);
    }
  }

  /// Cache device config for offline use
  Future<void> _cacheDeviceConfig(String deviceId, Map<String, DeviceConfigParameter> config) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cacheKey = 'device_config_$deviceId';
      final configJson = config.map((key, value) => MapEntry(key, value.toJson()));
      final jsonString = jsonEncode(configJson);
      await prefs.setString(cacheKey, jsonString);
      AppConfig.offlineLog('Cached device config for $deviceId');
    } catch (e) {
      AppConfig.errorLog('Failed to cache device config', error: e);
    }
  }
}
