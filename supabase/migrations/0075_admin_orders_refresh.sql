-- Administrador sin restricciones de estado al iniciar un servicio (puede relevar un viaje en curso o reabrir uno cerrado;
-- el motivo es opcional) y aviso a la app del conductor SOLO cuando la central le da una orden (inicio, fin, marcaje).
-- El aviso viaja por driver_presence.refresh_at (Realtime); los avisos de posición no lo tocan, así la app no parpadea.
create or replace function public.admin_start_service_for_driver(
  p_driver uuid, p_service uuid, p_departure uuid, p_day_type text, p_vehicle uuid,
  p_reason text default null, p_service_date date default null
) returns public.trips language plpgsql security definer set search_path = public as $$
declare
  v_company uuid := public.current_company_id();
  v_dep public.service_departures;
  v_veh public.vehicles;
  v_trip public.trips;
  v_exists boolean := false;
  v_date date := coalesce(p_service_date, (now() at time zone 'America/Argentina/Buenos_Aires')::date);
  v_sched timestamptz;
begin
  if not public.has_permission('operation') then raise exception 'FORBIDDEN'; end if;
  if p_day_type is null or p_day_type not in ('weekday','saturday','sunday','holiday') then
    raise exception 'DAY_TYPE_INVALID: elija el tipo de dia';
  end if;
  if not exists (select 1 from public.profiles where id = p_driver and company_id = v_company and role = 'driver' and active and deleted_at is null) then
    raise exception 'NOT_FOUND';
  end if;
  if not exists (select 1 from public.driver_presence where driver_id = p_driver and company_id = v_company and online) then
    raise exception 'DRIVER_OFFLINE: el conductor no tiene la sesión iniciada';
  end if;
  if exists (select 1 from public.trips where driver_id = p_driver and status = 'in_progress') then
    raise exception 'TRIP_IN_PROGRESS: el conductor ya tiene un servicio activo';
  end if;

  select d.* into v_dep from public.service_departures d
    join public.services s on s.id = d.service_id
   where d.id = p_departure and d.service_id = p_service and d.company_id = v_company and d.active and s.active;
  if not found then raise exception 'NOT_FOUND: la salida no existe o esta pausada'; end if;
  if not (p_day_type = any (v_dep.day_types)) then
    raise exception 'DAY_TYPE_MISMATCH: esa salida no circula en ese tipo de dia';
  end if;

  select * into v_trip from public.trips
   where departure_id = p_departure and service_id = p_service and company_id = v_company and service_date = v_date
   for update;
  v_exists := found;
  -- el administrador no tiene restricciones de estado: puede iniciar un viaje programado, relevar uno en curso o reabrir uno cerrado
  if v_exists and v_trip.status = 'cancelled' then raise exception 'INVALID_STATE: el viaje cancelado no se puede iniciar'; end if;

  select * into v_veh from public.vehicles where id = p_vehicle and company_id = v_company;
  if not found then raise exception 'NO_VEHICLE: elija la unidad'; end if;
  if v_veh.status in ('maintenance', 'out_of_service', 'retired') then
    raise exception 'VEHICLE_UNAVAILABLE: la unidad no esta disponible';
  end if;
  if exists (select 1 from public.trips t where t.vehicle_id = p_vehicle and t.status = 'in_progress' and (not v_exists or t.id <> v_trip.id)) then
    raise exception 'VEHICLE_BUSY: la unidad ya tiene un viaje en curso';
  end if;

  v_sched := public.departure_ts(v_date, v_dep.departure_time, v_dep.next_day);

  -- sin jornada abierta, se abre en el mismo paso (con marcaje manual si la empresa usa marcaje)
  if not exists (select 1 from public.shifts where driver_id = p_driver and ended_at is null) then
    perform public._admin_punch(p_driver, 'in', 'Inicio de servicio asignado desde la central');
  end if;

  perform set_config('app.trip_rpc', 'on', true);
  if v_exists then
    update public.trips
       set driver_id = p_driver, vehicle_id = p_vehicle, day_type = p_day_type, status = 'in_progress', started_at = now(), ended_at = null,
           started_manually = true, start_reason = coalesce(nullif(trim(p_reason), ''), 'Asignado desde la central')
     where id = v_trip.id returning * into v_trip;
  else
    insert into public.trips (company_id, service_id, departure_id, service_date, scheduled_departure, day_type, vehicle_id, driver_id)
    values (v_company, p_service, p_departure, v_date, v_sched, p_day_type, p_vehicle, p_driver)
    returning * into v_trip;
    update public.trips
       set status = 'in_progress', started_at = now(), started_manually = true,
           start_reason = coalesce(nullif(trim(p_reason), ''), 'Asignado desde la central')
     where id = v_trip.id returning * into v_trip;
  end if;
  insert into public.audit_log (company_id, actor_id, action, entity, entity_id, details)
  values (v_company, auth.uid(), 'admin_assign_start_trip', 'trips', v_trip.id,
          jsonb_build_object('driver_id', p_driver, 'reason', nullif(trim(coalesce(p_reason, '')), '')));
  return v_trip;
end $$;
revoke all on function public.admin_start_service_for_driver(uuid, uuid, uuid, text, uuid, text, date) from public, anon;
grant execute on function public.admin_start_service_for_driver(uuid, uuid, uuid, text, uuid, text, date) to authenticated;

alter table public.driver_presence add column if not exists refresh_at timestamptz;
create policy driver_presence_own on public.driver_presence for select to authenticated using (driver_id = auth.uid());

create or replace function public._touch_driver_presence(p_driver uuid) returns void
language sql security definer set search_path = public as $$
  update public.driver_presence set refresh_at = now() where driver_id = p_driver and p_driver is distinct from auth.uid();
$$;
revoke all on function public._touch_driver_presence(uuid) from public, anon, authenticated;

create or replace function public._trips_touch_presence() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'UPDATE' and old.driver_id is distinct from new.driver_id then perform public._touch_driver_presence(old.driver_id); end if;
  perform public._touch_driver_presence(new.driver_id);
  return null;
end $$;
drop trigger if exists trips_touch_presence on public.trips;
create trigger trips_touch_presence after insert or update of status, driver_id, vehicle_id on public.trips
  for each row execute function public._trips_touch_presence();

create or replace function public._shifts_touch_presence() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform public._touch_driver_presence(new.driver_id);
  return null;
end $$;
drop trigger if exists shifts_touch_presence on public.shifts;
create trigger shifts_touch_presence after insert or update on public.shifts
  for each row execute function public._shifts_touch_presence();

-- Realtime: solo driver_presence (el conductor ve únicamente su fila); "trips" ya no hace falta
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'trips') then
      alter publication supabase_realtime drop table public.trips;
    end if;
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'driver_presence') then
      alter publication supabase_realtime add table public.driver_presence;
    end if;
  end if;
end $$;

notify pgrst, 'reload schema';
