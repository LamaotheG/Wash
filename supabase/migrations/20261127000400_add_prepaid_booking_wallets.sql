begin;

alter table public.cleaning_requests
  drop constraint if exists cleaning_requests_status_check,
  add constraint cleaning_requests_status_check check (status in (
    'awaiting_payment', 'open', 'assigned', 'in_progress', 'awaiting_approval', 'completed', 'cancelled'
  ));

alter table public.bookings
  drop constraint if exists bookings_status_check,
  add constraint bookings_status_check check (status in (
    'accepted', 'in_progress', 'awaiting_approval', 'completed', 'cancelled'
  ));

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

drop policy if exists "Approved cleaners can browse open requests" on public.cleaning_requests;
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

-- The customer can cancel a prepaid request before a cleaner accepts it.
create function public.cancel_prepaid_cleaning_request(p_request_id uuid)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  request_status text;
  funding public.booking_finances%rowtype;
begin
  select status into request_status from public.cleaning_requests
  where id = p_request_id and customer_id = (select auth.uid()) for update;
  if not found then
    raise exception 'Only the customer can cancel this request';
  end if;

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

notify pgrst, 'reload schema';

commit;
