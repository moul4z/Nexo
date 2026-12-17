import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:nexo/database/db_helper.dart';
import 'package:nexo/investments/cdi_benchmark.dart';
import 'package:nexo/investments/investment_models.dart';
import 'package:nexo/investments/investment_repository.dart';
import 'package:nexo/l10n/app_localizations.dart';
import 'package:nexo/models/models.dart';
import 'package:nexo/providers/app_provider.dart';
import 'package:nexo/screens/investments_screen.dart';
import 'package:nexo/screens/recurring_detail_screen.dart';
import 'package:nexo/screens/recurring_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 1.20 on a small phone with larger text: the pay in another currency, "só a
/// próxima" and the fixed income that earns every day. Fictitious data.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await initializeDateFormatting('pt_BR');
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactory.setDatabasesPath(
        (await Directory.systemTemp.createTemp('nexo-120-ui-')).path);
    await DBHelper.database;
    CdiSource.instance = () => CdiSource(
        clientFactory: () => MockClient((_) async => http.Response(
            '[{"data":"01/10/2026","valor":"0.05"},{"data":"02/10/2026","valor":"0.05"}]',
            200)));
  });
  tearDownAll(() async {
    CdiSource.instance = CdiSource.new;
    await DBHelper.close();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)));
    }
    await tester.pumpAndSettle();
  }

  Future<AppProvider> mount(WidgetTester tester, Widget home,
      {List<RecurringPayment> recurring = const []}) async {
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final app = AppProvider();
    app.settings.currency = 'BRL';
    app.accounts = [
      Account(
          id: 'a',
          name: 'Banco principal',
          type: 'bank',
          balance: 3500,
          currency: 'BRL',
          colorValue: 0xff6750a4)
    ];
    app.categories = [
      AppCategory(
          id: 'salary', name: 'Salário', type: 'income', colorValue: 0xff228833)
    ];
    app.recurring = recurring;
    await tester.pumpWidget(ChangeNotifierProvider.value(
        value: app,
        child: MaterialApp(
            locale: const Locale('pt'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (ctx, child) => MediaQuery(
                data: MediaQuery.of(ctx)
                    .copyWith(textScaler: const TextScaler.linear(1.2)),
                child: child!),
            home: home)));
    await settle(tester);
    return app;
  }

  RecurringPayment pay() => RecurringPayment(
      id: 'pay',
      name: 'Contrato de fora',
      paymentType: 'income',
      accountId: 'a',
      categoryId: 'salary',
      amount: 4990,
      freqVal: 1,
      freqUnit: 'months',
      startDate: DateTime(2026, 10, 30),
      nextDate: DateTime(2026, 10, 30),
      foreign: const ForeignIncome(
          amount: 1000, rate: 5, fee: .2, thenFee: .6, thenAt: 4));

  testWidgets('the month tab and the form of a pay in dollars', (tester) async {
    await mount(tester, const RecurringScreen(), recurring: [pay()]);
    expect(find.text('Mês'), findsOneWidget);
    final Object? e = tester.takeException();
    if (e is FlutterError) debugPrint(e.toStringDeep());
    expect(e, isNull);
    openRecurringSheet(tester.element(find.byType(RecurringScreen)),
        existing: pay());
    await settle(tester);
    for (var i = 0; i < 12; i++) {
      if (find.textContaining('Chega na conta').evaluate().isNotEmpty) break;
      await tester.drag(find.byType(ListView).last, const Offset(0, -150));
      await settle(tester);
    }
    await settle(tester);
    expect(find.textContaining('4.990,00'), findsWidgets);
    expect(find.textContaining('Com a taxa nova'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('only the next one: the dialog and what it keeps',
      (tester) async {
    // The reminders of the phone need a plugin the tests do not have.
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final r = pay();
    await tester.runAsync(() async =>
        (await DBHelper.database).insert('recurring_payments', r.toMap()));
    await mount(tester, RecurringDetailScreen(recurring: r, fmt: (v) => '$v'),
        recurring: [r]);
    await tester.scrollUntilVisible(find.text('Mudar só a próxima'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text('Mudar só a próxima'));
    await settle(tester);
    await tester.tap(find.text('Mudar só a próxima'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    await tester.enterText(find.byType(TextField).last, '4800');
    await tester.tap(find.text('Salvar'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    final row = (await tester.runAsync(() async => (await DBHelper.database)
            .query('recurring_payments', where: "id = 'pay'")))!
        .single;
    expect(row['override_json'], '{"amount":4800.0}');
    expect(row['amount'], 4990);
    debugDefaultTargetPlatformOverride = null;
    // The snack bar leaves by itself.
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  testWidgets('fixed income: the form and the value of today', (tester) async {
    final repo = InvestmentRepository();
    await tester.runAsync(() => repo.create(
        Investment(
            id: 'cdb',
            name: 'CDB de demonstração',
            assetClass: 'Renda fixa',
            priceMicros: investmentScale,
            priceAt: DateTime(2026, 10, 1),
            earns: const FixedYield(index: 'cdi', rate: 102)),
        InvestmentOperation(
            id: 'op',
            investmentId: 'cdb',
            kind: 'opening',
            quantity: 1000 * investmentScale,
            cents: 100000,
            date: DateTime(2026, 10, 1),
            createdAt: DateTime(2026, 10, 1))));
    await mount(tester, const InvestmentsScreen());
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Adicionar investimento'));
    await settle(tester);
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await settle(tester);
    await tester.tap(find.text('Renda fixa').last);
    await settle(tester);
    await tester.ensureVisible(find.text('Eu informo o valor'));
    await tester.tap(find.text('Eu informo o valor'));
    await settle(tester);
    await tester.tap(find.text('% do CDI').last);
    await settle(tester);
    expect(find.text('Quantidade (opcional)'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Cancelar'));
    await tester.tap(find.text('Cancelar'));
    await settle(tester);
    await tester.scrollUntilVisible(find.text('CDB de demonstração').first, 200,
        scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text('CDB de demonstração').first);
    await settle(tester);
    await tester.tap(find.text('CDB de demonstração').first);
    await settle(tester);
    expect(find.text('Rende 102% do CDI'), findsOneWidget);
    expect(find.text('Líquido se resgatar hoje'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
