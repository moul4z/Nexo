import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:nexo/database/db_helper.dart';
import 'package:nexo/investments/cdi_benchmark.dart';
import 'package:nexo/l10n/app_localizations.dart';
import 'package:nexo/investments/investment_repository.dart';
import 'package:nexo/models/models.dart';
import 'package:nexo/providers/app_provider.dart';
import 'package:nexo/screens/add_transaction_screen.dart';
import 'package:nexo/screens/assets_screen.dart';
import 'package:nexo/screens/backup_screen.dart';
import 'package:nexo/screens/balance_check_screen.dart';
import 'package:nexo/screens/bank_positions_screen.dart';
import 'package:nexo/screens/card_invoice_screen.dart';
import 'package:nexo/screens/categories_screen.dart';
import 'package:nexo/screens/compare_purchase_screen.dart';
import 'package:nexo/screens/contribution_screen.dart';
import 'package:nexo/screens/finance_export_screen.dart';
import 'package:nexo/screens/help_screen.dart';
import 'package:nexo/screens/import_rules_screen.dart';
import 'package:nexo/screens/leftover_screen.dart';
import 'package:nexo/screens/lended_person_screen.dart';
import 'package:nexo/screens/lended_screen.dart';
import 'package:nexo/screens/loan_detail_screen.dart';
import 'package:nexo/screens/loans_screen.dart';
import 'package:nexo/screens/mei_screen.dart';
import 'package:nexo/screens/month_review_screen.dart';
import 'package:nexo/screens/net_worth_screen.dart';
import 'package:nexo/screens/notification_inbox_screen.dart';
import 'package:nexo/screens/onboarding_screen.dart';
import 'package:nexo/screens/recurring_detail_screen.dart';
import 'package:nexo/screens/reminder_settings_screen.dart';
import 'package:nexo/screens/savings_goal_detail_screen.dart';
import 'package:nexo/screens/security_settings_screen.dart';
import 'package:nexo/screens/simulate_screen.dart';
import 'package:nexo/screens/statement_import_screen.dart';
import 'package:nexo/screens/sync_settings_screen.dart';
import 'package:nexo/screens/transaction_search_screen.dart';
import 'package:nexo/screens/transfer_screen.dart';
import 'package:nexo/screens/companies_screen.dart';
import 'package:nexo/screens/compare_fixed_income_screen.dart';
import 'package:nexo/screens/panorama_screen.dart';
import 'package:nexo/screens/savings_screen.dart';
import 'package:nexo/screens/wishlist_screen.dart';
import 'package:nexo/theme/app_theme.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../../tool/demo_data.dart';
import 'bank_positions_fake.dart';

/// The demonstration data in a temporary database and every screen of the app,
/// for the tests that look at the app as a whole.

/// Screens inside the shell, by the index of the tab.
const tabs = {
  0: 'hoje',
  8: 'extrato',
  4: 'orcamento',
  3: 'contas',
  11: 'investir',
  2: 'recorrentes',
  6: 'analises',
  7: 'agenda',
  5: 'mais',
  9: 'config'
};

/// Every screen that opens alone.
Map<String, Widget Function(AppProvider)> get everyScreen => {
      'lancar': (_) => const AddTransactionScreen(),
      'editar': (a) => AddTransactionScreen(
          existing: a.transactions.firstWhere((t) => t.type == 'expense')),
      'transferir': (_) => const TransferScreen(),
      'fatura': (_) => const CardInvoiceScreen(cardId: 'card'),
      'conta': (_) => const TransactionSearchScreen(accountId: 'main'),
      'recorrente': (a) => RecurringDetailScreen(
          recurring: a.recurring.first, fmt: (v) => formatAmount(v, 'BRL')),
      'objetivo': (a) => SavingsGoalDetailScreen(goal: a.savingsGoals.first),
      'sobra': (_) => const LeftoverScreen(),
      'compra': (_) => const ComparePurchaseScreen(),
      'mei': (_) => const MeiScreen(),
      'aportes': (_) => const ContributionScreen(),
      'simular': (_) => const SimulateScreen(),
      'revisao': (_) => const MonthReviewScreen(),
      'patrimonio': (_) => const NetWorthScreen(),
      'conferir': (_) => const BalanceCheckScreen(),
      'bancos': (_) => BankPositionsScreen(source: samplePositions()),
      'revisar': (_) => const NotificationInboxScreen(),
      'categorias': (_) => const CategoriesScreen(),
      'regras': (_) => const ImportRulesScreen(),
      'emprestado': (_) => const LendedScreen(),
      'pessoa': (a) => LendedPersonScreen(person: a.lendedPeople.first),
      'emprestimos': (_) => const LoansScreen(),
      'emprestimo': (a) => LoanDetailScreen(loan: a.loans.first),
      'bens': (_) => const AssetsScreen(),
      'desejos': (_) => const WishlistScreen(),
      'empresas': (_) => const CompaniesScreen(),
      'renda fixa': (_) => const CompareFixedIncomeScreen(),
      'panorama': (_) => const PanoramaScreen(),
      'economizar': (_) => const SavingsScreen(),
      'exportar': (_) => const FinanceExportScreen(),
      'importar': (_) => const StatementImportScreen(),
      'backup': (_) => const BackupScreen(),
      'sync': (_) => const SyncSettingsScreen(),
      'seguranca': (_) => const SecuritySettingsScreen(),
      'lembretes': (_) => const ReminderSettingsScreen(),
      'ajuda': (_) => const HelpScreen(),
      'inicio': (_) => const OnboardingScreen(),
    };

Future<void> prepareDemo() async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  PackageInfo.setMockInitialValues(
      appName: 'Nexo',
      packageName: 'nexo',
      version: '0',
      buildNumber: '0',
      buildSignature: '');
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  await databaseFactory.setDatabasesPath(
      (await Directory.systemTemp.createTemp('nexo-shots-')).path);
  await initializeDateFormatting('pt_BR');
  CdiSource.instance = () => CdiSource(
      clientFactory: () => MockClient((_) async => http.Response('[]', 200)));
  for (final fam in [kBundledFont, 'Roboto']) {
    final l = FontLoader(fam);
    for (final w in const ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      l.addFont(File('assets/fonts/Inter/Inter-$w.ttf')
          .readAsBytes()
          .then((b) => ByteData.view(b.buffer)));
    }
    await l.load();
  }
  await DBHelper.database;
}

/// The demonstration data saved in the temporary database, as the app has it.
Future<AppProvider> savedApp() async {
  final db = await DBHelper.database;
  for (final t in [
    'transactions',
    'transaction_metadata',
    'accounts',
    'categories',
    'recurring_payments',
    'budgets',
    'savings_goals',
    'loans',
    'lended_money',
    'lended_people',
    'wishlist',
    'assets'
  ]) {
    await db.delete(t);
  }
  final d = demoApp();
  for (final a in d.accounts) {
    await DBHelper.insertAccount(a);
  }
  for (final c in d.categories) {
    await DBHelper.insertCategory(c);
  }
  for (final r in d.recurring) {
    await DBHelper.insertRecurring(r);
  }
  for (final b in d.budgets) {
    await DBHelper.insertBudget(b);
  }
  for (final g in d.savingsGoals) {
    await DBHelper.insertSavingsGoal(g);
  }
  for (final t in d.transactions) {
    await db.insert('transactions', t.toMap());
    await db.insert(
        'transaction_metadata', d.transactionMetadata[t.id]!.toMap());
  }
  final now = DateTime.now();
  await DBHelper.insertLendedPerson(
      LendedPerson(id: 'bia', name: 'Bia', colorValue: 0xff1565c0));
  await db.insert(
      'lended_money',
      LendedMoney(
              id: 'l1',
              personId: 'bia',
              amount: 45,
              type: 'lent',
              date: now,
              accountId: 'main')
          .toMap());
  await db.insert(
      'loans',
      Loan(
              id: 'loan',
              name: 'Notebook',
              principal: 2400,
              currency: 'BRL',
              startDate: DateTime(now.year, now.month - 2, 5),
              endDate: DateTime(now.year, now.month + 10, 5),
              interestRate: 12,
              accountId: 'main',
              reminderDay: 5)
          .toMap());
  await DBHelper.insertWishlist(WishlistItem(
      id: 'w', name: 'Fone', targetPrice: 350, priority: 'medium'));
  await DBHelper.insertAsset(
      AssetItem(id: 'as', name: 'Bicicleta', value: 1800, currency: 'BRL'));
  await seedDemoInvestments();
  final app = AppProvider();
  app.settings = d.settings;
  await app.reloadFromStorage();
  app.investmentPositions = await InvestmentRepository().load();
  app.settings = d.settings;
  return app;
}

Widget host(AppProvider app, Widget home,
        {bool dark = true, double text = 1}) =>
    ChangeNotifierProvider.value(
        value: app,
        child: MaterialApp(
            locale: const Locale('pt'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: buildTheme(seed: 'nexo', dark: dark),
            builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c)
                    .copyWith(textScaler: TextScaler.linear(text)),
                child: child!),
            home: home));

Future<void> settle(WidgetTester tester, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 120));
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 12)));
  }
}
