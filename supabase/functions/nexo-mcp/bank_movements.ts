// Purchases, sales and income the broker reports against the operations of
// the Nexo. The same rule as lib/services/bank_movements.dart;
// test/fixtures/bank_movements_cases.json pins both.
import { samePlace } from "./bank_positions.ts";

export interface BankMovement {
  movement_id: string; position_id: string; bank: string; kind: string; name: string; ticker: string | null; currency: string;
  quantity_micros: number | null; net_cents: number; fees_cents: number; moved_on: string; note: string | null;
  ignored: boolean; nexo_investment_id: string | null;
}
export interface Asset { id: string; ticker: string; institution: string }
export interface Operation { id: string; investment_id: string; kind: string; quantity: number; cents: number; day: string }

/// recorded: the Nexo has it. missing: it does not. opening: before the day
/// the asset entered the Nexo, so it is in the opening position. no_asset:
/// the asset is not in the Nexo (its position is compared apart). ignored.
export type TradeState = "recorded" | "missing" | "opening" | "no_asset" | "ignored";
export interface Trade {
  state: TradeState; ids: string[]; investment: string | null; bank: string; kind: string; name: string; ticker: string | null;
  currency: string; quantity_micros: number; net_cents: number; fees_cents: number; day: string; notes: string[];
}

const days = (a: string, b: string) => Math.abs(Date.parse(a) - Date.parse(b)) / 86400000;

function assetOf(m: BankMovement, assets: Asset[]): Asset | undefined {
  const linked = assets.find((a) => a.id === m.nexo_investment_id);
  if (linked || !m.ticker) return linked;
  const same = assets.filter((a) => a.ticker === m.ticker);
  const here = same.filter((a) => samePlace(a.institution, m.bank));
  const nowhere = same.filter((a) => !a.institution.trim());
  return here.length === 1 ? here[0] : !here.length && nowhere.length === 1 ? nowhere[0] : undefined;
}

export function compareMovements(movements: BankMovement[], assets: Asset[], operations: Operation[]): Trade[] {
  const trades = new Map<string, Trade>();
  for (const m of movements) {
    const asset = assetOf(m, assets);
    // An order filled in parts is one purchase for the person.
    const key = [m.ignored, asset?.id ?? m.position_id, m.kind, m.moved_on].join("|");
    const t = trades.get(key);
    if (!t) {
      trades.set(key, {
        state: m.ignored ? "ignored" : asset ? "missing" : "no_asset", ids: [m.movement_id], investment: asset?.id ?? null, bank: m.bank,
        kind: m.kind, name: m.name, ticker: m.ticker, currency: m.currency, quantity_micros: m.quantity_micros ?? 0,
        net_cents: m.net_cents, fees_cents: m.fees_cents, day: m.moved_on, notes: m.note ? [m.note] : [],
      });
      continue;
    }
    t.ids.push(m.movement_id);
    t.quantity_micros += m.quantity_micros ?? 0;
    t.net_cents += m.net_cents;
    t.fees_cents += m.fees_cents;
    if (m.note && !t.notes.includes(m.note)) t.notes.push(m.note);
  }
  const list = [...trades.values()].sort((a, b) => a.day === b.day ? a.ids[0] < b.ids[0] ? -1 : 1 : a.day < b.day ? -1 : 1);
  const used = new Set<string>();
  const near = (t: Trade) => operations.filter((o) =>
    o.investment_id === t.investment && o.kind === t.kind && !used.has(o.id) && days(o.day, t.day) <= (t.kind === "income" ? 7 : 4));
  // The units of a CDB are the Nexo's own: only a stock compares by them.
  const fits = (t: Trade, quantity: number, cents: number) => t.ticker && t.quantity_micros > 0 && t.kind !== "income"
    ? quantity === t.quantity_micros : Math.abs(cents - t.net_cents) <= Math.max(100, Math.floor(t.net_cents / 100));
  for (const t of list) {
    if (t.state !== "missing") continue;
    const opening = operations.find((o) => o.investment_id === t.investment && o.kind === "opening");
    if (opening && t.day <= opening.day) {
      t.state = "opening";
      continue;
    }
    const close = near(t).sort((a, b) => days(a.day, t.day) - days(b.day, t.day) || (a.id < b.id ? -1 : 1));
    const one = close.find((o) => fits(t, o.quantity, o.cents));
    const all = one ? [one] : close.length > 1 && fits(t, close.reduce((s, o) => s + o.quantity, 0), close.reduce((s, o) => s + o.cents, 0)) ? close : [];
    for (const o of all) used.add(o.id);
    if (all.length) t.state = "recorded";
  }
  return list.reverse();
}
