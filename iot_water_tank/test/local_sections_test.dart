import 'dart:convert';
import 'dart:io';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iot_water_tank/models/device_section.dart';
import 'package:iot_water_tank/services/app_code_service.dart';
import 'package:iot_water_tank/services/section_source.dart';
import 'package:iot_water_tank/utils/api_exception.dart';
import 'sections_model_test.dart' show sampleDevice;

/// Stand-in for the IoTMQTT 3.0.0 local API, as the device session described:
/// GET /s, GET/POST /s/<section>, GET/POST /time, POST /s/sys.
class FakeDevice3 {
  late HttpServer server;
  bool clockValid = false;
  bool offsetKnown = true;
  bool refuseTime = false;
  String schema = 'p1';
  final List<String> calls = [];
  final Map<String, Map<String, dynamic>> data = {
    'tank': {
      'level': {'value': 55, 'lastModified': 1764900000000, 'readOnly': true},
      'pump': {'value': false, 'readOnly': true},
      'pumpSwitch': {'value': false},
      'upper': {'value': 95},
    },
    'sched': {
      's1': {'value': {'en': true, 't': 360, 'days': 62, 'dur': 0, 'val': 1}},
      's2': {'value': {'en': false, 't': 1110, 'days': 65, 'dur': 30, 'val': 1}},
    },
  };
  Map<String, dynamic>? lastPost;
  int? sysOffsetSet;

  String get host => '127.0.0.1:${server.port}';

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_handle);
  }

  Map<String, dynamic> get _sys =>
      {'utcOffsetMin': 360, 'utcOffsetKnown': offsetKnown, 'epochMs': clockValid ? 1 : 0, 'clockValid': clockValid};

  Future<void> _handle(HttpRequest req) async {
    // Strip /<deviceId>/
    final segs = req.uri.pathSegments.skip(1).toList();
    final route = segs.join('/');
    calls.add('${req.method} $route');
    final text = await utf8.decoder.bind(req).join();
    final body = text.isEmpty ? null : jsonDecode(text);
    var status = 200;
    Object? out;

    if (route == 'time' && req.method == 'POST') {
      if (refuseTime) {
        out = {'success': true, 'clockSet': false, 'note': 'Kept internet time', 'source': 'ntp'};
      } else {
        clockValid = true;
        out = {'success': true, 'clockSet': true, 'source': 'app', 'epochMs': (body as Map)['epochMs']};
      }
    } else if (route == 's' && req.method == 'GET') {
      out = {'_schema': schema, ...data, 'sys': _sys};
    } else if (route == 's/sys' && req.method == 'POST') {
      sysOffsetSet = (body as Map)['utcOffsetMin'] as int;
      offsetKnown = true;
      out = {'success': true};
    } else if (segs.length == 2 && segs[0] == 's' && req.method == 'POST') {
      final section = data[segs[1]];
      lastPost = Map<String, dynamic>.from(body as Map);
      if (section == null) {
        status = 404;
        out = {'error': 'no such section'};
      } else {
        // All-or-nothing check first
        String? bad;
        for (final k in lastPost!.keys) {
          if (!section.containsKey(k)) bad ??= '$k|no such field';
          if (section[k]?['readOnly'] == true) bad ??= '$k|read-only (set by the device)';
          if (k == 'upper' && (lastPost![k] as num) > 100) bad ??= '$k|out of range';
        }
        if (bad != null) {
          status = 400;
          out = {'success': false, 'field': bad.split('|')[0], 'error': bad.split('|')[1]};
        } else {
          lastPost!.forEach((k, v) => section[k] = {'value': v is Map && v.containsKey('value') ? v['value'] : v});
          out = {'success': true};
        }
      }
    } else {
      status = 404;
      out = {'error': 'not found'};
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
  late FakeDevice3 device;
  late SectionSet cached;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    device = FakeDevice3();
    await device.start();
    cached = AppCodeDevice.fromJson(sampleDevice()).sections;
  });
  tearDown(() => device.server.close(force: true));

  LocalSectionSource source() => LocalSectionSource(host: device.host, deviceId: 'wt-1');

  test('load sends the clock, then merges GET /s into the cached sections', () async {
    final set = await source().load(cached);
    expect(device.calls.take(2), ['POST time', 'GET s']);
    expect(set.fromDevice, isTrue);
    expect(set.clockValid, isTrue);
    expect(set.schedulesPaused, isFalse);
    expect(set.fieldByKey('level')!.value, 55);
    expect(set.fieldByKey('level')!.label, 'Level'); // definitions from the cache
    expect(device.sysOffsetSet, isNull); // device knew its zone
  });

  test('unknown zone: the app sets it from the server value', () async {
    device.offsetKnown = false;
    await source().load(cached);
    expect(device.sysOffsetSet, 360);
  });

  test('refused clock: schedules paused, sendClock reports the note', () async {
    device.refuseTime = true;
    final src = source();
    final set = await src.load(cached);
    expect(set.clockValid, isFalse);
    expect(set.schedulesPaused, isTrue);
    expect(await src.sendClock(), 'Kept internet time');
  });

  test('changed schema is flagged', () async {
    device.schema = 'p2';
    expect((await source().load(cached)).schemaStale, isTrue);
  });

  test('save sends bare values (device stamps them), then reads back', () async {
    final src = source();
    await src.load(cached);
    final sched = {'en': false, 't': 420, 'days': 62, 'dur': 15, 'val': 1};
    await src.save('sched', {'s1': sched});
    expect(device.lastPost, {'s1': sched});
    await src.save('tank', {'upper': 90, 'pumpSwitch': true});
    final set = await src.load(cached);
    expect(set.fieldByKey('s1')!.scheduleValue.t, 420);
    expect(set.fieldByKey('upper')!.value, 90);
    expect(set.fieldByKey('pumpSwitch')!.value, true);
  });

  test('device errors name the field; nothing applied', () async {
    final src = source();
    await src.load(cached);
    expect(
      () => src.save('tank', {'upper': 120, 'pumpSwitch': true}),
      throwsA(isA<ApiException>().having((e) => e.message, 'message', 'upper: out of range')),
    );
    expect(
      () => src.save('tank', {'level': 1}),
      throwsA(isA<ApiException>().having((e) => e.message, 'message', 'level: read-only (set by the device)')),
    );
    expect((await src.load(cached)).fieldByKey('pumpSwitch')!.value, false);
  });

  test('no history on the device', () {
    expect(() => source().history('tank', 'level'), throwsA(isA<ApiException>()));
  });
}
