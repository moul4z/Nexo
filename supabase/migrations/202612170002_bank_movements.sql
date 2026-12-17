-- Nexo: purchases, sales and income of the investments, from Open Finance
-- (Pluggy /v2/investments/{id}/transactions). Kept apart from the portfolio:
-- the app and the assistant show what is missing and the person registers
-- it. Nothing here creates an operation or moves money. No owner name or tax
-- number is kept.
begin;

create table if not exists nexo_pluggy_private.investment_movements (
  owner_id uuid not null,
  item_id text not null,
  movement_id text not null check (movement_id ~ '^[0-9A-Za-z-]{1,64}$'),
  position_id text not null check (position_id ~ '^[0-9A-Za-z-]{1,64}$'),
  kind text not null check (kind in ('buy', 'sell', 'income', 'amortization')),
  name text not null check (length(name) between 1 and 120),
  ticker text check (ticker is null or ticker ~ '^[A-Z0-9]{1,12}$'),
  currency text not null default 'BRL' check (length(currency) = 3),
  quantity_micros bigint check (quantity_micros is null or quantity_micros > 0),
  -- What left the account in a purchase, or reached it in the others.
  net_cents bigint not null check (net_cents > 0),
  fees_cents bigint not null default 0 check (fees_cents >= 0),
  moved_on date not null,
  note text check (note is null or length(note) <= 40),
  -- The person said it is already registered, or does not matter.
  ignored boolean not null default false,
  fetched_at timestamptz not null default now(),
  primary key (owner_id, movement_id),
  foreign key (owner_id, item_id) references nexo_pluggy_private.items(owner_id, item_id) on delete cascade
);
alter table nexo_pluggy_private.investment_movements enable row level security;
revoke all on nexo_pluggy_private.investment_movements from public, anon, authenticated;

-- Called by pluggy-sync (service role). Adds and corrects; what the bank
-- stops returning stays, because its history is shorter than ours.
create or replace function public.nexo_pluggy_store_movements(p_owner uuid, p_item_id text, p_movements jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare v_row jsonb;
begin
  if not exists(select 1 from nexo_pluggy_private.items
      where owner_id = p_owner and item_id = p_item_id) then
    raise exception using errcode = '42501', message = 'item_unavailable';
  end if;
  if p_movements is null or jsonb_typeof(p_movements) <> 'array' or jsonb_array_length(p_movements) > 2000 then
    raise exception using errcode = '22023', message = 'invalid_movements';
  end if;
  for v_row in select * from jsonb_array_elements(p_movements) loop
    insert into nexo_pluggy_private.investment_movements(owner_id, item_id, movement_id, position_id, kind, name,
        ticker, currency, quantity_micros, net_cents, fees_cents, moved_on, note)
      values (p_owner, p_item_id, v_row->>'movement_id', v_row->>'position_id', v_row->>'kind', v_row->>'name',
        v_row->>'ticker', coalesce(v_row->>'currency', 'BRL'), (v_row->>'quantity_micros')::bigint,
        (v_row->>'net_cents')::bigint, coalesce((v_row->>'fees_cents')::bigint, 0), (v_row->>'moved_on')::date,
        v_row->>'note')
    on conflict (owner_id, movement_id) do update set
      item_id = excluded.item_id, position_id = excluded.position_id, kind = excluded.kind, name = excluded.name,
      ticker = excluded.ticker, currency = excluded.currency, quantity_micros = excluded.quantity_micros,
      net_cents = excluded.net_cents, fees_cents = excluded.fees_cents, moved_on = excluded.moved_on,
      note = excluded.note, fetched_at = now();
      -- ignored (the person's decision) is kept.
  end loop;
end;
$$;

create or replace function nexo_pluggy_private.movements_of(p_owner uuid)
returns jsonb language sql stable set search_path = '' as $$
  select coalesce(jsonb_agg(to_jsonb(x) order by x.moved_on desc, x.movement_id), '[]'::jsonb) from (
    select m.movement_id, m.position_id, i.label as bank, m.kind, m.name, m.ticker, m.currency, m.quantity_micros,
      m.net_cents, m.fees_cents, m.moved_on, m.note, m.ignored, p.nexo_investment_id
    from nexo_pluggy_private.investment_movements m
    join nexo_pluggy_private.items i on i.owner_id = m.owner_id and i.item_id = m.item_id
    left join nexo_pluggy_private.positions p on p.owner_id = m.owner_id and p.position_id = m.position_id
    where m.owner_id = p_owner and not coalesce(p.ignored, false)
    order by m.moved_on desc, m.movement_id limit 1000) x;
$$;
revoke all on function nexo_pluggy_private.movements_of(uuid) from public, anon, authenticated;

create or replace function nexo_pluggy_private.ignore_movements(p_owner uuid, p_ids text[], p_ignored boolean)
returns integer language plpgsql set search_path = '' as $$
declare v_count integer;
begin
  if p_ids is null or cardinality(p_ids) not between 1 and 200 then
    raise exception using errcode = '22023', message = 'invalid_movements';
  end if;
  update nexo_pluggy_private.investment_movements set ignored = coalesce(p_ignored, false)
    where owner_id = p_owner and movement_id = any(p_ids);
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;
revoke all on function nexo_pluggy_private.ignore_movements(uuid, text[], boolean) from public, anon, authenticated;

create or replace function public.nexo_pluggy_movements()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_user uuid := auth.uid();
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'authentication_required';
  end if;
  return nexo_pluggy_private.movements_of(v_user);
end;
$$;

create or replace function public.nexo_pluggy_ignore_movements(p_ids text[], p_ignored boolean)
returns integer language plpgsql security definer set search_path = '' as $$
declare v_user uuid := auth.uid();
begin
  if v_user is null then
    raise exception using errcode = '42501', message = 'authentication_required';
  end if;
  return nexo_pluggy_private.ignore_movements(v_user, p_ids, p_ignored);
end;
$$;

-- For the assistant: only the connector of the real data.
create or replace function public.nexo_mcp_investment_movements(p_connector_id uuid)
returns jsonb language sql security definer set search_path = '' as $$
  select coalesce((select nexo_pluggy_private.movements_of(k.owner_id)
    from nexo_mcp_private.connectors k
    join nexo_sync_lab_private.datasets d
      on d.id = k.dataset_id and d.owner_id = k.owner_id and not d.synthetic_only
    where k.id = p_connector_id and k.revoked_at is null), '[]'::jsonb);
$$;

create or replace function public.nexo_mcp_ignore_investment_movements(p_connector_id uuid, p_ids text[], p_ignored boolean)
returns integer language plpgsql security definer set search_path = '' as $$
declare v_row nexo_mcp_private.connectors%rowtype;
begin
  select * into v_row from nexo_mcp_private.connectors where id = p_connector_id and revoked_at is null;
  if not found or v_row.scope <> 'write' then
    raise exception using errcode = '42501', message = 'read_only_connector';
  end if;
  if not exists (select 1 from nexo_sync_lab_private.datasets
      where id = v_row.dataset_id and owner_id = v_row.owner_id and not synthetic_only) then
    return 0;
  end if;
  return nexo_pluggy_private.ignore_movements(v_row.owner_id, p_ids, p_ignored);
end;
$$;

revoke all on function public.nexo_pluggy_store_movements(uuid, text, jsonb) from public, anon, authenticated;
grant execute on function public.nexo_pluggy_store_movements(uuid, text, jsonb) to service_role;
revoke all on function public.nexo_mcp_investment_movements(uuid) from public, anon, authenticated;
grant execute on function public.nexo_mcp_investment_movements(uuid) to service_role;
revoke all on function public.nexo_mcp_ignore_investment_movements(uuid, text[], boolean) from public, anon, authenticated;
grant execute on function public.nexo_mcp_ignore_investment_movements(uuid, text[], boolean) to service_role;
revoke all on function public.nexo_pluggy_movements() from public, anon;
grant execute on function public.nexo_pluggy_movements() to authenticated;
revoke all on function public.nexo_pluggy_ignore_movements(text[], boolean) from public, anon;
grant execute on function public.nexo_pluggy_ignore_movements(text[], boolean) to authenticated;

notify pgrst, 'reload schema';
commit;
