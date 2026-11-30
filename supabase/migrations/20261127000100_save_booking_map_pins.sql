begin;

alter table public.request_addresses
  add column pin_latitude double precision,
  add column pin_longitude double precision,
  add constraint request_addresses_pin_coordinates check (
    (pin_latitude is null and pin_longitude is null)
    or (
      pin_latitude is not null and pin_longitude is not null
      and pin_latitude between -90 and 90
      and pin_longitude between -180 and 180
    )
  );

-- Reuse the existing request creation and identity checks. A pin is stored
-- on the private address row, under the same read policies as the address.
create function public.create_cleaning_request_with_pin(
  p_service_type text,
  p_floor_area_sqm numeric,
  p_duration_minutes integer,
  p_cleaner_count integer,
  p_requested_start_at timestamptz,
  p_city text,
  p_address_line_1 text,
  p_address_line_2 text,
  p_postcode text,
  p_address_city text,
  p_pin_latitude double precision,
  p_pin_longitude double precision
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_request_id uuid;
begin
  if p_pin_latitude is null or p_pin_latitude not between -90 and 90
     or p_pin_longitude is null or p_pin_longitude not between -180 and 180 then
    raise exception 'Select a valid location pin';
  end if;

  v_request_id := public.create_cleaning_request(
    p_service_type, p_floor_area_sqm, p_duration_minutes, p_cleaner_count,
    p_requested_start_at, p_city, p_address_line_1, p_address_line_2,
    p_postcode, p_address_city
  );

  update public.request_addresses
  set pin_latitude = p_pin_latitude, pin_longitude = p_pin_longitude
  where request_id = v_request_id;

  return v_request_id;
end;
$$;

revoke all on function public.create_cleaning_request_with_pin(
  text, numeric, integer, integer, timestamptz, text, text, text, text, text,
  double precision, double precision
) from public, anon;

grant execute on function public.create_cleaning_request_with_pin(
  text, numeric, integer, integer, timestamptz, text, text, text, text, text,
  double precision, double precision
) to authenticated;

notify pgrst, 'reload schema';

commit;
