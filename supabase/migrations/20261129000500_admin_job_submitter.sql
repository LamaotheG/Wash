begin;

create or replace function public.get_admin_job_submitter(p_request_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not coalesce(private.is_admin(), false) then
    raise exception 'Admin access required' using errcode = '42501';
  end if;

  return (
    select jsonb_build_object(
      'id', request.customer_id,
      'full_name', profile.full_name,
      'email', account.email,
      'phone', profile.phone
    )
    from public.cleaning_requests as request
    join public.profiles as profile on profile.id = request.customer_id
    join auth.users as account on account.id = profile.id
    where request.id = p_request_id
  );
end;
$$;

revoke all on function public.get_admin_job_submitter(uuid) from public, anon, authenticated;
grant execute on function public.get_admin_job_submitter(uuid) to authenticated;
notify pgrst, 'reload schema';
commit;
