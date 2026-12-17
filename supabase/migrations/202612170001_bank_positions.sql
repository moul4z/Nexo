-- Nexo: investment positions from Open Finance (Pluggy /v2/investments), so
-- the app can compare its portfolio with the banks. Only what the comparison
-- needs is kept: no owner name, tax number or security number. Nothing here
-- creates an investment or moves money: the person decides each one.
begin;

create table if not exists nexo_pluggy_private.positions (
  owner_id uuid not null,
  item_id text not null,
  position_id text not null check (position_id ~ '^[0-9A-Za-z-]{1,64}$'),
  type text not null check (type in ('COE', 'EQUITY', 'ETF', 'FIXED_INCOME', 'MUTUAL_FUND', 'SECURITY', 'OTHER')),
  subtype text not null default '' check (length(subtype) <= 40),
  name text not null check (length(name) between 1 and 120),
  ticker text check (ticker is null or ticker ~ '^[A-Z0-9]{1,12}$'),
  issuer text check (issuer is null or length(issuer) <= 120),
  currency text not null default 'BRL' check (length(currency) = 3),
  quantity_micros bigint,
  gross_cents bigint not null,
  net_cents bigint,
  cost_cents bigint,
  rate_index text check (rate_index is null or rate_index in ('cdi', 'selic', 'pre', 'ipca')),
  rate numeric,
  tax_exempt boolean,
  purchase_date date,
  due_date date,
  priced_on date,
  -- The person's decision: the investment of the Nexo it is, or ignored.
  nexo_investment_id text check (nexo_investment_id is null or length(nexo_investment_id) between 1 and 128),
  ignored boolean not null default false,
  -- False when the bank stopped returning it (sold, matured). The decision
  -- stays in case it comes back.
  active boolean not null default true,
  fetched_at timestamptz not null default now(),
  primary key (owner_id, position_id),
  foreign key (owner_id, item_id) references nexo_pluggy_private.items(owner_id, item_id) on delete cascade
);
alter table nexo_pluggy_private.positions enable row level security;
revoke all on nexo_pluggy_private.positions from public, anon, authenticated;

-- Called by pluggy-sync (service role) after a complete read of the item.
create or replace function public.nexo_pluggy_store_positions(p_owner uuid, p_item_id text, p_positions jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare v_row jsonb;
begin
  if not exists(select 1 from nexo_pluggy_private.items
      where owner_id = p_owner and item_id = p_item_id) then
    raise exception using errcode = '42501', message = 'item_unavailable';
  end if;
  if p_positions is null or jsonb_typeof(p_positions) <> 'array' or jsonb_array_length(p_positions) > 500 then
    raise exception using errcode = '22023', message = 'invalid_positions';
  end if;
  update nexo_pluggy_private.positions p set active = false
    where p.owner_id = p_owner and p.item_id = p_item_id and p.active
      and not exists(select 1 from jsonb_array_elements(p_positions) x where x->>'position_id' = p.position_id);
  for v_row in select * from jsonb_array_elements(p_positions) loop
    insert into nexo_pluggy_private.positions(owner_id, item_id, position_id, type, subtype, name, ticker,
        issuer, currency, quantity_micros, gross_cents, net_cents, cost_cents, rate_index, rate, tax_exempt,
        purchase_date, due_date, priced_on, active, fetched_at)
      values (p_owner, p_item_id, v_row->>'position_id', v_row->>'type', coalesce(v_row->>'subtype', ''),
        v_row->>'name', v_row->>'ticker', v_row->>'issuer', coalesce(v_row->>'currency', 'BRL'),
        (v_row->>'quantity_micros')::bigint, (v_row->>'gross_cents')::bigint, (v_row->>'net_cents')::bigint,
        (v_row->>'cost_cents')::bigint, v_row->>'rate_index', (v_row->>'rate')::numeric,
        (v_row->>'tax_exempt')::boolean, (v_row->>'purchase_date')::date, (v_row->>'due_date')::date,
        (v_row->>'priced_on')::date, true, now())
    on conflict (owner_id, position_id) do update set
      item_id = excluded.item_id, type = excluded.type, subtype = excluded.subtype, name = excluded.name,
      ticker = excluded.ticker, issuer = excluded.issuer, currency = excluded.currency,
      quantity_micros = excluded.quantity_micros, gross_cents = excluded.gross_cents,
      net_cents = excluded.net_cents, cost_cents = excluded.cost_cents, rate_index = excluded.rate_index,
      rate = excluded.rate, tax_exempt = excluded.tax_exempt, purchase_date = excluded.purchase_date,
      due_date = excluded.due_date, priced_on = excluded.priced_on, active = true, fetched_at = now();
      -- nexo_investment_id and ignored (the person's decision) are kept.
  end loop;
end;
$$;

create or replace function nexo_pluggy_private.positions_of(p_owner uuid)
returns jsonb language sql stable set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'position_id', p.position_id, 'bank', i.label, 'type', p.type, 'subtype', p.subtype,
      'name', p.name, 'ticker', p.ticker, 'issuer', p.issuer, 'currency', p.currency,
      'quantity_micros', p.quantity_micros, 'gross_cents', p.gross_cents, 'net_cents', p.net_cents,
      'cost_cents', p.cost_cents, 'rate_index', p.rate_index, 'rate', p.rate, 'tax_exempt', p.tax_exempt,
      'purchase_date', p.purchase_date, 'due_date', p.due_date, 'priced_on', p.priced_on,
      'nexo_investment_id', p.nexo_investment_id, 'ignored', p.ignored, 'fetched_at', p.fetched_at)
    order by i.created_at, p.gross_cents desc, p.position_id), '[]'::jsonb)
  from nexo_pluggy_private.positions p
  join nexo_pluggy_private.items i on i.owner_id = p.owner_id and i.item_id = p.item_id
  where p.owner_id = p_owner and p.active;
$$;
revoke all on function nexo_pluggy_private.positions_of(uuid) from public, anon, authenticated;

create or replace function public.nexo_pluggy_positions()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_user uuid := auth.uid();
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'authentication_required';
  end if;
  return nexo_pluggy_private.positions_of(v_user);
end;
$$;

create or replace function public.nexo_pluggy_decide_position(
  p_position_id text, p_nexo_investment_id text, p_ignored boolean
) returns void language plpgsql security definer set search_path = '' as $$
declare v_user uuid := auth.uid();
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'authentication_required';
  end if;
  if p_nexo_investment_id is not null and length(p_nexo_investment_id) not between 1 and 128 then
    raise exception using errcode = '22023', message = 'invalid_investment';
  end if;
  update nexo_pluggy_private.positions
    set nexo_investment_id = p_nexo_investment_id,
        ignored = coalesce(p_ignored, false) and p_nexo_investment_id is null
    where owner_id = v_user and position_id = p_position_id;
  if not found then
    raise exception using errcode = '22023', message = 'position_unavailable';
  end if;
end;
$$;

-- For the assistant: the same list, only for the connector of the real data.
create or replace function public.nexo_mcp_bank_positions(p_connector_id uuid)
returns jsonb language sql security definer set search_path = '' as $$
  select coalesce((select nexo_pluggy_private.positions_of(k.owner_id)
    from nexo_mcp_private.connectors k
    join nexo_sync_lab_private.datasets d
      on d.id = k.dataset_id and d.owner_id = k.owner_id and not d.synthetic_only
    where k.id = p_connector_id and k.revoked_at is null), '[]'::jsonb);
$$;

create or replace function public.nexo_mcp_decide_position(
  p_connector_id uuid, p_position_id text, p_nexo_investment_id text, p_ignored boolean)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  v_row nexo_mcp_private.connectors%rowtype;
  v_count integer;
begin
  select * into v_row from nexo_mcp_private.connectors
    where id = p_connector_id and revoked_at is null;
  if not found or v_row.scope <> 'write' then
    raise exception using errcode = '42501', message = 'read_only_connector';
  end if;
  if p_nexo_investment_id is not null and length(p_nexo_investment_id) not between 1 and 128 then
    raise exception using errcode = '22023', message = 'invalid_investment';
  end if;
  if not exists (select 1 from nexo_sync_lab_private.datasets
      where id = v_row.dataset_id and owner_id = v_row.owner_id and not synthetic_only) then
    return 0;
  end if;
  update nexo_pluggy_private.positions
    set nexo_investment_id = p_nexo_investment_id,
        ignored = coalesce(p_ignored, false) and p_nexo_investment_id is null
    where owner_id = v_row.owner_id and position_id = p_position_id;
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;
revoke all on function public.nexo_mcp_decide_position(uuid, text, text, boolean) from public, anon, authenticated;
grant execute on function public.nexo_mcp_decide_position(uuid, text, text, boolean) to service_role;

revoke all on function public.nexo_pluggy_store_positions(uuid, text, jsonb) from public, anon, authenticated;
grant execute on function public.nexo_pluggy_store_positions(uuid, text, jsonb) to service_role;
revoke all on function public.nexo_mcp_bank_positions(uuid) from public, anon, authenticated;
grant execute on function public.nexo_mcp_bank_positions(uuid) to service_role;
revoke all on function public.nexo_pluggy_positions() from public, anon;
grant execute on function public.nexo_pluggy_positions() to authenticated;
revoke all on function public.nexo_pluggy_decide_position(text, text, boolean) from public, anon;
grant execute on function public.nexo_pluggy_decide_position(text, text, boolean) to authenticated;

notify pgrst, 'reload schema';
commit;
