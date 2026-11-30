begin;

create or replace function public.submit_cleaner_student_application(
  p_bio text, p_service_area text, p_full_name text, p_student_id text, p_card_photo text, p_phone text
) returns text language plpgsql security definer set search_path = '' as $$
declare
  applicant uuid := auth.uid();
  application_status text;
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

  application_status := public.submit_cleaner_application(p_bio, p_service_area);
  if application_status = 'pending' then
    insert into private.cleaner_application_student (user_id, full_name, student_id, card_photo)
    values (applicant, btrim(p_full_name), btrim(p_student_id), decode(p_card_photo, 'base64'))
    on conflict (user_id) do nothing;

    if found then
      update public.profiles
      set full_name = btrim(p_full_name), phone = phone_number
      where id = applicant;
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
commit;
