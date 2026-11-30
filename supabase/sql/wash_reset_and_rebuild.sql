-- DESTRUCTIVE: Reset and rebuild Wash in the current Supabase project
-- This permanently removes Wash profiles, applications, requests, addresses,
-- bookings, reviews, and wallet/payment records. Existing Auth users and their
-- Wash admin role are kept by default; profiles are rebuilt from signup data.
-- To also delete every Auth account in this Supabase project, change the option
-- below to true. Only use that option in a Supabase project dedicated to Wash.
-- Empty the wash-job-media bucket through the Storage dashboard first.
-- Run this entire file at once. Reset and setup use the same transaction.

begin;

create temporary table wash_reset_options (
  delete_auth_users boolean not null
) on commit drop;
insert into pg_temp.wash_reset_options values (false);

create temporary table wash_reset_admins (
  id uuid primary key
) on commit drop;

do $$
begin
  if not (select delete_auth_users from pg_temp.wash_reset_options)
      and to_regclass('public.profiles') is not null then
    insert into pg_temp.wash_reset_admins (id)
    select id from public.profiles where role = 'admin';
  end if;

  -- Remove these triggers only if they call the Wash profile function.
  if exists (
    select 1 from pg_trigger
    where tgrelid = 'auth.users'::regclass and tgname = 'on_auth_user_created'
      and tgfoid = to_regprocedure('public.handle_new_user()')
  ) then
    drop trigger on_auth_user_created on auth.users;
  end if;
  if exists (
    select 1 from pg_trigger
    where tgrelid = 'auth.users'::regclass and tgname = 'wash_profile_on_auth_user_created'
      and tgfoid = to_regprocedure('public.handle_new_user()')
  ) then
    drop trigger wash_profile_on_auth_user_created on auth.users;
  end if;
end;
$$;

do $$
begin
  if exists (select 1 from storage.objects where bucket_id = 'wash-job-media') then
    raise exception 'Empty the wash-job-media bucket through Supabase Storage before resetting Wash';
  end if;
end;
$$;

drop policy if exists "Wash users can upload job media" on storage.objects;
drop policy if exists "Wash users can read authorized job files" on storage.objects;
drop policy if exists "Wash users can remove unlinked job files" on storage.objects;

-- Drop only the known Wash tables. Breaking dependencies outside Wash causes
-- the transaction to fail instead of dropping external objects.
drop table if exists
  private.booking_cleaner_declines,
  private.cleaner_application_student,
  private.cleaner_application_identity,
  private.wash_wallet_transfers,
  private.wash_provider_payments,
  private.wash_checkout_settings,
  public.cleaning_request_media,
  public.cleaning_reviews,
  public.booking_finances,
  public.bookings,
  public.request_addresses,
  public.cleaning_requests,
  public.cleaner_profiles,
  public.profiles
restrict;

drop function if exists public.create_cleaning_request_with_pin(
  text, numeric, integer, integer, timestamptz, text, text, text, text, text, double precision, double precision
);
drop function if exists public.create_cleaning_request(text, numeric, timestamptz, text, text, text, text, text);
drop function if exists public.create_cleaning_request(
  text, numeric, integer, integer, timestamptz, text, text, text, text, text
);
drop function if exists public.accept_cleaning_job(uuid);
drop function if exists public.handle_new_user();
drop function if exists public.get_booking_customer_phone(uuid);
drop function if exists public.get_admin_job_submitter(uuid);
drop function if exists public.get_cleaner_job_submitter(uuid);
drop function if exists public.get_booking_cleaner_profile(uuid);
drop function if exists public.respond_to_booking_cleaner(uuid, boolean);
drop function if exists public.submit_cleaner_application(text, text);
drop function if exists public.submit_cleaner_identity_application(text, text, text, text, text);
drop function if exists public.submit_cleaner_student_application(text, text, text, text, text);
drop function if exists public.submit_cleaner_student_application(text, text, text, text, text, text);
drop function if exists public.submit_cleaner_student_application(text, text, text, text, text, text, text);
drop function if exists public.read_cleaner_application_identity(uuid);
drop function if exists public.list_cleaner_applications();
drop function if exists public.review_cleaner_application(uuid, text, text);
drop function if exists public.confirm_cleaning_payment(uuid, text, text, bigint, text);
drop function if exists public.mark_cleaning_complete(uuid);
drop function if exists public.approve_cleaning_work(uuid, integer, text);
drop function if exists public.cancel_prepaid_cleaning_request(uuid);
drop function if exists public.delete_available_cleaning_job(uuid);
drop function if exists private.cancel_unassigned_prepaid_request(uuid);
drop function if exists public.get_my_wash_wallet();
drop function if exists private.wash_can_read_booking_finances(uuid);
drop function if exists private.wash_has_required_payment(uuid);
drop function if exists public.submit_cleaning_request(
  uuid, text, numeric, integer, integer, timestamptz, text, text, text, text, text, jsonb
);
drop function if exists public.approve_cleaning_job(uuid);
drop function if exists private.wash_can_read_job_object(text);
drop function if exists private.wash_job_object_is_attached(text);
drop function if exists private.wash_can_read_job_media(uuid);
drop function if exists private.wash_can_browse_job(uuid, text, text);
drop function if exists private.is_admin();

do $$
begin
  if (select delete_auth_users from pg_temp.wash_reset_options) then
    delete from auth.users;
  end if;
end;
$$;

-- Install the current Wash schema, with prepaid checkout off.

-- Wash tables, profiles, and access policies
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null default '',
  phone text,
  role text not null default 'customer'
    check (role in ('customer', 'cleaner', 'admin')),
  created_at timestamptz not null default now()
);

create table public.cleaner_profiles (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  bio text,
  service_area text,
  approval_status text not null default 'pending'
    check (approval_status in ('pending', 'approved', 'rejected')),
  created_at timestamptz not null default now()
);

create table public.cleaning_requests (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.profiles(id),
  service_type text not null
    check (service_type in ('normal', 'toilet', 'deep')),
  floor_area_sqm numeric not null check (floor_area_sqm > 0),
  requested_duration_minutes integer not null
    check (requested_duration_minutes between 1 and 1440),
  requested_cleaner_count integer not null
    check (requested_cleaner_count between 1 and 4),
  requested_start_at timestamptz,
  city text,
  status text not null default 'open'
    check (status in (
      'awaiting_payment', 'open', 'assigned', 'in_progress', 'awaiting_approval', 'completed', 'cancelled'
    )),
  created_at timestamptz not null default now()
);

create table public.request_addresses (
  request_id uuid primary key
    references public.cleaning_requests(id) on delete cascade,
  address_line_1 text not null,
  address_line_2 text,
  postcode text not null,
  city text not null,
  created_at timestamptz not null default now()
);

create table public.bookings (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null unique references public.cleaning_requests(id),
  customer_id uuid not null references public.profiles(id),
  cleaner_id uuid not null references public.profiles(id),
  status text not null default 'accepted'
    check (status in ('accepted', 'in_progress', 'awaiting_approval', 'completed', 'cancelled')),
  created_at timestamptz not null default now()
);

alter table public.profiles enable row level security;
alter table public.cleaner_profiles enable row level security;
alter table public.cleaning_requests enable row level security;
alter table public.request_addresses enable row level security;
alter table public.bookings enable row level security;

create schema if not exists private;
grant usage on schema private to authenticated;

create or replace function private.is_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.profiles
    where id = (select auth.uid())
      and role = 'admin'
  );
$$;
revoke all on function private.is_admin() from public, anon;
grant execute on function private.is_admin() to authenticated;

-- Remove broad default API privileges, then grant only what this first version needs.
revoke all on table public.profiles from anon, authenticated;
revoke all on table public.cleaner_profiles from anon, authenticated;
revoke all on table public.cleaning_requests from anon, authenticated;
revoke all on table public.request_addresses from anon, authenticated;
revoke all on table public.bookings from anon, authenticated;

grant select on table public.profiles to authenticated;
grant update (full_name, phone) on table public.profiles to authenticated;
grant select, insert on table public.cleaner_profiles to authenticated;
grant update (approval_status) on table public.cleaner_profiles to authenticated;
grant select on table public.cleaning_requests to authenticated;
grant select on table public.request_addresses to authenticated;
grant select on table public.bookings to authenticated;

create policy "Users can read their own profile"
on public.profiles for select to authenticated
using (id = (select auth.uid()));

create policy "Admins can read profiles for applications"
on public.profiles for select to authenticated
using ((select private.is_admin()));

create policy "Users can update their own profile"
on public.profiles for update to authenticated
using (id = (select auth.uid()))
with check (id = (select auth.uid()));

create policy "Users can read their own cleaner profile"
on public.cleaner_profiles for select to authenticated
using (user_id = (select auth.uid()));

create policy "Users can submit a cleaner application"
on public.cleaner_profiles for insert to authenticated
with check (
  user_id = (select auth.uid())
  and approval_status = 'pending'
);

create policy "Admins can read cleaner applications"
on public.cleaner_profiles for select to authenticated
using ((select private.is_admin()));

create policy "Admins can review cleaner applications"
on public.cleaner_profiles for update to authenticated
using ((select private.is_admin()))
with check (
  approval_status in ('approved', 'rejected', 'pending')
  and (select private.is_admin())
);

create policy "Customers can read their own requests"
on public.cleaning_requests for select to authenticated
using (customer_id = (select auth.uid()));

create policy "Assigned cleaners can read their assigned requests"
on public.cleaning_requests for select to authenticated
using (
  exists (
    select 1 from public.bookings
    where bookings.request_id = cleaning_requests.id
      and bookings.cleaner_id = (select auth.uid())
      and bookings.status <> 'cancelled'
  )
);

create policy "Customers can read their own request addresses"
on public.request_addresses for select to authenticated
using (
  exists (
    select 1 from public.cleaning_requests
    where cleaning_requests.id = request_addresses.request_id
      and cleaning_requests.customer_id = (select auth.uid())
  )
);

create policy "Assigned cleaners can read their job address"
on public.request_addresses for select to authenticated
using (
  exists (
    select 1 from public.bookings
    where bookings.request_id = request_addresses.request_id
      and bookings.cleaner_id = (select auth.uid())
      and bookings.status <> 'cancelled'
  )
);

create policy "Booking participants can read their bookings"
on public.bookings for select to authenticated
using (
  customer_id = (select auth.uid())
  or cleaner_id = (select auth.uid())
);

-- New signups get a customer profile. The browser cannot set or change role.
alter table public.profiles
  add column if not exists signup_intent text not null default 'customer'
  check (signup_intent in ('customer', 'cleaner'));

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  signup_phone text := new.raw_user_meta_data ->> 'phone';
begin
  if signup_phone is null or signup_phone !~ '^[+]?[0-9]{7,15}$' then
    raise exception 'Enter a valid phone number' using errcode = '22023';
  end if;

  insert into public.profiles (id, full_name, phone, signup_intent)
  values (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'full_name', ''),
    signup_phone,
    case when new.raw_user_meta_data ->> 'signup_intent' = 'cleaner' then 'cleaner' else 'customer' end
  );
  return new;
end;
$$;

create or replace function private.require_profile_phone()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.phone is null or regexp_replace(new.phone, '[[:space:]().-]', '', 'g') !~ '^[+]?[0-9]{7,15}$' then
    raise exception 'Enter a valid phone number' using errcode = '22023';
  end if;
  return new;
end;
$$;

drop trigger if exists wash_require_profile_phone on public.profiles;
create trigger wash_require_profile_phone
  before update of phone on public.profiles
  for each row execute function private.require_profile_phone();

create trigger wash_profile_on_auth_user_created
  after insert on auth.users
  for each row execute procedure public.handle_new_user();

-- Admin access to jobs
-- Requires the core Wash migration and its private.is_admin() role check.

create policy "Admins can read all cleaning requests"
on public.cleaning_requests for select to authenticated
using ((select private.is_admin()));

create policy "Admins can read all request addresses"
on public.request_addresses for select to authenticated
using ((select private.is_admin()));

create policy "Admins can read all bookings"
on public.bookings for select to authenticated
using ((select private.is_admin()));

-- Customer phone access for active bookings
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

-- Cleaner applications and admin review
create or replace function public.submit_cleaner_application(p_bio text, p_service_area text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  applicant_id uuid := auth.uid();
  application_status text;
begin
  if applicant_id is null then
    raise exception 'Sign in to submit a cleaner application' using errcode = '42501';
  end if;

  -- Older accounts may predate the trigger that creates a profile on signup.
  insert into public.profiles (id, full_name)
  select id, coalesce(raw_user_meta_data ->> 'full_name', '')
  from auth.users
  where id = applicant_id
  on conflict (id) do nothing;

  insert into public.cleaner_profiles (user_id, bio, service_area, approval_status)
  values (applicant_id, nullif(btrim(p_bio), ''), nullif(btrim(p_service_area), ''), 'pending')
  on conflict (user_id) do nothing;

  select approval_status into application_status
  from public.cleaner_profiles
  where user_id = applicant_id;

  return application_status;
end;
$$;

create or replace function public.list_cleaner_applications()
returns table (
  user_id uuid, full_name text, phone text, bio text, service_area text,
  approval_status text, created_at timestamptz, is_pending boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not private.is_admin() then
    raise exception 'Admin access is required to view cleaner applications' using errcode = '42501';
  end if;

  return query
  select application.user_id, applicant.full_name, applicant.phone, application.bio,
    application.service_area, application.approval_status, application.created_at,
    application.approval_status = 'pending'
  from public.cleaner_profiles as application
  join public.profiles as applicant on applicant.id = application.user_id;
end;
$$;

create or replace function public.review_cleaner_application(
  p_user_id uuid, p_expected_status text, p_decision text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_status text;
begin
  if not private.is_admin() then
    raise exception 'Admin access is required to review cleaner applications' using errcode = '42501';
  end if;
  if p_decision is null or p_decision not in ('approved', 'rejected') then
    raise exception 'Choose Approve or Reject';
  end if;

  update public.cleaner_profiles
  set approval_status = p_decision
  where user_id = p_user_id and approval_status = p_expected_status
  returning approval_status into saved_status;

  if not found then
    raise exception 'This application changed. Review its current status and try again.';
  end if;

  return saved_status;
end;
$$;

revoke all on function public.submit_cleaner_application(text, text) from public, anon;
revoke all on function public.list_cleaner_applications() from public, anon;
revoke all on function public.review_cleaner_application(uuid, text, text) from public, anon;
grant execute on function public.submit_cleaner_application(text, text) to authenticated;
grant execute on function public.list_cleaner_applications() to authenticated;
grant execute on function public.review_cleaner_application(uuid, text, text) to authenticated;

-- Prepaid bookings, reviews, and wallet
-- Enable this only after the payment provider and checkout UI are connected.
create table private.wash_checkout_settings (
  singleton boolean primary key default true check (singleton),
  require_prepayment boolean not null default false
);
insert into private.wash_checkout_settings default values;

-- One price snapshot per prepaid request, in MYR sen.
create table public.booking_finances (
  request_id uuid primary key references public.cleaning_requests(id),
  service_sen bigint not null check (service_sen > 0),
  fee_sen bigint not null check (fee_sen >= 0),
  low_rating_penalty_sen bigint not null check (low_rating_penalty_sen between 0 and service_sen),
  low_rating_max smallint not null check (low_rating_max between 1 and 4),
  total_sen bigint generated always as (service_sen + fee_sen) stored,
  currency text not null default 'MYR' check (currency = 'MYR'),
  status text not null default 'awaiting_payment',
  paid_at timestamptz,
  closed_at timestamptz,
  created_at timestamptz not null default now(),
  check (
    (status = 'awaiting_payment' and paid_at is null and closed_at is null)
    or (status = 'held' and paid_at is not null and closed_at is null)
    or (status = 'settled' and paid_at is not null and closed_at is not null)
    or (status = 'cancelled' and closed_at is not null)
  )
);

create table private.wash_provider_payments (
  request_id uuid primary key references public.booking_finances(request_id),
  provider text not null check (btrim(provider) <> ''),
  payment_reference text not null check (btrim(payment_reference) <> ''),
  amount_sen bigint not null check (amount_sen > 0),
  currency text not null check (currency = 'MYR'),
  confirmed_at timestamptz not null default now(),
  unique (provider, payment_reference)
);

-- Each row records one transfer. The type supplies the source and destination.
-- payment_to_hold is inbound. The remaining types move value out of that hold.
create table private.wash_wallet_transfers (
  request_id uuid not null references public.booking_finances(request_id),
  kind text not null check (kind in (
    'payment_to_hold', 'cleaner_earning', 'platform_fee', 'penalty_credit', 'cancellation_credit'
  )),
  amount_sen bigint not null check (amount_sen > 0),
  created_at timestamptz not null default now(),
  primary key (request_id, kind)
);

create table public.cleaning_reviews (
  request_id uuid primary key references public.booking_finances(request_id),
  rating smallint not null check (rating between 1 and 5),
  feedback text check (char_length(feedback) <= 2000),
  created_at timestamptz not null default now()
);

revoke all on private.wash_checkout_settings, private.wash_provider_payments,
  private.wash_wallet_transfers from public, anon, authenticated, service_role;
alter table public.booking_finances enable row level security;
alter table public.cleaning_reviews enable row level security;
revoke all on public.booking_finances, public.cleaning_reviews from public, anon, authenticated, service_role;
grant select on public.booking_finances, public.cleaning_reviews to authenticated;

-- Use the booking participants already recorded by Wash.
create function private.wash_can_read_booking_finances(p_request_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select (select private.is_admin())
    or exists (
      select 1 from public.cleaning_requests as request
      where request.id = p_request_id and request.customer_id = (select auth.uid())
    )
    or exists (
      select 1 from public.bookings as booking
      where booking.request_id = p_request_id
        and booking.cleaner_id = (select auth.uid())
        and booking.status <> 'cancelled'
    );
$$;
revoke all on function private.wash_can_read_booking_finances(uuid) from public, anon;
grant execute on function private.wash_can_read_booking_finances(uuid) to authenticated;

create policy "Participants can read booking finances" on public.booking_finances
for select to authenticated using (private.wash_can_read_booking_finances(request_id));
create policy "Participants can read cleaning reviews" on public.cleaning_reviews
for select to authenticated using (private.wash_can_read_booking_finances(request_id));

create function private.wash_has_required_payment(p_request_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select not (select require_prepayment from private.wash_checkout_settings where singleton)
    or exists (
      select 1 from public.booking_finances where request_id = p_request_id and status = 'held'
    );
$$;
revoke all on function private.wash_has_required_payment(uuid) from public, anon;
grant execute on function private.wash_has_required_payment(uuid) to authenticated;

create policy "Approved cleaners can browse open requests"
on public.cleaning_requests for select to authenticated
using (
  status = 'open'
  and private.wash_has_required_payment(id)
  and exists (
    select 1 from public.cleaner_profiles
    where user_id = (select auth.uid()) and approval_status = 'approved'
  )
);

-- Reuse the current booking RPC signature and reproduce the current MYR estimate.
create or replace function public.create_cleaning_request(
  p_service_type text,
  p_floor_area_sqm numeric,
  p_duration_minutes integer,
  p_cleaner_count integer,
  p_requested_start_at timestamptz,
  p_city text,
  p_address_line_1 text,
  p_address_line_2 text,
  p_postcode text,
  p_address_city text
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  customer uuid := auth.uid();
  new_request uuid;
  prepaid boolean;
  half_hour_rate integer;
  service_price bigint;
begin
  if customer is null then
    raise exception 'You must be signed in to create a request';
  end if;

  select require_prepayment into strict prepaid
  from private.wash_checkout_settings where singleton;

  if prepaid then
    if p_floor_area_sqm is null or not (p_floor_area_sqm > 0 and p_floor_area_sqm < 'Infinity'::numeric)
      or p_duration_minutes is null or p_duration_minutes not between 1 and 1440
      or p_cleaner_count is null or p_cleaner_count not between 1 and 4 then
      raise exception 'Enter a valid floor area, duration and cleaner count';
    end if;

    half_hour_rate := case p_service_type
      when 'normal' then case when p_floor_area_sqm <= 20 then 50 else 40 end
      when 'toilet' then case when p_floor_area_sqm <= 20 then 70 else 50 end
      when 'deep' then case when p_floor_area_sqm <= 20 then 80 else 60 end
    end;
    if half_hour_rate is null then
      raise exception 'Choose a valid cleaning service';
    end if;

    service_price := round(half_hour_rate::numeric * p_duration_minutes / 30) * 100 * p_cleaner_count;
  end if;

  insert into public.cleaning_requests (
    customer_id, service_type, floor_area_sqm, requested_duration_minutes,
    requested_cleaner_count, requested_start_at, city, status
  ) values (
    customer, p_service_type, p_floor_area_sqm, p_duration_minutes, p_cleaner_count,
    p_requested_start_at, nullif(btrim(p_city), ''),
    case when prepaid then 'awaiting_payment' else 'open' end
  ) returning id into new_request;

  insert into public.request_addresses (request_id, address_line_1, address_line_2, postcode, city)
  values (new_request, btrim(p_address_line_1), nullif(btrim(p_address_line_2), ''), btrim(p_postcode), btrim(p_address_city));

  if prepaid then
    insert into public.booking_finances (request_id, service_sen, fee_sen, low_rating_penalty_sen, low_rating_max)
    values (new_request, service_price, round(service_price * 0.03), round(service_price * 0.50), 2);
  end if;

  return new_request;
end;
$$;

-- Call only from the server after verifying a successful provider payment.
-- The caller must obtain the amount, currency and payment reference from the provider.
create function public.confirm_cleaning_payment(
  p_request_id uuid, p_provider text, p_payment_reference text, p_amount_sen bigint, p_currency text
)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  request_status text;
  funding public.booking_finances%rowtype;
  payment private.wash_provider_payments%rowtype;
  provider_name text := nullif(lower(btrim(p_provider)), '');
  provider_reference text := nullif(btrim(p_payment_reference), '');
  paid_currency text := upper(btrim(p_currency));
begin
  select status into strict request_status
  from public.cleaning_requests where id = p_request_id for update;
  select * into strict funding from public.booking_finances where request_id = p_request_id;

  if provider_name is null or provider_reference is null
     or p_amount_sen is distinct from funding.total_sen or paid_currency is distinct from funding.currency then
    raise exception 'Payment details do not match the booking total and currency';
  end if;

  select * into payment from private.wash_provider_payments where request_id = p_request_id;
  if found then
    if payment.provider = provider_name and payment.payment_reference = provider_reference then
      return funding.status;
    end if;
    raise exception 'A different payment is already recorded for this request';
  end if;

  if request_status not in ('awaiting_payment', 'cancelled') then
    raise exception 'This request cannot receive a payment';
  end if;

  insert into private.wash_provider_payments (request_id, provider, payment_reference, amount_sen, currency)
  values (p_request_id, provider_name, provider_reference, p_amount_sen, paid_currency);
  insert into private.wash_wallet_transfers (request_id, kind, amount_sen)
  values (p_request_id, 'payment_to_hold', p_amount_sen);

  if request_status = 'cancelled' then
    -- A payment confirmation can arrive after the cancellation.
    insert into private.wash_wallet_transfers (request_id, kind, amount_sen)
    values (p_request_id, 'cancellation_credit', funding.total_sen);
    update public.booking_finances set paid_at = now() where request_id = p_request_id;
    return 'cancelled';
  end if;

  update public.booking_finances set status = 'held', paid_at = now() where request_id = p_request_id;
  update public.cleaning_requests set status = 'open' where id = p_request_id;
  return 'held';
end;
$$;

create or replace function public.accept_cleaning_job(p_request_id uuid)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  cleaner uuid := auth.uid();
  customer uuid;
  new_booking uuid;
begin
  if cleaner is null then
    raise exception 'You must be signed in to accept a job';
  end if;
  if not exists (
    select 1 from public.cleaner_profiles where user_id = cleaner and approval_status = 'approved'
  ) then
    raise exception 'Only approved cleaners can accept jobs';
  end if;

  update public.cleaning_requests as request set status = 'assigned'
  where request.id = p_request_id and request.status = 'open'
    and private.wash_has_required_payment(request.id)
    and (request.customer_id <> cleaner or not exists (
      select 1 from public.booking_finances as finance where finance.request_id = request.id
    ))
  returning request.customer_id into customer;

  if customer is null then
    raise exception 'This job is unavailable or cannot be accepted by this account';
  end if;

  insert into public.bookings (request_id, customer_id, cleaner_id)
  values (p_request_id, customer, cleaner) returning id into new_booking;
  return new_booking;
end;
$$;

create function public.mark_cleaning_complete(p_booking_id uuid)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  request_uuid uuid;
  request_status text;
begin
  select request.id, request.status into request_uuid, request_status
  from public.bookings as booking
  join public.cleaning_requests as request on request.id = booking.request_id
  where booking.id = p_booking_id and booking.cleaner_id = (select auth.uid())
  for update of request;

  if not found then
    raise exception 'Only the assigned cleaner can mark this job complete';
  end if;
  if request_status in ('awaiting_approval', 'completed') then
    return request_status;
  end if;
  if request_status not in ('assigned', 'in_progress') or not exists (
    select 1 from public.booking_finances where request_id = request_uuid and status = 'held'
  ) then
    raise exception 'This booking must be funded and assigned before work can be completed';
  end if;

  update public.bookings set status = 'awaiting_approval'
  where id = p_booking_id and status in ('accepted', 'in_progress');
  if not found then
    raise exception 'This booking is no longer active';
  end if;
  update public.cleaning_requests set status = 'awaiting_approval' where id = request_uuid;
  return 'awaiting_approval';
end;
$$;

-- Review, cleaner earnings, customer credit and the platform fee settle together.
create function public.approve_cleaning_work(p_booking_id uuid, p_rating integer, p_feedback text default null)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  request_uuid uuid;
  request_status text;
  funding public.booking_finances%rowtype;
  review_feedback text := nullif(btrim(p_feedback), '');
  penalty bigint;
begin
  if p_rating is null or p_rating not between 1 and 5 or char_length(review_feedback) > 2000 then
    raise exception 'Give a rating from 1 to 5 and use at most 2000 characters of feedback';
  end if;

  select request.id, request.status into request_uuid, request_status
  from public.bookings as booking
  join public.cleaning_requests as request on request.id = booking.request_id
  where booking.id = p_booking_id and request.customer_id = (select auth.uid())
  for update of request;

  if not found then
    raise exception 'Only the customer can approve this booking';
  end if;
  if request_status = 'completed' and exists (
    select 1 from public.cleaning_reviews
    where request_id = request_uuid and rating = p_rating and feedback is not distinct from review_feedback
  ) then
    return request_uuid;
  end if;

  select * into funding from public.booking_finances where request_id = request_uuid;
  if request_status <> 'awaiting_approval' or funding.status is distinct from 'held' then
    raise exception 'The work must be complete and the booking funded before approval';
  end if;

  update public.bookings set status = 'completed'
  where id = p_booking_id and status = 'awaiting_approval';
  if not found then
    raise exception 'This booking is no longer awaiting approval';
  end if;

  penalty := case when p_rating <= funding.low_rating_max then funding.low_rating_penalty_sen else 0 end;

  insert into public.cleaning_reviews (request_id, rating, feedback)
  values (request_uuid, p_rating, review_feedback);

  insert into private.wash_wallet_transfers (request_id, kind, amount_sen)
  select request_uuid, allocation.kind, allocation.amount
  from (values
    ('cleaner_earning', funding.service_sen - penalty),
    ('platform_fee', funding.fee_sen),
    ('penalty_credit', penalty)
  ) as allocation(kind, amount)
  where allocation.amount > 0;

  update public.booking_finances set status = 'settled', closed_at = now() where request_id = request_uuid;
  update public.cleaning_requests set status = 'completed' where id = request_uuid;
  return request_uuid;
end;
$$;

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

create function public.get_my_wash_wallet()
returns table (currency text, held_sen bigint, customer_credit_sen bigint, cleaner_earnings_sen bigint)
language sql stable security definer set search_path = ''
as $$
  with account as (select auth.uid() as user_id)
  select 'MYR'::text,
    coalesce((
      select sum(finance.total_sen) from public.booking_finances as finance
      join public.cleaning_requests as request on request.id = finance.request_id
      where request.customer_id = account.user_id and finance.status = 'held'
    ), 0)::bigint,
    coalesce((
      select sum(transfer.amount_sen) from private.wash_wallet_transfers as transfer
      join public.cleaning_requests as request on request.id = transfer.request_id
      where request.customer_id = account.user_id and transfer.kind in ('penalty_credit', 'cancellation_credit')
    ), 0)::bigint,
    coalesce((
      select sum(transfer.amount_sen) from private.wash_wallet_transfers as transfer
      join public.bookings as booking on booking.request_id = transfer.request_id
      where booking.cleaner_id = account.user_id and transfer.kind = 'cleaner_earning'
    ), 0)::bigint
  from account where account.user_id is not null;
$$;

revoke all on function public.confirm_cleaning_payment(uuid, text, text, bigint, text) from public, anon, authenticated;
grant execute on function public.confirm_cleaning_payment(uuid, text, text, bigint, text) to service_role;

revoke all on function public.mark_cleaning_complete(uuid) from public, anon;
revoke all on function public.approve_cleaning_work(uuid, integer, text) from public, anon;
revoke all on function public.cancel_prepaid_cleaning_request(uuid) from public, anon;
revoke all on function public.get_my_wash_wallet() from public, anon;
grant execute on function public.mark_cleaning_complete(uuid) to authenticated;
grant execute on function public.approve_cleaning_work(uuid, integer, text) to authenticated;
grant execute on function public.cancel_prepaid_cleaning_request(uuid) to authenticated;
grant execute on function public.get_my_wash_wallet() to authenticated;

-- Booking function permissions
-- These two booking functions are installed above with the current implementation.
revoke all on function public.create_cleaning_request(
  text, numeric, integer, integer, timestamptz, text, text, text, text, text
) from public, anon;
grant execute on function public.create_cleaning_request(
  text, numeric, integer, integer, timestamptz, text, text, text, text, text
) to authenticated;

revoke all on function public.accept_cleaning_job(uuid) from public, anon;
grant execute on function public.accept_cleaning_job(uuid) to authenticated;

-- Reapply admin access for the accounts kept by the reset.
update public.profiles
set role = 'admin'
where id in (select id from pg_temp.wash_reset_admins);

-- Job review and private attachments
alter table public.cleaning_requests
  add column if not exists moderation_status text not null default 'pending'
    check (moderation_status in ('pending', 'approved')),
  add column if not exists submission_id uuid;

create unique index if not exists cleaning_requests_unique_submission
  on public.cleaning_requests (customer_id, submission_id);

-- Leave open requests for review. Existing assignments can continue.
update public.cleaning_requests set moderation_status = 'approved'
where moderation_status = 'pending' and status in ('assigned', 'in_progress', 'awaiting_approval', 'completed');

create table if not exists public.cleaning_request_media (
  request_id uuid not null references public.cleaning_requests(id) on delete cascade,
  position smallint not null check (position between 1 and 8),
  object_path text not null unique,
  name text not null check (char_length(name) between 1 and 255),
  kind text not null check (kind in ('photo', 'video')),
  primary key (request_id, position)
);

alter table public.cleaning_request_media enable row level security;
revoke all on public.cleaning_request_media from public, anon, authenticated;
grant select on public.cleaning_request_media to authenticated;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('wash-job-media', 'wash-job-media', false, 4999999, array[
  'image/webp', 'image/jpeg', 'image/png', 'image/avif',
  'video/mp4', 'video/webm', 'video/quicktime', 'video/x-m4v', 'video/ogg', 'video/3gpp'
])
on conflict (id) do update set public = excluded.public,
  file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

create or replace function private.wash_can_browse_job(
  p_request_id uuid, p_status text, p_moderation_status text
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce(
    p_status = 'open' and p_moderation_status = 'approved'
    and private.wash_has_required_payment(p_request_id)
    and exists (
      select 1 from public.cleaner_profiles
      where user_id = (select auth.uid()) and approval_status = 'approved'
    ), false
  );
$$;

create or replace function private.wash_can_read_job_media(p_request_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.cleaning_requests as job where job.id = p_request_id
      and (
        job.customer_id = (select auth.uid())
        or private.is_admin()
        or private.wash_can_browse_job(job.id, job.status, job.moderation_status)
        or exists (
          select 1 from public.bookings
          where request_id = job.id and cleaner_id = (select auth.uid()) and status <> 'cancelled'
        )
      )
  );
$$;

create or replace function private.wash_can_read_job_object(p_object_path text)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.cleaning_request_media
    where object_path = p_object_path and private.wash_can_read_job_media(request_id)
  );
$$;

create or replace function private.wash_job_object_is_attached(p_object_path text)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.cleaning_request_media where object_path = p_object_path);
$$;

revoke all on function private.wash_can_browse_job(uuid, text, text) from public, anon;
revoke all on function private.wash_can_read_job_media(uuid) from public, anon;
revoke all on function private.wash_can_read_job_object(text) from public, anon;
revoke all on function private.wash_job_object_is_attached(text) from public, anon;
grant execute on function private.wash_can_browse_job(uuid, text, text) to authenticated;
grant execute on function private.wash_can_read_job_media(uuid) to authenticated;
grant execute on function private.wash_can_read_job_object(text) to authenticated;
grant execute on function private.wash_job_object_is_attached(text) to authenticated;

drop policy if exists "Approved cleaners can browse open requests" on public.cleaning_requests;
create policy "Approved cleaners can browse open requests"
on public.cleaning_requests for select to authenticated
using (private.wash_can_browse_job(id, status, moderation_status));

drop policy if exists "Wash users can read authorized job attachments" on public.cleaning_request_media;
create policy "Wash users can read authorized job attachments" on public.cleaning_request_media
for select to authenticated using (private.wash_can_read_job_media(request_id));

drop policy if exists "Wash users can upload job media" on storage.objects;
create policy "Wash users can upload job media" on storage.objects for insert to authenticated
with check (
  bucket_id = 'wash-job-media'
  and split_part(name, '/', 1) = (select auth.uid())::text
  and name ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}/[0-7][.][a-z0-9]+$'
);

drop policy if exists "Wash users can read authorized job files" on storage.objects;
create policy "Wash users can read authorized job files" on storage.objects for select to authenticated
using (
  bucket_id = 'wash-job-media'
  and (
    owner_id = (select auth.uid())::text
    or private.wash_can_read_job_object(name)
    or private.is_admin()
  )
);

drop policy if exists "Wash users can remove unlinked job files" on storage.objects;
create policy "Wash users can remove unlinked job files" on storage.objects for delete to authenticated
using (
  bucket_id = 'wash-job-media'
  and (owner_id = (select auth.uid())::text or private.is_admin())
  and not private.wash_job_object_is_attached(name)
);

-- Files must already be uploaded to the caller's private folder. Creation
-- and file linkage commit together, and a repeat submission returns the saved ID.
create or replace function public.submit_cleaning_request(
  p_submission_id uuid,
  p_service_type text,
  p_floor_area_sqm numeric,
  p_duration_minutes integer,
  p_cleaner_count integer,
  p_requested_start_at timestamptz,
  p_city text,
  p_address_line_1 text,
  p_address_line_2 text,
  p_postcode text,
  p_address_city text,
  p_media jsonb
)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  customer uuid := auth.uid();
  request_uuid uuid;
  prefix text;
  attachment jsonb;
  storage_path text;
  file_name text;
  mime_type text;
  file_kind text;
  file_position smallint := 0;
begin
  if customer is null or p_submission_id is null then
    raise exception 'Sign in and submit the request again';
  end if;
  if jsonb_typeof(p_media) is distinct from 'array' then
    raise exception 'Provide a list of job attachments';
  end if;
  if jsonb_array_length(p_media) > 8 then
    raise exception 'A request supports up to eight files';
  end if;
  prefix := customer::text || '/' || p_submission_id::text || '/';
  perform pg_advisory_xact_lock(hashtextextended(prefix, 0));

  select id into request_uuid from public.cleaning_requests
  where customer_id = customer and submission_id = p_submission_id;
  if found then
    return request_uuid;
  end if;

  request_uuid := public.create_cleaning_request(
    p_service_type, p_floor_area_sqm, p_duration_minutes, p_cleaner_count,
    p_requested_start_at, p_city, p_address_line_1, p_address_line_2, p_postcode, p_address_city
  );
  update public.cleaning_requests set submission_id = p_submission_id where id = request_uuid;

  for attachment in select value from jsonb_array_elements(p_media) loop
    storage_path := attachment->>'path';
    file_name := left(nullif(btrim(attachment->>'name'), ''), 255);
    if storage_path is null or file_name is null or not starts_with(storage_path, prefix)
       or not (substr(storage_path, length(prefix) + 1) ~ '^[0-7][.][a-z0-9]+$') then
      raise exception 'An attachment path or file name is invalid';
    end if;

    select metadata->>'mimetype' into mime_type
    from storage.objects
    where bucket_id = 'wash-job-media' and name = storage_path and owner_id = customer::text
      and metadata->>'size' ~ '^[0-9]{1,10}$'
      and (metadata->>'size')::bigint between 1 and 4999999;
    if mime_type in ('image/webp', 'image/jpeg', 'image/png', 'image/avif') then
      file_kind := 'photo';
    elsif mime_type in ('video/mp4', 'video/webm', 'video/quicktime', 'video/x-m4v', 'video/ogg', 'video/3gpp') then
      file_kind := 'video';
    else
      raise exception 'Upload each photo or video before saving your request';
    end if;

    file_position := file_position + 1;
    insert into public.cleaning_request_media (request_id, position, object_path, name, kind)
    values (request_uuid, file_position, storage_path, file_name, file_kind);
  end loop;

  return request_uuid;
end;
$$;

create or replace function public.approve_cleaning_job(p_request_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if not private.is_admin() then
    raise exception 'Admin access is required to approve jobs' using errcode = '42501';
  end if;

  update public.cleaning_requests set moderation_status = 'approved'
  where id = p_request_id and status in ('open', 'awaiting_payment');
  if not found then
    raise exception 'This request is no longer available for approval';
  end if;
end;
$$;

create or replace function public.accept_cleaning_job(p_request_id uuid)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  cleaner uuid := auth.uid();
  customer uuid;
  new_booking uuid;
begin
  if cleaner is null then
    raise exception 'You must be signed in to accept a job';
  end if;

  update public.cleaning_requests as request set status = 'assigned'
  where request.id = p_request_id
    and private.wash_can_browse_job(request.id, request.status, request.moderation_status)
    and request.customer_id <> cleaner
  returning request.customer_id into customer;

  if customer is null then
    raise exception 'This job is unavailable or cannot be accepted by this account';
  end if;

  insert into public.bookings (request_id, customer_id, cleaner_id)
  values (p_request_id, customer, cleaner) returning id into new_booking;
  return new_booking;
end;
$$;

revoke all on function public.submit_cleaning_request(
  uuid, text, numeric, integer, integer, timestamptz, text, text, text, text, text, jsonb
) from public, anon;
grant execute on function public.submit_cleaning_request(
  uuid, text, numeric, integer, integer, timestamptz, text, text, text, text, text, jsonb
) to authenticated;
revoke all on function public.approve_cleaning_job(uuid) from public, anon;
grant execute on function public.approve_cleaning_job(uuid) to authenticated;

notify pgrst, 'reload schema';



create table if not exists private.cleaner_application_identity (
  user_id uuid primary key references public.cleaner_profiles(user_id) on delete cascade,
  ic_number text check (ic_number ~ '^[0-9]{12}$'),
  home_address text check (length(home_address) between 1 and 500),
  selfie bytea check (octet_length(selfie) between 4 and 524288 and substring(selfie from 1 for 3) = decode('ffd8ff','hex'))
);
alter table private.cleaner_application_identity enable row level security;
revoke all on private.cleaner_application_identity from public, anon, authenticated;

create or replace function public.submit_cleaner_identity_application(
  p_bio text, p_service_area text, p_ic text, p_address text, p_selfie text
) returns text language plpgsql security definer set search_path = '' as $$
declare
  applicant uuid := auth.uid();
  result text;
begin
  if applicant is null then raise exception 'Sign in to apply' using errcode = '42501'; end if;
  if length(p_selfie) > 699052 then raise exception 'Selfie is too large'; end if;
  result := public.submit_cleaner_application(p_bio, p_service_area);
  if result = 'pending' then
    insert into private.cleaner_application_identity(user_id, ic_number, home_address, selfie)
    values (applicant, p_ic, nullif(btrim(p_address), ''), decode(p_selfie, 'base64'))
    on conflict (user_id) do nothing;
  end if;
  return result;
end;
$$;

create or replace function public.read_cleaner_application_identity(p_applicant uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not coalesce(private.is_admin(), false) then
    raise exception 'Admin access required' using errcode = '42501';
  end if;
  return (select jsonb_build_object('ic', ic_number, 'address', home_address,
    'selfie', replace(encode(selfie, 'base64'), chr(10), ''))
    from private.cleaner_application_identity where user_id = p_applicant);
end;
$$;
revoke all on function public.submit_cleaner_identity_application(text,text,text,text,text),
  public.read_cleaner_application_identity(uuid) from public, anon;
grant execute on function public.submit_cleaner_identity_application(text,text,text,text,text),
  public.read_cleaner_application_identity(uuid) to authenticated;
notify pgrst, 'reload schema';


-- Enforce completeness on new writes while preserving historical applications.
alter table private.cleaner_application_identity
  drop constraint if exists cleaner_identity_required,
  add constraint cleaner_identity_required check (
    ic_number is not null and home_address is not null
    and home_address ~ '[^[:space:]]' and selfie is not null
  ) not valid;

-- The identity submission function invokes this helper as its owner.
revoke execute on function public.submit_cleaner_application(text,text) from public, anon, authenticated;
revoke insert on public.cleaner_profiles from public, anon, authenticated;
notify pgrst, 'reload schema';


create table if not exists private.cleaner_application_student (
  user_id uuid primary key references public.cleaner_profiles(user_id) on delete cascade,
  full_name text not null check (length(full_name) <= 150 and full_name ~ '[^[:space:]]'),
  student_id text not null check (length(student_id) <= 64 and student_id ~ '[^[:space:]]'),
  card_photo bytea not null check (
    octet_length(card_photo) between 4 and 524288
    and substring(card_photo from 1 for 3) = decode('ffd8ff', 'hex')
  )
);
alter table private.cleaner_application_student enable row level security;
revoke all on private.cleaner_application_student from public, anon, authenticated;

create or replace function public.submit_cleaner_student_application(
  p_bio text, p_service_area text, p_full_name text, p_student_id text, p_card_photo text
) returns text language plpgsql security definer set search_path = '' as $$
declare
  applicant uuid := auth.uid();
  application_status text;
begin
  if applicant is null then
    raise exception 'Sign in to apply' using errcode = '42501';
  end if;

  if p_full_name is null or p_full_name !~ '[^[:space:]]' or length(btrim(p_full_name)) > 150 then
    raise exception 'Enter your full name using up to 150 characters';
  end if;
  if p_student_id is null or p_student_id !~ '[^[:space:]]' or length(btrim(p_student_id)) > 64 then
    raise exception 'Enter your student ID using up to 64 characters';
  end if;
  if p_card_photo is null or length(p_card_photo) not between 4 and 699052 then
    raise exception 'Choose a valid student card photo';
  end if;

  application_status := public.submit_cleaner_application(p_bio, p_service_area);
  if application_status = 'pending' then
    insert into private.cleaner_application_student (user_id, full_name, student_id, card_photo)
    values (applicant, btrim(p_full_name), btrim(p_student_id), decode(p_card_photo, 'base64'))
    on conflict (user_id) do nothing;

    if found then
      update public.profiles set full_name = btrim(p_full_name) where id = applicant;
    end if;
  end if;
  return application_status;
end;
$$;

create or replace function public.read_cleaner_application_identity(p_applicant uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  student_details jsonb;
begin
  if not coalesce(private.is_admin(), false) then
    raise exception 'Admin access required' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'fullName', full_name, 'studentId', student_id,
    'cardPhoto', replace(encode(card_photo, 'base64'), chr(10), '')
  ) into student_details
  from private.cleaner_application_student where user_id = p_applicant;

  if student_details is not null then return student_details; end if;

  return (select jsonb_build_object('ic', ic_number, 'address', home_address,
    'selfie', replace(encode(selfie, 'base64'), chr(10), ''))
    from private.cleaner_application_identity where user_id = p_applicant);
end;
$$;

revoke execute on function public.submit_cleaner_identity_application(text,text,text,text,text)
  from public, anon, authenticated;
revoke all on function public.submit_cleaner_student_application(text,text,text,text,text) from public, anon;
grant execute on function public.submit_cleaner_student_application(text,text,text,text,text) to authenticated;

notify pgrst, 'reload schema';

create or replace function public.submit_cleaner_student_application(
  p_bio text, p_service_area text, p_full_name text, p_student_id text, p_card_photo text, p_phone text
) returns text language plpgsql security definer set search_path = '' as $$
declare
  applicant uuid := auth.uid();
  application_status text;
  resubmitting boolean;
  phone_number text := btrim(p_phone);
begin
  if applicant is null then
    raise exception 'Sign in to apply' using errcode = '42501';
  end if;

  if p_full_name is null or p_full_name !~ '[^[:space:]]' or length(btrim(p_full_name)) > 150 then
    raise exception 'Enter your full name using up to 150 characters';
  end if;
  if p_student_id is null or p_student_id !~ '[^[:space:]]' or length(btrim(p_student_id)) > 64 then
    raise exception 'Enter your student ID using up to 64 characters';
  end if;
  if p_card_photo is null or length(p_card_photo) not between 4 and 699052 then
    raise exception 'Choose a valid student card photo';
  end if;

  if phone_number is null or regexp_replace(phone_number, '[[:space:]().-]', '', 'g') !~ '^[+]?[0-9]{7,15}$' then
    raise exception 'Enter a valid phone number';
  end if;

  perform public.submit_cleaner_application(p_bio, p_service_area);
  select approval_status into application_status
  from public.cleaner_profiles where user_id = applicant for update;

  resubmitting := application_status = 'rejected';
  if application_status = 'pending' or resubmitting then
    insert into private.cleaner_application_student (user_id, full_name, student_id, card_photo)
    values (applicant, btrim(p_full_name), btrim(p_student_id), decode(p_card_photo, 'base64'))
    on conflict (user_id) do update set
      full_name = excluded.full_name,
      student_id = excluded.student_id,
      card_photo = excluded.card_photo
    where resubmitting;

    if found then
      update public.profiles
      set full_name = btrim(p_full_name), phone = phone_number
      where id = applicant;
    end if;

    if resubmitting then
      update public.cleaner_profiles
      set bio = nullif(btrim(p_bio), ''),
          service_area = nullif(btrim(p_service_area), ''),
          approval_status = 'pending',
          created_at = now()
      where user_id = applicant;
      application_status := 'pending';
    end if;
  end if;
  return application_status;
end;
$$;

revoke execute on function public.submit_cleaner_student_application(text,text,text,text,text)
  from public, anon, authenticated;
revoke all on function public.submit_cleaner_student_application(text,text,text,text,text,text) from public, anon;
grant execute on function public.submit_cleaner_student_application(text,text,text,text,text,text) to authenticated;

notify pgrst, 'reload schema';

create or replace function public.get_admin_job_submitter(p_request_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not coalesce(private.is_admin(), false) then
    raise exception 'Admin access required' using errcode = '42501';
  end if;

  return (
    select jsonb_build_object(
      'id', request.customer_id,
      'full_name', profile.full_name,
      'email', account.email,
      'phone', profile.phone
    )
    from public.cleaning_requests as request
    join public.profiles as profile on profile.id = request.customer_id
    join auth.users as account on account.id = profile.id
    where request.id = p_request_id
  );
end;
$$;

revoke all on function public.get_admin_job_submitter(uuid) from public, anon, authenticated;
grant execute on function public.get_admin_job_submitter(uuid) to authenticated;
notify pgrst, 'reload schema';

alter table private.cleaner_application_student
  add column if not exists profile_photo bytea check (
    octet_length(profile_photo) between 4 and 524288
    and substring(profile_photo from 1 for 3) = decode('ffd8ff', 'hex')
  );

drop function if exists public.submit_cleaner_student_application(text,text,text,text,text,text);

create or replace function public.submit_cleaner_student_application(
  p_bio text, p_service_area text, p_full_name text, p_student_id text, p_card_photo text, p_phone text, p_profile_photo text default null
) returns text language plpgsql security definer set search_path = '' as $$
declare
  applicant uuid := auth.uid();
  application_status text;
  resubmitting boolean;
  phone_number text := btrim(p_phone);
begin
  if applicant is null then
    raise exception 'Sign in to apply' using errcode = '42501';
  end if;

  if p_full_name is null or p_full_name !~ '[^[:space:]]' or length(btrim(p_full_name)) > 150 then
    raise exception 'Enter your full name using up to 150 characters';
  end if;
  if p_student_id is null or p_student_id !~ '[^[:space:]]' or length(btrim(p_student_id)) > 64 then
    raise exception 'Enter your student ID using up to 64 characters';
  end if;
  if p_card_photo is null or length(p_card_photo) not between 4 and 699052 then
    raise exception 'Choose a valid student card photo';
  end if;

  if phone_number is null or regexp_replace(phone_number, '[[:space:]().-]', '', 'g') !~ '^[+]?[0-9]{7,15}$' then
    raise exception 'Enter a valid phone number';
  end if;

  if length(p_profile_photo) > 699052 then
    raise exception 'Choose a valid profile picture';
  end if;

  perform public.submit_cleaner_application(p_bio, p_service_area);
  select approval_status into application_status
  from public.cleaner_profiles where user_id = applicant for update;

  resubmitting := application_status = 'rejected';
  if application_status = 'pending' or resubmitting then
    insert into private.cleaner_application_student (user_id, full_name, student_id, card_photo, profile_photo)
    values (applicant, btrim(p_full_name), btrim(p_student_id), decode(p_card_photo, 'base64'), decode(p_profile_photo, 'base64'))
    on conflict (user_id) do update set
      full_name = excluded.full_name,
      student_id = excluded.student_id,
      card_photo = excluded.card_photo,
      profile_photo = excluded.profile_photo
    where resubmitting;

    if found then
      update public.profiles
      set full_name = btrim(p_full_name), phone = phone_number
      where id = applicant;
    end if;

    if resubmitting then
      update public.cleaner_profiles
      set bio = nullif(btrim(p_bio), ''),
          service_area = nullif(btrim(p_service_area), ''),
          approval_status = 'pending',
          created_at = now()
      where user_id = applicant;
      application_status := 'pending';
    end if;
  end if;
  return application_status;
end;
$$;

create or replace function public.read_cleaner_application_identity(p_applicant uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  student_details jsonb;
begin
  if not coalesce(private.is_admin(), false) then
    raise exception 'Admin access required' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'fullName', full_name, 'studentId', student_id,
    'profilePhoto', replace(encode(profile_photo, 'base64'), chr(10), ''),
    'cardPhoto', replace(encode(card_photo, 'base64'), chr(10), '')
  ) into student_details
  from private.cleaner_application_student where user_id = p_applicant;

  if student_details is not null then return student_details; end if;

  return (select jsonb_build_object('ic', ic_number, 'address', home_address,
    'selfie', replace(encode(selfie, 'base64'), chr(10), ''))
    from private.cleaner_application_identity where user_id = p_applicant);
end;
$$;

revoke all on function public.submit_cleaner_student_application(text,text,text,text,text,text,text)
  from public, anon;
grant execute on function public.submit_cleaner_student_application(text,text,text,text,text,text,text)
  to authenticated;

notify pgrst, 'reload schema';

create or replace function public.get_cleaner_job_submitter(p_request_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object('full_name', nullif(btrim(customer.full_name), ''))
  from public.cleaning_requests as job
  join public.profiles as customer on customer.id = job.customer_id
  where job.id = p_request_id
    and job.customer_id <> (select auth.uid())
    and (
      private.wash_can_browse_job(job.id, job.status, job.moderation_status)
      or exists (
        select 1 from public.bookings as booking
        where booking.request_id = job.id
          and booking.cleaner_id = (select auth.uid())
          and booking.status <> 'cancelled'
          and job.status <> 'cancelled'
      )
    );
$$;

revoke all on function public.get_cleaner_job_submitter(uuid) from public, anon, authenticated;
grant execute on function public.get_cleaner_job_submitter(uuid) to authenticated;
notify pgrst, 'reload schema';

-- Existing bookings were final when the cleaner accepted them.
do $$
begin
  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'bookings' and column_name = 'customer_confirmed_at'
  ) then
    alter table public.bookings add column customer_confirmed_at timestamptz;
    update public.bookings set customer_confirmed_at = created_at where status <> 'cancelled';
  end if;
end;
$$;

create table if not exists private.booking_cleaner_declines (
  request_id uuid not null references public.cleaning_requests(id) on delete cascade,
  cleaner_id uuid not null references public.profiles(id) on delete cascade,
  primary key (request_id, cleaner_id)
);
alter table private.booking_cleaner_declines enable row level security;
revoke all on private.booking_cleaner_declines from public, anon, authenticated;

create or replace function private.wash_can_browse_job(
  p_request_id uuid, p_status text, p_moderation_status text
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce(
    p_status = 'open' and p_moderation_status = 'approved'
    and private.wash_has_required_payment(p_request_id)
    and exists (
      select 1 from public.cleaner_profiles
      where user_id = (select auth.uid()) and approval_status = 'approved'
    )
    and not exists (
      select 1 from private.booking_cleaner_declines
      where request_id = p_request_id and cleaner_id = (select auth.uid())
    ), false
  );
$$;

drop policy if exists "Assigned cleaners can read their job address" on public.request_addresses;
create policy "Assigned cleaners can read their job address"
on public.request_addresses for select to authenticated
using (
  exists (
    select 1 from public.bookings as booking
    where booking.request_id = request_addresses.request_id
      and booking.cleaner_id = (select auth.uid())
      and booking.status <> 'cancelled'
      and booking.customer_confirmed_at is not null
  )
);

create or replace function public.get_booking_customer_phone(p_booking_id uuid)
returns text language sql stable security definer set search_path = ''
as $$
  select nullif(btrim(customer.phone), '')
  from public.bookings as booking
  join public.profiles as customer on customer.id = booking.customer_id
  join public.cleaning_requests as request on request.id = booking.request_id
  where booking.id = p_booking_id
    and booking.cleaner_id = (select auth.uid())
    and booking.customer_confirmed_at is not null
    and booking.status in ('accepted', 'in_progress')
    and request.status in ('assigned', 'in_progress');
$$;

create or replace function public.get_cleaner_job_submitter(p_request_id uuid)
returns jsonb language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object('full_name', nullif(btrim(customer.full_name), ''))
  from public.cleaning_requests as job
  join public.profiles as customer on customer.id = job.customer_id
  join public.bookings as booking on booking.request_id = job.id
  where job.id = p_request_id
    and booking.cleaner_id = (select auth.uid())
    and booking.customer_confirmed_at is not null
    and booking.status <> 'cancelled'
    and job.status <> 'cancelled';
$$;

-- Attachments may contain identifying details or address information.
create or replace function private.wash_can_read_job_media(p_request_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.cleaning_requests as job where job.id = p_request_id
      and (
        job.customer_id = (select auth.uid())
        or private.is_admin()
        or exists (
          select 1 from public.bookings
          where request_id = job.id and cleaner_id = (select auth.uid())
            and status <> 'cancelled' and customer_confirmed_at is not null
            and job.status <> 'cancelled'
        )
      )
  );
$$;

create or replace function public.get_booking_cleaner_profile(p_booking_id uuid)
returns jsonb language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'full_name', cleaner.full_name,
    'bio', application.bio,
    'phone', case when booking.customer_confirmed_at is not null then nullif(btrim(cleaner.phone), '') end,
    'service_area', application.service_area,
    'profile_photo', replace(encode(student.profile_photo, 'base64'), chr(10), '')
  )
  from public.bookings as booking
  join public.profiles as cleaner on cleaner.id = booking.cleaner_id
  join public.cleaner_profiles as application on application.user_id = cleaner.id
  left join private.cleaner_application_student as student on student.user_id = cleaner.id
  where booking.id = p_booking_id
    and booking.customer_id = (select auth.uid())
    and booking.status <> 'cancelled';
$$;

create or replace function public.respond_to_booking_cleaner(p_booking_id uuid, p_confirm boolean)
returns text language plpgsql security definer set search_path = ''
as $$
declare
  job_id uuid;
  job_status text;
  booked public.bookings%rowtype;
begin
  if p_confirm is null then raise exception 'Choose confirm or decline'; end if;

  -- Match the lock order used when a cleaner accepts a job.
  select request.id, request.status into job_id, job_status
  from public.cleaning_requests as request
  join public.bookings as booking on booking.request_id = request.id
  where booking.id = p_booking_id and request.customer_id = (select auth.uid())
  for update of request;
  if not found then raise exception 'This booking is no longer available'; end if;

  select * into booked from public.bookings
  where id = p_booking_id and customer_id = (select auth.uid()) for update;
  if not found then raise exception 'This booking is no longer available'; end if;
  if p_confirm and booked.customer_confirmed_at is not null then return 'confirmed'; end if;
  if booked.customer_confirmed_at is not null or booked.status <> 'accepted' or job_status <> 'assigned' then
    raise exception 'This booking is no longer awaiting confirmation';
  end if;

  if p_confirm then
    update public.bookings set customer_confirmed_at = now() where id = p_booking_id;
    return 'confirmed';
  end if;

  insert into private.booking_cleaner_declines (request_id, cleaner_id)
  values (job_id, booked.cleaner_id) on conflict do nothing;
  delete from public.bookings where id = p_booking_id;
  update public.cleaning_requests set status = 'open' where id = job_id;
  return 'declined';
end;
$$;

create or replace function public.mark_cleaning_complete(p_booking_id uuid)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  request_uuid uuid;
  request_status text;
begin
  select request.id, request.status into request_uuid, request_status
  from public.bookings as booking
  join public.cleaning_requests as request on request.id = booking.request_id
  where booking.id = p_booking_id and booking.cleaner_id = (select auth.uid())
    and booking.customer_confirmed_at is not null
  for update of request;

  if not found then
    raise exception 'Only the confirmed cleaner can mark this job complete';
  end if;
  if request_status in ('awaiting_approval', 'completed') then
    return request_status;
  end if;
  if request_status not in ('assigned', 'in_progress') or not exists (
    select 1 from public.booking_finances where request_id = request_uuid and status = 'held'
  ) then
    raise exception 'This booking must be funded and assigned before work can be completed';
  end if;

  update public.bookings set status = 'awaiting_approval'
  where id = p_booking_id and status in ('accepted', 'in_progress');
  if not found then
    raise exception 'This booking is no longer active';
  end if;
  update public.cleaning_requests set status = 'awaiting_approval' where id = request_uuid;
  return 'awaiting_approval';
end;
$$;

revoke all on function public.get_booking_cleaner_profile(uuid),
  public.respond_to_booking_cleaner(uuid,boolean) from public, anon, authenticated;
grant execute on function public.get_booking_cleaner_profile(uuid),
  public.respond_to_booking_cleaner(uuid,boolean) to authenticated;

notify pgrst, 'reload schema';

update public.profiles as profile
set signup_intent = 'cleaner'
from auth.users as account
where account.id = profile.id and account.raw_user_meta_data ->> 'signup_intent' = 'cleaner';

commit;

-- To set up an admin after creating their Auth account, run this separately
-- in the SQL Editor with the exact account email.
-- update public.profiles as profile
-- set role = 'admin'
-- from auth.users as account
-- where profile.id = account.id and lower(account.email) = lower('your-admin@example.com');
