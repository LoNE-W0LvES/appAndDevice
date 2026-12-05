import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../config/app_config.dart';
import '../models/device_section.dart';
import '../utils/api_exception.dart';
import 'local_access_service.dart';

/// A device as seen with an app code (no account)
class AppCodeDevice {
  final String name;
  final String? projectName;
  final String? projectCode;
  final bool online;
  final DateTime? lastSeen;
  final String? firmwareVersion;
  final bool canControl;
  final String? deviceId;

  /// Project-defined sections: all of the device's data (empty: no data yet)
  final SectionSet sections;

  AppCodeDevice({
    required this.name,
    this.projectName,
    this.projectCode,
    required this.online,
    this.lastSeen,
    this.firmwareVersion,
    required this.canControl,
    this.deviceId,
    this.sections = const SectionSet(sections: []),
  });

  factory AppCodeDevice.fromJson(Map<String, dynamic> json) {
    final project = json['project'];
    return AppCodeDevice(
      name: json['name'] as String? ?? 'Device',
      projectName: project is Map ? project['name'] as String? : null,
      projectCode: project is Map ? project['code'] as String? : null,
      online: json['online'] == true,
      lastSeen: json['lastSeen'] is String ? DateTime.tryParse(json['lastSeen'] as String) : null,
      firmwareVersion: json['firmwareVersion'] as String?,
      canControl: json['canControl'] == true,
      deviceId: json['deviceId'] as String?,
      sections: SectionSet.fromJson(json),
    );
  }
}

/// A saved app code (kept in secure storage, never logged)
class SavedAppCode {
  final String code;
  final String name;
  final String? deviceId; // lets the app reach the device locally without internet
  SavedAppCode(this.code, this.name, [this.deviceId]);

  Map<String, dynamic> toJson() =>
      {'code': code, 'name': name, if (deviceId != null) 'deviceId': deviceId};
}

/// No-account QR mode.
/// GET  /api/app/device          (header "Authorization: AppCode ac_...")
/// POST /api/app/device/data     {section, values}
/// GET  /api/app/device/history  ?section=&field=&hours=
/// Errors: 401 code missing, 404 code no longer valid, 403 view only,
/// 429 rate limited (poll every few seconds at most).
class AppCodeService {
  static final AppCodeService _instance = AppCodeService._internal();
  factory AppCodeService() => _instance;
  AppCodeService._internal();

  final FlutterSecureStorage _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  // Own client: no cookies, never shares the signed-in session
  final Dio _dio = Dio(BaseOptions(
    baseUrl: AppConfig.baseUrl,
    connectTimeout: Duration(seconds: AppConfig.connectionTimeout),
    receiveTimeout: Duration(seconds: AppConfig.receiveTimeout),
    headers: {'Accept': 'application/json', 'Origin': AppConfig.baseUrl},
  ));

  /// Find an app code in scanned text (raw code or a link containing it)
  static String? extractCode(String text) {
    final match = RegExp(r'ac_[A-Za-z0-9_-]{8,}').firstMatch(text);
    return match?.group(0);
  }

  Options _auth(String code) => Options(headers: {'Authorization': 'AppCode $code'});

  Future<AppCodeDevice> getDevice(String code) async {
    try {
      final response = await _dio.get(AppConfig.appDeviceEndpoint, options: _auth(code));
      final data = response.data;
      if (data is! Map) throw ApiException(message: 'Unexpected response from server');
      final json = Map<String, dynamic>.from(data);
      final device = AppCodeDevice.fromJson(json);
      // Local token lets the app reach the device on the same WiFi
      if (device.deviceId != null && json['localToken'] is String) {
        await LocalAccessService().saveToken(device.deviceId!, json['localToken'] as String);
      }
      return device;
    } on DioException catch (e) {
      throw _error(e);
    }
  }

  // ---- Sections (IoTMQTT 3) -------------------------------------------------
  // Errors come as {"error": "human message"}. Writes need canControl.

  /// POST {section, values}: only "both" fields. Reply {success, values}.
  Future<dynamic> postData(String code, String section, Map<String, dynamic> values) async {
    try {
      final r = await _dio.post(
        AppConfig.appDeviceDataEndpoint,
        data: {'section': section, 'values': values},
        options: _auth(code).copyWith(contentType: 'application/json'),
      );
      return r.data;
    } on DioException catch (e) {
      throw _error(e, feature: true);
    }
  }

  /// {field, total, points: [{t, v}]} for a "device" field
  Future<dynamic> getHistory(String code, String section, String field, int hours) async {
    try {
      final r = await _dio.get(AppConfig.appDeviceHistoryEndpoint,
          queryParameters: {'section': section, 'field': field, 'hours': hours}, options: _auth(code));
      return r.data;
    } on DioException catch (e) {
      throw _error(e, feature: true);
    }
  }

  /// [feature]: section calls, where a 404 is about the request (unknown
  /// section or field), not an invalid QR code.
  ApiException _error(DioException e, {bool feature = false}) {
    final status = e.response?.statusCode;
    final data = e.response?.data;
    final serverMsg = data is Map ? (data['message'] ?? data['error'])?.toString() : null;
    switch (status) {
      case 401:
        return ApiException(message: 'No app code was sent. Scan the QR code again.', statusCode: 401);
      case 404:
        if (feature) {
          return ApiException(
              message: serverMsg ?? 'Not available on this server.',
              statusCode: 404);
        }
        return ApiException(message: 'This QR code is no longer valid. Ask the owner for a new one.', statusCode: 404);
      case 403:
        return ApiException(message: serverMsg ?? 'This code is view only.', statusCode: 403);
      case 429:
        return ApiException(message: 'Too many requests. Slowing down.', statusCode: 429);
    }
    if (status == null) {
      return ApiException(message: 'Cannot reach the server. Check your internet connection.', statusCode: 0);
    }
    return ApiException(message: serverMsg ?? 'Request failed ($status)', statusCode: status);
  }

  // ---- Saved codes -----------------------------------------------------------

  Future<List<SavedAppCode>> savedCodes() async {
    final raw = await _storage.read(key: AppConfig.appCodesKey);
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List)
          .whereType<Map>()
          .map((m) => SavedAppCode(
              m['code'] as String, m['name'] as String? ?? 'Device', m['deviceId'] as String?))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveCode(String code, String name, {String? deviceId}) async {
    final list = (await savedCodes()).where((c) => c.code != code).toList()
      ..insert(0, SavedAppCode(code, name, deviceId));
    await _storage.write(
      key: AppConfig.appCodesKey,
      value: jsonEncode(list.map((c) => c.toJson()).toList()),
    );
  }

  /// Codes the user already said "Not now" to (or that could not be added)
  Future<Set<String>> offeredCodes() async {
    final raw = await _storage.read(key: '${AppConfig.appCodesKey}_offered');
    if (raw == null) return {};
    try {
      return (jsonDecode(raw) as List).whereType<String>().toSet();
    } catch (_) {
      return {};
    }
  }

  Future<void> markOffered(Iterable<String> codes) async {
    final set = (await offeredCodes())..addAll(codes);
    await _storage.write(key: '${AppConfig.appCodesKey}_offered', value: jsonEncode(set.toList()));
  }

  Future<void> removeCode(String code) async {
    final list = (await savedCodes()).where((c) => c.code != code).toList();
    await _storage.write(
      key: AppConfig.appCodesKey,
      value: jsonEncode(list.map((c) => c.toJson()).toList()),
    );
  }
}
