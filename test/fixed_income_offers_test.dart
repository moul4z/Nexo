// Fixed income side by side: the same cases as the connector, the file of
// the Treasury and the screen. Example rates.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:nexo/investments/fixed_income_offers.dart';
import 'package:nexo/providers/app_provider.dart';
import 'package:nexo/screens/compare_fixed_income_screen.dart';
import 'package:nexo/services/market_indices.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _br(DateTime d) => '${'${d.day}'.padLeft(2, '0')}/'
    '${'${d.month}'.padLeft(2, '0')}/${d.year}';

void main() {
  setUpAll(() => initializeDateFormatting('pt_BR'));
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('shared cases with the connector', () {
    final d =
        jsonDecode(File('test/fixtures/offers_cases.json').readAsStringSync());
    final market = MarketRates(
        cdi: (d['market']['cdi'] as num).toDouble(),
        ipca: (d['market']['ipca'] as num).toDouble());
    for (final c in d['cases'] as List) {
      final r = OfferResult.of(
          FixedOffer.fromJson((c['offer'] as Map).cast<String, dynamic>()),
          cents: c['cents'] as int,
          days: c['days'] as int,
          market: market,
          today: DateTime.parse(c['today'] as String));
      expect({
        'gross': r.gross,
        'taxes': r.taxes,
        'fee': r.fee,
        'net': r.net,
        'net_year': double.parse(r.netYear.toStringAsFixed(4)),
        'cdb_equivalent': double.parse(r.cdbEquivalent.toStringAsFixed(4)),
        'before_maturity': r.beforeMaturity,
        'after_maturity': r.afterMaturity,
      }, c['expected'], reason: c['name'] as String);
    }
  });

  final today = DateTime.now();
  final next = today.year + 3;
  String csv(DateTime day) => 'Tipo;V;B;C;V;PC;PV;PB\r\n'
      'Tesouro Selic;01/03/$next;${_br(day)};0,05;0,06;1;1;1\r\n'
      'Tesouro Renda+ Aposentadoria Extra;15/12/2084;${_br(day)};7,22;7,34;1;1;1\r\n'
      'Tesouro Prefixado;01/01/$next;${_br(day)};13,50;13,60;1;1;1\r\n'
      'Tesouro Prefixado;01/01/$next;01/01/2020;9,50;13,60;1;1;1\r\nTesouro Pre';

  test('the Treasury: asks only for the beginning, keeps the last day',
      () async {
    var calls = 0;
    TreasuryRates rates(DateTime day) => TreasuryRates(
        clientFactory: () => MockClient((r) async {
              calls++;
              expect(r.headers['Range'], 'bytes=0-16383');
              return http.Response(csv(day), 206);
            }));
    final (day, bonds) =
        (await rates(today.subtract(const Duration(days: 1))).read())!;
    expect(day.day, today.subtract(const Duration(days: 1)).day);
    expect(bonds.map((b) => b.terms), ['13,5% ao ano', 'Selic + 0,05%']);
    await rates(today).read();
    expect(calls, 1, reason: 'once a day');

    SharedPreferences.setMockInitialValues({});
    expect(await rates(DateTime(2020)).read(), isNull, reason: 'old rows');
    final failing = TreasuryRates(
        clientFactory: () => MockClient((_) async => http.Response('', 500)));
    expect(await failing.read(), isNull);
  });

  testWidgets('screen: ranks, filters and takes an offer', (tester) async {
    tester.view.physicalSize = const Size(360, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final indices = MarketIndices(
        clientFactory: () => MockClient((r) async => r.url.host
                .startsWith('olinda')
            ? http.Response('{"value": [{"cotacaoVenda": 5}]}', 200)
            : http.Response(
                '[{"valor": "${r.url.path.contains('433') ? '0.4' : '13.65'}"}]',
                200)));
    final treasury = TreasuryRates(
        clientFactory: () => MockClient((_) async =>
            http.Response(csv(today.subtract(const Duration(days: 1))), 206)));
    final app = AppProvider()..settings.currency = 'BRL';
    await tester.pumpWidget(ChangeNotifierProvider.value(
        value: app,
        child: MaterialApp(
            home: CompareFixedIncomeScreen(
                indices: indices, treasury: treasury))));
    await tester.pumpAndSettle();
    expect(find.text('Tesouro Selic $next'), findsOneWidget);
    expect(find.text('Tesouro Prefixado $next'), findsOneWidget);
    await tester.tap(find.text('Oferta do banco'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Comparar'));
    await tester.pumpAndSettle();
    expect(find.text('Digite o % do CDI, como 102.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Taxa'), '110');
    await tester.tap(find.text('Comparar'));
    await tester.pumpAndSettle();
    expect(find.text('CDB, RDB ou caixinha'), findsOneWidget);
    expect(
        find.textContaining('Igual a um CDB de 110% do CDI'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Excluir oferta'));
    await tester.pumpAndSettle();
    expect(find.text('CDB, RDB ou caixinha'), findsNothing);
  });
}
