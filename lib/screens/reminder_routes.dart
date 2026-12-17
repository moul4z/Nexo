import 'package:flutter/widgets.dart';

import '../providers/app_provider.dart';
import '../services/bank_notices.dart';
import '../services/reminder_planner.dart';
import '../sync/assistant_commands.dart';
import '../sync/sync_controller.dart';
import 'agenda_screen.dart';
import 'assistant_history_screen.dart';
import 'budget_screen.dart';
import 'card_invoice_screen.dart';
import 'investments_screen.dart';
import 'lended_screen.dart';
import 'loans_screen.dart';
import 'month_review_screen.dart';
import 'notification_inbox_screen.dart';
import 'sync_settings_screen.dart';

/// The screen a notification opens, or null for an unknown route. What was
/// deleted meanwhile falls back to the agenda.
Widget? reminderScreen(String route, AppProvider app) {
  if (route.startsWith(BankNotices.inboxRoute)) {
    return NotificationInboxScreen(day: BankNotices.dayOf(route));
  }
  if (route.startsWith('card:')) {
    final parts = route.split(':');
    final id = parts[1];
    if (app.accountById(id) == null) return const AgendaScreen();
    return CardInvoiceScreen(
        cardId: id,
        initialCycleEnd: parts.length > 2 ? DateTime.tryParse(parts[2]) : null);
  }
  switch (route) {
    case weeklyReviewRoute:
      return const MonthReviewScreen();
    case 'agenda':
      return const AgendaScreen();
    case 'budget':
      return const BudgetScreen();
    case 'goals':
      return const BudgetScreen();
    case 'investments':
      return const InvestmentsScreen();
    case 'lended':
      return const LendedScreen();
    case 'loans':
      return const LoansScreen();
    case 'bank_connections':
      return const SyncSettingsScreen();
    case 'claude_history':
      final assistant = AssistantCommands.instance;
      final dataset = SyncController.instance?.datasetId;
      return assistant == null || dataset == null
          ? const SyncSettingsScreen()
          : AssistantHistoryScreen(assistant: assistant, datasetId: dataset);
  }
  return null;
}
