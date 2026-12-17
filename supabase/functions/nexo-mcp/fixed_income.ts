// What a fixed income asset with a known yield (CDB, caixinha, LCI/LCA,
// Tesouro Selic, prefixado) is worth. The same rule as fixedIncomeValue
// (lib/investments/fixed_income.dart); test/fixtures/fixed_income_cases.json
// pins both. The rates come from the Banco Central (public series): the
// request carries only a date range.
import { day, type Ledger, num, type Row, text } from "./finance.ts";
import { ToolInputError } from "./tools.ts";

export interface Yield {
  index: "cdi" | "selic" | "pre" | "ipca";
  rate: number;
  maturity?: string;
  tax_free?: boolean;
  /// A single income tax rate in place of the table by age.
  tax_percent?: number;
  daily_liquidity?: boolean;
}
export interface FixedValue { until: string; gross: number; incomeTax: number; iof: number; net: number; perDay: number }
/// Percent per business day, by day.
export type Rates = Record<string, number>;

export function yieldOf(inv: Row): Yield | null {
  if (typeof inv.yield_json !== "string" || !inv.yield_json) return null;
  try {
    const y = JSON.parse(inv.yield_json) as Yield;
    return ["cdi", "selic", "pre", "ipca"].includes(y.index) && typeof y.rate === "number" && y.rate > 0 ? y : null;
  } catch {
    return null;
  }
}

export const yieldField = {
  type: "object", additionalProperties: false, required: ["index", "rate"],
  description:
    "Como a renda fixa rende; o Nexo calcula o valor todo dia. CDB ou caixinha de 102% do CDI: index cdi, rate 102. Tesouro Selic: index selic, rate 100. " +
    "Prefixado de 13,5% ao ano: index pre, rate 13.5. LCI, LCA, CRI e CRA: tax_free true. IPCA + 6% ao ano: index ipca, rate 6 (valor na curva, estimado até o IPCA do mês sair; o Tesouro vendido antes do vencimento paga o preço do dia).",
  properties: {
    index: { type: "string", enum: ["cdi", "selic", "pre", "ipca"] },
    rate: { type: "number", exclusiveMinimum: 0, maximum: 500 },
    maturity: { type: "string", pattern: "^\\d{4}-\\d{2}-\\d{2}$", description: "Vencimento" },
    tax_free: { type: "boolean", description: "Isento de imposto de renda" },
    tax_percent: {
      type: "number", minimum: 0, maximum: 100,
      description: "Alíquota única no lugar da tabela por prazo. O Congresso aprovou 5% para LCI, LCA, CRI e CRA emitidas a partir de 2027 (em 16/12/2026 faltava a sanção): confirme a regra do papel antes de usar",
    },
    daily_liquidity: { type: "boolean", description: "Resgate a qualquer dia (padrão true)" },
  },
};

export function yieldArg(raw: unknown): Yield {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) throw new ToolInputError("yield deve ser um objeto.");
  const y = raw as Record<string, unknown>;
  for (const k of Object.keys(y)) if (!(k in yieldField.properties)) throw new ToolInputError(`yield.${k} não existe.`);
  if (!["cdi", "selic", "pre", "ipca"].includes(y.index as string)) throw new ToolInputError("yield.index deve ser cdi, selic, pre ou ipca.");
  const max = y.index === "pre" || y.index === "ipca" ? 100 : 500;
  if (typeof y.rate !== "number" || !Number.isFinite(y.rate) || y.rate <= 0 || y.rate > max) throw new ToolInputError(`yield.rate deve ser maior que 0 e até ${max}.`);
  if (y.maturity !== undefined && (typeof y.maturity !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(y.maturity) || Number.isNaN(Date.parse(y.maturity)))) {
    throw new ToolInputError("yield.maturity deve ser AAAA-MM-DD.");
  }
  if (y.tax_percent !== undefined && (typeof y.tax_percent !== "number" || !(y.tax_percent >= 0 && y.tax_percent <= 100))) throw new ToolInputError("yield.tax_percent deve ser de 0 a 100.");
  if (y.tax_free && y.tax_percent !== undefined) throw new ToolInputError("Use yield.tax_free ou yield.tax_percent, não os dois.");
  for (const k of ["tax_free", "daily_liquidity"]) if (y[k] !== undefined && typeof y[k] !== "boolean") throw new ToolInputError(`yield.${k} deve ser true ou false.`);
  return {
    index: y.index as Yield["index"], rate: y.rate,
    ...(y.maturity ? { maturity: y.maturity as string } : {}),
    ...(y.tax_free ? { tax_free: true } : {}),
    ...(y.tax_percent !== undefined ? { tax_percent: y.tax_percent as number } : {}),
    ...(y.daily_liquidity === false ? { daily_liquidity: false } : {}),
  };
}

const incomeTaxRate = (days: number) => days <= 180 ? .225 : days <= 360 ? .20 : days <= 720 ? .175 : .15;
const IOF = [96, 93, 90, 86, 83, 80, 76, 73, 70, 66, 63, 60, 56, 53, 50, 46, 43, 40, 36, 33, 30, 26, 23, 20, 16, 13, 10, 6, 3];
const iofRate = (days: number) => days >= 30 ? 0 : IOF[Math.max(days, 1) - 1] / 100;
const daysBetween = (a: string, b: string) => Math.round((Date.parse(b) - Date.parse(a)) / 86400000);

export function fixedValue(y: Yield, operations: Row[], rates: Rates, from: string, today: string): FixedValue | null {
  const lots: { date: string; quantity: number; cents: number }[] = [];
  const ordered = [...operations].sort((a, b) => text(a.date).localeCompare(text(b.date)) || text(a.created_at).localeCompare(text(b.created_at)));
  for (const op of ordered) {
    if (op.kind === "buy" || op.kind === "opening") lots.push({ date: day(text(op.date)), quantity: num(op.quantity), cents: num(op.cents) });
    else if (op.kind === "sell") {
      let left = num(op.quantity);
      while (left > 0 && lots.length) {
        const lot = lots[0];
        if (lot.quantity <= left) {
          left -= lot.quantity;
          lots.shift();
        } else {
          lot.cents -= Math.round(lot.cents * (left / lot.quantity));
          lot.quantity -= left;
          left = 0;
        }
      }
    }
  }
  const days = Object.keys(rates).sort();
  if (!lots.length || !days.length) return null;
  const stop = y.maturity && y.maturity < today ? y.maturity : today;
  const fixed = Math.pow(1 + y.rate / 100, 1 / 252) - 1;
  const daily = (published: number) => y.index === "pre" ? fixed
    : y.index === "ipca" ? (1 + published / 100) * (1 + fixed) - 1
    : published / 100 * y.rate / 100;
  let gross = 0, tax = 0, iofTotal = 0;
  for (const lot of lots) {
    if (lot.date < from) return null;
    let factor = 1;
    for (const d of days) {
      if (d < lot.date) continue;
      if (d >= stop) break;
      factor *= 1 + daily(rates[d]);
    }
    const value = lot.cents * factor, gain = value - lot.cents, held = daysBetween(lot.date, stop);
    const iof = gain * iofRate(held);
    gross += value;
    iofTotal += iof;
    if (!y.tax_free) tax += (gain - iof) * (y.tax_percent === undefined ? incomeTaxRate(held) : y.tax_percent / 100);
  }
  const last = days[days.length - 1];
  const g = Math.round(gross), t = Math.round(tax), i = Math.round(iofTotal);
  return {
    until: last < stop ? last : stop, gross: g, incomeTax: t, iof: i, net: g - t - i,
    perDay: y.maturity && y.maturity <= today ? 0 : Math.round(gross * daily(rates[last])),
  };
}

/// The inflation as a rate per business day (ipcaSeries in the app): each
/// month spread over 21 business days; a month not published yet repeats the
/// last one known.
export function ipcaDaily(days: string[], monthly: Rates): Rates {
  const known = new Map(Object.entries(monthly).map(([d, v]) => [d.slice(0, 7), v]));
  const months = [...known.keys()].sort();
  const out: Rates = {};
  if (!months.length) return out;
  for (const d of days) {
    const m = d.slice(0, 7);
    const v = known.get(m) ?? known.get(months.filter((x) => x < m).pop() ?? months[0])!;
    out[d] = (Math.pow(1 + v / 100, 1 / 21) - 1) * 100;
  }
  return out;
}

const kept = new Map<string, { at: number; from: string; rates: Rates }>();

/// Series of the Banco Central since [from]: 12 is the CDI, 11 the Selic,
/// 433 the IPCA of each month.
async function bcbRates(code: number, from: string, today: string): Promise<Rates> {
  const hit = kept.get(`${code}`);
  if (hit && hit.from <= from && Date.now() - hit.at < 6 * 3600000) return hit.rates;
  const br = (d: string) => d.split("-").reverse().join("/");
  const rates: Rates = {};
  let start = from;
  while (start <= today) {
    // The API refuses daily ranges of ten years or more.
    const five = `${Number(start.slice(0, 4)) + 5}-01-01`;
    const end = five > today ? today : five;
    const answer = await fetch(
      `https://api.bcb.gov.br/dados/serie/bcdata.sgs.${code}/dados?formato=json&dataInicial=${br(start)}&dataFinal=${br(end)}`,
      { signal: AbortSignal.timeout(4000) });
    // No business day in the range answers 404.
    if (answer.status !== 404) {
      if (!answer.ok) throw new Error(`bcb_${answer.status}`);
      for (const row of await answer.json() as { data: string; valor: string }[]) {
        const v = Number(row.valor);
        if (!Number.isFinite(v) || (code === 433 ? Math.abs(v) > 10 : v < 0 || v > 1)) throw new Error("bcb_rate");
        rates[row.data.split("/").reverse().join("-")] = v;
      }
    }
    start = new Date(Date.parse(end) + 86400000).toISOString().slice(0, 10);
  }
  kept.set(`${code}`, { at: Date.now(), from, rates });
  return rates;
}

/// Puts today's value on the assets with a yield before any tool reads the
/// ledger. A failure keeps the price the app synced.
export async function applyYields(l: Ledger, today: string, source = bcbRates): Promise<void> {
  const assets = l.investments.filter((i) => i.archived !== 1 && yieldOf(i));
  if (!assets.length) return;
  const operations = (i: Row) => l.investmentOperations.filter((o) => o.investment_id === i.id && day(text(o.date)) <= today);
  for (const code of [12, 11]) {
    const group = assets.filter((i) => (yieldOf(i)!.index === "selic" ? 11 : 12) === code);
    const first = group.flatMap((i) => operations(i).map((o) => day(text(o.date)))).sort()[0];
    if (!first) continue;
    try {
      const published = await source(code, first, today);
      let inflation: Rates | null = null;
      for (const i of group) {
        const ops = operations(i);
        let rates = published;
        if (yieldOf(i)!.index === "ipca") {
          // Two months back: the IPCA of a month comes out in the next one.
          const since = new Date(Date.UTC(Number(first.slice(0, 4)), Number(first.slice(5, 7)) - 3, 1)).toISOString().slice(0, 10);
          try {
            inflation ??= ipcaDaily(Object.keys(published), await source(433, since, today));
          } catch {
            continue; // Only this asset keeps its last price.
          }
          rates = inflation;
        }
        const value = fixedValue(yieldOf(i)!, ops, rates, first, today);
        const held = ops.reduce((q, o) => q + (o.kind === "sell" ? -1 : o.kind === "income" ? 0 : 1) * num(o.quantity), 0);
        if (!value || held <= 0) continue;
        i.price_micros = Math.round(value.gross * 1e10 / held);
        i.price_at = `${value.until}T12:00:00.000Z`;
        i.price_source = "rendimento";
        i.fixed_value = value;
      }
    } catch {
      // The Banco Central did not answer: the last price stays, with its date.
    }
  }
}

export function yieldView(i: Row) {
  const y = yieldOf(i);
  if (!y) return undefined;
  const v = i.fixed_value as FixedValue | undefined;
  return {
    ...y,
    ...(v ? {
      today: {
        gross: v.gross / 100, income_tax: v.incomeTax / 100, iof: v.iof / 100, net_if_redeemed: v.net / 100,
        earns_per_business_day: v.perDay / 100, rates_until: v.until,
      },
    } : { note: "Sem a taxa do Banco Central agora: o valor é o último conhecido." }),
  };
}
