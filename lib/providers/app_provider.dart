// lib/providers/app_provider.dart
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart' show ConflictAlgorithm, DatabaseExecutor;
import 'package:uuid/uuid.dart';
import 'package:file_picker/file_picker.dart';
import '../models/models.dart';
import '../database/db_helper.dart';
import '../services/planning_rules.dart';
import '../services/ledger_audit.dart';
import '../services/transaction_metadata_service.dart';
import '../services/finance_rules.dart';
import '../services/reconciliation.dart'
    show RecurringDue, entryDay, recurringFits, textSimilarity;
import '../services/budget_insights.dart';
import '../services/billing_cycle.dart';
import '../services/card_invoices.dart';
import '../services/exchange_rate_service.dart';
import '../services/notification_service.dart';
import '../services/financial_reminders.dart';
import '../services/nexo_security.dart';
import '../services/platform_capabilities.dart';
import '../services/file_output.dart';
import '../services/lended_notification_service.dart';
import '../services/budget_notification_service.dart';
import '../services/daily_reminder_service.dart';
import 'package:intl/intl.dart';
import '../l10n/app_localizations.dart';
import 'package:home_widget/home_widget.dart';
import '../services/credit_reminder_service.dart';
import '../services/loan_reminder_service.dart';
import '../services/loan_ledger.dart';
import '../investments/investment_models.dart';
import '../services/daily_spending.dart';
import '../services/monthly_room.dart';
import '../investments/investment_repository.dart';
import '../services/net_worth_history.dart';
import '../services/envelopes.dart';
import '../services/lended_ledger.dart';
import '../sync/ledger_capture.dart';
import '../theme/app_theme.dart';

class AppSettings {
  String currency;
  String themeSeed;
  String themeMode; // system|light|dark  ('amoled' is migrated on load)
  String weekStart; // monday|sunday
  bool hideBalance;
  String userName;
  bool onboarded;
  String appFont; // key into kFonts; 'default' = system/Roboto
  bool amoledSurfaces;
  bool
      dynamicColorEnabled; // pure-black surfaces when dark — decoupled from themeMode
  String languageCode; // 'system'|'en'|'ar'|'fr'|'de'|'hi'
  bool budgetAlertsEnabled;

  /// Share of the reference income per kind of spending (envelope id → %).
  Map<String, int> envelopeShares;

  /// Income the shares are taken from; 0 means the month's fixed income.
  double referenceIncome;

  /// Budgets with a variable limit: category id → rule (see BudgetRule).
  Map<String, dynamic> budgetRules;

  /// The goal whose target follows the fixed costs (see EmergencyPlan).
  Map<String, dynamic> emergencyPlan;

  /// Percent of what a month leaves, per goal id; the rest is free.
  Map<String, dynamic> leftoverPlan;

  /// Investments that count for a goal: investment id → goal id.
  Map<String, dynamic> goalInvestments;

  /// The last day each account matched the bank: account id → AAAA-MM-DD.
  Map<String, dynamic> accountChecks;

  /// Percent of the portfolio wanted in each class.
  Map<String, dynamic> allocationTargets;

  /// Categories and accounts of the MEI and the day it opened.
  Map<String, dynamic> meiProfile;
  bool dailyReminderEnabled;
  String dailyReminderTime;
  bool hapticsEnabled;
  List<String> pinnedWidgetAccountIds;

  /// Goals whose money is set aside: out of the free balance on Hoje.
  List<String> lockedGoalIds;

  /// Order and visibility of the Hoje cards; empty = the default order.
  List<String> homeCards;

  AppSettings({
    this.currency = 'BRL',
    this.themeSeed = 'nexo',
    this.themeMode = 'dark',
    this.weekStart = 'monday',
    this.hideBalance = false,
    this.userName = '',
    this.onboarded = false,
    this.appFont = 'default',
    this.amoledSurfaces = false,
    this.dynamicColorEnabled = false,
    this.languageCode = 'pt',
    this.budgetAlertsEnabled = true,
    Map<String, int>? envelopeShares,
    this.referenceIncome = 0,
    this.budgetRules = const {},
    this.emergencyPlan = const {},
    this.leftoverPlan = const {},
    this.goalInvestments = const {},
    this.meiProfile = const {},
    this.accountChecks = const {},
    this.allocationTargets = const {},
    this.dailyReminderEnabled = false,
    this.dailyReminderTime = '22:00',
    this.hapticsEnabled = true,
    this.pinnedWidgetAccountIds = const [],
    this.lockedGoalIds = const [],
    this.homeCards = const [],
  }) : envelopeShares = envelopeShares ?? defaultEnvelopeShares;

  Map<String, dynamic> toJson() => {
        'currency': currency,
        'themeSeed': themeSeed,
        'themeMode': themeMode,
        'weekStart': weekStart,
        'hideBalance': hideBalance,
        'userName': userName,
        'onboarded': onboarded,
        'appFont': appFont,
        'amoledSurfaces': amoledSurfaces,
        'dynamicColorEnabled': dynamicColorEnabled,
        'languageCode': languageCode,
        'budgetAlertsEnabled': budgetAlertsEnabled,
        'envelopeShares': envelopeShares,
        'referenceIncome': referenceIncome,
        'budgetRules': budgetRules,
        'emergencyPlan': emergencyPlan,
        'leftoverPlan': leftoverPlan,
        'goalInvestments': goalInvestments,
        'meiProfile': meiProfile,
        'accountChecks': accountChecks,
        'allocationTargets': allocationTargets,
        'dailyReminderEnabled': dailyReminderEnabled,
        'dailyReminderTime': dailyReminderTime,
        'hapticsEnabled': hapticsEnabled,
        'pinnedWidgetAccountIds': pinnedWidgetAccountIds,
        'lockedGoalIds': lockedGoalIds,
        'homeCards': homeCards,
      };

  static const validThemeModes = {'system', 'light', 'dark'};
  // 'amoled' is legacy — migrated to themeMode:'dark' + amoledSurfaces:true
  static const validSeeds = {
    'violet',
    'blue',
    'green',
    'rose',
    'amber',
    'teal',
    'orange',
    'indigo',
    'cyan',
    'pink',
    'lime',
    'deep_purple',
    'crimson',
    'midnight',
    'forest',
    'mint',
    'olive',
    'sage',
    'sky',
    'navy',
    'cobalt',
    'ocean',
    'coral',
    'gold',
    'slate',
    'magenta',
    'turquoise',
    'brown',
    'lavender',
  };
  static const validFonts = {
    'default',
    'plus_jakarta_sans',
    'dm_sans',
    'inter',
    'nunito_sans',
    'space_grotesk',
    'outfit',
    'sora',
    'poppins',
    'nunito',
  };
  static final _validLanguages = {
    'system',
    ...AppLocalizations.supportedLocales.map((l) => l.languageCode),
  };

  static AppSettings fromJson(Map<String, dynamic> j) {
    String seed = (j['themeSeed'] as String?) ?? 'nexo';
    bool wasAmoled = seed == 'pitch_black';
    if (wasAmoled) seed = 'midnight';
    if (!validSeeds.contains(seed)) seed = 'nexo';

    String mode;
    bool legacyAmoled = false;
    if (j.containsKey('themeMode') && j['themeMode'] != null) {
      mode = j['themeMode'] as String;
      // Migrate legacy 'amoled' themeMode → 'dark' + amoledSurfaces:true
      if (mode == 'amoled') {
        mode = 'dark';
        legacyAmoled = true;
      } else if (!validThemeModes.contains(mode)) mode = 'dark';
    } else {
      mode = (j['darkMode'] as bool? ?? false) ? 'dark' : 'system';
    }
    if (wasAmoled) mode = 'dark';

    // amoledSurfaces: prefer stored value; fall back to any legacy amoled flag.
    final amoled =
        (j['amoledSurfaces'] as bool?) ?? (wasAmoled || legacyAmoled);

    String font = (j['appFont'] as String?) ?? 'default';
    if (!validFonts.contains(font)) font = 'default';

    String lang = (j['languageCode'] as String?) ?? 'system';
    if (!_validLanguages.contains(lang)) lang = 'system';

    return AppSettings(
      currency: (j['currency'] as String?) ?? 'EGP',
      themeSeed: seed,
      themeMode: mode,
      weekStart: (j['weekStart'] as String?) ?? 'monday',
      hideBalance: (j['hideBalance'] as bool?) ?? false,
      userName: (j['userName'] as String?) ?? '',
      onboarded: (j['onboarded'] as bool?) ?? false,
      appFont: font,
      amoledSurfaces: amoled,
      dynamicColorEnabled: (j['dynamicColorEnabled'] as bool?) ?? false,
      languageCode: lang,
      budgetAlertsEnabled: (j['budgetAlertsEnabled'] as bool?) ?? true,
      envelopeShares: (j['envelopeShares'] as Map?)
          ?.map((k, v) => MapEntry(k.toString(), (v as num).toInt())),
      referenceIncome: (j['referenceIncome'] as num?)?.toDouble() ?? 0,
      budgetRules:
          (j['budgetRules'] as Map?)?.cast<String, dynamic>() ?? const {},
      emergencyPlan:
          (j['emergencyPlan'] as Map?)?.cast<String, dynamic>() ?? const {},
      leftoverPlan:
          (j['leftoverPlan'] as Map?)?.cast<String, dynamic>() ?? const {},
      goalInvestments:
          (j['goalInvestments'] as Map?)?.cast<String, dynamic>() ?? const {},
      meiProfile:
          (j['meiProfile'] as Map?)?.cast<String, dynamic>() ?? const {},
      accountChecks:
          (j['accountChecks'] as Map?)?.cast<String, dynamic>() ?? const {},
      allocationTargets:
          (j['allocationTargets'] as Map?)?.cast<String, dynamic>() ?? const {},
      dailyReminderEnabled: (j['dailyReminderEnabled'] as bool?) ?? false,
      dailyReminderTime: (j['dailyReminderTime'] as String?) ?? '22:00',
      hapticsEnabled: (j['hapticsEnabled'] as bool?) ?? true,
      lockedGoalIds: (j['lockedGoalIds'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      homeCards: (j['homeCards'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      pinnedWidgetAccountIds: (j['pinnedWidgetAccountIds'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          [],
    );
  }
}

class AppProvider extends ChangeNotifier {
  AppSettings settings = AppSettings();
  List<Account> accounts = [];
  List<AppCategory> categories = [];
  List<AppTransaction> transactions = [];
  List<RecurringPayment> recurring = [];
  List<WishlistItem> wishlist = [];
  List<LendedPerson> lendedPeople = [];
  List<LendedMoney> lended = [];
  List<AssetItem> assets = [];
  List<Budget> budgets = [];
  List<SavingsGoal> savingsGoals = [];
  List<SavingsContribution> savingsContributions = [];
  List<NetWorthSnapshot> netWorthSnapshots = [];

  /// Kept here so net worth can include investments on any screen.
  List<InvestmentPosition> investmentPositions = [];
  bool _disposed = false;

  /// Total row count in `recurring_history` — kept for display purposes
  /// (e.g. the Backup screen's "what's included" list) without needing to
  /// load every history row for every recurring payment into memory.
  int recurringHistoryCount = 0;

  // ── Exchange rates ────────────────────────────────────────────────────
  Map<String, double> exchangeRates = {};
  bool ratesLoaded = false;
  bool ratesFetching = false;
  DateTime? ratesLastFetched;

  // ── Recurring history (lazy cache) ────────────────────────────────────
  final Map<String, List<RecurringHistoryEntry>> _historyCache = {};

  List<Loan> loans = [];
  List<LoanPayment> loanPayments = [];

  final _erService = ExchangeRateService();
  final _notif = NotificationService();
  final _lendedNotif = LendedNotificationService();
  final _budgetNotif = BudgetNotificationService();
  final _dailyNotif = DailyReminderService();
  final _loanNotif = LoanReminderService();

  bool _loaded = false;
  bool get loaded => _loaded;

  final _uuid = const Uuid();
  String newId() => _uuid.v4();

  // ── Boot ─────────────────────────────────────────────────────────────
  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('settings');
    if (raw != null) {
      settings = AppSettings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      // Once, for those who had another color: the app now has its own. Any
      // other theme can still be picked in Configurações.
      if (prefs.getBool('nexo_brand_theme_v1') != true) {
        settings.themeSeed = 'nexo';
        settings.amoledSurfaces = false;
        settings.dynamicColorEnabled = false;
        await prefs.setBool('nexo_brand_theme_v1', true);
        await prefs.setString('settings', jsonEncode(settings.toJson()));
      }
    }
    // With sync active the seed waits for the first sync round, so the
    // other device's values arrive before this one writes its own.
    if (await LedgerCapture.isInstalled(await DBHelper.database)) {
      await _applySharedSettings();
    } else {
      await seedSharedSettings();
    }
    accounts = await DBHelper.getAccounts();
    categories = await DBHelper.getCategories();
    transactions = await DBHelper.getTransactions();
    transactionMetadata = await TransactionMetadataService.instance
        .getForMany(transactions.map((t) => t.id));
    recurring = await DBHelper.getRecurring();
    wishlist = await DBHelper.getWishlist();
    lendedPeople = await DBHelper.getLendedPeople();
    lended = await DBHelper.getLended();
    assets = await DBHelper.getAssets();
    budgets = await DBHelper.getBudgets();
    savingsGoals = await DBHelper.getSavingsGoals();
    savingsContributions = await DBHelper.getAllSavingsContributions();
    loans = await DBHelper.getLoans();
    loanPayments = await DBHelper.getAllLoanPayments();
    netWorthSnapshots = await DBHelper.getNetWorthSnapshots();
    recurringHistoryCount = await DBHelper.getRecurringHistoryCount();
    await _loadPositions();
    InvestmentRepository.revision.addListener(_onInvestmentsChanged);
    _loaded = true;
    notifyListeners();

    _lendedNotif.rescheduleAllLended(lended, settings.currency);
    _notif.rescheduleAll(recurring, settings.currency);
    _loanNotif.rescheduleAllLoans(loans, settings.currency);
    CreditReminderService().rescheduleAll(accounts);
    if (settings.dailyReminderEnabled) {
      await _dailyNotif.scheduleDailyReminder(settings.dailyReminderTime);
    } else {
      await _dailyNotif.cancelDailyReminder();
    }

    _loadRates();
    await _recordNetWorthSnapshot();
    await updateHomeWidgets();
  }

  /// A portfolio that cannot be read must not stop the app from opening: the
  /// Investir tab is where that error is shown.
  Future<void> _loadPositions() async {
    try {
      investmentPositions = await InvestmentRepository().load();
    } catch (_) {
      investmentPositions = [];
    }
  }

  void _onInvestmentsChanged() {
    _loadPositions().then((_) {
      if (!_disposed) notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    InvestmentRepository.revision.removeListener(_onInvestmentsChanged);
    super.dispose();
  }

  /// Counts every change the screens are told about. A screen may keep a
  /// number it computed while this stays the same (UX-12).
  int revision = 0;

  @override
  void notifyListeners() {
    revision++;
    super.notifyListeners();
  }

  /// Reloads what another device changed through synchronization. No
  /// reminders are rescheduled from scratch and no network is touched.
  Future<void> reloadFromStorage() async {
    await _applySharedSettings();
    accounts = await DBHelper.getAccounts();
    categories = await DBHelper.getCategories();
    transactions = await DBHelper.getTransactions();
    transactionMetadata = await TransactionMetadataService.instance
        .getForMany(transactions.map((t) => t.id));
    recurring = await DBHelper.getRecurring();
    wishlist = await DBHelper.getWishlist();
    lendedPeople = await DBHelper.getLendedPeople();
    lended = await DBHelper.getLended();
    assets = await DBHelper.getAssets();
    budgets = await DBHelper.getBudgets();
    savingsGoals = await DBHelper.getSavingsGoals();
    savingsContributions = await DBHelper.getAllSavingsContributions();
    loans = await DBHelper.getLoans();
    loanPayments = await DBHelper.getAllLoanPayments();
    recurringHistoryCount = await DBHelper.getRecurringHistoryCount();
    _historyCache.clear();
    TransactionMetadataService.instance.revision.value++;
    InvestmentRepository.revision.value++;
    notifyListeners();
    await updateHomeWidgets();
    FinancialReminders.instance.requestRefresh(this);
  }

  Future<void> updateHomeWidgets() async {
    if (!PlatformCapabilities.homeWidgets) return;
    try {
      final hidden = settings.hideBalance ||
          NexoSecurity.instance.enabled ||
          NexoSecurity.instance.storageError;
      final pinnedIds = settings.pinnedWidgetAccountIds;
      final pinnedAccounts =
          accounts.where((a) => pinnedIds.contains(a.id)).take(3).toList();
      if (pinnedAccounts.isEmpty) {
        pinnedAccounts.addAll(accounts.take(3));
      }
      final accountsJson = jsonEncode(pinnedAccounts
          .map((a) => {
                'name': a.name,
                'balance': hidden
                    ? '••••'
                    : formatAmount(a.balance,
                        a.currency.isNotEmpty ? a.currency : settings.currency),
              })
          .toList());
      await HomeWidget.saveWidgetData('accounts_widget_data', accountsJson);
      await HomeWidget.updateWidget(name: 'AccountsWidgetProvider');

      final budgetData = budgets.map((b) {
        final spent = budgetSpent(b);
        final limit = budgetLimit(b);
        return {
          'hidden': hidden,
          'category': hidden ? 'Valores ocultos' : budgetName(b),
          'spent': hidden ? 0.0 : spent,
          'amount': hidden ? 0.0 : limit,
          'progress': !hidden && limit > 0 ? spent / limit : 0.0,
          'exceeded': !hidden && spent > limit,
          'currency': settings.currency,
        };
      }).toList();
      await HomeWidget.saveWidgetData(
          'budget_widget_data', jsonEncode(budgetData));
      await HomeWidget.updateWidget(name: 'BudgetWidgetProvider');
    } catch (e) {
      debugPrint('Error updating home widgets');
    }
  }

  Future<void> _recordNetWorthSnapshot() async {
    try {
      final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
      final existing = await DBHelper.getNetWorthSnapshotForDate(today);
      if (existing != null) return;
      final snap = NetWorthSnapshot(
        id: const Uuid().v4(),
        date: today,
        totalAccounts: totalBalanceAll,
        totalAssets: totalAssetsValue,
        netWorth: totalBalanceAll + totalAssetsValue,
        currency: settings.currency,
      );
      await DBHelper.insertNetWorthSnapshot(snap);
      netWorthSnapshots.add(snap);
    } catch (e) {
      debugPrint('Error recording net worth snapshot');
    }
  }

  Future<void> _loadRates({bool forceNetwork = false}) async {
    ratesFetching = true;
    notifyListeners();

    if (forceNetwork) {
      // Full blocking refresh — fetch main rates + gold, then update UI once.
      final fresh = await _erService.forceRefresh();
      Map<String, double> rates = fresh ?? exchangeRates;
      final hasXau = rates.containsKey('XAU') && (rates['XAU'] ?? 0) > 0;
      if (!hasXau) {
        final xauRate = await _erService.fetchGoldRate();
        if (xauRate != null) {
          rates = Map.from(rates)..['XAU'] = xauRate;
          await _erService.patchCachedXau(xauRate);
        }
      }
      exchangeRates = rates;
      ratesLoaded = true;
      ratesFetching = false;
      ratesLastFetched = await _erService.lastFetchedAt();
      notifyListeners();
      await _refreshGoldBalances();
    } else {
      // 1. Serve cached rates immediately so the UI is not blocked.
      final cached = await _erService.getCached();
      if (cached != null && cached.isNotEmpty) {
        var rates = cached;
        final hasXauCached =
            rates.containsKey('XAU') && (rates['XAU'] ?? 0) > 0;
        if (!hasXauCached) {
          final xauRate = await _erService.fetchGoldRate();
          if (xauRate != null) {
            rates = Map.from(rates)..['XAU'] = xauRate;
            await _erService.patchCachedXau(xauRate);
          }
        }
        exchangeRates = rates;
        ratesLoaded = true;
        ratesFetching = false;
        ratesLastFetched = await _erService.lastFetchedAt();
        notifyListeners();
        await _refreshGoldBalances();
      }

      // 2. If cache is stale (or empty), fetch fresh in the background and
      //    update the provider when done — this is what was missing before.
      final isStale = !(await _erService.isFresh());
      if (isStale) {
        // Re-set fetching flag so UI shows spinner during background fetch.
        ratesFetching = true;
        notifyListeners();
        final fresh = await _erService.forceRefresh();
        if (fresh != null && fresh.isNotEmpty) {
          var rates = fresh;
          final hasXau = rates.containsKey('XAU') && (rates['XAU'] ?? 0) > 0;
          if (!hasXau) {
            final xauRate = await _erService.fetchGoldRate();
            if (xauRate != null) {
              rates = Map.from(rates)..['XAU'] = xauRate;
              await _erService.patchCachedXau(xauRate);
            }
          }
          exchangeRates = rates;
          ratesLoaded = true;
          ratesLastFetched = await _erService.lastFetchedAt();
        }
        ratesFetching = false;
        notifyListeners();
        await _refreshGoldBalances();
      }
    }
  }

  Future<void> refreshRates() => _loadRates(forceNetwork: true);

  /// Reais per unit of [currency] today, in millionths, from the same rates
  /// the accounts use. Null without rates.
  int? fxMicros(String currency) {
    if (currency == 'BRL') return 1000000;
    final rate = convertBetween(1, currency, 'BRL');
    if (rate == null || !rate.isFinite || rate <= 0) return null;
    return (rate * 1000000).round();
  }

  Future<void> _refreshGoldBalances() async {
    // Dollar stocks follow the rate of the dollar accounts.
    for (final c in investmentCurrencies.where((c) => c != 'BRL')) {
      final fx = fxMicros(c);
      if (fx == null) continue;
      try {
        await InvestmentRepository().refreshFx(c, fx);
      } catch (_) {
        // A rate is a convenience: the last one stays.
      }
    }
    if (exchangeRates.isEmpty) return;
    if (!exchangeRates.containsKey('XAU')) return;

    bool changed = false;
    for (int i = 0; i < accounts.length; i++) {
      final acc = accounts[i];
      if (!acc.isGold) continue;
      final grams = acc.goldGrams;
      final karat = acc.goldKarat;
      if (grams == null || grams <= 0 || karat == null) continue;

      final xauAmount = grams * (karat / 24) / 31.1035;
      final newBalance =
          _erService.convert(xauAmount, 'XAU', acc.currency, exchangeRates) ??
              acc.balance;

      if ((newBalance - acc.balance).abs() < 0.001) continue;

      final updated = acc.copyWith(balance: newBalance);
      // Derived from grams and price: each device recomputes it, so it is
      // never journaled as money and never rewrites other account columns.
      await DBHelper.operation(
          'gold.refresh',
          scope: LedgerScope.derived,
          (txn) => txn.update('accounts', {'balance': newBalance},
              where: 'id = ?', whereArgs: [acc.id]));
      accounts[i] = updated;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('settings', jsonEncode(settings.toJson()));
    notifyListeners();
  }

  /// Planning settings that are the same on every device: they live in the
  /// synced `shared_settings` table. Everything else stays on this device.
  static const sharedSettingKeys = {
    'referenceIncome',
    'envelopeShares',
    'weekStart',
    'lockedGoalIds',
    'budgetRules',
    'emergencyPlan',
    'leftoverPlan',
    'goalInvestments',
    'meiProfile',
    'accountChecks',
    'allocationTargets',
  };

  static const _sharedSeededKey = 'nexo_shared_settings_seeded_v1';

  /// Takes the shared values stored in the ledger (from this device or,
  /// through sync, from another one). Once this device seeded its own values,
  /// the ledger is the truth: a missing row means the default (an undone
  /// change, for instance). Before that, a missing row keeps the local value.
  Future<void> _applySharedSettings() async {
    final rows = await DBHelper.getSharedSettings();
    final prefs = await SharedPreferences.getInstance();
    final seeded = prefs.getBool(_sharedSeededKey) ?? false;
    if (rows.isEmpty && !seeded) return;
    final json = settings.toJson();
    final defaults = AppSettings().toJson();
    var changed = false;
    for (final key in sharedSettingKeys) {
      Object? value;
      final raw = rows[key];
      if (raw != null) {
        try {
          value = jsonDecode(raw);
        } on FormatException {
          continue; // A malformed row never breaks the app.
        }
      } else if (seeded) {
        value = defaults[key];
      } else {
        continue;
      }
      if (jsonEncode(json[key]) == jsonEncode(value)) continue;
      json[key] = value;
      changed = true;
    }
    if (!changed) return;
    settings = AppSettings.fromJson(json);
    await prefs.setString('settings', jsonEncode(settings.toJson()));
  }

  /// Writes this device's shared settings that the ledger does not have yet
  /// and that differ from the defaults. Called after a sync round (the other
  /// device's values arrive first) or at start when sync is not active.
  Future<void> seedSharedSettings() async {
    final stored = await DBHelper.getSharedSettings();
    final defaults = AppSettings().toJson();
    final mine = settings.toJson();
    final seed = <String, Object?>{
      for (final k in sharedSettingKeys)
        if (!stored.containsKey(k) &&
            jsonEncode(mine[k]) != jsonEncode(defaults[k]))
          k: mine[k]
    };
    if (seed.isNotEmpty) {
      await DBHelper.saveSharedSettings(seed, 'setting.seed');
    }
    await (await SharedPreferences.getInstance())
        .setBool(_sharedSeededKey, true);
    await _applySharedSettings();
    notifyListeners();
  }

  Future<void> updateSetting(String key, dynamic value) =>
      updateSettings({key: value});

  /// Several settings at once; the shared ones are one ledger operation.
  Future<void> updateSettings(Map<String, dynamic> values) async {
    final shared = {
      for (final e in values.entries)
        if (sharedSettingKeys.contains(e.key)) e.key: e.value
    };
    if (shared.isNotEmpty) {
      await DBHelper.saveSharedSettings(shared, 'setting.update');
    }
    final oldDailyEnabled = settings.dailyReminderEnabled;
    final oldDailyTime = settings.dailyReminderTime;
    for (final e in values.entries) {
      _assignSetting(e.key, e.value);
    }

    _saveSettings();
    notifyListeners();
    if (values.containsKey('hideBalance') ||
        values.containsKey('pinnedWidgetAccountIds')) {
      await updateHomeWidgets();
    }

    if (oldDailyEnabled != settings.dailyReminderEnabled ||
        oldDailyTime != settings.dailyReminderTime) {
      if (settings.dailyReminderEnabled) {
        await _dailyNotif.scheduleDailyReminder(settings.dailyReminderTime);
      } else {
        await _dailyNotif.cancelDailyReminder();
      }
    }
  }

  void _assignSetting(String key, dynamic value) {
    switch (key) {
      case 'currency':
        settings.currency = value as String;
        break;
      case 'themeSeed':
        settings.themeSeed = value as String;
        break;
      case 'themeMode':
        settings.themeMode = value as String;
        break;
      case 'weekStart':
        settings.weekStart = value as String;
        break;
      case 'hideBalance':
        settings.hideBalance = value as bool;
        break;
      case 'userName':
        settings.userName = value as String;
        break;
      case 'appFont':
        settings.appFont = value as String;
        break;
      case 'amoledSurfaces':
        settings.amoledSurfaces = value as bool;
        break;
      case 'dynamicColorEnabled':
        settings.dynamicColorEnabled = value as bool;
        break;
      case 'languageCode':
        settings.languageCode = value as String;
        break;
      case 'budgetAlertsEnabled':
        settings.budgetAlertsEnabled = value as bool;
        break;
      case 'envelopeShares':
        settings.envelopeShares = Map<String, int>.from(value as Map);
        break;
      case 'referenceIncome':
        settings.referenceIncome = (value as num).toDouble();
        break;
      case 'budgetRules':
        settings.budgetRules = (value as Map).cast<String, dynamic>();
        break;
      case 'emergencyPlan':
        settings.emergencyPlan = (value as Map).cast<String, dynamic>();
        break;
      case 'leftoverPlan':
        settings.leftoverPlan = (value as Map).cast<String, dynamic>();
        break;
      case 'goalInvestments':
        settings.goalInvestments = (value as Map).cast<String, dynamic>();
        break;
      case 'meiProfile':
        settings.meiProfile = (value as Map).cast<String, dynamic>();
        break;
      case 'accountChecks':
        settings.accountChecks = (value as Map).cast<String, dynamic>();
        break;
      case 'allocationTargets':
        settings.allocationTargets = (value as Map).cast<String, dynamic>();
        break;
      case 'dailyReminderEnabled':
        settings.dailyReminderEnabled = value as bool;
        break;
      case 'dailyReminderTime':
        settings.dailyReminderTime = value as String;
        break;
      case 'hapticsEnabled':
        settings.hapticsEnabled = value as bool;
        break;
      case 'lockedGoalIds':
        settings.lockedGoalIds = List<String>.from(value as List);
        break;
      case 'homeCards':
        settings.homeCards = List<String>.from(value as List);
        break;
      case 'pinnedWidgetAccountIds':
        settings.pinnedWidgetAccountIds = List<String>.from(value as List);
        break;
    }
  }

  Future<void> completeOnboarding({
    required String name,
    required String currency,
  }) async {
    settings.userName = name;
    settings.currency = currency;
    settings.onboarded = true;
    await _saveSettings();
  }

  // ── Helpers ───────────────────────────────────────────────────────────

  double get totalBalance =>
      accounts.where((a) => !a.excludeFromTotal).fold(0.0, (sum, a) {
        final absBalance = a.balance;
        if (exchangeRates.isEmpty || a.currency == settings.currency) {
          return sum + absBalance;
        }
        return sum +
            (_erService.convert(
                    absBalance, a.currency, settings.currency, exchangeRates) ??
                absBalance);
      });

  /// The one rule for net worth, for any list of positions.
  NetWorthInputs netWorthInputs([List<InvestmentPosition>? positions]) =>
      NetWorthInputs(
          accounts: accounts,
          transactions: transactions,
          metadata: transactionMetadata,
          positions: positions ?? investmentPositions,
          convert: convertToMain,
          assets: assets,
          loans: loans,
          loanPayments: loanPayments,
          lended: lended,
          goals: savingsGoals,
          contributions: savingsContributions);

  /// Net worth today: accounts and cards, bens, investments at the last
  /// price, money in goals, money lent, minus debts.
  double get netWorthNow {
    final data = netWorthInputs();
    return totalBalanceAll +
        totalAssetsValue +
        data.marketValue +
        data.claimsAt(NetWorthInputs.now);
  }

  double get totalBalanceAll => accounts.fold(0.0, (sum, a) {
        final absBalance = a.balance;
        if (exchangeRates.isEmpty || a.currency == settings.currency) {
          return sum + absBalance;
        }
        return sum +
            (_erService.convert(
                    absBalance, a.currency, settings.currency, exchangeRates) ??
                absBalance);
      });

  double convertToMain(double amount, String fromCurrency) {
    if (fromCurrency == settings.currency || exchangeRates.isEmpty) {
      return amount;
    }
    return _erService.convert(
            amount, fromCurrency, settings.currency, exchangeRates) ??
        amount;
  }

  double? convertBetween(double amount, String from, String to) {
    if (from == to) return amount;
    if (exchangeRates.isEmpty) return null;
    return _erService.convert(amount, from, to, exchangeRates);
  }

  /// [convertBetween] for money that is about to be written. Without the
  /// rate there is no amount: writing the same number in another currency
  /// would create or destroy money.
  double _converted(double amount, String from, String to) =>
      convertBetween(amount, from, to) ??
      (throw StateError(
          'Sem a cotação de $from para $to agora. Informe o valor que chegou na outra moeda.'));

  bool canShowConverted(Account account) =>
      ratesLoaded &&
      exchangeRates.isNotEmpty &&
      account.currency != settings.currency &&
      exchangeRates.containsKey(account.currency) &&
      exchangeRates.containsKey(settings.currency);

  bool get goldRatesAvailable =>
      ratesLoaded &&
      exchangeRates.containsKey('XAU') &&
      (exchangeRates['XAU'] ?? 0) > 0;

  double? goldPricePerGram(String currency) {
    if (exchangeRates.isEmpty || !exchangeRates.containsKey('XAU')) return null;
    return _erService.convert(1 / 31.1035, 'XAU', currency, exchangeRates);
  }

  double? computeGoldValue({
    required double grams,
    required int karat,
    required String currency,
  }) {
    if (exchangeRates.isEmpty || !exchangeRates.containsKey('XAU')) return null;
    final xauAmount = grams * (karat / 24) / 31.1035;
    return _erService.convert(xauAmount, 'XAU', currency, exchangeRates);
  }

  Account? accountById(String id) =>
      accounts.where((a) => a.id == id).firstOrNull;
  AppCategory? categoryById(String id) =>
      categories.where((c) => c.id == id).firstOrNull;

  /// Category to show for [t]: none for transfer legs and balance
  /// adjustments, which are neither spending nor income (older transfers
  /// were stored with the first expense category).
  AppCategory? categoryFor(AppTransaction t) {
    final source = transactionMetadata[t.id]?.source ?? '';
    if (source.startsWith('transfer:') || source == 'opening_balance') {
      return null;
    }
    return categoryById(t.categoryId);
  }

  String categoryLabel(AppTransaction t) {
    final source = transactionMetadata[t.id]?.source ?? '';
    if (source.startsWith('transfer:')) return 'Transferência';
    if (source == 'opening_balance') return 'Ajuste de saldo';
    return categoryById(t.categoryId)?.name ?? 'Sem categoria';
  }

  LendedPerson? personById(String id) =>
      lendedPeople.where((p) => p.id == id).firstOrNull;

  // ── Accounts ─────────────────────────────────────────────────────────
  bool toggleWidgetPin(String id) {
    final pins = List<String>.from(settings.pinnedWidgetAccountIds);
    if (pins.contains(id)) {
      pins.remove(id);
    } else {
      if (pins.length >= 3) return false;
      pins.add(id);
    }
    updateSetting('pinnedWidgetAccountIds', pins);
    return true;
  }

  Future<void> addAccount(Account a) => _persistAccount(a, create: true);

  /// [original] is the account as the editing screen loaded it. Only the
  /// balance difference typed by the person is applied, so a balance changed
  /// meanwhile (another flow or, later, another device) is never reverted.
  Future<void> updateAccount(Account a, {Account? original}) =>
      _persistAccount(a,
          create: false, original: original ?? accountById(a.id));

  Future<void> _persistAccount(Account a,
      {required bool create, Account? original}) async {
    final previouslyReminded =
        accountById(a.id)?.creditReminderEnabled ?? false;
    final db = await DBHelper.database;
    await ledgerTransaction(db, create ? 'account.create' : 'account.update',
        (txn) async {
      final previous =
          await txn.query('accounts', where: 'id = ?', whereArgs: [a.id]);
      await DBHelper.validateInvestmentCashAccount(txn, a);
      final double difference;
      if (create) {
        await txn.insert('accounts', a.toMap());
        difference = a.balance;
      } else {
        if (previous.isEmpty) throw StateError('Conta não encontrada.');
        final stored = (previous.first['balance'] as num).toDouble();
        final base = original?.balance ?? stored;
        difference = a.balance - base;
        final row = a.toMap()
          ..['balance'] = base == stored ? a.balance : stored + difference;
        await txn.update('accounts', row, where: 'id = ?', whereArgs: [a.id]);
      }
      if (a.type == 'credit' && difference.abs() > .005) {
        final tx = AppTransaction(
            id: newId(),
            type: difference < 0 ? 'expense' : 'income',
            amount: difference.abs(),
            description: create
                ? 'Saldo inicial do cartão'
                : 'Ajuste do saldo do cartão',
            accountId: a.id,
            categoryId: '',
            date: DateTime.now(),
            currency: a.currency);
        await txn.insert('transactions', tx.toMap());
        await txn.insert(
            'transaction_metadata',
            TransactionMetadata(
                    transactionId: tx.id,
                    excludeFromSpending: true,
                    source: 'opening_balance')
                .toMap());
      }
    });
    await _reloadLedger();
    // A balance typed by the person: the internal check starts over.
    if (!create) await LedgerAudit.forget(a.id);
    if (previouslyReminded) await CreditReminderService().cancelReminder(a.id);
    if (a.type == 'credit' && a.creditReminderEnabled)
      await CreditReminderService().scheduleReminder(a);
  }

  /// Refused (FormatException) while anything still depends on the account.
  Future<void> deleteAccount(String id) async {
    await DBHelper.deleteAccount(id);
    await CreditReminderService().cancelReminder(id);
    accounts = await DBHelper.getAccounts();
    transactions = await DBHelper.getTransactions();
    notifyListeners();
  }

  // ── Categories ────────────────────────────────────────────────────────
  Future<void> addCategory(AppCategory c) async {
    await DBHelper.insertCategory(c);
    categories = await DBHelper.getCategories();
    notifyListeners();
  }

  Future<void> updateCategory(AppCategory c) async {
    await DBHelper.updateCategory(c);
    categories = await DBHelper.getCategories();
    notifyListeners();
  }

  /// How many entries, recurring items and budgets use a category: deleting
  /// it leaves them without one.
  ({int entries, int recurring, int budgets}) categoryUses(String id) => (
        entries: transactions.where((t) => t.categoryId == id).length,
        recurring: recurring.where((r) => r.categoryId == id).length,
        budgets: budgets.where((b) => b.categoryId == id).length,
      );

  Future<void> deleteCategory(String id) async {
    await DBHelper.deleteCategory(id);
    categories = await DBHelper.getCategories();
    notifyListeners();
  }

  // ── Transactions ──────────────────────────────────────────────────────

  double _txDelta(AppTransaction t, {bool reverse = false}) {
    final acc = accountById(t.accountId);
    final accCurrency = acc?.currency ?? settings.currency;
    final txCurrency = t.currency.isEmpty ? accCurrency : t.currency;

    double amount = t.amount;
    if (txCurrency != accCurrency && exchangeRates.isNotEmpty) {
      amount =
          _erService.convert(amount, txCurrency, accCurrency, exchangeRates) ??
              amount;
    }
    final sign = t.type == 'income' ? 1.0 : -1.0;
    return (reverse ? -sign : sign) * amount;
  }

  Map<String, TransactionMetadata> transactionMetadata = {};

  Future<void> refreshInvestmentCash() async {
    accounts = await DBHelper.getAccounts();
    transactions = await DBHelper.getTransactions();
    transactionMetadata = await TransactionMetadataService.instance
        .getForMany(transactions.map((t) => t.id));
    TransactionMetadataService.instance.revision.value++;
    notifyListeners();
    await updateHomeWidgets();
  }

  Future<void> _reloadLedger() async {
    transactions = await DBHelper.getTransactions();
    accounts = await DBHelper.getAccounts();
    categories = await DBHelper.getCategories();
    transactionMetadata = await TransactionMetadataService.instance
        .getForMany(transactions.map((t) => t.id));
    TransactionMetadataService.instance.revision.value++;
    notifyListeners();
    await updateHomeWidgets();
    await FinancialReminders.instance.refresh(this);
  }

  /// Fixing a balance is never income or spending. An entry typed (or asked
  /// by the assistant, or confirmed from the bank) in the person's
  /// "Ajuste de saldo" category moves the balance the same way and is kept
  /// as a neutral adjustment, like the account's own "ajustar saldo".
  TransactionMetadata _asAdjustment(AppTransaction t, TransactionMetadata m) {
    final category = categoryById(t.categoryId);
    if (category == null || !FinanceRules.isAdjustmentCategory(category.name)) {
      return m;
    }
    final plain = m.source == 'manual' ||
        m.source == 'assistant' ||
        m.source.startsWith('notification');
    if (!plain || m.excludeFromSpending) return m;
    if (m.isPending) {
      throw StateError(
          'Acerto de saldo não fica pendente: ele já aconteceu. Escolha outra categoria ou lance como pago.');
    }
    if ((m.installmentTotal ?? 1) > 1) {
      throw StateError('Ajuste de saldo não se divide em parcelas.');
    }
    return TransactionMetadata.fromMap({
      ...m.toMap(),
      'exclude_from_spending': 1,
      'source': 'opening_balance',
    });
  }

  /// Old entries in an "Ajuste de saldo" category that still count as
  /// income or spending: offered for conversion with
  /// [markAsBalanceAdjustment].
  List<AppTransaction> get adjustmentsCountedAsMoney {
    final ids = {
      for (final c in categories)
        if (FinanceRules.isAdjustmentCategory(c.name)) c.id
    };
    if (ids.isEmpty) return const [];
    return [
      for (final t in transactions)
        if (ids.contains(t.categoryId) &&
            !FinanceRules.isNeutral(t, transactionMetadata[t.id]) &&
            transactionMetadata[t.id]?.isPending != true)
          t
    ];
  }

  Future<void> addTransaction(AppTransaction t,
      {TransactionMetadata? metadata,
      bool generateInstallments = true,
      String? suggestionId}) async {
    final db = await DBHelper.database;
    if (!t.amount.isFinite ||
        t.amount <= 0 ||
        accountById(t.accountId) == null ||
        !['income', 'expense'].contains(t.type)) {
      throw ArgumentError('Conta, tipo ou valor inválido.');
    }
    final meta =
        _asAdjustment(t, metadata ?? TransactionMetadata(transactionId: t.id));
    await ledgerTransaction(db, 'transaction.add', (txn) async {
      if (suggestionId != null)
        await DBHelper.confirmSuggestion(txn, suggestionId, t.id);
      final current = meta.installmentCurrent ?? 1;
      final total =
          generateInstallments ? meta.installmentTotal ?? current : current;
      if (current < 1 || total < current || total > 600)
        throw ArgumentError('Parcelas inválidas (máximo 600).');
      for (var installment = current; installment <= total; installment++) {
        final first = installment == current;
        final date = BillingCycle.date(
            t.date.year, t.date.month + installment - current, t.date.day);
        final tx = first
            ? t
            : AppTransaction(
                id: '${t.id}:installment:$installment',
                type: t.type,
                amount: t.amount,
                description: t.description,
                accountId: t.accountId,
                categoryId: t.categoryId,
                date: date,
                note: t.note,
                currency: t.currency);
        final itemMeta = first
            ? meta
            : TransactionMetadata(
                transactionId: tx.id,
                subcategory: meta.subcategory,
                status: accountById(t.accountId)?.type == 'credit'
                    ? 'paid'
                    : 'pending',
                dueDate: date,
                expenseClass: meta.expenseClass,
                excludeFromSpending: meta.excludeFromSpending,
                installmentCurrent: installment,
                installmentTotal: total,
                source: 'installment',
                affectsBalance: meta.affectsBalance);
        await txn.insert('transactions', tx.toMap());
        await txn.insert('transaction_metadata', itemMeta.toMap());
        if (!itemMeta.isPending && itemMeta.affectsBalance) {
          await txn.rawUpdate(
              'UPDATE accounts SET balance = balance + ? WHERE id = ?',
              [_txDelta(tx), tx.accountId]);
        }
      }
    });
    await _reloadLedger();
    await _checkBudgetAlert(t);
  }

  Future<void> updateTransaction(
      AppTransaction updated, AppTransaction original,
      {TransactionMetadata? metadata}) async {
    final old = await TransactionMetadataService.instance.getFor(original.id);
    final investment = original.id.startsWith('investment:') ||
        old.source.startsWith('investment:');
    if (investment &&
        (updated.amount != original.amount ||
            updated.type != original.type ||
            updated.accountId != original.accountId ||
            updated.currency != original.currency ||
            !updated.date.isAtSameMomentAs(original.date))) {
      throw const FormatException(
          'Revise esta movimentação em Investimentos para manter conta e carteira consistentes.');
    }
    if (old.source.startsWith('transfer:'))
      throw StateError(
          'Para alterar uma transferência, exclua o par e registre novamente.');
    if (old.source.startsWith('shared_bill:') &&
        updated.amount != original.amount) {
      throw StateError('O valor do rateio vem da despesa dividida.');
    }
    final meta = investment ? old : metadata ?? old;
    final db = await DBHelper.database;
    await ledgerTransaction(db, 'transaction.update', (txn) async {
      if (!old.isPending && old.affectsBalance) {
        await txn.rawUpdate(
            'UPDATE accounts SET balance = balance + ? WHERE id = ?',
            [_txDelta(original, reverse: true), original.accountId]);
      }
      if (!meta.isPending && meta.affectsBalance) {
        await txn.rawUpdate(
            'UPDATE accounts SET balance = balance + ? WHERE id = ?',
            [_txDelta(updated), updated.accountId]);
      }
      await txn.update('transactions', updated.toMap(),
          where: 'id = ?', whereArgs: [updated.id]);
      await txn.delete('transaction_metadata',
          where: 'transaction_id = ?', whereArgs: [updated.id]);
      await txn.insert('transaction_metadata', meta.toMap());
    });
    await _reloadLedger();
    await _checkBudgetAlert(updated);
  }

  /// The IOF of an international card purchase reaches the bank a day or
  /// two after it, as its own movement: it belongs to the purchase. Adds it
  /// to the entry and links the bank's IOF movement to it, in one operation.
  Future<void> addIofToTransaction(
      String transactionId, String suggestionId, double iof) async {
    if (!iof.isFinite || iof <= 0) throw ArgumentError('IOF inválido.');
    final meta =
        await TransactionMetadataService.instance.getFor(transactionId);
    if (meta.source.startsWith('transfer:') ||
        meta.source.startsWith('investment:') ||
        meta.source.startsWith('shared_bill:') ||
        meta.source == 'opening_balance') {
      throw ArgumentError('Esta movimentação não recebe IOF.');
    }
    final db = await DBHelper.database;
    late AppTransaction updated;
    await ledgerTransaction(db, 'transaction.add_iof', (txn) async {
      final rows = await txn
          .query('transactions', where: 'id = ?', whereArgs: [transactionId]);
      if (rows.isEmpty) throw ArgumentError('Compra não encontrada.');
      final current = AppTransaction.fromMap(rows.first);
      if (current.type != 'expense') {
        throw ArgumentError('O IOF só se soma a uma compra.');
      }
      await DBHelper.confirmSuggestion(txn, suggestionId, transactionId);
      final label =
          'Inclui IOF de R\$ ${iof.toStringAsFixed(2).replaceAll('.', ',')}';
      updated = AppTransaction(
          id: current.id,
          type: current.type,
          amount: double.parse((current.amount + iof).toStringAsFixed(2)),
          description: current.description,
          accountId: current.accountId,
          categoryId: current.categoryId,
          date: current.date,
          note: current.note.isEmpty ? label : '${current.note} · $label',
          currency: current.currency);
      await txn.update('transactions', updated.toMap(),
          where: 'id = ?', whereArgs: [transactionId]);
      if (!meta.isPending && meta.affectsBalance) {
        await txn.rawUpdate(
            'UPDATE accounts SET balance = balance + ? WHERE id = ?',
            [_txDelta(updated) - _txDelta(current), current.accountId]);
      }
    });
    await _reloadLedger();
    await _checkBudgetAlert(updated);
  }

  /// Undo of [addIofToTransaction]: the purchase goes back to its own
  /// amount. The IOF movement returns to the inbox by the caller.
  Future<void> removeIofFromTransaction(
      String transactionId, double iof) async {
    if (!iof.isFinite || iof <= 0) throw ArgumentError('IOF inválido.');
    final meta =
        await TransactionMetadataService.instance.getFor(transactionId);
    final db = await DBHelper.database;
    await ledgerTransaction(db, 'transaction.update', (txn) async {
      final rows = await txn
          .query('transactions', where: 'id = ?', whereArgs: [transactionId]);
      if (rows.isEmpty) return;
      final current = AppTransaction.fromMap(rows.first);
      if (current.amount - iof <= 0.004) {
        throw ArgumentError('O IOF é maior que a compra.');
      }
      final label =
          'Inclui IOF de R\$ ${iof.toStringAsFixed(2).replaceAll('.', ',')}';
      final updated = AppTransaction(
          id: current.id,
          type: current.type,
          amount: double.parse((current.amount - iof).toStringAsFixed(2)),
          description: current.description,
          accountId: current.accountId,
          categoryId: current.categoryId,
          date: current.date,
          note: current.note
              .replaceAll(' · $label', '')
              .replaceAll(label, '')
              .trim(),
          currency: current.currency);
      await txn.update('transactions', updated.toMap(),
          where: 'id = ?', whereArgs: [transactionId]);
      if (!meta.isPending && meta.affectsBalance) {
        await txn.rawUpdate(
            'UPDATE accounts SET balance = balance + ? WHERE id = ?',
            [_txDelta(updated) - _txDelta(current), current.accountId]);
      }
    });
    await _reloadLedger();
  }

  Future<void> _checkBudgetAlert(AppTransaction t) async {
    if (!settings.budgetAlertsEnabled) return;
    if (t.type != 'expense') return;
    final b = budgetForCategory(t.categoryId);
    if (b == null) return;
    if (budgetExceeded(b)) {
      final cat = categoryById(t.categoryId);
      if (cat != null) {
        await _budgetNotif.showBudgetExceeded(b, cat, budgetSpent(b));
      }
    }
  }

  Future<void> deleteTransaction(String id) async {
    if (id.startsWith('investment:')) {
      throw const FormatException(
          'Exclua a operação em Investimentos. O valor da conta será estornado junto.');
    }
    final meta = await TransactionMetadataService.instance.getFor(id);
    final db = await DBHelper.database;
    final ids = meta.source.startsWith('transfer:')
        ? (await db.query('transaction_metadata',
                where: 'source = ?', whereArgs: [meta.source]))
            .map((r) => r['transaction_id'] as String)
            .toList()
        : [id];
    final reopens = meta.source.startsWith('lended_received:');
    await ledgerTransaction(db, 'transaction.delete', (txn) async {
      for (final txId in ids) {
        final rows =
            await txn.query('transactions', where: 'id = ?', whereArgs: [txId]);
        if (rows.isEmpty) continue;
        final t = AppTransaction.fromMap(rows.first);
        final metas = await txn.query('transaction_metadata',
            where: 'transaction_id = ?', whereArgs: [txId]);
        final m = metas.isEmpty
            ? TransactionMetadata(transactionId: txId)
            : TransactionMetadata.fromMap(metas.first);
        if (!m.isPending && m.affectsBalance) {
          await txn.rawUpdate(
              'UPDATE accounts SET balance = balance + ? WHERE id = ?',
              [_txDelta(t, reverse: true), t.accountId]);
        }
        // A receipt taken back: the part is owed again.
        if (m.source.startsWith('lended_received:')) {
          await txn.update('lended_money', {'is_settled': 0},
              where: 'id = ?',
              whereArgs: [m.source.substring('lended_received:'.length)]);
        }
        await txn.delete('card_invoice_payments',
            where: 'id = ?', whereArgs: [txId]);
        await txn.delete('transactions', where: 'id = ?', whereArgs: [txId]);
      }
    });
    await _reloadLedger();
    if (reopens) await _reloadLended();
  }

  // ── Batch changes (assistant and, later, multi-select screens) ─────────

  /// Ids of [ids] that are plain entries: not transfers, investment cash or
  /// balance adjustments, which have their own rules. [investments] lets
  /// investment cash through, for changes that do not touch money.
  Future<void> _requirePlain(DatabaseExecutor txn, List<String> ids,
      {bool investments = false}) async {
    for (final id in ids) {
      if (id.startsWith('investment:') && !investments) {
        throw const FormatException(
            'Movimentações de investimento são alteradas em Investir.');
      }
      final rows = await txn.query('transaction_metadata',
          columns: ['source'], where: 'transaction_id = ?', whereArgs: [id]);
      final source = rows.isEmpty ? '' : rows.single['source'] as String;
      if (source.startsWith('transfer:') ||
          (source.startsWith('investment:') && !investments)) {
        throw const FormatException(
            'Transferências e investimentos não entram em alterações em lote.');
      }
    }
  }

  Future<List<AppTransaction>> _stored(
      DatabaseExecutor txn, List<String> ids) async {
    final found = <AppTransaction>[];
    for (final id in ids) {
      final rows =
          await txn.query('transactions', where: 'id = ?', whereArgs: [id]);
      if (rows.isEmpty) throw StateError('Lançamento não encontrado: $id.');
      found.add(AppTransaction.fromMap(rows.single));
    }
    return found;
  }

  Future<TransactionMetadata> _metaIn(DatabaseExecutor txn, String id) async {
    final rows = await txn.query('transaction_metadata',
        where: 'transaction_id = ?', whereArgs: [id]);
    return rows.isEmpty
        ? TransactionMetadata(transactionId: id)
        : TransactionMetadata.fromMap(rows.single);
  }

  /// Category, subcategory or kind (normal/extraordinary) of many entries at
  /// once. Amounts, accounts and status never change, so balances do not.
  Future<int> updateTransactionsBulk(List<String> ids,
      {String? categoryId, String? subcategory, String? expenseClass}) async {
    if (ids.isEmpty) return 0;
    if (expenseClass != null &&
        !['normal', 'extraordinary'].contains(expenseClass)) {
      throw ArgumentError('Tipo de gasto inválido.');
    }
    final db = await DBHelper.database;
    await ledgerTransaction(db, 'transaction.bulk_update', (txn) async {
      // Investment cash has no spending kind of its own to change.
      await _requirePlain(txn, ids, investments: expenseClass == null);
      final rows = await _stored(txn, ids);
      if (categoryId != null) {
        final cats = await txn
            .query('categories', where: 'id = ?', whereArgs: [categoryId]);
        if (cats.isEmpty) throw StateError('A categoria não existe mais.');
        final type = cats.single['type'] as String;
        if (rows.any((t) => t.type != type)) {
          throw StateError(
              'A categoria é de ${type == 'income' ? 'receita' : 'despesa'} e há lançamentos do outro tipo.');
        }
      }
      for (final t in rows) {
        if (categoryId != null) {
          await txn.update('transactions', {'category_id': categoryId},
              where: 'id = ?', whereArgs: [t.id]);
        }
        if (subcategory == null && expenseClass == null) continue;
        final m = (await _metaIn(txn, t.id)).toMap();
        if (subcategory != null) m['subcategory'] = subcategory.trim();
        if (expenseClass != null) m['expense_class'] = expenseClass;
        await txn.insert('transaction_metadata', m,
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
    await _reloadLedger();
    return ids.length;
  }

  /// Old balance corrections recorded as income or expense become neutral
  /// adjustments ("Ajuste de saldo"): the balance stays, but they no longer
  /// count as income or spending.
  Future<int> markAsBalanceAdjustment(List<String> ids) async {
    if (ids.isEmpty) return 0;
    final db = await DBHelper.database;
    await ledgerTransaction(db, 'transaction.neutralize', (txn) async {
      await _requirePlain(txn, ids);
      final rows = await _stored(txn, ids);
      for (final t in rows) {
        final m = await _metaIn(txn, t.id);
        if (m.isPending) {
          throw StateError(
              '"${t.description}" está pendente: um ajuste de saldo já aconteceu.');
        }
        await txn.insert(
            'transaction_metadata',
            {
              ...m.toMap(),
              'exclude_from_spending': 1,
              'source': 'opening_balance',
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
    await _reloadLedger();
    return ids.length;
  }

  /// Deletes several entries as one operation (each balance reversed as in
  /// [deleteTransaction]; a transfer goes with its other side).
  Future<int> deleteTransactions(List<String> ids) async {
    if (ids.isEmpty) return 0;
    if (ids.any((id) => id.startsWith('investment:'))) {
      throw const FormatException(
          'Exclua operações de investimento em Investir.');
    }
    final db = await DBHelper.database;
    final all = <String>{};
    for (final id in ids) {
      final meta = await TransactionMetadataService.instance.getFor(id);
      if (meta.source.startsWith('transfer:')) {
        all.addAll((await db.query('transaction_metadata',
                where: 'source = ?', whereArgs: [meta.source]))
            .map((r) => r['transaction_id'] as String));
      } else {
        all.add(id);
      }
    }
    await ledgerTransaction(db, 'transaction.bulk_delete', (txn) async {
      for (final txId in all) {
        final rows =
            await txn.query('transactions', where: 'id = ?', whereArgs: [txId]);
        if (rows.isEmpty) continue;
        final t = AppTransaction.fromMap(rows.first);
        final m = await _metaIn(txn, txId);
        if (!m.isPending && m.affectsBalance) {
          await txn.rawUpdate(
              'UPDATE accounts SET balance = balance + ? WHERE id = ?',
              [_txDelta(t, reverse: true), t.accountId]);
        }
        await txn.delete('card_invoice_payments',
            where: 'id = ?', whereArgs: [txId]);
        await txn.delete('transactions', where: 'id = ?', whereArgs: [txId]);
      }
    });
    await _reloadLedger();
    return all.length;
  }

  /// Turns one purchase into [count] monthly installments that add up to
  /// the same total (the first carries the leftover cents). On a card they
  /// are all on the card; elsewhere the later ones are pending bills.
  Future<void> splitTransaction(String id, int count) async {
    if (count < 2 || count > 120) {
      throw ArgumentError('Informe de 2 a 120 parcelas.');
    }
    final db = await DBHelper.database;
    await ledgerTransaction(db, 'transaction.split', (txn) async {
      await _requirePlain(txn, [id]);
      final t = (await _stored(txn, [id])).single;
      final meta = await _metaIn(txn, id);
      if (meta.installmentTotal != null) {
        throw StateError('Este lançamento já é uma parcela.');
      }
      if (meta.source == 'opening_balance') {
        throw StateError('Ajuste de saldo não se divide em parcelas.');
      }
      final credit = accountById(t.accountId)?.type == 'credit';
      final totalCents = (t.amount * 100).round();
      final each = totalCents ~/ count;
      final first = each + totalCents - each * count;
      for (var i = 1; i <= count; i++) {
        final cents = i == 1 ? first : each;
        final tx = i == 1
            ? t.copyWith(amount: cents / 100)
            : AppTransaction(
                id: '${t.id}:installment:$i',
                type: t.type,
                amount: cents / 100,
                description: t.description,
                accountId: t.accountId,
                categoryId: t.categoryId,
                date: BillingCycle.date(
                    t.date.year, t.date.month + i - 1, t.date.day),
                note: t.note,
                currency: t.currency);
        final m = TransactionMetadata(
            transactionId: tx.id,
            subcategory: meta.subcategory,
            status: i == 1 ? meta.status : (credit ? 'paid' : 'pending'),
            dueDate: i == 1 ? meta.dueDate : (credit ? null : tx.date),
            expenseClass: meta.expenseClass,
            excludeFromSpending: meta.excludeFromSpending,
            installmentCurrent: i,
            installmentTotal: count,
            source: i == 1 ? meta.source : 'installment',
            affectsBalance: meta.affectsBalance);
        if (i == 1) {
          // Only the difference reaches the balance: the rest was applied.
          if (!meta.isPending && meta.affectsBalance) {
            await txn.rawUpdate(
                'UPDATE accounts SET balance = balance + ? WHERE id = ?', [
              _txDelta(tx) - _txDelta(t),
              t.accountId,
            ]);
          }
          await txn.update('transactions', tx.toMap(),
              where: 'id = ?', whereArgs: [t.id]);
        } else {
          if ((await txn
                  .query('transactions', where: 'id = ?', whereArgs: [tx.id]))
              .isNotEmpty) {
            throw StateError('Já existe uma parcela com este número.');
          }
          await txn.insert('transactions', tx.toMap());
          if (!m.isPending && m.affectsBalance) {
            await txn.rawUpdate(
                'UPDATE accounts SET balance = balance + ? WHERE id = ?',
                [_txDelta(tx), tx.accountId]);
          }
        }
        await txn.insert('transaction_metadata', m.toMap(),
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
    await _reloadLedger();
  }

  /// Moves everything of category [fromId] to [intoId] (entries, recurring
  /// items, import rules and its budget when [intoId] has none) and deletes
  /// [fromId]. Money does not move.
  Future<int> mergeCategory(String fromId, String intoId) async {
    if (fromId == intoId) throw ArgumentError('Escolha categorias diferentes.');
    final db = await DBHelper.database;
    var moved = 0;
    await ledgerTransaction(db, 'category.merge', (txn) async {
      final from =
          await txn.query('categories', where: 'id = ?', whereArgs: [fromId]);
      final into =
          await txn.query('categories', where: 'id = ?', whereArgs: [intoId]);
      if (from.isEmpty || into.isEmpty) {
        throw StateError('Uma das categorias não existe mais.');
      }
      if (from.single['type'] != into.single['type']) {
        throw StateError('Só dá para juntar categorias do mesmo tipo.');
      }
      moved = await txn.update('transactions', {'category_id': intoId},
          where: 'category_id = ?', whereArgs: [fromId]);
      await txn.update('recurring_payments', {'category_id': intoId},
          where: 'category_id = ?', whereArgs: [fromId]);
      await txn.update('import_rules', {'category_id': intoId},
          where: 'category_id = ?', whereArgs: [fromId]);
      final kept = await txn
          .query('budgets', where: 'category_id = ?', whereArgs: [intoId]);
      if (kept.isEmpty) {
        await txn.update('budgets', {'category_id': intoId},
            where: 'category_id = ?', whereArgs: [fromId]);
      } else {
        await txn
            .delete('budgets', where: 'category_id = ?', whereArgs: [fromId]);
      }
      await txn.delete('categories', where: 'id = ?', whereArgs: [fromId]);
    });
    categories = await DBHelper.getCategories();
    recurring = await DBHelper.getRecurring();
    budgets = await DBHelper.getBudgets();
    await _reloadLedger();
    return moved;
  }

  /// A card bill paid at the bank, as Open Finance saw it: registered
  /// against the invoice that was due (closed before the payment), or the
  /// open one when the amount only fits there (an early payment), or as a
  /// plain payment to the card when it fits neither. Never a new expense.
  Future<void> payInvoiceFromBank({
    required String fromId,
    required String cardId,
    required double amount,
    required DateTime paidOn,
    String? suggestionId,
    String? pairSuggestionId,
    String? id,
  }) async {
    final card = accountById(cardId);
    if (card == null || card.type != 'credit') {
      throw ArgumentError('Escolha o cartão da fatura.');
    }
    final open = BillingCycle.forDate(paidOn, card.statementDay, card.dueDay);
    final closed = BillingCycle.forDate(
        open.start.subtract(const Duration(days: 1)),
        card.statementDay,
        card.dueDay);
    final invoices = await CardInvoices.load(await DBHelper.database, card);
    DateTime? cycleEnd;
    for (final cycle in [closed, open]) {
      if (amount <= invoices.payable(cycle.end) + 0.005) {
        cycleEnd = cycle.end;
        break;
      }
    }
    await addTransfer(
        fromId: fromId,
        toId: cardId,
        fromAmount: amount,
        invoiceCycleEnd: cycleEnd,
        occurredAt: paidOn,
        note: 'Pagamento da fatura ${card.name}',
        suggestionId: suggestionId,
        pairSuggestionId: pairSuggestionId,
        id: id);
  }

  Future<void> addTransfer({
    required String fromId,
    required String toId,
    required double fromAmount,
    double? toAmount,
    String note = '',
    DateTime? invoiceCycleEnd,
    String? suggestionId,
    String? pairSuggestionId,
    DateTime? occurredAt,
    String? id,
  }) async {
    if (fromId == toId ||
        !fromAmount.isFinite ||
        fromAmount <= 0 ||
        (toAmount != null && (!toAmount.isFinite || toAmount <= 0))) {
      throw ArgumentError('Selecione contas diferentes e um valor positivo.');
    }
    final fromAcc = accountById(fromId);
    final toAcc = accountById(toId);
    final fromCurrency = fromAcc?.currency ?? settings.currency;
    final toCurrency = toAcc?.currency ?? settings.currency;

    final double creditAmount;
    if (toAmount != null) {
      creditAmount = toAmount;
    } else if (fromCurrency == toCurrency) {
      creditAmount = fromAmount;
    } else {
      creditAmount = _converted(fromAmount, fromCurrency, toCurrency);
    }

    final now = occurredAt ?? DateTime.now();
    // A transfer is neither spending nor income: no category.
    const catId = '';

    // A fixed id (from a bank movement) makes the same transfer the same
    // on every device: registered twice, it is still one.
    final debit = AppTransaction(
      id: id ?? newId(),
      type: 'expense',
      amount: fromAmount,
      description: fromCurrency == toCurrency
          ? 'Transferência enviada'
          : 'Câmbio enviado',
      accountId: fromId,
      categoryId: catId,
      date: now,
      note: note,
      currency: fromCurrency,
    );
    final credit = AppTransaction(
      id: id == null ? newId() : '$id:in',
      type: 'income',
      amount: creditAmount,
      description: fromCurrency == toCurrency
          ? 'Transferência recebida'
          : 'Câmbio recebido',
      accountId: toId,
      categoryId: catId,
      date: now,
      note: note,
      currency: toCurrency,
    );
    if (fromAcc == null || toAcc == null)
      throw StateError('Conta não encontrada.');
    final db = await DBHelper.database;
    await ledgerTransaction(
        db, invoiceCycleEnd == null ? 'transfer.add' : 'invoice.pay',
        (txn) async {
      if (invoiceCycleEnd != null) {
        final key = DateFormat('yyyy-MM-dd').format(invoiceCycleEnd);
        // Older invoices are paid first, so they count in what fits here.
        final payable =
            (await CardInvoices.load(txn, toAcc)).payable(invoiceCycleEnd);
        if (creditAmount > payable + 0.005)
          throw StateError(
              'O valor supera a fatura em aberto. Atualize a tela.');
        await txn.insert('card_invoice_payments', {
          'id': debit.id,
          'card_id': toId,
          'cycle_end': key,
          'amount': creditAmount,
          'paid_at': now.toIso8601String()
        });
      }
      if (suggestionId != null)
        await DBHelper.confirmSuggestion(txn, suggestionId, debit.id);
      // The other bank's side of the same money: it is the credit leg.
      if (pairSuggestionId != null)
        await DBHelper.confirmSuggestion(txn, pairSuggestionId, credit.id);
      for (final tx in [debit, credit]) {
        await txn.insert('transactions', tx.toMap());
        await txn.insert(
            'transaction_metadata',
            TransactionMetadata(
                    transactionId: tx.id,
                    excludeFromSpending: true,
                    source: 'transfer:${debit.id}')
                .toMap());
      }
      await txn.rawUpdate(
          'UPDATE accounts SET balance = balance - ? WHERE id = ?',
          [fromAmount, fromId]);
      await txn.rawUpdate(
          'UPDATE accounts SET balance = balance + ? WHERE id = ?',
          [creditAmount, toId]);
    });
    await _reloadLedger();
  }

  // ── Recurring ─────────────────────────────────────────────────────────
  Future<void> addRecurring(RecurringPayment r) async {
    await DBHelper.insertRecurring(r);
    recurring = await DBHelper.getRecurring();
    notifyListeners();
    if (r.reminderEnabled) {
      await _notif.scheduleReminder(r, settings.currency);
    }
    await FinancialReminders.instance.refresh(this);
  }

  Future<void> updateRecurring(RecurringPayment r) async {
    await _notif.cancelReminder(r.id);
    await DBHelper.updateRecurring(r);
    recurring = await DBHelper.getRecurring();
    notifyListeners();
    if (r.reminderEnabled) {
      await _notif.scheduleReminder(r, settings.currency);
    }
    await FinancialReminders.instance.refresh(this);
  }

  Future<void> deleteRecurring(String id) async {
    await _notif.cancelReminder(id);
    await DBHelper.deleteRecurring(id);
    _historyCache.remove(id);
    recurring = await DBHelper.getRecurring();
    recurringHistoryCount = await DBHelper.getRecurringHistoryCount();
    notifyListeners();
    await FinancialReminders.instance.refresh(this);
  }

  Future<void> markRecurringPaid(RecurringPayment r) =>
      _completeRecurring(r, false);

  Future<void> skipNextRecurring(RecurringPayment r) =>
      _completeRecurring(r, true);

  /// A bank movement that is the open occurrence of [expected]: the
  /// recurring is paid with the bank's amount and day, and the suggestion
  /// is tied to that entry in the same write. Throws when the occurrence was
  /// completed meanwhile (on this device or another): the suggestion then
  /// stays in the queue and links itself to that entry.
  Future<String> payRecurringFromBank(RecurringPayment expected,
      {required String suggestionId,
      required double amount,
      required DateTime paidOn}) async {
    final id = await _completeRecurring(expected, false,
        amount: amount, paidOn: paidOn, suggestionId: suggestionId);
    if (id == null) {
      throw StateError(
          'Esta ocorrência já foi resolvida. A lista vai se atualizar.');
    }
    return id;
  }

  /// "Já foi paga": the open occurrence of [expected] is [entryId], an
  /// entry already in the Nexo (typed by hand, or confirmed from the bank
  /// before the app knew it was the recurring). The recurring advances and
  /// nothing new is entered.
  Future<void> linkRecurringToEntry(
      RecurringPayment expected, String entryId) async {
    final entry = transactions.where((t) => t.id == entryId).firstOrNull;
    if (entry == null) throw StateError('O lançamento não existe mais.');
    if (entry.type != expected.paymentType) {
      throw StateError('O lançamento é de outro tipo (receita ou despesa).');
    }
    final id = await _completeRecurring(expected, false, linkTo: entry);
    if (id == null) {
      throw StateError('Esta ocorrência já foi resolvida.');
    }
  }

  /// Entries that may already be the open occurrence of [r]: same type and
  /// account, a similar name, an amount and a day close to the occurrence
  /// (the same window the bank movements use), not tied to a recurring yet.
  List<AppTransaction> recurringPaidCandidates(RecurringPayment r) {
    if (!r.canComplete || r.hasSkippedInstallments) return const [];
    final due = RecurringDue(
        id: r.id,
        name: r.name,
        accountId: r.accountId,
        type: r.paymentType,
        amountCents: (r.nextActionAmount * 100).round(),
        date: r.nextActionDate);
    final taken = {
      for (final t in transactions)
        if ((transactionMetadata[t.id]?.source ?? '') == 'recurring' ||
            t.id.startsWith('recurring:'))
          t.id
    };
    return [
      for (final t in transactions)
        if (t.type == r.paymentType &&
            t.accountId == r.accountId &&
            !taken.contains(t.id) &&
            !FinanceRules.isNeutral(t, transactionMetadata[t.id]) &&
            transactionMetadata[t.id]?.isPending != true &&
            recurringFits(due, (t.amount * 100).round(),
                entryDay(t.date) - entryDay(r.nextActionDate)) &&
            textSimilarity(t.description, r.name) >= .6)
          t
    ]..sort((a, b) => (entryDay(a.date) - entryDay(r.nextActionDate))
        .abs()
        .compareTo((entryDay(b.date) - entryDay(r.nextActionDate)).abs()));
  }

  /// Completes the next occurrence. Returns the entry that stands for it
  /// (null when the occurrence was no longer the expected one, or skipped).
  /// [amount]/[paidOn]: what the bank showed. [linkTo]: an entry already in
  /// the Nexo that is this occurrence (nothing new is entered).
  Future<String?> _completeRecurring(RecurringPayment expected, bool skip,
      {double? amount,
      DateTime? paidOn,
      String? suggestionId,
      AppTransaction? linkTo}) async {
    final db = await DBHelper.database;
    String? done;
    await ledgerTransaction(
        db,
        skip
            ? 'recurring.skip'
            : linkTo != null
                ? 'recurring.link'
                : 'recurring.pay', (txn) async {
      final rows = await txn.query('recurring_payments',
          where: 'id = ?', whereArgs: [expected.id]);
      if (rows.isEmpty) return;
      final skipped = await txn.query('recurring_history',
          where: 'recurring_id = ? AND action = ?',
          whereArgs: [expected.id, 'skipped'],
          orderBy: 'date ASC');
      final r = RecurringPayment.fromMap(rows.first,
          skippedOccurrences:
              skipped.map(RecurringHistoryEntry.fromMap).toList());
      if (skip && !r.canSkip) {
        throw StateError('Uma parcela continua devida e não pode ser pulada.');
      }
      // A stale screen or double tap must never complete another occurrence.
      if (r.nextDate != expected.nextDate ||
          r.nextActionDate != expected.nextActionDate ||
          !r.canComplete) return;
      // Old skipped installments remain debts. Explicit payment repairs only
      // that occurrence, without advancing or consuming the schedule twice.
      final recovery =
          r.hasSkippedInstallments ? r.skippedOccurrences.first : null;
      // The bank pays the next occurrence; a skipped installment being
      // repaid is chosen on the Recorrentes screen.
      if ((suggestionId != null || linkTo != null) && recovery != null) {
        return;
      }
      final date = recovery?.date ?? r.nextDate;
      final value = amount ?? recovery?.amount ?? r.nextActionAmount;
      // The day the money is expected; [date] names the occurrence.
      final expectedOn = recovery?.date ?? r.nextActionDate;
      final occurrenceId =
          recovery?.id ?? 'recurring:${r.id}:${date.toIso8601String()}';
      if (linkTo != null) {
        final rows = await txn.query('transactions',
            columns: ['id'], where: 'id = ?', whereArgs: [linkTo.id]);
        if (rows.isEmpty) return;
        done = linkTo.id;
      } else if (!skip) {
        // Paid before its date: the money moved today, so the entry says
        // today. The schedule and the occurrence keep the original date.
        // From the bank: the day the bank shows.
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        final tx = AppTransaction(
            id: occurrenceId,
            type: r.paymentType,
            amount: value,
            description: r.name,
            accountId: r.accountId,
            categoryId: r.categoryId,
            date: paidOn ?? (expectedOn.isAfter(today) ? today : expectedOn),
            note: r.notes);
        await txn.insert('transactions', tx.toMap());
        await txn.insert(
            'transaction_metadata',
            TransactionMetadata(
              transactionId: tx.id,
              source: 'recurring',
              installmentCurrent: r.recurringType == 'installment'
                  ? r.installmentNumberAt(date)
                  : null,
              installmentTotal:
                  r.recurringType == 'installment' ? r.totalPayments : null,
            ).toMap());
        await txn.rawUpdate(
            'UPDATE accounts SET balance = balance + ? WHERE id = ?',
            [_txDelta(tx), tx.accountId]);
        // A subscription split with people: their parts become "a receber"
        // in the same write, with ids from this occurrence (never twice).
        if (r.splitWith.isNotEmpty &&
            r.paymentType == 'expense' &&
            r.recurringType != 'installment') {
          await _splitIn(txn, tx.id, r.splitWith);
        }
        if (suggestionId != null) {
          await DBHelper.confirmSuggestion(txn, suggestionId, tx.id);
        }
        done = tx.id;
      }
      if (recovery != null) {
        await txn.update('recurring_history', {'action': 'paid'},
            where: 'id = ?', whereArgs: [recovery.id]);
      } else {
        await txn.insert(
            'recurring_history',
            RecurringHistoryEntry(
              id: occurrenceId,
              recurringId: r.id,
              action: skip ? 'skipped' : 'paid',
              date: r.nextDate,
              amount: linkTo?.amount ?? value,
              currency: accountById(r.accountId)?.currency ?? settings.currency,
            ).toMap());
        final next = r.calcNextDate();
        await txn.update(
            'recurring_payments',
            {
              'next_date': next.toIso8601String(),
              'paid_payments': r.completedOccurrences + 1,
              // Only the one that just passed was different.
              'override_json': null,
              if (r.foreign != null)
                'amount': r.foreign!.netAt(r.completedOccurrences + 1),
            },
            where: 'id = ?',
            whereArgs: [r.id]);
      }
    });
    _historyCache.remove(expected.id);
    recurring = await DBHelper.getRecurring();
    recurringHistoryCount = await DBHelper.getRecurringHistoryCount();
    await _reloadLedger();
    if (expected.splitWith.isNotEmpty) await _reloadLended();
    if (expected.reminderEnabled) await _notif.cancelReminder(expected.id);
    final updated = recurring.where((r) => r.id == expected.id).firstOrNull;
    if (updated != null &&
        updated.reminderEnabled &&
        (updated.endDate == null ||
            !updated.nextDate.isAfter(updated.endDate!))) {
      await _notif.scheduleReminder(updated, settings.currency);
    }
    return done;
  }

  /// Loads history for [recurringId] from DB, caching in memory.
  /// Returns immediately if already cached.
  Future<List<RecurringHistoryEntry>> getHistoryFor(String recurringId) async {
    if (_historyCache.containsKey(recurringId)) {
      return _historyCache[recurringId]!;
    }
    final entries = await DBHelper.getRecurringHistory(recurringId);
    _historyCache[recurringId] = entries;
    return entries;
  }

  // ── Wishlist ──────────────────────────────────────────────────────────
  Future<void> addWishlist(WishlistItem w) async {
    await DBHelper.insertWishlist(w);
    wishlist = await DBHelper.getWishlist();
    notifyListeners();
  }

  Future<void> updateWishlist(WishlistItem w) async {
    await DBHelper.updateWishlist(w);
    wishlist = await DBHelper.getWishlist();
    notifyListeners();
  }

  Future<void> deleteWishlist(String id) async {
    await DBHelper.deleteWishlist(id);
    wishlist = await DBHelper.getWishlist();
    notifyListeners();
  }

  // ── Lended People (per-person ledger "accounts") ────────────────────────
  Future<void> addLendedPerson(LendedPerson p) async {
    await DBHelper.insertLendedPerson(p);
    lendedPeople = await DBHelper.getLendedPeople();
    notifyListeners();
  }

  Future<void> updateLendedPerson(LendedPerson p) async {
    await DBHelper.updateLendedPerson(p);
    lendedPeople = await DBHelper.getLendedPeople();
    notifyListeners();
  }

  /// Deletes a person along with every lended-money entry that belongs to
  /// them, cancelling any pending reminders first.
  Future<void> deleteLendedPerson(String id) async {
    for (final l in lended.where((l) => l.personId == id)) {
      await _lendedNotif.cancelLendedReminder(l.id);
    }
    await LendedLedger(await DBHelper.database).removePerson(id);
    await _reloadLended();
  }

  Future<void> _reloadLended() async {
    lended = await DBHelper.getLended();
    lendedPeople = await DBHelper.getLendedPeople();
    accounts = await DBHelper.getAccounts();
    notifyListeners();
  }

  /// All ledger entries belonging to [personId], most recent first.
  List<LendedMoney> lendedFor(String personId) =>
      lended.where((l) => l.personId == personId).toList()
        ..sort((a, b) => b.date.compareTo(a.date));

  /// Net balance for a person: positive = they owe the user money,
  /// negative = the user owes them. Only unsettled entries count, mirroring
  /// how an [Account.balance] only reflects committed state.
  double personBalance(String personId) => lended
      .where((l) => l.personId == personId && !l.isSettled)
      .fold(0.0, (sum, l) => sum + (l.type == 'lent' ? l.amount : -l.amount));

  bool personHasOverdue(String personId) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return lended.any((l) =>
        l.personId == personId &&
        !l.isSettled &&
        l.dueDate != null &&
        l.dueDate!.isBefore(today));
  }

  // ── Lended Money (ledger entries) ───────────────────────────────────────
  Future<void> addLended(LendedMoney l) async {
    await LendedLedger(await DBHelper.database).add(l);
    await _reloadLended();
    if (l.reminderEnabled && l.dueDate != null) {
      await _lendedNotif.scheduleLendedReminder(l, settings.currency,
          personName: personById(l.personId)?.name ?? '');
    }
  }

  /// The stored entry, not [original] from the screen, defines what is
  /// reversed; [original] only identifies the reminder to cancel.
  Future<void> updateLended(LendedMoney updated, LendedMoney original) async {
    await LendedLedger(await DBHelper.database).update(updated);
    await _reloadLended();
    // Always cancel old reminder, then reschedule if still enabled
    await _lendedNotif.cancelLendedReminder(original.id);
    if (updated.reminderEnabled &&
        updated.dueDate != null &&
        !updated.isSettled) {
      await _lendedNotif.scheduleLendedReminder(updated, settings.currency,
          personName: personById(updated.personId)?.name ?? '');
    }
  }

  /// Divides an expense among [people] and this person, equally. The entry
  /// keeps only this person's part as spending (and the odd cents); the rest
  /// stays on the same account as a neutral entry, so the balance and the
  /// card's invoice do not change, and each person owes their part.
  Future<void> splitBill(String id, List<String> people) async {
    final db = await DBHelper.database;
    await ledgerTransaction(
        db, 'transaction.split_bill', (txn) => _splitIn(txn, id, people));
    await _reloadLedger();
    await _reloadLended();
  }

  /// The people a split names: trimmed, without repeats, 1 to 20.
  static List<String> splitNames(List<String> people) {
    final names = {for (final n in people) n.trim(): true}.keys.toList()
      ..removeWhere((n) => n.isEmpty);
    if (names.isEmpty || names.length > 20) {
      throw ArgumentError('Informe de 1 a 20 pessoas.');
    }
    return names;
  }

  /// [splitBill] inside a write that is already open: a recurring paid with
  /// its split runs it in the same transaction as the payment.
  Future<void> _splitIn(
      DatabaseExecutor txn, String id, List<String> people) async {
    final names = splitNames(people);
    final rest = '$id:shared';
    await _requirePlain(txn, [id]);
    final t = (await _stored(txn, [id])).single;
    final meta = await _metaIn(txn, id);
    if (t.type != 'expense') throw StateError('Só despesa pode ser dividida.');
    if (meta.isPending) throw StateError('Pague a despesa antes de dividir.');
    if (meta.source == 'opening_balance' ||
        meta.excludeFromSpending ||
        meta.installmentTotal != null) {
      throw StateError('Este lançamento não pode ser dividido.');
    }
    if ((await txn.query('transactions', where: 'id = ?', whereArgs: [rest]))
        .isNotEmpty) {
      throw StateError('Esta despesa já foi dividida.');
    }
    final total = (t.amount * 100).round();
    final each = total ~/ (names.length + 1);
    if (each == 0) throw StateError('O valor não dá para tantas pessoas.');
    final others = each * names.length;
    final mine = t.copyWith(amount: (total - others) / 100);
    final shared = AppTransaction(
        id: rest,
        type: 'expense',
        amount: others / 100,
        description: 'Rateio · ${t.description}',
        accountId: t.accountId,
        categoryId: t.categoryId,
        date: t.date,
        note: 'A receber de ${names.join(', ')}.',
        currency: t.currency);
    await txn
        .update('transactions', mine.toMap(), where: 'id = ?', whereArgs: [id]);
    await txn.insert('transactions', shared.toMap());
    await txn.insert(
        'transaction_metadata',
        TransactionMetadata(
                transactionId: rest,
                excludeFromSpending: true,
                source: 'shared_bill:$id')
            .toMap());
    for (var i = 0; i < names.length; i++) {
      final found = await txn.query('lended_people',
          where: 'LOWER(name) = ?', whereArgs: [names[i].toLowerCase()]);
      var personId = found.isEmpty ? null : found.first['id'] as String;
      if (personId == null) {
        personId = 'shared-person:$id:$i';
        await txn.insert(
            'lended_people',
            LendedPerson(id: personId, name: names[i], colorValue: 0xFF6366F1)
                .toMap());
      }
      // No account: the money left with the bill, not with this entry.
      await txn.insert(
          'lended_money',
          LendedMoney(
                  id: 'shared:$id:$i',
                  personId: personId,
                  amount: each / 100,
                  type: 'lent',
                  date: t.date,
                  notes: 'Rateio · ${t.description}')
              .toMap());
    }
  }

  /// [l] was repaid into [accountId]: the money comes in as neutral, since
  /// what it pays back never counted as this person's spending. From the
  /// bank ([suggestionId]): on the bank's day, tied to that movement in the
  /// same write, and only for the exact amount still owed ([cents]).
  Future<String> receiveLended(LendedMoney l, String accountId,
      {DateTime? on, String? suggestionId, int? cents}) async {
    final account = accountById(accountId);
    if (account == null || account.type == 'credit' || account.isGold) {
      throw StateError('Selecione uma conta válida.');
    }
    final db = await DBHelper.database;
    final id = 'lended-received:${l.id}';
    await ledgerTransaction(db, 'lended.receive', (txn) async {
      final rows =
          await txn.query('lended_money', where: 'id = ?', whereArgs: [l.id]);
      if (rows.isEmpty) throw StateError('O registro não existe mais.');
      final entry = LendedMoney.fromMap(rows.single);
      // From the bank, a part already received is not received twice.
      if (entry.isSettled) {
        if (suggestionId != null) throw StateError('Já foi recebido.');
        return;
      }
      if (entry.type != 'lent' || entry.accountId != null) {
        throw StateError('Este registro volta para a própria conta: quite-o.');
      }
      if (cents != null && cents != (entry.amount * 100).round()) {
        throw StateError('O valor do banco não é o que falta receber.');
      }
      final people = await txn
          .query('lended_people', where: 'id = ?', whereArgs: [entry.personId]);
      final name = people.isEmpty ? '' : ' de ${people.first['name']}';
      await txn.insert(
          'transactions',
          AppTransaction(
                  id: id,
                  type: 'income',
                  amount: entry.amount,
                  description: 'Recebido$name',
                  accountId: accountId,
                  categoryId: '',
                  date: on?.toLocal() ?? DateTime.now(),
                  note: entry.notes,
                  currency: account.currency)
              .toMap());
      await txn.insert(
          'transaction_metadata',
          TransactionMetadata(
                  transactionId: id,
                  excludeFromSpending: true,
                  source: 'lended_received:${entry.id}')
              .toMap());
      await txn.rawUpdate(
          'UPDATE accounts SET balance = balance + ? WHERE id = ?',
          [entry.amount, accountId]);
      await txn.update('lended_money', {'is_settled': 1},
          where: 'id = ?', whereArgs: [entry.id]);
      if (suggestionId != null) {
        await DBHelper.confirmSuggestion(txn, suggestionId, id);
      }
    });
    await _reloadLedger();
    await _reloadLended();
    await _lendedNotif.cancelLendedReminder(l.id);
    return id;
  }

  Future<void> settleLended(LendedMoney l) async {
    // A second tap finds the stored entry settled and moves nothing.
    await LendedLedger(await DBHelper.database).settle(l.id);
    await _reloadLended();
    await _lendedNotif
        .cancelLendedReminder(l.id); // no reminder needed after settlement
  }

  Future<void> deleteLended(String id) async {
    await _lendedNotif.cancelLendedReminder(id);
    await LendedLedger(await DBHelper.database).remove(id);
    await _reloadLended();
  }

  Future<VoidCallback> deleteLendedWithUndo(String id) async {
    await _lendedNotif.cancelLendedReminder(id);
    final record = await LendedLedger(await DBHelper.database).remove(id);
    await _reloadLended();
    return () async {
      if (record == null) return;
      await LendedLedger(await DBHelper.database).restore(record);
      await _reloadLended();
      if (!record.isSettled) {
        final p = lendedPeople.firstWhere((p) => p.id == record.personId);
        _lendedNotif.scheduleLendedReminder(record, settings.currency,
            personName: p.name);
      }
      notifyListeners();
    };
  }

  // ── Assets ────────────────────────────────────────────────────────────
  Future<void> addAsset(AssetItem a) async {
    await DBHelper.insertAsset(a);
    assets = await DBHelper.getAssets();
    notifyListeners();
  }

  Future<void> updateAsset(AssetItem a) async {
    await DBHelper.updateAsset(a);
    assets = await DBHelper.getAssets();
    notifyListeners();
  }

  Future<void> deleteAsset(String id) async {
    await DBHelper.deleteAsset(id);
    assets = await DBHelper.getAssets();
    notifyListeners();
  }

  Future<VoidCallback> deleteAssetWithUndo(String id) async {
    final asset = assets.firstWhere((a) => a.id == id);
    await deleteAsset(id);
    return () async {
      await DBHelper.insertAsset(asset);
      assets = await DBHelper.getAssets();
      notifyListeners();
    };
  }

  double get totalAssetsValue => assets.fold(0.0, (sum, a) {
        if (exchangeRates.isEmpty || a.currency == settings.currency) {
          return sum + a.value;
        }
        return sum +
            (_erService.convert(
                    a.value, a.currency, settings.currency, exchangeRates) ??
                a.value);
      });

  // ── Budgets ───────────────────────────────────────────────────────────
  Future<void> addBudget(Budget b) async {
    await DBHelper.insertBudget(b);
    budgets = await DBHelper.getBudgets();
    notifyListeners();
  }

  Future<void> updateBudget(Budget b) async {
    await DBHelper.updateBudget(b);
    budgets = await DBHelper.getBudgets();
    notifyListeners();
  }

  Future<void> deleteBudget(String id) async {
    await DBHelper.deleteBudget(id);
    budgets = await DBHelper.getBudgets();
    notifyListeners();
  }

  Future<VoidCallback> deleteBudgetWithUndo(String id) async {
    final b = budgets.firstWhere((b) => b.id == id);
    await deleteBudget(id);
    return () async {
      await addBudget(b);
    };
  }

  /// "Alimentação" or "Alimentação › Delivery".
  String budgetName(Budget b) =>
      '${categoryById(b.categoryId)?.name ?? 'Categoria'}${b.isSubcategory ? ' › ${b.subcategory}' : ''}';

  /// The budget of the whole category (not one of its subcategories).
  Budget? budgetForCategory(String categoryId) => budgets
      .where((b) => b.categoryId == categoryId && !b.isSubcategory)
      .firstOrNull;

  /// Sum of all expenses for [budget]'s category in the current period,
  /// converted to the main currency.
  double budgetSpent(Budget budget) {
    // From the creation day in the period the budget was created.
    final window =
        budgetWindow(budget, DateTime.now(), weekStart: settings.weekStart);
    return transactions
        .where((t) =>
            t.type == 'expense' &&
            t.categoryId == budget.categoryId &&
            (!budget.isSubcategory ||
                transactionMetadata[t.id]?.subcategory == budget.subcategory) &&
            !FinanceRules.isNeutral(t, transactionMetadata[t.id]) &&
            t.date.isBefore(window.end) &&
            !t.date.isBefore(window.countsFrom))
        .fold(0.0, (sum, t) {
      final acct = accountById(t.accountId);
      final txCur = t.currency.isNotEmpty
          ? t.currency
          : (acct?.currency ?? settings.currency);
      return sum + convertToMain(t.amount, txCur);
    });
  }

  /// Limit of the current period (proportional when created mid-period, or
  /// what the budget's rule gives, when it has one).
  double budgetLimit(Budget b) =>
      budgetRuleOf(b)?.limit ??
      budgetWindow(b, DateTime.now(), weekStart: settings.weekStart).limit;

  /// Base, profit and resulting limit of a budget with a variable limit.
  BudgetRuleResult? budgetRuleOf(Budget b) {
    // A variable limit belongs to the category's own budget.
    if (b.isSubcategory) return null;
    final rule = BudgetRule.fromJson(settings.budgetRules[b.categoryId]);
    if (rule == null) return null;
    final window =
        budgetWindow(b, DateTime.now(), weekStart: settings.weekStart);
    final earned = transactions
        .where((t) =>
            t.type == 'income' &&
            t.categoryId == rule.incomeCategoryId &&
            !FinanceRules.isNeutral(t, transactionMetadata[t.id]) &&
            t.date.isBefore(window.end) &&
            !t.date.isBefore(window.countsFrom))
        .fold(
            0.0,
            (sum, t) =>
                sum +
                convertToMain(
                    t.amount,
                    t.currency.isNotEmpty
                        ? t.currency
                        : accountById(t.accountId)?.currency ??
                            settings.currency));
    return rule.apply(earned: earned, spent: budgetSpent(b));
  }

  bool _applyingPlan = false;

  /// Keeps the planned goal's target on what the fixed costs say. Only the
  /// target moves: what the goal holds and the accounts stay as they are.
  Future<void> applyEmergencyPlan() async {
    final plan = EmergencyPlan.fromJson(settings.emergencyPlan);
    if (plan == null || _applyingPlan) return;
    final goal = savingsGoals.where((g) => g.id == plan.goalId).firstOrNull;
    if (goal == null) return;
    final target = (plan.target(recurring, DateTime.now()) * 100).round() / 100;
    if (target <= 0 || (target - goal.targetAmount).abs() < 1) return;
    _applyingPlan = true;
    try {
      final db = await DBHelper.database;
      await ledgerTransaction(db, 'goal.emergency_target', (txn) async {
        final completed = goal.currentAmount >= target;
        await txn.update(
            'savings_goals',
            goal
                .copyWith(
                    targetAmount: target,
                    isCompleted: completed,
                    completedAt: completed ? DateTime.now() : null,
                    clearCompletedAt: !completed)
                .toMap(),
            where: 'id = ?',
            whereArgs: [goal.id]);
      });
      savingsGoals = await DBHelper.getSavingsGoals();
      notifyListeners();
    } finally {
      _applyingPlan = false;
    }
  }

  /// Spent / limit, not clamped (1.5 = 50% over).
  double budgetProgressRaw(Budget b) {
    final limit = budgetLimit(b);
    return limit <= 0 ? 0 : budgetSpent(b) / limit;
  }

  double budgetProgress(Budget b) => budgetLimit(b) <= 0
      ? 0
      : (budgetSpent(b) / budgetLimit(b)).clamp(0.0, 1.0);

  double budgetRemaining(Budget b) {
    final rem = budgetLimit(b) - budgetSpent(b);
    return rem < 0 ? 0 : rem;
  }

  bool budgetExceeded(Budget b) => budgetSpent(b) > budgetLimit(b);

  // ── Savings Goals ──────────────────────────────────────────────────────────

  double get totalSaved {
    double sum = 0.0;
    for (final g in savingsGoals) {
      sum += convertToMain(g.currentAmount, g.currency);
    }
    return sum;
  }

  /// The last day this account matched the bank; null when it never did.
  DateTime? accountCheckedUntil(String id) =>
      DateTime.tryParse('${settings.accountChecks[id] ?? ''}');

  /// Why to check the account again: [t] changed a day that already matched
  /// the bank. Null when it did not.
  String? checkedAgain(AppTransaction t) {
    final until = accountCheckedUntil(t.accountId);
    if (until == null || t.date.isAfter(until.add(const Duration(days: 1)))) {
      return null;
    }
    final name = accountById(t.accountId)?.name;
    return name == null
        ? null
        : '$name já batia com o banco até ${until.day.toString().padLeft(2, '0')}/${until.month.toString().padLeft(2, '0')}: confira de novo.';
  }

  /// Keeps the day an account matched the bank, never an older one.
  Future<void> markAccountsChecked(Map<String, DateTime> days) async {
    final next = {...settings.accountChecks};
    for (final e in days.entries) {
      final day = e.value.toIso8601String().substring(0, 10);
      final old = '${next[e.key] ?? ''}';
      if (day.compareTo(old) > 0) next[e.key] = day;
    }
    if (!mapEquals(next, settings.accountChecks)) {
      await updateSetting('accountChecks', next);
    }
  }

  /// What the investments tied to this goal are worth, in its currency. Only
  /// for the goal: net worth already counts them as investments.
  double goalInvested(SavingsGoal g) {
    final links = settings.goalInvestments;
    var reais = 0.0;
    for (final p in investmentPositions) {
      if (!p.investment.archived && links[p.investment.id] == g.id) {
        reais += p.value / 100;
      }
    }
    return reais == 0 ? 0 : convertBetween(reais, 'BRL', g.currency) ?? reais;
  }

  double goalMissing(SavingsGoal g) {
    final v = g.targetAmount - g.currentAmount - goalInvested(g);
    return v > 0 ? v : 0;
  }

  double goalProgress(SavingsGoal g) {
    if (g.targetAmount <= 0) return 0.0;
    return ((g.currentAmount + goalInvested(g)) / g.targetAmount)
        .clamp(0.0, 1.0);
  }

  /// What a full month leaves, from the recurring entries and the spending
  /// of the last four weeks.
  MonthlyRoom monthlyRoom(DateTime now) => MonthlyRoom.of(
      now: now,
      recurring: recurring,
      accountById: accountById,
      daily: DailySpending.average(
          now: now,
          accounts: accounts,
          transactions: transactions,
          metadata: transactionMetadata,
          currency: settings.currency,
          convert: convertToMain),
      convert: convertToMain,
      currency: settings.currency);

  Future<void> addSavingsGoal(SavingsGoal g) async {
    await DBHelper.insertSavingsGoal(g);
    savingsGoals = await DBHelper.getSavingsGoals();
    notifyListeners();
  }

  Future<void> updateSavingsGoal(SavingsGoal g) async {
    await DBHelper.updateSavingsGoal(g);
    savingsGoals = await DBHelper.getSavingsGoals();
    notifyListeners();
  }

  Future<void> deleteSavingsGoal(String id) async {
    await DBHelper.deleteSavingsGoal(id);
    savingsGoals = await DBHelper.getSavingsGoals();
    savingsContributions = await DBHelper.getAllSavingsContributions();
    notifyListeners();
  }

  Future<VoidCallback> deleteSavingsGoalWithUndo(String id) async {
    final s = savingsGoals.firstWhere((s) => s.id == id);
    final contributions = await DBHelper.deleteSavingsGoal(id);
    savingsGoals = await DBHelper.getSavingsGoals();
    savingsContributions = await DBHelper.getAllSavingsContributions();
    notifyListeners();
    return () async {
      await DBHelper.restoreSavingsGoal(s, contributions);
      savingsGoals = await DBHelper.getSavingsGoals();
      savingsContributions = await DBHelper.getAllSavingsContributions();
      notifyListeners();
    };
  }

  List<SavingsContribution> contributionsFor(String goalId) {
    return savingsContributions.where((c) => c.goalId == goalId).toList();
  }

  /// [id]: a fixed id for the movement, so the same request applied twice
  /// (by two devices) is one movement.
  Future<void> contributeToGoal(
          {required String goalId,
          required String fromAccountId,
          required double amount,
          String note = '',
          String? id}) =>
      _moveGoal(goalId, fromAccountId, amount, note, true, id);

  Future<void> withdrawFromGoal(
          {required String goalId,
          required String toAccountId,
          required double amount,
          String note = '',
          String? id}) =>
      _moveGoal(goalId, toAccountId, amount, note, false, id);

  /// Whether a goal movement with this id was already registered.
  Future<bool> goalMovementExists(String id) async =>
      (await (await DBHelper.database).query('savings_contributions',
              columns: ['id'], where: 'id = ?', whereArgs: [id], limit: 1))
          .isNotEmpty;

  /// Changes what a goal holds without moving any account: for a reserve
  /// that is only bookkeeping (the money never left the account), so taking
  /// from it must not add money to an account either.
  Future<void> adjustGoal(
      {required String goalId,
      required double amount,
      required bool deposit,
      String note = '',
      String? id}) async {
    if (!amount.isFinite || amount <= 0) {
      throw ArgumentError('Informe um valor positivo.');
    }
    final db = await DBHelper.database;
    await ledgerTransaction(db, 'goal.adjust', (txn) async {
      final rows = await txn
          .query('savings_goals', where: 'id = ?', whereArgs: [goalId]);
      if (rows.isEmpty) throw StateError('Objetivo não encontrado.');
      final goal = SavingsGoal.fromMap(rows.first);
      if (!deposit && amount > goal.currentAmount + .005) {
        throw StateError('O valor supera o saldo guardado.');
      }
      final newAmount = deposit
          ? goal.currentAmount + amount
          : (goal.currentAmount - amount).clamp(0.0, double.infinity);
      final completed = newAmount >= goal.targetAmount;
      await txn.insert(
          'savings_contributions',
          SavingsContribution(
                  id: id ?? newId(),
                  goalId: goalId,
                  accountId: '',
                  amount: amount,
                  type: deposit ? 'contribution' : 'withdrawal',
                  date: DateTime.now(),
                  note: note)
              .toMap());
      await txn.update(
          'savings_goals',
          goal
              .copyWith(
                  currentAmount: newAmount,
                  isCompleted: completed,
                  completedAt: completed ? DateTime.now() : null,
                  clearCompletedAt: !completed)
              .toMap(),
          where: 'id = ?',
          whereArgs: [goalId]);
    });
    savingsGoals = await DBHelper.getSavingsGoals();
    savingsContributions = await DBHelper.getAllSavingsContributions();
    notifyListeners();
  }

  Future<void> _moveGoal(
      String goalId, String accountId, double amount, String note, bool deposit,
      [String? id]) async {
    if (!amount.isFinite || amount <= 0)
      throw ArgumentError('Informe um valor positivo.');
    final account = accountById(accountId);
    if (account == null || account.type == 'credit' || account.isGold)
      throw StateError('Selecione uma conta válida.');
    final db = await DBHelper.database;
    await ledgerTransaction(db, deposit ? 'goal.contribute' : 'goal.withdraw',
        (txn) async {
      final rows = await txn
          .query('savings_goals', where: 'id = ?', whereArgs: [goalId]);
      if (rows.isEmpty) throw StateError('Objetivo não encontrado.');
      final goal = SavingsGoal.fromMap(rows.first);
      final goalAmount = deposit
          ? _converted(amount, account.currency, goal.currency)
          : amount;
      final accountAmount = deposit
          ? amount
          : _converted(amount, goal.currency, account.currency);
      // To the cent: what was saved in several deposits is a sum of
      // doubles, and taking all of it out must not be refused.
      if (!deposit && goalAmount > goal.currentAmount + .005)
        throw StateError('O valor supera o saldo guardado.');
      final moved = goal.currentAmount + (deposit ? goalAmount : -goalAmount);
      final newAmount = moved.abs() < .005 ? 0.0 : moved;
      final completed = newAmount >= goal.targetAmount;
      await txn.insert(
          'savings_contributions',
          SavingsContribution(
                  id: id ?? newId(),
                  goalId: goalId,
                  accountId: accountId,
                  amount: goalAmount,
                  type: deposit ? 'contribution' : 'withdrawal',
                  date: DateTime.now(),
                  note: note)
              .toMap());
      await txn.rawUpdate(
          'UPDATE accounts SET balance = balance + ? WHERE id = ?',
          [deposit ? -accountAmount : accountAmount, accountId]);
      await txn.update(
          'savings_goals',
          goal
              .copyWith(
                  currentAmount: newAmount,
                  isCompleted: completed,
                  completedAt: completed ? DateTime.now() : null,
                  clearCompletedAt: !completed)
              .toMap(),
          where: 'id = ?',
          whereArgs: [goalId]);
    });
    savingsGoals = await DBHelper.getSavingsGoals();
    savingsContributions = await DBHelper.getAllSavingsContributions();
    accounts = await DBHelper.getAccounts();
    notifyListeners();
  }

  // ── Loans ────────────────────────────────────────────────────────────
  Future<void> addLoan(Loan l) async {
    await LoanLedger(await DBHelper.database).create(l);
    loans = await DBHelper.getLoans();
    accounts = await DBHelper.getAccounts();
    notifyListeners();
    if (l.reminderEnabled) await _loanNotif.scheduleReminder(l);
  }

  Future<void> updateLoan(Loan l) async {
    await LoanLedger(await DBHelper.database).update(l);
    await _loanNotif.cancelReminder(l.id);
    loans = await DBHelper.getLoans();
    accounts = await DBHelper.getAccounts();
    notifyListeners();
    if (l.reminderEnabled) await _loanNotif.scheduleReminder(l);
  }

  Future<void> deleteLoan(String id) async {
    await LoanLedger(await DBHelper.database).remove(id);
    await _loanNotif.cancelReminder(id);
    loans = await DBHelper.getLoans();
    loanPayments = await DBHelper.getAllLoanPayments();
    accounts = await DBHelper.getAccounts();
    notifyListeners();
  }

  Future<VoidCallback> deleteLoanWithUndo(String id) async {
    final removed = await LoanLedger(await DBHelper.database).remove(id);
    final l = removed.loan;
    await _loanNotif.cancelReminder(id);
    loans = await DBHelper.getLoans();
    loanPayments = await DBHelper.getAllLoanPayments();
    accounts = await DBHelper.getAccounts();
    notifyListeners();
    return () async {
      await LoanLedger(await DBHelper.database)
          .create(l, payments: removed.payments);
      loans = await DBHelper.getLoans();
      loanPayments = await DBHelper.getAllLoanPayments();
      accounts = await DBHelper.getAccounts();
      notifyListeners();
      if (l.reminderEnabled) await _loanNotif.scheduleReminder(l);
    };
  }

  Future<void> payLoanInstallment(Loan l,
      {double? amount, String? accountId, String notes = ''}) async {
    final payAmount = amount ?? l.monthlyPayment;
    final useAccount = accountId ?? l.accountId;

    final payment = LoanPayment(
      id: newId(),
      loanId: l.id,
      date: DateTime.now(),
      amount: payAmount,
      currency: l.currency,
      accountId: useAccount,
      notes: notes,
    );
    if (!payAmount.isFinite || payAmount <= 0) {
      throw const FormatException('Informe um valor de pagamento positivo.');
    }
    await LoanLedger(await DBHelper.database).pay(payment);
    loanPayments = await DBHelper.getAllLoanPayments();
    accounts = await DBHelper.getAccounts();
    loans = await DBHelper.getLoans();
    if (loans.firstWhere((item) => item.id == l.id).isSettled) {
      await _loanNotif.cancelReminder(l.id);
    }
    notifyListeners();
  }

  Future<void> skipLoanInstallment(Loan l, {String notes = 'Skipped'}) async {
    final payment = LoanPayment(
      id: newId(),
      loanId: l.id,
      date: DateTime.now(),
      amount: 0.0,
      currency: l.currency,
      accountId: null,
      notes: notes,
    );
    await LoanLedger(await DBHelper.database).pay(payment);
    loanPayments = await DBHelper.getAllLoanPayments();
    notifyListeners();
  }

  Future<void> deleteLoanPayment(String id) async {
    await LoanLedger(await DBHelper.database).removePayment(id);
    loans = await DBHelper.getLoans();
    loanPayments = await DBHelper.getAllLoanPayments();
    accounts = await DBHelper.getAccounts();
    notifyListeners();
  }

  Future<VoidCallback> deleteLoanPaymentWithUndo(String id) async {
    final p = loanPayments.firstWhere((x) => x.id == id);
    await deleteLoanPayment(id);
    return () async {
      await LoanLedger(await DBHelper.database).pay(p);
      loans = await DBHelper.getLoans();
      loanPayments = await DBHelper.getAllLoanPayments();
      accounts = await DBHelper.getAccounts();
      notifyListeners();
    };
  }

  List<LoanPayment> loanPaymentsFor(String loanId) =>
      loanPayments.where((p) => p.loanId == loanId).toList()
        ..sort((a, b) => b.date.compareTo(a.date));

  double loanTotalPaid(Loan l) =>
      loanPaymentsFor(l.id).fold(0.0, (s, p) => s + p.amount);

  double loanRemaining(Loan l) =>
      (l.totalPayable - loanTotalPaid(l)).clamp(0.0, double.infinity);

  double loanProgress(Loan l) => l.totalPayable <= 0
      ? 0.0
      : (loanTotalPaid(l) / l.totalPayable).clamp(0.0, 1.0);

  double get totalMonthlyLoanObligation => loans
      .where((l) => !l.isSettled)
      .fold(0.0, (s, l) => s + convertToMain(l.monthlyPayment, l.currency));

  double get totalOutstandingLoanDebt => loans
      .where((l) => !l.isSettled)
      .fold(0.0, (s, l) => s + convertToMain(loanRemaining(l), l.currency));

  // ── Export ────────────────────────────────────────────────────────────
  /// The backup file content, validated as restorable before anyone relies
  /// on it.
  Future<Uint8List> backupBytes() async {
    final data = await DBHelper.exportAll();
    data['settings'] = settings.toJson();
    final json = const JsonEncoder.withIndent('  ').convert(data);
    DBHelper.validateBackup(jsonDecode(json) as Map<String, dynamic>);
    return Uint8List.fromList(utf8.encode(json));
  }

  Future<String?> createBackup() async {
    final uint8 = await backupBytes();
    final ts = DateTime.now().millisecondsSinceEpoch;

    final savePath = await FileOutput.save(
      title: 'Salvar backup do Nexo',
      name: 'nexo_backup_$ts.json',
      extension: 'json',
      bytes: uint8,
    );
    return savePath;
  }

  /// Picks a backup file and reads it, without changing anything. Null when
  /// nothing was picked.
  Future<Map<String, dynamic>?> _pickBackup() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.any,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return null;
    final ext = result.files.first.extension?.toLowerCase();
    if (ext != 'json') {
      throw const FormatException('Escolha um arquivo .json do Nexo.');
    }

    final bytes = result.files.first.bytes;
    String jsonStr;
    if (bytes != null) {
      jsonStr = utf8.decode(bytes);
    } else {
      final path = result.files.first.path;
      if (path == null) return null;
      jsonStr = await File(path).readAsString();
    }

    final dynamic decoded = jsonDecode(jsonStr);
    if (decoded is! Map) {
      throw const FormatException('Este arquivo não é um backup do Nexo.');
    }
    final data = Map<String, dynamic>.from(decoded);

    const knownKeys = {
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
      'version',
      'settings',
    };
    if (!data.keys.any(knownKeys.contains)) {
      throw const FormatException(
          'Invalid backup file: no recognisable Nexo data found.');
    }
    return data;
  }

  /// "Testar um backup": the file is restored into a temporary database
  /// (DBHelper.rehearseImport); the data here is never touched. Returns the
  /// rows per table, or null when nothing was picked.
  Future<Map<String, int>?> rehearseBackup() async {
    final data = await _pickBackup();
    if (data == null) return null;
    if (data.containsKey('settings')) {
      try {
        AppSettings.fromJson(
            Map<String, dynamic>.from(data['settings'] as Map));
      } catch (_) {
        throw const FormatException(
            'As configurações do backup são inválidas.');
      }
    }
    return DBHelper.rehearseImport(data);
  }

  Future<int> restoreBackup() async {
    final data = await _pickBackup();
    if (data == null) return 0;

    // Parse preferences before replacing SQLite: malformed settings must not
    // leave a replaced ledger behind when parsing fails afterwards.
    AppSettings? restoredSettings;
    if (data.containsKey('settings')) {
      try {
        restoredSettings = AppSettings.fromJson(
            Map<String, dynamic>.from(data['settings'] as Map));
      } catch (_) {
        throw const FormatException(
            'Configurações inválidas no backup. Nenhum dado foi alterado.');
      }
    }
    await DBHelper.importAll(data);
    await LedgerAudit.forget();

    if (restoredSettings != null) {
      settings = restoredSettings;
      await _saveSettings();
    }

    _historyCache.clear();
    await load();
    // Re-register every recurring and lent/borrowed reminder from the
    // restored data — same call the original (pre-account-based-lending)
    // codebase made here.
    await _notif.rescheduleAll(recurring, settings.currency);
    await _lendedNotif.rescheduleAllLended(lended, settings.currency,
        personNameOf: (id) => personById(id)?.name ?? '');
    await _loanNotif.rescheduleAllLoans(loans, settings.currency);
    await CreditReminderService().rescheduleAll(accounts);

    return (data['_originalVersion'] as int?) ?? (data['version'] as int?) ?? 1;
  }

  // ── External Backups ──────────────────────────────────────────────────
  Future<bool> restoreExternalBackup(String source) async {
    final result = await FilePicker.platform.pickFiles(
      type: source == 'greenstash' ? FileType.custom : FileType.any,
      allowedExtensions: source == 'greenstash' ? ['json'] : null,
    );
    if (result == null || result.files.isEmpty) return false;

    final ext = result.files.first.extension?.toLowerCase();
    if (source == 'greenstash' && ext != 'json') {
      throw const FormatException('Escolha um arquivo .json do Nexo.');
    }

    final bytes = result.files.first.bytes;
    if (bytes == null && result.files.first.path == null) return false;

    String contentStr = bytes != null
        ? utf8.decode(bytes)
        : await File(result.files.first.path!).readAsString();

    if (source == 'greenstash') {
      await _restoreGreenStash(contentStr);
    }
    return true;
  }

  Future<void> _restoreGreenStash(String jsonStr) async {
    final decoded = jsonDecode(jsonStr);
    if (decoded is! Map || decoded['data'] is! List) {
      throw const FormatException('Invalid GreenStash format.');
    }

    await DBHelper.operation('import.greenstash', (txn) async {
      for (var item in decoded['data']) {
        final goal = item['goal'];
        if (goal == null) continue;

        final sg = SavingsGoal(
          id: newId(),
          name: goal['title'] ?? 'GreenStash Goal',
          targetAmount: (goal['targetAmount'] ?? 0).toDouble(),
          currency: settings.currency,
          colorValue: 0xFF386A1F, // Greenish
          targetDate: goal['deadline'] != null && goal['deadline'] > 0
              ? DateTime.fromMillisecondsSinceEpoch(goal['deadline'])
              : null,
        );
        await txn.insert('savings_goals', sg.toMap());

        double currentAmount = 0.0;
        if (item['transactions'] is List) {
          for (var tx in item['transactions']) {
            bool isDeposit = true;
            if (tx['type'] == 1 ||
                tx['type'] == 'withdrawal' ||
                tx['type'] == 'Withdraw' ||
                tx['isDeposit'] == false) {
              isDeposit = false;
            }
            double amt = (tx['amount'] ?? 0).toDouble().abs();

            await txn.insert(
                'savings_contributions',
                SavingsContribution(
                  id: newId(),
                  goalId: sg.id,
                  amount: amt,
                  accountId: '',
                  type: isDeposit ? 'contribution' : 'withdrawal',
                  date: DateTime.fromMillisecondsSinceEpoch(
                      tx['timeStamp'] ?? DateTime.now().millisecondsSinceEpoch),
                  note: tx['notes'] ?? '',
                ).toMap());
            if (isDeposit) {
              currentAmount += amt;
            } else {
              currentAmount -= amt;
            }
          }
        }
        sg.currentAmount = currentAmount;
        await txn.update('savings_goals', sg.toMap(),
            where: 'id = ?', whereArgs: [sg.id]);
      }
    });
    await load();
  }

  bool isTransactionSelectionMode = false;
  void setTransactionSelectionMode(bool value) {
    if (isTransactionSelectionMode != value) {
      isTransactionSelectionMode = value;
      notifyListeners();
    }
  }

  final ValueNotifier<int> tabIndexNotifier = ValueNotifier<int>(0);

  List<Account> get cashAccounts =>
      accounts.where((a) => !a.isGold && a.type != 'credit').toList();

  void reorderCategories(int oldIndex, int newIndex, String type) {
    if (oldIndex < newIndex) newIndex -= 1;

    final typedCats = categories.where((c) => c.type == type).toList();
    if (oldIndex < 0 ||
        oldIndex >= typedCats.length ||
        newIndex < 0 ||
        newIndex >= typedCats.length) return;

    final item = typedCats[oldIndex];

    categories.remove(item);

    int insertionIndex = 0;
    int currentTypedIndex = 0;
    for (int i = 0; i < categories.length; i++) {
      if (categories[i].type == type) {
        if (currentTypedIndex == newIndex) {
          insertionIndex = i;
          break;
        }
        currentTypedIndex++;
      }
      insertionIndex = i + 1;
    }

    categories.insert(insertionIndex, item);
    notifyListeners();
  }

  Future<VoidCallback> deleteCategoryWithUndo(String id) async {
    final cat = categories.firstWhere((c) => c.id == id);
    final idx = categories.indexOf(cat);
    categories.removeAt(idx);
    await DBHelper.deleteCategory(id);
    notifyListeners();
    return () async {
      categories.insert(idx, cat);
      await DBHelper.insertCategory(cat);
      notifyListeners();
    };
  }

  void reorderAccounts(int oldIndex, int newIndex) {
    if (oldIndex < newIndex) newIndex -= 1;
    final item = accounts.removeAt(oldIndex);
    accounts.insert(newIndex, item);
    notifyListeners();
  }

  double getBankTotalBalance(String id) {
    final acc = accountById(id);
    if (acc == null) return 0;
    return acc.balance; // Simplified. You could sum transactions if needed.
  }

  Future<VoidCallback> deleteTransactionWithUndo(String id) async {
    final metadata = await TransactionMetadataService.instance.getFor(id);
    final db = await DBHelper.database;
    final metas = metadata.source.startsWith('transfer:')
        ? (await db.query('transaction_metadata',
                where: 'source = ?', whereArgs: [metadata.source]))
            .map(TransactionMetadata.fromMap)
            .toList()
        : [metadata];
    final txs = transactions
        .where((t) => metas.any((m) => m.transactionId == t.id))
        .toList();
    final payments = await db.query('card_invoice_payments');
    await deleteTransaction(id);
    return () async {
      await ledgerTransaction(db, 'transaction.restore', (txn) async {
        for (final tx in txs) {
          final m = metas.firstWhere((m) => m.transactionId == tx.id);
          await txn.insert('transactions', tx.toMap());
          await txn.insert('transaction_metadata', m.toMap());
          if (!m.isPending && m.affectsBalance)
            await txn.rawUpdate(
                'UPDATE accounts SET balance = balance + ? WHERE id = ?',
                [_txDelta(tx), tx.accountId]);
          for (final payment in payments.where((p) => p['id'] == tx.id)) {
            await txn.insert('card_invoice_payments', payment);
          }
        }
      });
      await _reloadLedger();
    };
  }

  Future<VoidCallback> deleteLendedPersonWithUndo(String id) async {
    for (final l in lended.where((l) => l.personId == id)) {
      await _lendedNotif.cancelLendedReminder(l.id);
    }
    final removed =
        await LendedLedger(await DBHelper.database).removePerson(id);
    await load();
    return () async {
      if (removed == null) return;
      await LendedLedger(await DBHelper.database)
          .restorePerson(removed.person, removed.entries);
      await load();
    };
  }

  /// Undo brings back the rule together with its paid/skipped history.
  Future<VoidCallback> deleteRecurringWithUndo(String id) async {
    final rec = recurring.firstWhere((r) => r.id == id);
    final history = await DBHelper.getRecurringHistory(id);
    await _notif.cancelReminder(id);
    await DBHelper.deleteRecurring(id);
    _historyCache.remove(id);
    await load();
    return () async {
      await DBHelper.operation('recurring.restore', (txn) async {
        await txn.insert('recurring_payments', rec.toMap());
        for (final entry in history) {
          await txn.insert('recurring_history', entry.toMap());
        }
      });
      _historyCache.remove(id);
      await load();
      if (rec.reminderEnabled) {
        await _notif.scheduleReminder(rec, settings.currency);
      }
    };
  }

  Future<VoidCallback> deleteWishlistWithUndo(String id) async {
    final item = wishlist.firstWhere((w) => w.id == id);
    await DBHelper.deleteWishlist(id);
    await load();
    return () async {
      await DBHelper.insertWishlist(item);
      await load();
    };
  }

  List<AppTransaction> get reportTransactions => transactions
      .where((t) =>
          !FinanceRules.isNeutral(t, transactionMetadata[t.id]) &&
          transactionMetadata[t.id]?.isPending != true)
      .toList();

  List<AppTransaction> getAccountTransactions(String id) {
    return transactions.where((t) => t.accountId == id).toList();
  }

  double getAccountIncome(String id) {
    return getAccountTransactions(id)
        .where((t) =>
            t.type == 'income' &&
            !FinanceRules.isNeutral(t, transactionMetadata[t.id]) &&
            transactionMetadata[t.id]?.isPending != true)
        .fold(0.0, (sum, t) => sum + t.amount);
  }

  double getAccountExpense(String id) {
    return getAccountTransactions(id)
        .where((t) =>
            t.type == 'expense' &&
            !FinanceRules.isNeutral(t, transactionMetadata[t.id]) &&
            transactionMetadata[t.id]?.isPending != true)
        .fold(0.0, (sum, t) => sum + t.amount);
  }

  List<AppTransaction> findPossibleDuplicates(AppTransaction tx,
      {String? excludeId}) {
    return transactions
        .where((t) =>
            t.id != excludeId &&
            t.accountId == tx.accountId &&
            t.amount == tx.amount &&
            t.type == tx.type &&
            t.date.difference(tx.date).inDays.abs() <= 2)
        .toList();
  }
}
