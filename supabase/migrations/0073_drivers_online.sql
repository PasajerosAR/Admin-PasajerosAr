-- Conductores en línea: presencia (sesión iniciada + aviso de posición), marcaje manual del administrador
-- y asignación/inicio de un servicio a un conductor conectado.
-- Permiso: Administrador o quien tenga la sección "operation" (por defecto, Tráfico).

-- ---------------------------------------------------------------- presencia
create table public.driver_presence (
  driver_id   uuid primary key references public.profiles (id) on delete cascade,
  company_id  uuid not null references public.companies (id),
  online      boolean not null default true,      -- false al cerrar sesión
  lat         double precision,
  lng         double precision,
  accuracy_m  real,
  seen_at     timestamptz not null default now()  -- hora del servidor del último aviso
);
create index driver_presence_company_idx on public.driver_presence (company_id);
alter table public.driver_presence enable row level security;
-- sin políticas: se lee y escribe solo por funciones

-- aviso del teléfono (cada ~30 s con la sesión iniciada); sin posición conserva la última conocida
create function public.driver_ping(p_lat double precision, p_lng double precision, p_accuracy double precision)
returns void language plpgsql security definer set search_path = public as $$
declare v_ok boolean := p_lat is not null and p_lng is not null and p_lat between -90 and 90 and p_lng between -180 and 180;
begin
  if public.current_user_role() <> 'driver' then raise exception 'FORBIDDEN'; end if;
  insert into public.driver_presence (driver_id, company_id, online, lat, lng, accuracy_m, seen_at)
  values (auth.uid(), public.current_company_id(), true, case when v_ok then p_lat end, case when v_ok then p_lng end,
          case when v_ok then p_accuracy end, now())
  on conflict (driver_id) do update
     set online = true, seen_at = now(),
         lat = case when v_ok then p_lat else driver_presence.lat end,
         lng = case when v_ok then p_lng else driver_presence.lng end,
         accuracy_m = case when v_ok then p_accuracy else driver_presence.accuracy_m end;
end $$;
revoke all on function public.driver_ping(double precision, double precision, double precision) from public, anon;
grant execute on function public.driver_ping(double precision, double precision, double precision) to authenticated;

-- al cerrar sesión
create function public.driver_offline() returns void
language plpgsql security definer set search_path = public as $$
begin
  if public.current_user_role() <> 'driver' then return; end if;
  update public.driver_presence set online = false where driver_id = auth.uid();
end $$;
revoke all on function public.driver_offline() from public, anon;
grant execute on function public.driver_offline() to authenticated;

-- lista para el administrador: estado, posición, jornada y servicio activo de cada conductor
create function public.admin_drivers_online() returns table (
  driver_id uuid, full_name text, legajo text, state text, lat double precision, lng double precision,
  accuracy_m real, seen_at timestamptz, shift_started_at timestamptz,
  trip_id uuid, trip_service text, trip_route text, trip_started_at timestamptz
) language plpgsql stable security definer set search_path = public as $$
begin
  if not public.has_permission('operation') then raise exception 'FORBIDDEN'; end if;
  return query
    select p.id, p.full_name, p.legajo,
           case when pr.driver_id is null or not pr.online then 'offline'
                when pr.seen_at > now() - interval '2 minutes' then 'online'
                else 'no_signal' end,
           pr.lat, pr.lng, pr.accuracy_m, pr.seen_at,
           (select s.started_at from public.shifts s where s.driver_id = p.id and s.ended_at is null limit 1),
           t.id, sv.code::text, r.name::text, t.started_at
      from public.profiles p
      left join public.driver_presence pr on pr.driver_id = p.id
      left join public.trips t on t.driver_id = p.id and t.status = 'in_progress'
      left join public.services sv on sv.id = t.service_id
      left join public.service_departures d on d.id = t.departure_id
      left join public.routes r on r.id = d.route_id
     where p.company_id = public.current_company_id() and p.role = 'driver' and p.active and p.deleted_at is null
     order by case when pr.driver_id is null or not pr.online then 2
                   when pr.seen_at > now() - interval '2 minutes' then 0 else 1 end, p.full_name;
end $$;
revoke all on function public.admin_drivers_online() from public, anon;
grant execute on function public.admin_drivers_online() to authenticated;

-- ---------------------------------------------------------------- jornada: la lógica única pasa a recibir el conductor
create function public._shift_open_for(p_driver uuid) returns public.shifts
language plpgsql security definer set search_path = public as $$
declare v_row public.shifts;
begin
  select * into v_row from public.shifts where driver_id = p_driver and ended_at is null;
  if found then return v_row; end if;
  insert into public.shifts (company_id, driver_id) values ((select company_id from public.profiles where id = p_driver), p_driver)
  returning * into v_row;
  return v_row;
end $$;

create function public._shift_close_for(p_driver uuid) returns public.shifts
language plpgsql security definer set search_path = public as $$
declare v_row public.shifts;
begin
  if exists (select 1 from public.trips where driver_id = p_driver and status = 'in_progress') then
    raise exception 'TRIP_IN_PROGRESS: finalice el viaje antes de cerrar la jornada';
  end if;
  update public.shifts set ended_at = now() where driver_id = p_driver and ended_at is null
  returning * into v_row;
  if not found then raise exception 'NO_OPEN_SHIFT'; end if;
  return v_row;
end $$;
revoke all on function public._shift_open_for(uuid), public._shift_close_for(uuid) from public, anon, authenticated;

create or replace function public._shift_open() returns public.shifts
language sql security definer set search_path = public as $$ select * from public._shift_open_for(auth.uid()) $$;
create or replace function public._shift_close() returns public.shifts
language sql security definer set search_path = public as $$ select * from public._shift_close_for(auth.uid()) $$;

-- ---------------------------------------------------------------- marcaje manual (sin foto), registrado como hecho por el administrador
alter table public.shift_punches alter column photo_path drop not null;
alter table public.shift_punches add column manual boolean not null default false;
alter table public.shift_punches add column manual_by uuid references public.profiles (id);
alter table public.shift_punches add column manual_reason text;
alter table public.shift_punches add constraint shift_punches_photo_or_manual check (manual or photo_path is not null);

-- uso interno: marca entrada o salida en nombre de un conductor conectado (con su última posición conocida)
create function public._admin_punch(p_driver uuid, p_kind text, p_reason text) returns public.shifts
language plpgsql security definer set search_path = public as $$
declare
  v_company uuid := public.current_company_id();
  v_pr public.driver_presence;
  v_shift public.shifts;
begin
  select * into v_pr from public.driver_presence where driver_id = p_driver and company_id = v_company;
  if not found or not v_pr.online then raise exception 'DRIVER_OFFLINE: el conductor no tiene la sesión iniciada'; end if;
  if p_kind = 'in' then
    if exists (select 1 from public.shifts where driver_id = p_driver and ended_at is null) then
      raise exception 'ALREADY_IN: la jornada ya está iniciada';
    end if;
    v_shift := public._shift_open_for(p_driver);
  else
    v_shift := public._shift_close_for(p_driver);   -- falla con NO_OPEN_SHIFT o TRIP_IN_PROGRESS
  end if;
  if public._clock_required(v_company) then
    if v_pr.lat is null then raise exception 'NO_POSITION: el conductor todavía no informó su ubicación'; end if;
    insert into public.shift_punches (company_id, driver_id, shift_id, kind, lat, lng, accuracy_m, inside, photo_path,
                                      client_key, manual, manual_by, manual_reason)
    values (v_company, p_driver, v_shift.id, p_kind, v_pr.lat, v_pr.lng, v_pr.accuracy_m, true, null,
            gen_random_uuid(), true, auth.uid(), trim(p_reason));
  end if;
  insert into public.audit_log (company_id, actor_id, action, entity, entity_id, details)
  values (v_company, auth.uid(), 'admin_punch_' || p_kind, 'shifts', v_shift.id,
          jsonb_build_object('driver_id', p_driver, 'reason', trim(p_reason)));
  return v_shift;
end $$;
revoke all on function public._admin_punch(uuid, text, text) from public, anon, authenticated;

create function public.admin_punch_shift(p_driver uuid, p_kind text, p_reason text) returns public.shifts
language plpgsql security definer set search_path = public as $$
begin
  if not public.has_permission('operation') then raise exception 'FORBIDDEN'; end if;
  if p_kind not in ('in', 'out') then raise exception 'INVALID_KIND: tipo de marcaje inválido'; end if;
  if p_reason is null or length(trim(p_reason)) < 3 then raise exception 'REASON_REQUIRED: escribí el motivo'; end if;
  if not exists (select 1 from public.profiles where id = p_driver and company_id = public.current_company_id() and role = 'driver' and active) then
    raise exception 'NOT_FOUND';
  end if;
  return public._admin_punch(p_driver, p_kind, p_reason);
end $$;
revoke all on function public.admin_punch_shift(uuid, text, text) from public, anon;
grant execute on function public.admin_punch_shift(uuid, text, text) to authenticated;

-- ---------------------------------------------------------------- iniciar un servicio y asignarlo a un conductor conectado
create function public.admin_start_trip_for_driver(p_trip uuid, p_driver uuid, p_reason text, p_vehicle uuid default null)
returns public.trips language plpgsql security definer set search_path = public as $$
declare
  v_company uuid := public.current_company_id();
  v_trip public.trips;
  v_vehicle uuid;
begin
  if not public.has_permission('operation') then raise exception 'FORBIDDEN'; end if;
  if p_reason is null or length(trim(p_reason)) < 3 then raise exception 'REASON_REQUIRED: escribí el motivo'; end if;
  if not exists (select 1 from public.profiles where id = p_driver and company_id = v_company and role = 'driver' and active and deleted_at is null) then
    raise exception 'NOT_FOUND';
  end if;
  if not exists (select 1 from public.driver_presence where driver_id = p_driver and company_id = v_company and online) then
    raise exception 'DRIVER_OFFLINE: el conductor no tiene la sesión iniciada';
  end if;
  if exists (select 1 from public.trips where driver_id = p_driver and status = 'in_progress') then
    raise exception 'TRIP_IN_PROGRESS: el conductor ya tiene un servicio activo';
  end if;
  select * into v_trip from public.trips where id = p_trip and company_id = v_company for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if v_trip.status <> 'scheduled' then raise exception 'INVALID_STATE: el viaje no está programado'; end if;
  v_vehicle := coalesce(p_vehicle, v_trip.vehicle_id);
  if v_vehicle is null then raise exception 'NO_VEHICLE: el viaje no tiene vehículo asignado'; end if;
  if not exists (select 1 from public.vehicles where id = v_vehicle and company_id = v_company) then raise exception 'VEHICLE_UNAVAILABLE: la unidad no está disponible'; end if;
  if exists (select 1 from public.trips t where t.vehicle_id = v_vehicle and t.status = 'in_progress') then
    raise exception 'VEHICLE_BUSY: la unidad ya tiene un viaje en curso';
  end if;

  -- sin jornada abierta, se abre en el mismo paso (con marcaje manual si la empresa usa marcaje)
  if not exists (select 1 from public.shifts where driver_id = p_driver and ended_at is null) then
    perform public._admin_punch(p_driver, 'in', 'Inicio de servicio asignado: ' || trim(p_reason));
  end if;

  perform set_config('app.trip_rpc', 'on', true);
  update public.trips
     set status = 'in_progress', started_at = now(), started_manually = true, start_reason = trim(p_reason),
         driver_id = p_driver, vehicle_id = v_vehicle
   where id = p_trip returning * into v_trip;
  insert into public.audit_log (company_id, actor_id, action, entity, entity_id, details)
  values (v_company, auth.uid(), 'admin_assign_start_trip', 'trips', p_trip, jsonb_build_object('driver_id', p_driver, 'reason', trim(p_reason)));
  return v_trip;
end $$;
revoke all on function public.admin_start_trip_for_driver(uuid, uuid, text, uuid) from public, anon;
grant execute on function public.admin_start_trip_for_driver(uuid, uuid, text, uuid) to authenticated;

notify pgrst, 'reload schema';
