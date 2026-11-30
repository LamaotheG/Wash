-- Permanently clear Wash jobs and their dependent database records.
-- Run the entire script in the Wash Supabase SQL Editor.
begin;

lock table public.cleaning_requests, public.bookings, public.booking_finances,
  private.wash_provider_payments, private.wash_wallet_transfers
  in share row exclusive mode;

do $$
begin
  if exists (select 1 from public.booking_finances where paid_at is not null)
    or exists (select 1 from private.wash_provider_payments)
    or exists (select 1 from private.wash_wallet_transfers) then
    raise exception 'Reset stopped because a job has payment or wallet activity.';
  end if;
end;
$$;

delete from public.cleaning_reviews;
delete from public.booking_finances;
delete from public.bookings;
delete from public.cleaning_requests;

-- Addresses, attachment records and cleaner declines are removed by foreign keys.
select count(*) as jobs_remaining from public.cleaning_requests;

commit;
