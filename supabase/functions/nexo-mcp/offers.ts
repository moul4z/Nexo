// Fixed income side by side, after taxes. The same rule as
// lib/investments/fixed_income_offers.dart; both read
// test/fixtures/offers_cases.json.
export type Offer = {
  kind: string; index: string; rate: number; label?: string; maturity?: string; daily_liquidity?: boolean; tax_percent?: number;
};
export type MarketRates = { cdi: number; ipca: number };

const iofPercent = [96, 93, 90, 86, 83, 80, 76, 73, 70, 66, 63, 60, 56, 53, 50, 46, 43, 40, 36, 33, 30, 26, 23, 20, 16, 13, 10, 6, 3];
const iofRate = (days: number) => days >= 30 ? 0 : iofPercent[Math.max(1, days) - 1] / 100;
const tableRate = (days: number) => days <= 180 ? 0.225 : days <= 360 ? 0.2 : days <= 720 ? 0.175 : 0.15;
const daily = (yearly: number) => Math.pow(1 + yearly / 100, 1 / 252) - 1;

function taxRate(o: Offer, today: string, days: number): number {
  if (o.tax_percent !== undefined) return o.tax_percent / 100;
  // Lei 15.588/2026: LCI, LCA, CRI and CRA issued from 2027 on pay 5%.
  if (o.kind === "lci" || o.kind === "cri") return today >= "2027-01-01" ? 0.05 : 0;
  return tableRate(days);
}

export function grossYear(o: Offer, m: MarketRates): number {
  switch (o.index) {
    case "pre": return o.rate;
    case "ipca": return ((1 + m.ipca / 100) * (1 + o.rate / 100) - 1) * 100;
    case "selic_plus": return ((1 + m.cdi / 100) * (1 + o.rate / 100) - 1) * 100;
    default: return (Math.pow(1 + daily(m.cdi) * o.rate / 100, 252) - 1) * 100;
  }
}

export function compareOffer(o: Offer, cents: number, days: number, m: MarketRates, today: string) {
  const years = days / 365;
  const value = cents * Math.pow(1 + grossYear(o, m) / 100, years);
  // B3: 0,20% a year in the Treasury; the first R$ 10 mil of Tesouro Selic pay nothing.
  const held = (cents + value) / 2 - (o.index === "selic_plus" ? 1000000 : 0);
  const fee = o.kind === "tesouro" && held > 0 ? held * 0.002 * years : 0;
  const gain = value - cents, iof = gain * iofRate(days), tax = (gain - iof) * taxRate(o, today, days);
  const net = value - iof - tax - fee;
  const needed = (net - cents) / (1 - iofRate(days)) / (1 - tableRate(days));
  const yearly = Math.pow(1 + needed / cents, 1 / years) - 1;
  const end = new Date(Date.parse(today) + days * 86400000).toISOString().slice(0, 10);
  const gross = Math.round(value), taxes = Math.round(iof + tax), fees = Math.round(fee);
  return {
    gross, taxes, fee: fees, net: gross - taxes - fees,
    net_year: (Math.pow(net / cents, 1 / years) - 1) * 100,
    cdb_equivalent: m.cdi <= 0 ? 0 : (Math.pow(1 + yearly, 1 / 252) - 1) / daily(m.cdi) * 100,
    before_maturity: o.maturity !== undefined && o.maturity > end && (o.index === "pre" || o.index === "ipca" || !o.daily_liquidity),
    after_maturity: o.maturity !== undefined && o.maturity < end,
  };
}

const bonds: Record<string, string> = { "Tesouro Selic": "selic_plus", "Tesouro Prefixado": "pre", "Tesouro IPCA+": "ipca" };
const iso = (br: string) => br.split("/").reverse().join("-");

/// The bonds of the newest day in the beginning of the Treasury's file.
export function parseTreasury(csv: string): { day: string; offers: Offer[] } | null {
  const rows = csv.split("\n").slice(1, -1).map((l) => l.trim().split(";")).filter((c) => c.length >= 8 && bonds[c[0]])
    .map((c) => ({ day: iso(c[2]), offer: {
      kind: "tesouro", index: bonds[c[0]], rate: Number(c[3].replace(",", ".")), label: `${c[0]} ${c[1].slice(6)}`,
      maturity: iso(c[1]), daily_liquidity: true,
    } as Offer }))
    .filter((r) => Number.isFinite(r.offer.rate) && r.offer.rate >= -5 && r.offer.rate <= 50);
  if (!rows.length) return null;
  const day = rows.map((r) => r.day).sort().pop()!;
  return {
    day, offers: rows.filter((r) => r.day === day && r.offer.maturity! > day).map((r) => r.offer)
      .sort((a, b) => a.maturity! < b.maturity! ? -1 : 1),
  };
}

const treasuryFile = "https://www.tesourotransparente.gov.br/ckan/dataset/df56aa42-484a-4a59-8184-7676580c81e3/resource/" +
  "796d2059-14e9-44e3-80c9-2d9e30b405c1/download/precotaxatesourodireto.csv";
let kept: { on: string; treasury: { day: string; offers: Offer[] } | null; market: MarketRates | null } | null = null;

/// Rates of today from the Treasury and the Banco Central, kept while the
/// function is warm. What fails comes back null: nothing is made up.
export async function openRates(today: string) {
  if (kept?.on === today && kept.treasury && kept.market) return kept;
  const treasury = async () => {
    const r = await fetch(treasuryFile, { headers: { Range: "bytes=0-16383" }, signal: AbortSignal.timeout(8000) });
    if (r.status !== 206) {
      await r.body?.cancel();
      return null;
    }
    const found = parseTreasury(new TextDecoder("latin1").decode(await r.arrayBuffer()));
    return found && Date.parse(today) - Date.parse(found.day) <= 10 * 86400000 ? found : null;
  };
  const last = async (code: number, n: number) => {
    const r = await fetch(`https://api.bcb.gov.br/dados/serie/bcdata.sgs.${code}/dados/ultimos/${n}?formato=json`, { signal: AbortSignal.timeout(6000) });
    if (!r.ok) throw new Error("bcb");
    return (await r.json() as { valor: string }[]).map((x) => Number(x.valor));
  };
  const market = async () => {
    const [cdi, ipca] = await Promise.all([last(4389, 1), last(433, 12)]);
    const year = (ipca.reduce((v, m) => v * (1 + m / 100), 1) - 1) * 100;
    return cdi[0] > 0 && cdi[0] < 100 && Number.isFinite(year) ? { cdi: cdi[0], ipca: Math.round(year * 100) / 100 } : null;
  };
  const [t, m] = await Promise.allSettled([treasury(), market()]);
  kept = {
    on: today, treasury: t.status === "fulfilled" ? t.value : null, market: m.status === "fulfilled" ? m.value : null,
  };
  return kept;
}
