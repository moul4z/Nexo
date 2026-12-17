-- Nexo 1.20: the assistant takes back a request no device has started.
--
-- A wrong or stuck request used to hold every later one, and correcting it
-- meant waiting for the app. Only a request still 'pending' is cancelled:
-- one a device already claimed may have been recorded, so it is left alone
-- (undo it once it is done). It ends as 'rejected' with the reason
-- 'cancelled', so the history keeps it and the same request can be sent
-- again.
--
-- Only adds a function. No request, decision or amount is changed here.
begin;

create or replace function public.nexo_mcp_cancel(p_connector_id uuid, p_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_row nexo_mcp_private.connectors%rowtype;
  v_status text;
begin
  select * into v_row from nexo_mcp_private.connectors
    where id = p_connector_id and revoked_at is null;
  if not found then
    raise exception using errcode = '42501', message = 'connector_unavailable';
  end if;
  if v_row.scope <> 'write' then
    raise exception using errcode = '42501', message = 'read_only_connector';
  end if;
  update nexo_mcp_private.commands set status = 'rejected', finished_at = now(),
      result = jsonb_build_object('reason', 'cancelled', 'message', 'Cancelado antes de gravar.')
    where id = p_id and owner_id = v_row.owner_id and dataset_id = v_row.dataset_id
      and status = 'pending';
  if found then return jsonb_build_object('cancelled', true); end if;
  select status into v_status from nexo_mcp_private.commands
    where id = p_id and owner_id = v_row.owner_id and dataset_id = v_row.dataset_id;
  return jsonb_build_object('cancelled', false, 'status', v_status);
end;
$$;

revoke all on function public.nexo_mcp_cancel(uuid, uuid) from public, anon, authenticated;
grant execute on function public.nexo_mcp_cancel(uuid, uuid) to service_role;

notify pgrst, 'reload schema';

commit;
