import 'dart:convert';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Public numbers of a listed company (CVM), summed up by
/// tool/build_companies.py. Amounts in thousands of reais.
class Company {
  const Company(
      {required this.name,
      required this.sector,
      required this.root,
      required this.day,
      required this.on,
      required this.pn,
      required this.profit,
      required this.equity,
      required this.firstYear,
      required this.lastYear,
      required this.revenues,
      required this.profits,
      this.revenue,
      this.ebit,
      this.netDebt,
      this.dividends});
  final String name, sector, root;

  /// The balance sheet the numbers go up to; flows are of 12 months.
  final DateTime day;
  final int on, pn, profit, equity, firstYear, lastYear;
  final int? revenue, ebit, netDebt, dividends;
  final List<int?> revenues, profits;

  static Company fromJson(Map<String, dynamic> j) => Company(
      name: j['name'] as String,
      sector: j['sector'] as String,
      root: j['root'] as String,
      day: DateTime.parse(j['day'] as String),
      on: j['on'] as int,
      pn: j['pn'] as int,
      revenue: j['revenue'] as int?,
      ebit: j['ebit'] as int?,
      profit: j['profit'] as int,
      equity: j['equity'] as int,
      netDebt: j['net_debt'] as int?,
      dividends: j['dividends'] as int?,
      firstYear: (j['years'] as List).first as int,
      lastYear: (j['years'] as List).last as int,
      revenues: (j['revenues'] as List).cast<int?>(),
      profits: (j['profits'] as List).cast<int?>());
}

/// Root of the ticker, then its number: price and what was traded that day.
typedef Closing = Map<String, Map<String, (double, double)>>;

/// A company at the closing price. The same rule as `readCompany` in
/// supabase/functions/nexo-mcp/companies.ts;
/// test/fixtures/companies_cases.json pins both.
class CompanyReading {
  const CompanyReading._(this.company,
      {required this.ticker,
      required this.price,
      required this.traded,
      required this.value,
      required this.pl,
      required this.pvp,
      required this.roe,
      required this.margin,
      required this.debtEbit,
      required this.dividendYield,
      required this.growth,
      required this.goodYears,
      required this.toldYears});
  final Company company;
  final String ticker;
  final double price, traded;

  /// Market value, in thousands of reais as the balance sheets.
  final double value;
  final double? pl, pvp, roe, margin, debtEbit, dividendYield, growth;
  final int goodYears, toldYears;

  static double? _ratio(num? a, num? b) =>
      a == null || b == null || b <= 0 ? null : a / b;

  /// Null without a price, or when the numbers cannot belong together (a
  /// grouping of shares after the balance sheet makes the value absurd).
  static CompanyReading? of(Company c, Closing closing) {
    final prices = closing[c.root] ?? const {};
    String? liquid(List<String> kinds) {
      final have = kinds.where(prices.containsKey).toList()
        ..sort((a, b) {
          final d = prices[b]!.$2.compareTo(prices[a]!.$2);
          return d != 0 ? d : int.parse(a).compareTo(int.parse(b));
        });
      return have.firstOrNull;
    }

    const preferred = ['4', '5', '6', '7', '8'];
    final on = prices['3']?.$1, pn = prices[liquid(preferred)]?.$1;
    final shown = liquid(const ['3', ...preferred, '11']);
    if (shown == null || (on == null && pn == null)) return null;
    final value = (c.on * (on ?? pn!) + c.pn * (pn ?? on!)) / 1000;
    if (value <= 0 || (c.equity > 0 && value / c.equity < .02)) return null;
    final told = c.profits.whereType<int>();
    final first = c.revenues.first ?? 0, last = c.revenues.last ?? 0;
    final span = c.lastYear - c.firstYear;
    return CompanyReading._(c,
        ticker: '${c.root}$shown',
        price: prices[shown]!.$1,
        traded: prices.values.fold(0, (s, p) => s + p.$2),
        value: value,
        pl: _ratio(value, c.profit),
        pvp: _ratio(value, c.equity),
        roe: _ratio(c.profit, c.equity),
        margin: _ratio(c.profit, c.revenue),
        debtEbit: _ratio(c.netDebt, c.ebit),
        dividendYield: _ratio(c.dividends, value),
        growth: span > 0 && first > 0 && last > 0
            ? math.pow(last / first, 1 / span).toDouble() - 1
            : null,
        goodYears: told.where((p) => p > 0).length,
        toldYears: told.length);
  }

  /// What makes a number look better (or worse) than it is.
  List<String> warnings(DateTime today) {
    final c = company, told = c.profits.whereType<int>().toList();
    final usual =
        told.isEmpty ? 0.0 : told.fold(0, (s, p) => s + p) / told.length;
    return [
      if (c.profit <= 0) 'Prejuízo nos últimos 12 meses.',
      if (c.profit > 0 &&
          told.length >= 3 &&
          (usual <= 0 || c.profit > 2 * usual))
        'Lucro bem acima do costume: pode ser um ganho único, e o P/L fica baixo sem a empresa estar barata.',
      if (c.profit > 0 && usual > 0 && c.profit < usual / 2)
        'Lucro menos da metade do costume.',
      if ((dividendYield ?? 0) > .15)
        'Dividendo fora do comum: costuma ser um pagamento único.',
      if (c.equity <= 0) 'Deve mais do que tem (patrimônio negativo).',
      if (traded < 1e6)
        'Negocia menos de R\$ 1 milhão por dia: pode ser difícil vender.',
      if (today.difference(c.day).inDays > 200) 'Balanço com mais de 6 meses.',
    ];
  }

  /// Profit in each of the last five years and in the last 12 months.
  bool get steady =>
      toldYears >= 5 && goodYears == toldYears && company.profit > 0;

  /// Owes less than what belongs to its owners (unknown for a bank, whose
  /// debt is its raw material).
  bool get light =>
      company.equity > 0 &&
      (company.netDebt == null || company.netDebt! <= company.equity);
}

/// Known ways to look for a company, each with the author of the criterion.
enum CompanyLens {
  all('Todas', 'Todas as empresas com preço e balanço, das mais negociadas.'),
  graham('Preço baixo',
      'Critérios de Benjamin Graham: P/L até 15, P/L × P/VP até 22,5, lucro nos 5 anos e dívida líquida menor que o patrimônio.'),
  magic('Fórmula mágica',
      'De Joel Greenblatt: junta quem lucra mais sobre o valor da empresa e quem lucra mais sobre o capital que usa. Sem bancos, seguradoras e energia elétrica.'),
  dividends('Dividendos',
      'Critérios de Décio Bazin: pagou 6% ou mais do preço em 12 meses, lucro nos 5 anos e dívida líquida menor que o patrimônio.'),
  quality('Lucrativas',
      'Retorno sobre o patrimônio de 15% ou mais, margem de 10% ou mais, lucro nos 5 anos e dívida líquida de até 2 anos de lucro operacional.');

  const CompanyLens(this.label, this.what);
  final String label, what;
}

String _plain(String s) {
  const from = 'áàâãäéèêëíìîïóòôõöúùûüç', to = 'aaaaaeeeeiiiiooooouuuuc';
  return s.toLowerCase().split('').map((c) {
    final i = from.indexOf(c);
    return i < 0 ? c : to[i];
  }).join();
}

final _regulated = RegExp('banco|financeir|segurad|energia|bolsas|credito');

/// The companies of a lens, best of its own criterion first. [minTraded] in
/// reais a day: what hardly trades is hard to sell. `screen` in
/// companies.ts is the same.
List<CompanyReading> screenCompanies(List<CompanyReading> all, CompanyLens lens,
    {double minTraded = 0}) {
  final list = all.where((r) => r.traded >= minTraded).toList();
  List<CompanyReading> sorted(
          Iterable<CompanyReading> rows, double Function(CompanyReading) by) =>
      rows.toList()
        ..sort((a, b) {
          final d = by(a).compareTo(by(b));
          return d != 0 ? d : a.ticker.compareTo(b.ticker);
        });
  switch (lens) {
    case CompanyLens.all:
      return sorted(list, (r) => -r.traded);
    case CompanyLens.graham:
      return sorted(
          list.where((r) =>
              r.steady &&
              r.light &&
              r.pl != null &&
              r.pvp != null &&
              r.pl! <= 15 &&
              r.pl! * r.pvp! <= 22.5),
          (r) => r.pl! * r.pvp!);
    case CompanyLens.dividends:
      return sorted(
          list.where(
              (r) => r.steady && r.light && (r.dividendYield ?? 0) >= .06),
          (r) => -r.dividendYield!);
    case CompanyLens.quality:
      return sorted(
          list.where((r) =>
              r.steady &&
              r.company.netDebt != null &&
              (r.roe ?? 0) >= .15 &&
              (r.margin ?? 0) >= .1 &&
              r.debtEbit != null &&
              r.debtEbit! <= 2),
          (r) => -r.roe!);
    case CompanyLens.magic:
      final able = list.where((r) {
        final c = r.company, debt = c.netDebt;
        return (c.ebit ?? 0) > 0 &&
            debt != null &&
            r.value + debt > 0 &&
            c.equity + debt > 0 &&
            !_regulated.hasMatch(_plain(c.sector));
      }).toList();
      Map<String, int> place(double Function(CompanyReading) of) => {
            for (final (i, r) in sorted(able, (r) => -of(r)).indexed)
              r.ticker: i
          };
      final cheap =
          place((r) => r.company.ebit! / (r.value + r.company.netDebt!));
      final good = place(
          (r) => r.company.ebit! / (r.company.equity + r.company.netDebt!));
      return sorted(
              able, (r) => (cheap[r.ticker]! + good[r.ticker]!).toDouble())
          .take(30)
          .toList();
  }
}

/// The daily price file of the B3 (fixed columns): only shares and units of
/// the standard lot of the companies asked for.
(DateTime, Closing)? parseClosing(String text, Set<String> roots) {
  final ticker = RegExp(r'^([A-Z][A-Z0-9]{3})(3|4|5|6|7|8|11)$');
  final Closing closing = {};
  DateTime? day;
  for (final line in const LineSplitter().convert(text)) {
    if (line.length < 188 ||
        !line.startsWith('01') ||
        line.substring(10, 12) != '02') continue;
    final m = ticker.firstMatch(line.substring(12, 24).trim());
    if (m == null || !roots.contains(m[1])) continue;
    final price = int.tryParse(line.substring(108, 121)),
        traded = int.tryParse(line.substring(170, 188));
    if (price == null || price <= 0 || traded == null) continue;
    (closing[m[1]!] ??= {})[m[2]!] = (price / 100, traded / 100);
    day ??= DateTime.tryParse(line.substring(2, 10));
  }
  return day == null ? null : (day, closing);
}

class CompanyMarket {
  const CompanyMarket(this.priceDay, this.built, this.companies);

  /// The closing the prices are of, and when the balance sheets were read.
  final DateTime priceDay;
  final DateTime built;
  final List<CompanyReading> companies;
}

/// Reads the companies: the balance sheets published weekly (the ones that
/// come with the app when offline) and the closing prices straight from the
/// B3, once a day.
class CompanySource {
  CompanySource(
      {http.Client Function()? clientFactory,
      DateTime Function()? now,
      Future<String> Function()? bundled})
      : _client = clientFactory ?? http.Client.new,
        _now = now ?? DateTime.now,
        _bundled = bundled ??
            (() => rootBundle.loadString('assets/data/empresas.json'));
  final http.Client Function() _client;
  final DateTime Function() _now;
  final Future<String> Function() _bundled;

  static final companiesFile = Uri.parse(
      'https://github.com/moul4z/Nexo/releases/download/dados/empresas.json');
  static Uri closingFile(DateTime day) => Uri.parse(
      'https://bvmf.bmfbovespa.com.br/InstDados/SerHist/COTAHIST_D'
      '${'${day.day}'.padLeft(2, '0')}${'${day.month}'.padLeft(2, '0')}${day.year}.ZIP');
  static const _pricesKey = 'nexo_company_prices',
      _sheetsKey = 'nexo_company_sheets';

  static (DateTime, List<Company>) _decode(String raw) {
    final j = jsonDecode(raw) as Map<String, dynamic>;
    return (
      DateTime.parse(j['built'] as String),
      [
        for (final c in j['companies'] as List)
          Company.fromJson((c as Map).cast<String, dynamic>())
      ]
    );
  }

  /// The newest of: published, kept from before, and the app's own.
  Future<(DateTime, List<Company>)> _sheets(
      http.Client client, SharedPreferences prefs) async {
    var best = _decode(await _bundled());
    void take(String raw) {
      try {
        final found = _decode(raw);
        if (found.$2.length >= 200 && !found.$1.isBefore(best.$1)) best = found;
      } catch (_) {} // Cut or in another shape: the one at hand stays.
    }

    final kept = prefs.getString(_sheetsKey);
    if (kept != null) take(kept);
    if (_now().difference(best.$1).inDays >= 7) {
      try {
        final r = await client
            .get(companiesFile)
            .timeout(const Duration(seconds: 20));
        if (r.statusCode == 200) {
          final raw = utf8.decode(r.bodyBytes), before = best.$1;
          take(raw);
          if (best.$1.isAfter(before)) await prefs.setString(_sheetsKey, raw);
        }
      } catch (_) {} // Offline.
    }
    return best;
  }

  /// Null when no price could be read, now or before.
  Future<CompanyMarket?> read() async {
    final prefs = await SharedPreferences.getInstance();
    final client = _client();
    try {
      final (built, companies) = await _sheets(client, prefs);
      final now = _now(), stamp = '${now.year}-${now.month}-${now.day}';
      (DateTime, Closing)? prices;
      var fresh = false;
      final raw = prefs.getString(_pricesKey);
      if (raw != null) {
        try {
          final j = jsonDecode(raw) as Map<String, dynamic>;
          fresh = j['read'] == stamp;
          prices = (
            DateTime.parse(j['day'] as String),
            {
              for (final e in (j['closing'] as Map<String, dynamic>).entries)
                e.key: {
                  for (final p in (e.value as Map<String, dynamic>).entries)
                    p.key: (
                      ((p.value as List)[0] as num).toDouble(),
                      ((p.value as List)[1] as num).toDouble()
                    )
                }
            }
          );
        } catch (_) {
          prices = null;
        }
      }
      if (!fresh || prices == null) {
        final found =
            await _closing(client, {for (final c in companies) c.root});
        if (found != null) {
          prices = found;
          await prefs.setString(
              _pricesKey,
              jsonEncode({
                'read': stamp,
                'day': found.$1.toIso8601String(),
                'closing': {
                  for (final e in found.$2.entries)
                    e.key: {
                      for (final p in e.value.entries)
                        p.key: [p.value.$1, p.value.$2]
                    }
                }
              }));
        }
      }
      if (prices == null) return null;
      return CompanyMarket(prices.$1, built, [
        for (final c in companies)
          if (CompanyReading.of(c, prices.$2) case final r?) r
      ]);
    } finally {
      client.close();
    }
  }

  Future<(DateTime, Closing)?> _closing(
      http.Client client, Set<String> roots) async {
    final today = _now();
    for (var back = 0; back < 8; back++) {
      final day = DateTime(today.year, today.month, today.day - back);
      if (day.weekday > DateTime.friday) continue;
      try {
        final r = await client
            .get(closingFile(day))
            .timeout(const Duration(seconds: 20));
        // Not published yet, or a holiday.
        final b = r.bodyBytes;
        if (r.statusCode != 200 ||
            b.length < 4 ||
            b[0] != 0x50 ||
            b[1] != 0x4b) {
          continue;
        }
        final file = ZipDecoder().decodeBytes(b).files.first;
        final found =
            parseClosing(latin1.decode(file.content as List<int>), roots);
        if (found != null) return found;
      } on http.ClientException {
        return null; // Offline: do not try seven more times.
      } catch (_) {
        continue;
      }
    }
    return null;
  }
}
