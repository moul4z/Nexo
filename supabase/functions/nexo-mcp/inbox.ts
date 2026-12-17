// "Para revisar" as the assistant sees it: the app's own rule (reconcile.ts,
// the mirror of lib/services/reconciliation.dart) over the bank movements
// still pending and the synced ledger. Read-only: what the app settles by
// itself is only described here, the app does it.
import { cents, day, type Ledger, meta, metadataIndex, money, nextOnly, num, type Row, text } from "./finance.ts";
import {
  direction, type Entry, type Match, type Movement, openReceivables, paymentLegs, reconcile, type RecurringDue,
  resolutionLabel, type Rule,
} from "./reconcile.ts";
import { sharedSettings } from "./settings.ts";

type Raw = Record<string, unknown>;
const str = (v: unknown) => (typeof v === "string" && v !== "" ? v : null);

/// The day of a bank movement as the person reads it: Brasília (UTC−3, no
/// daylight saving), the same day reconcile.ts compares (movementDay). One
/// place, so the list, the previews and the duplicate checks never disagree.
export const movementDate = (ms: number): string =>
  Number.isFinite(ms) && Math.abs(ms) < 8.64e15 ? new Date(ms - 3 * 3600000).toISOString().slice(0, 10) : "";

export function toMovement(s: Raw): Movement {
  return {
    id: String(s.id),
    amountCents: Number(s.amount_cents),
    kind: String(s.kind),
    medium: String(s.medium ?? "bank"),
    description: String(s.description ?? ""),
    occurredAt: Number(s.occurred_at),
    direction: s.direction === "in" || s.direction === "out" ? s.direction : null,
    accountId: str(s.account_id),
    nexoAccountId: str(s.nexo_account_id),
    operationRef: str(s.operation_ref),
    paymentRef: str(s.payment_ref),
    sameOwner: typeof s.same_owner === "boolean" ? s.same_owner : null,
    counterparty: str(s.counterparty),
    vanished: s.vanished === true,
  };
}

export function ledgerEntries(l: Ledger): Entry[] {
  const metas = metadataIndex(l);
  return l.transactions.map((t) => ({
    id: text(t.id),
    type: text(t.type),
    cents: cents(num(t.amount)),
    description: text(t.description),
    accountId: text(t.account_id),
    day: day(text(t.date)),
    source: meta(metas.get(text(t.id))).source,
    categoryId: text(t.category_id),
  }));
}

const rules = (l: Ledger): Rule[] =>
  (l.importRules ?? []).map((r: Row) => ({
    id: text(r.id),
    pattern: text(r.pattern),
    type: text(r.type) || "expense",
    categoryId: text(r.category_id),
    auto: r.auto === 1 || r.auto === true,
    targetAccountId: str(r.target_account_id),
  }));

/// The occurrence a bank movement may pay: the next one of each recurring
/// that can still be completed (recurringDue in reconciliation.dart). A
/// skipped installment being repaid is left to the app's screen.
export function recurringDue(l: Ledger): RecurringDue[] {
  const skipped = new Set((l.recurringHistory ?? []).filter((h) => h.action === "skipped").map((h) => text(h.recurring_id)));
  return l.recurring
    .filter((r) => num(r.amount) > 0 && (!r.end_date || day(text(r.next_date)) <= day(text(r.end_date))) &&
      !(text(r.recurring_type) === "installment" && skipped.has(text(r.id))))
    .map((r) => ({
      id: text(r.id), name: text(r.name), accountId: text(r.account_id),
      type: text(r.payment_type) || "expense", cents: nextOnly(r)?.cents ?? cents(num(r.amount)), day: nextOnly(r)?.date ?? day(text(r.next_date)),
    }));
}

/// [pending]: the movements waiting for review. [decided]: the ones already
/// decided around the same days, so an entry linked to one of them does not
/// answer for another, and an IOF finds its purchase.
export function classify(l: Ledger, pending: Raw[], decided: Raw[], now: number): Match[] {
  const credit = new Set(l.accounts.filter((a) => a.type === "credit").map((a) => text(a.id)));
  const known = new Set(l.accounts.map((a) => text(a.id)));
  // A link to an account that no longer exists is no link.
  const movement = (s: Raw): Movement => {
    const m = toMovement(s);
    return m.nexoAccountId && !known.has(m.nexoAccountId) ? { ...m, nexoAccountId: null } : m;
  };
  const entries = ledgerEntries(l);
  const exists = new Set(entries.map((e) => e.id));
  const confirmed = decided.filter((d) => d.review === "confirmed" && typeof d.transaction_id === "string" &&
    exists.has(d.transaction_id));
  const name = String(sharedSettings(l).userName ?? "").trim();
  return reconcile(pending.map(movement), entries, {
    linkedIds: new Set(confirmed.map((d) => String(d.transaction_id))),
    ownerNames: name.includes(" ") ? [name] : [],
    creditAccounts: credit,
    payments: paymentLegs(entries, credit),
    settled: confirmed.filter((d) => Number(d.amount_cents) > 0)
      .map((d) => ({ movement: movement(d), transactionId: String(d.transaction_id) })),
    rules: rules(l),
    recurring: recurringDue(l),
    receivables: openReceivables(l.lended ?? [], l.lendedPeople ?? []),
    now,
  });
}

/// What the assistant should do about one movement, in a sentence.
function advice(m: Match, canWrite: boolean): string {
  switch (m.resolution) {
    case "linked":
      return "Já está lançado: o app liga sozinho. Não confirme (criaria outro lançamento).";
    case "maybe":
      return "Parece o mesmo lançamento. Se for, use link_suggestion; se forem gastos diferentes, confirm_suggestion com allow_duplicate.";
    case "internal":
      return "Dinheiro entre contas suas que somam na mesma conta do Nexo: o app tira da fila sem lançar.";
    case "ownTransfer":
      return m.waiting
        ? "Transferência sua; o outro lado ainda pode chegar do outro banco. Espere um dia."
        : canWrite && m.automatic
        ? "Transferência entre contas suas: o app registra sozinho no celular."
        : "Transferência entre contas suas: confirm_suggestion_as_transfer.";
    case "ownName":
      return m.waiting
        ? "Para o seu próprio nome; o outro lado ainda pode chegar. Espere um dia."
        : "Para o seu próprio nome em um lugar que o Nexo não vê: confirm_suggestion_as_transfer, ou ignore se não quer registrar.";
    case "invoicePayment":
      return "Pagamento de fatura: pay_card_invoice (não é gasto). O outro lado do par sai junto.";
    case "reversal":
      return "Pagamento e estorno que se anulam: o app tira os dois da fila.";
    case "reserve":
      return "Movimento de reserva do banco: não é gasto; o app tira da fila.";
    case "yield":
      return m.automatic
        ? "Rendimento: o app lança sozinho como receita (ou ignora, conforme a escolha no app)."
        : "Rendimento acima do que o app lança sozinho: confirm_suggestion como receita.";
    case "iof":
      return m.automatic
        ? "IOF da compra internacional: o app soma à compra."
        : "IOF de compra internacional: link_suggestion com add_amount na compra, ou confirm_suggestion separado.";
    case "rule":
      return m.automatic
        ? "Uma regra com 'lançar sozinho' cobre este movimento: o app registra no celular."
        : "Uma regra sugere a categoria: confirm_suggestion.";
    case "recurring":
      return "É a ocorrência em aberto de uma recorrente (recurring): confirm_suggestion com recurring_id paga a recorrente " +
        "com o valor e o dia do banco. Não use pay_recurring nem confirme como lançamento solto: a recorrente ficaria em aberto.";
    case "receivable":
      return m.automatic
        ? "Alguém pagou de volta a parte de uma conta dividida: o app registra o recebimento no celular (não é renda)."
        : "Parece alguém pagando de volta a parte de uma conta dividida: confirme no app, em Para revisar (não é renda).";
    default:
      return "Novo: confirm_suggestion se for real, ignore_suggestions se não for.";
  }
}

/// The list the assistant reads: what still needs a decision, and what the
/// app settles by itself (so nobody confirms it twice).
export function describe(l: Ledger, pending: Raw[], matches: Match[], limit: number) {
  const byId = new Map(l.transactions.map((t) => [text(t.id), t]));
  const names = new Map(l.accounts.map((a) => [text(a.id), text(a.name)]));
  const categories = new Map(l.categories.map((c) => [text(c.id), text(c.name)]));
  const recurrings = new Map(l.recurring.map((r) => [text(r.id), r]));
  const people = new Map((l.lendedPeople ?? []).map((p) => [text(p.id), text(p.name)]));
  const receivable = (id: string) => {
    const r = (l.lended ?? []).find((x) => text(x.id) === id);
    return r
      ? { id, person: people.get(text(r.person_id)), amount: money(cents(num(r.amount))), since: day(text(r.date)), notes: text(r.notes) || undefined }
      : undefined;
  };
  const match = new Map(matches.map((m) => [m.id, m]));
  const entry = (id?: string) => {
    const t = id ? byId.get(id) : undefined;
    return t
      ? { id: text(t.id), description: text(t.description), date: day(text(t.date)), account: names.get(text(t.account_id)) }
      : undefined;
  };
  const row = (s: Raw) => {
    const m = match.get(String(s.id))!;
    return {
      id: s.id, bank: s.bank, date: movementDate(Number(s.occurred_at)),
      amount: money(Number(s.amount_cents)), kind: s.kind, medium: s.medium === "credit" ? "cartão" : "conta",
      direction: s.direction === "in" ? "entrada" : s.direction === "out" ? "saída" : undefined,
      description: s.description, counterparty: str(s.counterparty) ?? undefined,
      settled: s.settled, installment: s.installment ?? undefined,
      nexo_account: str(s.nexo_account_id) ? names.get(String(s.nexo_account_id)) : undefined,
      status: resolutionLabel[m.resolution], resolution: m.resolution,
      already_recorded: m.resolution === "linked"
        ? { ...entry(m.transactionId), account_mismatch: m.wrongAccount === true || undefined }
        : undefined,
      maybe_recorded: m.resolution === "maybe" ? { ...entry(m.transactionId), account_mismatch: m.wrongAccount === true || undefined } : undefined,
      purchase: m.resolution === "iof" ? entry(m.transactionId) : undefined,
      pair_id: m.pairId, waiting_other_side: m.waiting === true || undefined,
      from_account: m.fromAccountId ? names.get(m.fromAccountId) : undefined,
      to_account: m.toAccountId ? names.get(m.toAccountId) : undefined,
      suggested_category: m.categoryId ? { id: m.categoryId, name: categories.get(m.categoryId) } : undefined,
      recurring: m.recurringId && recurrings.get(m.recurringId)
        ? {
          id: m.recurringId, name: text(recurrings.get(m.recurringId)!.name),
          expected_date: day(text(recurrings.get(m.recurringId)!.next_date)),
          expected_amount: money(cents(num(recurrings.get(m.recurringId)!.amount))),
        }
        : undefined,
      receivable: m.receivableId ? receivable(m.receivableId) : undefined,
      what_to_do: advice(m, true),
    };
  };
  const open = pending.filter((s) => !match.get(String(s.id))!.automatic);
  const auto = pending.filter((s) => match.get(String(s.id))!.automatic);
  const reasons: Record<string, number> = {};
  for (const s of auto) {
    const label = resolutionLabel[match.get(String(s.id))!.resolution];
    reasons[label] = (reasons[label] ?? 0) + 1;
  }
  return {
    suggestions: open.slice(0, limit).map(row),
    more: open.length > limit ? open.length - limit : undefined,
    settled_by_app: auto.length
      ? { count: auto.length, by_reason: reasons, items: auto.slice(0, Math.min(limit, 20)).map(row) }
      : undefined,
  };
}

/// One Nexo account against what its banks sent in a period: what the bank
/// has and the Nexo does not, what the Nexo has and the bank does not, and
/// how much of the difference between the two balances that explains.
/// [movements]: every bank movement of the period, pending or decided.
export function reconcileAccount(l: Ledger, movements: Raw[], accountId: string, from: string, to: string,
  bankBalanceCents: number | null, nexoBalanceCents: number, now: number,
  inPeriod: (s: Raw) => boolean = () => true) {
  // What the bank stopped returning is not in the bank any more: not "only
  // in the bank", and an entry made for it is "only in the Nexo".
  const pending = movements.filter((s) => s.review === "pending" && s.vanished !== true);
  const decided = movements.filter((s) => s.review !== "pending");
  // Pairs cross accounts: everything pending is classified, then this
  // account's side is read.
  const matches = new Map(classify(l, pending, decided, now).map((m) => [m.id, m]));
  const mine = (s: Raw) => str(s.nexo_account_id) === accountId && inPeriod(s);
  const signed = (s: Raw) => (direction(toMovement(s)) === "in" ? 1 : -1) * Number(s.amount_cents);
  const metas = metadataIndex(l);
  const names = new Map(l.accounts.map((a) => [text(a.id), text(a.name)]));

  // Entries a bank movement already answers for.
  const answered = new Set<string>();
  for (const d of decided) {
    if (typeof d.transaction_id === "string" && d.transaction_id && d.vanished !== true) answered.add(d.transaction_id);
  }
  for (const m of matches.values()) if (m.resolution === "linked" && m.transactionId) answered.add(m.transactionId);

  // Not money that is missing: it cancels out, or it is not this account's.
  const neutral = new Set(["linked", "internal", "reversal", "reserve"]);
  const missing: Record<string, unknown>[] = [], maybe: Record<string, unknown>[] = [];
  let missingCents = 0, ignoredCents = 0, ignoredCount = 0;
  for (const s of pending.filter(mine)) {
    const m = matches.get(String(s.id))!;
    if (neutral.has(m.resolution)) continue;
    const item = {
      id: s.id, date: movementDate(Number(s.occurred_at)), amount: money(signed(s)), description: s.description,
      bank: s.bank, status: resolutionLabel[m.resolution], what_to_do: advice(m, true),
    };
    if (m.resolution === "maybe") {
      const t = l.transactions.find((x) => text(x.id) === m.transactionId);
      maybe.push({ ...item, entry: t ? { id: text(t.id), description: text(t.description), date: day(text(t.date)) } : undefined });
    } else {
      missing.push(item);
      missingCents += signed(s);
    }
  }
  // Ignored by the person: the bank moved the money and the Nexo did not.
  for (const s of decided.filter(mine)) {
    if (s.review !== "ignored") continue;
    ignoredCents += signed(s);
    ignoredCount++;
  }

  const only: Record<string, unknown>[] = [];
  let onlyCents = 0;
  for (const t of l.transactions) {
    const d = day(text(t.date));
    if (text(t.account_id) !== accountId || d < from || d > to || answered.has(text(t.id))) continue;
    const m = meta(metas.get(text(t.id)));
    // Has not left the account yet, or never moves its balance.
    if (m.status === "pending" || metas.get(text(t.id))?.affects_balance === 0) continue;
    const value = (t.type === "income" ? 1 : -1) * cents(num(t.amount));
    only.push({
      id: text(t.id), date: d, amount: money(value), description: text(t.description),
      kind: m.source === "opening_balance" ? "ajuste de saldo" : m.source.startsWith("transfer:") ? "transferência"
        : m.source.startsWith("investment") ? "investimento" : t.type === "income" ? "receita" : "despesa",
    });
    onlyCents += value;
  }
  only.sort((a, b) => String(a.date).localeCompare(String(b.date)));

  const difference = bankBalanceCents == null ? null : bankBalanceCents - nexoBalanceCents;
  // The bank moved what was ignored too; the Nexo did not.
  const explained = missingCents + ignoredCents - onlyCents;
  return {
    account_id: accountId, account: names.get(accountId), from, to,
    bank_balance: bankBalanceCents == null ? null : money(bankBalanceCents), nexo_balance: money(nexoBalanceCents),
    difference: difference == null ? null : money(difference),
    in_bank_not_in_nexo: { count: missing.length, total: money(missingCents), items: missing.slice(0, 60) },
    in_nexo_not_in_bank: { count: only.length, total: money(onlyCents), items: only.slice(0, 60) },
    maybe_recorded: maybe.length ? maybe.slice(0, 30) : undefined,
    ignored_bank_movements: ignoredCount ? { count: ignoredCount, total: money(ignoredCents) } : undefined,
    explained_by_period: money(explained),
    unexplained: difference == null ? null : money(difference - explained),
    reading: difference == null
      ? "Sem saldo do banco para esta conta (nenhuma conta do Open Finance vinculada): só a comparação de movimentos."
      : difference === 0
      ? "O saldo do Nexo é igual ao do banco."
      : difference === explained
      ? "A diferença é exatamente o que está listado: lance o que falta (ou ligue ao que já existe) e confira o que só o Nexo tem."
      : "A diferença não fecha só com este período: pode haver movimento anterior, lançamento em outra conta do Nexo, movimento ignorado ou dado do banco atrasado. Amplie o período antes de ajustar o saldo.",
    note: "Sinal: positivo entra na conta, negativo sai. in_bank_not_in_nexo são movimentos do banco ainda sem lançamento; in_nexo_not_in_bank são lançamentos pagos do período que nenhum movimento do banco confirma (dinheiro vivo, lançado à mão em duplicidade, ou dia ainda não enviado pelo banco). ignored_bank_movements são movimentos que a pessoa descartou: o banco mexeu no dinheiro e o Nexo não, e entram na conta da diferença. Só use adjust_account_balance depois de entender a diferença.",
  };
}
