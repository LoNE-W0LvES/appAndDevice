import 'package:flutter_test/flutter_test.dart';
import 'package:iot_water_tank/models/device.dart';
import 'package:iot_water_tank/models/device_section.dart';
import 'package:iot_water_tank/services/app_code_service.dart';
import 'package:iot_water_tank/utils/time_format.dart';
import 'package:iot_water_tank/widgets/section_view.dart';

/// A project like the website sends it (GET /api/app/device)
Map<String, dynamic> sampleDevice() => {
      'name': 'Tank',
      'canControl': true,
      'deviceId': 'wt-1',
      'utcOffsetMin': 360,
      'schema': {'project': 'p1', 'device': 'p1'},
      'sections': [
        {
          'key': 'tank',
          'label': 'Tank',
          'fields': [
            {'key': 'level', 'label': 'Level', 'type': 'number', 'access': 'device', 'unit': '%', 'value': 42.5, 'lastModified': 1764800000000},
            {'key': 'pump', 'label': 'Pump', 'type': 'boolean', 'access': 'device', 'value': true, 'lastModified': null},
            {'key': 'pumpSwitch', 'label': 'Pump switch', 'type': 'boolean', 'access': 'both', 'value': false},
            {'key': 'upper', 'label': 'Stop at', 'type': 'number', 'access': 'both', 'unit': '%', 'min': 50, 'max': 100, 'value': 95},
            {'key': 'mode', 'label': 'Mode', 'type': 'choice', 'access': 'both', 'options': ['level', 'schedule'], 'value': 'level'},
            {'key': 'quiet', 'label': 'Quiet from', 'type': 'time', 'access': 'both', 'value': 1320},
            {'key': 'maxRun', 'label': 'Max run', 'type': 'duration', 'access': 'both', 'min': 60, 'max': 7200, 'value': 2700},
            {'key': 'watts', 'label': 'Pump power', 'type': 'number', 'access': 'both', 'unit': 'W', 'value': 750},
            {
              'key': 'size', 'label': 'Tank size', 'type': 'number', 'access': 'server', 'unit': 'L',
              'decimals': 1, 'help': 'Litres when full', 'history': true, 'value': 1000,
            },
          ],
        },
        {
          'key': 'sched',
          'label': 'Schedules',
          'fields': [
            {
              'key': 's1', 'label': 'Morning', 'type': 'schedule', 'access': 'both',
              'value': {'en': true, 't': 360, 'days': 62, 'dur': 0, 'val': 1},
            },
            {
              'key': 's2', 'label': 'Evening', 'type': 'schedule', 'access': 'both',
              'value': {'en': false, 't': 1110, 'days': 65, 'dur': 30, 'val': 1},
            },
          ],
        },
      ],
    };

void main() {
  group('time helpers', () {
    test('days, minutes, seconds, age', () {
      expect(describeDays([0, 1, 2, 3, 4, 5, 6]), 'Every day');
      expect(describeDays([1, 2, 3, 4, 5]), 'Weekdays');
      expect(describeDays([6, 0]), 'Weekends');
      expect(describeDays([0, 1, 3]), 'Mon, Wed, Sun');
      expect(formatMinutes(90), '1 h 30 min');
      expect(formatSeconds(2700), '45 min');
      expect(formatSeconds(95), '1 min 35 s');
      expect(formatMinuteOfDay(1320), '22:00');
      final now = DateTime(2026, 12, 4, 12);
      expect(formatAge(now.subtract(const Duration(seconds: 10)), now: now), 'just now');
      expect(formatAge(now.subtract(const Duration(minutes: 5)), now: now), '5 min ago');
      expect(formatAge(now.subtract(const Duration(hours: 3)), now: now), '3 h ago');
    });
  });

  group('sections', () {
    test('parse from the QR device response', () {
      final d = AppCodeDevice.fromJson(sampleDevice());
      final set = d.sections;
      expect(set.sections.map((s) => s.key), ['tank', 'sched']);
      expect(set.utcOffsetMin, 360);
      final level = set.fieldByKey('level')!;
      expect(level.readOnly, isTrue);
      expect(level.displayValue, '42.5 %');
      expect(level.lastModified, isNotNull);
      expect(set.fieldByKey('pump')!.lastModified, isNull);
      expect(set.fieldByKey('pumpSwitch')!.editable, isTrue);
      expect(set.fieldByKey('quiet')!.displayValue, '22:00');
      expect(set.fieldByKey('maxRun')!.displayValue, '45 min');
    });

    test('no sections yet: empty, and the server status counts as online', () {
      expect(AppCodeDevice.fromJson({'name': 'New'}).sections.isEmpty, isTrue);
      final d = Device.fromJson(const {'id': 'x', 'deviceId': 'wt-1', 'status': 'online'});
      expect(d.online, isTrue);
      expect(d.sections.isEmpty, isTrue);
      expect(Device.fromJson(const {'id': 'x', 'deviceId': 'wt-1', 'status': 'offline'}).online, isFalse);
    });

    test('server fields, decimals, help, history', () {
      final set = AppCodeDevice.fromJson(sampleDevice()).sections;
      final size = set.fieldByKey('size')!;
      expect(size.editable, isTrue);
      expect(size.onDevice, isFalse);
      expect(size.help, 'Litres when full');
      expect(size.keepsHistory, isTrue);
      expect(size.displayValue, '1000.0 L');
      expect(set.fieldByKey('level')!.keepsHistory, isTrue); // device field default
      expect(set.fieldByKey('upper')!.keepsHistory, isFalse); // others default off
      expect(formatNumber(3), '3');
      expect(formatNumber(3.14159), '3.14');
      expect(formatNumber(2.5), '2.5');
      expect(formatNumber(2, 2), '2.00');
      final again = SectionField.fromJson(size.toJson());
      expect([again.decimals, again.help, again.history, again.access], [1, 'Litres when full', true, 'server']);
    });

    test('value checks', () {
      final set = AppCodeDevice.fromJson(sampleDevice()).sections;
      final upper = set.fieldByKey('upper')!;
      expect(upper.check(40), 'At least 50 %');
      expect(upper.check(101), 'At most 100 %');
      expect(upper.check(80), isNull);
      expect(upper.check('x'), 'Enter a number');
      expect(set.fieldByKey('mode')!.check('other'), isNotNull);
      expect(set.fieldByKey('quiet')!.check(1440), isNotNull);
      expect(set.fieldByKey('maxRun')!.check(30), isNotNull);
    });

    test('schedule values and text', () {
      final set = AppCodeDevice.fromJson(sampleDevice()).sections;
      final s1 = set.fieldByKey('s1')!.scheduleValue;
      expect(s1.dayList, [1, 2, 3, 4, 5]);
      expect(describeDays(s1.dayList), 'Weekdays');
      expect(scheduleActionText(s1), 'Value 1 · until the device stops it');
      final s2 = set.fieldByKey('s2')!.scheduleValue;
      expect(describeDays(s2.dayList), 'Weekends');
      expect(scheduleActionText(s2), 'Value 1 · for 30 min');
      expect(scheduleActionText(s2.copyWith(val: 25.5)), 'Value 25.5 · for 30 min');
      expect(ScheduleValue.maskOf([0, 6]), 65);
      expect(s1.copyWith(en: false).toJson(), {'en': false, 't': 360, 'days': 62, 'dur': 0, 'val': 1});
    });

    test('merge values from the device (GET /s), clock and schema state', () {
      final set = AppCodeDevice.fromJson(sampleDevice()).sections;
      final merged = set.mergeLocal({
        '_schema': 'p1',
        'tank': {
          'level': {'value': 60, 'lastModified': 1764900000000, 'readOnly': true},
          'pumpSwitch': {'value': true},
        },
        'sys': {'utcOffsetMin': 360, 'utcOffsetKnown': true, 'epochMs': 0, 'clockValid': false},
      });
      expect(merged.fromDevice, isTrue);
      expect(merged.fieldByKey('level')!.value, 60);
      expect(merged.fieldByKey('pumpSwitch')!.value, true);
      expect(merged.fieldByKey('upper')!.value, 95); // untouched
      expect(merged.clockValid, isFalse);
      expect(merged.schedulesPaused, isTrue); // s1 is on
      expect(merged.schemaStale, isFalse);
      expect(set.mergeLocal({'_schema': 'other'}).schemaStale, isTrue);
    });

    test('signed-in device keeps sections through its cache (toJson)', () {
      final d = Device.fromJson({...sampleDevice(), 'id': 'x1'});
      expect(d.sections.sections, hasLength(2));
      final again = Device.fromJson(d.toJson());
      expect(again.sections.fieldByKey('s1')!.scheduleValue.t, 360);
      expect(again.sections.projectSchema, 'p1');
      expect(d.copyWith(name: 'U').sections.sections, hasLength(2));
    });

    test('history points sort and booleans become 1/0', () {
      final h = FieldHistory.fromJson({
        'field': 'pump',
        'total': 900,
        'points': [
          {'t': 2000, 'v': true},
          {'t': 1000, 'v': false},
          {'t': 3000, 'v': null},
        ],
      });
      expect(h.total, 900);
      expect(h.points.map((p) => p.value), [0, 1]);
    });
  });
}
