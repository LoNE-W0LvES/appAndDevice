import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../config/app_config.dart';
import '../models/device_schedule.dart';
import '../models/run_history.dart';
import '../utils/api_exception.dart';
import '../widgets/dynamic_fields.dart';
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
  final List<FieldView> telemetry;
  final List<FieldView> controls;
  final List<FieldView> settings;

  /// Project switches on the website. Older servers send none: show both.
  final bool schedulesEnabled;
  final bool runHistoryEnabled;

  AppCodeDevice({
    required this.name,
    this.projectName,
    this.projectCode,
    required this.online,
    this.lastSeen,
    this.firmwareVersion,
    required this.canControl,
    this.deviceId,
    required this.telemetry,
    required this.controls,
    required this.settings,
    this.schedulesEnabled = true,
    this.runHistoryEnabled = true,
  });

  factory AppCodeDevice.fromJson(Map<String, dynamic> json) {
    List<FieldView> fields(dynamic list, {String? forceType}) {
      if (list is! List) return [];
      return list.whereType<Map>().where((m) => m['key'] != null).map((m) {
        final key = m['key'].toString();
        final value = m['value'];
        return FieldView(
          key: key,
          label: FieldView.niceLabel(key, m['label'] as String?),
          type: forceType ??
              (m['type'] as String? ?? (value is bool ? 'boolean' : value is num ? 'number' : 'string')),
          value: value,
          unit: m['unit'] as String?,
          options: m['options'] is List ? (m['options'] as List).map((e) => e.toString()).toList() : null,
        );
      }).where((f) => !AppConfig.isSystemControl(f.key)).toList();
    }

    final project = json['project'];
    final features = json['features'];
    return AppCodeDevice(
      name: json['name'] as String? ?? 'Device',
      projectName: project is Map ? project['name'] as String? : null,
      projectCode: project is Map ? project['code'] as String? : null,
      online: json['online'] == true,
      lastSeen: json['lastSeen'] is String ? DateTime.tryParse(json['lastSeen'] as String) : null,
      firmwareVersion: json['firmwareVersion'] as String?,
      canControl: json['canControl'] == true,
      deviceId: json['deviceId'] as String?,
      telemetry: fields(json['telemetry']),
      controls: fields(json['controls']),
      settings: fields(json['settings']),
      schedulesEnabled: features is Map ? features['schedules'] != false : true,
      runHistoryEnabled: features is Map ? features['runHistory'] != false : true,
    );
  }
}

/// A saved app code (kept in secure storage, never logged)
class SavedAppCode {
  final String code;
  final String name;
  final String? deviceId; // lets the app reach the device locally without internet
  final bool schedules; // project switch, as last seen online
  SavedAppCode(this.code, this.name, [this.deviceId, this.schedules = true]);

  Map<String, dynamic> toJson() =>
      {'code': code, 'name': name, if (deviceId != null) 'deviceId': deviceId, 'schedules': schedules};
}

/// No-account QR mode.
/// GET  /api/app/device          (header "Authorization: AppCode ac_...")
/// POST /api/app/device/control  {"field": key, "value": v}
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

  Future<void> sendControl(String code, String field, dynamic value) async {
    try {
      await _dio.post(
        AppConfig.appDeviceControlEndpoint,
        data: {'field': field, 'value': value},
        options: _auth(code).copyWith(contentType: 'application/json'),
      );
    } on DioException catch (e) {
      throw _error(e);
    }
  }

  /// Change one device setting (reaches the device like a website change).
  /// 400 unknown setting / bad value, 403 view only.
  Future<void> setConfig(String code, String field, dynamic value) async {
    try {
      await _dio.post(
        AppConfig.appDeviceConfigEndpoint,
        data: {'field': field, 'value': value},
        options: _auth(code).copyWith(contentType: 'application/json'),
      );
    } on DioException catch (e) {
      throw _error(e, feature: true);
    }
  }

  // ---- Schedules ------------------------------------------------------------
  // Writes need canControl (else 403). Errors come as {"error": "human message"}.

  Future<ScheduleList> getSchedules(String code) async {
    try {
      final response = await _dio.get(AppConfig.appDeviceSchedulesEndpoint, options: _auth(code));
      return ScheduleList.fromJson(_map(response.data));
    } on DioException catch (e) {
      throw _error(e, feature: true);
    }
  }

  /// body: field, value, hour, minute, days, durationMin?, label?
  Future<void> createSchedule(String code, Map<String, dynamic> body) async {
    try {
      await _dio.post(AppConfig.appDeviceSchedulesEndpoint,
          data: body, options: _auth(code).copyWith(contentType: 'application/json'));
    } on DioException catch (e) {
      throw _error(e, feature: true);
    }
  }

  /// body: any create field, plus enabled
  Future<void> updateSchedule(String code, String id, Map<String, dynamic> body) async {
    try {
      await _dio.patch(AppConfig.appDeviceScheduleEndpoint(id),
          data: body, options: _auth(code).copyWith(contentType: 'application/json'));
    } on DioException catch (e) {
      throw _error(e, feature: true);
    }
  }

  Future<void> deleteSchedule(String code, String id) async {
    try {
      await _dio.delete(AppConfig.appDeviceScheduleEndpoint(id), options: _auth(code));
    } on DioException catch (e) {
      throw _error(e, feature: true);
    }
  }

  // ---- Run history ----------------------------------------------------------

  /// [days] is 1, 7 or 30. [field] null = the server's default.
  Future<RunHistory> getRuns(String code, {int days = 1, String? field}) async {
    try {
      final response = await _dio.get(
        AppConfig.appDeviceRunsEndpoint,
        queryParameters: {'days': days, if (field != null) 'field': field},
        options: _auth(code),
      );
      return RunHistory.fromJson(_map(response.data));
    } on DioException catch (e) {
      throw _error(e, feature: true);
    }
  }

  /// ApiException.data marker: the project has this feature turned off
  static const String featureOff = 'feature_off';

  static bool isFeatureOff(Object e) => e is ApiException && e.data == featureOff;

  Map<String, dynamic> _map(dynamic data) {
    if (data is! Map) throw ApiException(message: 'Unexpected response from server');
    return Map<String, dynamic>.from(data);
  }

  /// [feature]: schedules/runs calls, where a 404 may mean "not on this
  /// server yet" or "schedule gone" rather than an invalid QR code.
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
              message: serverMsg ?? 'Not available yet. The server needs an update for this feature.',
              statusCode: 404);
        }
        return ApiException(message: 'This QR code is no longer valid. Ask the owner for a new one.', statusCode: 404);
      case 403:
        // Feature switched off for the project: callers hide it, not an error
        if (feature && serverMsg != null && serverMsg.toLowerCase().contains('turned off')) {
          return ApiException(message: serverMsg, statusCode: 403, data: featureOff);
        }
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
              m['code'] as String, m['name'] as String? ?? 'Device', m['deviceId'] as String?, m['schedules'] != false))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveCode(String code, String name, {String? deviceId, bool schedules = true}) async {
    final list = (await savedCodes()).where((c) => c.code != code).toList()
      ..insert(0, SavedAppCode(code, name, deviceId, schedules));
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
