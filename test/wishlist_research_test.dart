// The wishlist's research: the reading of a price (same cases as the
// connector), what is kept, the notices and the screens. Fictitious values.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:nexo/models/models.dart';
import 'package:nexo/providers/app_provider.dart';
import 'package:nexo/screens/wish_detail_screen.dart';
import 'package:nexo/services/budget_notices.dart';
import 'package:nexo/services/reminder_planner.dart';
import 'package:nexo/services/wish_research.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

WishPrice price(String id, DateTime date, int cents,
        {String store = 'Loja A', String note = ''}) =>
    WishPrice(id: id, date: date, store: store, price: cents, note: note);

void main() {
  setUpAll(() => initializeDateFormatting('pt_BR'));
  final today = DateTime(2026, 12, 17);

  test('shared cases with the connector', () {
    final data =
        jsonDecode(File('test/fixtures/wish_cases.json').readAsStringSync());
    for (final c in data['cases'] as List) {
      final r = WishReading.of(WishResearch.decode(jsonEncode(c['research'])),
          c['target'] as int, DateTime.parse(data['today'] as String));
      expect({
        'state': r.state.name,
        if (r.best != null) 'best': r.best!.total,
        if (r.lowest != null) 'lowest': r.lowest!.total,
        if (r.usual != null) 'usual': r.usual,
        if (r.daysLeft != null) 'days_left': r.daysLeft,
      }, c['expected'], reason: c['name'] as String);
    }
  });

  test('kept as text; the same store and day replace, the lowest never leaves',
      () {
    final r = WishResearch(deadline: today, must: 'microfone bom').record([
      price('a', today, 10000),
      price('b', today, 9000),
      price('c', today, 9500, note: 'azul'),
    ]);
    expect(r.prices.map((p) => p.id), ['b', 'c']);
    final again = WishResearch.decode(r.encode());
    expect(again.encode(), r.encode());
    expect(again.remove(['b']).prices.single.id, 'c');
    expect(const WishResearch().encode(), isNull);
    expect(WishResearch.decode('lixo').isEmpty, isTrue);
    expect(WishPrice.safeUrl('javascript:alert(1)'), '');
    expect(WishPrice.safeUrl('https://loja.exemplo/x'), isNotEmpty);

    var many = const WishResearch().record([price('low', today, 1)]);
    many = many.record([
      for (var i = 1; i <= 200; i++)
        price('$i', today.add(Duration(days: i)), 1000 + i)
    ]);
    expect(many.prices.length, WishResearch.maxPrices);
    expect(many.prices.first.id, 'low');
  });

  test('cards: when a purchase made today is paid, and from the next invoice',
      () {
    Account card(String id, int closing, int due, double balance) => Account(
        id: id,
        name: id,
        type: 'credit',
        balance: balance,
        currency: 'BRL',
        colorValue: 0,
        statementDay: closing,
        dueDay: due,
        creditLimit: 1000);
    final cards =
        WishCard.of([card('a', 20, 27, -900), card('b', 2, 9, 0)], today);
    expect(cards.map((c) => c.card.id), ['b', 'a']);
    expect(cards.first.dueToday, DateTime(2027, 1, 9));
    expect(cards.first.nextFrom, DateTime(2027, 1, 2));
    expect(cards.first.dueNext, DateTime(2027, 2, 9));
    expect([cards.first.fits(500), cards.last.fits(500)], [true, false]);
  });

  group('notices and screen', () {
    late AppProvider app;
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      app = AppProvider()..settings.currency = 'BRL';
    });
    WishlistItem wish(List<WishPrice> prices, {double target = 200}) =>
        WishlistItem(
            id: 'w',
            name: 'Fone Exemplo',
            targetPrice: target,
            priority: 'high',
            research: WishResearch(
                deadline: DateTime.now().add(const Duration(days: 10)),
                must: 'microfone bom',
                prices: prices));

    test('the target is told once; a lower price is told again', () async {
      final sent = <(String, String, String)>[];
      Future<void> check() => BudgetNotices.afterChange(app,
          send: (id, title, body, route) async =>
              sent.add((title, body, route)));
      final now = DateTime.now();
      app.wishlist = [
        wish([price('a', now, 21000)])
      ];
      await check();
      expect(sent, isEmpty);
      app.wishlist = [
        wish([price('a', now, 19000)])
      ];
      await check();
      await check();
      expect(sent.single.$1, 'Fone Exemplo chegou no preço alvo');
      expect(sent.single.$3, 'wishlist');
      app.wishlist = [
        wish([price('a', now, 19000), price('b', now, 18000, store: 'Loja B')])
      ];
      await check();
      expect(sent.length, 2);
      app.wishlist = [app.wishlist.single.copyWith(isPurchased: true)];
      expect(BudgetNotices.wishes(app, now, const ReminderStyle(names: true)),
          isEmpty);
    });

    test('the deadline warns 3 days before and on the day', () {
      final plans = ReminderPlanner.wishes(
          [wish(const [])], const ReminderStyle(names: true));
      expect(plans.map((p) => p.title),
          ['Fone Exemplo: faltam 3 dias', 'Fone Exemplo: o prazo é hoje']);
      expect(
          ReminderPlanner.wishes([wish(const []).copyWith(isPurchased: true)],
              const ReminderStyle()),
          isEmpty);
    });

    for (final width in [360.0, 1200.0]) {
      testWidgets('the item fits ${width.toInt()} wide with larger text',
          (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final now = DateTime.now();
        app.wishlist = [
          wish([
            price('a', now.subtract(const Duration(days: 20)), 25000),
            price('b', now, 21000, store: 'Loja Com Nome Comprido Exemplo'),
          ])
        ];
        app.accounts = [
          Account(
              id: 'c',
              name: 'Cartão Exemplo',
              type: 'credit',
              balance: 0,
              currency: 'BRL',
              colorValue: 0,
              statementDay: 2,
              dueDay: 9,
              creditLimit: 1000)
        ];
        await tester.pumpWidget(ChangeNotifierProvider.value(
            value: app,
            child: MaterialApp(
                builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: const TextScaler.linear(1.5)),
                    child: child!),
                home: WishDetailScreen(id: 'w', onEdit: (_, __) {}))));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
            find.textContaining('Precisa ter: microfone bom'), findsOneWidget);
        expect(find.text('Poucos preços'), findsOneWidget);
        await tester.tap(find.text('Registrar preço'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Salvar'));
        await tester.pumpAndSettle();
        expect(find.text('Diga em qual loja.'), findsOneWidget);
        expect(find.text('Informe o preço.'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
