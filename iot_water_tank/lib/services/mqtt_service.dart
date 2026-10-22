import 'dart:async';
import 'dart:convert';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';
import '../config/app_config.dart';
import '../models/telemetry_data.dart';
import '../models/control_data.dart';
import '../models/device_config_parameter.dart';

/// MQTT Service for real-time device communication
///
/// Topics:
/// - devices/{deviceId}/telemetry - Telemetry updates (water level, pump status)
/// - devices/{deviceId}/control   - Control updates (pump switch)
/// - devices/{deviceId}/config    - Config updates (thresholds)
/// - devices/{deviceId}/status    - Online/offline status
class MqttService {
  MqttServerClient? _client;
  bool _isConnected = false;
  String? _currentDeviceId;

  // Stream controllers for broadcasting updates
  final _telemetryController = StreamController<Map<String, TelemetryData>>.broadcast();
  final _controlController = StreamController<Map<String, ControlData>>.broadcast();
  final _configController = StreamController<Map<String, DeviceConfigParameter>>.broadcast();
  final _statusController = StreamController<bool>.broadcast();
  final _connectionController = StreamController<bool>.broadcast();

  // Last received data for deduplication (only update UI when data changes)
  String? _lastTelemetryJson;
  String? _lastControlJson;
  String? _lastConfigJson;

  // Public streams
  Stream<Map<String, TelemetryData>> get telemetryStream => _telemetryController.stream;
  Stream<Map<String, ControlData>> get controlStream => _controlController.stream;
  Stream<Map<String, DeviceConfigParameter>> get configStream => _configController.stream;
  Stream<bool> get statusStream => _statusController.stream;
  Stream<bool> get connectionStream => _connectionController.stream;

  bool get isConnected => _isConnected;
  String? get currentDeviceId => _currentDeviceId;

  /// Connect to MQTT broker
  Future<bool> connect() async {
    if (_isConnected && _client != null) {
      AppConfig.mqttLog('Already connected');
      return true;
    }

    final clientId = 'flutter-app-${DateTime.now().millisecondsSinceEpoch}';
    _client = MqttServerClient(AppConfig.mqttBrokerUrl, clientId);

    _client!.port = AppConfig.mqttBrokerPort;
    _client!.keepAlivePeriod = AppConfig.mqttKeepAlive;
    _client!.autoReconnect = AppConfig.mqttAutoReconnect;
    _client!.logging(on: false); // Disable verbose MQTT logging

    // Set callbacks
    _client!.onConnected = _onConnected;
    _client!.onDisconnected = _onDisconnected;
    _client!.onAutoReconnect = _onAutoReconnect;
    _client!.onAutoReconnected = _onAutoReconnected;

    try {
      AppConfig.mqttLog('Connecting to ${AppConfig.mqttBrokerUrl}:${AppConfig.mqttBrokerPort}...');

      final connMessage = MqttConnectMessage()
          .withClientIdentifier(clientId)
          .startClean()
          .withWillQos(MqttQos.atLeastOnce);

      _client!.connectionMessage = connMessage;

      await _client!.connect();

      if (_client!.connectionStatus?.state == MqttConnectionState.connected) {
        _isConnected = true;
        _connectionController.add(true);
        AppConfig.mqttLog('Connected successfully');

        // Set up message listener
        _client!.updates?.listen(_onMessage);

        return true;
      } else {
        AppConfig.mqttLog('Connection failed: ${_client!.connectionStatus}');
        return false;
      }
    } catch (e) {
      AppConfig.errorLog('MQTT connection error', error: e);
      _isConnected = false;
      _connectionController.add(false);
      return false;
    }
  }

  /// Subscribe to device topics
  Future<void> subscribeToDevice(String deviceId) async {
    if (!_isConnected || _client == null) {
      AppConfig.mqttLog('Cannot subscribe - not connected');
      return;
    }

    // Unsubscribe from previous device if different
    if (_currentDeviceId != null && _currentDeviceId != deviceId) {
      await unsubscribeFromDevice(_currentDeviceId!);
    }

    _currentDeviceId = deviceId;
    final qos = MqttQos.values[AppConfig.mqttQos];

    // Subscribe to all device topics
    final topics = [
      'devices/$deviceId/telemetry',
      'devices/$deviceId/control',
      'devices/$deviceId/config',
      'devices/$deviceId/status',
    ];

    for (final topic in topics) {
      _client!.subscribe(topic, qos);
      AppConfig.mqttLog('Subscribed to: $topic');
    }
  }

  /// Unsubscribe from device topics
  Future<void> unsubscribeFromDevice(String deviceId) async {
    if (_client == null) return;

    final topics = [
      'devices/$deviceId/telemetry',
      'devices/$deviceId/control',
      'devices/$deviceId/config',
      'devices/$deviceId/status',
    ];

    for (final topic in topics) {
      _client!.unsubscribe(topic);
      AppConfig.mqttLog('Unsubscribed from: $topic');
    }
  }

  /// Handle incoming MQTT messages (with deduplication)
  void _onMessage(List<MqttReceivedMessage<MqttMessage>> messages) {
    for (final message in messages) {
      final topic = message.topic;
      final payload = message.payload as MqttPublishMessage;
      final payloadString = MqttPublishPayload.bytesToStringAsString(payload.payload.message);

      try {
        final data = jsonDecode(payloadString) as Map<String, dynamic>;

        // Deduplicate - only process if data changed
        if (topic.endsWith('/telemetry')) {
          if (payloadString == _lastTelemetryJson) return; // Skip duplicate
          _lastTelemetryJson = payloadString;
          AppConfig.mqttLog('<< Telemetry: $payloadString');
          _handleTelemetry(data);
        } else if (topic.endsWith('/control')) {
          if (payloadString == _lastControlJson) return; // Skip duplicate
          _lastControlJson = payloadString;
          AppConfig.mqttLog('<< Control: $payloadString');
          _handleControl(data);
        } else if (topic.endsWith('/config')) {
          if (payloadString == _lastConfigJson) return; // Skip duplicate
          _lastConfigJson = payloadString;
          AppConfig.mqttLog('<< Config: $payloadString');
          _handleConfig(data);
        } else if (topic.endsWith('/status')) {
          AppConfig.mqttLog('<< Status: $payloadString');
          _handleStatus(data);
        }
      } catch (e) {
        AppConfig.errorLog('Error parsing MQTT message', error: e);
      }
    }
  }

  /// Handle telemetry updates
  void _handleTelemetry(Map<String, dynamic> data) {
    final telemetryMap = <String, TelemetryData>{};

    data.forEach((key, value) {
      if (value is Map<String, dynamic>) {
        telemetryMap[key] = TelemetryData.fromJson(key, value);
      }
    });

    if (telemetryMap.isNotEmpty) {
      _telemetryController.add(telemetryMap);
    }
  }

  /// Handle control updates
  void _handleControl(Map<String, dynamic> data) {
    final controlMap = <String, ControlData>{};

    data.forEach((key, value) {
      if (value is Map<String, dynamic>) {
        controlMap[key] = ControlData.fromJson(key, value);
      }
    });

    if (controlMap.isNotEmpty) {
      _controlController.add(controlMap);
    }
  }

  /// Handle config updates
  void _handleConfig(Map<String, dynamic> data) {
    final configMap = <String, DeviceConfigParameter>{};

    data.forEach((key, value) {
      if (value is Map<String, dynamic>) {
        configMap[key] = DeviceConfigParameter.fromJson(key, value);
      }
    });

    if (configMap.isNotEmpty) {
      _configController.add(configMap);
    }
  }

  /// Handle status updates
  void _handleStatus(Map<String, dynamic> data) {
    final status = data['status'] as String?;
    final isOnline = status == 'online';
    _statusController.add(isOnline);
  }

  /// Publish control update (e.g., toggle pump)
  void publishControl(String deviceId, String key, dynamic value) {
    if (!_isConnected || _client == null) {
      AppConfig.mqttLog('Cannot publish - not connected');
      return;
    }

    final topic = 'devices/$deviceId/control';
    final payload = jsonEncode({
      key: {
        'value': value,
        'lastModified': DateTime.now().millisecondsSinceEpoch,
      }
    });

    _publish(topic, payload);
    AppConfig.mqttLog('>> $topic: $payload');
  }

  /// Publish config update
  void publishConfig(String deviceId, Map<String, dynamic> config) {
    if (!_isConnected || _client == null) {
      AppConfig.mqttLog('Cannot publish - not connected');
      return;
    }

    final topic = 'devices/$deviceId/config';
    final timestamp = DateTime.now().millisecondsSinceEpoch;

    // Add lastModified to each config value
    final configWithTimestamp = config.map((key, value) => MapEntry(key, {
      'value': value,
      'lastModified': timestamp,
    }));

    final payload = jsonEncode(configWithTimestamp);
    _publish(topic, payload);
    AppConfig.mqttLog('>> $topic: $payload');
  }

  /// Internal publish method
  void _publish(String topic, String payload) {
    final builder = MqttClientPayloadBuilder();
    builder.addString(payload);

    _client!.publishMessage(
      topic,
      MqttQos.values[AppConfig.mqttQos],
      builder.payload!,
    );
  }

  // Connection callbacks
  void _onConnected() {
    AppConfig.mqttLog('Connected');
    _isConnected = true;
    _connectionController.add(true);

    // Re-subscribe to current device if any
    if (_currentDeviceId != null) {
      subscribeToDevice(_currentDeviceId!);
    }
  }

  void _onDisconnected() {
    AppConfig.mqttLog('Disconnected');
    _isConnected = false;
    _connectionController.add(false);
  }

  void _onAutoReconnect() {
    AppConfig.mqttLog('Auto-reconnecting...');
  }

  void _onAutoReconnected() {
    AppConfig.mqttLog('Auto-reconnected');
    _isConnected = true;
    _connectionController.add(true);
  }

  /// Disconnect from MQTT broker
  void disconnect() {
    if (_currentDeviceId != null) {
      unsubscribeFromDevice(_currentDeviceId!);
    }
    _client?.disconnect();
    _isConnected = false;
    _connectionController.add(false);
    AppConfig.mqttLog('Disconnected');
  }

  /// Dispose resources
  void dispose() {
    disconnect();
    _telemetryController.close();
    _controlController.close();
    _configController.close();
    _statusController.close();
    _connectionController.close();
  }
}
