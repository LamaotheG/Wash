begin;

create or replace function public.get_cleaner_job_submitter(p_request_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object('full_name', nullif(btrim(customer.full_name), ''))
  from public.cleaning_requests as job
  join public.profiles as customer on customer.id = job.customer_id
  where job.id = p_request_id
    and job.customer_id <> (select auth.uid())
    and (
      private.wash_can_browse_job(job.id, job.status, job.moderation_status)
      or exists (
        select 1 from public.bookings as booking
        where booking.request_id = job.id
          and booking.cleaner_id = (select auth.uid())
          and booking.status <> 'cancelled'
          and job.status <> 'cancelled'
      )
    );
$$;

revoke all on function public.get_cleaner_job_submitter(uuid) from public, anon, authenticated;
grant execute on function public.get_cleaner_job_submitter(uuid) to authenticated;
notify pgrst, 'reload schema';
commit;
