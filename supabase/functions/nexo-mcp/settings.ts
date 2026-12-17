// App settings the assistant may read and change, mirroring
// lib/sync/assistant_settings.dart (a test compares both lists). Shared
// settings live in the synced ledger (same on every device); the others
// belong to each device, which reports them to the server.
import { type Ledger, type Row, text } from "./finance.ts";
import { envelopes } from "./envelopes.ts";

export interface SettingDef {
  key: string;
  label: string;
  kind: "bool" | "number" | "time" | "enum" | "string" | "currency" | "shares" | "budget_rules" | "emergency_plan" | "goal_ids" | "cards" |
    "leftover_plan" | "goal_investments" | "mei_profile" | "account_dates" | "class_percents";
  shared?: boolean;
  values?: string[];
  default: unknown;
}

const seeds = ["nexo", "violet", "blue", "green", "rose", "amber", "teal", "orange", "indigo", "cyan", "pink", "lime",
  "deep_purple", "crimson", "midnight", "forest", "mint", "olive", "sage", "sky", "navy", "cobalt", "ocean", "coral",
  "gold", "slate", "magenta", "turquoise", "brown", "lavender"];
const fonts = ["default", "plus_jakarta_sans", "dm_sans", "nunito_sans", "space_grotesk", "outfit", "sora",
  "poppins", "nunito"];
export const investmentClasses = ["Ações", "FIIs", "ETFs", "Renda fixa", "Cripto", "Outros"];
export const homeCards = ["daily", "month", "week", "categories", "netWorth", "future", "budget", "cards"];

export const settingDefs: SettingDef[] = [
  { key: "referenceIncome", label: "Renda de referência dos tipos de gasto (0: renda fixa do ciclo)", kind: "number", shared: true, default: 0 },
  { key: "envelopeShares", label: "% da renda de referência por tipo de gasto; soma 100", kind: "shares", shared: true,
    default: Object.fromEntries(envelopes.map((e) => [e.id, e.defaultShare])) },
  { key: "weekStart", label: "Primeiro dia da semana dos orçamentos semanais", kind: "enum", shared: true, values: ["monday", "sunday"], default: "monday" },
  { key: "lockedGoalIds", label: "Objetivos cujo dinheiro fica fora do saldo livre do Hoje", kind: "goal_ids", shared: true, default: [] },
  { key: "budgetRules", label: "Orçamentos com limite variável: base + % do lucro do mês, por categoria", kind: "budget_rules", shared: true, default: {} },
  { key: "emergencyPlan", label: "Objetivo cuja meta segue os custos fixos: meses e alimentação mínima", kind: "emergency_plan", shared: true, default: {} },
  { key: "leftoverPlan", label: "Divisão da sobra do mês: % por objetivo; o que falta para 100 fica livre", kind: "leftover_plan", shared: true, default: {} },
  { key: "goalInvestments", label: "Investimentos que contam para um objetivo: id do investimento e id do objetivo", kind: "goal_investments", shared: true, default: {} },
  { key: "meiProfile", label: "MEI: categorias e contas que recebem o faturamento e a data de abertura", kind: "mei_profile", shared: true, default: {} },
  { key: "accountChecks", label: "Último dia em que cada conta bateu com o banco", kind: "account_dates", shared: true, default: {} },
  { key: "allocationTargets", label: "Carteira desejada: % de cada classe de investimento", kind: "class_percents", shared: true, default: {} },
  { key: "budgetAlertsEnabled", label: "Aviso quando um orçamento estoura", kind: "bool", default: true },
  { key: "dailyReminderEnabled", label: "Lembrete diário para lançar gastos", kind: "bool", default: false },
  { key: "dailyReminderTime", label: "Hora do lembrete diário (HH:mm)", kind: "time", default: "22:00" },
  { key: "hideBalance", label: "Esconder valores na tela", kind: "bool", default: false },
  { key: "themeMode", label: "Tema claro, escuro ou do sistema", kind: "enum", values: ["system", "light", "dark"], default: "dark" },
  { key: "themeSeed", label: "Cor do tema", kind: "enum", values: seeds, default: "nexo" },
  { key: "appFont", label: "Fonte do app", kind: "enum", values: fonts, default: "default" },
  { key: "amoledSurfaces", label: "Fundo preto puro no tema escuro", kind: "bool", default: false },
  { key: "dynamicColorEnabled", label: "Cores do papel de parede (Android)", kind: "bool", default: false },
  { key: "hapticsEnabled", label: "Vibração ao tocar", kind: "bool", default: true },
  { key: "homeCards", label: "Cartões visíveis do Hoje, em ordem", kind: "cards", values: homeCards, default: [] },
  { key: "userName", label: "Nome mostrado no app", kind: "string", default: "" },
  { key: "currency", label: "Moeda principal (ISO, ex.: BRL)", kind: "currency", default: "BRL" },
];

export const settingDef = (key: string) => settingDefs.find((d) => d.key === key);

/// The shared settings as the app uses them: stored value or default.
export function sharedSettings(l: Ledger): Record<string, unknown> {
  const stored = new Map((l.sharedSettings ?? []).map((r: Row) => [text(r.key), text(r.value)]));
  const out: Record<string, unknown> = {};
  for (const d of settingDefs.filter((x) => x.shared)) {
    const raw = stored.get(d.key);
    let value = d.default;
    if (raw !== undefined) {
      try {
        value = JSON.parse(raw);
      } catch {
        // A malformed row: the app keeps its default too.
      }
    }
    out[d.key] = value;
  }
  return out;
}

/// Checks a value like the app does; returns it normalized or an error text.
export function checkSetting(key: string, value: unknown, goalIds: Set<string>): { ok: unknown } | { error: string } {
  const d = settingDef(key);
  if (!d) return { error: `Configuração desconhecida: ${key}. Use get_settings para ver as disponíveis.` };
  const bad = (why: string) => ({ error: `${key}: ${why}` });
  switch (d.kind) {
    case "bool":
      return typeof value === "boolean" ? { ok: value } : bad("use verdadeiro ou falso.");
    case "number":
      return typeof value === "number" && isFinite(value) && value >= 0 && value <= 1e9
        ? { ok: Math.round(value * 100) / 100 } : bad("use um valor de 0 a 1 bilhão.");
    case "time":
      return typeof value === "string" && /^([01]\d|2[0-3]):[0-5]\d$/.test(value) ? { ok: value } : bad("use HH:mm.");
    case "enum":
      return typeof value === "string" && d.values!.includes(value) ? { ok: value } : bad(`use ${d.values!.join(", ")}.`);
    case "string":
      return typeof value === "string" && value.trim().length <= 60 ? { ok: value.trim() } : bad("até 60 letras.");
    case "currency":
      return typeof value === "string" && /^[A-Z]{3}$/.test(value) ? { ok: value } : bad("use o código de 3 letras, como BRL.");
    case "shares": {
      if (!value || typeof value !== "object" || Array.isArray(value)) return bad("informe a % de cada tipo.");
      const v = value as Record<string, unknown>;
      const unknown = Object.keys(v).filter((k) => !envelopes.some((e) => e.id === k));
      if (unknown.length) return bad(`tipos válidos: ${envelopes.map((e) => e.id).join(", ")}.`);
      const out: Record<string, number> = {};
      for (const e of envelopes) {
        const n = v[e.id];
        if (typeof n !== "number" || !Number.isInteger(n) || n < 0 || n > 100) return bad(`${e.id} deve ser um inteiro de 0 a 100.`);
        out[e.id] = n;
      }
      const total = Object.values(out).reduce((s, n) => s + n, 0);
      return total === 100 ? { ok: out } : bad(`as porcentagens somam ${total}%, devem somar 100%.`);
    }
    case "budget_rules": {
      if (!value || typeof value !== "object" || Array.isArray(value)) return bad("informe uma regra por categoria.");
      const out: Record<string, unknown> = {};
      for (const [category, rule] of Object.entries(value as Record<string, Record<string, unknown>>)) {
        const { base, percent, income_category_id: income } = rule ?? {};
        if (typeof base !== "number" || base < 0 || typeof percent !== "number" || percent < 0 || percent > 100 ||
          typeof income !== "string" || !income) {
          return bad("cada regra precisa de base, percent de 0 a 100 e income_category_id.");
        }
        out[category] = { base, percent, income_category_id: income };
      }
      return { ok: out };
    }
    case "emergency_plan": {
      if (!value || typeof value !== "object" || Array.isArray(value)) return bad("informe goal_id, months e food_minimum.");
      const v = value as Record<string, unknown>;
      if (!Object.keys(v).length) return { ok: {} };
      if (typeof v.goal_id !== "string" || typeof v.months !== "number" || !Number.isInteger(v.months) || v.months < 1 ||
        v.months > 60 || typeof v.food_minimum !== "number" || v.food_minimum < 0) {
        return bad("use goal_id, months de 1 a 60 e food_minimum.");
      }
      if (!goalIds.has(v.goal_id)) return bad(`objetivo não encontrado: ${v.goal_id}.`);
      return { ok: { goal_id: v.goal_id, months: v.months, food_minimum: v.food_minimum } };
    }
    case "leftover_plan": {
      if (!value || typeof value !== "object" || Array.isArray(value)) return bad("informe a % de cada objetivo.");
      const out: Record<string, number> = {};
      let total = 0;
      for (const [goal, n] of Object.entries(value as Record<string, unknown>)) {
        if (!goalIds.has(goal)) return bad(`objetivo não encontrado: ${goal}.`);
        if (typeof n !== "number" || !Number.isInteger(n) || n < 0 || n > 100) return bad("cada % é um inteiro de 0 a 100.");
        total += n;
        if (n > 0) out[goal] = n;
      }
      return total <= 100 ? { ok: out } : bad(`as porcentagens somam ${total}%, o máximo é 100%.`);
    }
    case "goal_investments": {
      if (!value || typeof value !== "object" || Array.isArray(value)) return bad("informe investimento e objetivo.");
      const out: Record<string, string> = {};
      for (const [investment, goal] of Object.entries(value as Record<string, unknown>)) {
        if (typeof goal !== "string" || !goalIds.has(goal)) return bad(`objetivo não encontrado: ${String(goal).slice(0, 60)}.`);
        out[investment] = goal;
      }
      return { ok: out };
    }
    case "account_dates": {
      if (!value || typeof value !== "object" || Array.isArray(value)) return bad("informe a conta e a data (AAAA-MM-DD).");
      const dates = Object.values(value as Record<string, unknown>);
      return dates.some((d) => typeof d !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(d) || Number.isNaN(Date.parse(d)))
        ? bad("cada data deve ser AAAA-MM-DD.") : { ok: value };
    }
    case "class_percents": {
      if (!value || typeof value !== "object" || Array.isArray(value)) return bad("informe a % de cada classe.");
      const out: Record<string, number> = {};
      for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
        if (!investmentClasses.includes(k)) return bad(`classe desconhecida: ${k}. Use ${investmentClasses.join(", ")}.`);
        if (typeof v !== "number" || !Number.isInteger(v) || v < 0 || v > 100) return bad("cada % é um inteiro de 0 a 100.");
        if (v > 0) out[k] = v;
      }
      const sum = Object.values(out).reduce((s, v) => s + v, 0);
      return Object.keys(out).length && sum !== 100 ? bad(`as porcentagens somam ${sum}%, precisam somar 100%.`) : { ok: out };
    }
    case "mei_profile": {
      if (!value || typeof value !== "object" || Array.isArray(value)) return bad("informe category_ids, account_ids e opened_on.");
      const v = value as Record<string, unknown>;
      const extra = Object.keys(v).find((k) => !["category_ids", "account_ids", "opened_on"].includes(k));
      if (extra) return bad(`campo desconhecido: ${extra}.`);
      const out: Record<string, unknown> = {};
      for (const k of ["category_ids", "account_ids"]) {
        if (v[k] === undefined) continue;
        if (!Array.isArray(v[k]) || (v[k] as unknown[]).some((x) => typeof x !== "string")) return bad(`${k} deve ser uma lista de ids.`);
        if ((v[k] as unknown[]).length) out[k] = v[k];
      }
      if (v.opened_on !== undefined && v.opened_on !== null) {
        if (typeof v.opened_on !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(v.opened_on) || Number.isNaN(Date.parse(v.opened_on))) {
          return bad("opened_on deve ser AAAA-MM-DD.");
        }
        out.opened_on = v.opened_on;
      }
      return { ok: out };
    }
    case "goal_ids": {
      if (!Array.isArray(value) || value.some((x) => typeof x !== "string")) return bad("informe a lista de ids dos objetivos.");
      const missing = (value as string[]).find((x) => !goalIds.has(x));
      return missing ? bad(`objetivo não encontrado: ${missing}.`) : { ok: value };
    }
    case "cards":
      return Array.isArray(value) && value.length > 0 && value.every((x) => d.values!.includes(x as string))
        ? { ok: value } : bad(`use uma lista não vazia com ${d.values!.join(", ")}.`);
  }
}
