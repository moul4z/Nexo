// One refresh of a person's Pluggy connections: read accounts and recent
// transactions, turn them into suggestions and store them with the tested
// merge rules. Read-only towards Pluggy; never creates money in the ledger.
import {
  type AccountSnapshot, type BillSnapshot, type ItemHealth, latestMovementAt, isSkip, itemHealth, merge, type PluggyAccount,
  type MovementSnapshot, type PluggyBill, type PluggyInvestment, type PluggyInvestmentMovement, type PluggyTransaction, type PositionSnapshot, type Suggestion, toAccountSnapshot,
  toBillSnapshot, toMovementSnapshot, toPositionSnapshot, toSuggestion,
} from "./normalize.ts";
import { PluggyError } from "./pluggy.ts";

export interface Source {
  item(id: string): Promise<Record<string, unknown>>;
  accounts(itemId: string): Promise<PluggyAccount[]>;
  transactions(accountId: string, dateFrom: string): Promise<PluggyTransaction[]>;
  /// Official invoices of a card (optional).
  bills?(accountId: string): Promise<PluggyBill[]>;
  /// Investment positions of the connection (optional).
  investments?(itemId: string): Promise<PluggyInvestment[]>;
  /// Purchases, sales and income of one of them (optional).
  investmentMovements?(id: string, dateFrom: string): Promise<PluggyInvestmentMovement[]>;
}

export interface StoredItem { item_id: string; label: string; last_fetch_at: string | null }
export type Stored = Suggestion & { review: "pending" | "confirmed" | "ignored" };
export type Row = Suggestion & { action: "insert" | "update" | "flag_changed" | "annotate" };

export interface Store {
  items(owner: string): Promise<StoredItem[]>;
  stored(owner: string, ids: string[]): Promise<Stored[]>;
  store(owner: string, itemId: string, health: ItemHealth, rows: Row[]): Promise<number>;
  /// Latest balances and card limits of the item (optional: older servers).
  accounts?(owner: string, itemId: string, updatedAt: string | null, rows: AccountSnapshot[]): Promise<void>;
  /// Official invoices of one card; the bank's list replaces the kept one.
  bills?(owner: string, accountId: string, rows: BillSnapshot[]): Promise<void>;
  /// Investment positions of the item; what is missing is no longer held.
  positions?(owner: string, itemId: string, rows: PositionSnapshot[]): Promise<void>;
  /// Purchases, sales and income of the investments; added, never removed.
  movements?(owner: string, itemId: string, rows: MovementSnapshot[]): Promise<void>;
  /// After a complete read: pending movements of these accounts, inside the
  /// period, that the bank no longer returns are marked (never deleted);
  /// the ones it returns again are unmarked. Returns how many were marked.
  vanish?(owner: string, itemId: string, accountIds: string[], seen: string[], fromMs: number): Promise<number>;
}

export interface ItemResult {
  item_id: string;
  label: string;
  health: ItemHealth | null;
  fetched: boolean;
  written: number;
  skipped: number;
  /// Official invoices read per card, or the error code. Never amounts.
  bills?: (number | string)[];
  /// Investment positions read, or the error code. Never amounts.
  positions?: number | string;
  /// Purchases, sales and income read, or the error code.
  movements?: number | string;
  /// Pending movements the bank stopped returning in this read.
  vanished?: number;
}

/// Meu Pluggy refreshes once a day; reading more often only costs requests.
export const minIntervalMs = 60 * 60 * 1000;
/// Suggestions older than this are not useful to review any more.
export const windowDays = 35;
/// Purchases, sales and income go back further: the portfolio is checked by
/// what was bought in the last year.
export const movementDays = 400;
const maxInvestments = 100;
/// One request for each investment: past this, what was read is kept and the
/// rest waits, so the movements of the accounts are never lost to a timeout.
export const movementBudgetMs = 40 * 1000;

/// The start of the period in which a missing pending movement counts as
/// gone: the first day asked, in Brasília, plus two days, so a movement at
/// the edge (a date the bank reads in another time zone) is never marked.
export function vanishFrom(dateFrom: string): number {
  return Date.parse(`${dateFrom}T00:00:00-03:00`) + 2 * 86400000;
}

export async function syncOwner(owner: string, source: Source, store: Store,
  options: { now?: Date; force?: boolean; only?: string } = {}): Promise<ItemResult[]> {
  const now = options.now ?? new Date();
  const dateFrom = new Date(now.getTime() - windowDays * 86400000).toISOString().slice(0, 10);
  const results: ItemResult[] = [];
  for (const item of await store.items(owner)) {
    if (options.only && item.item_id !== options.only) continue;
    const last = item.last_fetch_at ? Date.parse(item.last_fetch_at) : NaN;
    // Even a forced refresh waits a few minutes between reads of one item.
    const wait = options.force ? 5 * 60 * 1000 : minIntervalMs;
    if (!isNaN(last) && now.getTime() - last < wait) {
      results.push({ item_id: item.item_id, label: item.label, health: null, fetched: false, written: 0, skipped: 0 });
      continue;
    }
    let health: ItemHealth;
    const incoming: Suggestion[] = [];
    const seen: string[] = [];
    const accountIds: string[] = [];
    const snapshots: AccountSnapshot[] = [];
    let updatedAt: string | null = null;
    let skipped = 0;
    const bills: (number | string)[] = [];
    const cardBills = new Map<string, BillSnapshot[]>();
    let held: PositionSnapshot[] | null = null;
    let positions: number | string | undefined;
    let moved: MovementSnapshot[] | null = null;
    let movements: number | string | undefined;
    try {
      const raw = await source.item(item.item_id);
      health = itemHealth(raw as Parameters<typeof itemHealth>[0], now);
      for (const account of await source.accounts(item.item_id)) {
        const snapshot = toAccountSnapshot(account);
        if (snapshot) snapshots.push(snapshot);
        if (account.type === "CREDIT" && source.bills) {
          try {
            const rows = (await source.bills(account.id)).map(toBillSnapshot)
              .filter((b): b is BillSnapshot => b !== null)
              .sort((a, b) => b.due_date.localeCompare(a.due_date)).slice(0, 24);
            cardBills.set(account.id, rows);
            bills.push(rows.length);
          } catch (error) {
            // Official invoices are a check, never required: whatever went
            // wrong with them, the movements are still read.
            bills.push(failureCode(error));
          }
        }
        const txs = await source.transactions(account.id, dateFrom);
        accountIds.push(account.id);
        const latest = latestMovementAt(txs);
        if (latest && (!updatedAt || latest > updatedAt)) updatedAt = latest;
        for (const tx of txs) {
          const s = toSuggestion(tx, account);
          seen.push(s.external_id);
          if (isSkip(s)) skipped++;
          else incoming.push(s);
        }
      }
      // A lapsed authorization answers with empty lists: that is not a sale.
      if (source.investments && health.state !== "reconnect") {
        try {
          const found = await source.investments(item.item_id);
          held = found.map(toPositionSnapshot).filter((p): p is PositionSnapshot => p !== null);
          positions = held.length;
          health = { ...health, investments: { found: found.length, held: held.length } };
          if (source.investmentMovements && store.movements) {
            try {
              const since = new Date(now.getTime() - movementDays * 86400000).toISOString().slice(0, 10);
              const rows: MovementSnapshot[] = [];
              // The sold ones too: their sale is what may be missing.
              const started = Date.now();
              for (const i of found.slice(0, maxInvestments)) {
                if (Date.now() - started > movementBudgetMs) break;
                for (const m of await source.investmentMovements(i.id, since)) {
                  const row = toMovementSnapshot(m, i);
                  if (row) rows.push(row);
                }
              }
              moved = rows;
              movements = rows.length;
              health = { ...health, movements: { found: rows.length } };
            } catch (error) {
              movements = failureCode(error);
              health = { ...health, movements: { error: movements } };
            }
          }
        } catch (error) {
          // Like the invoices: a comparison, never required.
          held = null;
          positions = failureCode(error);
          health = { ...health, investments: { error: positions } };
        }
      }
    } catch (error) {
      // Whatever failed (Pluggy's answer, the network, a time limit, data in
      // a shape nobody expected), it failed for this bank only: it is
      // marked and the others are still read.
      const missing = error instanceof PluggyError && error.status === 404;
      health = {
        state: missing ? "reconnect" : "error",
        message: missing
          ? "Conexão não encontrada no Pluggy. Confira o identificador ou reconecte pelo Meu Pluggy."
          : `Não foi possível ler este banco agora (${failureCode(error)}). Os dados já recebidos continuam.`,
      };
      try {
        await store.store(owner, item.item_id, health, []);
      } catch {
        // The result below still tells the app; the next read tries again.
      }
      results.push({ item_id: item.item_id, label: item.label, health, fetched: false, written: 0, skipped: 0 });
      continue;
    }
    try {
      const known = new Map<string, Stored>();
      for (let i = 0; i < incoming.length; i += 500) {
        for (const s of await store.stored(owner, incoming.slice(i, i + 500).map((r) => r.external_id))) {
          known.set(s.external_id, s);
        }
      }
      const rows: Row[] = [];
      for (const s of incoming) {
        const { action, row } = merge(known.get(s.external_id), s);
        if (action !== "keep") rows.push({ ...row, action });
      }
      let written = 0;
      for (let i = 0; i < Math.max(rows.length, 1); i += 500) {
        written += await store.store(owner, item.item_id, health, rows.slice(i, i + 500));
      }
      if (store.accounts) await store.accounts(owner, item.item_id, updatedAt, snapshots);
      // After the accounts: each bill belongs to a stored card.
      if (store.bills) for (const [accountId, rows] of cardBills) await store.bills(owner, accountId, rows);
      if (store.positions && held) {
        try {
          await store.positions(owner, item.item_id, held);
        } catch {
          positions = "não guardadas";
        }
      }
      if (store.movements && moved) {
        try {
          for (let i = 0; i < moved.length; i += 500) await store.movements(owner, item.item_id, moved.slice(i, i + 500));
        } catch {
          movements = "não guardados";
        }
      }
      // Every account of the item was read in full (a partial page throws
      // above), so what is missing from this answer is really missing.
      let vanished: number | undefined;
      if (store.vanish) {
        try {
          vanished = await store.vanish(owner, item.item_id, accountIds, seen, vanishFrom(dateFrom));
        } catch {
          // A server without the migration: the movements are kept anyway.
        }
      }
      results.push({
        item_id: item.item_id, label: item.label, health, fetched: true, written, skipped,
        bills: bills.length ? bills : undefined, vanished: vanished || undefined, positions, movements,
      });
    } catch (error) {
      // Read, but not kept (the database refused or did not answer): the
      // same, for this bank only. Storing is idempotent, so the next read
      // stores what is missing.
      results.push({
        item_id: item.item_id, label: item.label, fetched: false, written: 0, skipped,
        health: {
          state: "error",
          message: `Os dados deste banco foram lidos, mas não puderam ser guardados agora (${failureCode(error)}). Tente de novo mais tarde.`,
        },
      });
    }
  }
  return results;
}

/// A short code for what went wrong, never the text of the error (it may
/// carry an address or data): the code of Pluggy or of the database call
/// when the error is only that, otherwise a plain word.
function failureCode(error: unknown): string {
  if (error instanceof PluggyError) return error.message;
  if (!(error instanceof Error)) return "falha inesperada";
  if (error.name === "TimeoutError" || error.name === "AbortError") return "tempo esgotado";
  return /^[a-z_0-9]{1,40}$/.test(error.message) ? error.message : "falha inesperada";
}
