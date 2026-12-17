// Minimal Pluggy API client (read-only). Credentials come from Supabase
// secrets set by the account owner; they never reach the app or logs.
// No payment, Pix or transfer endpoint is called or exposed.
import type { PluggyAccount, PluggyBill, PluggyInvestment, PluggyInvestmentMovement, PluggyTransaction } from "./normalize.ts";

export class PluggyError extends Error {
  readonly status: number;
  readonly retryable: boolean;
  constructor(status: number, retryable: boolean) {
    super(`pluggy_${status}`);
    this.status = status;
    this.retryable = retryable;
  }
}

type Fetch = (url: string, init?: RequestInit) => Promise<Response>;

/// One request to Pluggy may take this long; a bank that never answers must
/// not hold the whole refresh (the function itself has a time limit).
export const requestTimeoutMs = 20_000;

export class PluggyClient {
  private readonly clientId: string;
  private readonly clientSecret: string;
  private readonly fetcher: Fetch;
  private readonly base: string;
  private readonly timeoutMs: number;
  private apiKey: string | null = null;

  constructor(clientId: string, clientSecret: string, fetcher: Fetch = fetch, base = "https://api.pluggy.ai",
    timeoutMs = requestTimeoutMs) {
    this.clientId = clientId;
    this.clientSecret = clientSecret;
    this.fetcher = fetcher;
    this.base = base;
    this.timeoutMs = timeoutMs;
  }

  /// Every request has a time limit and follows no redirect. No answer in
  /// time (504) or no connection (503) is a failure of this read, like any
  /// other answer of Pluggy: the caller marks the bank and goes on.
  private async send(url: string, init: RequestInit): Promise<Response> {
    try {
      return await this.fetcher(url, { ...init, redirect: "error", signal: AbortSignal.timeout(this.timeoutMs) });
    } catch (error) {
      const late = error instanceof Error && (error.name === "TimeoutError" || error.name === "AbortError");
      throw new PluggyError(late ? 504 : 503, true);
    }
  }

  /// The body also has to arrive in time and be JSON.
  private async body<T>(response: Response): Promise<T> {
    try {
      return await response.json() as T;
    } catch (error) {
      const late = error instanceof Error && (error.name === "TimeoutError" || error.name === "AbortError");
      throw new PluggyError(late ? 504 : 502, true);
    }
  }

  private async auth(): Promise<string> {
    const response = await this.send(`${this.base}/auth`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ clientId: this.clientId, clientSecret: this.clientSecret }),
    });
    if (!response.ok) throw new PluggyError(response.status, response.status >= 500);
    const body = await this.body<{ apiKey?: unknown }>(response);
    if (typeof body?.apiKey !== "string") throw new PluggyError(502, true);
    return (this.apiKey = body.apiKey);
  }

  /// GET with one transparent re-authentication when the 2h key expires.
  private async get<T>(path: string): Promise<T> {
    for (let attempt = 0; attempt < 2; attempt++) {
      const key = this.apiKey ?? await this.auth();
      const response = await this.send(`${this.base}${path}`, {
        headers: { "X-API-KEY": key, Accept: "application/json" },
      });
      if (response.status === 401 && attempt === 0) {
        this.apiKey = null;
        continue;
      }
      if (!response.ok) {
        throw new PluggyError(response.status, response.status === 429 || response.status >= 500);
      }
      return await this.body<T>(response);
    }
    throw new PluggyError(401, false);
  }

  item(id: string) {
    return this.get<Record<string, unknown>>(`/items/${encodeURIComponent(id)}`);
  }

  async accounts(itemId: string): Promise<PluggyAccount[]> {
    const page = await this.get<{ results: PluggyAccount[] }>(`/accounts?itemId=${encodeURIComponent(itemId)}`);
    return page.results ?? [];
  }

  /// Cursor pagination of GET /v2/transactions; `next` is appended as-is.
  async transactions(accountId: string, dateFrom: string, maxPages = 50): Promise<PluggyTransaction[]> {
    const all: PluggyTransaction[] = [];
    let query: string | null =
      `?accountId=${encodeURIComponent(accountId)}&dateFrom=${encodeURIComponent(dateFrom)}`;
    for (let page = 0; query && page < maxPages; page++) {
      if (!query.startsWith("?")) throw new PluggyError(502, false);
      const body = await this.get<{ results: PluggyTransaction[]; next: string | null }>(`/v2/transactions${query}`);
      all.push(...(body.results ?? []));
      query = body.next;
    }
    if (query) throw new PluggyError(507, true); // more pages than allowed in one run
    return all;
  }

  /// Investment positions of a connection (cursor pagination). A partial
  /// list is an error: what is missing would look sold.
  async investments(itemId: string, maxPages = 20): Promise<PluggyInvestment[]> {
    const all: PluggyInvestment[] = [];
    let query: string | null = `?itemId=${encodeURIComponent(itemId)}`;
    for (let page = 0; query && page < maxPages; page++) {
      if (!query.startsWith("?")) throw new PluggyError(502, false);
      const body = await this.get<{ results: PluggyInvestment[]; next: string | null }>(`/v2/investments${query}`);
      all.push(...(body.results ?? []));
      query = body.next;
    }
    if (query) throw new PluggyError(507, true);
    return all;
  }

  /// Purchases, sales and income of one investment since [dateFrom].
  async investmentMovements(id: string, dateFrom: string, maxPages = 10): Promise<PluggyInvestmentMovement[]> {
    const all: PluggyInvestmentMovement[] = [];
    let query: string | null = `?dateFrom=${encodeURIComponent(dateFrom)}`;
    for (let page = 0; query && page < maxPages; page++) {
      if (!query.startsWith("?")) throw new PluggyError(502, false);
      const body = await this.get<{ results: PluggyInvestmentMovement[]; next: string | null }>(
        `/v2/investments/${encodeURIComponent(id)}/transactions${query}`);
      all.push(...(body.results ?? []));
      query = body.next;
    }
    if (query) throw new PluggyError(507, true);
    return all;
  }

  /// Official invoices of a card (one page of up to 24; the newest matter).
  async bills(accountId: string): Promise<PluggyBill[]> {
    const page = await this.get<{ results?: PluggyBill[] }>(
      `/bills?accountId=${encodeURIComponent(accountId)}&pageSize=24`);
    return page.results ?? [];
  }
}
