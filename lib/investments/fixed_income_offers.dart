import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'fixed_income.dart';

/// The yearly rates a comparison assumes to stay as they are today: an
/// estimate, not a promise.
class MarketRates {
  const MarketRates({required this.cdi, required this.ipca});

  /// Percent a year; the Selic a bond pays is the same number in practice.
  final double cdi;

  /// The last 12 months, percent.
  final double ipca;
}

/// Something to put money in, as the bank or the Treasury shows it.
class FixedOffer {
  const FixedOffer(
      {required this.kind,
      required this.index,
      required this.rate,
      this.label = '',
      this.maturity,
      this.dailyLiquidity = false,
      this.taxPercent,
      this.mine = false});

  /// Who pays and how it is taxed.
  static const kinds = {
    'cdb': 'CDB, RDB ou caixinha',
    'lci': 'LCI ou LCA',
    'cri': 'CRI ou CRA',
    'tesouro': 'Tesouro Direto',
  };
  final String kind;

  /// 'cdi' (percent of it), 'selic_plus' (Selic plus [rate] a year), 'pre'
  /// or 'ipca' (IPCA plus [rate] a year).
  final String index;
  final double rate;
  final String label;
  final DateTime? maturity;
  final bool dailyLiquidity;

  /// Overrides the tax of the [kind]; 0 is exempt.
  final double? taxPercent;

  /// Already in the portfolio, for comparison.
  final bool mine;

  /// Covered by the FGC, up to R$ 250 mil for each institution.
  bool get guaranteed => kind == 'cdb' || kind == 'lci';

  String get terms => switch (index) {
        'pre' => '${_number(rate)}% ao ano',
        'ipca' => 'IPCA + ${_number(rate)}%',
        'selic_plus' => 'Selic + ${_number(rate)}%',
        _ => '${_number(rate)}% do CDI',
      };
  static String _number(double v) =>
      (v == v.roundToDouble() ? v.toStringAsFixed(0) : '$v')
          .replaceAll('.', ',');

  Map<String, Object?> toJson() => {
        'kind': kind,
        'index': index,
        'rate': rate,
        if (label.isNotEmpty) 'label': label,
        if (maturity != null)
          'maturity': maturity!.toIso8601String().substring(0, 10),
        if (dailyLiquidity) 'daily_liquidity': true,
        if (taxPercent != null) 'tax_percent': taxPercent,
      };
  static FixedOffer fromJson(Map<String, dynamic> m) => FixedOffer(
      kind: m['kind'] as String,
      index: m['index'] as String,
      rate: (m['rate'] as num).toDouble(),
      label: m['label'] as String? ?? '',
      maturity: DateTime.tryParse('${m['maturity'] ?? ''}'),
      dailyLiquidity: m['daily_liquidity'] == true,
      taxPercent: (m['tax_percent'] as num?)?.toDouble());

  /// Tax on the earnings when bought on [today] and kept for [days].
  double taxRate(DateTime today, int days) => taxPercent != null
      ? taxPercent! / 100
      : kind == 'lci' || kind == 'cri'
          // Lei 15.588/2026: issued from 2027 on pays 5%; before, nothing.
          ? (today.year >= 2027 ? .05 : 0)
          : incomeTaxRate(days);
}

/// What an offer leaves after taxes. `compareOffer` in
/// supabase/functions/nexo-mcp/offers.ts is the same rule and
/// test/fixtures/offers_cases.json pins both.
class OfferResult {
  const OfferResult(this.offer,
      {required this.gross,
      required this.taxes,
      required this.fee,
      required this.netYear,
      required this.cdbEquivalent,
      required this.beforeMaturity,
      required this.afterMaturity});
  final FixedOffer offer;

  /// In cents: the value before and what leaves.
  final int gross, taxes, fee;
  int get net => gross - taxes - fee;

  /// Percent a year, after everything.
  final double netYear;

  /// The percent of the CDI a CDB would have to pay to leave the same.
  final double cdbEquivalent;

  /// Sold before its date: the price of the day may be worse than this.
  final bool beforeMaturity;

  /// Ends before the period: the rest of it would depend on another offer.
  final bool afterMaturity;

  static double _daily(double yearly) =>
      math.pow(1 + yearly / 100, 1 / 252).toDouble() - 1;

  static double grossYear(FixedOffer o, MarketRates m) => switch (o.index) {
        'pre' => o.rate,
        'ipca' => ((1 + m.ipca / 100) * (1 + o.rate / 100) - 1) * 100,
        'selic_plus' => ((1 + m.cdi / 100) * (1 + o.rate / 100) - 1) * 100,
        _ => (math.pow(1 + _daily(m.cdi) * o.rate / 100, 252) - 1) * 100,
      };

  static OfferResult of(FixedOffer o,
      {required int cents,
      required int days,
      required MarketRates market,
      required DateTime today}) {
    final years = days / 365;
    final value =
        cents * math.pow(1 + grossYear(o, market) / 100, years).toDouble();
    // B3: 0,20% a year on what is in the Treasury, and nothing on the first
    // R$ 10 mil of Tesouro Selic.
    final held = (cents + value) / 2 - (o.index == 'selic_plus' ? 1000000 : 0);
    final fee = o.kind == 'tesouro' && held > 0 ? held * .002 * years : 0.0;
    final gain = value - cents;
    final iof = gain * iofRate(days);
    final tax = (gain - iof) * o.taxRate(today, days);
    final net = value - iof - tax - fee;
    // The same net gain from a CDB on the table by age.
    final needed =
        (net - cents) / (1 - iofRate(days)) / (1 - incomeTaxRate(days));
    final yearly = math.pow(1 + needed / cents, 1 / years).toDouble() - 1;
    final daily = math.pow(1 + yearly, 1 / 252).toDouble() - 1;
    final end = DateTime(today.year, today.month, today.day + days);
    final maturity = o.maturity;
    return OfferResult(o,
        gross: value.round(),
        taxes: (iof + tax).round(),
        fee: fee.round(),
        netYear: (math.pow(net / cents, 1 / years).toDouble() - 1) * 100,
        cdbEquivalent: market.cdi <= 0 ? 0 : daily / _daily(market.cdi) * 100,
        beforeMaturity: maturity != null &&
            maturity.isAfter(end) &&
            (o.index == 'pre' || o.index == 'ipca' || !o.dailyLiquidity),
        afterMaturity: maturity != null && maturity.isBefore(end));
  }

  /// From what leaves more to what leaves less.
  static List<OfferResult> rank(List<FixedOffer> offers,
          {required int cents,
          required int days,
          required MarketRates market,
          required DateTime today}) =>
      [
        for (final o in offers)
          of(o, cents: cents, days: days, market: market, today: today)
      ]..sort((a, b) => b.net.compareTo(a.net));
}

/// Today's rates of the Tesouro Direto, from the open data of the Treasury
/// (no key, no cost). The file is large and starts with the last day, so
/// only its beginning is read, once a day.
class TreasuryRates {
  TreasuryRates(
      {http.Client Function()? clientFactory, DateTime Function()? now})
      : _client = clientFactory ?? http.Client.new,
        _now = now ?? DateTime.now;
  final http.Client Function() _client;
  final DateTime Function() _now;
  static const _key = 'nexo_treasury_rates';
  static final source = Uri.parse(
      'https://www.tesourotransparente.gov.br/ckan/dataset/df56aa42-484a-4a59-8184-7676580c81e3/resource/796d2059-14e9-44e3-80c9-2d9e30b405c1/download/precotaxatesourodireto.csv');

  static const _kinds = {
    'Tesouro Selic': 'selic_plus',
    'Tesouro Prefixado': 'pre',
    'Tesouro IPCA+': 'ipca',
  };

  /// The bonds of the newest day in [csv] (its last line may be cut), and
  /// the day. The ones that pay every six months, Renda+ and Educa+ follow
  /// other rules and are left out.
  static (DateTime, List<FixedOffer>)? parse(String csv) {
    final lines = csv.split('\n');
    DateTime? date(String raw) {
      final p = raw.split('/');
      return p.length != 3
          ? null
          : DateTime.tryParse('${p[2]}-${p[1]}-${p[0]}');
    }

    final rows = <(DateTime, FixedOffer)>[];
    for (final line in lines.skip(1).take(lines.length - 2)) {
      final c = line.trim().split(';');
      if (c.length < 8) continue;
      final index = _kinds[c[0]], maturity = date(c[1]), day = date(c[2]);
      final rate = double.tryParse(c[3].replaceAll(',', '.'));
      if (index == null || maturity == null || day == null) continue;
      if (rate == null || rate < -5 || rate > 50) continue;
      rows.add((
        day,
        FixedOffer(
            kind: 'tesouro',
            index: index,
            rate: rate,
            label: '${c[0]} ${maturity.year}',
            maturity: maturity,
            dailyLiquidity: true)
      ));
    }
    if (rows.isEmpty) return null;
    final last = rows.map((r) => r.$1).reduce((a, b) => a.isAfter(b) ? a : b);
    return (
      last,
      [
        for (final r in rows)
          if (r.$1 == last && r.$2.maturity!.isAfter(last)) r.$2
      ]..sort((a, b) => a.maturity!.compareTo(b.maturity!))
    );
  }

  Future<(DateTime, List<FixedOffer>)?> read() async {
    final prefs = await SharedPreferences.getInstance();
    final kept = prefs.getString(_key);
    final today = _now();
    final stamp = '${today.year}-${today.month}-${today.day}';
    if (kept != null && kept.startsWith('$stamp\n')) {
      return parse(kept.substring(stamp.length + 1));
    }
    final client = _client();
    try {
      final r = await client.get(source, headers: {
        'Range': 'bytes=0-16383'
      }).timeout(const Duration(seconds: 15));
      if (r.statusCode != 206 && r.statusCode != 200) throw Exception();
      final bytes = r.bodyBytes;
      final text =
          latin1.decode(bytes.length > 16384 ? bytes.sublist(0, 16384) : bytes);
      final found = parse(text);
      // Old rows mean the file changed its order: better nothing than wrong.
      if (found == null || today.difference(found.$1).inDays > 10) return null;
      await prefs.setString(_key, '$stamp\n$text');
      return found;
    } catch (_) {
      return kept == null
          ? null
          : parse(kept.substring(kept.indexOf('\n') + 1));
    } finally {
      client.close();
    }
  }
}
