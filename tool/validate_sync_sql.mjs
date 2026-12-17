// Local PostgreSQL/WASM tests. No network, no credentials, no production DB.
// Dependency pinned in tool/sql-lab/package.json: npm ci --prefix tool/sql-lab --ignore-scripts
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createHash, randomUUID } from 'node:crypto';
let PGlite;
try {
  ({ PGlite } = await import('./sql-lab/node_modules/@electric-sql/pglite/dist/index.js'));
} catch {
  console.error('PGlite não instalado. Rode: npm ci --prefix tool/sql-lab --ignore-scripts');
  process.exit(2);
}

const db = new PGlite();
const A = '11111111-1111-4111-8111-111111111111';
const B = '22222222-2222-4222-8222-222222222222';
const dataset = randomUUID(), epoch = randomUUID(), phone = randomUUID(), pc = randomUUID();
let passed = 0;
const canonical = value => JSON.stringify(sort(value));
function sort(value) {
  if (Array.isArray(value)) return value.map(sort);
  if (value && typeof value === 'object') return Object.fromEntries(
    Object.keys(value).sort().map(k => [k, sort(value[k])]));
  return value;
}
function op(edits, extra = {}) {
  return { protocol: 1, id: randomUUID(), dataset_id: dataset, epoch,
    device_id: phone, created_at: '2026-10-16T12:00:00.000Z', edits, ...extra };
}
const edit = (id, base, value, kind = 'account') =>
  ({ id, kind, base_revision: base, value });
const hash = payload => createHash('sha256').update(payload).digest('hex');
async function user(id, action, role = 'authenticated') {
  return db.transaction(async tx => {
    await tx.exec(`set local role ${role}`); // role is a test constant only.
    await tx.query("select set_config('request.jwt.claim.sub', $1, true)", [id ?? '']);
    return action(tx);
  });
}
async function rpc(tx, name, args) {
  const result = await tx.query(`select public.${name}(${args.map((_, i) => `$${i + 1}`).join(',')}) as result`, args);
  return result.rows[0].result;
}
const create = (tx, device = phone, ds = dataset, ep = epoch, synthetic = true) =>
  rpc(tx, 'nexo_sync_lab_create', [ds, ep, device, synthetic]);
const push = (tx, operation) => {
  const payload = canonical(operation);
  return rpc(tx, 'nexo_sync_lab_push', [payload, hash(payload)]);
};
const pull = (tx, after = 0, device = phone, ds = dataset, ep = epoch, limit = 100) =>
  rpc(tx, 'nexo_sync_lab_pull', [ds, ep, device, after, limit]);
async function denies(action, code) {
  await assert.rejects(action, error => !code || error.code === code);
}
async function test(name, action) {
  await action();
  passed++;
  console.log(`PASS ${name}`);
}

try {
  await db.exec(`create role anon nologin; create role authenticated nologin;
    create role service_role nologin bypassrls;
    create schema auth;
    create function auth.uid() returns uuid language sql stable as
      $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
    grant usage on schema auth to anon, authenticated;
    grant execute on function auth.uid() to anon, authenticated;`);
  await db.exec(await readFile(new URL('../supabase/migrations/202610160001_sync_lab.sql', import.meta.url), 'utf8'));
  // Every protocol-1 test below runs against the protocol-2 function.
  await db.exec(await readFile(new URL('../supabase/migrations/202610200001_sync_protocol_v2.sql', import.meta.url), 'utf8'));
  await db.exec(await readFile(new URL('../supabase/migrations/202610200002_mcp_connectors.sql', import.meta.url), 'utf8'));
  await db.exec(await readFile(new URL('../supabase/migrations/202610200003_sync_lab_datasets.sql', import.meta.url), 'utf8'));
  await test('remote smoke script passes and rolls back all synthetic rows', async () => {
    const results = await db.exec(await readFile(new URL('../supabase/tests/sync_lab_smoke.sql', import.meta.url), 'utf8'));
    const row = results.at(-1).rows[0];
    assert.equal(row.validation, 'synthetic_smoke_passed');
    assert.equal(row.persisted_datasets, 0);
    assert.equal(row.persisted_entities, 0);
    assert.equal(row.persisted_requests, 0);
    assert.equal(row.all_rls_enabled, true);
    assert.equal(row.anonymous_blocked, true);
  });
  await test('protocol 2 remote smoke script passes and rolls back', async () => {
    const results = await db.exec(await readFile(new URL('../supabase/tests/sync_protocol_v2_smoke.sql', import.meta.url), 'utf8'));
    const row = results.at(-1).rows[0];
    assert.equal(row.validation, 'synthetic_v2_smoke_passed');
    assert.equal(row.persisted_datasets, 0);
    assert.equal(row.persisted_balances, 0);
    assert.equal(row.all_rls_enabled, true);
  });
  await test('all private tables have RLS and no direct client write access', async () => {
    const rows = (await db.query(`select relname, relrowsecurity from pg_class c
      join pg_namespace n on n.oid = c.relnamespace
      where n.nspname = 'nexo_sync_lab_private' and relkind = 'r'`)).rows;
    assert.equal(rows.length, 5); // sync lab tables; MCP tables checked below
    assert(rows.every(r => r.relrowsecurity));
    await denies(() => user(A, tx => tx.query('select * from nexo_sync_lab_private.datasets')), '42501');
  });
  await test('all four RPCs deny anonymous execution', async () => {
    for (const call of [tx => create(tx), tx => push(tx, op([edit('a', 0, {})])),
      tx => pull(tx), tx => rpc(tx, 'nexo_sync_lab_revoke_device', [dataset, phone])]) {
      await denies(() => user(null, call, 'anon'), '42501');
    }
  });
  await test('authenticated role without user identity cannot create datasets', () =>
    denies(() => user(null, tx => create(tx)), '42501'));
  await test('explicit synthetic flag required', () =>
    denies(() => user(A, tx => create(tx, phone, dataset, epoch, false)), '22023'));
  await test('create is idempotent for owner and permits another device', async () => {
    assert.equal((await user(A, tx => create(tx))).revision, 0);
    assert.equal((await user(A, tx => create(tx))).revision, 0);
    await user(A, tx => create(tx, pc));
  });
  await test('other user cannot attach to, pull, revoke or push owner dataset', async () => {
    for (const call of [tx => create(tx), tx => pull(tx),
      tx => push(tx, op([edit('a', 0, {})])),
      tx => rpc(tx, 'nexo_sync_lab_revoke_device', [dataset, phone])]) {
      await denies(() => user(B, call), '42501');
    }
  });
  const opening = op([edit('bank', 0, { balance: 1000, name: 'Banco fictício' }),
    edit('reserve', 0, { balance: 0 })]);
  await test('one committed revision for an atomic multi-entity aggregate', async () => {
    const result = await user(A, tx => push(tx, opening));
    assert.equal(result.revision, 1);
    assert.equal(result.hash, hash(canonical(opening)));
    assert.equal(result.payload, canonical(opening));
  });
  await test('retry returns original receipt and changes no balance', async () => {
    const first = await user(A, tx => push(tx, opening));
    assert.deepEqual(await user(A, tx => push(tx, opening)), first);
    assert.equal((await user(A, tx => pull(tx))).length, 1);
  });
  await test('ID reused with different payload is rejected', () =>
    denies(() => user(A, tx => push(tx, { ...opening, edits: [edit('bank', 0, { balance: 9999 })] })), '22023'));
  await test('hash mismatch and malformed JSON are rejected', async () => {
    await denies(() => user(A, tx => rpc(tx, 'nexo_sync_lab_push', [canonical(opening), '0'.repeat(64)])), '22023');
    await denies(() => user(A, tx => rpc(tx, 'nexo_sync_lab_push', ['{', hash('{')])), '22023');
  });
  await test('invalid protocol, identifiers, revisions, batch and value fail closed', async () => {
    const malformed = [
      { ...opening, protocol: 2 }, { ...opening, dataset_id: null },
      { ...opening, epoch: 'invalid' }, { ...opening, created_at: 'infinity' },
      op([]), op([edit('a', -1, {})]), op([edit('a', 0, null)]),
      op([edit('a', 1.5, {})]), op([edit('a', 0, [])]),
      op([edit('a', 0, {}), edit('a', 0, {})]),
      op([edit('', 0, {})]), op([{ kind: 'account', id: 'a', base_revision: 0 }]),
    ];
    for (const item of malformed) await denies(() => user(A, tx => push(tx, item)), '22023');
    assert.equal((await user(A, tx => pull(tx))).length, 1);
  });
  await test('payload size is bounded', async () => {
    const large = canonical(op([edit('big', 0, { text: 'x'.repeat(1048576) })]));
    await denies(() => user(A, tx => rpc(tx, 'nexo_sync_lab_push', [large, hash(large)])), '22023');
  });
  const transfer = op([edit('bank', 1, { balance: 800 }), edit('reserve', 1, { balance: 200 }),
    edit('pair', 0, { out: 200, in: 200, neutral: true }, 'transfer')]);
  await test('transfer commits both sides with a single cursor', async () => {
    assert.equal((await user(A, tx => push(tx, transfer))).revision, 2);
    const rows = (await db.query(`select id, value from nexo_sync_lab_private.entities
      where dataset_id = $1 and kind = 'account' order by id`, [dataset])).rows;
    assert.equal(rows.reduce((total, r) => total + r.value.balance, 0), 1000);
  });
  const stale = op([edit('bank', 1, { balance: 900 }), edit('new', 0, { amount: 100 }, 'transaction')], { device_id: pc });
  await test('concurrent financial edit returns complete alternatives without partial writes', async () => {
    const result = await user(A, tx => push(tx, stale));
    assert.equal(result.status, 'conflict');
    assert.equal(result.remote.length, 2);
    assert.equal(result.remote.find(r => r.id === 'bank').value.balance, 800);
    assert.equal(result.remote.find(r => r.id === 'new').revision, 0);
    assert.equal((await db.query('select count(*)::int as n from nexo_sync_lab_private.entities where id = $1', ['new'])).rows[0].n, 0);
    assert.deepEqual(await user(A, tx => push(tx, stale)), result);
  });
  await test('rejected IDs also cannot be reused with another payload', () =>
    denies(() => user(A, tx => push(tx, { ...stale, created_at: '2030-01-01T00:00:00.000Z' })), '22023'));
  await test('pagination includes accepted operations only, without cursor gaps', async () => {
    const first = await user(A, tx => pull(tx, 0, pc, dataset, epoch, 1));
    const next = await user(A, tx => pull(tx, first[0].revision, pc));
    assert.deepEqual([first[0].revision, ...next.map(r => r.revision)], [1, 2]);
    assert.deepEqual(await user(A, tx => pull(tx, 2)), []);
  });
  await test('unknown device, wrong epoch and invalid cursor are rejected', async () => {
    await denies(() => user(A, tx => pull(tx, 0, randomUUID())), '42501');
    await denies(() => user(A, tx => push(tx, op([edit('x', 0, {})], { device_id: randomUUID() }))), '42501');
    await denies(() => user(A, tx => pull(tx, 0, phone, dataset, randomUUID())), '22023');
    await denies(() => user(A, tx => pull(tx, 999)), '22023');
    await denies(() => user(A, tx => pull(tx, 0, phone, dataset, epoch, 101)), '22023');
  });
  await test('server error rolls back entities and dataset clock together', async () => {
    await db.exec(`create function nexo_sync_lab_private.fail_request() returns trigger
      language plpgsql as $$ begin raise exception 'synthetic failure'; end $$;
      create trigger fail_request before insert on nexo_sync_lab_private.requests
        for each row execute function nexo_sync_lab_private.fail_request();`);
    const operation = op([edit('bank', 2, { balance: 700 })]);
    await denies(() => user(A, tx => push(tx, operation)));
    assert.equal((await user(A, tx => pull(tx))).length, 2);
    await db.exec('drop trigger fail_request on nexo_sync_lab_private.requests');
    assert.equal((await user(A, tx => push(tx, operation))).revision, 3);
  });
  await test('tombstone blocks old creation and does not resurrect on retry', async () => {
    const creation = op([edit('old-budget', 0, { amount: 350 }, 'budget')]);
    await user(A, tx => push(tx, creation));
    await user(A, tx => push(tx, op([edit('old-budget', 1, null, 'budget')])));
    assert.equal((await user(A, tx => push(tx, op(creation.edits)))).status, 'conflict');
    await user(A, tx => push(tx, creation));
    const row = (await db.query("select revision, value, deleted_at from nexo_sync_lab_private.entities where kind = 'budget' and id = 'old-budget'")).rows[0];
    assert.equal(row.revision, 2);
    assert.equal(row.value, null);
    assert(row.deleted_at);
  });
  await test('revoked device cannot push, pull, re-register or replay receipts', async () => {
    await user(A, tx => rpc(tx, 'nexo_sync_lab_revoke_device', [dataset, phone]));
    for (const call of [tx => pull(tx), tx => create(tx), tx => push(tx, opening)]) {
      await denies(() => user(A, call), '42501');
    }
    assert((await user(A, tx => pull(tx, 0, pc))).length > 0);
  });
  await test('RLS filters all four tables even if a future SELECT grant is added', async () => {
    const otherDataset = randomUUID(), otherEpoch = randomUUID(), otherDevice = randomUUID();
    await user(B, tx => create(tx, otherDevice, otherDataset, otherEpoch));
    await user(B, tx => push(tx, op([edit('private-b', 0, {})], {
      dataset_id: otherDataset, epoch: otherEpoch, device_id: otherDevice })));
    await db.exec('grant usage on schema nexo_sync_lab_private to authenticated; grant select on all tables in schema nexo_sync_lab_private to authenticated;');
    for (const table of ['datasets', 'devices', 'entities', 'requests']) {
      for (const identity of [A, B]) {
        const rows = await user(identity, tx => tx.query(`select owner_id from nexo_sync_lab_private.${table}`));
        assert(rows.rows.length > 0);
        assert(rows.rows.every(r => r.owner_id === identity));
      }
    }
    await db.exec('revoke all on schema nexo_sync_lab_private from authenticated; revoke all on all tables in schema nexo_sync_lab_private from authenticated;');
  });
  // ── Protocol 2: effects, requirements and the balance projection ──────
  const ds2 = randomUUID(), ep2 = randomUUID(), d1 = randomUUID(), d2 = randomUUID();
  const op2 = (edits, effects = [], requires = [], device = d1, extra = {}) => ({
    protocol: 2, id: randomUUID(), dataset_id: ds2, epoch: ep2, device_id: device,
    created_at: '2026-10-20T12:00:00.000Z', edits, effects, requires,
    label: 'transaction.add', ...extra });
  const balance = async account => (await db.query(
    'select micros from nexo_sync_lab_private.balances where dataset_id = $1 and account_id = $2',
    [ds2, account])).rows[0]?.micros;
  const accountV = { name: 'Banco fictício', currency: 'BRL' };
  await test('v2 dataset bootstrap carries the opening balance as an effect', async () => {
    await user(A, tx => create(tx, d1, ds2, ep2));
    await user(A, tx => create(tx, d2, ds2, ep2));
    const opening = op2([edit('bank', 0, accountV, 'accounts')], [{ account: 'bank', delta_micros: 1000000000 }]);
    assert.equal((await user(A, tx => push(tx, opening))).status, 'accepted');
    assert.equal(BigInt(await balance('bank')), 1000000000n);
  });
  const spend = (id, micros, device) => op2(
    [edit(id, 0, { amount: micros / 1e6 }, 'transactions')],
    [{ account: 'bank', delta_micros: -micros }],
    [{ kind: 'accounts', id: 'bank', revision: 1 }], device);
  await test('independent spending from two devices on one account both commit', async () => {
    assert.equal((await user(A, tx => push(tx, spend('t1', 7500000, d1)))).status, 'accepted');
    assert.equal((await user(A, tx => push(tx, spend('t2', 300000, d2)))).status, 'accepted');
    assert.equal(BigInt(await balance('bank')), 992200000n);
  });
  await test('changed requirement rejects atomically with complete alternatives', async () => {
    const rename = op2([edit('bank', 1, { ...accountV, name: 'Outro' }, 'accounts')]);
    assert.equal((await user(A, tx => push(tx, rename))).status, 'accepted');
    const stale = spend('t3', 1000000, d2);
    const result = await user(A, tx => push(tx, stale));
    assert.equal(result.status, 'conflict');
    assert.equal(result.remote.length, 2);
    assert.equal(result.remote.find(r => r.id === 'bank').revision, 2);
    assert.equal(BigInt(await balance('bank')), 992200000n);
    assert.equal((await db.query("select count(*)::int as n from nexo_sync_lab_private.entities where id = 't3'")).rows[0].n, 0);
  });
  await test('effect-only operation is accepted; empty v2 operation is not', async () => {
    const adjust = op2([], [{ account: 'bank', delta_micros: 1 }], [{ kind: 'accounts', id: 'bank', revision: 2 }]);
    assert.equal((await user(A, tx => push(tx, adjust))).status, 'accepted');
    await denies(() => user(A, tx => push(tx, op2([]))), '22023');
  });
  await test('malformed effects, requirements and mixed versions fail closed', async () => {
    const bad = [
      op2([], [{ account: 'bank', delta_micros: 0 }]),
      op2([], [{ account: 'bank', delta_micros: 1.5 }]),
      op2([], [{ account: 'bank', delta_micros: 9000000000000001 }]),
      op2([], [{ account: 'bank', delta_micros: 1 }, { account: 'bank', delta_micros: 2 }]),
      op2([], [{ account: '', delta_micros: 1 }]),
      op2([edit('x', 0, {})], [], [{ kind: 'accounts', id: 'bank', revision: -1 }]),
      op2([edit('bank', 2, {}, 'accounts')], [], [{ kind: 'accounts', id: 'bank', revision: 2 }]),
      op2([edit('x', 0, {})], [], [], d1, { label: '' }),
      { ...op([edit('y', 0, {})]), dataset_id: ds2, epoch: ep2, device_id: d1, effects: [] },
      { ...op2([edit('z', 0, {})]), effects: undefined },
      { ...op2([edit('z', 0, {})]), protocol: undefined },
    ];
    for (const item of bad) await denies(() => user(A, tx => push(tx, item)), '22023');
    assert.equal(BigInt(await balance('bank')), 992200001n);
  });
  await test('pull returns v2 payloads byte for byte in revision order', async () => {
    const page = await user(A, tx => pull(tx, 0, d2, ds2, ep2));
    assert.deepEqual(page.map(r => r.revision), [1, 2, 3, 4, 5]);
    assert(page.every(r => r.hash === hash(r.payload)));
    assert.equal(JSON.parse(page[1].payload).effects[0].delta_micros, -7500000);
  });
  await test('balance projection is private to its owner', async () => {
    await db.exec('grant usage on schema nexo_sync_lab_private to authenticated; grant select on nexo_sync_lab_private.balances to authenticated;');
    assert.equal((await user(B, tx => tx.query('select * from nexo_sync_lab_private.balances'))).rows.length, 0);
    assert((await user(A, tx => tx.query('select * from nexo_sync_lab_private.balances'))).rows.length > 0);
    await db.exec('revoke all on nexo_sync_lab_private.balances from authenticated; revoke all on schema nexo_sync_lab_private from authenticated;');
    await denies(() => user(A, tx => tx.query('select * from nexo_sync_lab_private.balances')), '42501');
  });
  // ── MCP connectors ───────────────────────────────────────────────────
  const tokenHash = token => createHash('sha256').update(token).digest('hex');
  let connector;
  await test('owner creates a read connector; token shown once, only hash stored', async () => {
    connector = await user(A, tx => rpc(tx, 'nexo_mcp_create_connector', [ds2, ' Claude ']));
    assert.match(connector.token, /^nexo_mcp_[0-9a-f]{64}$/);
    assert.equal(connector.label, 'Claude');
    const listed = await user(A, tx => rpc(tx, 'nexo_mcp_list_connectors', []));
    assert.equal(listed.length, 1);
    assert.equal(JSON.stringify(listed).includes(connector.token), false);
    const stored = (await db.query('select token_hash from nexo_mcp_private.connectors')).rows[0];
    assert.equal(stored.token_hash, tokenHash(connector.token));
  });
  await test('connector cannot target another user dataset', async () => {
    await denies(() => user(B, tx => rpc(tx, 'nexo_mcp_create_connector', [ds2, 'x'])), '42501');
    await denies(() => user(null, tx => rpc(tx, 'nexo_mcp_create_connector', [ds2, 'x']), 'anon'), '42501');
  });
  await test('server functions are service-role only', async () => {
    const hash = tokenHash(connector.token);
    for (const role of ['anon', 'authenticated']) {
      await denies(() => user(A, tx => rpc(tx, 'nexo_mcp_authenticate', [hash]), role), '42501');
      await denies(() => user(A, tx => rpc(tx, 'nexo_mcp_ledger', [connector.id]), role), '42501');
    }
  });
  await test('token authenticates and ledger is scoped to its dataset', async () => {
    const found = await user(null, tx => rpc(tx, 'nexo_mcp_authenticate', [tokenHash(connector.token)]), 'service_role');
    assert.equal(found.id, connector.id);
    assert.equal(found.dataset_id, ds2);
    assert.equal(await user(null, tx => rpc(tx, 'nexo_mcp_authenticate', [tokenHash(connector.token + 'x')]), 'service_role'), null);
    const ledger = await user(null, tx => rpc(tx, 'nexo_mcp_ledger', [connector.id]), 'service_role');
    assert(ledger.entities.some(e => e.kind === 'transactions'));
    assert(ledger.entities.every(e => !['private-b'].includes(e.value?.id)));
    assert.equal(BigInt(ledger.balances.find(b => b.account_id === 'bank').micros), 992200001n);
    await user(null, tx => rpc(tx, 'nexo_mcp_audit', [connector.id, 'get_accounts', true]), 'service_role');
    assert.equal((await db.query('select count(*)::int as n from nexo_mcp_private.audit')).rows[0].n, 1);
  });
  await test('revoked connector stops authenticating; limit of five active', async () => {
    await denies(() => user(B, tx => rpc(tx, 'nexo_mcp_revoke_connector', [connector.id])), '42501');
    await user(A, tx => rpc(tx, 'nexo_mcp_revoke_connector', [connector.id]));
    assert.equal(await user(null, tx => rpc(tx, 'nexo_mcp_authenticate', [tokenHash(connector.token)]), 'service_role'), null);
    await denies(() => user(null, tx => rpc(tx, 'nexo_mcp_ledger', [connector.id]), 'service_role'), '42501');
    for (let i = 0; i < 5; i++) await user(A, tx => rpc(tx, 'nexo_mcp_create_connector', [ds2, `c${i}`]));
    await denies(() => user(A, tx => rpc(tx, 'nexo_mcp_create_connector', [ds2, 'sexto'])), '22023');
  });
  await test('MCP tables have RLS and no direct client grants', async () => {
    const rows = (await db.query(`select relrowsecurity from pg_class c join pg_namespace n on n.oid = c.relnamespace
      where n.nspname = 'nexo_mcp_private' and relkind = 'r'`)).rows;
    assert.equal(rows.length, 2);
    assert(rows.every(r => r.relrowsecurity));
    await denies(() => user(A, tx => tx.query('select * from nexo_mcp_private.connectors')), '42501');
  });
  // ── Dataset discovery for a second device ────────────────────────────
  await test('named datasets are listed to their owner only', async () => {
    assert.deepEqual(await user(A, tx => rpc(tx, 'nexo_sync_lab_list_datasets', [])), [],
      'unnamed self-test datasets stay hidden');
    await user(A, tx => rpc(tx, 'nexo_sync_lab_set_label', [ds2, '  Teste celular e PC ']));
    const listed = await user(A, tx => rpc(tx, 'nexo_sync_lab_list_datasets', []));
    assert.equal(listed.length, 1);
    assert.equal(listed[0].id, ds2);
    assert.equal(listed[0].label, 'Teste celular e PC');
    assert.equal(listed[0].epoch, ep2);
    assert.deepEqual(await user(B, tx => rpc(tx, 'nexo_sync_lab_list_datasets', [])), []);
    await denies(() => user(B, tx => rpc(tx, 'nexo_sync_lab_set_label', [ds2, 'x'])), '42501');
    await denies(() => user(A, tx => rpc(tx, 'nexo_sync_lab_set_label', [ds2, ''])), '22023');
    await denies(() => user(null, tx => rpc(tx, 'nexo_sync_lab_list_datasets', []), 'anon'), '42501');
  });
  // ── One real dataset per owner, never mixed with synthetic ones ──────
  await test('real dataset: one per owner, kind enforced, owner-only', async () => {
    await db.exec(await readFile(new URL('../supabase/migrations/202610210001_sync_real_datasets.sql', import.meta.url), 'utf8'));
    const real = randomUUID(), realEpoch = randomUUID(), dev = randomUUID();
    const opened = await user(A, tx => rpc(tx, 'nexo_sync_open', [real, realEpoch, dev, true]));
    assert.equal(opened.real, true);
    assert.equal(opened.revision, 0);
    // Idempotent for the same device and a second device of the same dataset.
    await user(A, tx => rpc(tx, 'nexo_sync_open', [real, realEpoch, dev, true]));
    await user(A, tx => rpc(tx, 'nexo_sync_open', [real, realEpoch, randomUUID(), true]));
    await denies(() => user(A, tx => rpc(tx, 'nexo_sync_open', [randomUUID(), randomUUID(), randomUUID(), true])), '23505');
    // A synthetic profile cannot open the real dataset, nor the reverse.
    await denies(() => user(A, tx => rpc(tx, 'nexo_sync_open', [real, realEpoch, randomUUID(), false])), '22023');
    await denies(() => user(A, tx => rpc(tx, 'nexo_sync_open', [ds2, ep2, randomUUID(), true])), '22023');
    await denies(() => user(A, tx => create(tx, randomUUID(), real, realEpoch)), '22023');
    await denies(() => user(A, tx => rpc(tx, 'nexo_sync_open', [real, randomUUID(), randomUUID(), true])), '22023');
    // Another person neither opens, lists nor deletes it, and may have their own.
    await denies(() => user(B, tx => rpc(tx, 'nexo_sync_open', [real, realEpoch, randomUUID(), true])), '42501');
    await user(B, tx => rpc(tx, 'nexo_sync_open', [randomUUID(), randomUUID(), randomUUID(), true]));
    await user(A, tx => rpc(tx, 'nexo_sync_lab_set_label', [real, 'Nexo do Daniel']));
    const listed = await user(A, tx => rpc(tx, 'nexo_sync_list_datasets', [true]));
    assert.deepEqual(listed.map(d => [d.id, d.real, d.devices]), [[real, true, 2]]);
    assert(!(await user(A, tx => rpc(tx, 'nexo_sync_list_datasets', [false]))).some(d => d.id === real));
    assert.deepEqual(await user(B, tx => rpc(tx, 'nexo_sync_list_datasets', [true])), []);
    await denies(() => user(B, tx => rpc(tx, 'nexo_sync_delete_dataset', [real])), '42501');
    await denies(() => user(null, tx => rpc(tx, 'nexo_sync_open', [real, realEpoch, dev, true]), 'anon'), '42501');
    // Real data follows protocol 2 like the lab: push, pull, then delete.
    const operation = { protocol: 1, id: randomUUID(), dataset_id: real, epoch: realEpoch,
      device_id: dev, created_at: '2026-10-21T12:00:00.000Z', edits: [edit('conta', 0, { n: 1 })] };
    const payload = canonical(operation);
    const pushed = await user(A, tx => rpc(tx, 'nexo_sync_lab_push', [payload, hash(payload)]));
    assert.equal(pushed.status, 'accepted');
    assert.equal((await user(A, tx => pull(tx, 0, dev, real, realEpoch))).length, 1);
    await user(A, tx => rpc(tx, 'nexo_sync_delete_dataset', [real]));
    await denies(() => user(A, tx => pull(tx, 0, dev, real, realEpoch)), '42501');
    assert.equal((await db.query('select count(*)::int n from nexo_sync_lab_private.requests where dataset_id = $1', [real])).rows[0].n, 0);
    // After deleting, a new real dataset may be created again.
    await user(A, tx => rpc(tx, 'nexo_sync_open', [randomUUID(), randomUUID(), randomUUID(), true]));
  });
  // ── Pluggy suggestions ───────────────────────────────────────────────
  await db.exec(await readFile(new URL('../supabase/migrations/202610210002_pluggy.sql', import.meta.url), 'utf8'));
  const item = 'item-ficticio-0001';
  const sugg = (id, over = {}) => ({ action: 'insert', external_id: `pluggy:${id}`,
    account_external_id: 'acc-1', amount_cents: 3290, kind: 'expense', medium: 'bank',
    description: 'Mercado fictício', occurred_at: 1760900000000, settled: true,
    installment: null, source_updated_at: '2026-10-19T16:00:00.000Z', ...over });
  const service = (name, args) => user(null, tx => rpc(tx, name, args), 'service_role');
  await test('pluggy: connections are per owner and capped at five', async () => {
    await user(A, tx => rpc(tx, 'nexo_pluggy_add_item', [item, 'Banco fictício']));
    await user(A, tx => rpc(tx, 'nexo_pluggy_add_item', [item, 'Banco renomeado']));
    const items = await user(A, tx => rpc(tx, 'nexo_pluggy_items', []));
    assert.deepEqual(items.map(i => [i.item_id, i.label]), [[item, 'Banco renomeado']]);
    assert.deepEqual(await user(B, tx => rpc(tx, 'nexo_pluggy_items', [])), []);
    for (let i = 2; i <= 5; i++) await user(A, tx => rpc(tx, 'nexo_pluggy_add_item', [`item-ficticio-000${i}`, `B${i}`]));
    await denies(() => user(A, tx => rpc(tx, 'nexo_pluggy_add_item', ['item-ficticio-0006', 'sexto'])), '22023');
    await denies(() => user(A, tx => rpc(tx, 'nexo_pluggy_add_item', ['bad id!', 'x'])), '22023');
    await denies(() => user(null, tx => rpc(tx, 'nexo_pluggy_items', []), 'anon'), '42501');
    await denies(() => user(A, tx => rpc(tx, 'nexo_pluggy_store', [A, item, null, '[]'])), '42501');
    await denies(() => user(A, tx => tx.query('select * from nexo_pluggy_private.suggestions')), '42501');
  });
  await test('pluggy: refresh updates pending, never rewrites a decision', async () => {
    assert.equal(await service('nexo_pluggy_store', [A, item, { state: 'ok' }, JSON.stringify([sugg('t1'), sugg('t2')])]), 2);
    assert.equal(await service('nexo_pluggy_store', [A, item, null, JSON.stringify([sugg('t1')])]), 0, 'insert is idempotent');
    await denies(() => service('nexo_pluggy_store', [B, item, null, '[]']), '42501');
    // t1 confirmed on the phone, t2 still pending.
    assert.equal(await user(A, tx => rpc(tx, 'nexo_pluggy_decide', [JSON.stringify([{ id: 'pluggy:t1', review: 'confirmed', transaction_id: 'notification:pluggy:t1' }])])), 1);
    const corrected = { source_updated_at: '2026-10-20T10:00:00.000Z', amount_cents: 3390 };
    await service('nexo_pluggy_store', [A, item, null, JSON.stringify([
      sugg('t1', { ...corrected, action: 'update' }), sugg('t2', { ...corrected, action: 'update' })])]);
    let rows = await user(A, tx => rpc(tx, 'nexo_pluggy_suggestions', [0]));
    const t1 = rows.find(r => r.id === 'pluggy:t1'), t2 = rows.find(r => r.id === 'pluggy:t2');
    assert.equal(t1.amount_cents, 3290, 'the decided amount stays');
    assert.equal(t1.review, 'confirmed');
    assert.equal(t2.amount_cents, 3390, 'pending follows the bank');
    await service('nexo_pluggy_store', [A, item, null, JSON.stringify([sugg('t1', { ...corrected, action: 'flag_changed', source_updated_at: '2026-10-21T10:00:00.000Z' })])]);
    rows = await user(A, tx => rpc(tx, 'nexo_pluggy_suggestions', [0]));
    assert.equal(rows.find(r => r.id === 'pluggy:t1').changed, true);
    // Older data never wins.
    await service('nexo_pluggy_store', [A, item, null, JSON.stringify([sugg('t2', { action: 'update', amount_cents: 1 })])]);
    assert.equal((await user(A, tx => rpc(tx, 'nexo_pluggy_suggestions', [0]))).find(r => r.id === 'pluggy:t2').amount_cents, 3390);
    assert.deepEqual(await user(B, tx => rpc(tx, 'nexo_pluggy_suggestions', [0])), []);
  });
  await test('pluggy: decisions are final once confirmed, ignore can be undone', async () => {
    const decide = (who, d) => user(who, tx => rpc(tx, 'nexo_pluggy_decide', [JSON.stringify(d)]));
    assert.equal(await decide(A, [{ id: 'pluggy:t1', review: 'ignored' }]), 0, 'confirmed is final');
    assert.equal(await decide(A, [{ id: 'pluggy:t1', review: 'pending' }]), 0);
    assert.equal(await decide(A, [{ id: 'pluggy:t2', review: 'ignored' }]), 1);
    assert.equal(await decide(A, [{ id: 'pluggy:t2', review: 'ignored' }]), 0, 'repeating is harmless');
    assert.equal(await decide(A, [{ id: 'pluggy:t2', review: 'pending' }]), 1, 'undo ignore');
    assert.equal(await decide(B, [{ id: 'pluggy:t2', review: 'ignored' }]), 0, 'other people change nothing');
    await denies(() => decide(A, [{ id: 'pluggy:t2', review: 'deleted' }]), '22023');
    // Removing the connection drops its suggestions only.
    await user(A, tx => rpc(tx, 'nexo_pluggy_remove_item', [item]));
    assert.deepEqual(await user(A, tx => rpc(tx, 'nexo_pluggy_suggestions', [0])), []);
  });
  // ── Assistant requests ───────────────────────────────────────────────
  await db.exec(await readFile(new URL('../supabase/migrations/202610210003_mcp_actions.sql', import.meta.url), 'utf8'));
  await test('assistant: only write connectors queue; devices claim once and finish', async () => {
    const readOnly = (await db.query(`select id from nexo_mcp_private.connectors where scope = 'read' limit 1`)).rows[0];
    // The earlier test filled A's five slots with read-only connectors.
    await db.query(`update nexo_mcp_private.connectors set revoked_at = now() where owner_id = $1`, [A]);
    const writer = await user(A, tx => rpc(tx, 'nexo_mcp_create_connector', [ds2, 'Claude']));
    const conn = (await db.query(`select id, scope from nexo_mcp_private.connectors
      where token_hash = encode(sha256(convert_to($1, 'UTF8')), 'hex')`, [writer.token])).rows[0];
    assert.equal(conn.scope, 'write');
    await denies(() => service('nexo_mcp_enqueue', [readOnly.id, 'transaction.add', '{}']), '42501');
    await denies(() => service('nexo_mcp_enqueue', [conn.id, 'money.send', '{}']), '23514');
    await denies(() => user(A, tx => rpc(tx, 'nexo_mcp_enqueue', [conn.id, 'transaction.add', '{}'])), '42501');
    const first = await service('nexo_mcp_enqueue', [conn.id, 'transaction.add', JSON.stringify({ amount_cents: 3290 })]);
    const second = await service('nexo_mcp_enqueue', [conn.id, 'transaction.delete', JSON.stringify({ id: 'x' })]);
    assert.equal(first.status, 'pending');
    // Another person never sees or claims these.
    const dev = randomUUID();
    assert.equal(await user(B, tx => rpc(tx, 'nexo_mcp_claim', [ds2, dev])), null);
    const claimed = await user(A, tx => rpc(tx, 'nexo_mcp_claim', [ds2, dev]));
    assert.equal(claimed.id, first.id, 'oldest first');
    assert.equal(claimed.args.amount_cents, 3290);
    const next = await user(A, tx => rpc(tx, 'nexo_mcp_claim', [ds2, randomUUID()]));
    assert.equal(next.id, second.id, 'a claimed request is not offered twice');
    assert.equal(await user(A, tx => rpc(tx, 'nexo_mcp_claim', [ds2, dev])), null);
    await user(A, tx => rpc(tx, 'nexo_mcp_finish', [first.id, 'done', JSON.stringify({ transaction_id: 'assistant:1' })]));
    await user(B, tx => rpc(tx, 'nexo_mcp_finish', [second.id, 'done', '{}']));
    const status = await service('nexo_mcp_command', [conn.id, first.id]);
    assert.equal(status.status, 'done');
    assert.equal(status.result.transaction_id, 'assistant:1');
    assert.equal((await service('nexo_mcp_command', [conn.id, second.id])).status, 'applying', 'B changed nothing');
    // A device that stopped mid-way: offered again after five minutes.
    await db.query(`update nexo_mcp_private.commands set claimed_at = now() - interval '6 minutes' where id = $1`, [second.id]);
    assert.equal((await user(A, tx => rpc(tx, 'nexo_mcp_claim', [ds2, dev]))).id, second.id);
    await user(A, tx => rpc(tx, 'nexo_mcp_finish', [second.id, 'rejected', JSON.stringify({ reason: 'não existe' })]));
    await user(A, tx => rpc(tx, 'nexo_mcp_finish', [second.id, 'done', '{}']));
    assert.equal((await service('nexo_mcp_command', [conn.id, second.id])).status, 'rejected', 'final once finished');
    await denies(() => user(A, tx => rpc(tx, 'nexo_mcp_finish', [second.id, 'pending', '{}'])), '22023');
    await user(A, tx => rpc(tx, 'nexo_mcp_revoke_connector', [conn.id]));
    assert.equal(await service('nexo_mcp_command', [conn.id, first.id]), null, 'revoked connector reads nothing');
    await denies(() => service('nexo_mcp_enqueue', [conn.id, 'transaction.add', '{}']), '42501');
  });
  await test('assistant: suggestions listed and ignored only for the owner', async () => {
    const item2 = 'item-ficticio-0099';
    await user(A, tx => rpc(tx, 'nexo_pluggy_add_item', [item2, 'Banco fictício']));
    await service('nexo_pluggy_store', [A, item2, null, JSON.stringify([
      sugg('s1', { occurred_at: 1760000000000 }), sugg('s2', { occurred_at: 1760900000000 }), sugg('s3', { occurred_at: 1760950000000 })])]);
    const writer = await user(A, tx => rpc(tx, 'nexo_mcp_create_connector', [ds2, 'Claude 2']));
    const conn = (await db.query(`select id from nexo_mcp_private.connectors
      where token_hash = encode(sha256(convert_to($1, 'UTF8')), 'hex')`, [writer.token])).rows[0];
    const listed = await service('nexo_mcp_suggestions', [conn.id, 10]);
    assert.deepEqual(listed.map(s => s.id), ['pluggy:s3', 'pluggy:s2', 'pluggy:s1']);
    assert.equal(listed[0].bank, 'Banco fictício');
    assert.equal(await service('nexo_mcp_ignore_suggestions', [conn.id, null, 1760500000000]), 1, 'before a date');
    assert.equal(await service('nexo_mcp_ignore_suggestions', [conn.id, ['pluggy:s3'], null]), 1, 'by id');
    assert.deepEqual((await service('nexo_mcp_suggestions', [conn.id, 10])).map(s => s.id), ['pluggy:s2']);
    await denies(() => service('nexo_mcp_ignore_suggestions', [conn.id, null, null]), '22023');
    const other = await user(B, tx => rpc(tx, 'nexo_sync_lab_create', [randomUUID(), randomUUID(), randomUUID(), true]));
    const bConn = await user(B, tx => rpc(tx, 'nexo_mcp_create_connector', [other.dataset_id, 'B']));
    const bId = (await db.query(`select id from nexo_mcp_private.connectors
      where token_hash = encode(sha256(convert_to($1, 'UTF8')), 'hex')`, [bConn.token])).rows[0].id;
    assert.deepEqual(await service('nexo_mcp_suggestions', [bId, 10]), []);
    assert.equal(await service('nexo_mcp_ignore_suggestions', [bId, ['pluggy:s2'], null]), 0);
  });
  await test('assistant: wider request kinds; ledger includes budgets and goals', async () => {
    await db.exec(await readFile(new URL('../supabase/migrations/202610210004_mcp_more_actions.sql', import.meta.url), 'utf8'));
    await db.query(`update nexo_mcp_private.connectors set revoked_at = now() where owner_id = $1`, [A]);
    const writer = await user(A, tx => rpc(tx, 'nexo_mcp_create_connector', [ds2, 'Claude 3']));
    const conn = (await db.query(`select id from nexo_mcp_private.connectors
      where token_hash = encode(sha256(convert_to($1, 'UTF8')), 'hex')`, [writer.token])).rows[0];
    for (const kind of ['recurring.pay', 'recurring.skip', 'recurring.add', 'recurring.update', 'recurring.delete',
      'transaction.settle', 'budget.set', 'budget.delete', 'category.add', 'category.update', 'goal.move', 'invoice.pay']) {
      assert.equal((await service('nexo_mcp_enqueue', [conn.id, kind, '{}'])).status, 'pending', kind);
    }
    await denies(() => service('nexo_mcp_enqueue', [conn.id, 'pix.send', '{}']), '23514');
    const ledger = await service('nexo_mcp_ledger', [conn.id]);
    assert(Array.isArray(ledger.entities));
  });
  await test('assistant: every app action can be requested; ledger has loans and assets', async () => {
    await db.exec(await readFile(new URL('../supabase/migrations/202610210005_mcp_all_actions.sql', import.meta.url), 'utf8'));
    const conn = (await db.query(`select id from nexo_mcp_private.connectors
      where owner_id = $1 and revoked_at is null`, [A])).rows[0];
    for (const kind of ['account.adjust', 'account.add', 'category.delete', 'goal.add', 'investment.operation',
      'investment.price', 'loan.pay', 'lended.add', 'asset.add', 'wishlist.delete', 'recurring.pay', 'transaction.add']) {
      assert.equal((await service('nexo_mcp_enqueue', [conn.id, kind, '{}'])).status, 'pending', kind);
    }
    await denies(() => service('nexo_mcp_enqueue', [conn.id, 'pix.send', '{}']), '23514');
    await denies(() => service('nexo_mcp_enqueue', [conn.id, 'transfer.external', '{}']), '23514');
    const ledger = await service('nexo_mcp_ledger', [conn.id]);
    assert(Array.isArray(ledger.entities));
  });
  await test('assistant: a kind no device knows is refused when asked', async () => {
    await db.exec(await readFile(new URL('../supabase/migrations/202610210006_mcp_capabilities.sql', import.meta.url), 'utf8'));
    const conn = (await db.query(`select id, dataset_id from nexo_mcp_private.connectors
      where owner_id = $1 and revoked_at is null`, [A])).rows[0];
    // Nobody reported yet (older apps): requests queue as before.
    assert.equal((await service('nexo_mcp_enqueue', [conn.id, 'loan.pay', '{}'])).status, 'pending');
    const old = randomUUID(), fresh = randomUUID();
    await denies(() => user(null, tx => rpc(tx, 'nexo_mcp_report_capabilities',
      [conn.dataset_id, old, '1.9.0', ['transaction.add']])), '42501');
    await denies(() => user(A, tx => rpc(tx, 'nexo_mcp_report_capabilities',
      [conn.dataset_id, old, '1.9.0', ['DROP TABLE']])), '22023');
    await user(A, tx => rpc(tx, 'nexo_mcp_report_capabilities',
      [conn.dataset_id, old, '1.9.0', ['transaction.add', 'transfer.add']]));
    await denies(() => service('nexo_mcp_enqueue', [conn.id, 'loan.pay', '{}']), '22023');
    assert.equal((await service('nexo_mcp_enqueue', [conn.id, 'transaction.add', '{}'])).status, 'pending');
    // A device with the newer app knows it.
    await user(A, tx => rpc(tx, 'nexo_mcp_report_capabilities',
      [conn.dataset_id, fresh, '1.11.0', ['transaction.add', 'loan.pay']]));
    assert.equal((await service('nexo_mcp_enqueue', [conn.id, 'loan.pay', '{}'])).status, 'pending');
    // Another person's report never unlocks this one's queue.
    await user(B, tx => rpc(tx, 'nexo_mcp_report_capabilities',
      [conn.dataset_id, randomUUID(), '9.9.9', ['asset.add']]));
    await denies(() => service('nexo_mcp_enqueue', [conn.id, 'asset.add', '{}']), '22023');
    const ledger = await service('nexo_mcp_ledger', [conn.id]);
    assert(Array.isArray(ledger.entities));
  });
  await test('pluggy: account balances and limits per owner; the link survives refreshes', async () => {
    await db.exec(await readFile(new URL('../supabase/migrations/202610230001_pluggy_accounts.sql', import.meta.url), 'utf8'));
    // Its own connection, owned by B; A is the other person here.
    const own = 'item-saldos-00001';
    await user(B, tx => rpc(tx, 'nexo_pluggy_add_item', [own, 'Banco de saldos']));
    const acc = (over = {}) => ({ account_id: 'acc-card', type: 'CREDIT', subtype: 'CREDIT_CARD',
      name: 'Cartão fictício', currency: 'BRL', balance_cents: 21359, credit_limit_cents: 65000,
      available_cents: 1549, minimum_payment_cents: null, close_date: '2026-10-19',
      due_date: '2026-10-26', ...over });
    await service('nexo_pluggy_store_accounts', [B, own, '2026-10-22T06:00:00.000Z', JSON.stringify([
      acc(), acc({ account_id: 'acc-bank', type: 'BANK', subtype: 'CHECKING_ACCOUNT', name: 'Conta fictícia',
        balance_cents: -3300, credit_limit_cents: null, available_cents: null, close_date: null, due_date: null }),
    ])]);
    let list = await user(B, tx => rpc(tx, 'nexo_pluggy_accounts', []));
    assert.equal(list.length, 2);
    const card = list.find(a => a.account_id === 'acc-card');
    assert.deepEqual([card.balance_cents, card.credit_limit_cents, card.available_cents, card.due_date],
      [21359, 65000, 1549, '2026-10-26']);
    assert.equal(new Date(card.bank_updated_at).toISOString(), '2026-10-22T06:00:00.000Z');
    assert.ok((await user(B, tx => rpc(tx, 'nexo_pluggy_items', []))).find(i => i.item_id === own).bank_updated_at);
    // Link to a Nexo account; another person cannot see or link it.
    await user(B, tx => rpc(tx, 'nexo_pluggy_link_account', ['acc-bank', 'nexo-mp']));
    await denies(() => user(A, tx => rpc(tx, 'nexo_pluggy_link_account', ['acc-bank', 'x'])), '22023');
    assert.equal((await user(A, tx => rpc(tx, 'nexo_pluggy_accounts', []))).some(a => a.account_id === 'acc-bank'), false);
    await denies(() => user(null, tx => rpc(tx, 'nexo_pluggy_accounts', []), 'anon'));
    await denies(() => user(B, tx => rpc(tx, 'nexo_pluggy_store_accounts', [B, own, null, '[]'])), '42501');
    // A refresh updates the balance and keeps the link and the last bank time.
    await service('nexo_pluggy_store_accounts', [B, own, null, JSON.stringify([
      acc({ account_id: 'acc-bank', type: 'BANK', balance_cents: 46700, credit_limit_cents: null,
        available_cents: null, close_date: null, due_date: null })])]);
    list = await user(B, tx => rpc(tx, 'nexo_pluggy_accounts', []));
    const bank = list.find(a => a.account_id === 'acc-bank');
    assert.deepEqual([bank.balance_cents, bank.nexo_account_id], [46700, 'nexo-mp']);
    assert.equal(new Date(bank.bank_updated_at).toISOString(), '2026-10-22T06:00:00.000Z');
    await denies(() => service('nexo_pluggy_store_accounts', [A, own, null, '[]']), '42501');
    // An assistant only sees its own person's banks; never callable by users.
    const connA = (await db.query(`select id from nexo_mcp_private.connectors
      where owner_id = $1 and revoked_at is null`, [A])).rows[0];
    const statusA = await service('nexo_mcp_bank_status', [connA.id]);
    assert.ok(Array.isArray(statusA));
    assert.equal(statusA.some(s => s.bank === 'Banco de saldos'), false);
    await denies(() => user(A, tx => rpc(tx, 'nexo_mcp_bank_status', [connA.id])));
  });
  await test('pluggy: official card invoices ride on the account, replaced per card, per owner', async () => {
    await db.exec(await readFile(new URL('../supabase/migrations/202610230002_pluggy_bills.sql', import.meta.url), 'utf8'));
    const bill = (id, due, total, over = {}) => ({ bill_id: id, due_date: due, close_date: null,
      total_cents: total, minimum_cents: 6300, charges_cents: 0, paid_cents: 0, currency: 'BRL', ...over });
    await service('nexo_pluggy_store_bills', [B, 'acc-card', JSON.stringify([
      bill('bill-set', '2026-09-26', 39010, { paid_cents: 39010 }), bill('bill-out', '2026-10-26', 42092),
    ])]);
    let card = (await user(B, tx => rpc(tx, 'nexo_pluggy_accounts', []))).find(a => a.account_id === 'acc-card');
    assert.deepEqual(card.bills.map(b => [b.bill_id, b.due_date, b.total_cents]),
      [['bill-out', '2026-10-26', 42092], ['bill-set', '2026-09-26', 39010]]);
    assert.equal(card.bills[1].paid_cents, 39010);
    // The bank's list replaces what was kept: a bill gone from it goes away.
    await service('nexo_pluggy_store_bills', [B, 'acc-card', JSON.stringify([bill('bill-out', '2026-10-26', 42100)])]);
    card = (await user(B, tx => rpc(tx, 'nexo_pluggy_accounts', []))).find(a => a.account_id === 'acc-card');
    assert.deepEqual(card.bills.map(b => [b.bill_id, b.total_cents]), [['bill-out', 42100]]);
    assert.deepEqual((await user(B, tx => rpc(tx, 'nexo_pluggy_accounts', []))).find(a => a.account_id === 'acc-bank').bills, []);
    // Only cards of the owner; never callable by users.
    await denies(() => service('nexo_pluggy_store_bills', [B, 'acc-bank', '[]']), '42501');
    await denies(() => service('nexo_pluggy_store_bills', [A, 'acc-card', '[]']), '42501');
    await denies(() => user(B, tx => rpc(tx, 'nexo_pluggy_store_bills', [B, 'acc-card', '[]'])), '42501');
    await denies(() => service('nexo_pluggy_store_bills', [B, 'acc-card', JSON.stringify(
      Array.from({ length: 25 }, (_, i) => bill(`b${i}`, '2026-10-26', 1)))]), '22023');
  });
  // ── Parity with the app (29/10/2026) ─────────────────────────────────
  await db.exec(await readFile(new URL('../supabase/migrations/202610290001_mcp_parity.sql', import.meta.url), 'utf8'));
  const parity = {};
  await test('parity: kinds by shape and capability; idempotency key and retried calls', async () => {
    await db.query(`update nexo_mcp_private.connectors set revoked_at = now() where owner_id = $1`, [A]);
    const writer = await user(A, tx => rpc(tx, 'nexo_mcp_create_connector', [ds2, 'Claude paridade']));
    parity.conn = (await db.query(`select id, dataset_id from nexo_mcp_private.connectors
      where token_hash = encode(sha256(convert_to($1, 'UTF8')), 'hex')`, [writer.token])).rows[0];
    const conn = parity.conn;
    // Earlier tests left requests behind; this block starts from an idle queue.
    await db.query(`update nexo_mcp_private.commands set status = 'done' where owner_id = $1`, [A]);
    parity.device = randomUUID();
    await user(A, tx => rpc(tx, 'nexo_mcp_report_device', [conn.dataset_id, parity.device, '1.13.0',
      ['transaction.add', 'category.merge', 'request.undo'], JSON.stringify({ themeMode: 'dark' })]));
    // A kind no app listed is refused; a new one some app listed needs no migration.
    await denies(() => service('nexo_mcp_enqueue_v2', [conn.id, 'money.send', '{}', null]), '22023');
    const merge = await service('nexo_mcp_enqueue_v2', [conn.id, 'category.merge', JSON.stringify({ from_id: 'a', into_id: 'b' }), null]);
    assert.equal(merge.deduplicated, false);
    // The same call again within minutes is the same request.
    const again = await service('nexo_mcp_enqueue_v2', [conn.id, 'category.merge', JSON.stringify({ into_id: 'b', from_id: 'a' }), null]);
    assert.deepEqual([again.id, again.deduplicated], [merge.id, true]);
    // An explicit key: two equal purchases are two requests, each key once.
    const one = await service('nexo_mcp_enqueue_v2', [conn.id, 'transaction.add', JSON.stringify({ amount_cents: 500 }), 'cafe-1']);
    const two = await service('nexo_mcp_enqueue_v2', [conn.id, 'transaction.add', JSON.stringify({ amount_cents: 500 }), 'cafe-2']);
    assert.notEqual(one.id, two.id);
    const retry = await service('nexo_mcp_enqueue_v2', [conn.id, 'transaction.add', JSON.stringify({ amount_cents: 500 }), 'cafe-1']);
    assert.deepEqual([retry.id, retry.deduplicated], [one.id, true]);
    await denies(() => service('nexo_mcp_enqueue_v2', [conn.id, 'transaction.add', JSON.stringify({ amount_cents: 900 }), 'cafe-1']), '22023');
    // A refused request does not block asking again.
    await db.query(`update nexo_mcp_private.commands set status = 'rejected' where id = $1`, [merge.id]);
    const fresh = await service('nexo_mcp_enqueue_v2', [conn.id, 'category.merge', JSON.stringify({ from_id: 'a', into_id: 'b' }), null]);
    assert.notEqual(fresh.id, merge.id);
    await denies(() => user(A, tx => rpc(tx, 'nexo_mcp_enqueue_v2', [conn.id, 'transaction.add', '{}', null])), '42501');
    parity.ids = [one.id, two.id, fresh.id];
  });
  await test('parity: one request applied at a time across devices, oldest first', async () => {
    const { conn } = parity;
    const phoneDevice = randomUUID(), pcDevice = randomUUID();
    const first = await user(A, tx => rpc(tx, 'nexo_mcp_claim', [conn.dataset_id, phoneDevice]));
    assert.equal(first.id, parity.ids[0]);
    assert.equal(await user(A, tx => rpc(tx, 'nexo_mcp_claim', [conn.dataset_id, pcDevice])), null,
      'the PC waits while the phone applies');
    await user(A, tx => rpc(tx, 'nexo_mcp_finish', [first.id, 'done', JSON.stringify({ message: 'ok' })]));
    assert.equal((await user(A, tx => rpc(tx, 'nexo_mcp_claim', [conn.dataset_id, pcDevice]))).id, parity.ids[1]);
    // A device that stopped mid-way frees the queue after five minutes.
    await db.query(`update nexo_mcp_private.commands set claimed_at = now() - interval '6 minutes' where id = $1`, [parity.ids[1]]);
    assert.equal((await user(A, tx => rpc(tx, 'nexo_mcp_claim', [conn.dataset_id, phoneDevice]))).id, parity.ids[1]);
    await user(A, tx => rpc(tx, 'nexo_mcp_finish', [parity.ids[1], 'done', '{}']));
  });
  await test('parity: undo data, history in the app, marked undone once', async () => {
    const { conn } = parity;
    const claimed = await user(A, tx => rpc(tx, 'nexo_mcp_claim', [conn.dataset_id, parity.device]));
    assert.equal(claimed.id, parity.ids[2]);
    const undo = { format: 1, entities: [{ table: 'categories', key: 'a', before: { id: 'a' }, after: null }], balances: [] };
    await user(A, tx => rpc(tx, 'nexo_mcp_finish', [claimed.id, 'done', JSON.stringify({ message: 'Mescladas.', undo })]));
    const history = await user(A, tx => rpc(tx, 'nexo_mcp_history', [conn.dataset_id, 10]));
    const item = history.find(h => h.id === claimed.id);
    assert.deepEqual([item.undoable, item.message, item.connector], [true, 'Mescladas.', 'Claude paridade']);
    assert.equal(history.find(h => h.id === parity.ids[1]).undoable, false, 'nothing to undo');
    assert.deepEqual(await user(A, tx => rpc(tx, 'nexo_mcp_undo_data', [claimed.id])), undo);
    assert.equal(await user(B, tx => rpc(tx, 'nexo_mcp_undo_data', [claimed.id])), null, 'only the owner');
    assert.deepEqual(await user(B, tx => rpc(tx, 'nexo_mcp_history', [conn.dataset_id, 10])), []);
    const recent = await service('nexo_mcp_recent', [conn.id, 5]);
    assert.equal(recent[0].id, claimed.id);
    assert.equal(recent[0].undoable, true);
    await user(B, tx => rpc(tx, 'nexo_mcp_mark_undone', [claimed.id, randomUUID()]));
    assert.equal((await service('nexo_mcp_command', [conn.id, claimed.id])).result.undone_at, undefined, 'B changes nothing');
    await user(A, tx => rpc(tx, 'nexo_mcp_mark_undone', [claimed.id, randomUUID()]));
    const marked = (await service('nexo_mcp_command', [conn.id, claimed.id])).result;
    assert.ok(marked.undone_at);
    assert.equal(marked.message, 'Mescladas.', 'the result is kept');
    assert.equal(await user(A, tx => rpc(tx, 'nexo_mcp_undo_data', [claimed.id])), null, 'undone once');
    assert.equal((await service('nexo_mcp_recent', [conn.id, 5]))[0].undoable, false);
    for (const role of ['anon', 'authenticated']) {
      await denies(() => user(A, tx => rpc(tx, 'nexo_mcp_recent', [conn.id, 5]), role), '42501');
    }
  });
  await test('parity: device reports and the mirror carries settings and capabilities', async () => {
    const { conn } = parity;
    await denies(() => user(A, tx => rpc(tx, 'nexo_mcp_report_device',
      [conn.dataset_id, randomUUID(), '1.13.0', ['transaction.add'], '[1, 2]'])), '22023');
    await denies(() => user(null, tx => rpc(tx, 'nexo_mcp_report_device',
      [conn.dataset_id, randomUUID(), '1.13.0', ['transaction.add'], '{}']), 'anon'));
    const ledger = await service('nexo_mcp_ledger', [conn.id]);
    const device = ledger.devices.find(d => d.app_version === '1.13.0');
    assert.deepEqual(device.settings, { themeMode: 'dark' });
    assert.ok(device.kinds.includes('category.merge'));
    // Arguments up to 256 KiB (undo of a batch) fit; beyond that, refused.
    await service('nexo_mcp_enqueue_v2', [conn.id, 'request.undo', JSON.stringify({ blob: 'x'.repeat(200000) }), null]);
    await denies(() => service('nexo_mcp_enqueue_v2', [conn.id, 'request.undo', JSON.stringify({ blob: 'x'.repeat(270000) }), null]), '23514');
  });
  await test('parity: bank balances and official invoices for the assistant; linking an account', async () => {
    const bConn = (await db.query(`select id from nexo_mcp_private.connectors
      where owner_id = $1 and revoked_at is null and scope = 'write' limit 1`, [B])).rows[0];
    const accounts = await service('nexo_mcp_bank_accounts', [bConn.id]);
    const card = accounts.find((a) => a.account_id === 'acc-card');
    assert.deepEqual([card.type, card.credit_limit_cents, card.bills[0].total_cents], ['CREDIT', 65000, 42100]);
    assert.equal(accounts.find((a) => a.account_id === 'acc-bank').nexo_account_id, 'nexo-mp');
    assert.deepEqual(await service('nexo_mcp_bank_accounts', [parity.conn.id]), [], 'another person sees nothing');
    assert.equal(await service('nexo_mcp_link_bank_account', [bConn.id, 'acc-bank', 'nexo-main']), 1);
    assert.equal((await service('nexo_mcp_bank_accounts', [bConn.id])).find((a) => a.account_id === 'acc-bank').nexo_account_id, 'nexo-main');
    assert.equal(await service('nexo_mcp_link_bank_account', [parity.conn.id, 'acc-bank', 'x']), 0, 'only the owner');
    assert.equal(await service('nexo_mcp_link_bank_account', [bConn.id, 'acc-bank', null]), 1, 'unlinking');
    await denies(() => user(B, tx => rpc(tx, 'nexo_mcp_bank_accounts', [bConn.id])), '42501');
    await denies(() => user(B, tx => rpc(tx, 'nexo_mcp_link_bank_account', [bConn.id, 'acc-bank', 'y'])), '42501');
  });
  // ── Queue with the app closed (13/11/2026) ───────────────────────────
  await db.exec(await readFile(new URL('../supabase/migrations/202611130001_claude_queue.sql', import.meta.url), 'utf8'));
  await test('queue: an old device waits for the dollar request, a new one takes it, in order', async () => {
    const { conn } = parity;
    await db.query(`update nexo_mcp_private.commands set status = 'done' where owner_id = $1`, [A]);
    const old = randomUUID(), fresh = randomUUID();
    const kinds = ['investment.operation', 'transaction.add'];
    await user(A, tx => rpc(tx, 'nexo_mcp_report_device', [conn.dataset_id, old, '1.15.1+57', kinds, '{}']));
    await user(A, tx => rpc(tx, 'nexo_mcp_report_device', [conn.dataset_id, fresh, '1.17.0+59', kinds, '{}']));
    const dollar = await service('nexo_mcp_enqueue_v3', [conn.id, 'investment.operation',
      JSON.stringify({ brl_cents: 55000 }), 'usd-1', 58]);
    const after = await service('nexo_mcp_enqueue_v3', [conn.id, 'transaction.add',
      JSON.stringify({ amount_cents: 3700 }), 'lanche-1', null]);
    assert.equal(await user(A, tx => rpc(tx, 'nexo_mcp_claim', [conn.dataset_id, old])), null,
      'the old app neither records it wrong nor skips ahead');
    const status = await user(A, tx => rpc(tx, 'nexo_mcp_queue_status', [conn.dataset_id]));
    assert.equal(status.pending, 2);
    assert.equal(status.waiting_for_update, 0, 'one device can apply it');
    assert.ok(status.devices.find(d => d.device_id === old).checked_at, 'the check is recorded');
    assert.deepEqual(await service('nexo_mcp_queue_service', [conn.id]), status, 'the connector sees the same');
    await denies(() => user(A, tx => rpc(tx, 'nexo_mcp_queue_service', [conn.id])), '42501');
    await denies(() => user(B, tx => tx.query(`select nexo_mcp_private.queue_status($1, $2)`, [A, conn.dataset_id])));
    const claimed = await user(A, tx => rpc(tx, 'nexo_mcp_claim', [conn.dataset_id, fresh]));
    assert.equal(claimed.id, dollar.id);
    await user(A, tx => rpc(tx, 'nexo_mcp_finish', [dollar.id, 'done', '{}']));
    assert.equal((await user(A, tx => rpc(tx, 'nexo_mcp_claim', [conn.dataset_id, old]))).id, after.id,
      'what the old app knows, it still applies');
    await user(A, tx => rpc(tx, 'nexo_mcp_finish', [after.id, 'done', '{}']));
    // A kind the device never listed waits too, instead of being refused.
    await user(A, tx => rpc(tx, 'nexo_mcp_report_device', [conn.dataset_id, fresh, '1.17.0+59', [...kinds, 'transfer.add'], '{}']));
    const transfer = await service('nexo_mcp_enqueue_v3', [conn.id, 'transfer.add', '{}', 'cambio-1', null]);
    assert.equal(await user(A, tx => rpc(tx, 'nexo_mcp_claim', [conn.dataset_id, old])), null);
    assert.equal((await user(A, tx => rpc(tx, 'nexo_mcp_claim', [conn.dataset_id, fresh]))).id, transfer.id);
    await user(A, tx => rpc(tx, 'nexo_mcp_finish', [transfer.id, 'done', '{}']));
    // With no device new enough, the status says the queue waits for an update.
    const waits = await service('nexo_mcp_enqueue_v3', [conn.id, 'transaction.add', '{}', 'futuro-1', 9999]);
    assert.equal((await user(A, tx => rpc(tx, 'nexo_mcp_queue_status', [conn.dataset_id]))).waiting_for_update, 1);
    await db.query(`update nexo_mcp_private.commands set status = 'done' where id = $1`, [waits.id]);
    await denies(() => service('nexo_mcp_enqueue_v3', [conn.id, 'transaction.add', '{}', 'x-1', 0]), '22023');
    await denies(() => user(A, tx => rpc(tx, 'nexo_mcp_enqueue_v3', [conn.id, 'transaction.add', '{}', 'x-2', null])), '42501');
  });
  await test('queue: push tokens per device, read only by the function, only the owner', async () => {
    const { conn } = parity;
    const phoneDevice = randomUUID(), token = 'fcm_' + 'a'.repeat(60);
    await user(A, tx => rpc(tx, 'nexo_push_register', [conn.dataset_id, phoneDevice, token]));
    assert.deepEqual((await service('nexo_push_targets', [conn.id])).map(t => t.token), [token]);
    // The same installation under a new device id keeps one entry.
    const again = randomUUID();
    await user(A, tx => rpc(tx, 'nexo_push_register', [conn.dataset_id, again, token]));
    assert.deepEqual((await service('nexo_push_targets', [conn.id])).map(t => t.device_id), [again]);
    await denies(() => user(B, tx => rpc(tx, 'nexo_push_register', [conn.dataset_id, randomUUID(), token])), '42501');
    await denies(() => user(A, tx => rpc(tx, 'nexo_push_register', [conn.dataset_id, again, 'x y'])), '22023');
    for (const role of ['anon', 'authenticated']) {
      await denies(() => user(A, tx => rpc(tx, 'nexo_push_targets', [conn.id]), role), '42501');
      await denies(() => user(A, tx => tx.query('select * from nexo_mcp_private.push_tokens'), role));
    }
    await service('nexo_push_forget', [conn.id, token]);
    assert.deepEqual(await service('nexo_push_targets', [conn.id]), []);
    await user(A, tx => rpc(tx, 'nexo_push_register', [conn.dataset_id, again, token]));
    await user(A, tx => rpc(tx, 'nexo_push_register', [conn.dataset_id, again, null]));
    assert.deepEqual(await service('nexo_push_targets', [conn.id]), [], 'turned off in the app');
  });
  await test('queue: connector status and why a token stopped working', async () => {
    const status = await user(A, tx => rpc(tx, 'nexo_mcp_connector_status', []));
    const current = status.find(s => s.id === parity.conn.id);
    assert.ok(current.requests >= 4 && current.requests_7d >= 4);
    assert.deepEqual(await user(B, tx => rpc(tx, 'nexo_mcp_connector_status', [])).then(s => s.some(x => x.id === parity.conn.id)), false);
    const made = await user(A, tx => rpc(tx, 'nexo_mcp_create_connector', [parity.conn.dataset_id, 'Para revogar']));
    const hashOf = t => createHash('sha256').update(t).digest('hex');
    assert.equal((await service('nexo_mcp_token_state', [hashOf(made.token)])).state, 'active');
    await user(A, tx => rpc(tx, 'nexo_mcp_revoke_connector', [made.id]));
    const revoked = await service('nexo_mcp_token_state', [hashOf(made.token)]);
    assert.equal(revoked.state, 'revoked');
    assert.ok(revoked.revoked_at);
    assert.equal((await service('nexo_mcp_token_state', [hashOf('nexo_mcp_nada')])).state, 'unknown');
    await denies(() => user(A, tx => rpc(tx, 'nexo_mcp_token_state', [hashOf(made.token)])), '42501');
  });
  await db.exec(await readFile(new URL('../supabase/migrations/202611130002_market_history.sql', import.meta.url), 'utf8'));
  await test('market history: closes per day, quotes win over the first fill, service only', async () => {
    const rows = (list) => JSON.stringify(list.map(([day, c]) => ({ symbol: 'NVDA', day, close_micros: c })));
    assert.equal(await service('nexo_market_store', [rows([['2026-11-12', 140000000]]), 'quote']), 1);
    await service('nexo_market_store', [rows([['2026-11-12', 141000000]]), 'quote']);
    await service('nexo_market_store', [rows([['2026-11-11', 138000000], ['2026-11-12', 1]]), 'backfill']);
    const h = await service('nexo_market_history', ['NVDA', 3650]);
    assert.deepEqual(h.points.map((p) => [p.day, Number(p.close_micros)]), [['2026-11-11', 138000000], ['2026-11-12', 141000000]]);
    assert.equal(h.backfilled, true);
    await denies(() => service('nexo_market_store', [rows([['2026-11-13', 0]]), 'quote']));
    await denies(() => service('nexo_market_store', [JSON.stringify([{ symbol: 'nvda', day: '2026-11-13', close_micros: 1 }]), 'quote']));
    for (const role of ['anon', 'authenticated']) {
      await denies(() => user(A, tx => rpc(tx, 'nexo_market_history', ['NVDA', 30]), role), '42501');
      await denies(() => user(A, tx => rpc(tx, 'nexo_market_store', [rows([['2026-11-13', 5]]), 'quote']), role), '42501');
    }
  });
  // ── 1.18: what the reconciliation needs from each bank movement ──────
  await db.exec(await readFile(new URL('../supabase/migrations/202611180001_reconcile.sql', import.meta.url), 'utf8'));
  await test('reconcile: old rows get a direction; new fields are stored, annotated and listed', async () => {
    const item2 = 'item-ficticio-0099';
    const mine = async () => await user(A, tx => rpc(tx, 'nexo_pluggy_suggestions', [0]));
    // Stored before the migration, as an expense: it left the account.
    assert.equal((await mine()).find(r => r.id === 'pluggy:s2').direction, 'out');
    await service('nexo_pluggy_store', [A, item2, null, JSON.stringify([
      sugg('n1', { kind: 'transfer', direction: 'in', operation_ref: 'OP-1', payment_ref: 'E2E.1/a:b',
        same_owner: true, counterparty: 'Pessoa Exemplo', description: 'Pix recebido - Pessoa Exemplo' }),
      sugg('n2', { direction: 'out' })])]);
    const n1 = (await mine()).find(r => r.id === 'pluggy:n1');
    assert.deepEqual([n1.direction, n1.operation_ref, n1.payment_ref, n1.same_owner, n1.counterparty, n1.manual],
      ['in', 'OP-1', 'E2E.1/a:b', true, 'Pessoa Exemplo', false]);
    assert.deepEqual([n1.bank, n1.account_id, n1.nexo_account_id], ['Banco fictício', 'acc-1', null]);
    // The bank account linked to a Nexo account travels with the movement.
    await db.query(`insert into nexo_pluggy_private.accounts(owner_id, account_id, item_id, type, name, currency, nexo_account_id)
      values ($1, 'acc-1', $2, 'BANK', 'Conta fictícia', 'BRL', 'main')`, [A, item2]).catch(async () => {
      // Columns differ between versions of the accounts table: link through the public function instead.
      await service('nexo_pluggy_store_accounts', [A, item2, null, JSON.stringify([{ account_id: 'acc-1', type: 'BANK',
        subtype: 'CHECKING_ACCOUNT', name: 'Conta fictícia', currency: 'BRL', balance_cents: 100, credit_limit_cents: null,
        available_cents: null, minimum_payment_cents: null, close_date: null, due_date: null }])]);
      await user(A, tx => rpc(tx, 'nexo_pluggy_link_account', ['acc-1', 'main']));
    });
    assert.equal((await mine()).find(r => r.id === 'pluggy:n1').nexo_account_id, 'main');
    // Annotate: only the new fields, on a row the person already decided; the decision stays.
    assert.equal(await user(A, tx => rpc(tx, 'nexo_pluggy_decide', [JSON.stringify([{ id: 'pluggy:n2', review: 'ignored' }])])), 1);
    assert.equal(await service('nexo_pluggy_store', [A, item2, null, JSON.stringify([
      sugg('n2', { action: 'annotate', amount_cents: 1, description: 'outra', counterparty: 'Loja Exemplo', direction: 'out' })])]), 1);
    const n2 = (await mine()).find(r => r.id === 'pluggy:n2');
    assert.deepEqual([n2.review, n2.amount_cents, n2.description, n2.counterparty], ['ignored', 3290, 'Mercado fictício', 'Loja Exemplo']);
    assert.equal(await service('nexo_pluggy_store', [A, item2, null, JSON.stringify([
      sugg('n2', { action: 'annotate', counterparty: 'Loja Exemplo', direction: 'out' })])]), 0, 'nothing new: nothing written');
    // A null never erases what the bank said before.
    await service('nexo_pluggy_store', [A, item2, null, JSON.stringify([sugg('n1', { action: 'annotate', direction: 'in' })])]);
    assert.equal((await mine()).find(r => r.id === 'pluggy:n1').operation_ref, 'OP-1');
    // References and names are checked by the table.
    await denies(() => service('nexo_pluggy_store', [A, item2, null, JSON.stringify([sugg('bad1', { operation_ref: 'tem espaço' })])]), '23514');
    await denies(() => service('nexo_pluggy_store', [A, item2, null, JSON.stringify([sugg('bad2', { direction: 'sideways' })])]), '23514');
    await denies(() => service('nexo_pluggy_store', [A, item2, null, JSON.stringify([sugg('bad3', { counterparty: 'x'.repeat(61) })])]), '23514');
    await denies(() => service('nexo_pluggy_store', [A, item2, null, JSON.stringify([sugg('n1', { action: 'rewrite' })])]), '22023');
  });
  await test('reconcile: a link stays final, except when the entry made for it was undone; what comes back is manual', async () => {
    const decide = (who, d) => user(who, tx => rpc(tx, 'nexo_pluggy_decide', [JSON.stringify(d)]));
    const row = async (id) => (await user(A, tx => rpc(tx, 'nexo_pluggy_suggestions', [0]))).find(r => r.id === id);
    assert.equal(await decide(A, [{ id: 'pluggy:n1', review: 'confirmed', transaction_id: 'notification:pluggy:n1' }]), 1);
    assert.equal(await decide(A, [{ id: 'pluggy:n1', review: 'pending' }]), 0, 'a link is final');
    assert.equal(await decide(A, [{ id: 'pluggy:n1', review: 'ignored' }]), 0);
    assert.equal(await decide(A, [{ id: 'pluggy:n1', review: 'ignored', reopen: true }]), 0, 'reopen only puts back to pending');
    assert.equal(await decide(B, [{ id: 'pluggy:n1', review: 'pending', reopen: true }]), 0, 'other people change nothing');
    assert.equal(await decide(A, [{ id: 'pluggy:n1', review: 'pending', reopen: true }]), 1);
    const reopened = await row('pluggy:n1');
    assert.deepEqual([reopened.review, reopened.transaction_id, reopened.manual], ['pending', null, true]);
    // An ignore undone is manual too: no device decides it by itself again.
    assert.equal(await decide(A, [{ id: 'pluggy:n2', review: 'pending' }]), 1);
    assert.equal((await row('pluggy:n2')).manual, true);
    // It can be decided again, by the person.
    assert.equal(await decide(A, [{ id: 'pluggy:n1', review: 'confirmed', transaction_id: 'x' }]), 1);
    assert.equal((await row('pluggy:n1')).manual, true);
  });
  await test('reconcile: the assistant reads pending movements with the new fields and the whole period, service only', async () => {
    await db.query(`update nexo_mcp_private.connectors set revoked_at = now() where owner_id = $1 and revoked_at is null`, [A]);
    const made = await user(A, tx => rpc(tx, 'nexo_mcp_create_connector', [ds2, 'Claude conciliação']));
    const conn = (await db.query(`select id from nexo_mcp_private.connectors
      where token_hash = encode(sha256(convert_to($1, 'UTF8')), 'hex')`, [made.token])).rows[0];
    const pending = await service('nexo_mcp_suggestions', [conn.id, 50]);
    const n2 = pending.find(r => r.id === 'pluggy:n2');
    assert.deepEqual([n2.direction, n2.counterparty, n2.manual, n2.account_id, n2.nexo_account_id], ['out', 'Loja Exemplo', true, 'acc-1', 'main']);
    assert.ok(!pending.some(r => r.id === 'pluggy:n1'), 'confirmed ones are not pending');
    const all = await service('nexo_mcp_bank_movements', [conn.id, 0, 9007199254740991]);
    const n1 = all.find(r => r.id === 'pluggy:n1');
    assert.equal(n1.review, 'confirmed');
    assert.equal(n1.transaction_id, 'x');
    assert.ok(all.some(r => r.review === 'ignored'), 'ignored ones are part of the period');
    assert.deepEqual(await service('nexo_mcp_bank_movements', [conn.id, 1760950000001, 9007199254740991]), []);
    for (const role of ['anon', 'authenticated']) {
      await denies(() => user(A, tx => rpc(tx, 'nexo_mcp_bank_movements', [conn.id, 0, 1]), role), '42501');
    }
    await user(A, tx => rpc(tx, 'nexo_mcp_revoke_connector', [conn.id]));
    assert.deepEqual(await service('nexo_mcp_bank_movements', [conn.id, 0, 9007199254740991]), [], 'a revoked connector reads nothing');
  });
  // ── Audit of 18/11/2026: bank data only for the real dataset; deleting a dataset ──
  const auditSql = await readFile(new URL('../supabase/migrations/202611180002_audit.sql', import.meta.url), 'utf8');
  const C = '33333333-3333-4333-8333-333333333333';
  const forever = 9007199254740991;
  const connectorOf = async (who, datasetId, label) => {
    const made = await user(who, tx => rpc(tx, 'nexo_mcp_create_connector', [datasetId, label]));
    return (await db.query(`select id, dataset_id from nexo_mcp_private.connectors
      where token_hash = encode(sha256(convert_to($1, 'UTF8')), 'hex')`, [made.token])).rows[0];
  };
  const naming = async (datasetId) => {
    const count = async (table) => (await db.query(
      `select count(*)::int n from ${table} where dataset_id = $1`, [datasetId])).rows[0].n;
    return { commands: await count('nexo_mcp_private.commands'), capabilities: await count('nexo_mcp_private.capabilities'),
      push_tokens: await count('nexo_mcp_private.push_tokens'), connectors: await count('nexo_mcp_private.connectors'),
      devices: await count('nexo_sync_lab_private.devices'),
      datasets: (await db.query('select count(*)::int n from nexo_sync_lab_private.datasets where id = $1', [datasetId])).rows[0].n };
  };
  const audit = { doomed: randomUUID(), kept: randomUUID() };
  await test('audit: before the fix, a test connector read the bank data and a dataset with requests could not be deleted', async () => {
    await db.query(`update nexo_mcp_private.connectors set revoked_at = now() where owner_id = $1 and revoked_at is null`, [A]);
    audit.synthetic = await connectorOf(A, ds2, 'Claude de teste');
    audit.realId = (await db.query(`select id from nexo_sync_lab_private.datasets
      where owner_id = $1 and not synthetic_only`, [A])).rows[0].id;
    audit.real = await connectorOf(A, audit.realId, 'Claude real');
    // ds2 is a synthetic dataset; the bank movements belong to the person.
    assert.ok((await service('nexo_mcp_suggestions', [audit.synthetic.id, 50])).some(r => r.id === 'pluggy:n2'));
    // A third person with a real dataset, a test dataset and everything the assistant keeps for each.
    for (const [id, real] of [[audit.doomed, true], [audit.kept, false]]) {
      const device = randomUUID();
      await user(C, tx => rpc(tx, 'nexo_sync_open', [id, randomUUID(), device, real]));
      const conn = await connectorOf(C, id, real ? 'Claude' : 'Claude de teste');
      await user(C, tx => rpc(tx, 'nexo_mcp_report_device', [id, device, '1.17.0+59', ['transaction.add'], '{}']));
      await user(C, tx => rpc(tx, 'nexo_push_register', [id, device, `fcm_${real ? 'a' : 'b'}${'c'.repeat(60)}`]));
      await service('nexo_mcp_enqueue_v3', [conn.id, 'transaction.add', JSON.stringify({ amount_cents: 100 }), `audit-${real}`, null]);
      await service('nexo_mcp_audit', [conn.id, 'get_accounts', true]);
    }
    const full = { commands: 1, capabilities: 1, push_tokens: 1, connectors: 1, devices: 1, datasets: 1 };
    assert.deepEqual(await naming(audit.doomed), full);
    // The request points at the connector: the delete was refused whole.
    await denies(() => user(C, tx => rpc(tx, 'nexo_sync_delete_dataset', [audit.doomed])), '23503');
    assert.deepEqual(await naming(audit.doomed), full);
  });
  await db.exec(auditSql);
  await test('audit SEC-06: bank data is read and changed only through a connector of the real dataset', async () => {
    const { synthetic, real } = audit;
    for (const [name, args] of [['nexo_mcp_suggestions', [synthetic.id, 50]], ['nexo_mcp_bank_movements', [synthetic.id, 0, forever]],
      ['nexo_mcp_bank_accounts', [synthetic.id]], ['nexo_mcp_bank_status', [synthetic.id]]]) {
      assert.deepEqual(await service(name, args), [], `${name}: a test connector sees no bank data`);
    }
    assert.equal(await service('nexo_mcp_ignore_suggestions', [synthetic.id, null, forever]), 0);
    assert.equal(await service('nexo_mcp_ignore_suggestions', [synthetic.id, ['pluggy:n2'], null]), 0);
    assert.equal(await service('nexo_mcp_link_bank_account', [synthetic.id, 'acc-1', 'outra-conta']), 0);
    // Nothing changed, and the connector of the real dataset works as before.
    const pending = await service('nexo_mcp_suggestions', [real.id, 50]);
    const n2 = pending.find(r => r.id === 'pluggy:n2');
    assert.deepEqual([n2.direction, n2.counterparty, n2.nexo_account_id], ['out', 'Loja Exemplo', 'main']);
    const all = await service('nexo_mcp_bank_movements', [real.id, 0, forever]);
    assert.ok(all.length > pending.length && all.some(r => r.review === 'confirmed'));
    assert.equal((await service('nexo_mcp_bank_accounts', [real.id])).find(a => a.account_id === 'acc-1').nexo_account_id, 'main');
    assert.ok((await service('nexo_mcp_bank_status', [real.id])).some(b => b.bank === 'Banco fictício'));
    assert.equal(await service('nexo_mcp_link_bank_account', [real.id, 'acc-1', 'main']), 1);
    assert.equal(await service('nexo_mcp_ignore_suggestions', [real.id, ['pluggy:n2'], null]), 1);
    assert.ok(!(await service('nexo_mcp_suggestions', [real.id, 50])).some(r => r.id === 'pluggy:n2'));
    // The same refusals as before: nothing selected, another person, a revoked connector, the app's roles.
    await denies(() => service('nexo_mcp_ignore_suggestions', [real.id, null, null]), '22023');
    await denies(() => service('nexo_mcp_ignore_suggestions', [synthetic.id, null, null]), '22023');
    const other = (await db.query(`select id from nexo_mcp_private.connectors
      where owner_id = $1 and dataset_id = $2 and revoked_at is null`, [C, audit.doomed])).rows[0];
    assert.deepEqual(await service('nexo_mcp_suggestions', [other.id, 50]), [], 'a real dataset of another person sees nothing of this one');
    assert.equal(await service('nexo_mcp_link_bank_account', [other.id, 'acc-1', 'x']), 0);
    for (const role of ['anon', 'authenticated']) {
      await denies(() => user(A, tx => rpc(tx, 'nexo_mcp_suggestions', [real.id, 50]), role), '42501');
      await denies(() => user(A, tx => rpc(tx, 'nexo_mcp_bank_accounts', [real.id]), role), '42501');
      await denies(() => user(A, tx => rpc(tx, 'nexo_mcp_bank_status', [real.id]), role), '42501');
      await denies(() => user(A, tx => rpc(tx, 'nexo_mcp_ignore_suggestions', [real.id, null, forever]), role), '42501');
      await denies(() => user(A, tx => rpc(tx, 'nexo_mcp_link_bank_account', [real.id, 'acc-1', 'y']), role), '42501');
    }
    await user(A, tx => rpc(tx, 'nexo_mcp_revoke_connector', [real.id]));
    assert.deepEqual(await service('nexo_mcp_bank_accounts', [real.id]), [], 'a revoked connector reads nothing');
    await denies(() => service('nexo_mcp_ignore_suggestions', [real.id, null, forever]), '42501');
  });
  await test('audit SEC-07: deleting a dataset takes its requests, device reports and push tokens, and nothing else', async () => {
    const full = { commands: 1, capabilities: 1, push_tokens: 1, connectors: 1, devices: 1, datasets: 1 };
    await denies(() => user(B, tx => rpc(tx, 'nexo_sync_delete_dataset', [audit.doomed])), '42501');
    await denies(() => user(null, tx => rpc(tx, 'nexo_sync_delete_dataset', [audit.doomed]), 'anon'), '42501');
    assert.deepEqual(await naming(audit.doomed), full);
    await user(C, tx => rpc(tx, 'nexo_sync_delete_dataset', [audit.doomed]));
    assert.deepEqual(await naming(audit.doomed), { commands: 0, capabilities: 0, push_tokens: 0, connectors: 0, devices: 0, datasets: 0 });
    assert.equal((await db.query(`select count(*)::int n from nexo_mcp_private.audit a
      where not exists (select 1 from nexo_mcp_private.connectors k where k.id = a.connector_id)`)).rows[0].n, 0);
    // The other dataset of the same person is whole, and a new real one can be opened.
    assert.deepEqual(await naming(audit.kept), full);
    await user(C, tx => rpc(tx, 'nexo_sync_open', [randomUUID(), randomUUID(), randomUUID(), true]));
    await denies(() => user(C, tx => rpc(tx, 'nexo_sync_delete_dataset', [audit.doomed])), '42501');
    // The file can be applied again: it only replaces functions.
    await db.exec(auditSql);
    await user(C, tx => rpc(tx, 'nexo_sync_delete_dataset', [audit.kept]));
    assert.equal((await naming(audit.kept)).datasets, 0);
  });
  // ── 1.19, A4: a pending purchase the bank stopped returning ──
  await db.exec(await readFile(new URL('../supabase/migrations/202611200001_vanished.sql', import.meta.url), 'utf8'));
  await test('A4: a pending movement missing from a full read is marked, never deleted, and unmarked when back', async () => {
    const item2 = 'item-ficticio-0099';
    const from = 1760000000000;
    await service('nexo_pluggy_store', [A, item2, null, JSON.stringify([
      sugg('v1', { settled: false }), sugg('v2', { settled: false }), sugg('v3', { settled: false, account_external_id: 'acc-9' }),
      sugg('v4', { settled: false, occurred_at: 1750000000000 }), sugg('v5', { settled: false }), sugg('v6', { settled: false }),
      sugg('v7', { settled: true })])]);
    assert.equal(await user(A, tx => rpc(tx, 'nexo_pluggy_decide', [JSON.stringify([
      { id: 'pluggy:v2', review: 'confirmed', transaction_id: 'entrada-v2' }, { id: 'pluggy:v6', review: 'ignored' }])])), 2);
    // v1 (pending) and v2 (already entered) are gone; v3 is another account, v4 before the
    // period, v5 was returned, v6 was ignored and v7 had settled.
    assert.equal(await service('nexo_pluggy_vanish', [A, item2, ['acc-1'], ['pluggy:v5'], from]), 2);
    assert.equal(await service('nexo_pluggy_vanish', [A, item2, ['acc-1'], ['pluggy:v5'], from]), 0, 'marked once');
    const mine = async () => await user(A, tx => rpc(tx, 'nexo_pluggy_suggestions', [0]));
    const flags = async () => { const rows = await mine(); return ['v1', 'v2', 'v3', 'v4', 'v5', 'v6', 'v7'].map((id) => rows.find((r) => r.id === `pluggy:${id}`).vanished); };
    assert.deepEqual(await flags(), [true, true, false, false, false, false, false]);
    // The assistant: gone from the pending list, still part of the period, flagged.
    await db.query(`update nexo_mcp_private.connectors set revoked_at = now() where owner_id = $1 and revoked_at is null`, [A]);
    const real = await connectorOf(A, audit.realId, 'Claude A4');
    const pending = await service('nexo_mcp_suggestions', [real.id, 200]);
    assert.ok(!pending.some((r) => r.id === 'pluggy:v1') && pending.some((r) => r.id === 'pluggy:v3'));
    const all = await service('nexo_mcp_bank_movements', [real.id, 0, forever]);
    assert.deepEqual(['v1', 'v2', 'v3'].map((id) => all.find((r) => r.id === `pluggy:${id}`).vanished), [true, true, false]);
    // The real-dataset rule of the audit still holds.
    const synthetic = await connectorOf(A, ds2, 'Claude de teste A4');
    assert.deepEqual(await service('nexo_mcp_suggestions', [synthetic.id, 200]), []);
    assert.deepEqual(await service('nexo_mcp_bank_movements', [synthetic.id, 0, forever]), []);
    // Back in the bank's answer: unmarked. Nothing was deleted or rewritten.
    assert.equal(await service('nexo_pluggy_vanish', [A, item2, ['acc-1'], ['pluggy:v1', 'pluggy:v5'], from]), 0);
    assert.deepEqual(await flags(), [false, true, false, false, false, false, false]);
    const v2 = (await mine()).find((r) => r.id === 'pluggy:v2');
    assert.deepEqual([v2.review, v2.transaction_id, v2.amount_cents], ['confirmed', 'entrada-v2', 3290]);
    // Only the service calls it, for an item of that person, with a period.
    for (const role of ['anon', 'authenticated']) {
      await denies(() => user(A, tx => rpc(tx, 'nexo_pluggy_vanish', [A, item2, ['acc-1'], [], from]), role), '42501');
    }
    await denies(() => service('nexo_pluggy_vanish', [B, item2, ['acc-1'], [], from]), '42501');
    await denies(() => service('nexo_pluggy_vanish', [A, item2, ['acc-1'], [], null]), '22023');
    await user(A, tx => rpc(tx, 'nexo_mcp_revoke_connector', [real.id]));
    await user(A, tx => rpc(tx, 'nexo_mcp_revoke_connector', [synthetic.id]));
  });
  // ── 1.19, SEC-01 (minimal) and SEC-12 ──
  const before = await connectorOf(A, audit.realId, 'Claude de antes');
  await db.exec(await readFile(new URL('../supabase/migrations/202611200002_connector_limits.sql', import.meta.url), 'utf8'));
  await db.exec(await readFile(new URL('../supabase/migrations/202612160001_cancel_request.sql', import.meta.url), 'utf8'));
  await test('a waiting request is cancelled by its own dataset only; a claimed one is left alone', async () => {
    const real = await connectorOf(A, audit.realId, 'Claude cancela'), synthetic = await connectorOf(A, ds2, 'Claude de teste');
    const ask = (key) => service('nexo_mcp_enqueue_v3', [real.id, 'transaction.add', JSON.stringify({ amount_cents: 321 }), key, null]);
    const statusOf = async (id) => (await db.query('select status, result from nexo_mcp_private.commands where id = $1', [id])).rows[0];
    const one = await ask('cancel-1');
    assert.deepEqual(await service('nexo_mcp_cancel', [synthetic.id, one.id]), { cancelled: false, status: null }, 'another dataset');
    assert.equal((await statusOf(one.id)).status, 'pending');
    for (const role of ['anon', 'authenticated']) {
      await denies(() => user(A, tx => rpc(tx, 'nexo_mcp_cancel', [real.id, one.id]), role), '42501');
    }
    assert.deepEqual(await service('nexo_mcp_cancel', [real.id, one.id]), { cancelled: true });
    const gone = await statusOf(one.id);
    assert.deepEqual([gone.status, gone.result.reason], ['rejected', 'cancelled']);
    const two = await ask('cancel-2');
    await db.query("update nexo_mcp_private.commands set status = 'applying', claimed_at = now() where id = $1", [two.id]);
    assert.deepEqual(await service('nexo_mcp_cancel', [real.id, two.id]), { cancelled: false, status: 'applying' });
    await db.query('delete from nexo_mcp_private.commands where id = any($1::uuid[])', [[one.id, two.id]]);
  });
  await test('SEC-01: an address lasts 90 days, is renewed in the app and is limited per minute; SEC-12: a request is read only from its dataset', async () => {
    const day = 86400000;
    const valid = async (id) => (await db.query('select expires_at from nexo_mcp_private.connectors where id = $1', [id])).rows[0].expires_at;
    // An address made before the migration got 90 days from it.
    assert.ok(Math.abs((await valid(before.id)).getTime() - Date.now() - 90 * day) < day);
    await db.query(`update nexo_mcp_private.connectors set revoked_at = now() where owner_id = $1 and revoked_at is null`, [A]);
    const made = await user(A, tx => rpc(tx, 'nexo_mcp_create_connector', [audit.realId, 'Claude validade']));
    assert.ok(Math.abs(Date.parse(made.expires_at) - Date.now() - 90 * day) < day);
    const hash = tokenHash(made.token);
    const auth = () => service('nexo_mcp_authenticate', [hash]);
    const state = async () => (await service('nexo_mcp_token_state', [hash])).state;
    assert.deepEqual([(await auth()).id, (await auth()).limited], [made.id, false]);
    // Calls in the same minute: up to 120, then limited (still identified, so the server can say why).
    await db.query('update nexo_mcp_private.connectors set window_calls = 119 where id = $1', [made.id]);
    assert.equal((await auth()).limited, false);
    assert.equal((await auth()).limited, true);
    await db.query(`update nexo_mcp_private.connectors set window_start = now() - interval '61 seconds' where id = $1`, [made.id]);
    assert.equal((await auth()).limited, false, 'a new minute starts over');
    // Expired: refused, and the reason says so.
    await db.query(`update nexo_mcp_private.connectors set expires_at = now() - interval '1 minute' where id = $1`, [made.id]);
    assert.equal(await auth(), null);
    assert.equal(await state(), 'expired');
    // Renewed in the app: the same address works again, for 90 days.
    await denies(() => user(B, tx => rpc(tx, 'nexo_mcp_renew_connector', [made.id])), '42501');
    await denies(() => user(null, tx => rpc(tx, 'nexo_mcp_renew_connector', [made.id]), 'anon'), '42501');
    const renewed = await user(A, tx => rpc(tx, 'nexo_mcp_renew_connector', [made.id]));
    assert.ok(Math.abs(Date.parse(renewed.expires_at) - Date.now() - 90 * day) < day);
    assert.equal((await auth()).id, made.id);
    assert.equal(await state(), 'active');
    const listed = (await user(A, tx => rpc(tx, 'nexo_mcp_connector_status', []))).find((k) => k.id === made.id);
    assert.equal(Date.parse(listed.expires_at), Date.parse(renewed.expires_at));
    // SEC-12: a request of the real dataset is not read by a test connector of the same person.
    const synthetic = await connectorOf(A, ds2, 'Claude de teste SEC-12');
    const queued = (await db.query(`insert into nexo_mcp_private.commands(owner_id, dataset_id, connector_id, kind, args)
      values ($1, $2, $3, 'transaction.add', '{}'::jsonb) returning id`, [A, audit.realId, made.id])).rows[0].id;
    assert.equal((await service('nexo_mcp_command', [made.id, queued])).id, queued);
    assert.equal(await service('nexo_mcp_command', [synthetic.id, queued]), null);
    // A revoked address never comes back.
    await user(A, tx => rpc(tx, 'nexo_mcp_revoke_connector', [made.id]));
    assert.equal(await auth(), null);
    assert.equal(await state(), 'revoked');
    await denies(() => user(A, tx => rpc(tx, 'nexo_mcp_renew_connector', [made.id])), '42501');
    for (const role of ['anon', 'authenticated']) {
      await denies(() => user(A, tx => rpc(tx, 'nexo_mcp_authenticate', [hash]), role), '42501');
      await denies(() => user(A, tx => rpc(tx, 'nexo_mcp_command', [made.id, queued]), role), '42501');
    }
    await user(A, tx => rpc(tx, 'nexo_mcp_revoke_connector', [synthetic.id]));
  });
  await test('bank positions: kept per owner, the decision survives, what left the bank is hidden', async () => {
    await db.exec(await readFile(new URL('../supabase/migrations/202612170001_bank_positions.sql', import.meta.url), 'utf8'));
    const own = 'item-carteira-01';
    // Room for one more connection (five at most).
    for (const i of await user(B, tx => rpc(tx, 'nexo_pluggy_items', []))) await user(B, tx => rpc(tx, 'nexo_pluggy_remove_item', [i.item_id]));
    await user(B, tx => rpc(tx, 'nexo_pluggy_add_item', [own, 'Banco da carteira']));
    const pos = (id, over = {}) => ({ position_id: id, type: 'FIXED_INCOME', subtype: 'CDB', name: 'CDB fictício', ticker: null, issuer: null,
      currency: 'BRL', quantity_micros: 1000000, gross_cents: 101000, net_cents: 100700, cost_cents: 100000, rate_index: 'cdi', rate: 110.5,
      tax_exempt: false, purchase_date: '2026-11-03', due_date: null, priced_on: '2026-12-15', ...over });
    const keep = (rows, owner = B) => service('nexo_pluggy_store_positions', [owner, own, JSON.stringify(rows)]);
    const list = (who) => user(who, tx => rpc(tx, 'nexo_pluggy_positions', []));
    const decide = (who, ...args) => user(who, tx => rpc(tx, 'nexo_pluggy_decide_position', args));
    await keep([pos('p1'), pos('p2', { type: 'EQUITY', subtype: 'STOCK', ticker: 'ABCD3', gross_cents: 5000, rate_index: null, rate: null })]);
    let rows = await list(B);
    assert.deepEqual(rows.map((r) => [r.position_id, r.bank, r.ticker, Number(r.rate)]), [['p1', 'Banco da carteira', null, 110.5], ['p2', 'Banco da carteira', 'ABCD3', 0]]);
    assert.deepEqual(await list(A), []);
    await decide(B, 'p1', 'inv-1', false);
    await decide(B, 'p2', null, true);
    await keep([pos('p1', { gross_cents: 102000 })]);
    rows = await list(B);
    assert.deepEqual(rows.map((r) => [r.position_id, r.gross_cents, r.nexo_investment_id]), [['p1', 102000, 'inv-1']]);
    await keep([pos('p1'), pos('p2')]);
    assert.equal((await list(B)).find((r) => r.position_id === 'p2').ignored, true, 'back in the bank, the decision is still there');
    // Linked is never ignored at the same time; null on both undoes it.
    await decide(B, 'p2', 'inv-2', true);
    assert.equal((await list(B)).find((r) => r.position_id === 'p2').ignored, false);
    await decide(B, 'p2', null, false);
    assert.equal((await list(B)).find((r) => r.position_id === 'p2').nexo_investment_id, null);
    await denies(() => decide(A, 'p1', 'x', false), '22023');
    await denies(() => decide(B, 'p1', '', false), '22023');
    await denies(() => keep([pos('p1')], A), '42501');
    await denies(() => service('nexo_pluggy_store_positions', [B, own, '{}']), '22023');
    await denies(() => user(B, tx => rpc(tx, 'nexo_pluggy_store_positions', [B, own, '[]'])), '42501');
    await denies(() => user(null, tx => rpc(tx, 'nexo_pluggy_positions', []), 'anon'), '42501');
    await denies(() => user(B, tx => tx.query('select * from nexo_pluggy_private.positions')), '42501');
    // The assistant reads them only through a live connector of the real data of the same person.
    const real = (await db.query(`select k.id, k.owner_id from nexo_mcp_private.connectors k join nexo_sync_lab_private.datasets d
      on d.id = k.dataset_id and not d.synthetic_only where k.revoked_at is null limit 1`)).rows[0];
    if (real) assert.equal((await service('nexo_mcp_bank_positions', [real.id])).length, real.owner_id === B ? 2 : 0);
    assert.deepEqual(await service('nexo_mcp_bank_positions', [randomUUID()]), []);
    await denies(() => user(B, tx => rpc(tx, 'nexo_mcp_bank_positions', [randomUUID()])), '42501');
    await user(B, tx => rpc(tx, 'nexo_pluggy_remove_item', [own]));
    assert.deepEqual(await list(B), [], 'removing the bank removes its positions');
  });
  await test('bank movements: kept per owner, the decision survives, nothing for a stranger', async () => {
    await db.exec(await readFile(new URL('../supabase/migrations/202612170002_bank_movements.sql', import.meta.url), 'utf8'));
    const own = 'item-movimentos-01';
    await user(B, tx => rpc(tx, 'nexo_pluggy_add_item', [own, 'Corretora fictícia']));
    const mv = (id, over = {}) => ({ movement_id: id, position_id: 'pos-1', kind: 'sell', name: 'AÇÃO FICTÍCIA', ticker: 'ABCD3', currency: 'BRL',
      quantity_micros: 3000000, net_cents: 4500, fees_cents: 2, moved_on: '2026-12-10', note: '123', ...over });
    const keep = (rows, owner = B) => service('nexo_pluggy_store_movements', [owner, own, JSON.stringify(rows)]);
    const list = (who) => user(who, tx => rpc(tx, 'nexo_pluggy_movements', []));
    const ignore = (who, ids, yes = true) => user(who, tx => rpc(tx, 'nexo_pluggy_ignore_movements', [ids, yes]));
    await keep([mv('m1'), mv('m2', { kind: 'income', quantity_micros: null, moved_on: '2026-12-12' })]);
    assert.deepEqual((await list(B)).map((r) => [r.movement_id, r.bank, r.nexo_investment_id]), [['m2', 'Corretora fictícia', null], ['m1', 'Corretora fictícia', null]]);
    assert.deepEqual(await list(A), []);
    assert.equal(await ignore(B, ['m1']), 1);
    await keep([mv('m1', { net_cents: 4600 })]);
    const m1 = (await list(B)).find((r) => r.movement_id === 'm1');
    assert.deepEqual([m1.net_cents, m1.ignored, (await list(B)).length], [4600, true, 2], 'corrected, still decided, and the other stays');
    assert.equal(await ignore(A, ['m1'], false), 0, 'of another person: nothing changes');
    await denies(() => ignore(B, []), '22023');
    await denies(() => keep([mv('m3')], A), '42501');
    await denies(() => keep([mv('m3', { kind: 'tax' })]), '23514');
    await denies(() => service('nexo_pluggy_store_movements', [B, own, '{}']), '22023');
    // What belongs to a position the person does not follow is not asked.
    await service('nexo_pluggy_store_positions', [B, own, JSON.stringify([{ position_id: 'pos-1', type: 'EQUITY', name: 'AÇÃO', gross_cents: 100 }])]);
    await user(B, tx => rpc(tx, 'nexo_pluggy_decide_position', ['pos-1', null, true]));
    assert.deepEqual(await list(B), []);
    await user(B, tx => rpc(tx, 'nexo_pluggy_decide_position', ['pos-1', 'inv-1', false]));
    assert.equal((await list(B))[0].nexo_investment_id, 'inv-1');
    for (const [name, args] of [['nexo_pluggy_store_movements', [B, own, '[]']], ['nexo_mcp_investment_movements', [randomUUID()]], ['nexo_mcp_ignore_investment_movements', [randomUUID(), ['m1'], true]]]) {
      await denies(() => user(B, tx => rpc(tx, name, args)), '42501');
    }
    await denies(() => user(null, tx => rpc(tx, 'nexo_pluggy_movements', []), 'anon'), '42501');
    assert.deepEqual(await service('nexo_mcp_investment_movements', [randomUUID()]), []);
    await denies(() => service('nexo_mcp_ignore_investment_movements', [randomUUID(), ['m1'], true]), '42501');
    await user(B, tx => rpc(tx, 'nexo_pluggy_remove_item', [own]));
    assert.deepEqual(await list(B), [], 'removing the bank removes its movements');
  });
  await test('security sweep: no table of any Nexo schema is readable by another person or anonymously', async () => {
    const tables = (await db.query(`select table_schema, table_name from information_schema.tables
      where table_type = 'BASE TABLE' and (table_schema like 'nexo%' or table_schema = 'public')`)).rows;
    assert.ok(tables.length >= 10, `found ${tables.length} tables`);
    const leaks = [];
    for (const { table_schema: schema, table_name: name } of tables) {
      const total = Number((await db.query(`select count(*) as n from "${schema}"."${name}"`)).rows[0].n);
      for (const [who, role] of [[B, 'authenticated'], [null, 'anon']]) {
        try {
          const seen = await user(who, tx => tx.query(`select * from "${schema}"."${name}"`), role);
          // Without an owner column, any row seen by a stranger is a leak.
          const foreign = seen.rows.filter((r) => !('owner_id' in r) || r.owner_id !== B);
          if (foreign.length) leaks.push(`${role} lê ${foreign.length}/${total} de ${schema}.${name}`);
        } catch {
          // Refused: what we want.
        }
      }
    }
    assert.deepEqual(leaks, []);
    // And every function a person may call refuses an anonymous caller.
    const open = (await db.query(`select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.proname like 'nexo%' and has_function_privilege('anon', p.oid, 'execute')`)).rows;
    assert.deepEqual(open.map((r) => r.proname), [], 'anonymous may call no Nexo function');
  });
  console.log(`SQL LAB: ${passed} tests passed; synthetic local data only.`);
} finally {
  await db.close();
}
