begin;

create or replace function public.submit_cleaner_student_application(
  p_bio text, p_service_area text, p_full_name text, p_student_id text, p_card_photo text, p_phone text
) returns text language plpgsql security definer set search_path = '' as $$
declare
  applicant uuid := auth.uid();
  application_status text;
  resubmitting boolean;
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

  perform public.submit_cleaner_application(p_bio, p_service_area);
  select approval_status into application_status
  from public.cleaner_profiles where user_id = applicant for update;

  resubmitting := application_status = 'rejected';
  if application_status = 'pending' or resubmitting then
    insert into private.cleaner_application_student (user_id, full_name, student_id, card_photo)
    values (applicant, btrim(p_full_name), btrim(p_student_id), decode(p_card_photo, 'base64'))
    on conflict (user_id) do update set
      full_name = excluded.full_name,
      student_id = excluded.student_id,
      card_photo = excluded.card_photo
    where resubmitting;

    if found then
      update public.profiles
      set full_name = btrim(p_full_name), phone = phone_number
      where id = applicant;
    end if;

    if resubmitting then
      update public.cleaner_profiles
      set bio = nullif(btrim(p_bio), ''),
          service_area = nullif(btrim(p_service_area), ''),
          approval_status = 'pending',
          created_at = now()
      where user_id = applicant;
      application_status := 'pending';
    end if;
  end if;
  return application_status;
end;
$$;

notify pgrst, 'reload schema';
commit;
