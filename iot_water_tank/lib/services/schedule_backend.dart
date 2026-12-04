import 'dart:math';
import 'package:dio/dio.dart';
import '../models/device.dart';
import '../models/device_schedule.dart';
import '../utils/api_exception.dart';
import '../widgets/dynamic_fields.dart';
import 'app_code_service.dart';
import 'local_access_service.dart';

/// Where the Schedules screen reads and writes: the website (online, QR app
/// code) or the device itself (same WiFi / hotspot, works without internet).
/// Device and server sync their lists over MQTT (newest wins), so the app
/// never merges.
abstract class ScheduleBackend {
  /// True when talking to the device directly
  bool get isLocal;

  /// Longest label the target keeps
  int get maxLabel;

  /// Fields a schedule may switch here (null = any control)
  Set<String>? get allowedFields;

  Future<ScheduleList> load();
  Future<void> create(Map<String, dynamic> body);
  Future<void> update(DeviceSchedule existing, Map<String, dynamic> changes);
  Future<void> delete(DeviceSchedule schedule);

  /// Change one device setting, then return all settings fresh
  Future<List<FieldView>> setSetting(String key, dynamic value);

  /// Current device settings (pump mode etc.), or null if not loaded here
  Future<List<FieldView>?> loadSettings() async => null;
}

/// Online: /api/app/device/schedules with the QR app code
class ServerScheduleBackend extends ScheduleBackend {
  final String appCode;
  final AppCodeService _service = AppCodeService();

  ServerScheduleBackend(this.appCode);

  @override
  bool get isLocal => false;
  @override
  int get maxLabel => 60;
  @override
  Set<String>? get allowedFields => null;

  @override
  Future<ScheduleList> load() => _service.getSchedules(appCode);
  @override
  Future<void> create(Map<String, dynamic> body) => _service.createSchedule(appCode, body);
  @override
  Future<void> update(DeviceSchedule existing, Map<String, dynamic> changes) =>
      _service.updateSchedule(appCode, existing.id, changes);
  @override
  Future<void> delete(DeviceSchedule schedule) => _service.deleteSchedule(appCode, schedule.id);

  @override
  Future<List<FieldView>> setSetting(String key, dynamic value) async {
    await _service.setConfig(appCode, key, value);
    return (await _service.getDevice(appCode)).settings;
  }
}

/// Offline: the device's local API (http://<host>/<deviceId>/schedules ...).
/// Sends the phone's time first: the device pauses schedules without a clock
/// and refuses edits (409) until it has one.
class LocalScheduleBackend extends ScheduleBackend {
  final String host;
  final String deviceId;
  final LocalAccessService _local = LocalAccessService();
  bool _timeSent = false;

  /// Only the pump runs on the device
  static const String deviceField = 'pumpSwitch';

  LocalScheduleBackend({required this.host, required this.deviceId});

  @override
  bool get isLocal => true;
  @override
  int get maxLabel => 24;
  @override
  Set<String>? get allowedFields => const {deviceField};

  /// Send the phone's clock now. Returns the device's note if it refused.
  Future<String?> sendTime() async {
    final r = await _local.syncTime(host, deviceId, force: true);
    _timeSent = true;
    if (r == null) return 'The device did not answer the time request.';
    if (r['clockSet'] == false || r['success'] == false) {
      return (r['note'] ?? r['error'] ?? 'The device kept its own time.').toString();
    }
    return null;
  }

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
      final msg = body is Map ? (body['error'] ?? body['message'])?.toString() : null;
      if (status == 409) {
        throw ApiException(message: msg ?? 'Set the device time first.', statusCode: 409);
      }
      if (status == 404 && msg == null) {
        throw ApiException(message: 'This device\'s firmware has no schedules yet. Update it first.', statusCode: 404);
      }
      throw ApiException(message: msg ?? 'Device returned $status', statusCode: status);
    }
    return r;
  }

  @override
  Future<ScheduleList> load() async {
    if (!_timeSent) await sendTime();
    final r = await _call('GET', 'schedules');
    if (r.data is! Map) throw ApiException(message: 'Unexpected answer from the device');
    final json = Map<String, dynamic>.from(r.data as Map);
    // Everything on the device runs on the device
    if (json['schedules'] is List) {
      json['schedules'] = (json['schedules'] as List)
          .whereType<Map>()
          .map((m) => {...Map<String, dynamic>.from(m), 'runsOn': 'device'})
          .toList();
    }
    return ScheduleList.fromJson(json);
  }

  Future<void> _put(Map<String, dynamic> item) => _call('POST', 'schedules-item', data: {'item': item});

  @override
  Future<void> create(Map<String, dynamic> body) =>
      _put({'id': _uuid(), 'enabled': true, 'durationMin': 0, 'label': '', ...body});

  @override
  Future<void> update(DeviceSchedule existing, Map<String, dynamic> changes) =>
      _put({...existing.toItem(), ...changes, 'id': existing.id});

  @override
  Future<void> delete(DeviceSchedule schedule) => _call('POST', 'schedules-delete', data: {'id': schedule.id});

  @override
  Future<List<FieldView>?> loadSettings() async {
    final r = await _call('GET', 'config');
    final body = r.data;
    if (body is! Map) return const [];
    Map raw = body;
    if (body['data'] is Map && (body['data'] as Map)['deviceConfig'] is Map) {
      raw = (body['data'] as Map)['deviceConfig'] as Map;
    } else if (body['deviceConfig'] is Map) {
      raw = body['deviceConfig'] as Map;
    }
    final config = Device.fromJson({
      'id': deviceId,
      'deviceId': deviceId,
      'name': '',
      'deviceConfig': Map<String, dynamic>.from(raw)..remove('success')..remove('timestamp'),
    }).deviceConfig;
    return config.values
        .where((c) => !c.system && !c.hidden)
        .map((c) => FieldView(
              key: c.key,
              label: FieldView.niceLabel(c.key, c.label),
              type: c.type,
              value: c.value,
              options: c.options,
            ))
        .toList();
  }

  @override
  Future<List<FieldView>> setSetting(String key, dynamic value) async {
    // No lastModified: the device stamps it with its own clock. A stamp older
    // than its newest one is dropped silently (still {success:true}), so a
    // phone clock running behind would lose the change.
    await _call('POST', 'config', data: {
      key: {'value': value},
    });
    // Re-read to prove it was applied
    final fresh = await loadSettings() ?? const <FieldView>[];
    final now = fresh.where((f) => f.key == key);
    if (now.isNotEmpty && !_same(now.first.value, value)) {
      throw ApiException(message: 'The device did not take the change. Try again.');
    }
    return fresh;
  }

  static bool _same(dynamic a, dynamic b) {
    if (a is num && b is num) return a == b;
    final na = num.tryParse('$a'), nb = num.tryParse('$b');
    if (na != null && nb != null) return na == nb;
    return '$a' == '$b';
  }

  /// Random UUID v4 for new device items (id up to 36 chars)
  static String _uuid() {
    final rnd = Random.secure();
    final b = List<int>.generate(16, (_) => rnd.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }
}
