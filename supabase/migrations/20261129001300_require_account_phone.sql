begin;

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

commit;
