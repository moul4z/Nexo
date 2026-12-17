// Where money leaves and could leave less: fixed bills by month and year,
// what banks charged, categories over their usual and the cost of converting
// a pay. The same rule as lib/services/savings_finder.dart; both read
// test/fixtures/savings_cases.json.
import { cents, currencyOf, day, foreignNet, foreignOf, isNeutral, type Ledger, meta, metadataIndex, num, type Row, text } from "./finance.ts";

const bankCharge = [
  "seguro", "tarifa", "anuidade", "proteção", "protecao", "capitalização", "capitalizacao", "assistência", "assistencia",
  "cesta de serviços", "cesta de servicos", "pacote de serviços", "pacote de servicos", "encargo", "multa", "juros", "iof",
  "manutenção de conta", "manutencao de conta", "título de capitalização", "titulo de capitalizacao",
];
export const feeKinds: Record<string, string> = {
  iof: "IOF", interest: "Juros e multas", bank: "Tarifas e anuidades", other: "Seguros e serviços do banco",
};
const feeKind = (d: string) => d.includes("iof") ? "iof" : /juros|multa|encargo/.test(d) ? "interest"
  : /tarifa|anuidade|manuten|pacote|cesta/.test(d) ? "bank" : "other";

function perMonth(r: Row): number {
  const every = num(r.freq_val);
  if (every <= 0) return 0;
  switch (text(r.freq_unit)) {
    case "days": return 365 / 12 / every;
    case "weeks": return 52 / 12 / every;
    case "years": return 1 / 12 / every;
    default: return 1 / every;
  }
}
const splitCount = (r: Row) => {
  try {
    const v = JSON.parse(text(r.split_json) || "[]");
    return Array.isArray(v) ? v.length : 0;
  } catch {
    return 0;
  }
};

export function findSavings(l: Ledger, today: string) {
  const back = (n: number) => new Date(Date.parse(`${today}T12:00:00Z`) - n * 86400000).toISOString().slice(0, 10);
  const fixed: { recurring: Row; monthly: number; yearly: number }[] = [];
  const conversion: { recurring: Row; monthly: number }[] = [];
  for (const r of l.recurring) {
    const end = day(text(r.end_date));
    if (end && (end < today || day(text(r.next_date)) > end)) continue;
    const times = perMonth(r);
    if (text(r.payment_type) === "income") {
      const f = foreignOf(r);
      if (!f) continue;
      const net = foreignNet(f, num(r.paid_payments));
      const lost = Math.round(((f.amount - (f.keep ?? 0)) * f.rate * 100 - net) * times);
      if (lost > 0) conversion.push({ recurring: r, monthly: lost });
      continue;
    }
    if (text(r.recurring_type) === "installment") continue;
    const account = l.accounts.find((a) => a.id === r.account_id);
    if (account && text(account.currency) !== l.mainCurrency) continue;
    const iof = num(r.iof_percent), amount = cents(num(r.amount));
    const charged = iof > 0 ? Math.round(amount * (100 + iof) / 100) : amount;
    const monthly = Math.round(charged / (splitCount(r) + 1) * times);
    fixed.push({ recurring: r, monthly, yearly: monthly * 12 });
  }
  fixed.sort((a, b) => b.monthly - a.monthly);
  conversion.sort((a, b) => b.monthly - a.monthly);

  const year = back(364), month = back(29), before = back(119);
  const index = metadataIndex(l);
  const fees: Record<string, number> = {};
  const recent = new Map<string, number>(), usual = new Map<string, number>();
  for (const t of l.transactions) {
    const d = day(text(t.date));
    if (t.type !== "expense" || d < year || d > today) continue;
    const m = meta(index.get(text(t.id)));
    if (isNeutral(t, m) || m.status === "pending" || currencyOf(l, t) !== l.mainCurrency) continue;
    const value = cents(num(t.amount)), description = text(t.description).toLowerCase();
    if (bankCharge.some((w) => description.includes(w))) {
      const kind = feeKind(description);
      fees[kind] = (fees[kind] ?? 0) + value;
    }
    if (m.expenseClass === "extraordinary" || d < before) continue;
    const into = d < month ? usual : recent, c = text(t.category_id);
    into.set(c, (into.get(c) ?? 0) + value);
  }
  const rising = [...recent].filter(([c]) => (usual.get(c) ?? 0) > 0)
    .map(([category_id, now]) => ({ category_id, now, usual: Math.round(usual.get(category_id)! / 3) }))
    .filter((r) => r.now * 100 >= r.usual * 120 && r.now - r.usual >= 3000)
    .sort((a, b) => (b.now - b.usual) - (a.now - a.usual));
  return { fixed, fees, rising, conversion };
}
