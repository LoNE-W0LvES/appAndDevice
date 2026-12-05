import 'dart:async';
import '../config/build_config.dart';
import 'package:flutter/foundation.dart';
import '../models/device.dart';
import '../services/device_service.dart';
import '../services/local_access_service.dart';
import '../services/mdns_discovery_service.dart';
import '../services/offline_mode_service.dart';
import '../utils/api_exception.dart';
import '../config/app_config.dart';

/// Provider for device state management
class DeviceProvider with ChangeNotifier {
  final DeviceService _deviceService = DeviceService();
  final OfflineModeService _offlineModeService = OfflineModeService();

  List<Device> _devices = [];
  Device? _selectedDevice;
  bool _isLoading = false;
  String? _error;
  String? _selectedProjectId;
  Timer? _autoRefreshTimer;

  List<Device> get devices => _selectedProjectId == null
      ? _devices
      : _devices.where((d) => d.projectId == _selectedProjectId).toList();

  /// All devices, ignoring the project filter
  List<Device> get allDevices => _devices;

  Device? get selectedDevice => _selectedDevice;
  bool get isLoading => _isLoading;
  String? get error => _error;
  String? get selectedProjectId => _selectedProjectId;

  /// Projects in the device list: projectId -> name
  Map<String, String> get projects => _deviceService.getProjects(_devices);

  /// Initialize the device provider
  Future<void> initialize() async {
    try {
      await _deviceService.initialize();
      await _offlineModeService.initialize();
      _startAutoRefresh();
    } catch (e) {
      _setError('Failed to initialize device service');
    }
  }

  /// Refresh the device list now and then (online status in the list).
  /// The device screen polls its own device faster.
  void _startAutoRefresh() {
    _autoRefreshTimer?.cancel();
    _autoRefreshTimer = Timer.periodic(
      Duration(seconds: AppConfig.listPollSeconds),
      (_) async {
        if (!_isLoading && _devices.isNotEmpty && _selectedDevice == null) {
          await refreshDevices(silent: true);
        }
      },
    );
  }

  void stopAutoRefresh() {
    _autoRefreshTimer?.cancel();
    _autoRefreshTimer = null;
  }

  @override
  void dispose() {
    stopAutoRefresh();
    super.dispose();
  }

  /// Fetch all devices
  Future<void> fetchDevices({bool assignedOnly = true, bool silent = false}) async {
    if (!silent) {
      _setLoading(true);
      _setError(null);
    }

    try {
      if (await _offlineModeService.isOfflineModeEnabled()) {
        final offlineDevices = await _offlineModeService.getOfflineDevices();
        _devices = offlineDevices
            .map((d) => Device(
                  id: d.deviceId,
                  deviceId: d.deviceId,
                  name: d.deviceName,
                  projectName: 'Offline Mode',
                  localIp: d.localIp,
                ))
            .toList();
      } else {
        // An app built for one project lists only that project's devices
        _devices = await _deviceService.getDevices(
          assignedOnly: assignedOnly,
          projectId: BuildConfig.current.projectId,
        );
      }
      _registerForLocalAccess(_devices);
      if (!silent) _setLoading(false);
      if (silent) notifyListeners();
    } on ApiException catch (e) {
      if (!silent) {
        _setError(e.message);
        _setLoading(false);
      }
    } catch (e) {
      if (!silent) {
        _setError('Failed to fetch devices');
        _setLoading(false);
      }
    }
  }

  /// Let local discovery and token lookup know about these devices
  void _registerForLocalAccess(List<Device> devices) {
    final local = LocalAccessService();
    final mdns = MdnsDiscoveryService();
    for (final d in devices) {
      local.registerDevice(d.deviceId, d.id);
      if (mdns.ipForDevice(d.deviceId) == null) mdns.setDeviceIp(d.deviceId, d.localIp);
    }
    mdns.startBackgroundChecks(devices.map((d) => d.deviceId).toList());
  }

  /// Refresh devices (for pull-to-refresh and auto-refresh)
  Future<void> refreshDevices({bool silent = false}) async {
    await fetchDevices(silent: silent);
  }

  /// Load one device from the server. [id] is the server id (Device.id).
  Future<void> selectDevice(String id) async {
    _setLoading(true);
    _setError(null);
    try {
      _selectedDevice = await _deviceService.getDevice(id);
      _replaceInList(_selectedDevice!);
    } on ApiException catch (e) {
      _setError(e.message);
    } catch (e) {
      _setError('Failed to fetch device details');
    }
    _setLoading(false);
  }

  /// Set selected device directly (without API call)
  void setSelectedDevice(Device device) {
    _selectedDevice = device;
    _replaceInList(device);
    _error = null;
    notifyListeners();
  }

  void _replaceInList(Device device) {
    final index = _devices.indexWhere((d) => d.id == device.id);
    if (index != -1) _devices[index] = device;
  }

  /// Filter devices by project
  void setProjectFilter(String? projectId) {
    _selectedProjectId = projectId;
    notifyListeners();
  }

  void clearProjectFilter() => setProjectFilter(null);

  void clearError() => _setError(null);

  void clearSelectedDevice() {
    _selectedDevice = null;
    notifyListeners();
  }

  /// Forget everything (sign out)
  void clear() {
    _devices = [];
    _selectedDevice = null;
    _selectedProjectId = null;
    _error = null;
    notifyListeners();
  }

  void _setLoading(bool loading) {
    _isLoading = loading;
    notifyListeners();
  }

  void _setError(String? error) {
    _error = error;
    notifyListeners();
  }
}
