import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/db_helper.dart';
import '../models/models.dart';
import '../models/transaction_metadata.dart';
import '../providers/app_provider.dart';
import '../services/reminder_planner.dart';
import '../services/pluggy_inbox.dart';
import '../services/billing_cycle.dart';
import '../services/card_invoices.dart';
import 'assistant_more_commands.dart';
import 'assistant_parity_commands.dart';
import 'assistant_settings.dart';
import 'ledger_capture.dart';
import 'ledger_undo.dart';
import 'supabase_auth.dart';
import 'sync_config.dart';

/// A request from the AI assistant, as claimed by this device.
class AssistantCommand {
  const AssistantCommand(this.id, this.kind, this.args, {this.createdAt});
  final String id, kind;
  final Map<String, dynamic> args;

  /// When the assistant asked (server time); stable across retries.
  final DateTime? createdAt;
}

/// What one request did, in a line: "Lançado: Mercado, R$ 45,90".
class AssistantNote {
  const AssistantNote(this.command, this.status, this.result);
  final AssistantCommand command;
  final String status;
  final Map<String, Object?> result;

  String describe(ReminderStyle style) {
    final text = '${result[status == 'rejected' ? 'reason' : 'message'] ?? ''}';
    if (!style.names) {
      return status == 'rejected' ? 'Um pedido foi recusado' : 'Pedido gravado';
    }
    final args = command.args;
    final name = [args['description'], args['name'], args['ticker']]
        .whereType<String>()
        .where((v) => v.trim().isNotEmpty)
        .firstOrNull;
    final cents = args['amount_cents'];
    final money = cents is num ? style.amount(cents / 100, 'BRL') : null;
    final what = [
      if (name != null) style.name(name, ''),
      if (money != null) money
    ].join(', ');
    final head = status == 'rejected'
        ? 'Recusado'
        : text.endsWith('.')
            ? text.substring(0, text.length - 1)
            : text;
    final tail = status == 'rejected' ? text : '';
    return [
      what.isEmpty ? head : '$head: $what',
      if (tail.isNotEmpty) '($tail)'
    ].join(' ');
  }
}

/// One entry of the "Feito pelo Claude" list.
class AssistantHistoryItem {
  const AssistantHistoryItem(
      {required this.id,
      required this.kind,
      required this.status,
      required this.createdAt,
      this.message,
      this.reason,
      this.undoable = false,
      this.undoneAt});
  final String id, kind, status;
  final DateTime createdAt;
  final String? message, reason;
  final bool undoable;
  final DateTime? undoneAt;
}

abstract interface class AssistantRemote {
  Future<AssistantCommand?> claim(String datasetId, String deviceId);
  Future<void> finish(String id, String status, Map<String, Object?> result);

  /// Tells the server which requests this app version can apply and the
  /// settings of this device (the shared ones travel with the ledger).
  Future<void> report(String datasetId, String deviceId, String version,
      List<String> kinds, Map<String, Object?> settings);

  /// Records on the server that request [id] was undone by [by].
  Future<void> markUndone(String id, String by);

  /// The assistant's latest requests of this dataset.
  Future<List<AssistantHistoryItem>> history(String datasetId,
      {int limit = 50});

  /// What request [id] changed, or null when it cannot be undone.
  Future<Map<String, Object?>?> undoData(String id);
}

class SupabaseAssistantRemote implements AssistantRemote {
  SupabaseAssistantRemote(this.config, this.auth);
  final SyncConfig config;
  final SupabaseAuth auth;

  Future<Object?> _rpc(String name, Map<String, Object?> args) async {
    final token = await auth.accessToken();
    if (token == null) throw StateError('not_signed_in');
    final response = await http
        .post(config.projectUrl.resolve('/rest/v1/rpc/$name'),
            headers: {
              'apikey': config.publishableKey,
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode(args))
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200 && response.statusCode != 204) {
      throw StateError('assistant_http_${response.statusCode}');
    }
    return response.body.isEmpty ? null : jsonDecode(response.body);
  }

  @override
  Future<AssistantCommand?> claim(String datasetId, String deviceId) async {
    final r = await _rpc(
        'nexo_mcp_claim', {'p_dataset_id': datasetId, 'p_device_id': deviceId});
    if (r is! Map) return null;
    return AssistantCommand(r['id'] as String, r['kind'] as String,
        (r['args'] as Map).cast<String, dynamic>(),
        createdAt: DateTime.tryParse(r['created_at'] as String? ?? ''));
  }

  @override
  Future<void> finish(String id, String status, Map<String, Object?> result) =>
      _rpc('nexo_mcp_finish',
          {'p_id': id, 'p_status': status, 'p_result': result});

  @override
  Future<void> report(String datasetId, String deviceId, String version,
      List<String> kinds, Map<String, Object?> settings) async {
    try {
      await _rpc('nexo_mcp_report_device', {
        'p_dataset_id': datasetId,
        'p_device_id': deviceId,
        'p_version': version,
        'p_kinds': kinds,
        'p_settings': settings,
      });
    } on StateError catch (e) {
      // A server without the newer call still learns the kinds.
      if (e.message != 'assistant_http_404') rethrow;
      await _rpc('nexo_mcp_report_capabilities', {
        'p_dataset_id': datasetId,
        'p_device_id': deviceId,
        'p_version': version,
        'p_kinds': kinds,
      });
    }
  }

  @override
  Future<void> markUndone(String id, String by) =>
      _rpc('nexo_mcp_mark_undone', {'p_id': id, 'p_by': by});

  @override
  Future<List<AssistantHistoryItem>> history(String datasetId,
      {int limit = 50}) async {
    final rows = await _rpc(
        'nexo_mcp_history', {'p_dataset_id': datasetId, 'p_limit': limit});
    return [
      for (final r in (rows as List? ?? const []).cast<Map>())
        AssistantHistoryItem(
            id: r['id'] as String,
            kind: r['kind'] as String,
            status: r['status'] as String,
            createdAt: DateTime.parse(r['created_at'] as String).toLocal(),
            message: r['message'] as String?,
            reason: r['reason'] as String?,
            undoable: r['undoable'] == true,
            undoneAt:
                DateTime.tryParse(r['undone_at'] as String? ?? '')?.toLocal())
    ];
  }

  @override
  Future<Map<String, Object?>?> undoData(String id) async {
    final r = await _rpc('nexo_mcp_undo_data', {'p_id': id});
    return r is Map ? r.cast<String, Object?>() : null;
  }

  /// This phone's push token for the silent wake-up; null removes it.
  Future<void> registerPush(String datasetId, String deviceId, String? token) =>
      _rpc('nexo_push_register', {
        'p_dataset_id': datasetId,
        'p_device_id': deviceId,
        'p_token': token,
      });

  /// The queue on the server and each device's last check, or null on a
  /// server without the 1.17.0 migration.
  Future<QueueStatus?> queueStatus(String datasetId) async {
    try {
      final r =
          await _rpc('nexo_mcp_queue_status', {'p_dataset_id': datasetId});
      return r is Map ? QueueStatus.fromJson(r.cast<String, Object?>()) : null;
    } on StateError catch (e) {
      if (e.message == 'assistant_http_404') return null;
      rethrow;
    }
  }
}

/// What the server knows about the assistant's queue.
class QueueStatus {
  const QueueStatus(
      {required this.pending,
      required this.waitingForUpdate,
      this.oldestPendingAt,
      this.lastDoneAt,
      this.devices = const []});
  final int pending, waitingForUpdate;
  final DateTime? oldestPendingAt, lastDoneAt;
  final List<QueueDevice> devices;

  static DateTime? _time(Object? v) =>
      v is String ? DateTime.tryParse(v)?.toLocal() : null;

  factory QueueStatus.fromJson(Map<String, Object?> j) => QueueStatus(
          pending: (j['pending'] as num?)?.toInt() ?? 0,
          waitingForUpdate: (j['waiting_for_update'] as num?)?.toInt() ?? 0,
          oldestPendingAt: _time(j['oldest_pending_at']),
          lastDoneAt: _time(j['last_done_at']),
          devices: [
            for (final d in (j['devices'] as List? ?? const []).cast<Map>())
              QueueDevice(
                  id: d['device_id'] as String,
                  version: d['app_version'] as String? ?? '?',
                  seenAt: _time(d['seen_at']),
                  checkedAt: _time(d['checked_at']),
                  push: d['push'] == true)
          ]);
}

class QueueDevice {
  const QueueDevice(
      {required this.id,
      required this.version,
      this.seenAt,
      this.checkedAt,
      this.push = false});
  final String id, version;
  final DateTime? seenAt, checkedAt;
  final bool push;

  /// The last time it was in touch, check or report.
  DateTime? get lastContact => checkedAt == null
      ? seenAt
      : seenAt == null || checkedAt!.isAfter(seenAt!)
          ? checkedAt
          : seenAt;
}

/// Applies the assistant's requests on this device through the same
/// provider methods the screens use, so every rule (balances, cards,
/// transfers, investments) holds. Applying is idempotent: a request that was
/// applied but not reported is never applied twice.
class AssistantCommands {
  AssistantCommands(this.remote, this.app);
  final AssistantRemote remote;
  final AppProvider app;
  static AssistantCommands? instance;

  static const _appliedKey = 'nexo_assistant_applied_v1';
  Future<int>? _running;

  /// Requests this instance claimed and finished, for the queue status.
  int handled = 0;

  /// What those requests did, for the notice of the pass.
  final notes = <AssistantNote>[];
  DateTime? _reportedAt;
  String? _deviceId;

  /// Every request this version applies (see [_do] and
  /// [AssistantMoreCommands]); a test keeps it equal to the server's list.
  static const supportedKinds = [
    'transaction.add', 'transfer.add', 'transaction.update', //
    'transaction.delete', 'transaction.settle', 'suggestion.confirm',
    'recurring.pay', 'recurring.skip', 'recurring.add', 'recurring.update',
    'recurring.delete', 'budget.set', 'budget.delete', 'category.add',
    'category.update', 'goal.move', 'invoice.pay', 'account.add',
    'account.update', 'account.adjust', 'account.delete', 'category.delete',
    'goal.add', 'goal.update', 'goal.delete', 'investment.add',
    'investment.operation', 'investment.price', 'loan.pay', 'loan.skip',
    'lended.add', 'lended.settle', 'asset.add', 'asset.update',
    'asset.delete', 'wishlist.add', 'wishlist.update', 'wishlist.delete',
    'wishlist.prices',
    ...AssistantParityCommands.kinds, 'request.undo',
  ];

  /// This device's own settings, for the assistant to read.
  Map<String, Object?> _deviceSettings() {
    final all = app.settings.toJson();
    return {
      for (final s in assistantSettings)
        if (!s.shared) s.key: all[s.key]
    };
  }

  /// Hourly at most; a server without the call (or offline) changes nothing.
  Future<void> _report(String datasetId, String deviceId) async {
    final last = _reportedAt;
    if (last != null && DateTime.now().difference(last).inHours < 1) return;
    _reportedAt = DateTime.now();
    try {
      final info = await PackageInfo.fromPlatform();
      await remote.report(
          datasetId,
          deviceId,
          '${info.version}+${info.buildNumber}',
          supportedKinds,
          _deviceSettings());
    } catch (_) {}
  }

  /// Claims and applies pending requests (at most [max]); returns how many.
  Future<int> run(
          {required String datasetId,
          required String deviceId,
          int max = 20}) =>
      _running ??=
          _run(datasetId, deviceId, max).whenComplete(() => _running = null);

  Future<int> _run(String datasetId, String deviceId, int max) async {
    _deviceId = deviceId;
    await _report(datasetId, deviceId);
    var count = 0;
    for (; count < max; count++) {
      final command = await remote.claim(datasetId, deviceId);
      if (command == null) break;
      final applied = await _applied();
      final previous = applied[command.id];
      final (status, result) = previous != null
          ? (
              previous['status'] as String,
              (previous['result'] as Map).cast<String, Object?>()
            )
          : await _apply(command);
      if (previous == null) {
        applied[command.id] = {'status': status, 'result': result};
        await _remember(applied);
      }
      await remote.finish(command.id, status, result);
      handled++;
      if (previous == null) notes.add(AssistantNote(command, status, result));
    }
    return count;
  }

  Future<Map<String, Map<String, dynamic>>> _applied() async {
    final prefs = await SharedPreferences.getInstance();
    // The phone may have applied requests in a headless pass (another
    // isolate): read what it recorded, never a stale copy.
    await prefs.reload();
    final raw = prefs.getString(_appliedKey);
    if (raw == null) return {};
    return (jsonDecode(raw) as Map).map(
        (k, v) => MapEntry(k as String, (v as Map).cast<String, dynamic>()));
  }

  Future<void> _remember(Map<String, Map<String, dynamic>> applied) async {
    // Bounded: requests older than the last 300 are long finished, and only
    // the latest 20 keep their (possibly large) undo data for a resend.
    final keep = applied.entries.toList();
    final recent = keep.length > 300 ? keep.sublist(keep.length - 300) : keep;
    final trimmed = <String, Map<String, dynamic>>{};
    for (var i = 0; i < recent.length; i++) {
      final e = recent[i];
      final result = (e.value['result'] as Map?)?.cast<String, Object?>();
      trimmed[e.key] = i < recent.length - 20 && result != null
          ? {...e.value, 'result': Map.of(result)..remove('undo')}
          : e.value;
    }
    await (await SharedPreferences.getInstance())
        .setString(_appliedKey, jsonEncode(trimmed));
  }

  static DateTime _day(String? iso, [DateTime? keepTime]) {
    final d = DateTime.parse(iso!);
    return DateTime(
        d.year, d.month, d.day, keepTime?.hour ?? 12, keepTime?.minute ?? 0);
  }

  static double _reais(Object? cents) => (cents as num).toInt() / 100;

  Future<(String, Map<String, Object?>)> _apply(AssistantCommand c) async {
    // Every ledger operation the request commits is collected, so what it
    // changed can be undone later (from Claude or from the app).
    final operations = <String>[];
    try {
      final message = await runZoned(() => _do(c),
          zoneValues: {ledgerOperationsZoneKey: operations});
      final undo =
          await LedgerUndo.capture(await DBHelper.database, operations);
      if (undo != null) message['undo'] = undo;
      if (c.kind == 'settings.set') _reportedAt = null; // report them again
      return ('done', message);
    } catch (e) {
      final reason = switch (e) {
        FormatException(:final message) => message,
        ArgumentError(:final message) => '$message',
        StateError(:final message) => message,
        _ => 'Erro inesperado no app (${e.runtimeType}).',
      };
      if (operations.isEmpty) return ('rejected', {'reason': reason});
      // Part of it was saved before the failure (SYNC-11): never "recusado"
      // with money already moved. Say what stayed, with its undo.
      final result = <String, Object?>{
        'partial': true,
        'reason': reason,
        'message': 'Feito em parte: o que foi gravado ficou; o resto parou '
            'aqui: $reason',
      };
      try {
        final undo =
            await LedgerUndo.capture(await DBHelper.database, operations);
        if (undo != null) result['undo'] = undo;
      } catch (_) {}
      return ('done', result);
    }
  }

  Account _account(Object? id) =>
      app.accountById(id as String? ?? '') ??
      (throw StateError('A conta não existe mais no Nexo.'));

  void _category(Object? id) {
    if (!app.categories.any((c) => c.id == id)) {
      throw StateError('A categoria não existe mais no Nexo.');
    }
  }

  /// The server cannot check this for an entry still being created.
  void _categoryOf(Object? id, String type) {
    _category(id);
    if (app.categories.firstWhere((c) => c.id == id).type != type) {
      throw StateError('A categoria não é do tipo deste lançamento.');
    }
  }

  Future<AppTransaction?> _transaction(String id) async {
    for (final t in await DBHelper.getTransactions()) {
      if (t.id == id) return t;
    }
    return null;
  }

  Future<Map<String, Object?>> _do(AssistantCommand c) async {
    final a = c.args;
    switch (c.kind) {
      case 'transaction.add':
        final id = 'assistant:${c.id}';
        if (await _transaction(id) != null) {
          return {'transaction_id': id, 'message': 'Já estava lançado.'};
        }
        final account = _account(a['account_id']);
        _category(a['category_id']);
        await app.addTransaction(
            AppTransaction(
                id: id,
                type: a['type'] as String,
                amount: _reais(a['amount_cents']),
                description: a['description'] as String,
                accountId: account.id,
                categoryId: a['category_id'] as String,
                date: _day(a['date'] as String?),
                note: a['note'] as String? ?? '',
                currency: account.currency),
            metadata:
                TransactionMetadata(transactionId: id, source: 'assistant'));
        return {'transaction_id': id, 'message': 'Lançado.'};
      case 'transfer.add':
        final from = _account(a['from_account_id']);
        final to = _account(a['to_account_id']);
        // The same request applied by a second device (the first one did
        // it and could not tell the server) is one transfer, not two.
        final transferId = 'assistant:${c.id}';
        if (await _transaction(transferId) != null) {
          return {'message': 'Esta transferência já estava lançada.'};
        }
        await app.addTransfer(
            id: transferId,
            fromId: from.id,
            toId: to.id,
            fromAmount: _reais(a['amount_cents']),
            toAmount: a['received_cents'] == null
                ? null
                : _reais(a['received_cents']),
            note: a['note'] as String? ?? '',
            occurredAt: _day(a['date'] as String?));
        return {
          'message': from.currency == to.currency
              ? 'Transferência lançada de ${from.name} para ${to.name}.'
              : 'Câmbio lançado de ${from.name} para ${to.name}.'
        };
      case 'transaction.update':
        final original = await _transaction(a['id'] as String) ??
            (throw StateError('O lançamento não existe mais.'));
        final account = a.containsKey('account_id')
            ? _account(a['account_id'])
            : app.accountById(original.accountId);
        if (a.containsKey('category_id')) {
          _categoryOf(a['category_id'], original.type);
        }
        await app.updateTransaction(
            AppTransaction(
                id: original.id,
                type: original.type,
                amount: a.containsKey('amount_cents')
                    ? _reais(a['amount_cents'])
                    : original.amount,
                description:
                    a['description'] as String? ?? original.description,
                accountId: account?.id ?? original.accountId,
                categoryId: a['category_id'] as String? ?? original.categoryId,
                date: a.containsKey('date')
                    ? _day(a['date'] as String?, original.date)
                    : original.date,
                note: a['note'] as String? ?? original.note,
                currency: a.containsKey('account_id')
                    ? account!.currency
                    : original.currency),
            original);
        return {'transaction_id': original.id, 'message': 'Corrigido.'};
      case 'transaction.delete':
        final id = a['id'] as String;
        if (await _transaction(id) == null) {
          return {'transaction_id': id, 'message': 'Já não existia.'};
        }
        await app.deleteTransaction(id);
        return {'transaction_id': id, 'message': 'Apagado.'};
      case 'suggestion.confirm':
        return _confirmSuggestion(a);
      case 'transaction.settle':
        final tx = await _transaction(a['id'] as String) ??
            (throw StateError('O lançamento não existe mais.'));
        final meta = app.transactionMetadata[tx.id] ??
            TransactionMetadata(transactionId: tx.id);
        if (!meta.isPending) {
          return {'transaction_id': tx.id, 'message': 'Já estava pago.'};
        }
        await app.updateTransaction(tx, tx,
            metadata: TransactionMetadata.fromMap(
                {...meta.toMap(), 'status': 'paid'}));
        return {'transaction_id': tx.id, 'message': 'Marcado como pago.'};
      case 'recurring.pay':
      case 'recurring.skip':
        return _completeRecurring(c, a);
      case 'recurring.add':
        final id = 'assistant-rec:${c.id}';
        if (app.recurring.any((r) => r.id == id)) {
          return {'recurring_id': id, 'message': 'Já estava cadastrada.'};
        }
        final account = _account(a['account_id']);
        _category(a['category_id']);
        final first = _day(a['first_date'] as String?);
        await app.addRecurring(RecurringPayment(
            id: id,
            name: a['name'] as String,
            accountId: account.id,
            categoryId: a['category_id'] as String,
            amount: _reais(a['amount_cents']),
            paymentType: a['type'] as String,
            freqVal: (a['freq_val'] as num).toInt(),
            freqUnit: a['freq_unit'] as String,
            startDate: first,
            nextDate: first,
            endDate:
                a['end_date'] == null ? null : _day(a['end_date'] as String?),
            recurringType: a['kind'] as String? ?? 'subscription',
            iofPercent: (a['iof_percent'] as num?)?.toDouble(),
            foreign: a['foreign'] == null
                ? null
                : ForeignIncome.fromJson(
                    Map<String, dynamic>.from(a['foreign'] as Map)),
            splitWith: a['split_with'] == null
                ? null
                : AppProvider.splitNames(
                    List<String>.from(a['split_with'] as List))));
        return {'recurring_id': id, 'message': 'Recorrente cadastrada.'};
      case 'recurring.update':
        final r = _recurring(a['id']);
        final next = RecurringPayment.fromMap(r.toMap(),
            skippedOccurrences: r.skippedOccurrences);
        if (a['name'] != null) next.name = a['name'] as String;
        if (a['amount_cents'] != null) next.amount = _reais(a['amount_cents']);
        if (a['account_id'] != null)
          next.accountId = _account(a['account_id']).id;
        if (a['category_id'] != null) {
          _category(a['category_id']);
          next.categoryId = a['category_id'] as String;
        }
        if (a['next_date'] != null) {
          next.nextDate = _day(a['next_date'] as String?);
          next.nextOnly = null; // it was about the old date
        }
        if (a['end_date'] != null)
          next.endDate = _day(a['end_date'] as String?);
        await app.updateRecurring(next);
        return {'recurring_id': r.id, 'message': 'Recorrente alterada.'};
      case 'recurring.delete':
        final id = a['id'] as String;
        if (!app.recurring.any((r) => r.id == id)) {
          return {'recurring_id': id, 'message': 'Já não existia.'};
        }
        await app.deleteRecurring(id);
        return {'recurring_id': id, 'message': 'Recorrente excluída.'};
      case 'budget.set':
        _category(a['category_id']);
        final period = a['period'] as String? ?? 'monthly';
        final amount = _reais(a['amount_cents']);
        // One budget per category, as in the Orçamentos screen.
        final existing = app.budgetForCategory(a['category_id'] as String);
        if (existing != null) {
          await app
              .updateBudget(existing.copyWith(amount: amount, period: period));
          return {'budget_id': existing.id, 'message': 'Orçamento alterado.'};
        }
        final id = 'assistant-budget:${c.id}';
        await app.addBudget(Budget(
            id: id,
            categoryId: a['category_id'] as String,
            amount: amount,
            period: period,
            createdAt: DateTime.now()));
        return {'budget_id': id, 'message': 'Orçamento criado.'};
      case 'budget.delete':
        final id = a['id'] as String;
        if (!app.budgets.any((b) => b.id == id)) {
          return {'budget_id': id, 'message': 'Já não existia.'};
        }
        await app.deleteBudget(id);
        return {'budget_id': id, 'message': 'Orçamento removido.'};
      case 'category.add':
        final name = (a['name'] as String).trim();
        final type = a['type'] as String;
        final same = app.categories
            .where((x) =>
                x.type == type && x.name.toLowerCase() == name.toLowerCase())
            .firstOrNull;
        if (same != null) {
          return {'category_id': same.id, 'message': 'Já existia.'};
        }
        final id = 'assistant-cat:${c.id}';
        await app.addCategory(AppCategory(
            id: id,
            name: name,
            type: type,
            colorValue: _palette[app.categories.length % _palette.length]));
        return {'category_id': id, 'message': 'Categoria criada.'};
      case 'category.update':
        final cat = app.categories.where((x) => x.id == a['id']).firstOrNull ??
            (throw StateError('A categoria não existe mais.'));
        await app
            .updateCategory(cat.copyWith(name: (a['name'] as String).trim()));
        return {'category_id': cat.id, 'message': 'Categoria renomeada.'};
      case 'goal.move':
        final account = _account(a['account_id']);
        if (!app.savingsGoals.any((g) => g.id == a['goal_id'])) {
          throw StateError('O objetivo não existe mais.');
        }
        final deposit = a['direction'] == 'deposit';
        // Applied already by another device: one movement, not two.
        final moveId = 'assistant:${c.id}';
        if (await app.goalMovementExists(moveId)) {
          return {'message': 'Este movimento do objetivo já estava feito.'};
        }
        if (deposit) {
          await app.contributeToGoal(
              id: moveId,
              goalId: a['goal_id'] as String,
              fromAccountId: account.id,
              amount: _reais(a['amount_cents']),
              note: a['note'] as String? ?? '');
        } else {
          await app.withdrawFromGoal(
              id: moveId,
              goalId: a['goal_id'] as String,
              toAccountId: account.id,
              amount: _reais(a['amount_cents']),
              note: a['note'] as String? ?? '');
        }
        return {
          'message': deposit ? 'Guardado no objetivo.' : 'Retirado do objetivo.'
        };
      case 'invoice.pay':
        return _payInvoice(a, 'assistant:${c.id}');
      case 'request.undo':
        return _undo(a['request_id'] as String?,
            (a['undo'] as Map?)?.cast<String, Object?>());
      default:
        return await AssistantMoreCommands(app).handle(c.id, c.kind, a) ??
            await AssistantParityCommands(app).handle(c.id, c.kind, a) ??
            (throw StateError('Pedido desconhecido.'));
    }
  }

  /// Undoes request [requestId] with what it recorded. Used by Claude's
  /// undo_request and by the "Desfazer" button of the app's list.
  Future<Map<String, Object?>> _undo(
      String? requestId, Map<String, Object?>? undo) async {
    if (requestId == null || undo == null || !LedgerUndo.usable(undo)) {
      throw StateError(undo?['too_large'] == true
          ? 'Este pedido mexeu em dados demais para desfazer sozinho. Desfaça pelo app.'
          : 'Este pedido não guardou como ser desfeito (feito por uma versão anterior do app ou sem sincronização).');
    }
    await LedgerUndo.apply(await DBHelper.database, undo);
    await app.reloadFromStorage();
    try {
      await remote.markUndone(requestId, _deviceId ?? 'app');
    } catch (_) {
      // The server learns it on the next undo attempt (which then refuses).
    }
    return {'undone_request_id': requestId, 'message': 'Pedido desfeito.'};
  }

  /// The app's own "Desfazer" for one request of the list.
  Future<String> undoFromApp(String requestId) async {
    final data = await remote.undoData(requestId);
    final result = await _undo(requestId, data);
    return result['message'] as String;
  }

  static const _palette = [
    0xFF6366F1,
    0xFF14B8A6,
    0xFFF59E0B,
    0xFFEC4899,
    0xFF22C55E,
    0xFF3B82F6,
    0xFFEF4444,
    0xFF8B5CF6,
    0xFF06B6D4,
    0xFFF97316,
  ];

  RecurringPayment _recurring(Object? id) =>
      app.recurring.where((r) => r.id == id).firstOrNull ??
      (throw StateError('A recorrente não existe mais.'));

  /// Same as the Efetivar/Pular buttons; an amount different from the
  /// forecast corrects the created entry, so nothing stays open twice.
  Future<Map<String, Object?>> _completeRecurring(
      AssistantCommand c, Map<String, dynamic> a) async {
    final r = _recurring(a['id']);
    final expected = a['expected_date'] as String?;
    final next = r.nextActionDate;
    if (expected != null &&
        DateTime(next.year, next.month, next.day) !=
            _day(expected).copyWith(hour: 0)) {
      throw StateError(
          'A próxima ocorrência mudou (agora ${next.day}/${next.month}). Consulte de novo.');
    }
    if (c.kind == 'recurring.skip') {
      await app.skipNextRecurring(r);
      return {'recurring_id': r.id, 'message': 'Ocorrência pulada.'};
    }
    final before = app.transactions.map((t) => t.id).toSet();
    await app.markRecurringPaid(r);
    final created = (await DBHelper.getTransactions())
        .where((t) => !before.contains(t.id))
        .firstOrNull;
    if (created == null) {
      throw StateError('Nada foi efetivado: a ocorrência já estava resolvida.');
    }
    final cents = a['amount_cents'];
    if (cents != null && (_reais(cents) - created.amount).abs() >= .005) {
      await app.updateTransaction(
          created.copyWith(amount: _reais(cents)), created);
    }
    return {
      'transaction_id': created.id,
      'message': 'Efetivada${cents == null ? '' : ' com o valor real'}.'
    };
  }

  /// The invoice of the card, like the "Pagar fatura" button: a transfer
  /// tied to the cycle, never a new expense.
  Future<Map<String, Object?>> _payInvoice(
      Map<String, dynamic> a, String paymentId) async {
    final card = _account(a['card_id']);
    final from = _account(a['from_account_id']);
    if (card.type != 'credit') throw StateError('Não é um cartão de crédito.');
    // Applied already by another device: one payment, not two.
    if (await _transaction(paymentId) != null) {
      return {'message': 'Este pagamento de fatura já estava lançado.'};
    }
    // The invoice is the one open or closed on the day it was paid.
    final paidOn =
        a['date'] == null ? DateTime.now() : _day(a['date'] as String?);
    var cycle = BillingCycle.forDate(paidOn, card.statementDay, card.dueDay);
    if (a['closing_date'] != null) {
      cycle = BillingCycle.endingOn(
          _day(a['closing_date'] as String?), card.statementDay, card.dueDay);
    } else if (a['invoice'] != 'current') {
      cycle = BillingCycle.forDate(
          cycle.start.subtract(const Duration(days: 1)),
          card.statementDay,
          card.dueDay);
    }
    // With the older ones still open: the bank covers them first.
    final owed = (await CardInvoices.load(await DBHelper.database, card))
        .payable(cycle.end);
    final amount = a['amount_cents'] == null ? owed : _reais(a['amount_cents']);
    if (amount <= 0) {
      return {'message': 'Esta fatura não tem valor em aberto.'};
    }
    if (from.currency != card.currency) {
      throw StateError('Conta e cartão em moedas diferentes: pague pelo app.');
    }
    await app.addTransfer(
        id: paymentId,
        fromId: from.id,
        toId: card.id,
        fromAmount: amount,
        invoiceCycleEnd: cycle.end,
        occurredAt: paidOn,
        note: 'Pagamento da fatura ${card.name}');
    return {'message': 'Fatura paga: R\$ ${amount.toStringAsFixed(2)}.'};
  }

  Future<Map<String, Object?>> _confirmSuggestion(
      Map<String, dynamic> a) async {
    final sid = a['id'] as String;
    Future<Map<String, Object?>?> row() async {
      final rows = await (await DBHelper.database)
          .query('notification_suggestions', where: 'id = ?', whereArgs: [sid]);
      return rows.isEmpty ? null : rows.single;
    }

    var s = await row();
    if (s == null) {
      await PluggyInbox.instance?.sync();
      s = await row();
    }
    if (s == null) throw StateError('Sugestão não encontrada neste aparelho.');
    final txId = 'notification:$sid';
    if (s['status'] == 'confirmed') {
      return {
        'transaction_id': s['transaction_id'] ?? txId,
        'message': 'Já estava confirmada.'
      };
    }
    if (s['status'] != 'pending') {
      throw StateError('A sugestão já foi ignorada ou expirou.');
    }
    final type = a['type'] as String? ??
        (s['kind'] == 'refund' ? 'income' : s['kind'] as String);
    if (type != 'expense' && type != 'income') {
      throw StateError(
          'Esta sugestão parece uma transferência; registre com add_transfer e ignore a sugestão.');
    }
    final account = _account(a['account_id']);
    _category(a['category_id']);
    await app.addTransaction(
        AppTransaction(
            id: txId,
            type: type,
            amount: (s['amount_cents'] as int) / 100,
            description:
                a['description'] as String? ?? s['description'] as String,
            accountId: account.id,
            categoryId: a['category_id'] as String,
            date: DateTime.fromMillisecondsSinceEpoch(s['occurred_at'] as int),
            currency: account.currency,
            note: s['kind'] == 'refund' ? 'Estorno / reembolso revisado' : ''),
        metadata: TransactionMetadata(
            transactionId: txId,
            source: s['kind'] == 'refund' && type == 'income'
                ? 'notification_refund'
                : 'notification'),
        suggestionId: sid);
    unawaited(PluggyInbox.instance?.sync());
    return {
      'transaction_id': txId,
      'message': 'Sugestão confirmada e lançada.'
    };
  }
}
