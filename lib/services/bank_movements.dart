import 'dart:math' as math;

import '../investments/investment_models.dart';
import 'bank_positions.dart' show samePlace;

/// A purchase, sale or income of an investment as the broker reports it
/// (Open Finance). [netCents] is what moved in the account.
class BankMovement {
  const BankMovement(
      {required this.id,
      required this.positionId,
      required this.bank,
      required this.kind,
      required this.name,
      required this.netCents,
      required this.day,
      this.ticker,
      this.currency = 'BRL',
      this.quantityMicros,
      this.feesCents = 0,
      this.note,
      this.ignored = false,
      this.nexoInvestmentId});
  final String id, positionId, bank, kind, name, currency;
  final String? ticker, note, nexoInvestmentId;
  final int netCents, feesCents;
  final int? quantityMicros;
  final DateTime day;
  final bool ignored;

  /// Null for a row without its essentials (never guessed).
  static BankMovement? fromJson(Map<String, dynamic> j) {
    final id = j['movement_id'], net = j['net_cents'], kind = j['kind'];
    final day = DateTime.tryParse('${j['moved_on']}');
    if (id is! String || kind is! String || net is! num || day == null) {
      return null;
    }
    return BankMovement(
        id: id,
        positionId: j['position_id'] as String? ?? '',
        bank: j['bank'] as String? ?? 'Corretora',
        kind: kind,
        name: j['name'] as String? ?? 'Investimento',
        ticker: j['ticker'] as String?,
        currency: j['currency'] as String? ?? 'BRL',
        quantityMicros: (j['quantity_micros'] as num?)?.toInt(),
        netCents: net.toInt(),
        feesCents: (j['fees_cents'] as num?)?.toInt() ?? 0,
        day: DateTime(day.year, day.month, day.day),
        note: j['note'] as String?,
        ignored: j['ignored'] == true,
        nexoInvestmentId: j['nexo_investment_id'] as String?);
  }
}

/// recorded: the Nexo has it. missing: it does not. opening: before the day
/// the asset entered the Nexo, so it is in the opening position. noAsset:
/// the asset is not in the Nexo (its position is compared apart).
enum TradeState { recorded, missing, opening, noAsset, ignored }

/// The movements of one asset, kind and day: an order filled in parts is
/// one purchase for the person.
class BankTrade {
  BankTrade._(BankMovement m, this.investment)
      : state = m.ignored
            ? TradeState.ignored
            : investment == null
                ? TradeState.noAsset
                : TradeState.missing,
        ids = [],
        bank = m.bank,
        kind = m.kind,
        name = m.name,
        ticker = m.ticker,
        currency = m.currency,
        day = m.day,
        notes = [] {
    _add(m);
  }
  TradeState state;
  final List<String> ids, notes;
  final InvestmentPosition? investment;
  final String bank, kind, name, currency;
  final String? ticker;
  final DateTime day;
  int quantity = 0, netCents = 0, feesCents = 0;

  static String units(int micros) => (micros / investmentScale)
      .toStringAsFixed(6)
      .replaceAll(RegExp(r'\.?0+$'), '')
      .replaceAll('.', ',');

  /// "Venda de 3 ABCD3".
  String get title {
    final what = ticker ?? name;
    final of = quantity > 0 && ticker != null
        ? 'de ${units(quantity)} $what'
        : 'de $what';
    return switch (kind) {
      'buy' => 'Compra $of',
      'sell' => 'Venda $of',
      'income' => 'Provento de $what',
      _ => 'Amortização de $what',
    };
  }

  void _add(BankMovement m) {
    ids.add(m.id);
    quantity += m.quantityMicros ?? 0;
    netCents += m.netCents;
    feesCents += m.feesCents;
    if (m.note case final n? when !notes.contains(n)) notes.add(n);
  }
}

InvestmentPosition? _assetOf(BankMovement m, List<InvestmentPosition> nexo) {
  final linked =
      nexo.where((n) => n.investment.id == m.nexoInvestmentId).firstOrNull;
  if (linked != null || m.ticker == null) return linked;
  final same = nexo.where((n) => n.investment.ticker == m.ticker);
  final here = same.where((n) => samePlace(n.investment.institution, m.bank));
  final nowhere = same.where((n) => n.investment.institution.trim().isEmpty);
  return here.length == 1
      ? here.single
      : here.isEmpty && nowhere.length == 1
          ? nowhere.single
          : null;
}

int _days(DateTime a, DateTime b) => (DateTime.utc(a.year, a.month, a.day)
        .difference(DateTime.utc(b.year, b.month, b.day))
        .inDays)
    .abs();

/// What the broker reports against the operations of the Nexo, newest
/// first. The same rule as `compareMovements` in bank_movements.ts;
/// test/fixtures/bank_movements_cases.json pins both.
List<BankTrade> compareMovements(
    List<BankMovement> movements, List<InvestmentPosition> nexo) {
  final trades = <String, BankTrade>{};
  for (final m in movements) {
    final asset = _assetOf(m, nexo);
    final key = '${m.ignored}|${asset?.investment.id ?? m.positionId}|'
        '${m.kind}|${m.day}';
    final t = trades[key];
    t == null ? trades[key] = BankTrade._(m, asset) : t._add(m);
  }
  final list = trades.values.toList()
    ..sort((a, b) => a.day == b.day
        ? a.ids.first.compareTo(b.ids.first)
        : a.day.compareTo(b.day));
  final used = <String>{};
  for (final t in list) {
    if (t.state != TradeState.missing) continue;
    final operations = t.investment!.operations;
    final opening = operations.where((o) => o.kind == 'opening').firstOrNull;
    if (opening != null && !_dayOf(opening).isBefore(t.day)) {
      t.state = TradeState.opening;
      continue;
    }
    // The units of a CDB are the Nexo's own: only a stock compares by them.
    final byUnits = t.ticker != null && t.quantity > 0 && t.kind != 'income';
    bool fits(int quantity, int cents) => byUnits
        ? quantity == t.quantity
        : (cents - t.netCents).abs() <= math.max(100, t.netCents ~/ 100);
    final close = operations
        .where((o) =>
            o.kind == t.kind &&
            !used.contains(o.id) &&
            _days(_dayOf(o), t.day) <= (t.kind == 'income' ? 7 : 4))
        .toList()
      ..sort((a, b) {
        final d = _days(_dayOf(a), t.day).compareTo(_days(_dayOf(b), t.day));
        return d != 0 ? d : a.id.compareTo(b.id);
      });
    final one = close.where((o) => fits(o.quantity, o.cents)).firstOrNull;
    final all = one != null
        ? [one]
        : close.length > 1 &&
                fits(close.fold(0, (s, o) => s + o.quantity),
                    close.fold(0, (s, o) => s + o.cents))
            ? close
            : const <InvestmentOperation>[];
    used.addAll(all.map((o) => o.id));
    if (all.isNotEmpty) t.state = TradeState.recorded;
  }
  return list.reversed.toList();
}

DateTime _dayOf(InvestmentOperation o) {
  final d = o.date.toLocal();
  return DateTime(d.year, d.month, d.day);
}
