import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import '../models/device_section.dart';
import '../utils/api_exception.dart';
import 'api_client.dart';
import 'app_code_service.dart';
import 'local_access_service.dart';

/// Where a section screen saves values and reads history:
/// the website (QR app code or signed in) or the device itself.
abstract class SectionSource {
  /// Talking to the device directly (no history there)
  bool get isLocal;

  /// Save "both" fields of one section. Returns the values as stored.
  Future<Map<String, dynamic>> save(String section, Map<String, dynamic> values);

  Future<FieldHistory> history(String section, String field, {int hours = 24}) =>
      throw ApiException(message: 'History needs an internet connection.');
}

Map<String, dynamic> _values(dynamic data, Map<String, dynamic> sent) {
  if (data is Map && data['values'] is Map) return Map<String, dynamic>.from(data['values'] as Map);
  return sent;
}

Map<String, dynamic> _map(dynamic data) {
  if (data is! Map) throw ApiException(message: 'Unexpected response from server');
  return Map<String, dynamic>.from(data);
}

/// QR mode: /api/app/device/... with the app code (writes need canControl)
class AppCodeSectionSource extends SectionSource {
  final String appCode;
  final AppCodeService _service = AppCodeService();
  AppCodeSectionSource(this.appCode);

  @override
  bool get isLocal => false;

  @override
  Future<Map<String, dynamic>> save(String section, Map<String, dynamic> values) async =>
      _values(await _service.postData(appCode, section, values), values);

  @override
  Future<FieldHistory> history(String section, String field, {int hours = 24}) async =>
      FieldHistory.fromJson(_map(await _service.getHistory(appCode, section, field, hours)));
}

/// Signed in: /api/devices/{id}/... with the session (writes need "manage")
class AccountSectionSource extends SectionSource {
  final String id; // server id of the device
  final ApiClient _api = ApiClient();
  AccountSectionSource(this.id);

  @override
  bool get isLocal => false;

  @override
  Future<Map<String, dynamic>> save(String section, Map<String, dynamic> values) async {
    // No lastModified: the server stamps it on arrival
    final r = await _api.post(AppConfig.deviceDataEndpoint(id), data: {'section': section, 'values': values});
    return _values(r.data, values);
  }

  @override
  Future<FieldHistory> history(String section, String field, {int hours = 24}) async {
    final r = await _api.get(AppConfig.deviceHistoryEndpoint(id),
        queryParameters: {'section': section, 'field': field, 'hours': hours});
    return FieldHistory.fromJson(_map(r.data));
  }
}

/// The device's own API (IoTMQTT 3.x): GET /s, GET/POST /s/<section>,
/// /time and /s/sys, under http://<host>/<deviceId>/ with the local token.
/// Field definitions only come from the server, so a cached [SectionSet]
/// is needed to show anything.
class LocalSectionSource extends SectionSource {
  final String host;
  final String deviceId;
  final LocalAccessService _local = LocalAccessService();
  bool _clockSent = false;

  LocalSectionSource({required this.host, required this.deviceId});

  @override
  bool get isLocal => true;

  Future<Response> _call(String method, String route, {dynamic data}) async {
    final Response r;
    try {
      r = await _local.request(host, deviceId, method, route, data: data);
    } on ApiException {
      rethrow;
    } catch (_) {
      throw ApiException(message: 'Cannot reach the device on this network.', statusCode: 0);
    }
    final status = r.statusCode ?? 0;
    if (status >= 400) {
      final body = r.data;
      var msg = body is Map ? (body['error'] ?? body['message'])?.toString() : null;
      if (msg != null && body is Map && body['field'] is String) msg = '${body['field']}: $msg';
      if (status == 503) msg ??= 'The device is busy. Try again.';
      throw ApiException(message: msg ?? 'Device returned $status', statusCode: status);
    }
    return r;
  }

  /// Fresh values from the device merged into [cached].
  /// Sends the phone's clock first (the device has no battery clock), and
  /// the time zone when the device does not know it yet.
  Future<SectionSet> load(SectionSet cached) async {
    await _local.syncTime(host, deviceId, force: !_clockSent);
    _clockSent = true;
    final r = await _call('GET', 's');
    if (r.data is! Map) throw ApiException(message: 'Unexpected answer from the device');
    final json = Map<String, dynamic>.from(r.data as Map);
    final sys = json['sys'];
    if (sys is Map && sys['utcOffsetKnown'] == false) {
      try {
        await _call('POST', 's/sys', data: {'utcOffsetMin': cached.utcOffsetMin});
      } catch (_) {}
    }
    return cached.mergeLocal(json);
  }

  /// Ask the device to take the phone's time now. Returns its note if refused.
  Future<String?> sendClock() async {
    final r = await _local.syncTime(host, deviceId, force: true);
    if (r == null) return 'The device did not answer.';
    if (r['clockSet'] == false || r['success'] == false) {
      return (r['note'] ?? r['error'] ?? 'The device kept its own time.').toString();
    }
    return null;
  }

  @override
  Future<Map<String, dynamic>> save(String section, Map<String, dynamic> values) async {
    // Bare values: the device stamps them "now". All-or-nothing on its side.
    await _call('POST', 's/$section', data: values);
    return values;
  }
}

/// Section definitions and last values per device, for offline use.
/// Not secret (no codes or tokens), so plain preferences.
class SectionCache {
  static String _key(String deviceId) => 'sections_v1_$deviceId';

  static Future<void> save(String deviceId, SectionSet set) async {
    if (deviceId.isEmpty || set.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key(deviceId), jsonEncode(set.toJson()));
  }

  static Future<SectionSet?> load(String deviceId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key(deviceId));
    if (raw == null) return null;
    try {
      final set = SectionSet.fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      return set.isEmpty ? null : set;
    } catch (_) {
      return null;
    }
  }
}
