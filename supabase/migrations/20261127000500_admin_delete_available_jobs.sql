-- Apply after 20261127000400_add_prepaid_booking_wallets.sql. Safe to rerun.
begin;

-- Share the prepaid cancellation transaction between the customer and admin flows.
create or replace function private.cancel_unassigned_prepaid_request(p_request_id uuid)
returns text
language plpgsql set search_path = ''
as $$
declare
  request_status text;
  funding public.booking_finances%rowtype;
begin
  select status into strict request_status from public.cleaning_requests
  where id = p_request_id for update;

  select * into funding from public.booking_finances where request_id = p_request_id;
  if not found then
    raise exception 'This request does not use prepaid checkout';
  end if;
  if request_status = 'cancelled' then
    return request_status;
  end if;
  if request_status not in ('awaiting_payment', 'open') then
    raise exception 'This request can only be cancelled before a cleaner accepts it';
  end if;

  if funding.status = 'held' then
    insert into private.wash_wallet_transfers (request_id, kind, amount_sen)
    values (p_request_id, 'cancellation_credit', funding.total_sen);
  end if;
  update public.booking_finances set status = 'cancelled', closed_at = now() where request_id = p_request_id;
  update public.cleaning_requests set status = 'cancelled' where id = p_request_id;
  return 'cancelled';
end;
$$;

revoke all on function private.cancel_unassigned_prepaid_request(uuid) from public, anon, authenticated, service_role;

create or replace function public.cancel_prepaid_cleaning_request(p_request_id uuid)
returns text
language plpgsql security definer set search_path = ''
as $$
begin
  perform 1 from public.cleaning_requests
  where id = p_request_id and customer_id = (select auth.uid()) for update;
  if not found then
    raise exception 'Only the customer can cancel this request';
  end if;

  return private.cancel_unassigned_prepaid_request(p_request_id);
end;
$$;

create or replace function public.delete_available_cleaning_job(p_request_id uuid)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  request_status text;
begin
  if not private.is_admin() then
    raise exception 'Admin access is required to delete jobs' using errcode = '42501';
  end if;

  -- The acceptance RPC updates the same row. Only one action can win.
  select status into request_status from public.cleaning_requests
  where id = p_request_id for update;
  if not found or request_status = 'cancelled' then
    return 'already_removed';
  end if;
  if request_status <> 'open' or exists (
    select 1 from public.bookings where request_id = p_request_id
  ) then
    raise exception 'Only available jobs can be deleted. Refresh the job list to see its current status.';
  end if;

  if exists (select 1 from public.booking_finances where request_id = p_request_id) then
    return private.cancel_unassigned_prepaid_request(p_request_id);
  end if;

  delete from public.cleaning_requests where id = p_request_id;
  return 'deleted';
end;
$$;

revoke all on function public.delete_available_cleaning_job(uuid) from public, anon;
grant execute on function public.delete_available_cleaning_job(uuid) to authenticated;

notify pgrst, 'reload schema';

commit;
