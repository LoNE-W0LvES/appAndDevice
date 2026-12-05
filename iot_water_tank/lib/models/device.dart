import 'package:equatable/equatable.dart';
import 'device_section.dart';

/// Represents an IoT device
class Device extends Equatable {
  final String id;
  final String name;
  final String deviceId;
  final String? description;
  final String? projectId;
  final String? projectName;
  final String? projectCode; // e.g. "wt001"
  final bool isActive;
  final DateTime? lastSeen;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final String? localIp; // Local IP address (from server, mDNS or user)
  final bool online; // Server "online" flag or status; local: reachable
  final String? firmwareVersion;

  /// Your role on a signed-in account: "owner", "member" (shared with you)
  /// or null (offline mode, or an admin viewing someone else's device)
  final String? role;

  /// People with access besides the owner
  final int memberCount;

  bool get isShared => role == 'member';

  /// Project-defined sections: all of the device's data. Only
  /// GET /api/devices/{id} sends them; empty until then (or no data yet).
  final SectionSet sections;

  const Device({
    required this.id,
    required this.name,
    required this.deviceId,
    this.description,
    this.projectId,
    this.projectName,
    this.projectCode,
    this.isActive = false,
    this.lastSeen,
    this.createdAt,
    this.updatedAt,
    this.localIp,
    this.online = false,
    this.firmwareVersion,
    this.role,
    this.memberCount = 0,
    this.sections = const SectionSet(sections: []),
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

    final deviceId = json['deviceId']?.toString() ?? '';
    return Device(
      id: (json['id'] ?? json['_id'] ?? deviceId).toString(),
      name: json['name'] as String? ?? deviceId,
      deviceId: deviceId,
      description: json['description'] as String?,
      projectId: projectId,
      projectName: projectName,
      projectCode: projectCode,
      isActive: json['isActive'] as bool? ?? false,
      lastSeen: parseStamp(json['lastSeen']),
      createdAt: parseStamp(json['createdAt']),
      updatedAt: parseStamp(json['updatedAt']),
      localIp: json['localIp'] as String?,
      online: json['online'] == true || json['status'] == 'online',
      firmwareVersion: json['firmwareVersion'] as String?,
      role: json['role'] as String?,
      memberCount: (json['memberCount'] as num?)?.toInt() ?? 0,
      sections: SectionSet.fromJson(json),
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
      'isActive': isActive,
      if (lastSeen != null) 'lastSeen': lastSeen!.toIso8601String(),
      if (createdAt != null) 'createdAt': createdAt!.toIso8601String(),
      if (updatedAt != null) 'updatedAt': updatedAt!.toIso8601String(),
      if (localIp != null) 'localIp': localIp,
      'online': online,
      if (firmwareVersion != null) 'firmwareVersion': firmwareVersion,
      if (role != null) 'role': role,
      if (!sections.isEmpty) ...sections.toJson(),
      'memberCount': memberCount,
    };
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
    bool? isActive,
    DateTime? lastSeen,
    DateTime? createdAt,
    DateTime? updatedAt,
    String? localIp,
    bool? online,
    String? firmwareVersion,
    String? role,
    int? memberCount,
    SectionSet? sections,
  }) {
    return Device(
      id: id ?? this.id,
      name: name ?? this.name,
      deviceId: deviceId ?? this.deviceId,
      description: description ?? this.description,
      projectId: projectId ?? this.projectId,
      projectName: projectName ?? this.projectName,
      projectCode: projectCode ?? this.projectCode,
      isActive: isActive ?? this.isActive,
      lastSeen: lastSeen ?? this.lastSeen,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      localIp: localIp ?? this.localIp,
      online: online ?? this.online,
      firmwareVersion: firmwareVersion ?? this.firmwareVersion,
      role: role ?? this.role,
      memberCount: memberCount ?? this.memberCount,
      sections: sections ?? this.sections,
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
        isActive,
        lastSeen,
        createdAt,
        updatedAt,
        localIp,
        online,
        firmwareVersion,
        role,
        memberCount,
        sections,
      ];

  @override
  String toString() => 'Device(id: $id, name: $name, deviceId: $deviceId)';
}
