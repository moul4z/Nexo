// Pluggy → Nexo suggestion mapping. Pure functions, tested in Node with
// fixtures shaped by the official OpenAPI spec (api.pluggy.ai/oas3.json).
// A Pluggy transaction never becomes money by itself: it becomes a
// suggestion the person reviews, keyed by the Pluggy id so refreshes,
// reconnections and webhooks update instead of duplicating.

export interface PluggyAccount {
  id: string;
  type: "BANK" | "CREDIT";
  subtype: string;
  name: string;
  currencyCode: string;
  itemId: string;
  marketingName?: string | null;
  /// BANK: available to spend. CREDIT: open balance of the unpaid invoice.
  balance?: number | null;
  creditData?: {
    creditLimit?: number | null;
    availableCreditLimit?: number | null;
    minimumPayment?: number | null;
    balanceCloseDate?: string | null;
    balanceDueDate?: string | null;
  } | null;
}

/// What the app needs to compare balances and show the card limit. Account
/// number, owner and tax number are deliberately left out.
export interface AccountSnapshot {
  account_id: string;
  type: "BANK" | "CREDIT";
  subtype: string;
  name: string;
  currency: string;
  balance_cents: number | null;
  credit_limit_cents: number | null;
  available_cents: number | null;
  minimum_payment_cents: number | null;
  close_date: string | null;
  due_date: string | null;
}

const cents = (v: unknown): number | null =>
  typeof v === "number" && isFinite(v) && Math.abs(v) < 1e11 ? Math.round(v * 100) : null;
const isoDay = (v: unknown): string | null =>
  typeof v === "string" && /^\d{4}-\d{2}-\d{2}/.test(v) ? v.slice(0, 10) : null;

export function toAccountSnapshot(a: PluggyAccount): AccountSnapshot | null {
  if (!a.id || (a.type !== "BANK" && a.type !== "CREDIT")) return null;
  const credit = a.type === "CREDIT" ? a.creditData ?? null : null;
  return {
    account_id: a.id,
    type: a.type,
    subtype: String(a.subtype ?? "").slice(0, 40),
    name: (a.marketingName || a.name || "Conta").trim().slice(0, 60),
    currency: String(a.currencyCode ?? "BRL").slice(0, 3),
    balance_cents: cents(a.balance),
    credit_limit_cents: cents(credit?.creditLimit),
    available_cents: cents(credit?.availableCreditLimit),
    minimum_payment_cents: cents(credit?.minimumPayment),
    close_date: isoDay(credit?.balanceCloseDate),
    due_date: isoDay(credit?.balanceDueDate),
  };
}

/// An official credit card invoice as Pluggy returns it (GET /bills).
export interface PluggyBill {
  id: string;
  dueDate: string;
  billClosingDate?: string | null;
  totalAmount: number;
  totalAmountCurrencyCode?: string;
  minimumPaymentAmount?: number | null;
  financeCharges?: { amount?: number | null }[] | null;
  payments?: { amount?: number | null }[] | null;
}

/// What the app needs to check its invoice: totals and dates. Payment and
/// charge details (ids, modes, descriptions) are reduced to sums.
export interface BillSnapshot {
  bill_id: string;
  due_date: string;
  close_date: string | null;
  total_cents: number;
  minimum_cents: number | null;
  charges_cents: number;
  paid_cents: number;
  currency: string;
}

const sumCents = (rows: { amount?: number | null }[] | null | undefined) =>
  (rows ?? []).reduce((s, r) => s + (cents(r.amount) ?? 0), 0);

export function toBillSnapshot(b: PluggyBill): BillSnapshot | null {
  const total = cents(b.totalAmount), due = isoDay(b.dueDate);
  if (!b.id || !/^[0-9A-Za-z-]{1,64}$/.test(b.id) || total === null || !due) return null;
  return {
    bill_id: b.id,
    due_date: due,
    close_date: isoDay(b.billClosingDate),
    total_cents: total,
    minimum_cents: cents(b.minimumPaymentAmount),
    charges_cents: sumCents(b.financeCharges),
    paid_cents: sumCents(b.payments),
    currency: String(b.totalAmountCurrencyCode ?? "BRL").slice(0, 3),
  };
}

/// An investment position as Pluggy returns it (GET /v2/investments).
export interface PluggyInvestment {
  id: string;
  type: string;
  subtype?: string | null;
  name?: string | null;
  code?: string | null;
  issuer?: string | null;
  currencyCode?: string | null;
  quantity?: number | null;
  amount?: number | null; // gross
  balance?: number | null; // net
  amountOriginal?: number | null;
  rate?: number | null;
  rateType?: string | null;
  fixedAnnualRate?: number | null;
  taxExempt?: boolean | null;
  purchaseDate?: string | null;
  issueDate?: string | null;
  dueDate?: string | null;
  date?: string | null;
  status?: string | null;
}

/// What the app needs to compare a position with its portfolio. Owner names,
/// tax numbers and security numbers are never read into it.
export interface PositionSnapshot {
  position_id: string;
  type: string;
  subtype: string;
  name: string;
  ticker: string | null;
  issuer: string | null;
  currency: string;
  quantity_micros: number | null;
  gross_cents: number;
  net_cents: number | null;
  cost_cents: number | null;
  rate_index: "cdi" | "selic" | "pre" | "ipca" | null;
  rate: number | null;
  tax_exempt: boolean | null;
  purchase_date: string | null;
  due_date: string | null;
  priced_on: string | null;
}

const positionTypes = new Set(["COE", "EQUITY", "ETF", "FIXED_INCOME", "MUTUAL_FUND", "SECURITY", "OTHER"]);
const plain = (v: unknown, max: number) => String(v ?? "").replace(/\s+/g, " ").trim().slice(0, max);

/// The B3 ticker, from the code or the name; the fractional market (BBAS3F)
/// is the same asset as BBAS3.
function tickerOf(i: PluggyInvestment): string | null {
  if (i.type !== "EQUITY" && i.type !== "ETF") return null;
  for (const v of [i.code, i.name]) {
    const m = /(?:^|[^A-Z0-9])([A-Z]{4}\d{1,2})F?(?![A-Z0-9])/.exec(String(v ?? "").toUpperCase());
    if (m) return m[1];
  }
  return null;
}

/// How it earns. [rate] is the percent of the index (110% of the CDI) and
/// [fixedAnnualRate] the yearly rate (prefixed, or above the inflation).
/// Anything unclear is null: the app then keeps the price of the bank.
function yieldOf(i: PluggyInvestment): Pick<PositionSnapshot, "rate_index" | "rate"> {
  const none = { rate_index: null, rate: null };
  if (i.type !== "FIXED_INCOME") return none;
  const kind = String(i.rateType ?? "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toUpperCase();
  const pct = typeof i.rate === "number" && i.rate > 0 ? i.rate : null;
  const year = typeof i.fixedAnnualRate === "number" && i.fixedAnnualRate > 0 ? i.fixedAnnualRate : null;
  const ok = (rate_index: "cdi" | "selic" | "pre" | "ipca", rate: number | null, max: number) =>
    rate !== null && rate <= max ? { rate_index, rate } : none;
  // "CDI + 2% a year" is not one of the four forms the Nexo calculates.
  if (/CDI|DI\b/.test(kind)) return year ? none : ok("cdi", pct, 500);
  if (/SELIC/.test(kind)) return year ? none : ok("selic", pct, 500);
  if (/IPCA/.test(kind)) return ok("ipca", year, 100);
  if (/PRE/.test(kind)) return ok("pre", year ?? pct, 100);
  return none;
}

export function toPositionSnapshot(i: PluggyInvestment): PositionSnapshot | null {
  if (!i.id || !/^[0-9A-Za-z-]{1,64}$/.test(i.id) || !positionTypes.has(i.type)) return null;
  if (i.status === "TOTAL_WITHDRAWAL") return null;
  const net = cents(i.balance), gross = cents(i.amount) ?? net;
  if (gross === null || gross <= 0) return null;
  const quantity = typeof i.quantity === "number" && i.quantity > 0 && i.quantity <= 1_000_000
    ? Math.round(i.quantity * 1_000_000) : null;
  const cost = cents(i.amountOriginal);
  return {
    position_id: i.id,
    type: i.type,
    subtype: plain(i.subtype, 40),
    name: plain(i.name, 120) || "Investimento",
    ticker: tickerOf(i),
    issuer: plain(i.issuer, 120) || null,
    currency: (plain(i.currencyCode, 3) || "BRL").toUpperCase(),
    quantity_micros: quantity,
    gross_cents: gross,
    net_cents: net,
    cost_cents: cost !== null && cost > 0 ? cost : null,
    ...yieldOf(i),
    tax_exempt: typeof i.taxExempt === "boolean" ? i.taxExempt : null,
    purchase_date: isoDay(i.purchaseDate),
    due_date: isoDay(i.dueDate),
    priced_on: isoDay(i.date),
  };
}

/// A movement of an investment (GET /v2/investments/{id}/transactions).
export interface PluggyInvestmentMovement {
  id: string;
  type: string;
  quantity?: number | null;
  amount?: number | null;
  netAmount?: number | null;
  date?: string | null;
  tradeDate?: string | null;
  brokerageNumber?: string | null;
  expenses?: Record<string, unknown> | null;
}

/// What the app needs to tell a purchase, a sale or an income it does not
/// have yet. The amount is the one that moved in the account.
export interface MovementSnapshot {
  movement_id: string;
  position_id: string;
  kind: "buy" | "sell" | "income" | "amortization";
  name: string;
  ticker: string | null;
  currency: string;
  quantity_micros: number | null;
  net_cents: number;
  fees_cents: number;
  moved_on: string;
  note: string | null;
}

const movementKinds: Record<string, MovementSnapshot["kind"]> = {
  BUY: "buy", SELL: "sell", INTEREST: "income", AMORTIZATION: "amortization",
};

/// Null for what is not one of the four (a tax or a transfer is already in
/// the others, or moves no money) and for what came without its essentials.
export function toMovementSnapshot(m: PluggyInvestmentMovement, i: PluggyInvestment): MovementSnapshot | null {
  const kind = movementKinds[m.type], day = isoDay(m.date) ?? isoDay(m.tradeDate);
  if (!kind || !day || !m.id || !/^[0-9A-Za-z-]{1,64}$/.test(m.id) || !/^[0-9A-Za-z-]{1,64}$/.test(i.id ?? "")) return null;
  // iofProvision is not charged yet.
  const fees = Object.entries(m.expenses ?? {}).reduce((s, [k, v]) => k === "iofProvision" ? s : s + Math.abs(cents(v) ?? 0), 0);
  const gross = cents(m.amount), told = cents(m.netAmount);
  const net = told !== null && told !== 0 ? Math.abs(told)
    : gross === null ? null : kind === "buy" ? Math.abs(gross) + fees : Math.abs(gross) - fees;
  if (net === null || net <= 0) return null;
  const units = typeof m.quantity === "number" ? Math.abs(m.quantity) : 0;
  return {
    movement_id: m.id, position_id: i.id, kind, name: plain(i.name, 120) || "Investimento", ticker: tickerOf(i),
    currency: (plain(i.currencyCode, 3) || "BRL").toUpperCase(),
    quantity_micros: units > 0 && units <= 1_000_000 ? Math.round(units * 1_000_000) : null,
    net_cents: net, fees_cents: fees, moved_on: day, note: plain(m.brokerageNumber, 40) || null,
  };
}

/// When the latest bank movement of this item reached Pluggy. A Meu Pluggy
/// proxy item keeps `lastUpdatedAt` at its creation (it only mirrors the
/// original connection), so the item date says nothing; the newest
/// transaction record does. On a day without movements it does not move.
export function latestMovementAt(txs: PluggyTransaction[]): string | null {
  let best: number | null = null;
  for (const t of txs) {
    for (const v of [t.createdAt, t.updatedAt]) {
      const ms = typeof v === "string" ? Date.parse(v) : NaN;
      if (!isNaN(ms) && (best === null || ms > best)) best = ms;
    }
  }
  return best === null ? null : new Date(best).toISOString();
}

export interface PluggyTransaction {
  id: string;
  description: string;
  descriptionRaw?: string | null;
  currencyCode: string;
  amount: number;
  amountInAccountCurrency?: number;
  date: string;
  type: "DEBIT" | "CREDIT";
  status?: "POSTED" | "PENDING";
  category?: string;
  accountId: string;
  creditCardMetadata?: { installmentNumber?: number; totalInstallments?: number } | null;
  operationType?: string | null;
  /// The bank's own id of the transaction (Open Finance transactionId).
  providerId?: string | null;
  paymentData?: {
    payer?: PluggyParty | null;
    receiver?: PluggyParty | null;
    referenceNumber?: string | null;
  } | null;
  merchant?: { name?: string | null; businessName?: string | null } | null;
  updatedAt: string;
  createdAt?: string;
}

export interface PluggyParty {
  name?: string | null;
  documentNumber?: { type?: string | null; value?: string | null } | null;
}

export interface Suggestion {
  external_id: string; // pluggy:<transaction id>
  account_external_id: string;
  item_id: string;
  amount_cents: number;
  kind: "income" | "expense" | "refund" | "transfer";
  medium: "bank" | "credit";
  description: string;
  occurred_at: number; // epoch ms
  settled: boolean;
  installment: string | null;
  source_updated_at: string;
  /// Where the money went from this account's point of view. A "transfer"
  /// alone does not say it.
  direction: "in" | "out";
  /// Bank ids that tie a payment to its refund.
  operation_ref: string | null;
  payment_ref: string | null;
  /// Payer and receiver have the same tax number (the number is not kept).
  same_owner: boolean | null;
  /// Who paid or received, when the bank tells it.
  counterparty: string | null;
}

/// Fields filled in later for rows stored before they existed.
export const annotationFields = ["direction", "operation_ref", "payment_ref", "same_owner", "counterparty"] as const;

const ref = (v: unknown): string | null => {
  if (typeof v !== "string") return null;
  const s = v.trim();
  return /^[0-9A-Za-z._:/-]{1,80}$/.test(s) ? s : null;
};
const digits = (p: PluggyParty | null | undefined): string | null => {
  const d = String(p?.documentNumber?.value ?? "").replace(/\D/g, "");
  return d.length >= 11 ? d : null;
};
const partyName = (p: PluggyParty | null | undefined): string | null => {
  const n = String(p?.name ?? "").replace(/\s+/g, " ").trim();
  return n.length >= 2 ? n.slice(0, 60) : null;
};
// A description that says nothing about who: "Pix", "TED", "Pix enviado".
const GENERIC = /^(pix|ted|doc|transfer[eê]ncia|pagamento)(\s+(enviad[oa]|recebid[oa]|realizad[oa]))?$/i;

export type Skip = { external_id: string; reason: "unsupported_currency" | "invalid" | "zero" };

const CARD_PAYMENT = /pagamento\s+(de\s+|da\s+)?fatura|payment|bill payment/i;
// A credit on a card that speaks of a payment is the bill being paid (the
// bank's "Pagamento recebido"), unless the text says the money was given
// back. Read as a refund it would lower spending, the reconciliation would
// never see the card's side of the bill payment (it skips refunds there),
// and a purchase of the same amount could be taken as paid and refunded.
const CARD_CREDIT_PAID = /\b(pagamento|pagto|pgto)\b/i;
const GIVEN_BACK = /estorno|devolu|devolvid|cancelad|reembolso/i;
// Only strong evidence of moving money between the person's own accounts.
// A Pix or TED alone is often a purchase or a salary: defaulting it to a
// transfer would hide spending or income, so it stays expense/income.
const OWN_TRANSFER =
  /entre contas|mesma titularidade|transfer[eê]ncia (para|da|de) (sua |minha )?(conta|poupan[cç]a)|aplica[cç][aã]o|resgate/i;

/// Direction comes from `type` (Pluggy normalizes credit cards so that
/// purchases are always DEBIT). Amount sign is not trusted.
export function toSuggestion(
  tx: PluggyTransaction,
  account: PluggyAccount,
  mainCurrency = "BRL",
): Suggestion | Skip {
  const external_id = `pluggy:${tx.id}`;
  if (!tx.id || !tx.accountId || tx.accountId !== account.id || isNaN(Date.parse(tx.date)) ||
      (tx.type !== "DEBIT" && tx.type !== "CREDIT") || typeof tx.amount !== "number" || !isFinite(tx.amount)) {
    return { external_id, reason: "invalid" };
  }
  // Foreign purchases: use the account-currency amount when Pluggy gives it.
  let amount: number | undefined;
  if (account.currencyCode !== mainCurrency) return { external_id, reason: "unsupported_currency" };
  if (tx.currencyCode === mainCurrency) amount = tx.amount;
  else if (typeof tx.amountInAccountCurrency === "number") amount = tx.amountInAccountCurrency;
  if (amount === undefined || !isFinite(amount)) return { external_id, reason: "unsupported_currency" };
  const cents = Math.round(Math.abs(amount) * 100);
  if (cents === 0) return { external_id, reason: "zero" };
  const credit = account.type === "CREDIT";
  const text = `${tx.description} ${tx.category ?? ""} ${tx.operationType ?? ""}`;
  let kind: Suggestion["kind"];
  if (tx.type === "DEBIT") kind = OWN_TRANSFER.test(text) && !credit ? "transfer" : "expense";
  else if (credit) {
    const paid = CARD_PAYMENT.test(text) ||
      (CARD_CREDIT_PAID.test(`${tx.description ?? ""} ${tx.descriptionRaw ?? ""}`) && !GIVEN_BACK.test(text));
    kind = paid ? "transfer" : "refund";
  }
  else kind = OWN_TRANSFER.test(text) ? "transfer" : "income";
  const meta = tx.creditCardMetadata;
  const pay = tx.paymentData ?? null;
  const payer = digits(pay?.payer), receiver = digits(pay?.receiver);
  // The other side: who received a payment, who sent money in.
  const counterparty = partyName(tx.type === "DEBIT" ? pay?.receiver : pay?.payer) ??
    (tx.merchant?.name ? partyName({ name: tx.merchant.name }) : null);
  let description = (tx.description || tx.descriptionRaw || "Movimentação bancária").replace(/\s+/g, " ").trim();
  if (counterparty && GENERIC.test(description)) description = `${description} - ${counterparty}`;
  return {
    external_id,
    account_external_id: account.id,
    item_id: account.itemId,
    amount_cents: cents,
    kind,
    medium: credit ? "credit" : "bank",
    description: description.slice(0, 80),
    occurred_at: Date.parse(tx.date),
    settled: tx.status !== "PENDING",
    installment: meta?.installmentNumber && meta?.totalInstallments
      ? `${meta.installmentNumber}/${meta.totalInstallments}` : null,
    source_updated_at: tx.updatedAt,
    direction: tx.type === "DEBIT" ? "out" : "in",
    operation_ref: ref(tx.providerId),
    payment_ref: ref(pay?.referenceNumber),
    same_owner: payer && receiver ? payer === receiver : null,
    counterparty,
  };
}

export const isSkip = (v: Suggestion | Skip): v is Skip => "reason" in v;

/// What a refresh should do with a stored suggestion. The person's decision
/// (confirmed or ignored) is never undone by the bank changing its data.
export function merge(
  stored: (Partial<Suggestion> & Omit<Suggestion, (typeof annotationFields)[number]> & {
    review: "pending" | "confirmed" | "ignored";
  }) | undefined,
  incoming: Suggestion,
): { action: "insert" | "update" | "keep" | "flag_changed" | "annotate"; row: Suggestion } {
  if (!stored) return { action: "insert", row: incoming };
  // Stored before the newer fields existed (or with a guessed direction):
  // fill them in, nothing else.
  const missing = annotationFields.some((f) =>
    incoming[f] !== null && incoming[f] !== undefined && stored[f] !== incoming[f]);
  const unchanged = { action: missing ? "annotate" as const : "keep" as const, row: missing ? incoming : stored as Suggestion };
  if (incoming.source_updated_at <= stored.source_updated_at) return unchanged;
  const material = stored.amount_cents !== incoming.amount_cents || stored.kind !== incoming.kind ||
    stored.occurred_at !== incoming.occurred_at;
  if (stored.review === "pending") return { action: "update", row: incoming };
  // Already decided: never rewrite money; only tell the person if it matters.
  return material ? { action: "flag_changed", row: incoming } : unchanged;
}

export interface ItemHealth {
  state: "ok" | "updating" | "reconnect" | "expiring" | "error";
  message: string;
  /// How the last reading of the investments went: how many the bank sent
  /// and how many are held now, or the error code. Never names or amounts.
  investments?: { found: number; held: number } | { error: string };
  /// The same for their purchases, sales and income.
  movements?: { found: number } | { error: string };
}

export function itemHealth(item: {
  status: string;
  executionStatus?: string;
  error?: { code?: string } | null;
  consentExpiresAt?: string | null;
}, now: Date): ItemHealth {
  const code = item.error?.code ?? "";
  if (item.status === "LOGIN_ERROR" || code === "USER_AUTHORIZATION_EXPIRED" ||
      item.executionStatus === "USER_AUTHORIZATION_EXPIRED") {
    return { state: "reconnect", message: "A autorização do banco venceu ou foi recusada. Reconecte pelo Meu Pluggy." };
  }
  if (item.status === "UPDATING") return { state: "updating", message: "O banco está sendo atualizado." };
  if (item.status === "OUTDATED" || item.status === "WAITING_USER_INPUT" || item.status === "WAITING_USER_ACTION") {
    return { state: "error", message: "A última atualização não terminou. Os dados podem estar desatualizados." };
  }
  if (item.consentExpiresAt) {
    const days = (Date.parse(item.consentExpiresAt) - now.getTime()) / 86400000;
    if (days <= 0) return { state: "reconnect", message: "A autorização do banco venceu. Reconecte pelo Meu Pluggy." };
    if (days <= 15) return { state: "expiring", message: `A autorização do banco vence em ${Math.ceil(days)} dia(s).` };
  }
  return { state: "ok", message: "Conectado." };
}
