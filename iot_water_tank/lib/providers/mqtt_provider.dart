import 'dart:async';
import 'package:flutter/foundation.dart';
import '../services/mqtt_service.dart';
import '../models/device.dart';
import '../models/telemetry_data.dart';
import '../models/control_data.dart';
import '../models/device_config_parameter.dart';
import '../config/app_config.dart';

/// Provider for MQTT state management
///
/// Manages MQTT connection and real-time device updates.
/// Integrates with DeviceProvider to update device state.
class MqttProvider with ChangeNotifier {
  final MqttService _mqttService = MqttService();

  bool _isConnected = false;
  bool _isConnecting = false;
  String? _currentDeviceId;
  String? _error;

  // Subscriptions
  StreamSubscription? _telemetrySub;
  StreamSubscription? _controlSub;
  StreamSubscription? _configSub;
  StreamSubscription? _statusSub;
  StreamSubscription? _connectionSub;

  // Callbacks for device updates
  void Function(Map<String, TelemetryData>)? onTelemetryUpdate;
  void Function(Map<String, ControlData>)? onControlUpdate;
  void Function(Map<String, DeviceConfigParameter>)? onConfigUpdate;
  void Function(bool)? onStatusUpdate;

  bool get isConnected => _isConnected;
  bool get isConnecting => _isConnecting;
  String? get currentDeviceId => _currentDeviceId;
  String? get error => _error;

  /// Initialize and connect to MQTT broker
  Future<bool> connect() async {
    if (_isConnected || _isConnecting) return _isConnected;

    _isConnecting = true;
    _error = null;
    notifyListeners();

    try {
      // Set up connection listener
      _connectionSub = _mqttService.connectionStream.listen((connected) {
        _isConnected = connected;
        notifyListeners();
      });

      final success = await _mqttService.connect();

      if (success) {
        _isConnected = true;
        _setupListeners();
        AppConfig.mqttLog('Provider: Connected');
      } else {
        _error = 'Failed to connect to MQTT broker';
      }

      _isConnecting = false;
      notifyListeners();
      return success;
    } catch (e) {
      _error = e.toString();
      _isConnecting = false;
      notifyListeners();
      return false;
    }
  }

  /// Subscribe to a device for real-time updates
  Future<void> subscribeToDevice(String deviceId) async {
    if (!_isConnected) {
      await connect();
    }

    _currentDeviceId = deviceId;
    await _mqttService.subscribeToDevice(deviceId);
    notifyListeners();
  }

  /// Unsubscribe from current device
  Future<void> unsubscribeFromDevice() async {
    if (_currentDeviceId != null) {
      await _mqttService.unsubscribeFromDevice(_currentDeviceId!);
      _currentDeviceId = null;
      notifyListeners();
    }
  }

  /// Set up stream listeners for device updates
  void _setupListeners() {
    // Telemetry updates
    _telemetrySub = _mqttService.telemetryStream.listen((telemetry) {
      AppConfig.mqttLog('Telemetry update received');
      onTelemetryUpdate?.call(telemetry);
    });

    // Control updates
    _controlSub = _mqttService.controlStream.listen((control) {
      AppConfig.mqttLog('Control update received');
      onControlUpdate?.call(control);
    });

    // Config updates
    _configSub = _mqttService.configStream.listen((config) {
      AppConfig.mqttLog('Config update received');
      onConfigUpdate?.call(config);
    });

    // Status updates
    _statusSub = _mqttService.statusStream.listen((isOnline) {
      AppConfig.mqttLog('Status update: ${isOnline ? "online" : "offline"}');
      onStatusUpdate?.call(isOnline);
    });
  }

  /// Publish control update (e.g., toggle pump)
  void updateControl(String key, dynamic value) {
    if (_currentDeviceId == null) {
      AppConfig.mqttLog('Cannot update control - no device selected');
      return;
    }

    _mqttService.publishControl(_currentDeviceId!, key, value);
  }

  /// Publish config update
  void updateConfig(Map<String, dynamic> config) {
    if (_currentDeviceId == null) {
      AppConfig.mqttLog('Cannot update config - no device selected');
      return;
    }

    _mqttService.publishConfig(_currentDeviceId!, config);
  }

  /// Disconnect from MQTT broker
  void disconnect() {
    _mqttService.disconnect();
    _isConnected = false;
    _currentDeviceId = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _telemetrySub?.cancel();
    _controlSub?.cancel();
    _configSub?.cancel();
    _statusSub?.cancel();
    _connectionSub?.cancel();
    _mqttService.dispose();
    super.dispose();
  }
}
