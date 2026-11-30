-- Permanently removes all non-admin Wash accounts in this Supabase project.
-- Run the entire script together in the Wash project's SQL Editor.
begin;

lock table auth.users, public.profiles, public.cleaning_requests, public.bookings,
  public.booking_finances, private.wash_provider_payments, private.wash_wallet_transfers
  in share row exclusive mode;

do $$
begin
  if not exists (
    select 1
    from public.profiles as profile
    join auth.users as account on account.id = profile.id
    where profile.role = 'admin'
  ) then
    raise exception 'Stopped because no Wash admin account was found.';
  end if;
end;
$$;

create temporary table wash_users_to_delete on commit drop as
select account.id
from auth.users as account
where not exists (
  select 1 from public.profiles as profile
  where profile.id = account.id and profile.role = 'admin'
);

create temporary table wash_jobs_to_delete on commit drop as
select request.id
from public.cleaning_requests as request
where request.customer_id in (select id from wash_users_to_delete)
   or exists (
     select 1 from public.bookings as booking
     where booking.request_id = request.id
       and (booking.cleaner_id in (select id from wash_users_to_delete)
         or booking.customer_id in (select id from wash_users_to_delete))
   );

do $$
begin
  if exists (
    select 1 from public.booking_finances
    where request_id in (select id from wash_jobs_to_delete) and paid_at is not null
  ) or exists (
    select 1 from private.wash_provider_payments
    where request_id in (select id from wash_jobs_to_delete)
  ) or exists (
    select 1 from private.wash_wallet_transfers
    where request_id in (select id from wash_jobs_to_delete)
  ) then
    raise exception 'Stopped because an affected job has payment or wallet activity.';
  end if;

  if exists (
    select 1 from storage.objects as stored
    where stored.owner_id in (select id::text from wash_users_to_delete)
       or (
         stored.bucket_id = 'wash-job-media'
         and (
           split_part(stored.name, '/', 1) in (select id::text from wash_users_to_delete)
           or exists (
             select 1 from public.cleaning_request_media as media
             where media.object_path = stored.name and media.request_id in (select id from wash_jobs_to_delete)
           )
         )
       )
  ) then
    raise exception 'Stopped because storage files are linked to the affected accounts or jobs. Remove those files through Supabase Storage before retrying.';
  end if;
end;
$$;

delete from public.cleaning_reviews where request_id in (select id from wash_jobs_to_delete);
delete from public.booking_finances where request_id in (select id from wash_jobs_to_delete);
delete from public.bookings where request_id in (select id from wash_jobs_to_delete);
delete from public.cleaning_requests where id in (select id from wash_jobs_to_delete);

with deleted as (
  delete from auth.users where id in (select id from wash_users_to_delete)
  returning id
)
select count(*) as users_deleted, (
  select count(*) from public.profiles as profile
  join auth.users as account on account.id = profile.id
  where profile.role = 'admin'
) as admins_kept
from deleted;

commit;
