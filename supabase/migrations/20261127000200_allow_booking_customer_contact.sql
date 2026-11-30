begin;

-- Add profiles for accounts created before the signup trigger was installed.
insert into public.profiles (id, full_name)
select id, coalesce(raw_user_meta_data ->> 'full_name', '')
from auth.users
on conflict (id) do nothing;

-- Return only the phone number. Authorize against the active booking in the
-- database so a caller cannot gain access by supplying a customer ID.
create or replace function public.get_booking_customer_phone(p_booking_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select nullif(btrim(customer.phone), '')
  from public.bookings as booking
  join public.profiles as customer on customer.id = booking.customer_id
  join public.cleaning_requests as request on request.id = booking.request_id
  where booking.id = p_booking_id
    and booking.cleaner_id = (select auth.uid())
    and booking.status in ('accepted', 'in_progress')
    and request.status in ('assigned', 'in_progress');
$$;

revoke all on function public.get_booking_customer_phone(uuid) from public, anon;
grant execute on function public.get_booking_customer_phone(uuid) to authenticated;

notify pgrst, 'reload schema';

commit;
