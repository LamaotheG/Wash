-- Wash's first database schema. Safe to run once in a new Supabase project.
-- Customer addresses are kept separate from job details. No cleaner job-board
-- access is granted until the atomic acceptance flow is added.

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null default '',
  phone text,
  role text not null default 'customer'
    check (role in ('customer', 'cleaner', 'admin')),
  created_at timestamptz not null default now()
);

create table if not exists public.cleaner_profiles (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  bio text,
  service_area text,
  approval_status text not null default 'pending'
    check (approval_status in ('pending', 'approved', 'rejected')),
  created_at timestamptz not null default now()
);

create table if not exists public.cleaning_requests (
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
    check (status in ('open', 'assigned', 'in_progress', 'completed', 'cancelled')),
  created_at timestamptz not null default now()
);

create table if not exists public.request_addresses (
  request_id uuid primary key
    references public.cleaning_requests(id) on delete cascade,
  address_line_1 text not null,
  address_line_2 text,
  postcode text not null,
  city text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.bookings (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null unique references public.cleaning_requests(id),
  customer_id uuid not null references public.profiles(id),
  cleaner_id uuid not null references public.profiles(id),
  status text not null default 'accepted'
    check (status in ('accepted', 'in_progress', 'completed', 'cancelled')),
  created_at timestamptz not null default now()
);

alter table public.profiles enable row level security;
alter table public.cleaner_profiles enable row level security;
alter table public.cleaning_requests enable row level security;
alter table public.request_addresses enable row level security;
alter table public.bookings enable row level security;
alter table public.cleaning_requests
  add column if not exists requested_duration_minutes integer not null default 60
  check (requested_duration_minutes between 1 and 1440);
alter table public.cleaning_requests
  add column if not exists requested_cleaner_count integer not null default 1
  check (requested_cleaner_count between 1 and 4);

create schema if not exists private;
revoke all on schema private from public, anon, authenticated;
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

drop policy if exists "Users can read their own profile" on public.profiles;
create policy "Users can read their own profile"
on public.profiles for select to authenticated
using (id = (select auth.uid()));

drop policy if exists "Admins can read profiles for applications" on public.profiles;
create policy "Admins can read profiles for applications"
on public.profiles for select to authenticated
using ((select private.is_admin()));

drop policy if exists "Users can update their own profile" on public.profiles;
create policy "Users can update their own profile"
on public.profiles for update to authenticated
using (id = (select auth.uid()))
with check (id = (select auth.uid()));

drop policy if exists "Users can read their own cleaner profile" on public.cleaner_profiles;
create policy "Users can read their own cleaner profile"
on public.cleaner_profiles for select to authenticated
using (user_id = (select auth.uid()));

drop policy if exists "Users can submit a cleaner application" on public.cleaner_profiles;
create policy "Users can submit a cleaner application"
on public.cleaner_profiles for insert to authenticated
with check (
  user_id = (select auth.uid())
  and approval_status = 'pending'
);

drop policy if exists "Admins can read cleaner applications" on public.cleaner_profiles;
create policy "Admins can read cleaner applications"
on public.cleaner_profiles for select to authenticated
using ((select private.is_admin()));

drop policy if exists "Admins can review cleaner applications" on public.cleaner_profiles;
create policy "Admins can review cleaner applications"
on public.cleaner_profiles for update to authenticated
using ((select private.is_admin()))
with check (
  approval_status in ('approved', 'rejected', 'pending')
  and (select private.is_admin())
);

drop policy if exists "Customers can read their own requests" on public.cleaning_requests;
create policy "Customers can read their own requests"
on public.cleaning_requests for select to authenticated
using (customer_id = (select auth.uid()));

drop policy if exists "Approved cleaners can browse open requests" on public.cleaning_requests;
create policy "Approved cleaners can browse open requests"
on public.cleaning_requests for select to authenticated
using (
  status = 'open'
  and exists (
    select 1 from public.cleaner_profiles
    where cleaner_profiles.user_id = (select auth.uid())
      and cleaner_profiles.approval_status = 'approved'
  )
);

drop policy if exists "Assigned cleaners can read their assigned requests" on public.cleaning_requests;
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

drop policy if exists "Customers can read their own request addresses" on public.request_addresses;
create policy "Customers can read their own request addresses"
on public.request_addresses for select to authenticated
using (
  exists (
    select 1 from public.cleaning_requests
    where cleaning_requests.id = request_addresses.request_id
      and cleaning_requests.customer_id = (select auth.uid())
  )
);

drop policy if exists "Assigned cleaners can read their job address" on public.request_addresses;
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

drop policy if exists "Booking participants can read their bookings" on public.bookings;
create policy "Booking participants can read their bookings"
on public.bookings for select to authenticated
using (
  customer_id = (select auth.uid())
  or cleaner_id = (select auth.uid())
);

-- New signups get a customer profile. The browser cannot set or change role.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, full_name)
  values (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'full_name', '')
  );
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute procedure public.handle_new_user();

-- Save the request and its private address together. The user ID comes from
-- their authenticated session, never from a value supplied by the browser.
drop function if exists public.create_cleaning_request(
  text, numeric, timestamptz, text, text, text, text, text
);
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
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_request_id uuid;
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null then
    raise exception 'You must be signed in to create a request';
  end if;

  insert into public.cleaning_requests (
    customer_id, service_type, floor_area_sqm,
    requested_duration_minutes, requested_cleaner_count,
    requested_start_at, city
  ) values (
    v_user_id, p_service_type, p_floor_area_sqm,
    p_duration_minutes, p_cleaner_count,
    p_requested_start_at, nullif(trim(p_city), '')
  ) returning id into v_request_id;

  insert into public.request_addresses (
    request_id, address_line_1, address_line_2, postcode, city
  ) values (
    v_request_id, trim(p_address_line_1), nullif(trim(p_address_line_2), ''),
    trim(p_postcode), trim(p_address_city)
  );

  return v_request_id;
end;
$$;

revoke all on function public.create_cleaning_request(
  text, numeric, integer, integer, timestamptz, text, text, text, text, text
) from public, anon;
grant execute on function public.create_cleaning_request(
  text, numeric, integer, integer, timestamptz, text, text, text, text, text
) to authenticated;

-- Claim an open job once, only for an approved cleaner. Updating the request
-- and creating the booking happen in one transaction to prevent double claims.
drop function if exists public.accept_cleaning_job(uuid);
create function public.accept_cleaning_job(p_request_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cleaner_id uuid := auth.uid();
  v_customer_id uuid;
  v_booking_id uuid;
begin
  if v_cleaner_id is null then
    raise exception 'You must be signed in to accept a job';
  end if;

  if not exists (
    select 1 from public.cleaner_profiles
    where user_id = v_cleaner_id
      and approval_status = 'approved'
  ) then
    raise exception 'Only approved cleaners can accept jobs';
  end if;

  update public.cleaning_requests
  set status = 'assigned'
  where id = p_request_id
    and status = 'open'
  returning customer_id into v_customer_id;

  if v_customer_id is null then
    raise exception 'This job is no longer available';
  end if;

  insert into public.bookings (request_id, customer_id, cleaner_id, status)
  values (p_request_id, v_customer_id, v_cleaner_id, 'accepted')
  returning id into v_booking_id;

  return v_booking_id;
end;
$$;

revoke all on function public.accept_cleaning_job(uuid) from public, anon;
grant execute on function public.accept_cleaning_job(uuid) to authenticated;
