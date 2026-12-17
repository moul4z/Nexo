import 'dart:convert';

import '../models/models.dart';
import 'billing_cycle.dart';

String _iso(DateTime d) => '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);
int _daysBetween(DateTime a, DateTime b) => DateTime.utc(b.year, b.month, b.day)
    .difference(DateTime.utc(a.year, a.month, a.day))
    .inDays;

/// A price someone saw in a store, in cents.
class WishPrice {
  const WishPrice(
      {required this.id,
      required this.date,
      required this.store,
      required this.price,
      this.shipping = 0,
      this.coupon = 0,
      this.url = '',
      this.note = '',
      this.byClaude = false});
  final String id, store, url;

  /// Which model, color or seller this price is for.
  final String note;
  final DateTime date;
  final int price, shipping, coupon;
  final bool byClaude;

  /// What is really paid: price and shipping, less the coupon.
  int get total => (price + shipping - coupon).clamp(0, 1 << 52);

  Map<String, Object?> toJson() => {
        'id': id,
        'd': _iso(date),
        's': store,
        'p': price,
        if (shipping != 0) 'f': shipping,
        if (coupon != 0) 'c': coupon,
        if (url.isNotEmpty) 'u': url,
        if (note.isNotEmpty) 'n': note,
        if (byClaude) 'a': 1,
      };

  static WishPrice? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final date = DateTime.tryParse('${raw['d']}');
    final price = raw['p'];
    if (date == null || price is! int || price <= 0) return null;
    int whole(Object? v) => v is int && v > 0 ? v : 0;
    return WishPrice(
        id: '${raw['id'] ?? ''}',
        date: _day(date),
        store: '${raw['s'] ?? ''}',
        price: price,
        shipping: whole(raw['f']),
        coupon: whole(raw['c']),
        url: safeUrl('${raw['u'] ?? ''}'),
        note: '${raw['n'] ?? ''}',
        byClaude: raw['a'] == 1);
  }

  /// Only web addresses: the text may have come from a page.
  static String safeUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    return uri != null &&
            (uri.scheme == 'https' || uri.scheme == 'http') &&
            uri.host.isNotEmpty
        ? raw.trim()
        : '';
  }
}

/// What was found about a wish so far. Kept in `wishlist.research_json`.
class WishResearch {
  const WishResearch({this.deadline, this.must = '', this.prices = const []});

  /// The last day it is still useful to buy.
  final DateTime? deadline;

  /// What it must have; anything else is not worth showing.
  final String must;

  /// From the oldest to the newest.
  final List<WishPrice> prices;

  static const maxPrices = 120;

  bool get isEmpty => deadline == null && must.isEmpty && prices.isEmpty;

  WishResearch copyWith(
          {DateTime? deadline,
          bool clearDeadline = false,
          String? must,
          List<WishPrice>? prices}) =>
      WishResearch(
          deadline: clearDeadline ? null : deadline ?? this.deadline,
          must: must ?? this.must,
          prices: prices ?? this.prices);

  /// Adds prices. The same store, model and day keeps only the last one; past
  /// [maxPrices] the oldest leave, never the lowest.
  WishResearch record(List<WishPrice> found) {
    var all = [...prices];
    for (final p in found) {
      all.removeWhere((o) =>
          o.id == p.id ||
          (o.date == p.date &&
              o.store.toLowerCase() == p.store.toLowerCase() &&
              o.note.toLowerCase() == p.note.toLowerCase()));
      all.add(p);
    }
    all.sort((a, b) => a.date.compareTo(b.date));
    while (all.length > maxPrices) {
      final low = all.map((p) => p.total).reduce((a, b) => a < b ? a : b);
      final oldest = all.indexWhere((p) => p.total != low);
      all.removeAt(oldest < 0 ? 0 : oldest);
    }
    return copyWith(prices: all);
  }

  WishResearch remove(Iterable<String> ids) => copyWith(prices: [
        for (final p in prices)
          if (!ids.contains(p.id)) p
      ]);

  String? encode() => isEmpty
      ? null
      : jsonEncode({
          if (deadline != null) 'deadline': _iso(deadline!),
          if (must.isNotEmpty) 'must': must,
          if (prices.isNotEmpty) 'prices': [for (final p in prices) p.toJson()],
        });

  /// What cannot be read becomes "nothing found yet".
  static WishResearch decode(Object? raw) {
    if (raw is! String || raw.isEmpty) return const WishResearch();
    try {
      final m = jsonDecode(raw) as Map;
      final deadline = DateTime.tryParse('${m['deadline'] ?? ''}');
      return WishResearch(
          deadline: deadline == null ? null : _day(deadline),
          must: '${m['must'] ?? ''}',
          prices: [
            for (final p in (m['prices'] as List?) ?? const [])
              if (WishPrice.fromJson(p) case final price?) price
          ]);
    } catch (_) {
      return const WishResearch();
    }
  }
}

/// How the price of today compares with what was seen before.
enum WishState {
  /// No price yet.
  search,

  /// Prices older than [WishReading.freshDays] days: they may be gone.
  stale,

  /// At or under the target.
  target,

  /// At most 3% over the lowest ever seen.
  low,

  /// 5% or more over the usual price.
  high,
  normal,

  /// Too little history to say.
  learning,
}

/// The reading of a wish. `readWish` in supabase/functions/nexo-mcp/wish.ts is
/// the same rule and test/fixtures/wish_cases.json pins both.
class WishReading {
  const WishReading(this.state,
      {this.best, this.lowest, this.usual, this.daysLeft});
  final WishState state;

  /// The cheapest among the recent prices.
  final WishPrice? best;

  /// The cheapest ever seen.
  final WishPrice? lowest;

  /// The middle price of everything seen, with four prices or more.
  final int? usual;

  /// Until the deadline; negative once it passed.
  final int? daysLeft;

  static const freshDays = 14;

  static WishReading of(WishResearch r, int target, DateTime now) {
    final today = _day(now);
    final daysLeft =
        r.deadline == null ? null : _daysBetween(today, r.deadline!);
    if (r.prices.isEmpty) {
      return WishReading(WishState.search, daysLeft: daysLeft);
    }
    WishPrice cheapest(Iterable<WishPrice> all) =>
        // The newest wins a tie: it is the one more likely to still be there.
        all.reduce((a, b) => b.total <= a.total ? b : a);
    final lowest = cheapest(r.prices);
    final recent =
        r.prices.where((p) => _daysBetween(p.date, today) <= freshDays);
    final totals = [for (final p in r.prices) p.total]..sort();
    final usual = totals.length < 4 ? null : totals[totals.length ~/ 2];
    if (recent.isEmpty) {
      return WishReading(WishState.stale,
          lowest: lowest, usual: usual, daysLeft: daysLeft);
    }
    final best = cheapest(recent);
    final span = _daysBetween(r.prices.first.date, r.prices.last.date);
    final state = target > 0 && best.total <= target
        ? WishState.target
        : usual == null || span < freshDays
            ? WishState.learning
            : best.total * 100 <= lowest.total * 103
                ? WishState.low
                : best.total * 100 >= usual * 105
                    ? WishState.high
                    : WishState.normal;
    return WishReading(state,
        best: best, lowest: lowest, usual: usual, daysLeft: daysLeft);
  }
}

/// A credit card for this purchase: when it would be paid.
class WishCard {
  const WishCard(
      this.card, this.free, this.dueToday, this.nextFrom, this.dueNext);
  final Account card;

  /// Limit left, when the card has one.
  final double? free;

  /// When a purchase made today is paid.
  final DateTime? dueToday;

  /// First day of the next invoice, and when that one is paid.
  final DateTime nextFrom;
  final DateTime? dueNext;

  bool fits(double amount) => free == null || free! + .005 >= amount;

  /// The cards, from the one that is paid later to the one paid sooner.
  static List<WishCard> of(List<Account> accounts, DateTime now) => [
        for (final a in accounts)
          if (a.type == 'credit' && a.statementDay != null)
            () {
              final cycle = BillingCycle.forDate(now, a.statementDay, a.dueDay);
              final next =
                  BillingCycle.forDate(cycle.end, a.statementDay, a.dueDay);
              final limit = a.creditLimit;
              return WishCard(
                  a,
                  limit == null || limit <= 0
                      ? null
                      : limit - (a.balance < 0 ? -a.balance : 0),
                  cycle.due,
                  cycle.end,
                  next.due);
            }()
      ]..sort((a, b) =>
          (b.dueToday ?? DateTime(0)).compareTo(a.dueToday ?? DateTime(0)));
}
