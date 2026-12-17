// The portfolio of the Nexo against the positions the banks report (Open
// Finance). The same rule as lib/services/bank_positions.dart;
// test/fixtures/bank_positions_cases.json pins both.

export interface BankHolding {
  position_id: string;
  bank: string;
  ticker: string | null;
  quantity_micros: number | null;
  gross_cents: number;
  nexo_investment_id: string | null;
  ignored: boolean;
}

export interface NexoHolding {
  id: string;
  ticker: string;
  institution: string;
  quantity_micros: number;
  value_cents: number;
}

/// same: agrees. quantity: other number of units. value: other value.
/// missing: not in the Nexo. ignored: the person said so. only_nexo: the
/// bank is connected and does not show it.
export type HoldingState = "same" | "quantity" | "value" | "missing" | "ignored" | "only_nexo";
export interface HoldingCheck { state: HoldingState; positions: string[]; investment: string | null }

const plain = (s: string) => s.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/[^a-z0-9]/g, "");

/// "BTG" and "BTG Pactual" are the same place; an empty name is none.
export function samePlace(a: string, b: string): boolean {
  const x = plain(a), y = plain(b);
  return x !== "" && y !== "" && (x.includes(y) || y.includes(x));
}

export function compareHoldings(bank: BankHolding[], nexo: NexoHolding[]): HoldingCheck[] {
  const held = nexo.filter((n) => n.quantity_micros > 0);
  const groups = new Map<string, BankHolding[]>();
  const out: HoldingCheck[] = [];
  for (const b of bank) {
    if (b.ignored) {
      out.push({ state: "ignored", positions: [b.position_id], investment: null });
      continue;
    }
    let match = held.find((n) => n.id === b.nexo_investment_id);
    if (!match && b.ticker) {
      const same = held.filter((n) => n.ticker === b.ticker);
      const here = same.filter((n) => samePlace(n.institution, b.bank));
      const nowhere = same.filter((n) => plain(n.institution) === "");
      // At another broker it is another position, not this one.
      match = here.length === 1 ? here[0] : !here.length && nowhere.length === 1 ? nowhere[0] : undefined;
    }
    if (match) groups.set(match.id, [...(groups.get(match.id) ?? []), b]);
    else out.push({ state: "missing", positions: [b.position_id], investment: null });
  }
  for (const n of held) {
    const rows = groups.get(n.id);
    if (!rows) {
      if (bank.some((b) => samePlace(n.institution, b.bank))) out.push({ state: "only_nexo", positions: [], investment: n.id });
      continue;
    }
    let state: HoldingState;
    if (rows.every((r) => r.ticker && r.quantity_micros !== null)) {
      state = rows.reduce((s, r) => s + r.quantity_micros!, 0) === n.quantity_micros ? "same" : "quantity";
    } else {
      const gross = rows.reduce((s, r) => s + r.gross_cents, 0);
      // The bank and the estimate close the day at different hours.
      state = Math.abs(gross - n.value_cents) <= Math.max(100, Math.floor(gross / 100)) ? "same" : "value";
    }
    out.push({ state, positions: rows.map((r) => r.position_id), investment: n.id });
  }
  return out;
}
