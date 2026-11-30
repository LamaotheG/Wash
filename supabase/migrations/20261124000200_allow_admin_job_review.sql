-- Requires the core Wash migration and its private.is_admin() role check.
begin;

drop policy if exists "Admins can read all cleaning requests" on public.cleaning_requests;
create policy "Admins can read all cleaning requests"
on public.cleaning_requests for select to authenticated
using ((select private.is_admin()));

drop policy if exists "Admins can read all request addresses" on public.request_addresses;
create policy "Admins can read all request addresses"
on public.request_addresses for select to authenticated
using ((select private.is_admin()));

drop policy if exists "Admins can read all bookings" on public.bookings;
create policy "Admins can read all bookings"
on public.bookings for select to authenticated
using ((select private.is_admin()));

commit;
