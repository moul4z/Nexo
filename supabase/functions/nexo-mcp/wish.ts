// The wishlist's research: what was seen, and how today's price compares.
// The same rule as lib/services/wish_research.dart; both read
// test/fixtures/wish_cases.json.
export type WishPrice = {
  id: string; d: string; s: string; p: number; f?: number; c?: number; u?: string; n?: string; a?: number;
};
export type WishResearch = { deadline?: string; must?: string; prices: WishPrice[] };
export type WishState = "search" | "stale" | "target" | "low" | "high" | "normal" | "learning";

const FRESH_DAYS = 14;
const daysBetween = (a: string, b: string) => Math.round((Date.parse(b) - Date.parse(a)) / 86400000);
const whole = (v: unknown) => typeof v === "number" && Number.isInteger(v) && v > 0 ? v : 0;
export const wishTotal = (p: WishPrice) => Math.max(0, p.p + whole(p.f) - whole(p.c));

export function decodeWish(raw: unknown): WishResearch {
  if (typeof raw !== "string" || !raw) return { prices: [] };
  try {
    const m = JSON.parse(raw) as Record<string, unknown>;
    const list = Array.isArray(m.prices) ? m.prices as WishPrice[] : [];
    return {
      deadline: typeof m.deadline === "string" ? m.deadline.slice(0, 10) : undefined,
      must: typeof m.must === "string" && m.must ? m.must : undefined,
      prices: list.filter((p) => p && whole(p.p) > 0 && !Number.isNaN(Date.parse(String(p.d))))
        .map((p) => ({ ...p, d: String(p.d).slice(0, 10), s: String(p.s ?? "") })),
    };
  } catch {
    return { prices: [] };
  }
}

export function readWish(r: WishResearch, target: number, today: string): {
  state: WishState; best?: WishPrice; lowest?: WishPrice; usual?: number; days_left?: number;
} {
  const days_left = r.deadline ? daysBetween(today, r.deadline) : undefined;
  if (!r.prices.length) return { state: "search", days_left };
  const cheapest = (all: WishPrice[]) => all.reduce((a, b) => wishTotal(b) <= wishTotal(a) ? b : a);
  const lowest = cheapest(r.prices);
  const recent = r.prices.filter((p) => daysBetween(p.d, today) <= FRESH_DAYS);
  const totals = r.prices.map(wishTotal).sort((a, b) => a - b);
  const usual = totals.length < 4 ? undefined : totals[Math.floor(totals.length / 2)];
  if (!recent.length) return { state: "stale", lowest, usual, days_left };
  const best = cheapest(recent);
  const span = daysBetween(r.prices[0].d, r.prices[r.prices.length - 1].d);
  const state: WishState = target > 0 && wishTotal(best) <= target ? "target"
    : usual === undefined || span < FRESH_DAYS ? "learning"
    : wishTotal(best) * 100 <= wishTotal(lowest) * 103 ? "low"
    : wishTotal(best) * 100 >= usual * 105 ? "high" : "normal";
  return { state, best, lowest, usual, days_left };
}

export const wishReading: Record<WishState, string> = {
  search: "Nenhum preço ainda: pesquise.",
  stale: "Os preços têm mais de 14 dias: pesquise de novo antes de decidir.",
  target: "Chegou no preço alvo.",
  low: "Perto do menor preço já visto.",
  high: "Acima do preço de costume: se puder, espere.",
  normal: "No preço de costume.",
  learning: "Ainda há poucos preços para dizer se está barato.",
};
