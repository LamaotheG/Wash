begin;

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
commit;
