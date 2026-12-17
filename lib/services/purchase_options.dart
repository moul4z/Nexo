import 'dart:math' as math;

/// One way to pay for something big. `optionCost` in
/// supabase/functions/nexo-mcp/task_actions.ts is the same rule, and
/// test/fixtures/purchase_cases.json pins both.
class PurchaseOption {
  const PurchaseOption(this.kind,
      {this.label = '',
      this.down = 0,
      this.months = 0,
      this.rate = 0,
      this.sac = false,
      this.total,
      this.adminFee = 0});

  static const kinds = {
    'cash': 'À vista',
    'installments': 'Parcelado',
    'financing': 'Financiado',
    'consorcio': 'Consórcio',
  };

  final String kind, label;

  /// Cents paid at the start (or the bid of a consórcio).
  final int down;
  final int months;

  /// Percent a month, for a financing.
  final double rate;

  /// Constant amortization: the installment starts higher and falls.
  final bool sac;

  /// Installments: the total in cents, when it is not the price.
  final int? total;

  /// Consórcio: the whole administration fee, in percent.
  final double adminFee;

  String get name => label.isEmpty ? kinds[kind]! : label;
}

/// What an option costs, in cents.
class PurchaseCost {
  const PurchaseCost(
      {required this.upfront,
      required this.first,
      required this.last,
      required this.total,
      required this.months});
  final int upfront, first, last, total, months;

  /// Throws [FormatException] with a message for the person.
  static PurchaseCost of(int price, PurchaseOption o) {
    if (price <= 0) throw const FormatException('Informe o preço à vista.');
    if (o.kind == 'cash') {
      return PurchaseCost(
          upfront: price, first: 0, last: 0, total: price, months: 0);
    }
    if (o.months < 1 || o.months > 480) {
      throw FormatException('${o.name}: informe de 1 a 480 parcelas.');
    }
    if (o.down < 0 || o.down >= price) {
      throw FormatException('${o.name}: a entrada deve ser menor que o preço.');
    }
    int first, last, total;
    switch (o.kind) {
      case 'installments':
        total = o.total ?? price;
        if (total <= o.down) {
          throw FormatException('${o.name}: o total deve passar da entrada.');
        }
        first = last = ((total - o.down) / o.months).round();
      case 'financing':
        if (!o.rate.isFinite || o.rate < 0 || o.rate > 30) {
          throw FormatException('${o.name}: juros de 0 a 30% ao mês.');
        }
        final value = price - o.down, r = o.rate / 100, n = o.months;
        if (o.sac) {
          final part = value / n;
          first = (part + value * r).round();
          last = (part * (1 + r)).round();
          total = o.down + (value + r * value * (n + 1) / 2).round();
        } else {
          first = last =
              (r == 0 ? value / n : value * r / (1 - math.pow(1 + r, -n)))
                  .round();
          total = o.down + first * n;
        }
      default:
        if (!o.adminFee.isFinite || o.adminFee < 0 || o.adminFee > 100) {
          throw FormatException('${o.name}: taxa de 0 a 100%.');
        }
        total = (price * (1 + o.adminFee / 100)).round();
        first = last = ((total - o.down) / o.months).round();
    }
    return PurchaseCost(
        upfront: o.down,
        first: first,
        last: last,
        total: total,
        months: o.months);
  }
}
