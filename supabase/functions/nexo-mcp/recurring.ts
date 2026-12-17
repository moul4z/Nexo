// The month of the recurring entries: what comes in and goes out, paid, late
// and still to come. The same rule as RecurringMonth.of
// (lib/services/recurring_month.dart); test/fixtures/recurring_month_cases.json
// pins both.
import { cents, day, type Ledger, num, type Row, text } from "./finance.ts";
import { cycleFor, planned } from "./invoices.ts";

export interface MonthItem {
  recurring: Row;
  account: Row | undefined;
  /// Day of the charge.
  date: string;
  /// Day it weighs in the cash: the due date of the invoice for a card.
  cashOn: string | null;
  cents: number;
  state: "paid" | "late" | "planned";
}

export function recurringMonth(l: Ledger, month: string, today: string): MonthItem[] {
  const last = `${month}-31`;
  const current = month === today.slice(0, 7);
  const accounts = new Map(l.accounts.map((a) => [text(a.id), a]));
  const byId = new Map(l.recurring.map((r) => [text(r.id), r]));
  const registered = new Set(l.transactions.map((t) => text(t.id)).filter((id) => id.startsWith("recurring:"))
    .map((id) => id.replace(/T[\d:.]+Z?$/, "")));
  const items: MonthItem[] = [];
  const add = (r: Row, date: string, amount: number, state: MonthItem["state"]) => {
    const account = accounts.get(text(r.account_id));
    const dayOf = (v: unknown) => typeof v === "number" ? v : null;
    items.push({
      recurring: r, account, date, cents: amount, state,
      cashOn: account?.type === "credit" ? cycleFor(date, dayOf(account.statement_day), dayOf(account.due_day)).due : date,
    });
  };
  for (const h of l.recurringHistory ?? []) {
    const r = byId.get(text(h.recurring_id));
    const date = day(text(h.date));
    if (r && h.action === "paid" && date.startsWith(month)) add(r, date, cents(num(h.amount)), "paid");
  }
  for (const r of l.recurring) {
    for (const { date, scheduled, cents: amount } of planned(r, last)) {
      const late = date < today;
      if (!date.startsWith(month) && !(current && late)) continue;
      if (registered.has(`recurring:${text(r.id)}:${scheduled}`)) continue;
      add(r, date, amount, late ? "late" : "planned");
    }
  }
  return items.sort((a, b) => a.date.localeCompare(b.date) || (text(a.recurring.name) < text(b.recurring.name) ? -1 : 1));
}
