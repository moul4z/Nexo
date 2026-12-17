// More things the assistant can read and request: recurring items, budgets,
// categories, savings goals and card invoices. Requests are applied by the
// app with its own rules; reads come from the synced ledger.
import {
  cents, currencyOf, day, type Foreign, foreignNet, foreignOf, isCalendarDay, isNeutral, type Ledger, meta, metadataIndex, money, nextOnly, num, type Row, text,
} from "./finance.ts";
import { ToolInputError, type ToolDefinition } from "./tools.ts";
import { sharedSettings } from "./settings.ts";
import { goalInvested } from "./portfolio.ts";
import { cardInvoices } from "./invoices.ts";
import { recurringMonth } from "./recurring.ts";

type Args = Record<string, unknown>;
type Enqueue = (kind: string, args: Record<string, unknown>) => Promise<{ id: string; status: string }>;

/// A monthly limit to suggest: the median of the real spending of the
/// category in the last three closed months (no one-off, neutral or
/// pending entries), rounded up to the next 10. Same rule as the app's
/// SuggestedLimit (lib/services/suggested_limit.dart).
export function suggestedLimitCents(l: Ledger, categoryId: string, today: string, subcategory = ""): number | null {
  const [y, m] = today.split("-").map(Number);
  const months = [1, 2, 3].map((i) => new Date(Date.UTC(y, m - 1 - i, 1)).toISOString().slice(0, 7));
  const totals = [0, 0, 0];
  const metas = metadataIndex(l);
  for (const t of l.transactions) {
    if (t.type !== "expense" || t.category_id !== categoryId) continue;
    const md = meta(metas.get(text(t.id)));
    if (md.status === "pending" || md.expenseClass === "extraordinary" || isNeutral(t, md) ||
      currencyOf(l, t) !== l.mainCurrency || (subcategory && md.subcategory !== subcategory)) continue;
    const i = months.indexOf(day(text(t.date)).slice(0, 7));
    if (i >= 0) totals[i] += cents(num(t.amount));
  }
  totals.sort((a, b) => a - b);
  return totals[1] > 0 ? Math.ceil(totals[1] / 1000) * 1000 : null;
}

const dateField = { type: "string", pattern: "^\\d{4}-\\d{2}-\\d{2}$" };
const amountField = { type: "number", exclusiveMinimum: 0, maximum: 1000000000, description: "Valor em reais" };
const idField = { type: "string" };
const iofField = {
  type: "number", minimum: 0, maximum: 25,
  description: "IOF de compra internacional, em %, para assinatura cobrada em outra moeda. A previsão soma o IOF a cada cobrança. " +
    "Confira a alíquota em vigor (muda por decreto); não chute.",
};
const splitField = {
  type: "array", items: { type: "string", minLength: 1, maxLength: 80 }, maxItems: 20,
  description: "Pessoas com quem a assinatura é dividida, em partes iguais (você fica com os centavos que sobram). " +
    "A cada pagamento, a parte de cada uma vira \"a receber\". Só despesa fixa. Exige a versão 1.19 do app.",
};

export const readOnlyMore = new Set(["get_recurring", "get_budgets", "get_goals"]);

const foreignField = {
  type: "object", additionalProperties: false, required: ["amount", "rate"],
  description:
    "Receita paga em outra moeda (salário em dólar): o app calcula quanto chega em reais. Cotação e taxa são estimativas da pessoa e " +
    "podem mudar a qualquer momento; o valor real entra ao confirmar o recebimento (pay_recurring com amount). Sem amount em reais no pedido.",
  properties: {
    currency: { type: "string", enum: ["USD", "EUR", "GBP"], description: "Padrão USD" },
    amount: { type: "number", exclusiveMinimum: 0, maximum: 10000000, description: "Valor na moeda de fora" },
    rate: { type: "number", exclusiveMinimum: 0, maximum: 1000, description: "Reais por unidade da moeda (estimativa)" },
    fee: { type: "number", minimum: 0, maximum: 100, description: "Taxa atual da conversão (padrão 0)" },
    fee_kind: { type: "string", enum: ["percent", "per_unit"], description: "percent: % do valor; per_unit: reais descontados por unidade (spread). Pergunte se não estiver claro" },
    then_fee: { type: "number", minimum: 0, maximum: 100, description: "Taxa que passa a valer depois" },
    then_after: { type: "integer", minimum: 1, maximum: 600, description: "Depois de quantos recebimentos, a partir de agora, then_fee passa a valer" },
    keep: { type: "number", minimum: 0, maximum: 10000000, description: "Quanto fica na moeda de fora (conta em dólar) e não vira reais" },
    via: { type: "string", maxLength: 20, description: "Como recebe: ACH, wire… Só para lembrar" },
  },
};
const nextOnlyField = {
  type: ["object", "null"], additionalProperties: false,
  description: "Muda só a próxima ocorrência (dia e/ou valor em reais), sem mexer na regra; as seguintes continuam iguais. null desfaz.",
  properties: { date: dateField, amount: amountField },
};

export const moreActions: (ToolDefinition & { destructive?: boolean })[] = [
  {
    name: "get_recurring",
    title: "Recorrentes e assinaturas",
    description: "Lista contas fixas, assinaturas e parcelamentos ativos com a próxima ocorrência, para pagar, pular ou corrigir, " +
      "e month: tudo o que entra e sai no mês pelas recorrentes (pago, atrasado e previsto), com o dia da cobrança e cash_on, " +
      "o dia em que pesa no caixa (no cartão, o vencimento da fatura).",
    inputSchema: {
      type: "object",
      properties: { month: { type: "string", pattern: "^\\d{4}-\\d{2}$", description: "Mês da visão (AAAA-MM). Padrão: o atual" } },
      additionalProperties: false,
    },
  },
  {
    name: "pay_recurring",
    title: "Efetivar recorrente",
    description:
      "Marca a próxima ocorrência de uma recorrente como paga/recebida e cria o lançamento, como o botão Efetivar do app. " +
      "Informe amount quando o valor real foi diferente do previsto (ex.: conta de luz). Não duplica: a previsão deixa de ficar em aberto. " +
      "Se a ocorrência já está lançada (à mão, ou confirmada do banco antes), informe transaction_id: a recorrente avança ligada a esse " +
      "lançamento, sem lançar de novo.",
    inputSchema: {
      type: "object",
      properties: {
        id: idField,
        amount: amountField,
        transaction_id: { ...idField, description: "Lançamento que já é esta ocorrência (nada é lançado de novo)" },
        date: { ...dateField, description: "Data da ocorrência esperada (confirmação); padrão: a próxima" },
      },
      required: ["id"],
      additionalProperties: false,
    },
  },
  {
    name: "skip_recurring",
    title: "Pular ocorrência",
    description: "Pula a próxima ocorrência de uma recorrente sem lançar nada (parcelamentos não podem ser pulados).",
    inputSchema: {
      type: "object",
      properties: { id: idField, date: dateField },
      required: ["id"],
      additionalProperties: false,
    },
  },
  {
    name: "add_recurring",
    title: "Nova recorrente",
    description: "Cadastra conta fixa, assinatura, salário ou parcelamento que se repete.",
    inputSchema: {
      type: "object",
      properties: {
        name: { type: "string", minLength: 1, maxLength: 80 },
        type: { type: "string", enum: ["expense", "income"] },
        amount: amountField,
        account_id: idField,
        category_id: idField,
        frequency: { type: "string", enum: ["daily", "weekly", "monthly", "yearly"], description: "Padrão monthly" },
        every: { type: "integer", minimum: 1, maximum: 12, description: "A cada N períodos; padrão 1" },
        first_date: { ...dateField, description: "Primeira cobrança" },
        end_date: { ...dateField, description: "Última cobrança (parcelamentos)" },
        kind: { type: "string", enum: ["subscription", "installment"], description: "Padrão subscription (fixa)" },
        iof_percent: iofField,
        split_with: splitField,
        foreign: foreignField,
      },
      required: ["name", "type", "account_id", "category_id", "first_date"],
      additionalProperties: false,
    },
  },
  {
    name: "update_recurring",
    title: "Alterar recorrente",
    description:
      "Muda nome, valor, conta, categoria, próxima data, data final (null: sem fim), frequência, tipo (fixa ou parcelamento), " +
      "observação e lembrete de uma recorrente.",
    destructive: true,
    inputSchema: {
      type: "object",
      properties: {
        id: idField,
        name: { type: "string", minLength: 1, maxLength: 80 },
        amount: amountField,
        account_id: idField,
        category_id: idField,
        next_date: dateField,
        end_date: { type: ["string", "null"], description: "AAAA-MM-DD ou null" },
        frequency: { type: "string", enum: ["daily", "weekly", "monthly", "yearly"] },
        every: { type: "integer", minimum: 1, maximum: 12 },
        kind: { type: "string", enum: ["subscription", "installment"] },
        notes: { type: "string", maxLength: 200 },
        reminder_enabled: { type: "boolean" },
        reminder_time: { type: "string", pattern: "^\\d{2}:\\d{2}$" },
        iof_percent: { ...iofField, type: ["number", "null"], description: iofField.description + " null ou 0 tira." },
        split_with: { ...splitField, type: ["array", "null"], description: splitField.description + " Lista vazia ou null tira." },
        foreign: { ...foreignField, type: ["object", "null"], description: foreignField.description + " Informe o objeto inteiro; null volta a ser em reais." },
        next_only: nextOnlyField,
      },
      required: ["id"],
      additionalProperties: false,
    },
  },
  {
    name: "delete_recurring",
    title: "Excluir recorrente",
    description: "Exclui uma recorrente e o histórico dela. Lançamentos já registrados não mudam.",
    destructive: true,
    inputSchema: { type: "object", properties: { id: idField }, required: ["id"], additionalProperties: false },
  },
  {
    name: "settle_transaction",
    title: "Marcar como pago",
    description: "Marca um lançamento pendente/previsto como pago ou recebido (o saldo passa a contar).",
    inputSchema: { type: "object", properties: { id: idField }, required: ["id"], additionalProperties: false },
  },
  {
    name: "get_budgets",
    title: "Orçamentos",
    description: "Orçamentos por categoria com quanto já foi gasto no período e quanto resta.",
    inputSchema: { type: "object", properties: {}, additionalProperties: false },
  },
  {
    name: "set_budget",
    title: "Definir orçamento",
    description:
      "Cria ou altera o limite de gasto de uma categoria de despesa (mensal ou semanal). full_period true: o limite vale cheio " +
      "no período atual, contando desde o 1º dia; false: conta só a partir de hoje, com limite proporcional (padrão do app para " +
      "orçamento novo no meio do mês).",
    inputSchema: {
      type: "object",
      properties: {
        category_id: idField,
        amount: amountField,
        period: { type: "string", enum: ["monthly", "weekly"], description: "Padrão monthly" },
        full_period: { type: "boolean" },
        subcategory: { type: "string", maxLength: 40, description: "Opcional: limite só para uma subcategoria (ex.: Delivery em Alimentação); conta também no da categoria" },
      },
      required: ["category_id", "amount"],
      additionalProperties: false,
    },
  },
  {
    name: "delete_budget",
    title: "Remover orçamento",
    description: "Remove um orçamento. Nenhum lançamento muda.",
    destructive: true,
    inputSchema: { type: "object", properties: { id: idField }, required: ["id"], additionalProperties: false },
  },
  {
    name: "add_category",
    title: "Nova categoria",
    description: "Cria uma categoria de despesa ou receita.",
    inputSchema: {
      type: "object",
      properties: {
        name: { type: "string", minLength: 1, maxLength: 40 },
        type: { type: "string", enum: ["expense", "income"] },
      },
      required: ["name", "type"],
      additionalProperties: false,
    },
  },
  {
    name: "rename_category",
    title: "Renomear categoria",
    description: "Muda o nome de uma categoria.",
    inputSchema: {
      type: "object",
      properties: { id: idField, name: { type: "string", minLength: 1, maxLength: 40 } },
      required: ["id", "name"],
      additionalProperties: false,
    },
  },
  {
    name: "get_goals",
    title: "Objetivos",
    description: "Objetivos de economia (reservas) com meta, valor guardado, investimentos ligados (configuração goalInvestments) e quanto falta.",
    inputSchema: { type: "object", properties: {}, additionalProperties: false },
  },
  {
    name: "move_goal",
    title: "Guardar ou retirar de objetivo",
    description:
      "Guarda dinheiro de uma conta num objetivo, ou retira de volta para a conta. Não é gasto nem receita. " +
      "move_money false: só muda o valor do objetivo, sem mexer em conta (reserva só contábil, o dinheiro nunca saiu da conta); " +
      "pergunte à pessoa quando não souber.",
    inputSchema: {
      type: "object",
      properties: {
        goal_id: idField,
        account_id: idField,
        amount: amountField,
        direction: { type: "string", enum: ["deposit", "withdraw"] },
        note: { type: "string", maxLength: 120 },
        move_money: { type: "boolean", description: "Padrão true (movimenta account_id)" },
      },
      required: ["goal_id", "amount", "direction"],
      additionalProperties: false,
    },
  },
  {
    name: "pay_card_invoice",
    title: "Pagar fatura",
    description:
      "Registra o pagamento da fatura de um cartão saindo de uma conta (é transferência, não gasto novo). " +
      "Como no banco, o valor abate primeiro da fatura mais antiga em aberto. Padrão: até a fatura fechada mais recente, " +
      "com o valor que falta dela e das anteriores. Para pagar até outra, informe closing_date (de get_card_invoices).",
    inputSchema: {
      type: "object",
      properties: {
        card_id: idField,
        from_account_id: idField,
        amount: amountField,
        invoice: { type: "string", enum: ["closed", "current"], description: "Padrão closed" },
        closing_date: { ...dateField, description: "Fechamento da fatura (AAAA-MM-DD), como em get_card_invoices; no lugar de invoice" },
        date: { ...dateField, description: "Quando foi pago (AAAA-MM-DD). Padrão: hoje." },
      },
      required: ["card_id", "from_account_id"],
      additionalProperties: false,
    },
  },
];

function only(args: Args, allowed: string[]) {
  const extra = Object.keys(args).filter((k) => !allowed.includes(k));
  if (extra.length) throw new ToolInputError(`Parâmetros não suportados: ${extra.join(", ")}.`);
}
function str(args: Args, key: string, max: number, required = true): string | undefined {
  const v = args[key];
  if (v === undefined && !required) return undefined;
  if (typeof v !== "string" || !v.trim() || v.length > max) throw new ToolInputError(`${key} é obrigatório (até ${max} caracteres).`);
  return v.trim();
}
function amountCents(args: Args, required = true): number | undefined {
  const v = args.amount;
  if (v === undefined && !required) return undefined;
  if (typeof v !== "number" || !isFinite(v) || v <= 0 || v > 1e9) throw new ToolInputError("amount deve ser um valor positivo em reais.");
  const c = Math.round(v * 100);
  if (Math.abs(c - v * 100) > 1e-6) throw new ToolInputError("amount aceita no máximo 2 casas decimais.");
  return c;
}
function dateArg(args: Args, key: string, required = false): string | undefined {
  const v = args[key];
  if (v === undefined) {
    if (required) throw new ToolInputError(`${key} é obrigatório (AAAA-MM-DD).`);
    return undefined;
  }
  if (!isCalendarDay(v)) {
    throw new ToolInputError(`${key} deve ser uma data que existe, no formato AAAA-MM-DD.`);
  }
  return v;
}
/// The people a recurring is split with, as the app stores them.
export function splitOf(r: Row): string[] {
  try {
    const v = JSON.parse(text(r.split_json) || "[]");
    return Array.isArray(v) ? v.map(String) : [];
  } catch {
    return [];
  }
}

/// People a subscription is split with, as the app checks them: names
/// trimmed, no repeats, 1 to 20; only a fixed expense; a part for everyone.
function splitArg(args: Args, type: string, kind: string, amountCents: number): string[] | undefined {
  const v = args.split_with;
  if (v === undefined || v === null) return undefined;
  if (!Array.isArray(v) || v.some((n) => typeof n !== "string" || n.length > 80)) {
    throw new ToolInputError("split_with deve ser uma lista de nomes.");
  }
  const names = [...new Set(v.map((n) => (n as string).trim()).filter(Boolean))];
  if (!names.length) return [];
  if (names.length > 20) throw new ToolInputError("split_with: de 1 a 20 pessoas.");
  if (type !== "expense" || kind === "installment") throw new ToolInputError("Só uma despesa fixa (não parcelamento) pode ser dividida.");
  if (Math.floor(amountCents / (names.length + 1)) === 0) throw new ToolInputError("O valor não dá para tantas pessoas.");
  return names;
}

/// The IOF of a purchase abroad, only for an expense; 0 or absent: none.
function iofArg(args: Args, type: string): number | undefined {
  const v = args.iof_percent;
  if (v === undefined || v === null) return undefined;
  if (typeof v !== "number" || !Number.isFinite(v) || v < 0 || v > 25) {
    throw new ToolInputError("iof_percent deve ser um número entre 0 e 25.");
  }
  if (v > 0 && type !== "expense") throw new ToolInputError("IOF só vale para despesa.");
  return v > 0 ? Math.round(v * 1000) / 1000 : undefined;
}

function enumArg<T extends string>(args: Args, key: string, values: T[], fallback: T): T {
  const v = args[key] ?? fallback;
  if (typeof v !== "string" || !values.includes(v as T)) throw new ToolInputError(`${key} deve ser: ${values.join(", ")}.`);
  return v as T;
}
const find = (rows: Row[], id: unknown) => rows.find((r) => text(r.id) === id);
function account(l: Ledger, id: string | undefined) {
  const a = find(l.accounts, id);
  if (!a) throw new ToolInputError("Conta não encontrada. Use get_accounts.");
  return a;
}
function category(l: Ledger, id: string | undefined, type?: string) {
  const c = find(l.categories, id);
  if (!c) throw new ToolInputError("Categoria não encontrada. Use get_categories.");
  if (type && text(c.type) && text(c.type) !== type) {
    throw new ToolInputError(`A categoria ${text(c.name)} é de ${text(c.type) === "income" ? "receita" : "despesa"}.`);
  }
  return c;
}
function recurring(l: Ledger, id: string | undefined) {
  const r = find(l.recurring, id);
  if (!r) throw new ToolInputError("Recorrente não encontrada. Use get_recurring.");
  return r;
}
const pending = (id: string, what: string) => ({
  request_id: id,
  status: "pendente",
  message: `Pedido enviado ao Nexo (${what}). O celular ou o PC grava sozinho, mesmo com o app fechado (em segundos com o aviso do servidor, ou na checagem de 15 em 15 min); confira com get_request_status.`,
});
/// The pay in another currency as the app keeps it: then_at is the count of
/// receipts (since the recurring began) at which the fee changes.
function foreignArg(args: Args, type: string, done: number): Foreign | undefined {
  const f = args.foreign as Args | undefined;
  if (f === undefined) return undefined;
  if (!f || typeof f !== "object" || Array.isArray(f)) throw new ToolInputError("foreign deve ser um objeto.");
  if (type !== "income") throw new ToolInputError("foreign só vale para receita.");
  only(f, ["currency", "amount", "rate", "fee", "fee_kind", "then_fee", "then_after", "keep", "via"]);
  const n = (key: string, min: number, max: number, required: boolean): number | undefined => {
    const v = f[key];
    if (v === undefined && !required) return undefined;
    if (typeof v !== "number" || !Number.isFinite(v) || v < min || v > max) throw new ToolInputError(`foreign.${key} deve ser um número entre ${min} e ${max}.`);
    return v;
  };
  const currency = f.currency ?? "USD";
  if (!["USD", "EUR", "GBP"].includes(currency as string)) throw new ToolInputError("foreign.currency deve ser USD, EUR ou GBP.");
  const kind = f.fee_kind ?? "percent";
  if (kind !== "percent" && kind !== "per_unit") throw new ToolInputError("foreign.fee_kind deve ser percent ou per_unit.");
  const then = n("then_fee", 0, 100, false), after = n("then_after", 1, 600, false);
  if ((then === undefined) !== (after === undefined)) throw new ToolInputError("foreign: then_fee e then_after vão juntos.");
  if (after !== undefined && !Number.isInteger(after)) throw new ToolInputError("foreign.then_after deve ser inteiro.");
  const keep = n("keep", 0, 10000000, false) ?? 0;
  if (keep >= (f.amount as number)) throw new ToolInputError("foreign.keep deve ser menor que amount.");
  if (f.via !== undefined && (typeof f.via !== "string" || f.via.trim().length > 20)) throw new ToolInputError("foreign.via: até 20 letras.");
  const out: Foreign = {
    currency: currency as string, amount: n("amount", 0.01, 10000000, true)!, rate: n("rate", 0.0001, 1000, true)!,
    fee: n("fee", 0, 100, false) ?? 0, fee_kind: kind,
    ...(then === undefined ? {} : { then_fee: then, then_at: done + after! }),
    ...(keep > 0 ? { keep } : {}), ...(f.via ? { via: (f.via as string).trim() } : {}),
  };
  if (foreignNet(out, done) <= 0 || foreignNet(out, done + 600) <= 0) throw new ToolInputError("foreign: a taxa consome todo o valor.");
  return out;
}

function foreignView(r: Row) {
  const f = foreignOf(r);
  if (!f) return undefined;
  const done = num(r.paid_payments);
  return {
    currency: f.currency, amount: f.amount, rate: f.rate, fee: f.fee, fee_kind: f.fee_kind,
    then_fee: f.then_fee, then_after: f.then_at === undefined ? undefined : Math.max(0, f.then_at - done),
    keep: f.keep || undefined, via: f.via || undefined,
    arrives_next: money(foreignNet(f, done)),
  };
}

const unit: Record<string, string> = { daily: "days", weekly: "weeks", monthly: "months", yearly: "years" };
const unitLabel: Record<string, string> = { days: "dia(s)", weeks: "semana(s)", months: "mês(es)", years: "ano(s)" };

function nextOf(r: Row): string {
  return day(text(r.next_date));
}

/// Period of a budget now; created mid-period it counts from its creation
/// day with a proportional limit (same rule as the app's budgetWindow).
function budgetWindow(b: Row, today: string, weekStart = "monday"): { from: string; to: string; limitCents: number; partial: boolean } {
  const [y, m, d] = today.split("-").map(Number);
  let from: string, to: string;
  if (text(b.period) === "weekly") {
    // Same as the app: the shared week start (Monday by default).
    const now = new Date(Date.UTC(y, m - 1, d));
    const start = new Date(now);
    const offset = weekStart === "monday" ? (now.getUTCDay() + 6) % 7 : now.getUTCDay();
    start.setUTCDate(now.getUTCDate() - offset);
    const end = new Date(start);
    end.setUTCDate(start.getUTCDate() + 7);
    from = start.toISOString().slice(0, 10);
    to = end.toISOString().slice(0, 10);
  } else {
    from = `${y}-${String(m).padStart(2, "0")}-01`;
    const next = new Date(Date.UTC(y, m, 1));
    to = next.toISOString().slice(0, 10);
  }
  const full = cents(num(b.amount));
  const created = day(text(b.created_at));
  if (!created || created <= from || created >= to) return { from, to, limitCents: full, partial: false };
  const span = (a: string, z: string) => (Date.parse(`${z}T00:00:00Z`) - Date.parse(`${a}T00:00:00Z`)) / 86400000;
  return { from: created, to, limitCents: Math.round(full * span(created, to) / span(from, to)), partial: true };
}

function budgetSpentCents(l: Ledger, b: Row, today: string, weekStart: string): number {
  const { from, to } = budgetWindow(b, today, weekStart);
  const metas = metadataIndex(l);
  let total = 0;
  for (const tx of l.transactions) {
    if (tx.type !== "expense" || text(tx.category_id) !== text(b.category_id)) continue;
    const date = day(text(tx.date));
    if (date < from || date >= to) continue;
    const m = meta(metas.get(text(tx.id)));
    // A subcategory's budget counts only its entries.
    if (text(b.subcategory) && m.subcategory !== text(b.subcategory)) continue;
    if (isNeutral(tx, m)) continue;
    if (currencyOf(l, tx) !== l.mainCurrency) continue;
    total += cents(num(tx.amount));
  }
  return total;
}

/// Same as the app's BudgetRule: base, plus a share of the profit; a loss
/// never lowers the base.
function budgetRule(l: Ledger, b: Row, today: string, weekStart: string, spent: number) {
  const rules = (sharedSettings(l).budgetRules ?? {}) as Record<string, Record<string, unknown>>;
  const rule = rules[text(b.category_id)];
  if (!rule) return undefined;
  const { from, to } = budgetWindow(b, today, weekStart);
  const metas = metadataIndex(l);
  let earned = 0;
  for (const tx of l.transactions) {
    if (tx.type !== "income" || text(tx.category_id) !== text(rule.income_category_id)) continue;
    const date = day(text(tx.date));
    if (date < from || date >= to || isNeutral(tx, meta(metas.get(text(tx.id))))) continue;
    if (currencyOf(l, tx) !== l.mainCurrency) continue;
    earned += cents(num(tx.amount));
  }
  const base = cents(num(rule.base)), profit = earned - spent;
  const limit = base + (profit > 0 ? Math.round(profit * num(rule.percent) / 100) : 0);
  return { base, percent: num(rule.percent), earned, profit, limit };
}

/// What the recurring expenses still running cost in an average month.
function monthlyFixedCents(l: Ledger, today: string): number {
  let total = 0;
  for (const r of l.recurring) {
    const every = num(r.freq_val);
    if (r.payment_type === "income" || every <= 0) continue;
    if (typeof r.end_date === "string" && day(r.end_date) < today) continue;
    const amount = cents(num(r.amount));
    const unit = text(r.freq_unit);
    total += unit === "days" ? amount * 365 / 12 / every : unit === "weeks" ? amount * 52 / 12 / every :
      unit === "years" ? amount / 12 / every : amount / every;
  }
  return Math.round(total);
}

export async function callMoreAction(name: string, rawArgs: unknown, l: Ledger, today: string,
  enqueue: Enqueue): Promise<Record<string, unknown> | null> {
  const args = (rawArgs ?? {}) as Args;
  if (typeof args !== "object" || Array.isArray(args)) throw new ToolInputError("Argumentos inválidos.");
  switch (name) {
    case "get_recurring": {
      only(args, ["month"]);
      const month = args.month === undefined ? today.slice(0, 7) : str(args, "month", 7);
      if (!/^\d{4}-(0[1-9]|1[0-2])$/.test(month)) throw new ToolInputError("month é AAAA-MM.");
      const items = recurringMonth(l, month, today);
      // Only the main currency adds up; the others show in their own.
      const total = (type: string) => items
        .filter((i) => (i.recurring.payment_type === "income" ? "income" : "expense") === type &&
          (text(i.account?.currency) || l.mainCurrency) === l.mainCurrency)
        .reduce((s, i) => s + i.cents, 0);
      const income = total("income"), expense = total("expense");
      return {
        month: {
          month, income: money(income), expense: money(expense), left: money(income - expense),
          items: items.map((i) => ({
            id: text(i.recurring.id), name: text(i.recurring.name), type: text(i.recurring.payment_type) || "expense",
            account: text(i.account?.name), on_card: i.account?.type === "credit" || undefined,
            date: i.date, cash_on: i.cashOn, amount: money(i.cents),
            currency: (text(i.account?.currency) || l.mainCurrency) === l.mainCurrency ? undefined : text(i.account?.currency),
            state: { paid: i.recurring.payment_type === "income" ? "recebida" : "paga", late: "atrasada", planned: "prevista" }[i.state],
          })),
        },
        recurring: (l.recurring ?? [])
          .filter((r) => !r.end_date || nextOf(r) <= day(text(r.end_date)))
          .map((r) => ({
            id: text(r.id),
            name: text(r.name),
            type: text(r.payment_type) || "expense",
            amount: money(cents(num(r.amount))),
            next_date: nextOf(r),
            overdue: nextOf(r) < today,
            every: `${num(r.freq_val) || 1} ${unitLabel[text(r.freq_unit)] ?? text(r.freq_unit)}`,
            kind: text(r.recurring_type) === "installment" ? "parcelamento" : "fixa/assinatura",
            iof_percent: num(r.iof_percent) > 0 ? num(r.iof_percent) : undefined,
            split_with: splitOf(r).length ? splitOf(r) : undefined,
            foreign: foreignView(r),
            next_only: nextOnly(r) ? { date: nextOnly(r)!.date, amount: nextOnly(r)!.cents === undefined ? undefined : money(nextOnly(r)!.cents!) } : undefined,
            account: text(find(l.accounts, r.account_id)?.name),
            account_id: text(r.account_id),
            category: text(find(l.categories, r.category_id)?.name),
            category_id: text(r.category_id),
            end_date: r.end_date ? day(text(r.end_date)) : undefined,
          }))
          .sort((a, b) => a.next_date.localeCompare(b.next_date)),
        note: "Ocorrências futuras são previsões: só viram lançamento ao efetivar (pay_recurring).",
      };
    }
    case "pay_recurring":
    case "skip_recurring": {
      only(args, name === "pay_recurring" ? ["id", "amount", "date", "transaction_id"] : ["id", "date"]);
      const r = recurring(l, str(args, "id", 256));
      const expected = dateArg(args, "date");
      if (expected && expected !== nextOf(r)) {
        throw new ToolInputError(`A próxima ocorrência de ${text(r.name)} é em ${nextOf(r)}.`);
      }
      if (name === "skip_recurring" && text(r.recurring_type) === "installment") {
        throw new ToolInputError("Parcelamentos não podem ser pulados: a parcela continua devida.");
      }
      const body: Args = { id: text(r.id), expected_date: nextOf(r) };
      if (name === "pay_recurring" && args.transaction_id !== undefined) {
        if (args.amount !== undefined) throw new ToolInputError("Com transaction_id o valor é o do lançamento: tire amount.");
        const t = l.transactions.find((x) => text(x.id) === args.transaction_id);
        if (!t) throw new ToolInputError("Lançamento não encontrado. Use list_transactions.");
        if (text(t.type) !== (text(r.payment_type) || "expense")) {
          throw new ToolInputError("O lançamento é de outro tipo (receita ou despesa) que a recorrente.");
        }
        const q = await enqueue("recurring.link", { ...body, transaction_id: text(t.id) });
        return pending(q.id, "Recorrente ligada ao lançamento");
      }
      if (name === "pay_recurring") {
        const c = amountCents(args, false);
        if (c !== undefined) body.amount_cents = c;
      }
      const q = await enqueue(name === "pay_recurring" ? "recurring.pay" : "recurring.skip", body);
      return pending(q.id, name === "pay_recurring" ? "Efetivação" : "Pulo da ocorrência");
    }
    case "add_recurring": {
      only(args, ["name", "type", "amount", "account_id", "category_id", "frequency", "every", "first_date", "end_date", "kind",
        "iof_percent", "split_with", "foreign"]);
      const type = enumArg(args, "type", ["expense", "income"], "expense");
      const a = account(l, str(args, "account_id", 256));
      category(l, str(args, "category_id", 256), type);
      const every = args.every ?? 1;
      if (typeof every !== "number" || !Number.isInteger(every) || every < 1 || every > 12) {
        throw new ToolInputError("every deve ser um inteiro entre 1 e 12.");
      }
      const first = dateArg(args, "first_date", true)!;
      const end = dateArg(args, "end_date");
      if (end && end < first) throw new ToolInputError("end_date deve ser depois de first_date.");
      const kind = enumArg(args, "kind", ["subscription", "installment"], "subscription");
      if (kind === "installment" && !end) throw new ToolInputError("Parcelamento precisa de end_date.");
      const foreign = foreignArg(args, type, 0);
      if (foreign && args.amount !== undefined) throw new ToolInputError("Com foreign o valor em reais é calculado: tire amount.");
      const total = foreign ? foreignNet(foreign, 0) : amountCents(args)!;
      const split = splitArg(args, type, kind, total);
      const q = await enqueue("recurring.add", {
        name: str(args, "name", 80), type, amount_cents: total, account_id: text(a.id),
        category_id: args.category_id, freq_unit: unit[enumArg(args, "frequency", ["daily", "weekly", "monthly", "yearly"], "monthly")],
        freq_val: every, first_date: first, end_date: end ?? null, kind,
        ...(iofArg(args, type) ? { iof_percent: iofArg(args, type) } : {}),
        ...(split?.length ? { split_with: split } : {}),
        ...(foreign ? { foreign } : {}),
      });
      return pending(q.id, "Nova recorrente");
    }
    case "update_recurring": {
      only(args, ["id", "name", "amount", "account_id", "category_id", "next_date", "end_date", "frequency", "every", "kind",
        "notes", "reminder_enabled", "reminder_time", "iof_percent", "split_with", "foreign", "next_only"]);
      const r = recurring(l, str(args, "id", 256));
      const extended = ["frequency", "every", "kind", "notes", "reminder_enabled", "reminder_time", "iof_percent", "split_with", "foreign",
        "next_only"]
        .some((k) => args[k] !== undefined) || args.end_date === null;
      if (extended) {
        const body: Args = { id: text(r.id) };
        const nm = str(args, "name", 80, false);
        if (nm) body.name = nm;
        const c = amountCents(args, false);
        if (c !== undefined) body.amount_cents = c;
        if (args.account_id !== undefined) body.account_id = text(account(l, str(args, "account_id", 256)).id);
        if (args.category_id !== undefined) {
          category(l, str(args, "category_id", 256), text(r.payment_type) || "expense");
          body.category_id = args.category_id;
        }
        const nd = dateArg(args, "next_date");
        if (nd) body.next_date = nd;
        if (args.end_date !== undefined) body.end_date = args.end_date === null ? null : dateArg(args, "end_date");
        if (args.frequency !== undefined) body.freq_unit = unit[enumArg(args, "frequency", ["daily", "weekly", "monthly", "yearly"], "monthly")];
        if (args.every !== undefined) {
          if (typeof args.every !== "number" || !Number.isInteger(args.every) || args.every < 1 || args.every > 12) {
            throw new ToolInputError("every deve ser um inteiro entre 1 e 12.");
          }
          body.freq_val = args.every;
        }
        if (args.kind !== undefined) body.kind = enumArg(args, "kind", ["subscription", "installment"], "subscription");
        const kind = body.kind ?? text(r.recurring_type);
        const end = args.end_date === undefined ? r.end_date : body.end_date;
        if (kind === "installment" && !end) throw new ToolInputError("Parcelamento precisa de end_date.");
        if (args.notes !== undefined) body.notes = typeof args.notes === "string" ? args.notes.slice(0, 200) : "";
        if (args.reminder_enabled !== undefined) {
          if (typeof args.reminder_enabled !== "boolean") throw new ToolInputError("reminder_enabled deve ser verdadeiro ou falso.");
          body.reminder_enabled = args.reminder_enabled;
        }
        if (args.reminder_time !== undefined) {
          if (typeof args.reminder_time !== "string" || !/^([01]\d|2[0-3]):[0-5]\d$/.test(args.reminder_time)) {
            throw new ToolInputError("reminder_time deve ser HH:mm.");
          }
          body.reminder_time = args.reminder_time;
        }
        if (args.iof_percent !== undefined) {
          body.iof_percent = args.iof_percent === null ? null : iofArg(args, text(r.payment_type) || "expense") ?? null;
        }
        if (args.split_with !== undefined) {
          body.split_with = splitArg(args, text(r.payment_type) || "expense", kind,
            (body.amount_cents as number | undefined) ?? cents(num(r.amount))) ?? [];
        }
        if (args.foreign !== undefined) {
          const f = args.foreign === null ? null : foreignArg(args, text(r.payment_type) || "expense", num(r.paid_payments));
          if (f && args.amount !== undefined) throw new ToolInputError("Com foreign o valor em reais é calculado: tire amount.");
          body.foreign = f;
        } else if (args.amount !== undefined && foreignOf(r)) {
          throw new ToolInputError("Esta receita é em outra moeda: mude foreign (valor, cotação ou taxa), ou só a próxima com next_only.");
        }
        if (args.next_only !== undefined) {
          const o = args.next_only as Args | null;
          if (o === null) body.next_only = null;
          else {
            if (typeof o !== "object" || Array.isArray(o)) throw new ToolInputError("next_only é um objeto com date e/ou amount, ou null.");
            only(o, ["date", "amount"]);
            const d = dateArg(o, "date"), c = amountCents(o, false);
            if (d === undefined && c === undefined) throw new ToolInputError("next_only: informe date, amount ou os dois.");
            body.next_only = { ...(d ? { date: d } : {}), ...(c === undefined ? {} : { amount_cents: c }) };
          }
        }
        return pending((await enqueue("recurring.edit", body)).id, "Alteração da recorrente");
      }
      if (args.amount !== undefined && foreignOf(r)) {
        throw new ToolInputError("Esta receita é em outra moeda: mude foreign (valor, cotação ou taxa), ou só a próxima com next_only.");
      }
      const change: Args = { id: text(r.id) };
      const nm = str(args, "name", 80, false);
      if (nm) change.name = nm;
      const c = amountCents(args, false);
      if (c !== undefined) change.amount_cents = c;
      if (args.account_id !== undefined) change.account_id = text(account(l, str(args, "account_id", 256)).id);
      if (args.category_id !== undefined) {
        category(l, str(args, "category_id", 256), text(r.payment_type) || "expense");
        change.category_id = args.category_id;
      }
      const nd = dateArg(args, "next_date");
      if (nd) change.next_date = nd;
      const ed = dateArg(args, "end_date");
      if (ed) change.end_date = ed;
      if (Object.keys(change).length === 1) throw new ToolInputError("Informe o que deve mudar.");
      const q = await enqueue("recurring.update", change);
      return pending(q.id, "Alteração da recorrente");
    }
    case "delete_recurring": {
      only(args, ["id"]);
      const r = recurring(l, str(args, "id", 256));
      return pending((await enqueue("recurring.delete", { id: text(r.id) })).id, "Exclusão da recorrente");
    }
    case "settle_transaction": {
      only(args, ["id"]);
      const id = str(args, "id", 256)!;
      const tx = find(l.transactions, id);
      if (!tx) throw new ToolInputError("Lançamento não encontrado.");
      if (meta(metadataIndex(l).get(id)).status !== "pending") {
        throw new ToolInputError("Este lançamento já está pago/recebido.");
      }
      return pending((await enqueue("transaction.settle", { id })).id, "Baixa do lançamento");
    }
    case "get_budgets": {
      only(args, []);
      const weekStart = String(sharedSettings(l).weekStart ?? "monday");
      return {
        budgets: (l.budgets ?? []).map((b) => {
          const spent = budgetSpentCents(l, b, today, weekStart);
          const window = budgetWindow(b, today, weekStart);
          const rule = budgetRule(l, b, today, weekStart, spent);
          const limit = rule?.limit ?? window.limitCents;
          return {
            id: text(b.id),
            category: (text(find(l.categories, b.category_id)?.name) || "Categoria") + (text(b.subcategory) ? ` › ${text(b.subcategory)}` : ""),
            category_id: text(b.category_id),
            subcategory: text(b.subcategory) || undefined,
            period: text(b.period) === "weekly" ? "semanal" : "mensal",
            limit: money(limit),
            spent: money(spent),
            remaining: money(limit - spent),
            used_percent: limit > 0 ? Math.round((spent / limit) * 100) : null,
            counts_from: window.partial ? window.from : undefined,
            full_limit: window.partial ? money(cents(num(b.amount))) : undefined,
            prorated: window.partial,
            variable_limit: rule && {
              base: money(rule.base), percent: rule.percent, earned: money(rule.earned), profit: money(rule.profit),
            },
            suggested: (() => {
              const s = suggestedLimitCents(l, text(b.category_id), today, text(b.subcategory));
              return s === null ? undefined : money(s);
            })(),
          };
        }),
        week_starts_on: weekStart === "sunday" ? "domingo" : "segunda",
        note: "Inclui gastos pendentes do período, como no app. Orçamento criado no meio do período conta desde a criação, com limite proporcional (counts_from, full_limit). Para valer cheio, use update_budget com full_period true. suggested é só uma sugestão de limite mensal: a mediana do gasto real dos 3 últimos meses fechados, arredondada para cima; nunca é aplicada sozinha.",
      };
    }
    case "set_budget": {
      only(args, ["category_id", "amount", "period", "full_period", "subcategory"]);
      const c = category(l, str(args, "category_id", 256), "expense");
      const body: Args = {
        category_id: text(c.id), amount_cents: amountCents(args),
        period: enumArg(args, "period", ["monthly", "weekly"], "monthly"),
      };
      const sub = str(args, "subcategory", 40, false)?.trim();
      if (sub) {
        // Only the newer request kind knows subcategories.
        if (args.full_period !== undefined && typeof args.full_period !== "boolean") throw new ToolInputError("full_period deve ser verdadeiro ou falso.");
        return pending((await enqueue("budget.save", { ...body, subcategory: sub,
          ...(args.full_period !== undefined ? { full_period: args.full_period } : {}) })).id, "Orçamento da subcategoria");
      }
      if (args.full_period !== undefined) {
        if (typeof args.full_period !== "boolean") throw new ToolInputError("full_period deve ser verdadeiro ou falso.");
        // Older apps do not know full_period: the newer request kind carries it.
        return pending((await enqueue("budget.save", { ...body, full_period: args.full_period })).id, "Orçamento");
      }
      const q = await enqueue("budget.set", body);
      return pending(q.id, "Orçamento");
    }
    case "delete_budget": {
      only(args, ["id"]);
      const id = str(args, "id", 256)!;
      if (!find(l.budgets ?? [], id)) throw new ToolInputError("Orçamento não encontrado. Use get_budgets.");
      return pending((await enqueue("budget.delete", { id })).id, "Remoção do orçamento");
    }
    case "add_category": {
      only(args, ["name", "type"]);
      const nm = str(args, "name", 40)!;
      const type = enumArg(args, "type", ["expense", "income"], "expense");
      if (l.categories.some((c) => text(c.name).toLowerCase() === nm.toLowerCase() && text(c.type) === type)) {
        throw new ToolInputError("Já existe uma categoria com esse nome.");
      }
      return pending((await enqueue("category.add", { name: nm, type })).id, "Nova categoria");
    }
    case "rename_category": {
      only(args, ["id", "name"]);
      const c = category(l, str(args, "id", 256));
      return pending((await enqueue("category.update", { id: text(c.id), name: str(args, "name", 40) })).id, "Renomeação");
    }
    case "get_goals": {
      only(args, []);
      const plan = sharedSettings(l).emergencyPlan as { goal_id?: string; months?: number; food_minimum?: number } | undefined;
      return {
        goals: (l.goals ?? []).map((g) => {
          const target = cents(num(g.target_amount)), saved = cents(num(g.current_amount));
          return {
            id: text(g.id),
            name: text(g.name),
            target: money(target),
            saved: money(saved),
            invested: goalInvested(l, text(g.id)) ? money(goalInvested(l, text(g.id))) : undefined,
            missing: money(Math.max(target - saved - goalInvested(l, text(g.id)), 0)),
            target_date: g.target_date ? day(text(g.target_date)) : undefined,
            completed: g.is_completed === 1 || g.is_completed === true,
            auto_target: plan?.goal_id === g.id ? {
              months: plan.months, food_minimum: plan.food_minimum, fixed_costs: money(monthlyFixedCents(l, today)),
            } : undefined,
            // Without these, a withdrawal made in the app looks like a lost deposit.
            movements: (l.contributions ?? [])
              .filter((c) => c.goal_id === g.id)
              .sort((a, b) => text(b.date).localeCompare(text(a.date)))
              .slice(0, 10)
              .map((c) => ({
                date: day(text(c.date)),
                kind: c.type === "withdrawal" ? "retirada" : "guardado",
                amount: money(cents(num(c.amount))),
                note: text(c.note) || undefined,
              })),
          };
        }),
      };
    }
    case "move_goal": {
      only(args, ["goal_id", "account_id", "amount", "direction", "note", "move_money"]);
      const g = find(l.goals ?? [], args.goal_id);
      if (!g) throw new ToolInputError("Objetivo não encontrado. Use get_goals.");
      if (args.move_money !== undefined && typeof args.move_money !== "boolean") {
        throw new ToolInputError("move_money deve ser verdadeiro ou falso.");
      }
      if (args.move_money === false) {
        const direction = enumArg(args, "direction", ["deposit", "withdraw"], "deposit");
        const c = amountCents(args)!;
        if (direction === "withdraw" && c > cents(num(g.current_amount))) {
          throw new ToolInputError("O valor supera o que o objetivo guarda.");
        }
        const q = await enqueue("goal.adjust", { goal_id: text(g.id), amount_cents: c, direction, note: str(args, "note", 120, false) ?? "" });
        return { ...pending(q.id, "Ajuste do objetivo"), note: "Só o objetivo muda; nenhuma conta é movimentada." };
      }
      const a = account(l, str(args, "account_id", 256));
      if (text(a.type) === "credit") throw new ToolInputError("Use uma conta, não um cartão de crédito.");
      const q = await enqueue("goal.move", {
        goal_id: text(g.id), account_id: text(a.id), amount_cents: amountCents(args),
        direction: enumArg(args, "direction", ["deposit", "withdraw"], "deposit"),
        note: str(args, "note", 120, false) ?? "",
      });
      return pending(q.id, "Movimentação do objetivo");
    }
    case "pay_card_invoice": {
      only(args, ["card_id", "from_account_id", "amount", "invoice", "closing_date", "date"]);
      const card = account(l, str(args, "card_id", 256));
      if (text(card.type) !== "credit") throw new ToolInputError("card_id deve ser um cartão de crédito.");
      const from = account(l, str(args, "from_account_id", 256));
      if (text(from.type) === "credit") throw new ToolInputError("Pague a partir de uma conta, não de outro cartão.");
      const body: Args = {
        card_id: text(card.id), from_account_id: text(from.id),
        invoice: enumArg(args, "invoice", ["closed", "current"], "closed"),
      };
      const closing = dateArg(args, "closing_date");
      if (closing !== undefined) {
        if (args.invoice !== undefined) throw new ToolInputError("Use invoice ou closing_date, não os dois.");
        const known = cardInvoices(l, today, text(card.id), false, { future: 14 }).cards[0]?.invoices ?? [];
        if (!known.some((i) => i.closing_date === closing)) {
          throw new ToolInputError(`Nenhuma fatura deste cartão fecha em ${closing}. Fechamentos: ${known.map((i) => i.closing_date).join(", ")}.`);
        }
        delete body.invoice;
        body.closing_date = closing;
      }
      const c = amountCents(args, false);
      if (c !== undefined) body.amount_cents = c;
      const paid = dateArg(args, "date");
      if (paid !== undefined) {
        if (paid > today) throw new ToolInputError("date não pode ser no futuro.");
        body.date = paid;
      }
      return pending((await enqueue("invoice.pay", body)).id, "Pagamento da fatura");
    }
    default:
      return null;
  }
}
