import 'package:equatable/equatable.dart';
import 'control_data.dart';
import 'telemetry_data.dart';
import 'device_config_parameter.dart';
import '../config/app_config.dart';

/// Represents an IoT device
class Device extends Equatable {
  final String id;
  final String name;
  final String deviceId;
  final String? description;
  final String? projectId;
  final String? projectName;
  final String? projectCode; // e.g. "wt001"
  final Map<String, DeviceConfigParameter> deviceConfig;
  final Map<String, ControlData> controlData;
  final Map<String, TelemetryData> telemetryData;
  final bool isActive;
  final DateTime? lastSeen;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final String? localIp; // Local IP address (from server, mDNS or user)
  final bool online; // Server: lastSeen within 2 minutes; local: reachable
  final String? firmwareVersion;

  /// Your role on a signed-in account: "owner", "member" (shared with you)
  /// or null (offline mode, or an admin viewing someone else's device)
  final String? role;

  /// People with access besides the owner
  final int memberCount;

  bool get isShared => role == 'member';

  /// Project switches from the website (features.schedules / runHistory).
  /// null = not sent (older server): show the screens.
  final bool? schedulesFeature;
  final bool? runHistoryFeature;

  const Device({
    required this.id,
    required this.name,
    required this.deviceId,
    this.description,
    this.projectId,
    this.projectName,
    this.projectCode,
    this.deviceConfig = const {},
    this.controlData = const {},
    this.telemetryData = const {},
    this.isActive = false,
    this.lastSeen,
    this.createdAt,
    this.updatedAt,
    this.localIp,
    this.online = false,
    this.firmwareVersion,
    this.role,
    this.memberCount = 0,
    this.schedulesFeature,
    this.runHistoryFeature,
  });

  /// Create from JSON
  factory Device.fromJson(Map<String, dynamic> json) {
    // Parse projectId - handle both string and object format
    String? projectId;
    String? projectName = json['projectName'] as String?;
    String? projectCode = json['projectCode'] as String?;
    final projectIdValue = json['projectId'];
    if (projectIdValue is String) {
      projectId = projectIdValue;
    } else if (projectIdValue is Map) {
      projectId = (projectIdValue['id'] ?? projectIdValue['_id'] ?? projectIdValue['projectId'])?.toString();
      projectName ??= projectIdValue['name'] as String?;
      projectCode ??= (projectIdValue['code'] ?? projectIdValue['projectId']) as String?;
    }

    // Parse device config
    final Map<String, DeviceConfigParameter> config = {};
    final deviceConfigJson = json['deviceConfig'] as Map<String, dynamic>?;
    if (deviceConfigJson != null) {
      deviceConfigJson.forEach((key, value) {
        if (value is Map<String, dynamic>) {
          config[key] = DeviceConfigParameter.fromJson(key, value);
        } else if (value != null) {
          // Handle raw values (just numbers, strings, or booleans)
          // Create a DeviceConfigParameter with inferred type and key as label
          final type = value is num ? 'number' : (value is bool ? 'boolean' : 'string');
          // Generate human-readable label from key (e.g., "upperThreshold" -> "Upper Threshold")
          final label = _keyToLabel(key);
          config[key] = DeviceConfigParameter(
            key: key,
            label: label,
            type: type,
            value: value,
            defaultValue: value,
          );
        }
      });
    }

    // Parse control data
    final Map<String, ControlData> controls = {};
    final controlDataJson = json['controlData'] as Map<String, dynamic>?;
    if (controlDataJson != null) {
      controlDataJson.forEach((key, value) {
        if (value is Map<String, dynamic>) {
          controls[key] = ControlData.fromJson(key, value);
        } else if (value != null) {
          // Handle raw values (just booleans, numbers, or strings)
          final type = value is bool ? 'boolean' : (value is num ? 'number' : 'string');
          controls[key] = ControlData(
            key: key,
            type: type,
            value: value,
          );
        }
      });
    }

    // Parse telemetry data
    final Map<String, TelemetryData> telemetry = {};
    final telemetryDataJson = json['telemetryData'] as Map<String, dynamic>?;
    if (telemetryDataJson != null) {
      telemetryDataJson.forEach((key, value) {
        if (value is Map<String, dynamic>) {
          telemetry[key] = TelemetryData.fromJson(key, value);
        } else if (value != null) {
          // Handle raw values (just numbers or strings)
          // Create a TelemetryData object from the raw value
          final type = value is num ? 'number' : (value is bool ? 'boolean' : 'string');
          telemetry[key] = TelemetryData(
            key: key,
            type: type,
            value: value,
          );
        }
      });
    }

    final deviceId = json['deviceId']?.toString() ?? '';
    return Device(
      id: (json['id'] ?? json['_id'] ?? deviceId).toString(),
      name: json['name'] as String? ?? deviceId,
      deviceId: deviceId,
      description: json['description'] as String?,
      projectId: projectId,
      projectName: projectName,
      projectCode: projectCode,
      deviceConfig: config,
      controlData: controls,
      telemetryData: telemetry,
      isActive: json['isActive'] as bool? ?? false,
      lastSeen: TelemetryData.parseTime(json['lastSeen']),
      createdAt: TelemetryData.parseTime(json['createdAt']),
      updatedAt: TelemetryData.parseTime(json['updatedAt']),
      localIp: json['localIp'] as String?,
      online: json['online'] as bool? ?? false,
      firmwareVersion: json['firmwareVersion'] as String?,
      role: json['role'] as String?,
      memberCount: (json['memberCount'] as num?)?.toInt() ?? 0,
      schedulesFeature: json['features'] is Map ? (json['features'] as Map)['schedules'] as bool? : null,
      runHistoryFeature: json['features'] is Map ? (json['features'] as Map)['runHistory'] as bool? : null,
    );
  }

  /// Convert to JSON
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'deviceId': deviceId,
      if (description != null) 'description': description,
      if (projectId != null) 'projectId': projectId,
      if (projectName != null) 'projectName': projectName,
      if (projectCode != null) 'projectCode': projectCode,
      'deviceConfig': deviceConfig.map(
        (key, value) => MapEntry(key, value.toJson()),
      ),
      'controlData': controlData.map(
        (key, value) => MapEntry(key, value.toJson()),
      ),
      'telemetryData': telemetry.map(
        (key, value) => MapEntry(key, value.toJson()),
      ),
      'isActive': isActive,
      if (lastSeen != null) 'lastSeen': lastSeen!.toIso8601String(),
      if (createdAt != null) 'createdAt': createdAt!.toIso8601String(),
      if (updatedAt != null) 'updatedAt': updatedAt!.toIso8601String(),
      if (localIp != null) 'localIp': localIp,
      'online': online,
      if (firmwareVersion != null) 'firmwareVersion': firmwareVersion,
      if (role != null) 'role': role,
      if (schedulesFeature != null || runHistoryFeature != null)
        'features': {
          if (schedulesFeature != null) 'schedules': schedulesFeature,
          if (runHistoryFeature != null) 'runHistory': runHistoryFeature,
        },
      'memberCount': memberCount,
    };
  }

  /// Shorthand for telemetryData
  Map<String, TelemetryData> get telemetry => telemetryData;

  /// Get user-controllable control data (exclude system flags)
  Map<String, ControlData> getUserControls() {
    return Map.fromEntries(
      controlData.entries.where(
        (entry) => !AppConfig.isSystemControl(entry.key) && !entry.value.system,
      ),
    );
  }

  /// Get system control flags
  Map<String, ControlData> getSystemControls() {
    return Map.fromEntries(
      controlData.entries.where(
        (entry) => AppConfig.isSystemControl(entry.key) || entry.value.system,
      ),
    );
  }

  /// Get status color based on device state
  String getStatusColor() {
    if (online) return 'green';
    if (lastSeen == null) return 'grey';
    return DateTime.now().difference(lastSeen!).inMinutes < 10 ? 'yellow' : 'red';
  }

  /// Get human-readable status
  String getStatusText() {
    if (online) return 'Online';
    if (lastSeen == null) return 'Offline (never seen)';
    return 'Offline (last seen $lastSeenText)';
  }

  /// Telemetry fields shown in the UI (system keys hidden)
  Map<String, TelemetryData> getVisibleTelemetry() {
    return Map.fromEntries(
      telemetryData.entries.where((e) => !AppConfig.isSystemControl(e.key)),
    );
  }

  /// Config fields shown in the UI (system and hidden keys removed)
  Map<String, DeviceConfigParameter> getVisibleConfig() {
    return Map.fromEntries(
      deviceConfig.entries.where(
        (e) => !AppConfig.isSystemControl(e.key) && !e.value.hidden && !e.value.system,
      ),
    );
  }

  /// Device online status (server "online" flag, or reachable locally)
  bool get isOnline => online;

  /// Get last seen text
  String get lastSeenText {
    if (lastSeen == null) return 'Never';

    final now = DateTime.now();
    final difference = now.difference(lastSeen!);

    if (difference.inSeconds < 60) return '${difference.inSeconds}s ago';
    if (difference.inMinutes < 60) return '${difference.inMinutes}m ago';
    if (difference.inHours < 24) return '${difference.inHours}h ago';
    return '${difference.inDays}d ago';
  }

  /// Local address to try: the known IP, or null when unknown.
  /// mDNS discovery fills in IPs by deviceId (see MdnsDiscoveryService).
  String? get effectiveLocalAddress =>
      (localIp != null && localIp!.isNotEmpty) ? localIp : null;

  /// Create a copy with updated fields
  Device copyWith({
    String? id,
    String? name,
    String? deviceId,
    String? description,
    String? projectId,
    String? projectName,
    String? projectCode,
    Map<String, DeviceConfigParameter>? deviceConfig,
    Map<String, ControlData>? controlData,
    Map<String, TelemetryData>? telemetryData,
    bool? isActive,
    DateTime? lastSeen,
    DateTime? createdAt,
    DateTime? updatedAt,
    String? localIp,
    bool? online,
    String? firmwareVersion,
    String? role,
    int? memberCount,
    bool? schedulesFeature,
    bool? runHistoryFeature,
  }) {
    return Device(
      id: id ?? this.id,
      name: name ?? this.name,
      deviceId: deviceId ?? this.deviceId,
      description: description ?? this.description,
      projectId: projectId ?? this.projectId,
      projectName: projectName ?? this.projectName,
      projectCode: projectCode ?? this.projectCode,
      deviceConfig: deviceConfig ?? this.deviceConfig,
      controlData: controlData ?? this.controlData,
      telemetryData: telemetryData ?? this.telemetryData,
      isActive: isActive ?? this.isActive,
      lastSeen: lastSeen ?? this.lastSeen,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      localIp: localIp ?? this.localIp,
      online: online ?? this.online,
      firmwareVersion: firmwareVersion ?? this.firmwareVersion,
      role: role ?? this.role,
      memberCount: memberCount ?? this.memberCount,
      schedulesFeature: schedulesFeature ?? this.schedulesFeature,
      runHistoryFeature: runHistoryFeature ?? this.runHistoryFeature,
    );
  }

  @override
  List<Object?> get props => [
        id,
        name,
        deviceId,
        description,
        projectId,
        projectName,
        projectCode,
        deviceConfig,
        controlData,
        telemetryData,
        isActive,
        lastSeen,
        createdAt,
        updatedAt,
        localIp,
        online,
        firmwareVersion,
        role,
        memberCount,
        schedulesFeature,
        runHistoryFeature,
      ];

  @override
  String toString() => 'Device(id: $id, name: $name, deviceId: $deviceId)';
}

/// Convert camelCase or snake_case key to human-readable label
/// Examples:
///   "upperThreshold" -> "Upper Threshold"
///   "tank_height" -> "Tank Height"
///   "UsedTotal" -> "Used Total"
String _keyToLabel(String key) {
  // Handle snake_case
  if (key.contains('_')) {
    return key
        .split('_')
        .map((word) => word.isEmpty ? '' : '${word[0].toUpperCase()}${word.substring(1)}')
        .join(' ');
  }

  // Handle camelCase and PascalCase
  final buffer = StringBuffer();
  for (int i = 0; i < key.length; i++) {
    final char = key[i];
    if (i > 0 && char.toUpperCase() == char && char.toLowerCase() != char) {
      // Uppercase letter - add space before it
      buffer.write(' ');
    }
    buffer.write(i == 0 ? char.toUpperCase() : char);
  }
  return buffer.toString();
}
