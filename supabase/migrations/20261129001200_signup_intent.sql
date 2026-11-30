begin;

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
  if signup_phone is not null and signup_phone !~ '^[+]?[0-9]{7,15}$' then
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

notify pgrst, 'reload schema';
commit;
