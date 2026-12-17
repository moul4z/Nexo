// Tools by task, not by table: the whole picture in one call, the check of
// what the person typed against the bank, and the comparison of ways to pay
// for something big. All of them only read.
import { cents, day, isCalendarDay, isNeutral, type Ledger, meta, metadataIndex, money, num, text } from "./finance.ts";
import { balanceCents, ToolInputError, type ToolDefinition } from "./tools.ts";
import { addMonths, cardInvoices, cycleFor, planned } from "./invoices.ts";
import { dailyAverage, projection, walk } from "./cash.ts";
import { recurringMonth } from "./recurring.ts";
import { sharedSettings } from "./settings.ts";
import { classValues, contributionSplit, goalInvested } from "./portfolio.ts";
import type { ActionDeps } from "./actions.ts";
import { companyWarnings, lenses, openCompanies, screen } from "./companies.ts";
import { compareOffer, type MarketRates, type Offer, openRates } from "./offers.ts";
import { feeKinds, findSavings } from "./savings.ts";
import { decodeWish, readWish, wishTotal } from "./wish.ts";

type Args = Record<string, unknown>;
const obj = (properties: Record<string, unknown>, required: string[] = []) => ({
  type: "object", properties, required, additionalProperties: false,
});
const positive = { type: "number", exclusiveMinimum: 0, maximum: 1000000000 };
const zeroUp = { type: "number", minimum: 0, maximum: 1000000000 };

/// Which card to use: the limit left, when a purchase made today is paid, and
/// the day from which it goes to the next invoice.
function cardDays(l: Ledger, id: string, today: string) {
  const card = l.accounts.find((a) => a.id === id)!;
  const limit = cents(num(card.credit_limit));
  const dayOf = (v: unknown) => typeof v === "number" ? v : null;
  const cycle = cycleFor(today, dayOf(card.statement_day), dayOf(card.due_day));
  return {
    limit: limit > 0 ? money(limit) : undefined,
    limit_left: limit > 0 ? money(limit + Math.min(0, balanceCents(l, id))) : undefined,
    ...(dayOf(card.statement_day) === null ? {} : {
      bought_today_is_paid_on: cycle.due ?? undefined, next_invoice_from: cycle.end,
    }),
  };
}

export const readOnlyTask = new Set(["get_overview", "check_balances", "compare_purchase", "get_yearly_revenue", "plan_contribution", "find_savings", "compare_fixed_income", "screen_companies"]);

export const taskActions: (ToolDefinition & { destructive?: boolean })[] = [
  {
    name: "get_overview", title: "Panorama",
    description:
      "Tudo o que importa agora, numa chamada: saldo de cada conta, quanto falta pagar em cada cartão, o mês das recorrentes " +
      "(entra, sai, sobra), o que vence nos próximos 7 dias, o menor saldo previsto nos próximos 30 dias, objetivos, reserva de " +
      "emergência em meses, dívidas, dinheiro a receber, desejos no alvo ou com prazo perto, juros e tarifas pagos, data dos " +
      "dados do banco e pedidos na fila. Em cada cartão, limit_left, quando vence uma compra feita hoje e a partir de que dia ela cai na " +
      "próxima fatura: serve para escolher o cartão. Use no começo da conversa, no lugar de várias leituras.",
    inputSchema: obj({}),
  },
  {
    name: "check_balances", title: "Conferir com o banco",
    description:
      "A pessoa diz o saldo que vê no banco (e quanto falta pagar no cartão) e esta ferramenta diz o que não bate e por quê: " +
      "movimentos do banco sem lançamento, lançamentos que o banco não tem e o que sobra sem explicação, cada um com o que fazer. " +
      "Não grava nada: mostre a lista, peça um único sim e envie tudo com run_batch.",
    inputSchema: obj({
      accounts: {
        type: "array", minItems: 1, maxItems: 10,
        items: obj({
          account_id: { type: "string" },
          balance: { type: "number", minimum: -1000000000, maximum: 1000000000, description: "Saldo que a pessoa vê no banco. No cartão, o que falta pagar, positivo" },
        }, ["account_id", "balance"]),
      },
      from: { type: "string", pattern: "^\\d{4}-\\d{2}-\\d{2}$", description: "Início do período conferido. Padrão: 30 dias atrás" },
    }, ["accounts"]),
  },
  {
    name: "get_yearly_revenue", title: "Faturamento do ano (MEI)",
    description:
      "Quanto já entrou no ano e quanto ainda deve entrar pelas receitas recorrentes, comparado com o teto do MEI daquele ano " +
      "(R$ 81 mil em 2026, R$ 110 mil em 2027 e R$ 140 mil de 2028 em diante, proporcional aos meses no ano da abertura). Usa as " +
      "categorias, contas e abertura da configuração meiProfile; informe outras para mudar só esta consulta. Sem nenhuma, soma todas as receitas. Conta o valor lançado no Nexo, que já vem sem as taxas; para a declaração vale o valor bruto das notas. Só leitura.",
    inputSchema: obj({
      year: { type: "integer", minimum: 2000, maximum: 2100, description: "Padrão: o ano atual" },
      category_ids: { type: "array", maxItems: 30, items: { type: "string" } },
      account_ids: { type: "array", maxItems: 30, items: { type: "string" } },
      opened_on: { type: "string", pattern: "^\\d{4}-\\d{2}-\\d{2}$", description: "Abertura do MEI, se foi neste ano" },
      ceiling: { ...positive, description: "Outro teto anual, se a lei mudar" },
    }),
  },
  {
    name: "plan_contribution", title: "Dividir o aporte",
    description:
      "Divide um aporte pelas classes da carteira para chegar perto das % que a pessoa escolheu (configuração allocationTargets), só " +
      "comprando, sem vender. É conta com as metas dela, não recomendação: não indique ativo. Sem metas, pergunte as % e grave com " +
      "set_setting. Não grava nada.",
    inputSchema: obj({ amount: { ...positive, description: "Quanto vai investir, em reais" } }, ["amount"]),
  },
  {
    name: "find_savings", title: "Onde economizar",
    description:
      "Onde o dinheiro sai e poderia sair menos: contas fixas e assinaturas da maior para a menor (por mês e por ano, só a parte da " +
      "pessoa e com IOF), juros, IOF, tarifas e seguros do banco em 12 meses, categorias acima do costume (30 dias contra a média dos 90 " +
      "anteriores) e quanto custa converter o salário em outra moeda. Só números: aponte repetidas e sem uso e pergunte antes de encerrar.",
    inputSchema: obj({}),
  },
  {
    name: "screen_companies", title: "Filtrar empresas da bolsa",
    description:
      "Empresas brasileiras por números públicos: balanços da CVM (12 meses) e fechamento da B3. lens escolhe um critério conhecido: " +
      "graham (preço baixo com lucro constante), magic (fórmula mágica), dividends (Bazin) ou quality (lucrativas e pouco endividadas); " +
      "tickers traz só as que você pedir, com os mesmos números. Cada uma vem com warnings (lucro ou dividendo fora do comum, pouca " +
      "negociação). Isto é filtro, não recomendação: mostre critério, números, datas e warnings, nunca diga para comprar ou vender, e " +
      "lembre que um preço baixo costuma ter motivo. Não tem notícias: pesquise na web o que mudou na empresa, com fonte e data.",
    inputSchema: obj({
      lens: { type: "string", enum: Object.keys(lenses) },
      tickers: { type: "array", maxItems: 20, items: { type: "string", pattern: "^[A-Za-z][A-Za-z0-9]{3}\\d{0,2}$" } },
      min_traded: { type: "number", minimum: 0, maximum: 1e9, description: "Reais negociados por dia, no mínimo. Padrão 1000000; ignorado com tickers" },
      limit: { type: "integer", minimum: 1, maximum: 50, description: "Padrão 15" },
    }),
  },
  {
    name: "compare_fixed_income", title: "Comparar renda fixa",
    description:
      "CDB, LCI/LCA, CRI/CRA e Tesouro lado a lado para um valor e um prazo, já sem imposto, IOF e custódia, com o equivalente em % do " +
      "CDI de um CDB. As taxas do Tesouro Direto (Tesouro Transparente), o CDI e o IPCA (Banco Central) vêm sozinhos; as de banco entram em " +
      "offers, com as taxas que a pessoa viu ou que você achou na web (diga a fonte e a data). Supõe que os juros fiquem como estão. " +
      "É conta, não recomendação: mostre prazo, cobertura do FGC e resgate, e deixe a escolha com a pessoa. Não grava nada.",
    inputSchema: obj({
      amount: { ...positive, description: "Quanto vai aplicar, em reais" },
      months: { type: "integer", minimum: 1, maximum: 120, description: "Por quantos meses. Padrão 12" },
      any_day_only: { type: "boolean", description: "Só o que resgata a qualquer dia (reserva de emergência)" },
      offers: {
        type: "array", maxItems: 20,
        items: obj({
          kind: { type: "string", enum: ["cdb", "lci", "cri"], description: "cdb também vale para RDB e caixinha; lci para LCA; cri para CRA" },
          index: { type: "string", enum: ["cdi", "pre", "ipca"] },
          rate: { type: "number", exclusiveMinimum: 0, maximum: 300, description: "cdi: % do CDI (102). pre e ipca: % ao ano" },
          label: { type: "string", maxLength: 60, description: "Banco e produto" },
          maturity: { type: "string", pattern: "^\\d{4}-\\d{2}-\\d{2}$" }, daily_liquidity: { type: "boolean" },
        }, ["kind", "index", "rate"]),
      },
    }, ["amount"]),
  },
  {
    name: "compare_purchase", title: "Comparar formas de comprar",
    description:
      "Compara formas de pagar algo grande (moto, carro, eletrônico): à vista, parcelado, financiado (Price ou SAC) e consórcio. " +
      "Para cada uma: parcela, total pago, custo acima do preço, peso na renda e quanto sobra por mês pelas recorrentes. " +
      "running_costs soma o custo de ter o bem (seguro, combustível, IPVA, manutenção). Juros e taxas são os informados pela " +
      "pessoa ou pela proposta: nunca invente. Não grava nada e não é recomendação de crédito.",
    inputSchema: obj({
      price: { ...positive, description: "Preço à vista em reais" },
      options: {
        type: "array", minItems: 1, maxItems: 8,
        items: obj({
          kind: { type: "string", enum: ["cash", "installments", "financing", "consorcio"] },
          label: { type: "string", maxLength: 60 },
          down_payment: { ...zeroUp, description: "Entrada (ou lance)" },
          months: { type: "integer", minimum: 1, maximum: 480 },
          monthly_rate: { type: "number", minimum: 0, maximum: 30, description: "financing: juros ao mês em % (use o CET, se houver)" },
          system: { type: "string", enum: ["price", "sac"], description: "financing: padrão price" },
          total: { ...positive, description: "installments: total com juros, se for diferente do preço" },
          admin_fee_percent: { type: "number", minimum: 0, maximum: 100, description: "consorcio: taxa de administração total em % (some fundo de reserva e seguro)" },
        }, ["kind"]),
      },
      running_costs: obj({
        monthly: { ...zeroUp, description: "Custos por mês (combustível, seguro mensal, estacionamento)" },
        yearly: { ...zeroUp, description: "Custos por ano (IPVA, licenciamento, revisão, seguro anual)" },
      }),
    }, ["price", "options"]),
  },
];

const only = (args: Args, allowed: string[]) => {
  for (const k of Object.keys(args)) if (!allowed.includes(k)) throw new ToolInputError(`Argumento desconhecido: ${k}.`);
};
const number = (v: unknown, name: string, min: number, max: number): number => {
  if (typeof v !== "number" || !Number.isFinite(v) || v < min || v > max) {
    throw new ToolInputError(`${name} deve ser um número entre ${min} e ${max}.`);
  }
  return v;
};
const shift = (d: string, days: number) => new Date(Date.parse(`${d}T12:00:00Z`) + days * 86400000).toISOString().slice(0, 10);

/// Ceiling of the MEI in cents (Lei Complementar 238/2026; the value from
/// 2028 on depends on the federal budget). In the opening year it follows the
/// months, the opening one in full. MeiYear.ceilingOf in the app.
export function meiCeiling(year: number, opened?: string): number {
  const [yearly, month] = year <= 2026 ? [8100000, 675000] : year === 2027 ? [11000000, 916667] : [14000000, 1166667];
  const months = opened?.startsWith(`${year}-`) ? 13 - Number(opened.slice(5, 7)) : 12;
  return months === 12 ? yearly : month * months;
}

/// Equal installments of [value] at [rate] a month, in cents.
export function priceInstallment(value: number, rate: number, months: number): number {
  return Math.round(rate === 0 ? value / months : (value * rate) / (1 - (1 + rate) ** -months));
}

/// First, last and total of a financing, in cents.
export function financing(value: number, rate: number, months: number, system: string) {
  if (system === "sac") {
    const part = value / months;
    return {
      first: Math.round(part + value * rate), last: Math.round(part * (1 + rate)),
      total: Math.round(value + (rate * value * (months + 1)) / 2),
    };
  }
  const each = priceInstallment(value, rate, months);
  return { first: each, last: each, total: each * months };
}

/// What the recurring entries leave in a full month, and the day-to-day
/// spending of the last 28 days.
export function monthlyRoom(l: Ledger, today: string) {
  const month = addMonths(`${today.slice(0, 7)}-01`, 1, 1).slice(0, 7);
  let income = 0, expense = 0;
  for (const i of recurringMonth(l, month, today)) {
    if ((text(i.account?.currency) || l.mainCurrency) !== l.mainCurrency) continue;
    if (i.recurring.payment_type === "income") income += i.cents;
    else expense += i.cents;
  }
  const d = dailyAverage(l, today);
  const spending = Math.round((d.cash + [...d.cards.values()].reduce((s, v) => s + v, 0)) * 30);
  return { month, income, expense, spending, left: income - expense - spending };
}

/// How the person splits what is left of a month (setting leftoverPlan):
/// percent per goal, the rest is free. LeftoverPlan in the app.
export function leftoverView(l: Ledger, today: string) {
  const plan = (sharedSettings(l).leftoverPlan ?? {}) as Record<string, number>;
  const goals = (l.goals ?? []).filter((g) => g.is_completed !== 1 && num(plan[text(g.id)]) > 0);
  const room = monthlyRoom(l, today);
  const left = Math.max(0, room.left);
  const part = (p: number) => Math.round(left * p / 100);
  const planned = goals.reduce((s, g) => s + num(plan[text(g.id)]), 0);
  return {
    month: room.month, income: money(room.income), fixed_expenses: money(room.expense), day_to_day: money(room.spending),
    left: money(room.left),
    goals: goals.map((g) => {
      const percent = num(plan[text(g.id)]), amount = part(percent);
      const missing = cents(num(g.target_amount)) - cents(num(g.current_amount)) - goalInvested(l, text(g.id));
      const months = missing <= 0 ? 0 : amount > 0 ? Math.ceil(missing / amount) : null;
      return { id: text(g.id), name: text(g.name), percent, per_month: money(amount), missing: money(Math.max(0, missing)),
        months_to_target: months !== null && months <= 600 ? months : null };
    }),
    free_percent: 100 - planned, free: money(left - goals.reduce((s, g) => s + part(num(plan[text(g.id)])), 0)),
    set: goals.length > 0,
  };
}

/// The parts of the money get_overview did not have: the emergency fund in
/// months, debts, money to receive, wishes and bank charges. `Panorama` in
/// the app shows the same.
function moneyParts(l: Ledger, today: string) {
  const main = (r: Record<string, unknown>) => (text(r.currency) || l.mainCurrency) === l.mainCurrency;
  const plan = sharedSettings(l).emergencyPlan as { goal_id?: string; food_minimum?: number } | undefined;
  const reserve = (l.goals ?? []).find((g) => g.id === plan?.goal_id) ??
    (l.goals ?? []).find((g) => /reserva|emerg[eê]ncia/i.test(text(g.name)));
  const s = findSavings(l, today);
  const paid = new Map<string, number>();
  for (const p of l.loanPayments ?? []) paid.set(text(p.loan_id), (paid.get(text(p.loan_id)) ?? 0) + cents(num(p.amount)));
  const loans = (l.loans ?? []).filter((x) => x.is_settled !== 1 && main(x)).map((x) => ({
    id: text(x.id), name: text(x.name), left: Math.max(0, cents(num(x.principal)) - (paid.get(text(x.id)) ?? 0)),
  })).filter((x) => x.left > 0);
  const open = (l.lended ?? []).filter((x) => x.is_settled !== 1);
  const people = (type: string) => open.filter((x) => (text(x.type) === "borrowed") === (type === "borrowed"))
    .reduce((v, x) => v + cents(num(x.amount)), 0);
  const cost = s.fixed.reduce((v, f) => v + f.monthly, 0) + cents(num(plan?.food_minimum));
  const saved = reserve ? cents(num(reserve.current_amount)) + goalInvested(l, text(reserve.id)) : 0;
  const wishes = (l.wishlist ?? []).filter((w) => w.is_purchased !== 1).map((w) => {
    const r = readWish(decodeWish(w.research_json), cents(num(w.target_price)), today);
    return { id: text(w.id), name: text(w.name), state: r.state, best_now: r.best && money(wishTotal(r.best)), days_left: r.days_left };
  });
  return {
    emergency_fund: reserve
      ? { goal_id: text(reserve.id), saved: money(saved), target: money(cents(num(reserve.target_amount))), fixed_cost_per_month: money(cost),
        months_covered: cost > 0 ? Math.round(saved / cost * 10) / 10 : null }
      : null,
    debts: { loans: loans.map((x) => ({ ...x, left: money(x.left) })), owed_to_people: money(people("borrowed")),
      note: loans.length ? "left não soma juros futuros (get_loans)." : "Só o que está cadastrado no Nexo." },
    to_receive_from_people: money(people("lent")),
    wishes: { total: wishes.length, attention: wishes.filter((w) => w.state === "target" || (w.days_left !== undefined && w.days_left <= 7)) },
    bank_charges_last_12_months: money(Object.values(s.fees).reduce((v, c) => v + c, 0)),
  };
}

/// What one way to pay costs, in cents: PurchaseCost.of in the app;
/// test/fixtures/purchase_cases.json pins both.
export function optionCost(price: number, o: { kind: string; down?: number; months?: number; rate?: number; sac?: boolean; total?: number; adminFee?: number }) {
  if (o.kind === "cash") return { upfront: price, first: 0, last: 0, total: price, months: 0 };
  const down = o.down ?? 0, months = o.months ?? 1;
  if (o.kind === "financing") {
    const f = financing(price - down, (o.rate ?? 0) / 100, months, o.sac ? "sac" : "price");
    return { upfront: down, first: f.first, last: f.last, total: down + f.total, months };
  }
  const total = o.kind === "installments" ? o.total ?? price : Math.round(price * (1 + (o.adminFee ?? 0) / 100));
  const each = Math.round((total - down) / months);
  return { upfront: down, first: each, last: each, total, months };
}

export async function callTaskAction(name: string, args: Args, l: Ledger, today: string, deps: ActionDeps,
  reconcile: (args: Args) => Promise<Record<string, unknown>>,
  freshness: () => Promise<unknown>): Promise<Record<string, unknown> | null> {
  switch (name) {
    case "get_overview": {
      only(args, []);
      const until = shift(today, 30), week = shift(today, 7);
      const p = projection(l, today, until, null);
      const path = walk(p.start, p.items, today, until, 0);
      const m = recurringMonth(l, today.slice(0, 7), today)
        .filter((i) => (text(i.account?.currency) || l.mainCurrency) === l.mainCurrency);
      const sum = (f: (i: typeof m[number]) => boolean) => m.filter(f).reduce((s, i) => s + i.cents, 0);
      const income = (i: typeof m[number]) => i.recurring.payment_type === "income";
      const q = deps.queue ? await deps.queue() : null;
      return {
        today,
        accounts: l.accounts.filter((a) => a.type !== "credit").map((a) => ({
          id: text(a.id), name: text(a.name), balance: money(balanceCents(l, text(a.id))),
          currency: text(a.currency) === l.mainCurrency ? undefined : text(a.currency),
          outside_total: a.exclude_from_total === 1 || undefined,
        })),
        available: money(p.start),
        cards: cardInvoices(l, today).cards.map((c) => ({
          id: c.card_id, name: c.card, owed_now: c.owed_now, credit: c.credit, limit_used_percent: c.limit_used_percent,
          to_pay: c.invoices.filter((i) => i.remaining > 0)
            .map((i) => ({ closing_date: i.closing_date, due_date: i.due_date, amount: i.remaining, status: i.status })),
          ...cardDays(l, c.card_id, today),
        })),
        recurring_this_month: {
          income: money(sum(income)), expense: money(sum((i) => !income(i))),
          left: money(sum(income) - sum((i) => !income(i))),
          still_to_pay: money(sum((i) => !income(i) && i.state !== "paid")),
          still_to_receive: money(sum((i) => income(i) && i.state !== "paid")),
          late: m.filter((i) => i.state === "late").map((i) => ({ id: text(i.recurring.id), name: text(i.recurring.name), date: i.date })),
        },
        next_7_days: path.timeline.filter((t) => String(t.date) <= week),
        next_30_days: { ending_cash: money(path.end), lowest_point: { balance: money(path.lowest), date: path.lowestDate } },
        goals: (l.goals ?? []).filter((g) => g.is_completed !== 1).map((g) => ({
          id: text(g.id), name: text(g.name), saved: money(cents(num(g.current_amount))), target: money(cents(num(g.target_amount))),
          invested: goalInvested(l, text(g.id)) ? money(goalInvested(l, text(g.id))) : undefined,
        })),
        leftover_plan: leftoverView(l, today),
        ...moneyParts(l, today),
        bank_data: await freshness(),
        queue: q ? { pending: q.pending, waiting_for_app_update: Number(q.waiting_for_update ?? 0) > 0 || undefined } : undefined,
        note: "next_30_days usa recorrentes, pendentes e faturas, sem o gasto do dia a dia (get_cash_projection com daily_spending inclui). " +
          "Recorrente prevista não é dinheiro em conta.",
      };
    }
    case "screen_companies": {
      only(args, ["lens", "tickers", "min_traded", "limit"]);
      if (args.lens !== undefined && (typeof args.lens !== "string" || !Object.hasOwn(lenses, args.lens))) {
        throw new ToolInputError(`lens deve ser ${Object.keys(lenses).join(", ")}.`);
      }
      const limit = args.limit === undefined ? 15 : number(args.limit, "limit", 1, 50);
      if (!Number.isInteger(limit)) throw new ToolInputError("limit deve ser um número inteiro.");
      const least = args.min_traded === undefined ? 1e6 : number(args.min_traded, "min_traded", 0, 1e9);
      const asked = args.tickers;
      if (asked !== undefined && (!Array.isArray(asked) || !asked.length || asked.length > 20 ||
        asked.some((t) => typeof t !== "string" || !/^[A-Za-z][A-Za-z0-9]{3}\d{0,2}$/.test(t)))) {
        throw new ToolInputError("tickers: de 1 a 20 códigos, como BBAS3.");
      }
      if (asked && args.lens) throw new ToolInputError("Escolha lens ou tickers, não os dois.");
      let market;
      try {
        market = await (deps.openCompanies ?? openCompanies)(today);
      } catch {
        throw new ToolInputError("Os balanços ou os preços da B3 não vieram agora. Tente de novo em alguns minutos.");
      }
      const roots = asked ? new Set((asked as string[]).map((t) => t.slice(0, 4).toUpperCase())) : null;
      const found = roots ? market.readings.filter((r) => roots.has(r.company.root)) : screen(market.readings, args.lens as string ?? null, least);
      const pct = (v: number | null) => v === null ? null : Math.round(v * 1000) / 10;
      const two = (v: number | null) => v === null ? null : Math.round(v * 100) / 100;
      const mine = new Set(l.investments.filter((i) => i.archived !== 1 && text(i.ticker)).map((i) => text(i.ticker).slice(0, 4)));
      return {
        criterion: args.lens ? lenses[args.lens as string] : undefined, found: found.length, prices_of: market.day, sheets_read_on: market.built,
        companies: found.slice(0, asked ? 20 : limit).map((r) => ({
          ticker: r.ticker, name: r.company.name, sector: r.company.sector, price: r.price, traded_that_day: Math.round(r.traded),
          market_value_millions: Math.round(r.value / 1000), price_to_earnings: two(r.pl), price_to_book: two(r.pvp),
          return_on_equity_percent: pct(r.roe), net_margin_percent: pct(r.margin), net_debt_to_operating_profit: two(r.debt_ebit),
          dividends_paid_12_months_percent: pct(r.dividend_yield), revenue_growth_a_year_percent: pct(r.growth),
          years_with_profit: `${r.good_years} de ${r.told_years}`, balance_sheet_of: r.company.day,
          in_portfolio: mine.has(r.company.root) || undefined, warnings: companyWarnings(r, today),
        })),
        not_found: roots ? [...roots].filter((x) => !found.some((r) => r.company.root === x)) : undefined,
        note: "Fontes: CVM (DFP e ITR) e B3. P/L e margem usam o lucro de 12 meses dos controladores; dividendos são os pagos no caixa. Filtro por critérios conhecidos, não recomendação.",
      };
    }
    case "compare_fixed_income": {
      only(args, ["amount", "months", "any_day_only", "offers"]);
      const amount = cents(number(args.amount, "amount", 0.01, 1e9));
      const months = args.months === undefined ? 12 : number(args.months, "months", 1, 120);
      if (!Number.isInteger(months)) throw new ToolInputError("months deve ser um número inteiro.");
      if (args.any_day_only !== undefined && typeof args.any_day_only !== "boolean") throw new ToolInputError("any_day_only deve ser verdadeiro ou falso.");
      const raw = args.offers ?? [];
      if (!Array.isArray(raw) || raw.length > 20) throw new ToolInputError("offers: até 20 ofertas.");
      const offers = raw.map((v): Offer => {
        const o = v as Args;
        if (!o || typeof o !== "object" || Array.isArray(o)) throw new ToolInputError("Cada oferta é um objeto com kind, index e rate.");
        only(o, ["kind", "index", "rate", "label", "maturity", "daily_liquidity"]);
        if (!["cdb", "lci", "cri"].includes(o.kind as string)) throw new ToolInputError("kind deve ser cdb, lci ou cri.");
        if (!["cdi", "pre", "ipca"].includes(o.index as string)) throw new ToolInputError("index deve ser cdi, pre ou ipca.");
        if (o.maturity !== undefined && !isCalendarDay(o.maturity)) throw new ToolInputError("maturity deve ser AAAA-MM-DD.");
        if (o.label !== undefined && (typeof o.label !== "string" || o.label.length > 60)) throw new ToolInputError("label: até 60 caracteres.");
        if (o.daily_liquidity !== undefined && typeof o.daily_liquidity !== "boolean") throw new ToolInputError("daily_liquidity deve ser verdadeiro ou falso.");
        return {
          kind: o.kind as string, index: o.index as string, rate: number(o.rate, "rate", 0.01, o.index === "cdi" ? 300 : 40),
          label: o.label as string | undefined, maturity: o.maturity as string | undefined, daily_liquidity: o.daily_liquidity as boolean | undefined,
        };
      });
      const open = await (deps.openRates ?? openRates)(today);
      if (!open.market) throw new ToolInputError("O Banco Central não respondeu agora (CDI e IPCA). Tente de novo em alguns minutos.");
      const days = Math.round((Date.parse(addMonths(today, months, Number(today.slice(8, 10)))) - Date.parse(today)) / 86400000);
      const round = (v: number) => Math.round(v * 100) / 100;
      const all = [...offers, ...(open.treasury?.offers ?? [])].filter((o) => args.any_day_only !== true || o.daily_liquidity)
        .map((o) => ({ o, r: compareOffer(o, amount, days, open.market as MarketRates, today) })).sort((a, b) => b.r.net - a.r.net);
      return {
        amount: money(amount), days, cdi_percent: open.market.cdi, ipca_12_months_percent: open.market.ipca,
        treasury_rates_of: open.treasury?.day ?? null,
        results: all.map(({ o, r }) => ({
          name: o.label || { cdb: "CDB", lci: "LCI/LCA", cri: "CRI/CRA" }[o.kind], kind: o.kind, index: o.index, rate: o.rate, maturity: o.maturity,
          net: money(r.net), gain: money(r.net - amount), net_percent_a_year: round(r.net_year), same_as_cdb_percent_of_cdi: round(r.cdb_equivalent),
          taxes: money(r.taxes), custody_fee: r.fee ? money(r.fee) : undefined, any_day: o.daily_liquidity === true,
          guarantee: o.kind === "tesouro" ? "Tesouro Nacional" : o.kind === "cri" ? "sem FGC" : "FGC até R$ 250 mil por instituição",
          warning: r.before_maturity ? "Vence depois do prazo: vendendo antes, o preço do dia pode dar menos."
            : r.after_maturity ? "Vence antes do prazo: o resto depende da taxa que houver." : undefined,
        })),
        note: (open.treasury ? "" : "As taxas do Tesouro não vieram agora. ") + "Estimativa com os juros de hoje. LCI, LCA, CRI e CRA emitidas até " +
          "31/12/2026 são isentas; de 2027 em diante pagam 5% (Lei 15.588/2026). Não é recomendação.",
      };
    }
    case "find_savings": {
      only(args, []);
      const s = findSavings(l, today);
      const name = (id: unknown, rows: typeof l.categories) => text(rows.find((c) => c.id === id)?.name);
      const total = s.fixed.reduce((v, f) => v + f.monthly, 0);
      return {
        fixed_per_month: money(total), fixed_per_year: money(total * 12),
        fixed: s.fixed.map((f) => ({
          recurring_id: text(f.recurring.id), name: text(f.recurring.name), per_month: money(f.monthly), per_year: money(f.yearly),
          category: name(f.recurring.category_id, l.categories) || undefined,
        })),
        bank_charges_last_12_months: {
          total: money(Object.values(s.fees).reduce((v, c) => v + c, 0)),
          by_kind: Object.entries(s.fees).map(([k, v]) => ({ kind: feeKinds[k], amount: money(v) })),
        },
        above_usual: s.rising.map((r) => ({
          category_id: r.category_id, category: name(r.category_id, l.categories) || "Sem categoria",
          last_30_days: money(r.now), usual: money(r.usual), extra: money(r.now - r.usual),
        })),
        currency_conversion: s.conversion.map((c) => ({
          recurring_id: text(c.recurring.id), name: text(c.recurring.name), cost_per_month: money(c.monthly), cost_per_year: money(c.monthly * 12),
        })),
        note: "Parcelas não entram em fixed: terminam sozinhas. O custo da conversão usa a cotação e a taxa digitadas na recorrente.",
      };
    }
    case "get_yearly_revenue": {
      only(args, ["year", "category_ids", "account_ids", "opened_on", "ceiling"]);
      const year = args.year === undefined ? Number(today.slice(0, 4)) : args.year;
      if (typeof year !== "number" || !Number.isInteger(year) || year < 2000 || year > 2100) throw new ToolInputError("year inválido.");
      const profile = (sharedSettings(l).meiProfile ?? {}) as Record<string, unknown>;
      const pick = (key: string, known: { id?: unknown }[]): Set<string> | null => {
        const v = args[key];
        if (v === undefined) {
          const saved = Array.isArray(profile[key]) ? (profile[key] as unknown[]).filter((id) => known.some((k) => k.id === id)) : [];
          return saved.length ? new Set(saved as string[]) : null;
        }
        if (!Array.isArray(v) || !v.length || v.length > 30) throw new ToolInputError(`${key}: de 1 a 30 ids.`);
        for (const id of v) if (!known.some((k) => k.id === id)) throw new ToolInputError(`${key}: ${String(id).slice(0, 60)} não existe.`);
        return new Set(v as string[]);
      };
      const categories = pick("category_ids", l.categories), accounts = pick("account_ids", l.accounts);
      const opened = (args.opened_on ?? (text(profile.opened_on) || undefined)) as string | undefined;
      if (opened !== undefined && (typeof opened !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(opened) || Number.isNaN(Date.parse(opened)))) {
        throw new ToolInputError("opened_on deve ser AAAA-MM-DD.");
      }
      // In the opening year the ceiling follows the months, the first one included.
      const months = opened?.startsWith(`${year}-`) ? 13 - Number(opened.slice(5, 7)) : 12;
      const ceiling = args.ceiling === undefined ? meiCeiling(year, opened)
        : Math.round(cents(number(args.ceiling, "ceiling", 0.01, 1e9)) * months / 12);
      const wanted = (account: unknown, category: unknown) =>
        (!categories || categories.has(text(category))) && (!accounts || accounts.has(text(account)));
      const index = metadataIndex(l);
      const byMonth = new Map<string, number>();
      let received = 0;
      for (const t of l.transactions) {
        const date = day(text(t.date));
        if (t.type !== "income" || !date.startsWith(`${year}-`) || date > today || !wanted(t.account_id, t.category_id)) continue;
        const m = meta(index.get(text(t.id)));
        if (isNeutral(t, m) || m.status === "pending") continue;
        if (opened && date < opened) continue;
        received += cents(num(t.amount));
        byMonth.set(date.slice(0, 7), (byMonth.get(date.slice(0, 7)) ?? 0) + cents(num(t.amount)));
      }
      const expected = today > `${year}-12-31` ? 0 : l.recurring
        .filter((r) => r.payment_type === "income" && wanted(r.account_id, r.category_id))
        .reduce((sum, r) => sum + planned(r, `${year}-12-31`).filter((p) => p.date.startsWith(`${year}-`)).reduce((s, p) => s + p.cents, 0), 0);
      const total = received + expected;
      return {
        year, received: money(received), expected_until_december: money(expected), projected: money(total),
        ceiling: money(ceiling), months_counted: months, left: money(ceiling - received),
        used_percent: Math.round(received / ceiling * 1000) / 10, projected_percent: Math.round(total / ceiling * 1000) / 10,
        projected_over_ceiling: total > ceiling,
        by_month: [...byMonth].sort(([a], [b]) => a < b ? -1 : 1).map(([month, v]) => ({ month, received: money(v) })),
        counted: categories || accounts ? "só as categorias e contas informadas" : "todas as receitas: informe category_ids ou account_ids (ou grave meiProfile com set_setting) para contar só a empresa",
        note: "Valor que entrou nas contas, sem as taxas. A declaração do MEI usa o valor bruto das notas.",
      };
    }
    case "check_balances": {
      only(args, ["accounts", "from"]);
      const list = args.accounts;
      if (!Array.isArray(list) || list.length < 1 || list.length > 10) throw new ToolInputError("accounts: de 1 a 10 contas.");
      const seen = new Set<string>();
      const accounts = [];
      for (const raw of list as Args[]) {
        if (!raw || typeof raw !== "object" || Array.isArray(raw)) throw new ToolInputError("Cada conta é um objeto com account_id e balance.");
        only(raw, ["account_id", "balance"]);
        const a = l.accounts.find((x) => x.id === raw.account_id);
        if (!a) throw new ToolInputError("Conta não encontrada. Use get_accounts.");
        const id = text(a.id);
        if (seen.has(id)) throw new ToolInputError(`${text(a.name)} veio duas vezes.`);
        seen.add(id);
        const card = a.type === "credit";
        const stated = cents(number(raw.balance, "balance", -1e9, 1e9)) * (card ? -1 : 1);
        const nexo = balanceCents(l, id);
        const difference = stated - nexo;
        const shown = (v: number) => money(card ? -v : v);
        if (difference === 0) {
          accounts.push({ account_id: id, account: text(a.name), stated: shown(stated), nexo: shown(nexo), difference: 0, ok: true });
          continue;
        }
        const r = await reconcile({ account_id: id, ...(args.from === undefined ? {} : { from: args.from }) });
        const explained = typeof r.explained_by_period === "number" ? cents(r.explained_by_period) : null;
        const left = explained === null ? difference : difference - explained;
        accounts.push({
          account_id: id, account: text(a.name), stated: shown(stated), nexo: shown(nexo),
          difference: money(difference), ok: false,
          in_bank_not_in_nexo: r.in_bank_not_in_nexo, in_nexo_not_in_bank: r.in_nexo_not_in_bank, maybe_recorded: r.maybe_recorded,
          ignored_bank_movements: r.ignored_bank_movements, banks: r.banks,
          explained: explained === null ? undefined : money(explained), unexplained: money(left),
          reading: left === 0
            ? "A lista explica toda a diferença: lance ou ligue o que falta e confira o que só o Nexo tem."
            : "Sobra uma parte que a lista não explica. Pergunte à pessoa se lembra de algo (dinheiro enviado para outra conta, compra " +
              "ainda não enviada pelo banco) antes de propor adjust_account_balance com o saldo informado.",
        });
      }
      return {
        accounts, all_ok: accounts.every((a) => a.ok),
        note: "difference positivo: o banco tem mais que o Nexo (no cartão, deve menos). Nada foi gravado: mostre a lista, peça um sim e use run_batch.",
      };
    }
    case "plan_contribution": {
      only(args, ["amount"]);
      const amount = cents(number(args.amount, "amount", 0.01, 1e9));
      const targets = (sharedSettings(l).allocationTargets ?? {}) as Record<string, number>;
      const current = classValues(l);
      const total = Object.values(current).reduce((s, v) => s + v, 0);
      const split = contributionSplit(current, targets, amount);
      const percent = (v: number, of: number) => of > 0 ? Math.round((v / of) * 1000) / 10 : 0;
      return {
        amount: money(amount), portfolio: money(total), has_targets: Object.keys(targets).length > 0,
        classes: [...new Set([...Object.keys(targets), ...Object.keys(current)])].map((c) => ({
          asset_class: c, now: money(current[c] ?? 0), now_percent: percent(current[c] ?? 0, total), target_percent: targets[c] ?? 0,
          contribute: money(split[c] ?? 0), after_percent: percent((current[c] ?? 0) + (split[c] ?? 0), total + amount),
        })),
        note: Object.keys(targets).length ? "Só compras: o que está acima da meta fica como está. Nada foi gravado."
          : "A pessoa ainda não escolheu as %. Pergunte e grave em allocationTargets (soma 100).",
      };
    }
    case "compare_purchase": {
      only(args, ["price", "options", "running_costs"]);
      const price = cents(number(args.price, "price", 0.01, 1e9));
      const list = args.options;
      if (!Array.isArray(list) || list.length < 1 || list.length > 8) throw new ToolInputError("options: de 1 a 8 formas de pagar.");
      const costs = (args.running_costs ?? {}) as Args;
      only(costs, ["monthly", "yearly"]);
      const running = cents(costs.monthly === undefined ? 0 : number(costs.monthly, "monthly", 0, 1e9)) +
        Math.round(cents(costs.yearly === undefined ? 0 : number(costs.yearly, "yearly", 0, 1e9)) / 12);
      const now = monthlyRoom(l, today);
      const cash = projection(l, today, today, null).start;
      const options = (list as Args[]).map((o, i) => {
        if (!o || typeof o !== "object" || Array.isArray(o)) throw new ToolInputError(`options[${i}] deve ser um objeto.`);
        only(o, ["kind", "label", "down_payment", "months", "monthly_rate", "system", "total", "admin_fee_percent"]);
        const kind = String(o.kind);
        const allowed: Record<string, string[]> = {
          cash: [], installments: ["months", "down_payment", "total"], financing: ["months", "down_payment", "monthly_rate", "system"],
          consorcio: ["months", "down_payment", "admin_fee_percent"],
        };
        if (!allowed[kind]) throw new ToolInputError(`options[${i}].kind deve ser cash, installments, financing ou consorcio.`);
        const extra = Object.keys(o).filter((k) => !["kind", "label", ...allowed[kind]].includes(k));
        if (extra.length) throw new ToolInputError(`options[${i}]: ${extra.join(", ")} não vale para ${kind}.`);
        const down = o.down_payment === undefined ? 0 : cents(number(o.down_payment, "down_payment", 0, 1e9));
        if (down >= price && kind !== "cash") throw new ToolInputError(`options[${i}]: a entrada cobre o preço; use cash.`);
        let cost = optionCost(price, { kind: "cash" });
        if (kind !== "cash") {
          const months = number(o.months, `options[${i}].months`, 1, 480);
          if (!Number.isInteger(months)) throw new ToolInputError(`options[${i}].months deve ser inteiro.`);
          if (kind === "installments") {
            const total = o.total === undefined ? price : cents(number(o.total, "total", 0.01, 1e9));
            if (total <= down) throw new ToolInputError(`options[${i}]: total deve ser maior que a entrada.`);
            cost = optionCost(price, { kind, down, months, total });
          } else if (kind === "financing") {
            if (o.monthly_rate === undefined) throw new ToolInputError(`options[${i}]: informe monthly_rate, a taxa da proposta.`);
            if (o.system !== undefined && o.system !== "price" && o.system !== "sac") throw new ToolInputError("system deve ser price ou sac.");
            cost = optionCost(price, { kind, down, months, rate: number(o.monthly_rate, "monthly_rate", 0, 30), sac: o.system === "sac" });
          } else {
            if (o.admin_fee_percent === undefined) throw new ToolInputError(`options[${i}]: informe admin_fee_percent, a taxa total do contrato.`);
            cost = optionCost(price, { kind, down, months, adminFee: number(o.admin_fee_percent, "admin_fee_percent", 0, 100) });
          }
        }
        const { upfront, first, last, total, months } = cost;
        const perMonth = first + running;
        return {
          label: text(o.label) || { cash: "À vista", installments: "Parcelado", financing: "Financiado", consorcio: "Consórcio" }[kind],
          kind, upfront: money(upfront), months: months || undefined,
          first_installment: first ? money(first) : undefined, last_installment: last !== first ? money(last) : undefined,
          total_paid: money(total), cost_over_price: money(total - price),
          cash_left_after_upfront: money(cash - upfront),
          per_month_with_running_costs: money(perMonth),
          percent_of_income: now.income > 0 ? Math.round((perMonth / now.income) * 100) : undefined,
          left_per_month: money(now.left - perMonth),
          fits: now.left - perMonth >= 0 && cash - upfront >= 0,
          warning: kind === "consorcio" ? "No consórcio o bem só vem com sorteio ou lance, e a parcela é corrigida pelo preço do bem." : undefined,
        };
      });
      return {
        price: money(price), running_costs_per_month: money(running), options,
        base: {
          month: now.month, income: money(now.income), fixed_expenses: money(now.expense), day_to_day: money(now.spending),
          left: money(now.left), cash_today: money(cash),
        },
        note: "left_per_month = recorrentes do próximo mês (entra − sai) − gasto do dia a dia (média de 28 dias) − parcela − custo de ter o bem. " +
          "É estimativa: confira o CET na proposta. Para ver o efeito dia a dia no caixa use simulate_cash.",
      };
    }
    default:
      return null;
  }
}
