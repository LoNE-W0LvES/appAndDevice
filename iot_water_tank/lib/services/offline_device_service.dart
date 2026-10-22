import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/device.dart';
import '../models/device_config_parameter.dart';
import '../utils/api_exception.dart';
import '../config/app_config.dart';
import 'api_client.dart';
import 'offline_mode_service.dart';
import 'timestamp_service.dart';
import 'mdns_discovery_service.dart';

/// Service for offline-capable device operations
/// Tries local IP first, then falls back to server (unless in offline mode)
class OfflineDeviceService {
  final ApiClient _apiClient;
  final OfflineModeService _offlineModeService;
  final TimestampService _timestampService;
  final MdnsDiscoveryService _mdnsService;
  Dio? _localDio;

  // In-memory cache to avoid repeatedly reading from SharedPreferences
  final Map<String, Map<String, DeviceConfigParameter>> _configCache = {};

  OfflineDeviceService()
      : _apiClient = ApiClient(),
        _offlineModeService = OfflineModeService(),
        _timestampService = TimestampService(),
        _mdnsService = MdnsDiscoveryService();

  Future<void> initialize() async {
    await _apiClient.initialize();
    await _offlineModeService.initialize();

    // Create a separate Dio instance for local connections
    _localDio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 5),  // Faster timeout for mDNS failures
      receiveTimeout: const Duration(seconds: 10),  // Longer for actual data transfer
      sendTimeout: const Duration(seconds: 10),
      validateStatus: (status) => status! < 500,
      headers: {
        'Connection': 'keep-alive',  // Reuse TCP connections for faster subsequent requests
      },
    ));
  }

  /// Resolve address (hostname or IP)
  /// If it's a .local hostname, tries to resolve via mDNS first
  Future<String> _resolveAddress(String address) async {
    // If already an IP address, return as-is
    if (RegExp(r'^(\d{1,3}\.){3}\d{1,3}$').hasMatch(address)) {
      return address;
    }

    // If it's a .local hostname, try mDNS discovery
    if (address.endsWith('.local')) {
      // Try to get discovered IP from cache first
      final cachedIp = _mdnsService.getDiscoveredIp(address);
      if (cachedIp != null) return cachedIp;

      // Not in cache, try discovery (quick timeout)
      final discoveredIp = await _mdnsService.discoverDevice(
        address,
        timeout: const Duration(seconds: 3),
      );
      if (discoveredIp != null) return discoveredIp;
    }

    // Return original address
    return address;
  }

  /// Extract data from response, handling both wrapped and raw formats
  /// Wrapped format: {success: true, data: {telemetryData: {...}}}
  /// Raw format: {waterLevel: 74, currInflow: 0, ...}
  Map<String, dynamic> _extractData(dynamic responseData, String dataKey) {
    if (responseData is! Map) return <String, dynamic>{};

    final data = responseData as Map;

    // Check for wrapped format: {success: true, data: {[dataKey]: {...}}}
    if (data.containsKey('success') && data.containsKey('data')) {
      final innerData = data['data'];
      if (innerData is Map && innerData.containsKey(dataKey)) {
        final extracted = innerData[dataKey];
        if (extracted is Map) {
          return Map<String, dynamic>.from(extracted);
        }
      }
    }

    // Raw format: just return the data as-is (excluding 'timestamp' metadata)
    final result = Map<String, dynamic>.from(data);
    // Remove metadata fields that shouldn't be treated as data
    result.remove('timestamp');
    result.remove('success');
    result.remove('message');
    return result;
  }

  /// Get full device data including config (use for settings)
  /// Uses smart reachability: only tries local if device was previously reachable
  /// Respects forced connection modes (FORCE_LOCAL, FORCE_API, AUTO)
  Future<Device> getDevice(String deviceId, {String? localIp}) async {
    final isOffline = await _offlineModeService.isOfflineModeEnabled();

    // Check if should try local (respects forced mode and reachability)
    final shouldTryLocal = _mdnsService.shouldTryLocal(deviceId);

    // Only try local connection if mode allows it
    if (localIp != null && localIp.isNotEmpty && shouldTryLocal) {
      try {
        final localDevice = await _getDeviceFromLocal(deviceId, localIp);
        _mdnsService.recordLocalSuccess(deviceId);
        await _cacheDeviceData(deviceId, localDevice);
        await _cacheDeviceConfig(deviceId, localDevice.deviceConfig);
        return localDevice;
      } catch (e) {
        _mdnsService.recordLocalFailure(deviceId);
        if (isOffline) {
          final cachedDevice = await _getCachedDeviceData(deviceId);
          if (cachedDevice != null) return cachedDevice;
          throw ApiException(message: 'Device not reachable and no cached data available');
        }
      }
    }

    // Fall back to server (only if not in offline mode)
    if (!isOffline) {
      try {
        final response = await _apiClient.get('/api/devices/$deviceId');
        final device = Device.fromJson(response.data);

        // Cache the full data locally
        await _cacheDeviceData(deviceId, device);
        await _cacheDeviceConfig(deviceId, device.deviceConfig);

        return device;
      } catch (e) {
        // Try to return cached data if available
        final cachedDevice = await _getCachedDeviceData(deviceId);
        if (cachedDevice != null) {
          AppConfig.offlineLog('Using cached full device data (server failed)');
          return cachedDevice;
        }

        throw ApiException(message: 'Failed to fetch device data');
      }
    } else {
      // Offline mode with no local IP - use cached data only
      final cachedDevice = await _getCachedDeviceData(deviceId);
      if (cachedDevice != null) {
        AppConfig.offlineLog('Offline mode: Using cached full device data');
        return cachedDevice;
      }
      throw ApiException(message: 'No device data available in offline mode');
    }
  }

  /// Get device live data (telemetry + control only, use cached config)
  /// This is more efficient for regular dashboard updates
  /// Uses smart reachability: only tries local if device was previously reachable
  /// Respects forced connection modes (FORCE_LOCAL, FORCE_API, AUTO)
  Future<Device> getDeviceLiveData(String deviceId, {String? localIp}) async {
    final isOffline = await _offlineModeService.isOfflineModeEnabled();

    // Check if should try local (respects forced mode and reachability)
    final shouldTryLocal = _mdnsService.shouldTryLocal(deviceId);

    // Only try local connection if mode allows it
    if (localIp != null && localIp.isNotEmpty && shouldTryLocal) {
      try {
        final localDevice = await _getDeviceFromLocal(deviceId, localIp);
        _mdnsService.recordLocalSuccess(deviceId);
        await _cacheDeviceData(deviceId, localDevice);
        await _cacheDeviceConfig(deviceId, localDevice.deviceConfig);
        return localDevice;
      } catch (e) {
        _mdnsService.recordLocalFailure(deviceId);
        if (isOffline) {
          final cachedDevice = await _getCachedDeviceData(deviceId);
          if (cachedDevice != null) return cachedDevice;
          throw ApiException(message: 'Device not reachable and no cached data available');
        }
      }
    }

    // Fall back to server (only if not in offline mode)
    if (!isOffline) {
      try {
        final device = await _getDeviceFromServer(deviceId);
        await _cacheDeviceData(deviceId, device);
        await _cacheDeviceConfig(deviceId, device.deviceConfig);
        return device;
      } catch (e) {
        final cachedDevice = await _getCachedDeviceData(deviceId);
        if (cachedDevice != null) return cachedDevice;
        throw ApiException(message: 'Failed to fetch device data');
      }
    } else {
      final cachedDevice = await _getCachedDeviceData(deviceId);
      if (cachedDevice != null) return cachedDevice;
      throw ApiException(message: 'No device data available in offline mode');
    }
  }

  /// Get device from local IP
  Future<Device> _getDeviceFromLocal(String deviceId, String localIp) async {
    if (_localDio == null) throw Exception('Service not initialized');

    // Resolve address (mDNS if needed)
    final resolvedIp = await _resolveAddress(localIp);

    // Fetch telemetry, control, and config data from device's local endpoints
    // deviceId should be the FULL device identifier (e.g., wt001-DEV-02-690e6a9d092433c0acfb9178)
    final telemetryUrl = 'http://$resolvedIp/$deviceId/telemetry';
    final controlUrl = 'http://$resolvedIp/$deviceId/control';
    final configUrl = 'http://$resolvedIp/$deviceId/config';

    try {
      // Log webserver requests
      AppConfig.offlineLog('[WEBSERVER] >> GET /$deviceId/telemetry');
      AppConfig.offlineLog('[WEBSERVER] >> GET /$deviceId/control');
      AppConfig.offlineLog('[WEBSERVER] >> GET /$deviceId/config');

      // Fetch all three endpoints IN PARALLEL for faster response
      final results = await Future.wait([
        _localDio!.get(telemetryUrl),
        _localDio!.get(controlUrl),
        _localDio!.get(configUrl),
      ]);

      final telemetryResponse = results[0];
      final controlResponse = results[1];
      final configResponse = results[2];

      // Log webserver responses
      AppConfig.offlineLog('[WEBSERVER] << Telemetry: ${telemetryResponse.data}');
      AppConfig.offlineLog('[WEBSERVER] << Control: ${controlResponse.data}');
      AppConfig.offlineLog('[WEBSERVER] << Config: ${configResponse.data}');


      if (telemetryResponse.statusCode == 200 &&
          controlResponse.statusCode == 200 &&
          configResponse.statusCode == 200) {
        // Merge telemetry, control, and config data into a device object
        // Handle both wrapped format {success: true, data: {...}} and raw format
        final telemetryData = _extractData(telemetryResponse.data, 'telemetryData');
        final controlData = _extractData(controlResponse.data, 'controlData');
        final configData = _extractData(configResponse.data, 'deviceConfig');

        final deviceData = <String, dynamic>{
          'id': deviceId,
          'name': deviceId, // Will be overridden by cached data if available
          'deviceId': deviceId,
          'projectId': AppConfig.projectId,
          'isActive': true,
          'telemetryData': telemetryData,
          'controlData': controlData,
          'deviceConfig': configData,
          'localIp': localIp, // Preserve local IP for future requests
        };

        try {
          return Device.fromJson(deviceData);
        } catch (e) {
          AppConfig.errorLog('Device.fromJson failed', error: e);
          rethrow;
        }
      } else {
        throw ApiException(
          message: 'Local device returned status: telemetry=${telemetryResponse.statusCode}, control=${controlResponse.statusCode}, config=${configResponse.statusCode}',
        );
      }
    } catch (e) {
      // Check if this is an mDNS hostname resolution failure
      if (localIp.endsWith('.local') && e.toString().contains('Failed host lookup')) {
        AppConfig.errorLog(
          'mDNS hostname resolution failed. Android has limited mDNS support. '
          'Please set the device IP address manually in device settings.',
          error: e,
        );
        throw ApiException(
          message: 'Cannot resolve $localIp. Android requires manual IP address. '
                  'Go to device settings and set the IP address (e.g., 192.168.1.100)',
        );
      }
      AppConfig.errorLog('Failed to fetch from local device', error: e);
      rethrow;
    }
  }

  /// Get device from server using simplified endpoints
  /// This uses the new /api/device/* endpoints with minimal payload
  Future<Device> _getDeviceFromServer(String deviceId) async {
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

      if (configResponse.statusCode == 200 &&
          controlResponse.statusCode == 200 &&
          telemetryResponse.statusCode == 200) {
        // Extract data from {success: true, data: {...}} wrapper
        final configWrapper = configResponse.data as Map<String, dynamic>;
        final controlWrapper = controlResponse.data as Map<String, dynamic>;
        final telemetryWrapper = telemetryResponse.data as Map<String, dynamic>;

        final configDataObj = configWrapper['data'] as Map<String, dynamic>;
        final controlDataObj = controlWrapper['data'] as Map<String, dynamic>;
        final telemetryDataObj = telemetryWrapper['data'] as Map<String, dynamic>;

        // Extract simplified data (value, options only)
        final configData = configDataObj['deviceConfig'] as Map<String, dynamic>? ?? {};
        final controlData = controlDataObj['controlData'] as Map<String, dynamic>? ?? {};
        final telemetryData = telemetryDataObj['telemetryData'] as Map<String, dynamic>? ?? {};

        // Get device metadata from one of the responses
        final deviceName = configDataObj['name'] as String? ?? deviceId;
        final isOnline = telemetryDataObj['isOnline'] as bool? ?? false;

        final deviceData = <String, dynamic>{
          'id': deviceId,
          'name': deviceName,
          'deviceId': deviceId,
          'projectId': AppConfig.projectId,
          'isActive': isOnline,
          'telemetryData': telemetryData,
          'controlData': controlData,
          'deviceConfig': configData,
        };

        return Device.fromJson(deviceData);
      } else {
        throw ApiException(
          message: 'Server returned status: config=${configResponse.statusCode}, control=${controlResponse.statusCode}, telemetry=${telemetryResponse.statusCode}',
        );
      }
    } catch (e) {
      AppConfig.errorLog('Failed to fetch from server simplified endpoints', error: e);
      rethrow;
    }
  }

  /// Update control data with offline support
  /// Uses smart reachability: only tries local if device was previously reachable
  /// Respects forced connection modes (FORCE_LOCAL, FORCE_API, AUTO)
  Future<bool> updateControl(
    String deviceId,
    String key,
    dynamic value,
    String type, {
    String? localIp,
  }) async {
    // Get current timestamp for app commands
    // Use current time (NOT 0!) so local updates win during merge
    final timestamp = await _timestampService.getCurrentTimestamp(deviceId, localIp: localIp);
    final isOffline = await _offlineModeService.isOfflineModeEnabled();

    // Check if should try local (respects forced mode and reachability)
    final shouldTryLocal = _mdnsService.shouldTryLocal(deviceId);

    // Only try local connection if mode allows it
    if (localIp != null && localIp.isNotEmpty && shouldTryLocal) {
      try {
        await _updateControlLocal(deviceId, key, value, type, timestamp, localIp);
        _mdnsService.recordLocalSuccess(deviceId);
        return true;
      } catch (e) {
        _mdnsService.recordLocalFailure(deviceId);
        if (isOffline) {
          await _queueControlUpdate(deviceId, key, value, type, timestamp);
          return true;
        }
      }
    }

    // Try server (only if not in offline mode)
    if (!isOffline) {
      try {
        await _apiClient.post(
          '${AppConfig.deviceControlEndpoint}?deviceId=$deviceId',
          data: {key: {'value': value}},
        );
        await _removeFromQueue(deviceId, key);
        return true;
      } catch (e) {
        await _queueControlUpdate(deviceId, key, value, type, timestamp);
        return true;
      }
    } else {
      await _queueControlUpdate(deviceId, key, value, type, timestamp);
      return true;
    }
  }

  /// Update control on local device
  Future<void> _updateControlLocal(
    String deviceId,
    String key,
    dynamic value,
    String type,
    int timestamp,
    String localIp,
  ) async {
    if (_localDio == null) throw Exception('Service not initialized');

    // Resolve address (mDNS if needed)
    final resolvedIp = await _resolveAddress(localIp);

    // Use device's local endpoint: POST /{deviceId}/control
    final url = 'http://$resolvedIp/$deviceId/control';
    final data = {
      key: {
        'type': type,
        'value': value,
        'lastModified': timestamp,
      }
    };

    AppConfig.offlineLog('[WEBSERVER] >> POST /$deviceId/control');
    AppConfig.offlineLog('[WEBSERVER] >> Body: $data');

    final response = await _localDio!.post(url, data: data);

    AppConfig.offlineLog('[WEBSERVER] << ${response.statusCode}: ${response.data}');

    if (response.statusCode != 200) {
      throw ApiException(message: 'Local control update failed with status ${response.statusCode}');
    }
  }

  /// Check device status via local endpoint
  Future<Map<String, dynamic>> checkDeviceStatus(String localIp, String deviceId) async {
    if (_localDio == null) throw Exception('Service not initialized');

    // Resolve address (mDNS if needed)
    final resolvedIp = await _resolveAddress(localIp);

    final url = 'http://$resolvedIp/$deviceId/status';

    try {
      final response = await _localDio!.get(url);
      if (response.statusCode == 200 && response.data is Map) {
        return Map<String, dynamic>.from(response.data as Map);
      }
      throw ApiException(message: 'Invalid status response from device');
    } catch (e) {
      rethrow;
    }
  }

  /// Update device configuration with offline support
  /// Uses smart reachability: only tries local if device was previously reachable
  /// Respects forced connection modes (FORCE_LOCAL, FORCE_API, AUTO)
  Future<bool> updateDeviceConfig(
    String deviceId,
    Map<String, DeviceConfigParameter> deviceConfig, {
    String? localIp,
  }) async {
    final isOffline = await _offlineModeService.isOfflineModeEnabled();

    // Check if should try local (respects forced mode and reachability)
    final shouldTryLocal = _mdnsService.shouldTryLocal(deviceId);

    // Only try local connection if mode allows it
    if (localIp != null && localIp.isNotEmpty && shouldTryLocal) {
      try {
        await _updateConfigLocal(deviceId, deviceConfig, localIp);
        _mdnsService.recordLocalSuccess(deviceId);
        await _cacheDeviceConfig(deviceId, deviceConfig);
        return true;
      } catch (e) {
        _mdnsService.recordLocalFailure(deviceId);
        if (isOffline) {
          throw ApiException(message: 'Device not reachable for config update');
        }
      }
    }

    // Try server (only if not in offline mode)
    if (!isOffline) {
      try {
        // Use DeviceService for server update
        throw ApiException(message: 'Use DeviceService.updateDeviceConfig for server updates');
      } catch (e) {
        throw ApiException(message: 'Failed to update device config');
      }
    } else {
      // Offline mode with no local IP
      throw ApiException(message: 'Cannot update config in offline mode without local IP');
    }
  }

  /// Update config on local device
  Future<void> _updateConfigLocal(
    String deviceId,
    Map<String, DeviceConfigParameter> deviceConfig,
    String localIp,
  ) async {
    if (_localDio == null) throw Exception('Service not initialized');

    // Resolve address (mDNS if needed)
    final resolvedIp = await _resolveAddress(localIp);

    // Use device's local endpoint: POST /{deviceId}/config
    final url = 'http://$resolvedIp/$deviceId/config';

    // Get current timestamp for app commands
    // Use current time (NOT 0!) so local updates win during merge
    final timestamp = await _timestampService.getCurrentTimestamp(deviceId, localIp: localIp);

    // Convert config to JSON format expected by device
    final configData = deviceConfig.map(
      (key, value) => MapEntry(key, {
        'value': value.value,
        'lastModified': timestamp,  // Use current time so local updates win
      }),
    );

    final response = await _localDio!.post(url, data: configData);

    if (response.statusCode != 200) {
      throw ApiException(message: 'Local config update failed with status ${response.statusCode}');
    }
  }

  /// Cache device data locally
  Future<void> _cacheDeviceData(String deviceId, Device device) async {
    final prefs = await SharedPreferences.getInstance();
    final cacheKey = 'device_cache_$deviceId';
    final jsonString = jsonEncode(device.toJson());
    await prefs.setString(cacheKey, jsonString);
    await prefs.setInt('${cacheKey}_timestamp', DateTime.now().millisecondsSinceEpoch);
  }

  /// Get cached device data
  Future<Device?> _getCachedDeviceData(String deviceId) async {
    final prefs = await SharedPreferences.getInstance();
    final cacheKey = 'device_cache_$deviceId';
    final jsonString = prefs.getString(cacheKey);

    if (jsonString != null) {
      try {
        final json = jsonDecode(jsonString);
        return Device.fromJson(json);
      } catch (e) {
        AppConfig.errorLog('Error parsing cached device data', error: e);
        return null;
      }
    }

    return null;
  }

  /// Cache device config separately (for use with live data updates)
  Future<void> _cacheDeviceConfig(String deviceId, Map<String, DeviceConfigParameter> config) async {
    // Store in memory cache
    _configCache[deviceId] = config;

    // Store in SharedPreferences
    final prefs = await SharedPreferences.getInstance();
    final cacheKey = 'device_config_$deviceId';
    final configJson = config.map((key, value) => MapEntry(key, value.toJson()));
    final jsonString = jsonEncode(configJson);
    await prefs.setString(cacheKey, jsonString);
  }

  /// Get cached device config
  Future<Map<String, DeviceConfigParameter>?> _getCachedDeviceConfig(String deviceId) async {
    // Check in-memory cache first
    if (_configCache.containsKey(deviceId)) {
      return _configCache[deviceId];
    }

    // Not in memory, read from SharedPreferences
    final prefs = await SharedPreferences.getInstance();
    final cacheKey = 'device_config_$deviceId';
    final jsonString = prefs.getString(cacheKey);

    if (jsonString != null) {
      try {
        final json = jsonDecode(jsonString) as Map<String, dynamic>;
        final Map<String, DeviceConfigParameter> config = {};
        json.forEach((key, value) {
          if (value is Map<String, dynamic>) {
            config[key] = DeviceConfigParameter.fromJson(key, value);
          }
        });
        // Store in memory cache for next time
        _configCache[deviceId] = config;
        return config;
      } catch (e) {
        AppConfig.errorLog('Error parsing cached device config', error: e);
        return null;
      }
    }

    return null;
  }

  /// Queue control update for later sync
  Future<void> _queueControlUpdate(
    String deviceId,
    String key,
    dynamic value,
    String type,
    int timestamp,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final queueKey = 'sync_queue';

    // Get existing queue
    final queueJson = prefs.getString(queueKey);
    List<Map<String, dynamic>> queue = [];

    if (queueJson != null) {
      queue = List<Map<String, dynamic>>.from(jsonDecode(queueJson));
    }

    // Add new item or update existing
    final existingIndex = queue.indexWhere(
      (item) => item['deviceId'] == deviceId && item['key'] == key,
    );

    final updateData = {
      'deviceId': deviceId,
      'key': key,
      'value': value,
      'type': type,
      'timestamp': timestamp,
    };

    if (existingIndex >= 0) {
      // Update existing entry if timestamp is newer
      if (timestamp > (queue[existingIndex]['timestamp'] as int)) {
        queue[existingIndex] = updateData;
      }
    } else {
      queue.add(updateData);
    }

    // Save queue
    await prefs.setString(queueKey, jsonEncode(queue));
  }

  /// Remove item from sync queue
  Future<void> _removeFromQueue(String deviceId, String key) async {
    final prefs = await SharedPreferences.getInstance();
    final queueKey = 'sync_queue';

    final queueJson = prefs.getString(queueKey);
    if (queueJson != null) {
      List<Map<String, dynamic>> queue = List<Map<String, dynamic>>.from(jsonDecode(queueJson));
      queue.removeWhere((item) => item['deviceId'] == deviceId && item['key'] == key);
      await prefs.setString(queueKey, jsonEncode(queue));
    }
  }

  /// Sync pending changes to server
  Future<SyncResult> syncPendingChanges() async {
    final prefs = await SharedPreferences.getInstance();
    final queueKey = 'sync_queue';
    final queueJson = prefs.getString(queueKey);

    if (queueJson == null) {
      return SyncResult(synced: 0, failed: 0);
    }

    List<Map<String, dynamic>> queue = List<Map<String, dynamic>>.from(jsonDecode(queueJson));

    int synced = 0;
    int failed = 0;
    List<Map<String, dynamic>> failedItems = [];

    for (final item in queue) {
      try {
        // Fetch current server data to compare timestamps
        final serverDevice = await _apiClient.get('/api/devices/${item['deviceId']}');
        final serverControlData = serverDevice.data['controlData'] ?? {};
        final serverControl = serverControlData[item['key']];

        int? serverTimestamp = serverControl?['lastModified'];
        int localTimestamp = item['timestamp'] as int;

        // Only sync if local change is newer (last-write-wins)
        if (serverTimestamp == null || localTimestamp > serverTimestamp) {
          await _apiClient.patch('/api/devices/${item['deviceId']}', data: {
            'controlData': {
              item['key']: {
                'type': item['type'],
                'value': item['value'],
                'lastModified': localTimestamp,
              }
            }
          });

          synced++;
        } else {
          synced++;
        }
      } catch (e) {
        failed++;
        failedItems.add(item);
      }
    }

    // Update queue with only failed items
    await prefs.setString(queueKey, jsonEncode(failedItems));

    return SyncResult(synced: synced, failed: failed);
  }

  /// Get sync queue status
  Future<int> getPendingChangesCount() async {
    final prefs = await SharedPreferences.getInstance();
    final queueJson = prefs.getString('sync_queue');

    if (queueJson == null) return 0;

    List<Map<String, dynamic>> queue = List<Map<String, dynamic>>.from(jsonDecode(queueJson));
    return queue.length;
  }

  /// Clear all cached data and pending changes
  Future<void> clearAllCache() async {
    // Clear in-memory cache
    _configCache.clear();

    // Clear SharedPreferences cache
    final prefs = await SharedPreferences.getInstance();
    final keys = prefs.getKeys();

    for (final key in keys) {
      if (key.startsWith('device_cache_') ||
          key.startsWith('device_config_') ||
          key == 'sync_queue') {
        await prefs.remove(key);
      }
    }
  }

  /// Clear cache for a specific device
  Future<void> clearDeviceCache(String deviceId) async {
    // Clear in-memory cache
    _configCache.remove(deviceId);

    // Clear SharedPreferences cache
    final prefs = await SharedPreferences.getInstance();
    final deviceCacheKey = 'device_cache_$deviceId';
    final configCacheKey = 'device_config_$deviceId';

    await prefs.remove(deviceCacheKey);
    await prefs.remove(configCacheKey);
    await prefs.remove('${deviceCacheKey}_timestamp');
  }

  // =========================================================================
  // TIMESTAMP SYNC METHODS
  // =========================================================================

  /// Check device timestamp and sync if needed
  /// Returns true if sync was performed, false if timestamp was already accurate
  Future<bool> checkAndSyncDeviceTime(String deviceId, String localIp) async {
    if (_localDio == null) throw Exception('Service not initialized');

    // Resolve address (mDNS if needed)
    final resolvedIp = await _resolveAddress(localIp);

    try {
      // Get device timestamp info
      final url = 'http://$resolvedIp/$deviceId/timestamp';
      final response = await _localDio!.get(url);

      if (response.statusCode != 200) return false;

      final data = response.data as Map<String, dynamic>;
      final deviceTimestamp = data['timestamp'] as int? ?? 0;
      final isSynced = data['synced'] as bool? ?? false;

      // Get phone's current timestamp (milliseconds)
      final phoneTimestamp = DateTime.now().millisecondsSinceEpoch;

      // Check if sync is needed
      bool needsSync = false;
      String reason = '';

      if (deviceTimestamp == 0) {
        needsSync = true;
        reason = 'device timestamp is zero';
      } else if (!isSynced) {
        needsSync = true;
        reason = 'device time not synced with server';
      } else {
        // Check drift (difference between phone and device time)
        final driftMs = (phoneTimestamp - deviceTimestamp).abs();
        final driftSeconds = driftMs / 1000;

        if (driftSeconds > 2.0) {
          needsSync = true;
          reason = 'time drift ${driftSeconds.toStringAsFixed(1)}s (> 2s threshold)';
        }
      }

      if (needsSync) {
        await _syncDeviceTimestamp(deviceId, localIp, phoneTimestamp);
        return true;
      }
      return false;
    } catch (e) {
      return false;
    }
  }

  /// Sync device timestamp from phone
  Future<void> _syncDeviceTimestamp(String deviceId, String localIp, int timestampMs) async {
    if (_localDio == null) throw Exception('Service not initialized');

    // Resolve address (mDNS if needed)
    final resolvedIp = await _resolveAddress(localIp);

    try {
      final url = 'http://$resolvedIp/$deviceId/timestamp';
      final response = await _localDio!.post(
        url,
        data: jsonEncode({'timestamp': timestampMs}),
        options: Options(
          headers: {'Content-Type': 'application/json'},
        ),
      );

      if (response.statusCode == 200) {
        final data = response.data as Map<String, dynamic>;
        final success = data['success'] as bool? ?? false;
        if (!success) {
          throw ApiException(message: 'Failed to sync device time');
        }
      } else {
        throw ApiException(message: 'Failed to sync device time: ${response.statusCode}');
      }
    } catch (e) {
      rethrow;
    }
  }
}

/// Result of sync operation
class SyncResult {
  final int synced;
  final int failed;

  SyncResult({required this.synced, required this.failed});

  bool get hasFailures => failed > 0;
  bool get allSynced => failed == 0 && synced > 0;
}
