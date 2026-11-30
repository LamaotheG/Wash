-- Apply after 20261127000400_add_prepaid_booking_wallets.sql. Safe to rerun.
begin;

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

commit;
