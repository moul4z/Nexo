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
import 'wishlist_screen.dart';

/// The card and the closing day of a `card:` route. An id may carry ':' of
/// its own (accounts created by the assistant do), so only a date at the end
/// is the closing day.
(String, DateTime?)? cardOfRoute(String route) {
  if (!route.startsWith('card:')) return null;
  final rest = route.substring(5);
  final end = RegExp(r':(\d{4}-\d{2}-\d{2})$').firstMatch(rest);
  return end == null
      ? (rest, null)
      : (rest.substring(0, end.start), DateTime.tryParse(end[1]!));
}

/// The screen a notification opens, or null for an unknown route. What was
/// deleted meanwhile falls back to the agenda.
Widget? reminderScreen(String route, AppProvider app) {
  if (route.startsWith(BankNotices.inboxRoute)) {
    return NotificationInboxScreen(day: BankNotices.dayOf(route));
  }
  final card = cardOfRoute(route);
  if (card != null) {
    if (app.accountById(card.$1) == null) return const AgendaScreen();
    return CardInvoiceScreen(cardId: card.$1, initialCycleEnd: card.$2);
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
    case 'wishlist':
      return const WishlistScreen();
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
