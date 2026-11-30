begin;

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

notify pgrst, 'reload schema';

commit;
