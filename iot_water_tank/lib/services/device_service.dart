import '../config/app_config.dart';
import '../models/device.dart';
import 'api_client.dart';
import 'offline_mode_service.dart';
import '../utils/api_exception.dart';

/// Signed-in device API (IoT Hub, HTTPS, cookie session).
///
/// - GET   /api/devices?page=&limit=&search=&projectId=&assignedOnly=true
///         -> {data: [device], page, totalPages}
/// - GET   /api/devices/{id}  ({id} = Mongo id, the device's "id" field)
///         with sections[], schema and utcOffsetMin
/// - POST  /api/devices/{id}/data  {section, values}: see AccountSectionSource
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
    return _parseDevice(response.data);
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
            message: e.data is Map ? e.message : 'This device cannot be added to more accounts.',
            statusCode: 409,
          );
      }
      rethrow;
    }
  }

  /// People with access to a device (owner + members). [id] is the
  /// device's database id (Device.id), not the Device ID.
  Future<DeviceMembers> getMembers(String id) async {
    final response = await _apiClient.get('${AppConfig.devicesEndpoint}/$id/members');
    final data = response.data;
    if (data is! Map) throw ApiException(message: 'Unexpected response from server');
    return DeviceMembers.fromJson(Map<String, dynamic>.from(data));
  }

  /// Remove a member (or yourself). The owner cannot be removed (403).
  Future<DeviceMembers> removeMember(String id, String userId) async {
    final response = await _apiClient.delete(
      '${AppConfig.devicesEndpoint}/$id/members',
      queryParameters: {'userId': userId},
    );
    final data = response.data;
    if (data is! Map) throw ApiException(message: 'Unexpected response from server');
    return DeviceMembers.fromJson(Map<String, dynamic>.from(data));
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
}

/// One person with access to a device
class DevicePerson {
  final String id;
  final String name;
  final String? email;
  final DateTime? addedAt;
  final bool you;

  DevicePerson({required this.id, required this.name, this.email, this.addedAt, this.you = false});

  factory DevicePerson.fromJson(Map<String, dynamic> json) => DevicePerson(
        id: json['id']?.toString() ?? '',
        name: (json['name'] as String?)?.trim().isNotEmpty == true
            ? json['name'] as String
            : (json['email'] as String? ?? 'Someone'),
        email: json['email'] as String?,
        addedAt: json['addedAt'] is String ? DateTime.tryParse(json['addedAt'] as String) : null,
        you: json['you'] == true,
      );
}

/// Owner and members of a device
class DeviceMembers {
  final DevicePerson? owner;
  final List<DevicePerson> members;

  DeviceMembers({this.owner, this.members = const []});

  factory DeviceMembers.fromJson(Map<String, dynamic> json) => DeviceMembers(
        owner: json['owner'] is Map ? DevicePerson.fromJson(Map<String, dynamic>.from(json['owner'] as Map)) : null,
        members: json['members'] is List
            ? (json['members'] as List)
                .whereType<Map>()
                .map((m) => DevicePerson.fromJson(Map<String, dynamic>.from(m)))
                .toList()
            : [],
      );
}
