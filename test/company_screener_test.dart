// Listed companies by their public numbers: the same invented case as the
// connector, the files of the B3 and of the CVM, and the screen.
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:nexo/investments/company_screener.dart';
import 'package:nexo/providers/app_provider.dart';
import 'package:nexo/screens/companies_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() => initializeDateFormatting('pt_BR'));
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final d =
      jsonDecode(File('test/fixtures/companies_cases.json').readAsStringSync())
          as Map<String, dynamic>;
  final companies = [
    for (final c in d['companies'] as List)
      Company.fromJson((c as Map).cast<String, dynamic>())
  ];
  final closing = <String, Map<String, (double, double)>>{
    for (final e in (d['closing'] as Map<String, dynamic>).entries)
      e.key: {
        for (final p in (e.value as Map<String, dynamic>).entries)
          p.key: (
            ((p.value as List)[0] as num).toDouble(),
            ((p.value as List)[1] as num).toDouble()
          )
      }
  };

  test('shared case with the connector', () {
    num? four(double? v) =>
        v == null ? null : double.parse(v.toStringAsFixed(4));
    final read = [for (final c in companies) CompanyReading.of(c, closing)];
    expect([
      for (final r in read)
        r == null
            ? null
            : {
                'ticker': r.ticker,
                'traded': r.traded,
                'value': four(r.value),
                'pl': four(r.pl),
                'pvp': four(r.pvp),
                'roe': four(r.roe),
                'margin': four(r.margin),
                'debt_ebit': four(r.debtEbit),
                'dividend_yield': four(r.dividendYield),
                'growth': four(r.growth),
                'good_years': r.goodYears,
                'warnings': r.warnings(DateTime.parse(d['today'] as String)),
              }
    ], d['readings']);
    final ok = read.whereType<CompanyReading>().toList();
    expect({
      for (final l in CompanyLens.values)
        l.name: [
          for (final r in screenCompanies(ok, l, minTraded: 1e6)) r.ticker
        ]
    }, d['screens']);
  });

  // A line of the B3 file: columns 3-10 day, 11-12 BDI, 13-24 ticker,
  // 109-121 last price, 171-188 traded.
  String line(String ticker, int cents, int traded, {String bdi = '02'}) {
    final b = StringBuffer('0120261216$bdi${ticker.padRight(12)}');
    b.write(' ' * (108 - b.length));
    b.write('$cents'.padLeft(13, '0'));
    b.write(' ' * (170 - b.length));
    b.write('$traded'.padLeft(18, '0'));
    return b.toString().padRight(245);
  }

  test('the price file: only the standard lot of the companies asked for', () {
    final text = [
      '00COTAHIST.2026BOVESPA 20261216'.padRight(245),
      line('AAAA3', 2050, 500000000),
      line('AAAA3F', 2051, 100),
      line('AAAA11', 100, 100, bdi: '12'),
      line('ZZZZ3', 100, 100),
      line('AAAA4', 0, 100),
      '01',
    ].join('\r\n');
    final (day, found) = parseClosing(text, {'AAAA'})!;
    expect(day, DateTime(2026, 12, 16));
    expect(found, {
      'AAAA': {'3': (20.5, 5000000.0)}
    });
    expect(parseClosing('página de erro', {'AAAA'}), isNull);
  });

  test('the file that comes with the app has every field', () {
    final raw = jsonDecode(File('assets/data/empresas.json').readAsStringSync())
        as Map<String, dynamic>;
    final all = [
      for (final c in raw['companies'] as List)
        Company.fromJson((c as Map).cast<String, dynamic>())
    ];
    expect(all.length, greaterThan(250));
    expect(all.map((c) => c.root).toSet().length, all.length);
    for (final c in all) {
      expect(c.on + c.pn, greaterThan(0), reason: c.name);
      expect(
          c.lastYear - c.firstYear + 1, greaterThanOrEqualTo(c.profits.length),
          reason: c.name);
    }
  });

  final zip = ZipEncoder().encode(Archive()
    ..addFile(() {
      final bytes = latin1.encode([
        for (final e in closing.entries)
          for (final p in e.value.entries)
            line('${e.key}${p.key}', (p.value.$1 * 100).round(),
                (p.value.$2 * 100).round())
      ].join('\r\n'));
      return ArchiveFile('COTAHIST.TXT', bytes.length, bytes);
    }()))!;
  final bundled =
      jsonEncode({'built': '2026-12-16', 'companies': d['companies']});

  test('reads once a day, walks back over days without a file, keeps offline',
      () async {
    final asked = <String>[];
    CompanySource source({bool offline = false, DateTime? now}) =>
        CompanySource(
            now: () => now ?? DateTime(2026, 12, 20, 10), // Sunday.
            bundled: () async => bundled,
            clientFactory: () => MockClient((r) async {
                  if (offline) throw http.ClientException('offline');
                  asked.add(r.url.pathSegments.last);
                  return r.url.path.contains('16122026')
                      ? http.Response.bytes(zip, 200)
                      : http.Response('<html>', 200);
                }));
    final m = (await source().read())!;
    expect(asked, [
      'COTAHIST_D18122026.ZIP',
      'COTAHIST_D17122026.ZIP',
      'COTAHIST_D16122026.ZIP'
    ]);
    expect(m.priceDay, DateTime(2026, 12, 16));
    expect(m.companies.length, 7);
    await source().read();
    expect(asked.length, 3, reason: 'once a day');
    final later = DateTime(2026, 12, 21, 10);
    expect(
        (await source(offline: true, now: later).read())!.companies.length, 7,
        reason: 'the last prices stay');
    SharedPreferences.setMockInitialValues({});
    expect(await source(offline: true).read(), isNull);
  });

  testWidgets('screen: criteria, search and what each number means',
      (tester) async {
    tester.view.physicalSize = const Size(360, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final source = CompanySource(
        now: () => DateTime(2026, 12, 17, 10),
        bundled: () async => bundled,
        clientFactory: () => MockClient((r) async =>
            r.url.path.contains('16122026')
                ? http.Response.bytes(zip, 200)
                : http.Response('', 404)));
    await tester.pumpWidget(ChangeNotifierProvider(
        create: (_) => AppProvider(),
        child: MaterialApp(home: CompaniesScreen(source: source))));
    await tester.pumpAndSettle();
    expect(find.text('4 empresas'), findsOneWidget);
    expect(find.text('CCCC3'), findsOneWidget);
    await tester.ensureVisible(find.text('Dividendos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dividendos'));
    await tester.pumpAndSettle();
    expect(find.text('1 empresa'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'cccc');
    await tester.pumpAndSettle();
    await tester.tap(find.text('CCCC3'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Lucro bem acima do costume'), findsOneWidget);
    expect(find.text('Preço sobre lucro (P/L)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
