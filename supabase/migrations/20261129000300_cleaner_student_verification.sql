begin;

create table if not exists private.cleaner_application_student (
  user_id uuid primary key references public.cleaner_profiles(user_id) on delete cascade,
  full_name text not null check (length(full_name) <= 150 and full_name ~ '[^[:space:]]'),
  student_id text not null check (length(student_id) <= 64 and student_id ~ '[^[:space:]]'),
  card_photo bytea not null check (
    octet_length(card_photo) between 4 and 524288
    and substring(card_photo from 1 for 3) = decode('ffd8ff', 'hex')
  )
);
alter table private.cleaner_application_student enable row level security;
revoke all on private.cleaner_application_student from public, anon, authenticated;

create or replace function public.submit_cleaner_student_application(
  p_bio text, p_service_area text, p_full_name text, p_student_id text, p_card_photo text
) returns text language plpgsql security definer set search_path = '' as $$
declare
  applicant uuid := auth.uid();
  application_status text;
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

  application_status := public.submit_cleaner_application(p_bio, p_service_area);
  if application_status = 'pending' then
    insert into private.cleaner_application_student (user_id, full_name, student_id, card_photo)
    values (applicant, btrim(p_full_name), btrim(p_student_id), decode(p_card_photo, 'base64'))
    on conflict (user_id) do nothing;

    if found then
      update public.profiles set full_name = btrim(p_full_name) where id = applicant;
    end if;
  end if;
  return application_status;
end;
$$;

create or replace function public.read_cleaner_application_identity(p_applicant uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  student_details jsonb;
begin
  if not coalesce(private.is_admin(), false) then
    raise exception 'Admin access required' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'fullName', full_name, 'studentId', student_id,
    'cardPhoto', replace(encode(card_photo, 'base64'), chr(10), '')
  ) into student_details
  from private.cleaner_application_student where user_id = p_applicant;

  if student_details is not null then return student_details; end if;

  return (select jsonb_build_object('ic', ic_number, 'address', home_address,
    'selfie', replace(encode(selfie, 'base64'), chr(10), ''))
    from private.cleaner_application_identity where user_id = p_applicant);
end;
$$;

revoke execute on function public.submit_cleaner_identity_application(text,text,text,text,text)
  from public, anon, authenticated;
revoke all on function public.submit_cleaner_student_application(text,text,text,text,text) from public, anon;
grant execute on function public.submit_cleaner_student_application(text,text,text,text,text) to authenticated;

notify pgrst, 'reload schema';
commit;
