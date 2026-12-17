// Listed companies read by their public numbers: balance sheets of the CVM
// (summed up by tool/build_companies.py) and closing prices of the B3. The
// same rule as lib/investments/company_screener.dart;
// test/fixtures/companies_cases.json pins both. It filters by known
// criteria; it never says to buy.
export interface Company {
  name: string; sector: string; root: string; day: string; on: number; pn: number;
  revenue: number | null; ebit: number | null; profit: number; equity: number; net_debt: number | null; dividends: number | null;
  years: [number, number]; revenues: (number | null)[]; profits: (number | null)[];
}
/// Root of the ticker, then its number: price and what was traded that day.
export type Closing = Record<string, Record<string, [price: number, traded: number]>>;

export interface CompanyReading {
  company: Company; ticker: string; price: number; traded: number;
  /// Market value, in thousands of reais as the balance sheets.
  value: number;
  pl: number | null; pvp: number | null; roe: number | null; margin: number | null; debt_ebit: number | null;
  dividend_yield: number | null; growth: number | null; good_years: number; told_years: number;
}

const ratio = (a: number | null, b: number | null) => a === null || b === null || b <= 0 ? null : a / b;

/// Null without a price, or when the numbers cannot belong together (a
/// grouping of shares after the balance sheet makes the value absurd).
export function readCompany(c: Company, closing: Closing): CompanyReading | null {
  const prices = closing[c.root] ?? {};
  const liquid = (kinds: string[]) => kinds.filter((k) => prices[k]).sort((a, b) => prices[b][1] - prices[a][1] || Number(a) - Number(b))[0];
  const on = prices["3"]?.[0], pnKind = liquid(["4", "5", "6", "7", "8"]), pn = pnKind ? prices[pnKind][0] : undefined;
  const shown = liquid(["3", "4", "5", "6", "7", "8", "11"]);
  if (!shown || (on === undefined && pn === undefined)) return null;
  const value = (c.on * (on ?? pn!) + c.pn * (pn ?? on!)) / 1000;
  if (!(value > 0) || (c.equity > 0 && value / c.equity < 0.02)) return null;
  const told = c.profits.filter((p) => p !== null);
  const first = c.revenues[0], last = c.revenues[c.revenues.length - 1], span = c.years[1] - c.years[0];
  return {
    company: c, ticker: c.root + shown, price: prices[shown][0], traded: Object.values(prices).reduce((s, p) => s + p[1], 0), value,
    pl: ratio(value, c.profit), pvp: ratio(value, c.equity), roe: ratio(c.profit, c.equity), margin: ratio(c.profit, c.revenue),
    debt_ebit: ratio(c.net_debt, c.ebit), dividend_yield: ratio(c.dividends, value),
    growth: span > 0 && first && last && first > 0 && last > 0 ? Math.pow(last / first, 1 / span) - 1 : null,
    good_years: told.filter((p) => p! > 0).length, told_years: told.length,
  };
}

/// What makes a number look better (or worse) than it is. [today] AAAA-MM-DD.
export function companyWarnings(r: CompanyReading, today: string): string[] {
  const c = r.company, told = c.profits.filter((p): p is number => p !== null);
  const usual = told.length ? told.reduce((s, p) => s + p, 0) / told.length : 0;
  return [
    ...(c.profit <= 0 ? ["Prejuízo nos últimos 12 meses."] : []),
    ...(c.profit > 0 && told.length >= 3 && (usual <= 0 || c.profit > 2 * usual)
      ? ["Lucro bem acima do costume: pode ser um ganho único, e o P/L fica baixo sem a empresa estar barata."] : []),
    ...(c.profit > 0 && usual > 0 && c.profit < usual / 2 ? ["Lucro menos da metade do costume."] : []),
    ...((r.dividend_yield ?? 0) > 0.15 ? ["Dividendo fora do comum: costuma ser um pagamento único."] : []),
    ...(c.equity <= 0 ? ["Deve mais do que tem (patrimônio negativo)."] : []),
    ...(r.traded < 1e6 ? ["Negocia menos de R$ 1 milhão por dia: pode ser difícil vender."] : []),
    ...(Date.parse(today) - Date.parse(c.day) > 200 * 86400000 ? ["Balanço com mais de 6 meses."] : []),
  ];
}

export const lenses: Record<string, string> = {
  graham: "Preço baixo com lucro constante (Benjamin Graham): P/L até 15, P/L × P/VP até 22,5, lucro nos 5 anos e dívida líquida menor que o patrimônio.",
  magic: "Fórmula mágica (Joel Greenblatt): junta quem lucra mais sobre o valor da empresa e quem lucra mais sobre o capital que usa. Sem bancos, seguradoras e energia elétrica.",
  dividends: "Pagadoras de dividendos (Décio Bazin): pagou 6% ou mais do preço em 12 meses, lucro nos 5 anos e dívida líquida menor que o patrimônio.",
  quality: "Lucrativas e pouco endividadas: retorno sobre o patrimônio de 15% ou mais, margem de 10% ou mais, lucro nos 5 anos e dívida líquida de até 2 anos de lucro operacional.",
};

const steady = (r: CompanyReading) => r.told_years >= 5 && r.good_years === r.told_years && r.company.profit > 0;
const light = (r: CompanyReading) => r.company.equity > 0 && (r.company.net_debt === null || r.company.net_debt <= r.company.equity);
const regulated = /banco|financeir|segurad|energia|bolsas|credito/;
const plain = (s: string) => s.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase();

/// The companies of a lens, best of its own criterion first. [minTraded] in
/// reais a day: what hardly trades is hard to sell.
export function screen(all: CompanyReading[], lens: string | null, minTraded = 0): CompanyReading[] {
  const list = all.filter((r) => r.traded >= minTraded);
  const by = (get: (r: CompanyReading) => number) => (a: CompanyReading, b: CompanyReading) => get(a) - get(b) || (a.ticker < b.ticker ? -1 : 1);
  switch (lens) {
    case "graham":
      return list.filter((r) => steady(r) && light(r) && r.pl !== null && r.pvp !== null && r.pl <= 15 && r.pl * r.pvp <= 22.5).sort(by((r) => r.pl! * r.pvp!));
    case "dividends":
      return list.filter((r) => steady(r) && light(r) && (r.dividend_yield ?? 0) >= 0.06).sort(by((r) => -r.dividend_yield!));
    case "quality":
      return list.filter((r) => steady(r) && r.company.net_debt !== null && (r.roe ?? 0) >= 0.15 && (r.margin ?? 0) >= 0.1 && r.debt_ebit !== null && r.debt_ebit <= 2)
        .sort(by((r) => -r.roe!));
    case "magic": {
      const able = list.filter((r) => {
        const c = r.company;
        return c.ebit !== null && c.ebit > 0 && c.net_debt !== null && r.value + c.net_debt > 0 && c.equity + c.net_debt > 0 && !regulated.test(plain(c.sector));
      });
      const place = (get: (r: CompanyReading) => number) => new Map([...able].sort(by((r) => -get(r))).map((r, i) => [r.ticker, i]));
      const cheap = place((r) => r.company.ebit! / (r.value + r.company.net_debt!));
      const good = place((r) => r.company.ebit! / (r.company.equity + r.company.net_debt!));
      return able.sort(by((r) => cheap.get(r.ticker)! + good.get(r.ticker)!)).slice(0, 30);
    }
    default:
      return list.sort(by((r) => -r.traded));
  }
}

/// The daily price file of the B3 (fixed columns): only shares and units of
/// the standard lot of the companies asked for.
export function parseClosing(text: string, roots: Set<string>): { day: string; closing: Closing } | null {
  const closing: Closing = {};
  let day = "";
  for (const line of text.split("\n")) {
    if (!line.startsWith("01") || line.slice(10, 12) !== "02") continue;
    const m = /^([A-Z][A-Z0-9]{3})(3|4|5|6|7|8|11)$/.exec(line.slice(12, 24).trim());
    if (!m || !roots.has(m[1])) continue;
    const price = Number(line.slice(108, 121)) / 100, traded = Number(line.slice(170, 188)) / 100;
    if (!(price > 0) || !(traded >= 0)) continue;
    (closing[m[1]] ??= {})[m[2]] = [price, traded];
    day = `${line.slice(2, 6)}-${line.slice(6, 8)}-${line.slice(8, 10)}`;
  }
  return day ? { day, closing } : null;
}

/// The first file of a zip.
export async function unzipFirst(bytes: Uint8Array): Promise<string> {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  // The central directory has the real size; the first header may not.
  let at = bytes.length - 22;
  while (at >= 0 && view.getUint32(at, true) !== 0x06054b50) at--;
  if (at < 0) throw new Error("zip");
  const dir = view.getUint32(at + 16, true);
  if (view.getUint32(dir, true) !== 0x02014b50) throw new Error("zip");
  const method = view.getUint16(dir + 10, true), size = view.getUint32(dir + 20, true), local = view.getUint32(dir + 42, true);
  const start = local + 30 + view.getUint16(local + 26, true) + view.getUint16(local + 28, true);
  const data = bytes.slice(start, start + size);
  if (method === 0) return new TextDecoder("latin1").decode(data);
  if (method !== 8) throw new Error("zip");
  const open = new Blob([data]).stream().pipeThrough(new DecompressionStream("deflate-raw"));
  return new TextDecoder("latin1").decode(await new Response(open).arrayBuffer());
}

export const companiesFile = "https://github.com/moul4z/Nexo/releases/download/dados/empresas.json";
export const closingFile = (day: string) =>
  `https://bvmf.bmfbovespa.com.br/InstDados/SerHist/COTAHIST_D${day.slice(8, 10)}${day.slice(5, 7)}${day.slice(0, 4)}.ZIP`;

export interface Market { built: string; day: string; readings: CompanyReading[] }
let kept: { on: string; at: number; market: Market } | null = null;

/// Balance sheets and the newest closing prices, kept for some hours.
export async function openCompanies(today: string): Promise<Market> {
  if (kept && kept.on === today && Date.now() - kept.at < 3 * 3600000) return kept.market;
  const r = await fetch(companiesFile, { signal: AbortSignal.timeout(10000) });
  if (!r.ok) throw new Error(`companies_${r.status}`);
  const data = await r.json() as { built: string; companies: Company[] };
  const roots = new Set(data.companies.map((c) => c.root));
  for (let back = 0; back < 8; back++) {
    const d = new Date(Date.parse(today) - back * 86400000);
    if (d.getUTCDay() === 0 || d.getUTCDay() === 6) continue;
    const p = await fetch(closingFile(d.toISOString().slice(0, 10)), { signal: AbortSignal.timeout(10000) });
    if (!p.ok) {
      await p.body?.cancel();
      continue;
    }
    const bytes = new Uint8Array(await p.arrayBuffer());
    // A holiday may answer with a page instead of a file.
    if (bytes.length < 1000 || bytes[0] !== 0x50 || bytes[1] !== 0x4b) continue;
    const found = parseClosing(await unzipFirst(bytes), roots);
    if (!found) continue;
    const market = {
      built: data.built, day: found.day,
      readings: data.companies.map((c) => readCompany(c, found.closing)).filter((x): x is CompanyReading => x !== null),
    };
    kept = { on: today, at: Date.now(), market };
    return market;
  }
  throw new Error("closing_missing");
}
