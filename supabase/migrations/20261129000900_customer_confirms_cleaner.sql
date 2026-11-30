begin;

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
commit;
