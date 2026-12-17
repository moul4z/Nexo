import '../models/models.dart';
import 'billing_cycle.dart';
import 'card_invoices.dart';
import 'transaction_metadata_service.dart';

/// Still to pay in the invoice open on [now], in the main currency.
double currentInvoiceRemaining({
  required Account card,
  required DateTime now,
  required List<AppTransaction> transactions,
  required Map<String, TransactionMetadata> metadata,
  required List<Map<String, dynamic>> payments,
  required double Function(double, String) convert,
}) {
  final rate = convert(1, card.currency);
  final invoices = CardInvoices.of(
      card: card,
      transactions: transactions,
      metadata: metadata,
      payments: payments,
      toCard: (amount, currency) =>
          rate == 0 ? amount : convert(amount, currency) / rate);
  return convert(
      invoices
          .dueOf(BillingCycle.forDate(now, card.statementDay, card.dueDay).end),
      card.currency);
}
