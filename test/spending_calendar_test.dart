import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexo/widgets/nexo_ui.dart';

void main() {
  testWidgets('a long amount does not shrink the day number (narrow phone)',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final month = DateTime(2026, 12);
    DateTime? opened;
    await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
            child: Scaffold(
                body: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    child: NexoSpendingCalendar(
                        month: month,
                        daily: {
                          DateTime(2026, 12, 1): 1650,
                          DateTime(2026, 12, 2): 330.6,
                          DateTime(2026, 12, 3): 999.7,
                          DateTime(2026, 12, 4): 12480,
                        },
                        onDay: (day) => opened = day))))));
    expect(tester.takeException(), isNull);
    expect(find.text('1,7 mil'), findsOneWidget);
    expect(find.text('331'), findsOneWidget);
    expect(find.text('1,0 mil'), findsOneWidget);
    expect(find.text('12 mil'), findsOneWidget);
    // getRect counts the shrinking done by the FittedBox.
    expect(tester.getRect(find.text('1')).height,
        tester.getRect(find.text('6')).height);
    await tester.tap(find.text('1,7 mil'));
    expect(opened, DateTime(2026, 12, 1));
  });
}
