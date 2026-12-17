// Read-only Nexo tools. Every number comes from the synchronized ledger; when
// something is unknown (another currency, no data) the answer says so.
import {
  analyze, cents, currencyOf, day, isCalendarDay, isNeutral, isoDay, type Ledger, meta, metadataIndex,
  money, monthFilter, nextOnly, num, previousMonth, type Row, text,
} from "./finance.ts";
import { countryOf, FX_SCALE, position } from "./portfolio.ts";

export class ToolInputError extends Error {}

export interface ToolDefinition {
  name: string;
  title: string;
  description: string;
  inputSchema: Record<string, unknown>;
}

const dateField = { type: "string", pattern: "^\\d{4}-\\d{2}-\\d{2}$" };

export const tools: ToolDefinition[] = [
  {
    name: "get_financial_summary",
    title: "Resumo financeiro do mês",
    description:
      "Saldo das contas, dívida de cartões, receitas, consumo, estornos, resultado e despesas pendentes de um mês, com comparação ao mês anterior no mesmo período. Transferências, reservas e pagamentos de fatura não contam como consumo.",
    inputSchema: {
      type: "object",
      properties: { month: { type: "string", pattern: "^\\d{4}-\\d{2}$", description: "AAAA-MM; padrão: mês atual" } },
      additionalProperties: false,
    },
  },
  {
    name: "get_accounts",
    title: "Contas e cartões",
    description: "Lista contas, cartões e saldos atuais.",
    inputSchema: { type: "object", properties: {}, additionalProperties: false },
  },
  {
    name: "get_categories",
    title: "Categorias",
    description: "Lista as categorias de despesa e receita com ids, tipo de gasto (Custos fixos, Conforto…), cor, ícone e quantos lançamentos, recorrentes e orçamento usam cada uma.",
    inputSchema: { type: "object", properties: {}, additionalProperties: false },
  },
  {
    name: "list_transactions",
    title: "Lançamentos",
    description:
      "Lista lançamentos com filtros. Datas AAAA-MM-DD inclusivas. Cada item informa se conta como consumo e se está pendente. " +
      "Use offset para as páginas seguintes.",
    inputSchema: {
      type: "object",
      properties: {
        from: dateField,
        to: dateField,
        account_id: { type: "string" },
        category_id: { type: "string" },
        type: { type: "string", enum: ["income", "expense"] },
        search: { type: "string", maxLength: 80, description: "Trecho da descrição ou observação" },
        status: { type: "string", enum: ["paid", "pending"] },
        subcategory: { type: "string", maxLength: 60 },
        min_amount: { type: "number", minimum: 0 },
        max_amount: { type: "number", minimum: 0 },
        counts_as_spending: { type: "boolean" },
        limit: { type: "integer", minimum: 1, maximum: 100 },
        offset: { type: "integer", minimum: 0, maximum: 10000 },
      },
      additionalProperties: false,
    },
  },
  {
    name: "get_transaction",
    title: "Detalhe de um lançamento",
    description: "Mostra um lançamento pelo identificador.",
    inputSchema: {
      type: "object",
      properties: { id: { type: "string", maxLength: 256 } },
      required: ["id"],
      additionalProperties: false,
    },
  },
  {
    name: "get_spending_by_category",
    title: "Gastos por categoria",
    description:
      "Consumo por categoria num período, opcionalmente comparado ao período anterior de mesma duração.",
    inputSchema: {
      type: "object",
      properties: { from: dateField, to: dateField, compare_previous: { type: "boolean" } },
      required: ["from", "to"],
      additionalProperties: false,
    },
  },
  {
    name: "get_upcoming_bills",
    title: "Contas a vencer",
    description:
      "Despesas pendentes que vencem nos próximos dias (e as atrasadas) e recorrentes previstas. Previsões não são pagamentos.",
    inputSchema: {
      type: "object",
      properties: { days: { type: "integer", minimum: 1, maximum: 90 } },
      additionalProperties: false,
    },
  },
  {
    name: "get_investment_summary",
    title: "Carteira de investimentos",
    description:
      "Posições com quantidade, última cotação registrada e valor de referência. Cotação não é saldo nem rentabilidade pessoal.",
    inputSchema: { type: "object", properties: {}, additionalProperties: false },
  },
];

type Args = Record<string, unknown>;

function only(args: Args, allowed: string[]) {
  for (const key of Object.keys(args)) {
    if (!allowed.includes(key)) throw new ToolInputError(`Campo desconhecido: ${key}`);
  }
}
function date(args: Args, key: string, fallback?: string): string {
  const v = args[key] ?? fallback;
  if (!isCalendarDay(v)) {
    throw new ToolInputError(`Data inválida em ${key}; use uma data que existe, AAAA-MM-DD.`);
  }
  return v;
}
function optionalString(args: Args, key: string, max = 256): string | undefined {
  const v = args[key];
  if (v === undefined) return undefined;
  if (typeof v !== "string" || v.length === 0 || v.length > max) throw new ToolInputError(`Valor inválido em ${key}.`);
  return v;
}
function integer(args: Args, key: string, min: number, max: number, fallback: number): number {
  const v = args[key] ?? fallback;
  if (typeof v !== "number" || !Number.isInteger(v) || v < min || v > max) {
    throw new ToolInputError(`${key} deve ser um inteiro entre ${min} e ${max}.`);
  }
  return v;
}

const categoryName = (l: Ledger, id: string) =>
  text(l.categories.find((c) => c.id === id)?.name) || "Sem categoria";
const accountName = (l: Ledger, id: string) =>
  text(l.accounts.find((a) => a.id === id)?.name) || "Conta removida";

export function balanceCents(l: Ledger, id: string): number {
  return Math.round((l.balances[id] ?? 0) / 10000);
}

function describeTx(l: Ledger, tx: Row, metas: Map<string, Row>) {
  const m = meta(metas.get(text(tx.id)));
  return {
    id: text(tx.id),
    date: day(text(tx.date)),
    type: tx.type,
    amount: money(cents(num(tx.amount))),
    currency: currencyOf(l, tx),
    description: text(tx.description),
    account: accountName(l, text(tx.account_id)),
    account_id: text(tx.account_id),
    // Transfers and balance adjustments are neither spending nor income.
    category: m.source.startsWith("transfer:") ? "Transferência"
      : m.source === "opening_balance" ? "Ajuste de saldo" : categoryName(l, text(tx.category_id)),
    category_id: m.source.startsWith("transfer:") || m.source === "opening_balance" ? undefined : text(tx.category_id),
    subcategory: m.subcategory || undefined,
    status: m.status === "pending" ? "pendente" : "realizado",
    due_date: m.dueDate ? day(m.dueDate) : undefined,
    counts_as_spending: tx.type === "expense" && m.status !== "pending" && !isNeutral(tx, m),
    installment: m.installmentCurrent && m.installmentTotal ? `${m.installmentCurrent}/${m.installmentTotal}` : undefined,
    note: text(tx.note) || undefined,
  };
}

function shift(dayIso: string, days: number): string {
  const d = new Date(`${dayIso}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return isoDay(d);
}

/// Same walk as the app's cardLimitAlerts: each card's recurring charges in
/// date order, from what is left today. The first that does not fit stops it.
export function cardLimitAlerts(l: Ledger, today: string, days = 30) {
  const until = shift(today, days);
  const out: Record<string, unknown>[] = [];
  for (const card of l.accounts) {
    const limit = cents(num(card.credit_limit));
    if (card.type !== "credit" || limit <= 0) continue;
    const owed = -Math.round((l.balances[text(card.id)] ?? 0) / 10000);
    let free = limit - Math.max(owed, 0);
    const charges = l.recurring
      .filter((r) => r.account_id === card.id && r.payment_type !== "income")
      .map((r) => ({ r, next: nextOnly(r)?.date ?? day(text(r.next_date)), amount: nextOnly(r)?.cents ?? cents(num(r.amount)) }))
      .filter(({ r, next }) => next <= until && (typeof r.end_date !== "string" || next <= day(r.end_date)))
      .sort((a, b) => a.next.localeCompare(b.next));
    for (const c of charges) {
      if (c.amount > free) {
        const left = Math.max(free, 0);
        out.push({
          card: text(card.name), charge: text(c.r.name), date: c.next, amount: money(c.amount),
          limit_free: money(left), short: money(c.amount - left),
        });
        break;
      }
      free -= c.amount;
    }
  }
  return out;
}

export function callTool(name: string, rawArgs: unknown, l: Ledger, today: string): Record<string, unknown> {
  const args = (rawArgs ?? {}) as Args;
  if (typeof args !== "object" || Array.isArray(args)) throw new ToolInputError("Argumentos inválidos.");
  const metas = metadataIndex(l);
  switch (name) {
    case "get_financial_summary": {
      only(args, ["month"]);
      const month = args.month ?? today.slice(0, 7);
      if (typeof month !== "string" || !/^\d{4}-(0[1-9]|1[0-2])$/.test(month)) {
        throw new ToolInputError("month deve ser AAAA-MM.");
      }
      const current = monthFilter(month, today);
      const partial = today.slice(0, 7) === month;
      const now = analyze(l, current);
      const before = analyze(l, previousMonth(current, partial));
      let cash = 0, cards = 0;
      for (const a of l.accounts) {
        if (text(a.currency) !== l.mainCurrency || a.type === "gold") continue;
        const b = balanceCents(l, text(a.id));
        if (a.type === "credit") cards += b;
        else if (a.exclude_from_total !== 1) cash += b;
      }
      return {
        currency: l.mainCurrency,
        period: current,
        accounts_balance: money(cash),
        cards_balance: money(cards),
        income: money(now.income),
        spending: money(now.expense),
        refunds: money(now.refunds),
        result: money(now.result),
        pending_expenses: money(now.pendingExpense),
        transfers_and_reserves_excluded: money(now.transfers),
        top_categories: Object.entries(now.categories).sort((a, b) => b[1] - a[1]).slice(0, 5)
          .map(([id, v]) => ({ category: categoryName(l, id), amount: money(v) })),
        previous_period: previousMonth(current, partial),
        previous_spending: money(before.expense),
        spending_change_percent: before.expense === 0 ? null
          : Math.round(((now.expense - before.expense) / before.expense) * 1000) / 10,
        not_converted_other_currencies: Object.fromEntries(
          Object.entries(now.unconverted).map(([c, v]) => [c, money(v)]),
        ),
      };
    }
    case "get_accounts": {
      only(args, []);
      return {
        accounts: l.accounts.map((a) => ({
          id: text(a.id),
          name: text(a.name),
          type: text(a.type),
          currency: text(a.currency),
          balance: money(balanceCents(l, text(a.id))),
          excluded_from_total: a.exclude_from_total === 1,
        })),
      };
    }
    case "get_categories": {
      only(args, []);
      const kinds: Record<string, string> = { fixed: "Custos fixos", comfort: "Conforto", goals: "Metas", pleasures: "Prazeres",
        knowledge: "Conhecimento", freedom: "Liberdade financeira" };
      const count = (rows: Row[], id: unknown) => rows.filter((r) => r.category_id === id).length;
      return {
        categories: l.categories.map((c) => ({
          id: text(c.id),
          name: text(c.name),
          type: text(c.type) === "income" ? "income" : "expense",
          spending_type: typeof c.envelope === "string" && kinds[c.envelope] ? c.envelope : null,
          spending_type_name: typeof c.envelope === "string" ? kinds[c.envelope] : undefined,
          color: typeof c.color_value === "number" ? `#${(c.color_value & 0xFFFFFF).toString(16).padStart(6, "0").toUpperCase()}` : undefined,
          icon: typeof c.icon_code_point === "number" && c.icon_code_point > 0 ? c.icon_code_point : undefined,
          transactions: count(l.transactions, c.id),
          recurring: count(l.recurring, c.id),
          has_budget: (l.budgets ?? []).some((b) => b.category_id === c.id),
        })),
      };
    }
    case "list_transactions": {
      only(args, ["from", "to", "account_id", "category_id", "type", "search", "status", "subcategory", "min_amount", "max_amount",
        "counts_as_spending", "limit", "offset"]);
      const to = date(args, "to", today);
      const from = date(args, "from", shift(to, -30));
      if (from > to) throw new ToolInputError("from deve ser anterior a to.");
      const type = optionalString(args, "type");
      if (type !== undefined && type !== "income" && type !== "expense") throw new ToolInputError("type inválido.");
      const account = optionalString(args, "account_id");
      const category = optionalString(args, "category_id");
      const search = optionalString(args, "search", 80)?.toLowerCase();
      const status = optionalString(args, "status");
      if (status !== undefined && status !== "paid" && status !== "pending") throw new ToolInputError("status inválido.");
      const subcategory = optionalString(args, "subcategory", 60);
      const amount = (key: string) => {
        const v = args[key];
        if (v === undefined) return undefined;
        if (typeof v !== "number" || !isFinite(v) || v < 0) throw new ToolInputError(`${key} inválido.`);
        return Math.round(v * 100);
      };
      const min = amount("min_amount"), max = amount("max_amount");
      const spending = args.counts_as_spending;
      if (spending !== undefined && typeof spending !== "boolean") throw new ToolInputError("counts_as_spending deve ser verdadeiro ou falso.");
      const limit = integer(args, "limit", 1, 100, 50);
      const offset = integer(args, "offset", 0, 10000, 0);
      const rows = l.transactions
        .filter((t) => {
          const d = day(text(t.date));
          return d >= from && d <= to &&
            (account === undefined || t.account_id === account) &&
            (category === undefined || t.category_id === category) &&
            (type === undefined || t.type === type) &&
            (search === undefined ||
              `${text(t.description)} ${text(t.note)}`.toLowerCase().includes(search));
        })
        .filter((t) => {
          const m = meta(metas.get(text(t.id)));
          const v = cents(num(t.amount));
          return (status === undefined || m.status === status) &&
            (subcategory === undefined || m.subcategory === subcategory) &&
            (min === undefined || v >= min) && (max === undefined || v <= max) &&
            (spending === undefined || (t.type === "expense" && m.status !== "pending" && !isNeutral(t, m)) === spending);
        })
        .sort((a, b) => text(b.date).localeCompare(text(a.date)));
      return {
        from, to,
        total_found: rows.length,
        offset,
        truncated: rows.length > offset + limit,
        transactions: rows.slice(offset, offset + limit).map((t) => describeTx(l, t, metas)),
      };
    }
    case "get_transaction": {
      only(args, ["id"]);
      const id = optionalString(args, "id");
      const tx = l.transactions.find((t) => t.id === id);
      if (!tx) throw new ToolInputError("Lançamento não encontrado.");
      return { transaction: describeTx(l, tx, metas) };
    }
    case "get_spending_by_category": {
      only(args, ["from", "to", "compare_previous"]);
      const from = date(args, "from"), to = date(args, "to");
      if (from > to) throw new ToolInputError("from deve ser anterior a to.");
      const now = analyze(l, { from, to });
      const result: Record<string, unknown> = {
        currency: l.mainCurrency, from, to, total: money(now.expense),
        categories: Object.entries(now.categories).sort((a, b) => b[1] - a[1])
          .map(([id, v]) => ({ category: categoryName(l, id), category_id: id, amount: money(v) })),
        not_converted_other_currencies: Object.fromEntries(
          Object.entries(now.unconverted).map(([c, v]) => [c, money(v)]),
        ),
      };
      if (args.compare_previous === true) {
        const length = Math.round((Date.parse(to) - Date.parse(from)) / 86400000) + 1;
        const pTo = shift(from, -1), pFrom = shift(pTo, -(length - 1));
        const before = analyze(l, { from: pFrom, to: pTo });
        result.previous = {
          from: pFrom, to: pTo, total: money(before.expense),
          categories: Object.entries(before.categories).sort((a, b) => b[1] - a[1])
            .map(([id, v]) => ({ category: categoryName(l, id), category_id: id, amount: money(v) })),
        };
      } else if (args.compare_previous !== undefined && typeof args.compare_previous !== "boolean") {
        throw new ToolInputError("compare_previous deve ser verdadeiro ou falso.");
      }
      return result;
    }
    case "get_upcoming_bills": {
      only(args, ["days"]);
      const days = integer(args, "days", 1, 90, 30);
      const until = shift(today, days);
      const pending = l.transactions
        .map((t) => ({ t, m: meta(metas.get(text(t.id))) }))
        .filter(({ t, m }) => t.type === "expense" && m.status === "pending")
        .map(({ t, m }) => ({ ...describeTx(l, t, metas), due: day(m.dueDate ?? text(t.date)) }))
        .filter((b) => b.due <= until)
        .sort((a, b) => a.due.localeCompare(b.due))
        .map((b) => ({ ...b, overdue: b.due < today }));
      const recurring = l.recurring
        .filter((r) => r.payment_type !== "income")
        .map((r) => ({ r, next: nextOnly(r)?.date ?? day(text(r.next_date)) }))
        .filter(({ r, next }) =>
          next <= until && (typeof r.end_date !== "string" || next <= day(r.end_date)))
        .sort((a, b) => a.next.localeCompare(b.next))
        .map(({ r, next }) => ({
          name: text(r.name), amount: money(nextOnly(r)?.cents ?? cents(num(r.amount))), next_date: next,
          account: accountName(l, text(r.account_id)), overdue: next < today, kind: "previsto",
        }));
      return {
        from: today, until, pending_expenses: pending, recurring_expected: recurring,
        card_limit_alerts: cardLimitAlerts(l, today, days),
      };
    }
    case "get_investment_summary": {
      only(args, []);
      const positions = l.investments
        .filter((i) => i.archived !== 1)
        .map((i) => {
          const p = position(i, l.investmentOperations);
          const foreign = p.currency !== "BRL";
          return {
            name: text(i.name), ticker: text(i.ticker) || undefined, asset_class: text(i.asset_class),
            institution: text(i.institution) || undefined, currency: p.currency, country: countryOf(p.currency),
            quantity: p.quantity / 1e6, last_price: num(i.price_micros) / 1e6, price_date: day(text(i.price_at)),
            price_source: text(i.price_source),
            reference_value: p.value / 100, cost: p.cost / 100,
            ...(foreign ? {
              value_in_currency: p.nativeValue / 100, cost_in_currency: p.nativeCost / 100,
              rate: p.fxMicros / FX_SCALE, price_effect: p.priceEffect / 100, fx_effect: p.fxEffect / 100,
            } : {}),
          };
        })
        .filter((p) => p.quantity > 0);
      const by = (key: "institution" | "currency" | "country") => {
        const out: Record<string, number> = {};
        for (const p of positions) {
          const k = (key === "institution" ? p.institution : p[key]) ?? "Sem corretora";
          out[k] = Math.round(((out[k] ?? 0) + p.reference_value) * 100) / 100;
        }
        return out;
      };
      return {
        currency: "BRL",
        positions,
        reference_total: Math.round(positions.reduce((s, p) => s + p.reference_value, 0) * 100) / 100,
        by_institution: by("institution"), by_currency: by("currency"), by_country: by("country"),
        note: "Valores em reais pela última cotação registrada e, para ativos em dólar, pelo câmbio que o app guardou com o preço (rate). price_effect é o que a ação andou; fx_effect, o que o câmbio andou sobre o custo. Não é saldo de conta nem rentabilidade.",
      };
    }
    default:
      throw new ToolInputError(`Ferramenta desconhecida: ${name}`);
  }
}
