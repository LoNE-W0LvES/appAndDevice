import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iot_water_tank/models/device_section.dart';
import 'package:iot_water_tank/services/app_code_service.dart';
import 'package:iot_water_tank/services/section_source.dart';
import 'package:iot_water_tank/widgets/section_view.dart';
import 'sections_model_test.dart' show sampleDevice;

class FakeSource extends SectionSource {
  final List<Map<String, dynamic>> saved = [];
  @override
  bool get isLocal => false;

  @override
  Future<Map<String, dynamic>> save(String section, Map<String, dynamic> values) async {
    saved.add({'section': section, ...values});
    return values;
  }

  @override
  Future<FieldHistory> history(String section, String field, {int hours = 24}) async => FieldHistory.fromJson({
        'field': field,
        'total': 3,
        'points': [
          {'t': 1764800000000, 'v': 40},
          {'t': 1764803600000, 'v': 55},
          {'t': 1764807200000, 'v': 50},
        ],
      });}

class LocalFake extends FakeSource {
  @override
  bool get isLocal => true;
}

void main() {
  late FakeSource source;
  late SectionSet set;

  /// Tall phone screen so whole lists are built
  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
  }

  Widget app({bool canEdit = true, SectionSource? using}) => MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: SectionTabs(
              set: set,
              source: using ?? source,
              canEdit: canEdit,
              onRefresh: () async {},
              onChanged: (s) => setState(() => set = s),
            ),
          ),
        ),
      );

  setUp(() {
    source = FakeSource();
    set = AppCodeDevice.fromJson(sampleDevice()).sections;
  });

  testWidgets('one tab per section; fields drawn by type', (tester) async {
    phone(tester);
    await tester.pumpWidget(app());
    expect(find.text('Tank'), findsOneWidget);
    expect(find.text('Schedules'), findsWidgets);
    expect(find.text('42.5 %'), findsOneWidget); // read-only number
    expect(find.text('22:00'), findsOneWidget); // time
    expect(find.text('45 min'), findsOneWidget); // duration
    expect(find.text('Run history'), findsNothing); // removed: the platform is generic
    expect(find.text('50–100 %'), findsOneWidget); // range hint
  });

  testWidgets('toggle saves just that field', (tester) async {
    phone(tester);
    await tester.pumpWidget(app());
    await tester.tap(find.text('Pump switch'));
    await tester.pumpAndSettle();
    expect(source.saved.single, {'section': 'tank', 'pumpSwitch': true});
  });

  testWidgets('number entry checks the range before saving', (tester) async {
    phone(tester);
    await tester.pumpWidget(app());
    await tester.tap(find.text('Stop at'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '120');
    await tester.tap(find.text('Set'));
    await tester.pumpAndSettle();
    expect(find.text('At most 100 %'), findsOneWidget);
    expect(source.saved, isEmpty);
    await tester.enterText(find.byType(TextField), '80');
    await tester.tap(find.text('Set'));
    await tester.pumpAndSettle();
    expect(source.saved.single, {'section': 'tank', 'upper': 80});
    expect(find.text('80 %'), findsOneWidget);
  });

  testWidgets('schedule tab: list, enable switch, editor saves the whole value', (tester) async {
    phone(tester);
    await tester.pumpWidget(app());
    await tester.tap(find.widgetWithText(Tab, 'Schedules'));
    await tester.pumpAndSettle();
    expect(find.text('06:00'), findsOneWidget);
    expect(find.text('Value 1 · until the device stops it'), findsOneWidget);
    expect(find.text('Value 1 · for 30 min'), findsOneWidget);

    // Enable "Evening" with its switch
    await tester.tap(find.byType(Switch).last);
    await tester.pumpAndSettle();
    expect(source.saved.last, {
      'section': 'sched',
      's2': {'en': true, 't': 1110, 'days': 65, 'dur': 30, 'val': 1},
    });

    // Edit "Morning": weekends only, value 2, fixed 20 minutes
    await tester.tap(find.text('06:00'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Value'), '2');
    await tester.tap(find.text('Weekends'));
    await tester.ensureVisible(find.text('Fixed minutes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fixed minutes'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Duration'), '20');
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(source.saved.last, {
      'section': 'sched',
      's1': {'en': true, 't': 360, 'days': 65, 'dur': 20, 'val': 2},
    });
    expect(find.text('Value 2 · for 20 min'), findsOneWidget);
  });

  testWidgets('read-only number opens its history chart', (tester) async {
    phone(tester);
    await tester.pumpWidget(app());
    await tester.tap(find.text('Level'));
    await tester.pumpAndSettle();
    expect(find.byType(HistoryChart), findsOneWidget);
    expect(find.text('3 readings'), findsOneWidget);
  });

  testWidgets('server field: help shown, editable online, chart button', (tester) async {
    phone(tester);
    await tester.pumpWidget(app());
    expect(find.text('Litres when full'), findsOneWidget);
    expect(find.text('1000.0 L'), findsOneWidget);
    await tester.tap(find.byTooltip('History'));
    await tester.pumpAndSettle();
    expect(find.byType(HistoryChart), findsOneWidget);
    Navigator.of(tester.element(find.byType(HistoryChart))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tank size'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '1200');
    await tester.tap(find.text('Set'));
    await tester.pumpAndSettle();
    expect(source.saved.single, {'section': 'tank', 'size': 1200});
  });

  testWidgets('talking to the device: server fields cannot be changed', (tester) async {
    phone(tester);
    await tester.pumpWidget(app(using: LocalFake()));
    expect(find.textContaining('Change it online'), findsOneWidget);
    await tester.tap(find.text('Tank size'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('view only: no editing, a note says so', (tester) async {
    phone(tester);
    await tester.pumpWidget(app(canEdit: false));
    expect(find.textContaining('View only'), findsOneWidget);
    await tester.tap(find.text('Pump switch'));
    await tester.pumpAndSettle();
    expect(source.saved, isEmpty);
  });
}
