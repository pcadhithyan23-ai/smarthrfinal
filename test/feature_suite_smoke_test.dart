import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smarthr/smarthr_app_lock.dart';
import 'package:smarthr/smarthr_charts.dart';
import 'package:smarthr/smarthr_theme.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SmartHrAppLockController.testDeviceSupported = true;
    SmartHrAppLockController.testDeviceAuthHandler = () async => true;
    SmartHrAppLockController.testPasswordVerifyHandler = (p) async =>
        p == 'pass1234' ? null : 'Incorrect password.';
    await SmartHrThemeController.init();
    await SmartHrAppLockController.init();
    await SmartHrThemeController.setMode(ThemeMode.light);
    await SmartHrAppLockController.disableAll();
  });

  tearDown(() {
    SmartHrAppLockController.testDeviceSupported = null;
    SmartHrAppLockController.testDeviceAuthHandler = null;
    SmartHrAppLockController.testPasswordVerifyHandler = null;
  });

  testWidgets('SmartHrAnalyticsCard renders donut and switches to bar chart', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: SmartHrTheme.light,
        darkTheme: SmartHrTheme.dark,
        themeMode: ThemeMode.dark,
        home: Scaffold(
          body: SingleChildScrollView(
            child: SmartHrAnalyticsCard(
              title: 'Attendance Analytics',
              subtitle: 'Unit smoke check',
              icon: Icons.pie_chart_outline_rounded,
              centerTitle: '25',
              centerSubtitle: 'Employees',
              slices: const [
                SmartHrChartSlice(label: 'Present', value: 18, color: Color(0xFF16A34A)),
                SmartHrChartSlice(label: 'Leave', value: 4, color: Color(0xFF7C3AED)),
                SmartHrChartSlice(label: 'Absent', value: 3, color: Color(0xFFDC2626)),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Attendance Analytics'), findsOneWidget);
    expect(find.byType(SmartHrDonutChart), findsOneWidget);

    await tester.tap(find.byIcon(Icons.bar_chart_rounded));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(SmartHrBarChart), findsOneWidget);
  });

  testWidgets('SmartHrShiftProgressRing renders live duty and overtime safely on mobile width', (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final now = DateTime.now();
    await tester.pumpWidget(
      MaterialApp(
        theme: SmartHrTheme.light,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                SmartHrShiftProgressRing(
                  clockIn: now.subtract(const Duration(hours: 2, minutes: 15)),
                  shiftStart: now.subtract(const Duration(hours: 2, minutes: 30)),
                  shiftEnd: now.add(const Duration(hours: 5, minutes: 30)),
                  shiftLabel: "Today's Shift: General (9:30 AM - 5:30 PM)",
                  offOrHoliday: false,
                ),
                const SizedBox(height: 12),
                SmartHrShiftProgressRing(
                  clockIn: now.subtract(const Duration(hours: 9, minutes: 10)),
                  shiftStart: now.subtract(const Duration(hours: 9)),
                  shiftEnd: now.subtract(const Duration(minutes: 10)),
                  shiftLabel: "Today's Shift: Night",
                  offOrHoliday: false,
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('On Duty'), findsNWidgets(2));
    expect(find.textContaining('remaining'), findsOneWidget);
    expect(find.textContaining('beyond shift end'), findsOneWidget);
  });

  test('SmartHrAppLockController toggles phone and password lock cleanly', () async {
    expect(SmartHrAppLockController.enabled.value, isFalse);
    await SmartHrAppLockController.setEnabled(true);
    expect(SmartHrAppLockController.enabled.value, isTrue);
    SmartHrAppLockController.lockNow();
    expect(SmartHrAppLockController.locked.value, isTrue);
    final res = await SmartHrAppLockController.authenticateWithDevice();
    expect(res.ok, isTrue);
    expect(SmartHrAppLockController.locked.value, isFalse);

    SmartHrAppLockController.lockNow();
    expect(await SmartHrAppLockController.verifyAccountPassword('wrong'), isNotNull);
    expect(SmartHrAppLockController.locked.value, isTrue);
    expect(await SmartHrAppLockController.verifyAccountPassword('pass1234'), isNull);
    expect(SmartHrAppLockController.locked.value, isFalse);
  });

  testWidgets('SmartHrAppLockGate shows lock screen and unlocks with device auth', (tester) async {
    await SmartHrAppLockController.setEnabled(true);
    SmartHrAppLockController.lockNow();
    SmartHrAppLockController.testDeviceAuthHandler = () async => false;

    await tester.pumpWidget(
      MaterialApp(
        theme: SmartHrTheme.light,
        home: SmartHrAppLockGate(
          requireLock: true,
          onSignOutReset: () async {},
          child: const Scaffold(body: Text('Unlocked Dashboard Body')),
        ),
      ),
    );

    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('SmartHr Locked'), findsOneWidget);
    expect(find.text('App PIN (4-6 digits)'), findsNothing);

    SmartHrAppLockController.testDeviceAuthHandler = () async => true;
    await tester.tap(find.text('Unlock SmartHr'));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('SmartHr Locked'), findsNothing);
    expect(find.text('Unlocked Dashboard Body'), findsOneWidget);
  });

  testWidgets('SmartHrSecurityAppearanceCard toggles dark mode and clean App Lock switch', (tester) async {
    await tester.pumpWidget(
      ValueListenableBuilder<ThemeMode>(
        valueListenable: SmartHrThemeController.mode,
        builder: (context, mode, _) => MaterialApp(
          theme: SmartHrTheme.light,
          darkTheme: SmartHrTheme.dark,
          themeMode: mode,
          home: const Scaffold(
            body: SingleChildScrollView(child: SmartHrSecurityAppearanceCard()),
          ),
        ),
      ),
    );

    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Appearance & Theme'), findsOneWidget);
    expect(find.text('App Lock'), findsOneWidget);
    expect(find.textContaining('Optional'), findsNothing);
    await tester.tap(find.byType(Switch));
    await tester.pump(const Duration(milliseconds: 100));
    expect(SmartHrAppLockController.enabled.value, isTrue);

    await tester.tap(find.text('Dark'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(SmartHrThemeController.mode.value, ThemeMode.dark);
  });
}
