// Notices of the bank pass with the app closed: what the app registered by
// itself (SEC-08) and the morning summary of yesterday. Fictitious values.
import 'package:flutter_test/flutter_test.dart';
import 'package:nexo/services/bank_notices.dart';
import 'package:nexo/services/financial_reminders.dart';
import 'package:nexo/services/inbox_reconciler.dart';
import 'package:nexo/services/pluggy_inbox.dart';
import 'package:nexo/services/reconciliation.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final started = DateTime(2026, 11, 20, 8);
  late List<(int, String, String)> sent;
  late List<String> bodies;
  Future<void> send(int id, String title, String body, String route) async {
    sent.add((id, title, route));
    bodies.add(body);
  }

  Match match(String id, DateTime at, {bool automatic = false}) => Match(
      PendingMovement(
          id: 'pluggy:$id',
          amountCents: 4590,
          description: 'Loja Exemplo $id',
          kind: 'expense',
          occurredAt: at),
      automatic ? Resolution.reserve : Resolution.newEntry,
      automatic: automatic);

  AutoResolved made(String id, DateTime at) =>
      AutoResolved('pluggy:$id', 'rule', 'Loja Exemplo', 4590, at,
          transactionId: 'notification:pluggy:$id', created: true);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    sent = [];
    bodies = [];
  });

  test('what this pass registered by itself is told once; links are not',
      () async {
    final state = InboxState(const [], [
      made('a', started.add(const Duration(minutes: 1))),
      made('b', started.add(const Duration(minutes: 1))),
      made('old', started.subtract(const Duration(days: 1))),
      AutoResolved('pluggy:link', 'linked', 'Já lançado', 990, started,
          transactionId: 't'),
    ]);
    await BankNotices.afterPass(state,
        started: started, now: DateTime(2026, 11, 20, 6), send: send);
    expect(sent, [
      (
        BankNotices.autoId,
        'O Nexo lançou 2 movimentos do banco',
        BankNotices.inboxRoute
      )
    ]);
    sent.clear();
    await BankNotices.setAutoEnabled(false);
    await BankNotices.afterPass(state,
        started: started, now: DateTime(2026, 11, 20, 6), send: send);
    expect(sent, isEmpty, reason: 'turned off');
  });

  final style = ReminderStyle(
      names: true, money: (v, _) => 'R\$ ${v.toStringAsFixed(2)}');

  test('what arrives is told once, by name, and only by day', () async {
    final yesterday = DateTime(2026, 11, 19, 15);
    InboxState state(List<Match> matches) => InboxState(matches, const []);
    Future<void> pass(List<Match> matches, DateTime now) =>
        BankNotices.afterPass(state(matches),
            started: started, now: now, send: send, style: style);
    final first = [
      match('loja', yesterday),
      match('feira', yesterday),
      match('cofre', yesterday, automatic: true),
    ];
    await pass(first, DateTime(2026, 11, 20, 6, 30));
    expect(sent, isEmpty, reason: 'too early');
    await pass(first, DateTime(2026, 11, 20, 8));
    expect(sent, [
      (
        BankNotices.morningId,
        '2 movimentos do banco para revisar',
        'notification_inbox:2026-11-19'
      )
    ]);
    expect(bodies.single,
        '• Loja Exemplo loja, R\$ 45.90\n• Loja Exemplo feira, R\$ 45.90');
    await pass(first, DateTime(2026, 11, 20, 12));
    expect(sent, hasLength(1), reason: 'already told');
    // A bank that answers days later is told when it does.
    final late = [...first, match('padaria', DateTime(2026, 11, 17, 9))];
    await pass(late, DateTime(2026, 11, 20, 23));
    expect(sent, hasLength(1), reason: 'at night it waits');
    await pass(late, DateTime(2026, 11, 21, 7));
    expect(sent.last, (
      BankNotices.morningId,
      'Loja Exemplo padaria, R\$ 45.90: falta lançar',
      'notification_inbox:2026-11-17'
    ));
    expect(BankNotices.dayOf('notification_inbox:2026-11-19'),
        DateTime(2026, 11, 19));
    expect(BankNotices.dayOf(BankNotices.inboxRoute), isNull);
  });

  test('nothing waiting: no notice; turned off: none either', () async {
    await BankNotices.afterPass(const InboxState([], []),
        started: started, now: DateTime(2026, 11, 20, 9), send: send);
    await BankNotices.setMorningEnabled(false);
    await BankNotices.afterPass(
        InboxState([match('hoje', DateTime(2026, 11, 20, 7))], const []),
        started: started,
        now: DateTime(2026, 11, 20, 9),
        send: send);
    expect(sent, isEmpty);
  });

  test('a bank that stopped sending: when it happens, then weekly', () async {
    const ok = PluggyItem('1', 'Banco Um', 'ok', '');
    const off = PluggyItem('1', 'Banco Um', 'reconnect', 'Reconecte.');
    Future<void> check(PluggyItem i, int day) => BankNotices.connections([i],
        now: DateTime(2026, 11, day, 9), send: send);
    await check(ok, 1);
    expect(sent, isEmpty);
    await check(off, 2);
    await check(off, 5);
    expect(sent.map((s) => s.$2), ['Banco Um parou de enviar dados']);
    await check(off, 9);
    expect(sent, hasLength(2));
    await check(ok, 10);
    await check(off, 11);
    expect(sent, hasLength(3), reason: 'it came back and stopped again');
  });
}
