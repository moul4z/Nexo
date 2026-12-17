import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexo/services/pluggy_inbox.dart';
import 'package:nexo/investments/investment_models.dart';
import 'package:nexo/database/db_helper.dart';
import 'package:nexo/investments/investment_repository.dart';
import 'package:nexo/models/models.dart';
import 'package:nexo/providers/app_provider.dart';
import 'package:nexo/screens/balance_check_screen.dart';
import 'package:nexo/screens/bank_positions_screen.dart';
import 'package:nexo/screens/card_invoice_screen.dart';
import 'package:nexo/screens/import_rules_screen.dart';
import 'package:nexo/screens/main_shell.dart';
import 'package:nexo/screens/transaction_search_screen.dart';

import 'support/bank_positions_fake.dart';
import 'support/every_screen.dart';

/// Every screen opens with data on the narrowest phone with large text and on
/// a wide window, without an overflow or an error.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppProvider app;
  setUpAll(() async {
    for (final name in ['home_widget', 'nexo/app_widget']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(name), (_) async => true);
    }
    await prepareDemo();
  });
  tearDownAll(DBHelper.close);

  final all = <String, Widget Function(AppProvider)>{
    for (final e in tabs.entries)
      e.value: (a) {
        a.tabIndexNotifier.value = e.key;
        return const MainShell();
      },
    ...everyScreen,
  };

  Future<void> view(
      WidgetTester tester, Size size, TargetPlatform platform) async {
    debugDefaultTargetPlatformOverride = platform;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 12));
    debugDefaultTargetPlatformOverride = null;
  }

  for (final (where, size, text, platform) in const [
    ('320 wide, large text', Size(320, 2600), 1.3, TargetPlatform.android),
    ('1400 wide', Size(1400, 900), 1.0, TargetPlatform.windows),
  ]) {
    for (final s in all.entries) {
      testWidgets('${s.key}: $where', (tester) async {
        await view(tester, size, platform);
        app = (await tester.runAsync(savedApp))!;
        await tester.pumpWidget(host(app, s.value(app), text: text));
        await settle(tester, 8);
        expect(tester.takeException(), isNull);
        await leave(tester);
      });
    }
  }

  testWidgets('a rule offers to change the old entries, with undo',
      (tester) async {
    await view(tester, const Size(412, 1400), TargetPlatform.android);
    app = (await tester.runAsync(savedApp))!;
    final old = app.transactions.firstWhere((t) => t.description == 'Livraria');
    final health = app.categories.firstWhere((c) => c.name == 'Saúde');
    expect(old.categoryId, isNot(health.id));
    await tester.pumpWidget(host(app, const ImportRulesScreen()));
    await settle(tester);
    await tester.tap(find.byTooltip('Nova regra'));
    await settle(tester);
    await tester.enterText(
        find.widgetWithText(TextField, 'Descrição contém'), 'livrária');
    await tester.tap(find.byType(DropdownButtonFormField<String>).last);
    await settle(tester);
    await tester.tap(find.text('Saúde').last);
    await settle(tester);
    await tester.tap(find.text('Salvar'));
    await settle(tester, 20);
    expect(find.textContaining('1 lançamento tem'), findsOneWidget);
    await tester.tap(find.text('Mudar'));
    await settle(tester, 20);
    String category() =>
        app.transactions.firstWhere((t) => t.id == old.id).categoryId;
    expect(category(), health.id);
    await tester.tap(find.text('Desfazer'));
    await settle(tester, 20);
    expect(category(), old.categoryId);
    await leave(tester);
  });

  testWidgets('two entries picked in the statement change category together',
      (tester) async {
    await view(tester, const Size(412, 2600), TargetPlatform.android);
    app = (await tester.runAsync(savedApp))!;
    await tester.pumpWidget(host(app, const TransactionSearchScreen()));
    await settle(tester);
    await tester.longPress(find.text('Livraria'));
    await settle(tester, 4);
    await tester.tap(find.text('Cinema'));
    await settle(tester, 4);
    await tester.tap(find.byTooltip('Mudar categoria'));
    await settle(tester);
    await tester.tap(find.text('Saúde').last);
    await settle(tester, 20);
    final health = app.categories.firstWhere((c) => c.name == 'Saúde').id;
    // A busy machine takes longer to write.
    for (var i = 0;
        i < 30 &&
            app.transactions.where((t) => t.categoryId == health).length < 2;
        i++) {
      await settle(tester);
    }
    for (final name in ['Livraria', 'Cinema']) {
      expect(
          app.transactions.firstWhere((t) => t.description == name).categoryId,
          health);
    }
    await leave(tester);
  });

  testWidgets('a long press passes a purchase to the next invoice',
      (tester) async {
    await view(tester, const Size(412, 2600), TargetPlatform.android);
    app = (await tester.runAsync(savedApp))!;
    final before =
        app.transactions.firstWhere((t) => t.description == 'Livraria');
    final balance = app.accountById('card')!.balance;
    await tester.pumpWidget(host(app, const CardInvoiceScreen(cardId: 'card')));
    await settle(tester);
    await tester.longPress(find.text('Livraria'));
    await settle(tester);
    await tester.tap(find.text('Passar para a próxima fatura'));
    AppTransaction saved() =>
        app.transactions.firstWhere((t) => t.id == before.id);
    // A busy machine takes longer to write.
    for (var i = 0; i < 30 && saved().date == before.date; i++) {
      await settle(tester);
    }
    await settle(tester);
    final after = saved();
    expect(after.date.isAfter(before.date), isTrue);
    expect(after.amount, before.amount);
    expect(app.accountById('card')!.balance, balance);
    expect(find.text('Livraria'), findsNothing);
    await leave(tester);
  });

  testWidgets('a checked account warns about a change before that day',
      (tester) async {
    await view(tester, const Size(412, 900), TargetPlatform.android);
    app = (await tester.runAsync(savedApp))!;
    final now = DateTime.now();
    await tester.runAsync(() => app.markAccountsChecked({'main': now}));
    AppTransaction on(DateTime day) => app.transactions
        .firstWhere((t) => t.accountId == 'main')
        .copyWith(date: day);
    expect(
        app.checkedAgain(on(now.subtract(const Duration(days: 3)))), isNotNull);
    expect(app.checkedAgain(on(now.add(const Duration(days: 2)))), isNull);
    // Without the bank, the check screen says how to connect.
    await tester.pumpWidget(host(app, const BalanceCheckScreen()));
    await settle(tester);
    expect(find.text('Sincronizar dispositivos'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a sale of the broker is registered once, or left out',
      (tester) async {
    await view(tester, const Size(412, 2400), TargetPlatform.android);
    app = (await tester.runAsync(savedApp))!;
    final source = samplePositions();
    Future<InvestmentPosition> demo() async =>
        (await InvestmentRepository().load())
            .firstWhere((p) => p.investment.ticker == 'DEMO3');
    final before = (await tester.runAsync(demo))!.quantity;
    await tester.pumpWidget(host(app, BankPositionsScreen(source: source)));
    await settle(tester);
    expect(find.text('Venda de 3 DEMO3'), findsOneWidget);
    expect(find.textContaining('nota 1234'), findsOneWidget);
    expect(find.text('Provento de DEMO3'), findsOneWidget);
    expect((await tester.runAsync(PluggyInbox.missingTrades)), 2);

    // The form comes filled in; the account is the person's choice.
    await tester.tap(find.text('Conferir e registrar').first);
    await settle(tester);
    expect(find.widgetWithText(TextField, '98,95'), findsOneWidget);
    await tester.tap(find.text('Salvar'));
    await settle(tester);
    expect(find.textContaining('Escolha a conta movimentada'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('investment-cash-account')));
    await settle(tester);
    await tester.tap(find.text('Não movimentar conta (já registrado)').last);
    await settle(tester);
    await tester.tap(find.text('Salvar'));
    await settle(tester, 8);
    expect((await tester.runAsync(demo))!.quantity, before - 3000000);
    expect(find.text('Venda de 3 DEMO3'), findsNothing);

    await tester.tap(find.text('Deixar de fora'));
    await settle(tester);
    expect(find.text('Provento de DEMO3'), findsNothing);
    expect(source.ignored, {'p1'});
    await tester.tap(find.textContaining('Ver 1 movimento'));
    await settle(tester);
    await tester.tap(find.text('Voltar a mostrar'));
    await settle(tester);
    expect(source.ignored, isEmpty);
    await leave(tester);
  });

  testWidgets('a bank position is brought once and changes no account',
      (tester) async {
    await view(tester, const Size(412, 1600), TargetPlatform.android);
    app = (await tester.runAsync(savedApp))!;
    final source = samplePositions();
    Future<List<Object?>> saved() async => [
          for (final a in await (await DBHelper.database)
              .query('accounts', orderBy: 'id'))
            a['balance']
        ];
    final balances = await tester.runAsync(saved);
    final repository = InvestmentRepository();
    final before = (await tester.runAsync(repository.load))!.length;
    await tester.pumpWidget(host(app, BankPositionsScreen(source: source)));
    await settle(tester);
    expect(find.text('Trazer para o Nexo'), findsNWidgets(2));
    expect(find.text('Caixinha'), findsNothing);

    // Cancelled: nothing happens.
    await tester.tap(find.text('Trazer para o Nexo').last);
    await settle(tester);
    await tester.tap(find.text('Cancelar'));
    await settle(tester);
    expect((await tester.runAsync(repository.load))!.length, before);

    await tester.tap(find.text('Trazer para o Nexo').last);
    await settle(tester);
    await tester.tap(find.text('Trazer'));
    await settle(tester, 8);
    final after = (await tester.runAsync(repository.load))!;
    expect(after.length, before + 1);
    final brought = after.firstWhere((p) =>
        p.investment.id ==
        source.rows.firstWhere((r) => r.id == 'fund').nexoInvestmentId);
    expect((brought.value, brought.operations.single.cashAccountId),
        (54321, null));
    expect(find.text('Bate com o banco'), findsOneWidget);

    // The decision was lost on the way: bringing it again reuses the same.
    await source.decidePosition('fund');
    await tester.tap(find.byTooltip('Atualizar'));
    await settle(tester);
    await tester.tap(find.text('Trazer para o Nexo').last);
    await settle(tester);
    await tester.tap(find.text('Trazer'));
    await settle(tester, 8);
    expect((await tester.runAsync(repository.load))!.length, before + 1);

    await tester.tap(find.text('Não acompanhar').first);
    await settle(tester);
    expect(find.text('Trazer para o Nexo'), findsNothing);
    await tester.tap(find.textContaining('posições que não acompanho'));
    await settle(tester);
    expect(find.text('Caixinha'), findsOneWidget);
    expect(await tester.runAsync(saved), balances);
    await leave(tester);
  });
}
