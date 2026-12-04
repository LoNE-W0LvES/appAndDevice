import 'dart:convert';
import 'dart:io';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iot_water_tank/models/device_schedule.dart';
import 'package:iot_water_tank/services/schedule_backend.dart';
import 'package:iot_water_tank/utils/api_exception.dart';

/// Minimal stand-in for the firmware's local schedule API, as specified:
/// /time, /schedules, /schedules-item, /schedules-delete, /config.
class FakeDevice {
  late HttpServer server;
  bool clockValid = false;
  bool refuseTime = false; // "synced from internet recently"
  bool dropConfig = false; // stale stamp: ignored, still success
  Map<String, dynamic>? lastConfigBody;
  final List<Map<String, dynamic>> items = [];
  final Map<String, dynamic> config = {
    'pumpMode': {'value': 'level', 'type': 'dropdown', 'options': ['level', 'schedule', 'both']},
    'scheduleLevel': {'value': 50, 'type': 'number'},
    'scheduleLongRun': {'value': false, 'type': 'boolean'},
  };
  final List<String> calls = [];
  Map<String, dynamic>? lastTimeBody;

  String get host => '127.0.0.1:${server.port}';

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_handle);
  }

  Future<void> _handle(HttpRequest req) async {
    final route = req.uri.pathSegments.last; // /<deviceId>/<route>
    calls.add('${req.method} $route');
    final text = await utf8.decoder.bind(req).join();
    final body = text.isEmpty ? null : jsonDecode(text);
    var status = 200;
    Object? out;

    if (route == 'time' && req.method == 'POST') {
      lastTimeBody = Map<String, dynamic>.from(body as Map);
      if (refuseTime) {
        out = {'success': true, 'clockSet': false, 'note': 'Kept internet time', 'source': 'ntp'};
      } else {
        clockValid = true;
        out = {'success': true, 'clockSet': true, 'source': 'app', 'epochMs': body['epochMs']};
      }
    } else if (route == 'schedules' && req.method == 'GET') {
      out = {
        'lastModified': 1, 'source': 'app', 'utcOffsetMin': 360, 'schedules': items,
        'timeValid': clockValid, 'paused': !clockValid, 'localTime': clockValid ? '06:30' : null, 'max': 24,
      };
    } else if (route == 'schedules-item') {
      if (!clockValid) {
        status = 409;
        out = {'success': false, 'error': 'set the device time first'};
      } else {
        final item = Map<String, dynamic>.from((body as Map)['item'] as Map);
        items.removeWhere((i) => i['id'] == item['id']);
        items.add(item);
        out = {'success': true};
      }
    } else if (route == 'schedules-delete') {
      final before = items.length;
      items.removeWhere((i) => i['id'] == (body as Map)['id']);
      if (items.length == before) {
        status = 404;
        out = {'success': false, 'error': 'No such schedule'};
      } else {
        out = {'success': true};
      }
    } else if (route == 'config' && req.method == 'GET') {
      out = config;
    } else if (route == 'config' && req.method == 'POST') {
      lastConfigBody = Map<String, dynamic>.from(body as Map);
      if (!dropConfig) body.forEach((k, v) => (config[k] as Map)['value'] = (v as Map)['value']);
      out = {'success': true};
    } else {
      status = 404;
      out = {'success': false, 'error': 'Not found'};
    }
    req.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(out));
    await req.response.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // flutter_test answers every real HTTP call with 400; allow the fake device on localhost
  setUpAll(() => HttpOverrides.global = null);
  late FakeDevice device;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    device = FakeDevice();
    await device.start();
  });
  tearDown(() => device.server.close(force: true));

  LocalScheduleBackend backend() => LocalScheduleBackend(host: device.host, deviceId: 'wt-test');

  test('load sends the phone time first, then lists schedules', () async {
    final list = await backend().load();
    expect(device.calls.first, 'POST time');
    expect(device.lastTimeBody!['epochMs'], isA<int>());
    expect(device.lastTimeBody!['utcOffsetMin'], DateTime.now().timeZoneOffset.inMinutes);
    expect(list.timeValid, isTrue);
    expect(list.paused, isFalse);
    expect(list.max, 24);
    expect(list.deviceLocalTime, '06:30');
  });

  test('device that keeps its own time: paused state, edits refused with 409', () async {
    device.refuseTime = true;
    final b = backend();
    expect(await b.sendTime(), 'Kept internet time');
    final list = await b.load();
    expect(list.paused, isTrue);
    expect(
      () => b.create({'field': 'pumpSwitch', 'value': true, 'hour': 6, 'minute': 0, 'days': [1]}),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 409)),
    );
  });

  test('create, toggle, edit and delete round trip', () async {
    final b = backend();
    await b.load();
    await b.create({'field': 'pumpSwitch', 'value': true, 'hour': 6, 'minute': 0, 'days': [1, 2, 3, 4, 5], 'durationMin': 0});
    var list = await b.load();
    expect(list.schedules, hasLength(1));
    final s = list.schedules.single;
    expect(s.id, matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
    expect(s.enabled, isTrue);
    expect(s.runsOn, 'device');
    expect(s.daysText, 'Weekdays');

    // Partial change (enable switch) keeps the rest of the item
    await b.update(s, {'enabled': false});
    list = await b.load();
    final off = list.schedules.single;
    expect(off.enabled, isFalse);
    expect(off.timeText, '06:00');
    expect(off.daysText, 'Weekdays');

    await b.update(off, {'hour': 18, 'minute': 30, 'durationMin': 20});
    list = await b.load();
    expect(list.schedules.single.timeText, '18:30');
    expect(list.schedules.single.durationMin, 20);
    expect(list.schedules.single.enabled, isFalse);

    await b.delete(list.schedules.single);
    expect((await b.load()).schedules, isEmpty);
  });

  test('settings: read and change pump mode locally', () async {
    final b = backend();
    final settings = (await b.loadSettings())!;
    expect(settings.map((f) => f.key), containsAll(['pumpMode', 'scheduleLevel', 'scheduleLongRun']));
    final fresh = await b.setSetting('pumpMode', 'both');
    expect(fresh.firstWhere((f) => f.key == 'pumpMode').value, 'both');
  });

  test('config write leaves the stamp to the device, and a dropped change is reported', () async {
    final b = backend();
    await b.setSetting('scheduleLevel', 40.0);
    expect((device.lastConfigBody!['scheduleLevel'] as Map).containsKey('lastModified'), isFalse);
    device.dropConfig = true;
    expect(() => b.setSetting('pumpMode', 'schedule'), throwsA(isA<ApiException>()));
  });

  test('device error text is shown', () async {
    final b = backend();
    await b.load();
    expect(
      () => b.delete(const DeviceSchedule(id: 'nope', field: 'pumpSwitch', value: true, hour: 1, minute: 0, days: [1], enabled: true)),
      throwsA(isA<ApiException>().having((e) => e.message, 'message', 'No such schedule')),
    );
  });
}
