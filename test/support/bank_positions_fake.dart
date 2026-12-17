import 'package:nexo/services/balance_check.dart';
import 'package:nexo/services/bank_movements.dart';
import 'package:nexo/services/bank_positions.dart';
import 'package:nexo/services/pluggy_inbox.dart';

/// Banks with invented positions, that remember what the person decided.
class FakeBankPositions
    implements PluggyRemote, BankPositionSource, BankMovementSource {
  FakeBankPositions(this.rows);
  List<BankPosition> rows;

  /// Two fills of one sale of DEMO3, and an income.
  Set<String> ignored = {};
  @override
  Future<List<BankMovement>> movements() async {
    final now = DateTime.now();
    BankMovement m(String id, String kind, int units, int cents, int ago) =>
        BankMovement(
            id: id,
            positionId: 'demo',
            bank: 'Corretora de teste',
            kind: kind,
            name: 'AÇÃO DEMONSTRAÇÃO',
            ticker: 'DEMO3',
            quantityMicros: units == 0 ? null : units * 1000000,
            netCents: cents,
            feesCents: units,
            note: units == 0 ? null : '1234',
            day: DateTime(now.year, now.month, now.day - ago),
            ignored: ignored.contains(id));
    return [
      m('v1', 'sell', 1, 3298, 1),
      m('v2', 'sell', 2, 6597, 1),
      m('p1', 'income', 0, 412, 2)
    ];
  }

  @override
  Future<void> ignoreMovements(List<String> ids, {bool ignored = true}) async =>
      ignored ? this.ignored.addAll(ids) : this.ignored.removeAll(ids);
  @override
  Future<List<BankPosition>> positions() async => rows;
  @override
  Future<void> decidePosition(String positionId,
      {String? investmentId, bool ignored = false}) async {
    rows = [
      for (final r in rows)
        r.id != positionId
            ? r
            : BankPosition(
                id: r.id,
                bank: r.bank,
                type: r.type,
                subtype: r.subtype,
                name: r.name,
                ticker: r.ticker,
                quantityMicros: r.quantityMicros,
                grossCents: r.grossCents,
                netCents: r.netCents,
                costCents: r.costCents,
                rateIndex: r.rateIndex,
                rate: r.rate,
                purchaseDate: r.purchaseDate,
                dueDate: r.dueDate,
                pricedOn: r.pricedOn,
                nexoInvestmentId: investmentId,
                ignored: ignored)
    ];
  }

  @override
  Future<List<BankAccountSnapshot>> accounts() async => const [];
  @override
  Future<void> link(String accountId, String? nexoAccountId) async {}
  @override
  Future<List<PluggyItem>> refresh({bool force = false}) async => const [];
  @override
  Future<List<PluggyItem>> items() async => const [];
  @override
  Future<void> addItem(String itemId, String label) async {}
  @override
  Future<void> removeItem(String itemId) async {}
  @override
  Future<List<Map<String, dynamic>>> suggestions(int sinceMs) async => const [];
  @override
  Future<void> decide(List<Map<String, Object?>> decisions) async {}
}

FakeBankPositions samplePositions() => FakeBankPositions([
      BankPosition(
          id: 'cdb',
          bank: 'Banco Fictício',
          type: 'FIXED_INCOME',
          subtype: 'CDB',
          name: 'CDB com liquidez diária',
          grossCents: 101230,
          netCents: 100950,
          costCents: 100000,
          quantityMicros: 1000000000,
          rateIndex: 'cdi',
          rate: 110,
          purchaseDate: DateTime(2026, 11, 3),
          dueDate: DateTime(2028, 11, 3),
          pricedOn: DateTime(2026, 12, 15)),
      const BankPosition(
          id: 'fund',
          bank: 'Banco Fictício',
          type: 'MUTUAL_FUND',
          name: 'Fundo de renda fixa fictício com um nome bem comprido',
          grossCents: 54321,
          quantityMicros: 3000000),
      const BankPosition(
          id: 'ignored',
          bank: 'Outro Banco',
          type: 'FIXED_INCOME',
          name: 'Caixinha',
          grossCents: 20000,
          ignored: true),
    ]);
