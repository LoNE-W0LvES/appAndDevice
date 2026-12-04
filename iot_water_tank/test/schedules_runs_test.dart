import 'package:flutter_test/flutter_test.dart';
import 'package:iot_water_tank/models/device_schedule.dart';
import 'package:iot_water_tank/models/device.dart';
import 'package:iot_water_tank/models/run_history.dart';
import 'package:iot_water_tank/services/app_code_service.dart';

void main() {
  group('days and durations', () {
    test('describeDays', () {
      expect(describeDays([0, 1, 2, 3, 4, 5, 6]), 'Every day');
      expect(describeDays([1, 2, 3, 4, 5]), 'Weekdays');
      expect(describeDays([6, 0]), 'Weekends');
      expect(describeDays([0, 1, 3]), 'Mon, Wed, Sun');
      expect(describeDays([]), 'No days');
    });

    test('formatMinutes', () {
      expect(formatMinutes(30), '30 min');
      expect(formatMinutes(90), '1 h 30 min');
      expect(formatMinutes(120), '2 h');
      expect(formatMinutes(29.6), '30 min');
    });
  });

  group('ScheduleList', () {
    final json = {
      'serverTime': '2026-12-04T00:30:00.000Z', // 06:30 in UTC+6
      'utcOffsetMin': 360,
      'schedules': [
        {
          'id': 'b', 'field': 'pumpStatus', 'value': true, 'hour': 18, 'minute': 5,
          'days': [5, 1, 2, 3, 4], 'durationMin': 30, 'label': 'Evening', 'enabled': true,
          'nextRunAt': '2026-12-04T12:05:00.000Z', 'revertAt': null, 'lastRunAt': null, 'lastResult': null,
        },
        {
          'id': 7, 'field': 'pumpStatus', 'value': false, 'hour': 6, 'minute': 0,
          'days': [0, 1, 2, 3, 4, 5, 6], 'durationMin': 0, 'label': '', 'enabled': false,
          'nextRunAt': '2026-12-05T00:00:00.000Z', 'lastResult': 'Skipped: device offline',
        },
      ],
    };

    test('parses and sorts by time of day', () {
      final list = ScheduleList.fromJson(json);
      expect(list.schedules.map((s) => s.id), ['7', 'b']);
      final morning = list.schedules.first;
      expect(morning.timeText, '06:00');
      expect(morning.durationMin, isNull); // 0 = no switch back
      expect(morning.label, isNull);
      expect(morning.enabled, isFalse);
      final evening = list.schedules.last;
      expect(evening.daysText, 'Weekdays');
      expect(evening.durationMin, 30);
      expect(list.zoneName, 'UTC+6');
    });

    test('describes times in the server zone', () {
      final list = ScheduleList.fromJson(json);
      expect(list.describe(list.schedules.last.nextRunAt!), 'Today 18:05');
      expect(list.describe(list.schedules.first.nextRunAt!), 'Tomorrow 06:00');
    });
  });

  group('RunHistory', () {
    test('without power and price', () {
      final h = RunHistory.fromJson({
        'fields': ['pumpStatus'], 'field': 'pumpStatus', 'days': 1,
        'energy': {'watts': null, 'pricePerKwh': null, 'currency': 'BDT'},
        'runs': [
          {'start': '2026-12-04T00:00:00Z', 'end': null, 'minutes': 12, 'endedBy': null, 'kwh': null, 'cost': null},
          {'start': '2026-12-03T00:00:00Z', 'end': '2026-12-03T00:30:00Z', 'minutes': 30, 'endedBy': 'offline'},
        ],
        'totals': {'runs': 2, 'minutes': 42, 'kwh': null, 'cost': null},
        'samples': 100,
      });
      expect(h.hasEnergy, isFalse);
      expect(h.runs.first.running, isTrue);
      expect(h.runs.last.wentOffline, isTrue);
      expect(h.totalRuns, 2);
    });

    test('with power and price', () {
      final h = RunHistory.fromJson({
        'fields': ['pumpStatus', 'valve'], 'field': 'pumpStatus', 'days': 7,
        'energy': {'watts': 750, 'pricePerKwh': 10, 'currency': 'BDT'},
        'runs': [
          {'start': '2026-12-03T00:00:00Z', 'end': '2026-12-03T00:30:00Z', 'minutes': 30, 'endedBy': 'off', 'kwh': 0.375, 'cost': 3.75},
        ],
        'totals': {'runs': 1, 'minutes': 30, 'kwh': 0.375, 'cost': 3.75},
        'samples': 10,
      });
      expect(h.hasEnergy, isTrue);
      expect(h.money(h.totalCost), '3.75 BDT');
      expect(RunHistory.kwhText(h.totalKwh), '0.375 kWh');
    });
  });

  group('project feature switches', () {
    test('QR device: missing features = shown, false = hidden', () {
      final old = AppCodeDevice.fromJson({'name': 'T'});
      expect(old.schedulesEnabled, isTrue);
      expect(old.runHistoryEnabled, isTrue);
      final off = AppCodeDevice.fromJson({'name': 'T', 'features': {'schedules': false, 'runHistory': true}});
      expect(off.schedulesEnabled, isFalse);
      expect(off.runHistoryEnabled, isTrue);
    });

    test('signed-in device keeps the switch through toJson and copyWith', () {
      final d = Device.fromJson({'deviceId': 'x', 'name': 'T', 'features': {'schedules': false}});
      expect(d.schedulesFeature, isFalse);
      expect(d.runHistoryFeature, isNull);
      expect(Device.fromJson(d.toJson()).schedulesFeature, isFalse);
      expect(d.copyWith(name: 'U').schedulesFeature, isFalse);
      expect(Device.fromJson({'deviceId': 'x', 'name': 'T'}).schedulesFeature, isNull);
    });
  });
}
