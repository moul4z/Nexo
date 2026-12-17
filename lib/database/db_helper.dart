// lib/database/db_helper.dart
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' hide Transaction;
import 'package:intl/intl.dart';
import 'package:flutter/foundation.dart';
import '../models/models.dart';
import 'database_platform.dart';
import '../investments/investment_repository.dart';
import '../sync/ledger_capture.dart';
import '../services/notification_inbox.dart' show NotificationInbox;
import '../services/diagnostics.dart';

/// The file was written by a newer Nexo. Opening it with this version could
/// drop what the newer one stores, so it is refused and nothing is touched.
class NewerDatabaseException implements Exception {
  const NewerDatabaseException(this.fileVersion, this.appVersion);
  final int fileVersion, appVersion;
  @override
  String toString() =>
      'Este banco é de uma versão mais nova do Nexo (schema $fileVersion; este app usa $appVersion).';
}

class DBHelper {
  static Database? _db;
  static const int _version = 33;

  /// Public accessor for the current DB/backup schema version, so UI code
  /// (e.g. the Backup screen) never has to hardcode a copy that can drift
  /// out of sync with the real schema version.
  static int get schemaVersion => _version;

  /// One SQLite transaction that is also one named domain operation, so a
  /// future sync journal captures the whole change or none of it.
  static Future<T> operation<T>(
          String kind, Future<T> Function(DatabaseExecutor txn) body,
          {LedgerScope scope = LedgerScope.user}) async =>
      ledgerTransaction(await database, kind, body, scope: scope);

  static Future<void> close() async {
    await _db?.close();
    _db = null;
  }

  static Future<Database> get database async {
    _db ??= await _open();
    return _db!;
  }

  static Future<Database> _open() async {
    final path = await DatabasePlatform.path;
    await _copyBeforeUpgrade(path);
    final db = await openDatabase(path,
        version: _version,
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
        onDowngrade: (_, oldV, newV) =>
            throw NewerDatabaseException(oldV, newV));
    // A synced device must capture tables added by later schema versions
    // (CREATE TRIGGER IF NOT EXISTS: nothing changes when already present).
    if (await LedgerCapture.isInstalled(db)) {
      await LedgerCapture.ensureTriggers(db);
    }
    return db;
  }

  /// Folder of the copies made before a schema upgrade, beside the database.
  static const upgradeCopies = 'backups';
  static const _copyPrefix = 'antes-do-schema-';

  /// Before a schema upgrade touches the file, keeps a copy of it beside the
  /// database (the last three). The upgrades add tables and columns; the
  /// one that rebuilds a table (31) checks the copy row by row inside the
  /// same transaction. So a failure to copy is recorded and does not stop
  /// the app.
  static Future<void> _copyBeforeUpgrade(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) return;
      // Without a version nothing is created or migrated.
      final plain = await openDatabase(path, singleInstance: false);
      final int old;
      try {
        old = Sqflite.firstIntValue(
                await plain.rawQuery('PRAGMA user_version')) ??
            0;
        if (old <= 0 || old >= _version) return;
        // Everything committed goes into the main file before the copy.
        await plain.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      } finally {
        await plain.close();
      }
      final dir = Directory(p.join(p.dirname(path), upgradeCopies));
      await dir.create(recursive: true);
      final stamp = DateFormat('yyyyMMdd-HHmmss').format(DateTime.now());
      await file
          .copy(p.join(dir.path, '$_copyPrefix$_version-de-$old-$stamp.db'));
      final copies = [
        await for (final f in dir.list())
          if (f is File && p.basename(f.path).startsWith(_copyPrefix)) f
      ]..sort((a, b) => a.lastModifiedSync().compareTo(b.lastModifiedSync()));
      for (final extra
          in copies.take(copies.length > 3 ? copies.length - 3 : 0)) {
        await extra.delete();
      }
    } catch (e) {
      Diagnostics.note('banco', e);
    }
  }

  static Future<void> _onUpgrade(Database db, int oldV, int newV) async {
    if (oldV < 2) {
      try {
        await db.execute(
            'ALTER TABLE accounts ADD COLUMN exclude_from_total INTEGER NOT NULL DEFAULT 0');
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
      try {
        await db.execute(
            "ALTER TABLE recurring_payments ADD COLUMN payment_type TEXT NOT NULL DEFAULT 'expense'");
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
    }
    if (oldV < 3) {
      try {
        await db.execute(
            "ALTER TABLE recurring_payments ADD COLUMN reminder_time TEXT NOT NULL DEFAULT '09:00'");
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
    }
    if (oldV < 4) {
      try {
        await db.execute(
            "ALTER TABLE transactions ADD COLUMN currency TEXT NOT NULL DEFAULT ''");
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
    }
    if (oldV < 5) {
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS assets (
            id TEXT PRIMARY KEY, name TEXT NOT NULL, value REAL NOT NULL,
            currency TEXT NOT NULL DEFAULT 'EGP',
            notes TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL
          )''');
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
    }
    if (oldV < 6) {
      try {
        await db.execute('ALTER TABLE accounts ADD COLUMN gold_karat INTEGER');
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
      try {
        await db.execute('ALTER TABLE accounts ADD COLUMN gold_grams REAL');
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
    }
    if (oldV < 7) {
      try {
        await db.execute(
            'ALTER TABLE recurring_payments ADD COLUMN early_reminder_enabled INTEGER NOT NULL DEFAULT 0');
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
    }
    if (oldV < 8) {
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS budgets (
            id TEXT PRIMARY KEY,
            category_id TEXT NOT NULL,
            amount REAL NOT NULL,
            period TEXT NOT NULL DEFAULT 'monthly',
            created_at TEXT NOT NULL
          )''');
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS recurring_history (
            id TEXT PRIMARY KEY,
            recurring_id TEXT NOT NULL,
            action TEXT NOT NULL,
            date TEXT NOT NULL,
            amount REAL NOT NULL,
            currency TEXT NOT NULL
          )''');
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
      try {
        await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_rh_recurring_id ON recurring_history(recurring_id)');
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
    }
    // v8 → v9: category icon + lended_money reminders
    if (oldV < 9) {
      try {
        await db.execute(
            'ALTER TABLE categories ADD COLUMN icon_code_point INTEGER NOT NULL DEFAULT 0');
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
      try {
        await db.execute(
            'ALTER TABLE lended_money ADD COLUMN reminder_enabled INTEGER NOT NULL DEFAULT 0');
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
      try {
        await db.execute(
            "ALTER TABLE lended_money ADD COLUMN reminder_time TEXT NOT NULL DEFAULT '09:00'");
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
    }
    // v9 → v10: lended money becomes account-based (per-person ledger)
    if (oldV < 10) {
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS lended_people (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            color_value INTEGER NOT NULL,
            notes TEXT NOT NULL DEFAULT '',
            created_at TEXT NOT NULL
          )''');
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
      try {
        await db.execute('ALTER TABLE lended_money ADD COLUMN person_id TEXT');
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
      // Backfill: create one LendedPerson per distinct legacy person_name,
      // then point every lended_money row at the matching person_id.
      try {
        final rows = await db.rawQuery(
            'SELECT DISTINCT person_name FROM lended_money WHERE person_id IS NULL');
        final nameToId = <String, String>{};
        var colorIdx = 0;
        const palette = [
          0xFF6750A4,
          0xFF1565C0,
          0xFF2E7D32,
          0xFFC62828,
          0xFFE65100,
          0xFF00838F,
          0xFF6A1B9A,
          0xFF37474F,
          0xFFAD1457,
          0xFF827717,
        ];
        for (final row in rows) {
          final name = row['person_name'] as String?;
          if (name == null || name.trim().isEmpty) continue;
          if (nameToId.containsKey(name)) continue;
          final id =
              'legacy_${DateTime.now().microsecondsSinceEpoch}_$colorIdx';
          nameToId[name] = id;
          await db.insert('lended_people', {
            'id': id,
            'name': name,
            'color_value': palette[colorIdx % palette.length],
            'notes': '',
            'created_at': DateTime.now().toIso8601String(),
          });
          colorIdx++;
        }
        for (final entry in nameToId.entries) {
          await db.update('lended_money', {'person_id': entry.value},
              where: 'person_name = ? AND person_id IS NULL',
              whereArgs: [entry.key]);
        }
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }

      // Catch-all: any row that still has no person_id (e.g. a null/blank
      // legacy person_name) gets bucketed into a single "Unknown" person
      // instead of being silently dropped by the table rebuild below.
      try {
        final orphans = await db.rawQuery(
            'SELECT COUNT(*) AS c FROM lended_money WHERE person_id IS NULL');
        final orphanCount = (orphans.first['c'] as int?) ?? 0;
        if (orphanCount > 0) {
          final unknownId =
              'legacy_unknown_${DateTime.now().microsecondsSinceEpoch}';
          await db.insert('lended_people', {
            'id': unknownId,
            'name': 'Unknown',
            'color_value': 0xFF757575,
            'notes': '',
            'created_at': DateTime.now().toIso8601String(),
          });
          await db.update('lended_money', {'person_id': unknownId},
              where: 'person_id IS NULL');
        }
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }

      // The upgraded `lended_money` table still physically carries the old
      // `person_name TEXT NOT NULL` column (SQLite can't drop a NOT NULL
      // constraint via ALTER TABLE). LendedMoney.toMap() no longer writes
      // person_name at all, so every new insert on an upgraded DB was
      // failing the NOT NULL check and throwing silently — "Add Record"
      // looked like it did nothing. Rebuild the table to match the fresh-
      // install schema exactly (no person_name column) and copy rows over.
      //
      // Run as one transaction so a failure partway through (e.g. device
      // killed mid-migration) can't leave the DB with `lended_money` dropped
      // but `lended_money_new` not yet renamed — either the whole rebuild
      // commits, or none of it does and the original table survives intact
      // for the next launch to retry.
      try {
        final cols = await db.rawQuery('PRAGMA table_info(lended_money)');
        final hasPersonName = cols.any((c) => c['name'] == 'person_name');
        if (hasPersonName) {
          await db.transaction((txn) async {
            await txn.execute('''
              CREATE TABLE lended_money_new (
                id TEXT PRIMARY KEY, person_id TEXT NOT NULL, amount REAL NOT NULL,
                type TEXT NOT NULL, account_id TEXT, is_settled INTEGER NOT NULL DEFAULT 0,
                date TEXT NOT NULL, due_date TEXT, notes TEXT NOT NULL DEFAULT '',
                reminder_enabled INTEGER NOT NULL DEFAULT 0,
                reminder_time TEXT NOT NULL DEFAULT '09:00'
              )''');
            await txn.execute('''
              INSERT INTO lended_money_new
                (id, person_id, amount, type, account_id, is_settled, date,
                 due_date, notes, reminder_enabled, reminder_time)
              SELECT id, person_id, amount, type, account_id, is_settled, date,
                     due_date, notes, reminder_enabled, reminder_time
              FROM lended_money
              WHERE person_id IS NOT NULL
            ''');
            await txn.execute('DROP TABLE lended_money');
            await txn
                .execute('ALTER TABLE lended_money_new RENAME TO lended_money');
          });
        }
      } catch (e) {
        // If this ever fails, the old person_name-carrying table survives
        // untouched (transaction rolled back) and inserts will keep failing
        // until it's retried on a future launch. Surface it loudly in debug
        // builds instead of failing completely silently.
        // ignore: avoid_print
        // ignore: avoid_print
        print('Nexo DB migration warning: lended_money rebuild failed');
      }
    }
    // v10 → v11: savings goals and contributions
    if (oldV < 11) {
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS savings_goals (
            id TEXT PRIMARY KEY, name TEXT NOT NULL, target_amount REAL NOT NULL,
            current_amount REAL NOT NULL DEFAULT 0, currency TEXT NOT NULL,
            target_date TEXT, color_value INTEGER NOT NULL,
            is_completed INTEGER NOT NULL DEFAULT 0,
            created_at TEXT NOT NULL, completed_at TEXT
          )''');
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS savings_contributions (
            id TEXT PRIMARY KEY, goal_id TEXT NOT NULL, amount REAL NOT NULL,
            account_id TEXT NOT NULL, type TEXT NOT NULL, date TEXT NOT NULL,
            note TEXT NOT NULL DEFAULT ''
          )''');
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
    }
    // v11 → v12: recurring subscriptions vs installments
    if (oldV < 12) {
      try {
        await db.execute(
            "ALTER TABLE recurring_payments ADD COLUMN recurring_type TEXT NOT NULL DEFAULT 'subscription'");
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
    }
    if (oldV < 13) {
      try {
        await db.execute('''
          CREATE TABLE net_worth_snapshots (
            id TEXT PRIMARY KEY,
            date TEXT NOT NULL,
            total_accounts REAL NOT NULL,
            total_assets REAL NOT NULL,
            net_worth REAL NOT NULL,
            currency TEXT NOT NULL
          )''');
        await db.execute(
            'CREATE UNIQUE INDEX idx_nws_date ON net_worth_snapshots(date)');
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
    }
    if (oldV < 14) {
      try {
        await db
            .execute("ALTER TABLE accounts ADD COLUMN card_holder_name TEXT");
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
      try {
        await db
            .execute("ALTER TABLE accounts ADD COLUMN card_number_last4 TEXT");
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
      try {
        await db.execute("ALTER TABLE accounts ADD COLUMN card_expiry TEXT");
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
      try {
        await db
            .execute("ALTER TABLE accounts ADD COLUMN statement_day INTEGER");
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
      try {
        await db.execute("ALTER TABLE accounts ADD COLUMN due_day INTEGER");
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
      try {
        await db.execute("ALTER TABLE accounts ADD COLUMN credit_limit REAL");
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
      try {
        await db
            .execute("ALTER TABLE accounts ADD COLUMN min_payment_amount REAL");
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
      try {
        await db.execute(
            "ALTER TABLE accounts ADD COLUMN min_payment_percent REAL");
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
      try {
        await db.execute(
            "ALTER TABLE accounts ADD COLUMN credit_reminder_enabled INTEGER NOT NULL DEFAULT 0");
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
      try {
        await db.execute(
            "ALTER TABLE accounts ADD COLUMN credit_reminder_time TEXT NOT NULL DEFAULT '09:00'");
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
    }
    if (oldV < 15) {
      try {
        await db.execute(
            "ALTER TABLE categories ADD COLUMN order_index INTEGER NOT NULL DEFAULT 0");
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
    }
    if (oldV < 16) {
      try {
        await db.execute(
            "ALTER TABLE accounts ADD COLUMN credit_early_reminder_enabled INTEGER NOT NULL DEFAULT 0");
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
    }
    if (oldV < 17) {
      try {
        await db
            .execute('ALTER TABLE accounts ADD COLUMN linked_account_id TEXT');
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
      try {
        await db.execute(
            'ALTER TABLE accounts ADD COLUMN order_index INTEGER DEFAULT 0');
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
    }
    if (oldV < 18) {
      try {
        await db.execute(
            'ALTER TABLE accounts ADD COLUMN exclude_from_bank_total INTEGER NOT NULL DEFAULT 0');
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
    }
    if (oldV < 19) {
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS loans (
            id TEXT PRIMARY KEY, name TEXT NOT NULL, principal REAL NOT NULL,
            currency TEXT NOT NULL DEFAULT 'EGP',
            start_date TEXT NOT NULL, end_date TEXT NOT NULL,
            interest_rate REAL,
            account_id TEXT,
            reminder_enabled INTEGER NOT NULL DEFAULT 0,
            reminder_day INTEGER NOT NULL DEFAULT 1,
            reminder_time TEXT NOT NULL DEFAULT '09:00',
            is_settled INTEGER NOT NULL DEFAULT 0,
            notes TEXT NOT NULL DEFAULT '',
            created_at TEXT NOT NULL
          )''');
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS loan_payments (
            id TEXT PRIMARY KEY,
            loan_id TEXT NOT NULL,
            date TEXT NOT NULL,
            amount REAL NOT NULL,
            currency TEXT NOT NULL,
            account_id TEXT,
            notes TEXT NOT NULL DEFAULT ''
          )''');
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
      try {
        await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_lp_loan_id ON loan_payments(loan_id)');
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
    }
    if (oldV < 21) await _ensureFinanceSchema(db);
    if (oldV < 22) await _createImportRules(db);
    if (oldV < 23) await _createSuggestions(db);
    if (oldV < 24) await InvestmentRepository.createSchema(db);
    if (oldV < 28) await InvestmentRepository.addCurrency(db);
    if (oldV < 29) await schema29(db);
    if (oldV < 30) await schema30(db);
    if (oldV < 27) await createSharedSettings(db);
    if (oldV < 26) {
      // Kind of spending of a category (envelopes by share of income).
      final columns = await db.rawQuery('PRAGMA table_info(categories)');
      if (!columns.any((c) => c['name'] == 'envelope')) {
        await db.execute('ALTER TABLE categories ADD COLUMN envelope TEXT');
      }
    }
    if (oldV >= 24 && oldV < 25) {
      await db.execute(
          'ALTER TABLE investments ADD COLUMN archived INTEGER NOT NULL DEFAULT 0');
      await db.execute(
          'ALTER TABLE investment_operations ADD COLUMN cash_account_id TEXT');
    }
    if (oldV < 20) {
      try {
        await db
            .execute('ALTER TABLE loans ADD COLUMN transfer_account_id TEXT');
      } catch (e) {
        debugPrint('Migration v$oldV step failed');
      }
    }
    // Last: it copies every column the steps above may have just added.
    if (oldV < 31) await schema31(db);
    if (oldV < 32) await schema32(db);
    if (oldV < 33) await schema33(db);
  }

  static Future<void> _ensureFinanceSchema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS transaction_metadata (
        transaction_id TEXT PRIMARY KEY,
        subcategory TEXT NOT NULL DEFAULT '',
        status TEXT NOT NULL DEFAULT 'paid',
        due_date TEXT,
        expense_class TEXT NOT NULL DEFAULT 'normal',
        exclude_from_spending INTEGER NOT NULL DEFAULT 0,
        installment_current INTEGER,
        installment_total INTEGER,
        source TEXT NOT NULL DEFAULT 'manual'
      )
    ''');

    final columns =
        await db.rawQuery('PRAGMA table_info(transaction_metadata)');
    final names = columns.map((e) => e['name']).toSet();

    Future<void> add(String name, String sql) async {
      if (!names.contains(name)) await db.execute(sql);
    }

    await add('affects_balance',
        'ALTER TABLE transaction_metadata ADD COLUMN affects_balance INTEGER NOT NULL DEFAULT 1');
    await add(
      'expense_class',
      "ALTER TABLE transaction_metadata ADD COLUMN expense_class TEXT NOT NULL DEFAULT 'normal'",
    );
    await add(
      'exclude_from_spending',
      'ALTER TABLE transaction_metadata ADD COLUMN exclude_from_spending INTEGER NOT NULL DEFAULT 0',
    );
    await add(
      'installment_current',
      'ALTER TABLE transaction_metadata ADD COLUMN installment_current INTEGER',
    );
    await add(
      'installment_total',
      'ALTER TABLE transaction_metadata ADD COLUMN installment_total INTEGER',
    );
    await add(
      'source',
      "ALTER TABLE transaction_metadata ADD COLUMN source TEXT NOT NULL DEFAULT 'manual'",
    );

    await db.execute('''CREATE TABLE IF NOT EXISTS card_invoice_payments (
      id TEXT PRIMARY KEY, card_id TEXT NOT NULL, cycle_end TEXT NOT NULL,
      amount REAL NOT NULL, paid_at TEXT NOT NULL)''');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_invoice_payment_cycle ON card_invoice_payments(card_id, cycle_end)');
    await db.execute('''CREATE TRIGGER IF NOT EXISTS delete_transaction_metadata
      AFTER DELETE ON transactions BEGIN
        DELETE FROM transaction_metadata WHERE transaction_id = OLD.id;
      END''');
  }

  static Future<void> _createSuggestions(Database db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS notification_suggestions (
      id TEXT PRIMARY KEY, app_id TEXT NOT NULL, amount_cents INTEGER NOT NULL,
      description TEXT NOT NULL, kind TEXT NOT NULL, medium TEXT NOT NULL,
      occurred_at INTEGER NOT NULL, status TEXT NOT NULL DEFAULT 'pending',
      transaction_id TEXT
    )''');
  }

  static Future<void> confirmSuggestion(
      DatabaseExecutor db, String id, String transactionId) async {
    final changed = await db.update('notification_suggestions',
        {'status': 'confirmed', 'transaction_id': transactionId},
        where: 'id = ? AND status = ? AND occurred_at >= ?',
        whereArgs: [
          id,
          'pending',
          DateTime.now()
              .subtract(NotificationInbox.windowFor(id))
              .millisecondsSinceEpoch
        ]);
    if (changed != 1) throw StateError('Sugestão já resolvida ou expirada.');
  }

  /// Planning settings that are the same on every device (reference
  /// income, shares per kind of spending, week start, set-aside goals).
  /// Synced like any ledger table; each row is one setting as JSON.
  static Future<void> createSharedSettings(DatabaseExecutor db) =>
      db.execute('''CREATE TABLE IF NOT EXISTS shared_settings (
        key TEXT PRIMARY KEY, value TEXT NOT NULL, updated_at TEXT NOT NULL
      )''');

  /// key → JSON text of each shared setting this ledger has.
  static Future<Map<String, String>> getSharedSettings() async {
    final rows = await (await database).query('shared_settings');
    return {for (final r in rows) r['key'] as String: r['value'] as String};
  }

  /// Writes several shared settings as one operation [kind].
  static Future<void> saveSharedSettings(
          Map<String, Object?> values, String kind) =>
      operation(kind, (txn) async {
        final now = DateTime.now().toUtc().toIso8601String();
        for (final e in values.entries) {
          final row = {
            'value': jsonEncode(e.value),
            'updated_at': now,
          };
          final changed = await txn.update('shared_settings', row,
              where: 'key = ?', whereArgs: [e.key]);
          if (changed == 0) {
            await txn.insert('shared_settings', {'key': e.key, ...row});
          }
        }
      });

  static Future<void> _createImportRules(Database db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS import_rules (
      id TEXT PRIMARY KEY, pattern TEXT NOT NULL, type TEXT NOT NULL,
      category_id TEXT NOT NULL, subcategory TEXT NOT NULL DEFAULT ''
    )''');
  }

  static Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE accounts (
        id TEXT PRIMARY KEY, name TEXT NOT NULL, type TEXT NOT NULL,
        balance REAL NOT NULL, currency TEXT NOT NULL DEFAULT 'EGP',
        color_value INTEGER NOT NULL, exclude_from_total INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        gold_karat INTEGER,
        gold_grams REAL,
        card_holder_name TEXT,
        card_number_last4 TEXT,
        card_expiry TEXT,
        statement_day INTEGER,
        due_day INTEGER,
        credit_limit REAL,
        min_payment_amount REAL,
        min_payment_percent REAL,
        credit_reminder_enabled INTEGER NOT NULL DEFAULT 0,
        credit_reminder_time TEXT DEFAULT '09:00',
        credit_early_reminder_enabled INTEGER DEFAULT 0,
        linked_account_id TEXT,
        order_index INTEGER DEFAULT 0,
        exclude_from_bank_total INTEGER NOT NULL DEFAULT 0
      )''');
    await db.execute('''
      CREATE TABLE categories (
        id TEXT PRIMARY KEY, name TEXT NOT NULL,
        type TEXT NOT NULL, color_value INTEGER NOT NULL,
        icon_code_point INTEGER NOT NULL DEFAULT 0,
        order_index INTEGER NOT NULL DEFAULT 0,
        envelope TEXT
      )''');
    await db.execute('''
      CREATE TABLE transactions (
        id TEXT PRIMARY KEY, type TEXT NOT NULL, amount REAL NOT NULL,
        description TEXT NOT NULL, account_id TEXT NOT NULL,
        category_id TEXT NOT NULL, date TEXT NOT NULL,
        note TEXT NOT NULL DEFAULT '',
        currency TEXT NOT NULL DEFAULT ''
      )''');
    await db.execute('''
      CREATE TABLE recurring_payments (
        id TEXT PRIMARY KEY, name TEXT NOT NULL, account_id TEXT NOT NULL,
        category_id TEXT NOT NULL, amount REAL NOT NULL,
        payment_type TEXT NOT NULL DEFAULT 'expense',
        freq_val INTEGER NOT NULL DEFAULT 1, freq_unit TEXT NOT NULL DEFAULT 'months',
        start_date TEXT NOT NULL, next_date TEXT NOT NULL, end_date TEXT,
        paid_payments INTEGER NOT NULL DEFAULT 0,
        reminder_enabled INTEGER NOT NULL DEFAULT 0,
        reminder_time TEXT NOT NULL DEFAULT '09:00',
        early_reminder_enabled INTEGER NOT NULL DEFAULT 0,
        notes TEXT NOT NULL DEFAULT '',
        recurring_type TEXT NOT NULL DEFAULT 'subscription'
      )''');
    await db.execute('''
      CREATE TABLE wishlist (
        id TEXT PRIMARY KEY, name TEXT NOT NULL, target_price REAL NOT NULL,
        priority TEXT NOT NULL, is_purchased INTEGER NOT NULL DEFAULT 0,
        notes TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL
      )''');
    // LEGACY: orphaned table from pre-v5 schema. Not used by any live CRUD —
    // all asset operations target the 'assets' table (created in v5 migration).
    // Retained here because SQLite cannot safely DROP TABLE mid-migration-chain.
    await db.execute('''
      CREATE TABLE asset_items (
        id TEXT PRIMARY KEY, name TEXT NOT NULL, value REAL NOT NULL,
        color_value INTEGER NOT NULL, notes TEXT, created_at TEXT NOT NULL
      )''');
    await db.execute('''
      CREATE TABLE net_worth_snapshots (
        id TEXT PRIMARY KEY,
        date TEXT NOT NULL,
        total_accounts REAL NOT NULL,
        total_assets REAL NOT NULL,
        net_worth REAL NOT NULL,
        currency TEXT NOT NULL
      )''');
    await db.execute(
        'CREATE UNIQUE INDEX idx_nws_date ON net_worth_snapshots(date)');
    await db.execute('''
      CREATE TABLE lended_people (
        id TEXT PRIMARY KEY, name TEXT NOT NULL,
        color_value INTEGER NOT NULL,
        notes TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL
      )''');
    await db.execute('''
      CREATE TABLE lended_money (
        id TEXT PRIMARY KEY, person_id TEXT NOT NULL, amount REAL NOT NULL,
        type TEXT NOT NULL, account_id TEXT, is_settled INTEGER NOT NULL DEFAULT 0,
        date TEXT NOT NULL, due_date TEXT, notes TEXT NOT NULL DEFAULT '',
        reminder_enabled INTEGER NOT NULL DEFAULT 0,
        reminder_time TEXT NOT NULL DEFAULT '09:00'
      )''');
    await db.execute('''
      CREATE TABLE assets (
        id TEXT PRIMARY KEY, name TEXT NOT NULL, value REAL NOT NULL,
        currency TEXT NOT NULL DEFAULT 'EGP',
        notes TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL
      )''');
    await db.execute('''
      CREATE TABLE budgets (
        id TEXT PRIMARY KEY,
        category_id TEXT NOT NULL,
        amount REAL NOT NULL,
        period TEXT NOT NULL DEFAULT 'monthly',
        created_at TEXT NOT NULL
      )''');
    await db.execute('''
      CREATE TABLE recurring_history (
        id TEXT PRIMARY KEY,
        recurring_id TEXT NOT NULL,
        action TEXT NOT NULL,
        date TEXT NOT NULL,
        amount REAL NOT NULL,
        currency TEXT NOT NULL
      )''');
    await db.execute('''
      CREATE TABLE savings_goals (
        id TEXT PRIMARY KEY, name TEXT NOT NULL, target_amount REAL NOT NULL,
        current_amount REAL NOT NULL DEFAULT 0, currency TEXT NOT NULL,
        target_date TEXT, color_value INTEGER NOT NULL,
        is_completed INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL, completed_at TEXT
      )''');
    await db.execute('''
      CREATE TABLE savings_contributions (
        id TEXT PRIMARY KEY, goal_id TEXT NOT NULL, amount REAL NOT NULL,
        account_id TEXT NOT NULL, type TEXT NOT NULL, date TEXT NOT NULL,
        note TEXT NOT NULL DEFAULT ''
      )''');
    await db.execute(
        'CREATE INDEX idx_rh_recurring_id ON recurring_history(recurring_id)');

    await db.execute('''
      CREATE TABLE loans (
        id TEXT PRIMARY KEY, name TEXT NOT NULL, principal REAL NOT NULL,
        currency TEXT NOT NULL DEFAULT 'EGP',
        start_date TEXT NOT NULL, end_date TEXT NOT NULL,
        interest_rate REAL,
        account_id TEXT,
        transfer_account_id TEXT,
        reminder_enabled INTEGER NOT NULL DEFAULT 0,
        reminder_day INTEGER NOT NULL DEFAULT 1,
        reminder_time TEXT NOT NULL DEFAULT '09:00',
        is_settled INTEGER NOT NULL DEFAULT 0,
        notes TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL
      )''');
    await db.execute('''
      CREATE TABLE loan_payments (
        id TEXT PRIMARY KEY,
        loan_id TEXT NOT NULL,
        date TEXT NOT NULL,
        amount REAL NOT NULL,
        currency TEXT NOT NULL,
        account_id TEXT,
        notes TEXT NOT NULL DEFAULT ''
      )''');
    await db.execute('CREATE INDEX idx_lp_loan_id ON loan_payments(loan_id)');

    await _ensureFinanceSchema(db);
    await _createImportRules(db);
    await _createSuggestions(db);
    await InvestmentRepository.createSchema(db);
    await createSharedSettings(db);
    await schema29(db);
    await schema30(db);
    await schema31(db); // the operations are born with the events
    await schema32(db);
    await schema33(db);
    await _insertDefaults(db);
  }

  /// 1.18: only adds columns. The bank's details of each suggestion (local
  /// to this device), and synced fields: import rules that register by
  /// themselves (with a destination account for transfers), the IOF of a
  /// subscription paid abroad, a bill split with people every month, the
  /// card's revolving rate and a budget aimed at a subcategory.
  static Future<void> schema29(DatabaseExecutor db) async {
    Future<void> add(String table, String column, String type) async {
      final columns = await db.rawQuery('PRAGMA table_info($table)');
      if (!columns.any((c) => c['name'] == column)) {
        await db.execute('ALTER TABLE $table ADD COLUMN $column $type');
      }
    }

    for (final (column, type) in const [
      ('direction', 'TEXT'),
      ('bank_account_id', 'TEXT'),
      ('nexo_account_id', 'TEXT'),
      ('bank', 'TEXT'),
      ('operation_ref', 'TEXT'),
      ('payment_ref', 'TEXT'),
      ('same_owner', 'INTEGER'),
      ('counterparty', 'TEXT'),
      // The decision the server last heard from this device, so only what
      // changed here is sent; and "the person undid the app's decision".
      ('sent_status', 'TEXT'),
      ('manual', 'INTEGER'),
    ]) {
      await add('notification_suggestions', column, type);
    }
    await add('import_rules', 'auto', 'INTEGER NOT NULL DEFAULT 0');
    await add('import_rules', 'target_account_id', 'TEXT');
    await add('recurring_payments', 'iof_percent', 'REAL');
    await add('recurring_payments', 'split_json', 'TEXT');
    await add('accounts', 'interest_monthly_percent', 'REAL');
    await add('budgets', 'subcategory', "TEXT NOT NULL DEFAULT ''");
  }

  /// 1.20: only adds columns, all synced: a pay in another currency, a
  /// different day or amount for one occurrence, and how a fixed income
  /// asset earns.
  static Future<void> schema32(DatabaseExecutor db) async {
    for (final (table, column) in const [
      ('recurring_payments', 'foreign_json'),
      ('recurring_payments', 'override_json'),
      ('investments', 'yield_json'),
    ]) {
      final columns = await db.rawQuery('PRAGMA table_info($table)');
      if (!columns.any((c) => c['name'] == column)) {
        await db.execute('ALTER TABLE $table ADD COLUMN $column TEXT');
      }
    }
  }

  /// 1.21: only adds a column, synced: what was found about a wish (deadline,
  /// what it must have, prices seen).
  static Future<void> schema33(DatabaseExecutor db) async {
    final columns = await db.rawQuery('PRAGMA table_info(wishlist)');
    if (!columns.any((c) => c['name'] == 'research_json')) {
      await db.execute('ALTER TABLE wishlist ADD COLUMN research_json TEXT');
    }
  }

  /// 1.19: only adds a column, local to this device. The bank stopped
  /// returning a movement that was pending there (cancelled, or back later
  /// under another id): it leaves the review list and is never deleted.
  static Future<void> schema30(DatabaseExecutor db) async {
    final columns =
        await db.rawQuery('PRAGMA table_info(notification_suggestions)');
    if (!columns.any((c) => c['name'] == 'vanished')) {
      await db.execute('ALTER TABLE notification_suggestions '
          'ADD COLUMN vanished INTEGER NOT NULL DEFAULT 0');
    }
  }

  /// 1.19: corporate events of an asset (desdobramento, grupamento,
  /// bonificação). SQLite cannot widen a CHECK, so `investment_operations`
  /// is rebuilt: the same columns and rows, compared row by row before the
  /// old table goes, then its index and sync triggers as they were. All in
  /// the upgrade's transaction: any failure leaves the file as it was.
  static Future<void> schema31(DatabaseExecutor db) async {
    // Also only adds a column: the name a person's Pix shows (synced).
    final people = await db.rawQuery('PRAGMA table_info(lended_people)');
    if (people.isNotEmpty && !people.any((c) => c['name'] == 'pix_name')) {
      await db.execute('ALTER TABLE lended_people ADD COLUMN pix_name TEXT');
    }
    const table = 'investment_operations';
    final found = await db.rawQuery(
        "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = ?",
        [table]);
    if (found.isEmpty ||
        (found.single['sql'] as String)
            .contains(InvestmentRepository.eventsCheck)) {
      return;
    }
    final triggers = await db.rawQuery(
        "SELECT sql FROM sqlite_master WHERE type = 'trigger' "
        'AND tbl_name = ? AND sql IS NOT NULL',
        [table]);
    const columns = 'id, investment_id, kind, quantity, cents, date, '
        'created_at, cash_account_id, brl_cents, tax_cents';
    await InvestmentRepository.createOperations(db, '${table}_v31');
    await db.execute(
        'INSERT INTO ${table}_v31 ($columns) SELECT $columns FROM $table');
    Future<int> count(String sql) async =>
        Sqflite.firstIntValue(await db.rawQuery(sql)) ?? -1;
    final before = await count('SELECT COUNT(*) FROM $table');
    final after = await count('SELECT COUNT(*) FROM ${table}_v31');
    final differ = await count('SELECT COUNT(*) FROM ('
        'SELECT $columns FROM $table EXCEPT SELECT $columns FROM ${table}_v31)');
    if (before != after || differ != 0) {
      throw StateError('schema31: a cópia das operações não confere');
    }
    await db.execute('DROP TABLE $table');
    await db.execute('ALTER TABLE ${table}_v31 RENAME TO $table');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS investment_ops_asset ON $table(investment_id)');
    for (final t in triggers) {
      await db.execute(t['sql'] as String);
    }
  }

  static Future<void> _insertDefaults(Database db) async {
    const cats = [
      ('food_exp', 'Food & Dining', 'expense', 0xFFE65100),
      ('transport', 'Transport', 'expense', 0xFF1565C0),
      ('shopping', 'Shopping', 'expense', 0xFF7D5260),
      ('bills', 'Bills & Utilities', 'expense', 0xFF827717),
      ('health', 'Health', 'expense', 0xFF2E7D32),
      ('entertainment', 'Entertainment', 'expense', 0xFF6750A4),
      ('education', 'Education', 'expense', 0xFF37474F),
      ('other_exp', 'Other', 'expense', 0xFF546E7A),
      ('salary', 'Salary', 'income', 0xFF1B5E20),
      ('freelance', 'Freelance', 'income', 0xFF0D47A1),
      ('business', 'Business', 'income', 0xFF4A148C),
      ('investment', 'Investment', 'income', 0xFF1A237E),
      ('gift', 'Gift', 'income', 0xFF880E4F),
    ];
    for (final c in cats) {
      await db.insert('categories', {
        'id': c.$1,
        'name': c.$2,
        'type': c.$3,
        'color_value': c.$4,
      });
    }
  }

  // ── Accounts ─────────────────────────────────────────────────────────
  static Future<List<Account>> getAccounts() async {
    final db = await database;
    final rows = await db.query('accounts', orderBy: 'order_index ASC');
    return rows.map(Account.fromMap).toList();
  }

  static Future<void> insertAccount(Account a) => operation(
      'account.insert',
      (txn) => txn.insert('accounts', a.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace));
  static Future<void> validateInvestmentCashAccount(
      DatabaseExecutor db, Account a) async {
    // A linked account keeps the currency of its assets: dollar stocks move
    // a dollar account.
    final linked = await db.rawQuery(
        'SELECT DISTINCT i.currency AS currency FROM investment_operations o '
        'JOIN investments i ON i.id = o.investment_id WHERE o.cash_account_id=?',
        [a.id]);
    if (linked.isEmpty) return;
    if (['credit', 'gold'].contains(a.type) ||
        linked.any((r) => (r['currency'] ?? 'BRL') != a.currency)) {
      throw FormatException(
          'Esta conta está vinculada a investimentos e precisa continuar como conta de saldo em ${linked.first['currency'] ?? 'BRL'}.');
    }
  }

  static Future<void> updateAccount(Account a) =>
      operation('account.update', (txn) async {
        await validateInvestmentCashAccount(txn, a);
        await txn
            .update('accounts', a.toMap(), where: 'id=?', whereArgs: [a.id]);
      });

  static Future<void> deleteAccount(String id) async {
    await operation('account.delete', (txn) async {
      if ((await txn.query('investment_operations',
              where: 'cash_account_id=?', whereArgs: [id], limit: 1))
          .isNotEmpty) {
        throw const FormatException(
            'Esta conta possui operações de investimento vinculadas. Revise-as em Investimentos antes de excluir.');
      }
      // Never delete history or money in cascade: whoever calls this (screen,
      // sync, assistant) must first move or remove what depends on the account.
      Future<bool> uses(String table, String where) async =>
          (await txn.query(table, where: where, whereArgs: [id], limit: 1))
              .isNotEmpty;
      if (await uses('transactions', 'account_id=?') ||
          await uses('recurring_payments', 'account_id=?') ||
          await uses('accounts', 'linked_account_id=?') ||
          await uses('savings_contributions', 'account_id=?') ||
          await uses('loans', 'account_id=?1 OR transfer_account_id=?1') ||
          await uses('loan_payments', 'account_id=?') ||
          await uses('lended_money', 'account_id=? AND is_settled=0')) {
        throw const FormatException(
            'Esta conta possui vínculos. Realoque os lançamentos, recorrentes, cartões, empréstimos e objetivos antes de excluir. Você também pode ocultá-la do saldo total na edição.');
      }
      await txn.delete('accounts', where: 'id=?', whereArgs: [id]);
    });
  }

  // ── Categories ───────────────────────────────────────────────────────
  static Future<List<AppCategory>> getCategories() async {
    final db = await database;
    final rows = await db.query('categories', orderBy: 'order_index ASC');
    return rows.map(AppCategory.fromMap).toList();
  }

  static Future<void> insertCategory(AppCategory c) => operation(
      'category.insert',
      (txn) => txn.insert('categories', c.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace));
  static Future<void> updateCategory(AppCategory c) => operation(
      'category.update',
      (txn) => txn
          .update('categories', c.toMap(), where: 'id=?', whereArgs: [c.id]));
  static Future<void> deleteCategory(String id) => operation('category.delete',
      (txn) => txn.delete('categories', where: 'id=?', whereArgs: [id]));

  // ── Transactions ─────────────────────────────────────────────────────
  static Future<List<AppTransaction>> getTransactions(
      {int? limit, int offset = 0}) async {
    final db = await database;
    final rows = await db.query('transactions',
        orderBy: 'date DESC', limit: limit, offset: offset);
    return rows.map(AppTransaction.fromMap).toList();
  }

  static Future<List<AppTransaction>> getTransactionsForAccount(
      String accountId,
      {int? limit,
      int offset = 0}) async {
    final db = await database;
    final rows = await db.query('transactions',
        where: 'account_id = ?',
        whereArgs: [accountId],
        orderBy: 'date DESC',
        limit: limit,
        offset: offset);
    return rows.map(AppTransaction.fromMap).toList();
  }

  // ── Recurring ────────────────────────────────────────────────────────
  static Future<List<RecurringPayment>> getRecurring() async {
    final db = await database;
    final rows =
        await db.query('recurring_payments', orderBy: 'start_date ASC');
    final skipped = await db.query('recurring_history',
        where: 'action = ?', whereArgs: ['skipped'], orderBy: 'date ASC');
    final byRecurring = <String, List<RecurringHistoryEntry>>{};
    for (final row in skipped) {
      final entry = RecurringHistoryEntry.fromMap(row);
      (byRecurring[entry.recurringId] ??= []).add(entry);
    }
    return rows
        .map((row) => RecurringPayment.fromMap(row,
            skippedOccurrences: byRecurring[row['id']] ?? const []))
        .toList();
  }

  static Future<void> insertRecurring(RecurringPayment r) => operation(
      'recurring.insert',
      (txn) => txn.insert('recurring_payments', r.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace));
  static Future<void> updateRecurring(RecurringPayment r) => operation(
      'recurring.update',
      (txn) => txn.update('recurring_payments', r.toMap(),
          where: 'id=?', whereArgs: [r.id]));

  /// The rule and its history leave together; paid occurrences remain as
  /// ordinary transactions with their original balance effect.
  static Future<void> deleteRecurring(String id) =>
      operation('recurring.delete', (txn) async {
        await txn.delete('recurring_history',
            where: 'recurring_id = ?', whereArgs: [id]);
        await txn.delete('recurring_payments', where: 'id=?', whereArgs: [id]);
      });

  // ── Wishlist ─────────────────────────────────────────────────────────
  static Future<List<WishlistItem>> getWishlist() async {
    final db = await database;
    final rows = await db.query('wishlist', orderBy: 'created_at DESC');
    return rows.map(WishlistItem.fromMap).toList();
  }

  static Future<void> insertWishlist(WishlistItem w) => operation(
      'wishlist.insert',
      (txn) => txn.insert('wishlist', w.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace));
  static Future<void> updateWishlist(WishlistItem w) => operation(
      'wishlist.update',
      (txn) =>
          txn.update('wishlist', w.toMap(), where: 'id=?', whereArgs: [w.id]));
  static Future<void> deleteWishlist(String id) => operation('wishlist.delete',
      (txn) => txn.delete('wishlist', where: 'id=?', whereArgs: [id]));

  // ── Lended People ────────────────────────────────────────────────────
  static Future<List<LendedPerson>> getLendedPeople() async {
    final db = await database;
    final rows = await db.query('lended_people', orderBy: 'created_at ASC');
    return rows.map(LendedPerson.fromMap).toList();
  }

  static Future<void> insertLendedPerson(LendedPerson p) => operation(
      'lended_person.insert',
      (txn) => txn.insert('lended_people', p.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace));
  static Future<void> updateLendedPerson(LendedPerson p) => operation(
      'lended_person.update',
      (txn) => txn.update('lended_people', p.toMap(),
          where: 'id=?', whereArgs: [p.id]));

  // ── Lended Money (per-person ledger entries) ────────────────────────────
  static Future<List<LendedMoney>> getLended() async {
    final db = await database;
    final rows = await db.query('lended_money', orderBy: 'date DESC');
    return rows.map(LendedMoney.fromMap).toList();
  }

  static Future<List<LendedMoney>> getLendedForPerson(String personId) async {
    final db = await database;
    final rows = await db.query('lended_money',
        where: 'person_id = ?', whereArgs: [personId], orderBy: 'date DESC');
    return rows.map(LendedMoney.fromMap).toList();
  }

  // ── Assets ────────────────────────────────────────────────────────────
  static Future<List<AssetItem>> getAssets() async {
    final db = await database;
    final rows = await db.query('assets', orderBy: 'created_at ASC');
    return rows.map(AssetItem.fromMap).toList();
  }

  static Future<void> insertAsset(AssetItem a) => operation(
      'asset.insert',
      (txn) => txn.insert('assets', a.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace));
  static Future<void> updateAsset(AssetItem a) => operation(
      'asset.update',
      (txn) =>
          txn.update('assets', a.toMap(), where: 'id=?', whereArgs: [a.id]));
  static Future<void> deleteAsset(String id) => operation('asset.delete',
      (txn) => txn.delete('assets', where: 'id=?', whereArgs: [id]));

  // ── Budgets ───────────────────────────────────────────────────────────
  static Future<List<Budget>> getBudgets() async {
    final db = await database;
    final rows = await db.query('budgets', orderBy: 'created_at ASC');
    return rows.map(Budget.fromMap).toList();
  }

  static Future<void> insertBudget(Budget b) => operation(
      'budget.insert',
      (txn) => txn.insert('budgets', b.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace));
  static Future<void> updateBudget(Budget b) => operation(
      'budget.update',
      (txn) =>
          txn.update('budgets', b.toMap(), where: 'id=?', whereArgs: [b.id]));
  static Future<void> deleteBudget(String id) => operation('budget.delete',
      (txn) => txn.delete('budgets', where: 'id=?', whereArgs: [id]));

  // ── Savings Goals ──────────────────────────────────────────────────────────
  static Future<List<SavingsGoal>> getSavingsGoals() async {
    final db = await database;
    final rows = await db.query('savings_goals', orderBy: 'created_at ASC');
    return rows.map(SavingsGoal.fromMap).toList();
  }

  static Future<void> insertSavingsGoal(SavingsGoal g) => operation(
      'goal.insert',
      (txn) => txn.insert('savings_goals', g.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace));
  static Future<void> updateSavingsGoal(SavingsGoal g) => operation(
      'goal.update',
      (txn) => txn.update('savings_goals', g.toMap(),
          where: 'id=?', whereArgs: [g.id]));

  /// Money reserved from an account lives in the goal. Deleting the goal
  /// would make it vanish, so it must first be withdrawn to an account.
  static Future<List<SavingsContribution>> deleteSavingsGoal(String id) =>
      operation('goal.delete', (txn) async {
        final goals =
            await txn.query('savings_goals', where: 'id=?', whereArgs: [id]);
        final contributions = (await txn.query('savings_contributions',
                where: 'goal_id=?', whereArgs: [id]))
            .map(SavingsContribution.fromMap)
            .toList();
        if (goals.isNotEmpty &&
            (goals.single['current_amount'] as num) > 0.005 &&
            contributions.any((c) => c.accountId.isNotEmpty)) {
          throw const FormatException(
              'Retire o valor guardado para uma conta antes de excluir este objetivo.');
        }
        await txn.delete('savings_contributions',
            where: 'goal_id=?', whereArgs: [id]);
        await txn.delete('savings_goals', where: 'id=?', whereArgs: [id]);
        return contributions;
      });

  static Future<void> restoreSavingsGoal(
          SavingsGoal goal, List<SavingsContribution> contributions) =>
      operation('goal.restore', (txn) async {
        await txn.insert('savings_goals', goal.toMap());
        for (final c in contributions) {
          await txn.insert('savings_contributions', c.toMap());
        }
      });

  // ── Savings Contributions ─────────────────────────────────────────────────
  static Future<List<SavingsContribution>> getSavingsContributionsFor(
      String goalId) async {
    final db = await database;
    final rows = await db.query('savings_contributions',
        where: 'goal_id = ?', whereArgs: [goalId], orderBy: 'date DESC');
    return rows.map(SavingsContribution.fromMap).toList();
  }

  static Future<List<SavingsContribution>> getAllSavingsContributions() async {
    final db = await database;
    final rows = await db.query('savings_contributions', orderBy: 'date DESC');
    return rows.map(SavingsContribution.fromMap).toList();
  }

  static Future<void> insertSavingsContribution(
          SavingsContribution c) =>
      operation(
          'goal.contribution_insert',
          (txn) => txn.insert('savings_contributions', c.toMap(),
              conflictAlgorithm: ConflictAlgorithm.replace));

  // ── Recurring History ─────────────────────────────────────────────────
  static Future<List<RecurringHistoryEntry>> getRecurringHistory(
      String recurringId) async {
    final db = await database;
    final rows = await db.query('recurring_history',
        where: 'recurring_id = ?',
        whereArgs: [recurringId],
        orderBy: 'date DESC');
    return rows.map(RecurringHistoryEntry.fromMap).toList();
  }

  static Future<List<RecurringHistoryEntry>> getAllRecurringHistory() async {
    final db = await database;
    final rows = await db.query('recurring_history', orderBy: 'date DESC');
    return rows.map(RecurringHistoryEntry.fromMap).toList();
  }

  /// Lightweight total row count for `recurring_history` — used by the
  /// Backup screen's "what's included" list so it can show an accurate
  /// number without loading every history row into memory.
  static Future<int> getRecurringHistoryCount() async {
    final db = await database;
    final rows =
        await db.rawQuery('SELECT COUNT(*) AS c FROM recurring_history');
    return (rows.first['c'] as int?) ?? 0;
  }

  static Future<void> insertRecurringHistory(RecurringHistoryEntry e) =>
      operation(
          'recurring.history_insert',
          (txn) => txn.insert('recurring_history', e.toMap(),
              conflictAlgorithm: ConflictAlgorithm.replace));

  // ── Loans ────────────────────────────────────────────────────────────
  static Future<List<Loan>> getLoans() async {
    final db = await database;
    final rows = await db.query('loans', orderBy: 'created_at ASC');
    return rows.map(Loan.fromMap).toList();
  }

  // ── Loan Payments ───────────────────────────────────────────────────
  static Future<List<LoanPayment>> getLoanPayments(String loanId) async {
    final db = await database;
    final rows = await db.query('loan_payments',
        where: 'loan_id = ?', whereArgs: [loanId], orderBy: 'date DESC');
    return rows.map(LoanPayment.fromMap).toList();
  }

  static Future<List<LoanPayment>> getAllLoanPayments() async {
    final db = await database;
    final rows = await db.query('loan_payments', orderBy: 'date DESC');
    return rows.map(LoanPayment.fromMap).toList();
  }

  // ── Aggregations ─────────────────────────────────────────────────────
  static Future<double> getMonthlySpentForCategory(
      String categoryId, DateTime month) async {
    final db = await database;
    final start = DateTime(month.year, month.month, 1).toIso8601String();
    final end =
        DateTime(month.year, month.month + 1, 0, 23, 59, 59).toIso8601String();
    final result = await db.rawQuery(
        "SELECT SUM(amount) as total FROM transactions WHERE category_id = ? AND type = 'expense' AND date >= ? AND date <= ?",
        [categoryId, start, end]);
    return (result.first['total'] as num?)?.toDouble() ?? 0.0;
  }

  static Future<Map<String, double>> getTotalIncomeAndExpenseForMonth(
      DateTime month) async {
    final db = await database;
    final start = DateTime(month.year, month.month, 1).toIso8601String();
    final end =
        DateTime(month.year, month.month + 1, 0, 23, 59, 59).toIso8601String();
    final result = await db.rawQuery(
        "SELECT type, SUM(amount) as total FROM transactions WHERE date >= ? AND date <= ? GROUP BY type",
        [start, end]);

    double income = 0;
    double expense = 0;
    for (final row in result) {
      if (row['type'] == 'income') {
        income = (row['total'] as num?)?.toDouble() ?? 0.0;
      } else if (row['type'] == 'expense') {
        expense = (row['total'] as num?)?.toDouble() ?? 0.0;
      }
    }
    return {'income': income, 'expense': expense};
  }

  static Future<double> getTotalBudgetSpent(
      String categoryId, DateTime start, DateTime end) async {
    final db = await database;
    final result = await db.rawQuery(
        "SELECT SUM(amount) as total FROM transactions WHERE category_id = ? AND type = 'expense' AND date >= ? AND date <= ?",
        [categoryId, start.toIso8601String(), end.toIso8601String()]);
    return (result.first['total'] as num?)?.toDouble() ?? 0.0;
  }

  static Future<List<Map<String, dynamic>>> getCategoryExpensesForMonth(
      DateTime month) async {
    final db = await database;
    final start = DateTime(month.year, month.month, 1).toIso8601String();
    final end =
        DateTime(month.year, month.month + 1, 0, 23, 59, 59).toIso8601String();
    return db.rawQuery(
        "SELECT category_id, SUM(amount) as total FROM transactions WHERE type = 'expense' AND date >= ? AND date <= ? GROUP BY category_id",
        [start, end]);
  }

  // ── Backup / Restore ──────────────────────────────────────────────────
  static Future<Map<String, dynamic>> exportAll() async {
    final db = await database;
    final results = await Future.wait([
      db.query('accounts'),
      db.query('categories'),
      db.query('transactions'),
      db.query('recurring_payments'),
      db.query('wishlist'),
      db.query('lended_people'),
      db.query('lended_money'),
      db.query('assets'),
      db.query('budgets'),
      db.query('recurring_history'),
      db.query('savings_goals'),
      db.query('savings_contributions'),
      db.query('loans'),
      db.query('loan_payments'),
      db.query('transaction_metadata'),
      db.query('card_invoice_payments'),
      db.query('net_worth_snapshots'),
      db.query('import_rules'),
      db.query('notification_suggestions'),
      db.query('investments'),
      db.query('investment_operations'),
      db.query('shared_settings'),
    ]);
    return {
      'accounts': results[0],
      'categories': results[1],
      'transactions': results[2],
      'recurring_payments': results[3],
      'wishlist': results[4],
      'lended_people': results[5],
      'lended_money': results[6],
      'assets': results[7],
      'budgets': results[8],
      'recurring_history': results[9],
      'savings_goals': results[10],
      'savings_contributions': results[11],
      'loans': results[12],
      'loan_payments': results[13],
      'transaction_metadata': results[14],
      'card_invoice_payments': results[15],
      'net_worth_snapshots': results[16],
      'import_rules': results[17],
      'notification_suggestions': results[18],
      'investments': results[19],
      'investment_operations': results[20],
      'shared_settings': results[21],
      'version': _version,
    };
  }

  static Future<void> importAll(Map<String, dynamic> data) async {
    _checkBackup(data);

    // A restore is never journaled as recreations: once capture exists it
    // raises a barrier that requires a new bootstrap before syncing again.
    await operation(
        'backup.restore',
        scope: LedgerScope.restore,
        (txn) => _writeBackup(txn, data));
    InvestmentRepository.revision.value++;
  }

  /// Every table a backup carries, in the order a restore writes them.
  static const backupTables = [
    'accounts',
    'categories',
    'transactions',
    'recurring_payments',
    'wishlist',
    'lended_people',
    'lended_money',
    'assets',
    'budgets',
    'recurring_history',
    'savings_goals',
    'savings_contributions',
    'loans',
    'loan_payments',
    'transaction_metadata',
    'card_invoice_payments',
    'net_worth_snapshots',
    'import_rules',
    'notification_suggestions',
    'investments',
    'investment_operations',
    'shared_settings',
  ];

  /// "Testar este backup": the same checks and the same writes as a
  /// restore, into a database of its own in a temporary folder that is
  /// deleted afterwards. The person's data is never touched. Returns how
  /// many rows of each table the backup would restore; a table that would
  /// come out different from the file is a [FormatException].
  static Future<Map<String, int>> rehearseImport(
      Map<String, dynamic> data) async {
    final copy = Map<String, dynamic>.from(jsonDecode(jsonEncode(data)) as Map);
    _checkBackup(copy);
    final dir = await Directory.systemTemp.createTemp('nexo-ensaio-');
    Database? db;
    try {
      db = await openDatabase(p.join(dir.path, 'ensaio.db'),
          version: _version, onCreate: _onCreate, singleInstance: false);
      await db.transaction((txn) => _writeBackup(txn, copy));
      final counts = <String, int>{};
      for (final table in backupTables) {
        final got = Sqflite.firstIntValue(
                await db.rawQuery('SELECT COUNT(*) FROM $table')) ??
            0;
        final listed = (copy[table] as List?)?.length ?? 0;
        if (got != listed) {
          throw FormatException(
              'A tabela $table tem $listed linhas no arquivo e ficaria com $got depois de restaurar.');
        }
        counts[table] = got;
      }
      final integrity =
          (await db.rawQuery('PRAGMA integrity_check')).first.values.first;
      if (integrity != 'ok') {
        throw const FormatException(
            'O banco restaurado não passou na verificação de integridade.');
      }
      return counts;
    } finally {
      await db?.close();
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// Everything a backup must pass before any row is written.
  static void _checkBackup(Map<String, dynamic> data) {
    validateBackup(data);
    InvestmentRepository.validateCashBackup(data);
    try {
      InvestmentRepository.decode(
          ((data['investments'] as List?) ?? [])
              .map((r) => Map<String, dynamic>.from(r as Map))
              .toList(),
          ((data['investment_operations'] as List?) ?? [])
              .map((r) => Map<String, dynamic>.from(r as Map))
              .toList());
    } catch (_) {
      throw const FormatException(
          'Carteira de investimentos inválida. Nenhum dado foi alterado.');
    }
    _normaliseBackup(data);
  }

  static Future<void> _writeBackup(
      DatabaseExecutor txn, Map<String, dynamic> data) async {
    for (final table in backupTables) {
      await txn.delete(table);
      final rows = (data[table] as List?)?.cast<Map<String, dynamic>>() ?? [];
      final batch = txn.batch();
      for (final raw in rows) {
        final row = Map<String, dynamic>.from(raw);
        batch.insert(table, row, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await batch.commit(noResult: true);
    }
  }

  /// Reject incomplete or ambiguous restores before deleting any live row.
  static void validateBackup(Map<String, dynamic> data) {
    final version = data['version'] ?? 1;
    if (version is! int || version < 1 || version > _version) {
      throw const FormatException(
          'Versão de backup não suportada. Nenhum dado foi alterado.');
    }
    const tables = [
      'accounts',
      'categories',
      'transactions',
      'recurring_payments',
      'wishlist',
      'lended_people',
      'lended_money',
      'assets',
      'budgets',
      'recurring_history',
      'savings_goals',
      'savings_contributions',
      'loans',
      'loan_payments',
      'transaction_metadata',
      'card_invoice_payments',
      'net_worth_snapshots',
      'import_rules',
      'notification_suggestions',
      'investments',
      'investment_operations',
      'shared_settings',
    ];
    for (final table in tables) {
      final required = version == _version ||
          (version >= 23 &&
              !['investments', 'investment_operations', 'shared_settings']
                  .contains(table)) ||
          const ['accounts', 'categories', 'transactions'].contains(table);
      if (!data.containsKey(table) && !required) continue;
      final rows = data[table];
      if (rows is! List || rows.any((row) => row is! Map)) {
        throw const FormatException(
            'Backup incompleto ou inválido. Nenhum dado foi alterado.');
      }
      final ids = <Object>{};
      for (final row in rows.cast<Map>()) {
        final id = row['id'] ??
            (table == 'transaction_metadata' ? row['transaction_id'] : null);
        if (id != null && !ids.add(id)) {
          throw const FormatException(
              'Backup contém identificadores duplicados. Nenhum dado foi alterado.');
        }
      }
    }
  }

  static void _normaliseBackup(Map<String, dynamic> data) {
    final backupVersion = (data['version'] as int?) ?? 1;

    for (final row in _rows(data, 'accounts')) {
      row.putIfAbsent('exclude_from_total', () => 0);
      row.putIfAbsent('currency', () => 'EGP');
      if (!row.containsKey('gold_karat')) row['gold_karat'] = null;
      if (!row.containsKey('gold_grams')) row['gold_grams'] = null;
      row.putIfAbsent('credit_early_reminder_enabled', () => 0);
      if (!row.containsKey('linked_account_id')) {
        row['linked_account_id'] = null;
      }
      row.putIfAbsent('exclude_from_bank_total', () => 0);
      row.putIfAbsent('order_index', () => 0);
    }

    for (final row in _rows(data, 'transactions')) {
      row.putIfAbsent('note', () => '');
      row.putIfAbsent('currency', () => '');
    }

    for (final row in _rows(data, 'recurring_payments')) {
      row.putIfAbsent('payment_type', () => 'expense');
      row.putIfAbsent('reminder_enabled', () => 0);
      row.putIfAbsent('reminder_time', () => '09:00');
      row.putIfAbsent('early_reminder_enabled', () => 0);
      row.putIfAbsent('notes', () => '');
      row.putIfAbsent('paid_payments', () => 0);
      row.putIfAbsent('recurring_type', () => 'subscription');
      if (row.containsKey('freq_unit')) {
        final u = row['freq_unit'] as String? ?? 'months';
        const map = {
          'day': 'days',
          'week': 'weeks',
          'month': 'months',
          'year': 'years',
        };
        row['freq_unit'] = map[u] ?? u;
      }
    }

    for (final row in _rows(data, 'wishlist')) {
      row.putIfAbsent('is_purchased', () => 0);
      row.putIfAbsent('notes', () => '');
      row.putIfAbsent('priority', () => 'low');
    }

    for (final row in _rows(data, 'lended_money')) {
      row.putIfAbsent('is_settled', () => 0);
      row.putIfAbsent('notes', () => '');
      row.putIfAbsent('due_date', () => null);
      row.putIfAbsent('account_id', () => null);
      row.putIfAbsent('reminder_enabled', () => 0); // v8→v9
      row.putIfAbsent('reminder_time', () => '09:00'); // v8→v9
    }

    // v9 → v10: lended money becomes account-based (per-person ledger).
    // Old backups have `person_name` on each lended_money row and no
    // `lended_people` table at all. Synthesize a LendedPerson per distinct
    // name and rewrite each row to carry `person_id` instead.
    data.putIfAbsent('lended_people', () => <dynamic>[]);
    final peopleRows = _rows(data, 'lended_people');
    final lendedRows = _rows(data, 'lended_money');
    final needsBackfill =
        lendedRows.isNotEmpty && lendedRows.any((r) => r['person_id'] == null);
    if (needsBackfill) {
      final nameToId = <String, String>{};
      for (final p in peopleRows) {
        final nm = p['name'] as String?;
        final id = p['id'] as String?;
        if (nm != null && id != null) nameToId[nm] = id;
      }
      const palette = [
        0xFF6750A4,
        0xFF1565C0,
        0xFF2E7D32,
        0xFFC62828,
        0xFFE65100,
        0xFF00838F,
        0xFF6A1B9A,
        0xFF37474F,
        0xFFAD1457,
        0xFF827717,
      ];
      var colorIdx = peopleRows.length;
      var seq = 0;
      for (final row in lendedRows) {
        if (row['person_id'] != null) continue;
        final name = (row['person_name'] as String?)?.trim();
        final key = (name == null || name.isEmpty) ? 'Unknown' : name;
        var id = nameToId[key];
        if (id == null) {
          id = 'restored_${DateTime.now().microsecondsSinceEpoch}_${seq++}';
          nameToId[key] = id;
          peopleRows.add({
            'id': id,
            'name': key,
            'color_value': palette[colorIdx % palette.length],
            'notes': '',
            'created_at': DateTime.now().toIso8601String(),
          });
          colorIdx++;
        }
        row['person_id'] = id;
      }
      data['lended_people'] = peopleRows;
      data['lended_money'] = lendedRows;
    }
    // The legacy `person_name` key (if present) must never reach the raw
    // `txn.insert()` in importAll() — the live `lended_money` table (v10+)
    // has no such column, and sqflite would throw "no such column:
    // person_name" for every restored row, aborting the whole restore.
    for (final row in _rows(data, 'lended_money')) {
      row.remove('person_name');
    }
    for (final row in _rows(data, 'lended_people')) {
      row.putIfAbsent('color_value', () => 0xFF6750A4);
      row.putIfAbsent('notes', () => '');
    }

    data.putIfAbsent('assets', () => <dynamic>[]);
    for (final row in _rows(data, 'assets')) {
      row.putIfAbsent('currency', () => 'EGP');
      row.putIfAbsent('notes', () => '');
    }

    // v9: category icon
    for (final row in _rows(data, 'categories')) {
      row.putIfAbsent('icon_code_point', () => 0);
      row.putIfAbsent('order_index', () => 0);
    }

    // v27: planning settings shared by the devices.
    data.putIfAbsent('shared_settings', () => <dynamic>[]);

    // v8: budgets and recurring_history
    data.putIfAbsent('budgets', () => <dynamic>[]);
    for (final row in _rows(data, 'budgets')) {
      row.putIfAbsent('period', () => 'monthly');
    }
    data.putIfAbsent('recurring_history', () => <dynamic>[]);

    // v11: savings goals and contributions
    data.putIfAbsent('savings_goals', () => <dynamic>[]);
    for (final row in _rows(data, 'savings_goals')) {
      row.putIfAbsent('is_completed', () => 0);
      row.putIfAbsent('current_amount', () => 0.0);
    }
    data.putIfAbsent('savings_contributions', () => <dynamic>[]);
    for (final row in _rows(data, 'savings_contributions')) {
      row.putIfAbsent('note', () => '');
      row.putIfAbsent('type', () => 'contribution');
    }

    // v19: loans and loan_payments
    data.putIfAbsent('loans', () => <dynamic>[]);
    for (final row in _rows(data, 'loans')) {
      row.putIfAbsent('interest_rate', () => null);
      row.putIfAbsent('account_id', () => null);
      row.putIfAbsent('reminder_enabled', () => 0);
      row.putIfAbsent('reminder_day', () => 1);
      row.putIfAbsent('reminder_time', () => '09:00');
      row.putIfAbsent('is_settled', () => 0);
      row.putIfAbsent('notes', () => '');
      row.putIfAbsent('created_at', () => DateTime.now().toIso8601String());
    }
    data.putIfAbsent('loan_payments', () => <dynamic>[]);
    for (final row in _rows(data, 'loan_payments')) {
      row.putIfAbsent('account_id', () => null);
      row.putIfAbsent('notes', () => '');
    }

    data['_originalVersion'] = backupVersion;
    if (data['settings'] is Map) {
      final settings = data['settings'] as Map;
      settings.putIfAbsent('languageCode', () => 'system');
    }
  }

  static List<Map<String, dynamic>> _rows(
      Map<String, dynamic> data, String table) {
    final raw = data[table];
    if (raw == null) {
      data[table] = <Map<String, dynamic>>[];
      return data[table] as List<Map<String, dynamic>>;
    }
    final list = (raw as List)
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    data[table] = list;
    return list;
  }
  // ── Net Worth Snapshots ──────────────────────────────────────────

  static Future<List<NetWorthSnapshot>> getNetWorthSnapshots(
      {DateTime? since}) async {
    final db = await database;
    final rows = await db.query('net_worth_snapshots',
        where: since != null ? 'date >= ?' : null,
        whereArgs:
            since != null ? [DateFormat('yyyy-MM-dd').format(since)] : null,
        orderBy: 'date ASC');
    return rows.map(NetWorthSnapshot.fromMap).toList();
  }

  static Future<NetWorthSnapshot?> getNetWorthSnapshotForDate(
      String date) async {
    final db = await database;
    final rows = await db.query('net_worth_snapshots',
        where: 'date = ?', whereArgs: [date], limit: 1);
    if (rows.isEmpty) return null;
    return NetWorthSnapshot.fromMap(rows.first);
  }

  static Future<void> insertNetWorthSnapshot(NetWorthSnapshot snap) async {
    final db = await database;
    await db.insert('net_worth_snapshots', snap.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
  }
}
