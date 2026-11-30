begin;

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
commit;
