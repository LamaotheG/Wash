begin;

create or replace function public.get_booking_cleaner_profile(p_booking_id uuid)
returns jsonb language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'full_name', cleaner.full_name,
    'bio', application.bio,
    'phone', case when booking.customer_confirmed_at is not null then nullif(btrim(cleaner.phone), '') end,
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

notify pgrst, 'reload schema';
commit;
