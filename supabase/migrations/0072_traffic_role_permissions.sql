-- 0072: rol de Tráfico y permisos por jerarquía.
-- El administrador de la empresa elige, para cada rol (Tráfico, Vendedor, Atención), a qué secciones accede:
--   operation  Operación del día: generar y publicar viajes, seguimiento GPS, mensajes e incidencias
--   services   Servicios, horarios, recorridos de la empresa y feriados
--   fleet      Flota, disposiciones, conductores, zonas y marcajes
--   fares      Tarifas, franjas horarias y abonos (precios)
-- El Administrador siempre tiene todo. Ventas, caja y reportes siguen atados al rol Vendedor / Atención; usuarios, claves,
-- Mercado Pago y logo son solo del Administrador.
-- Valores por defecto: Tráfico = operación, servicios y flota; Vendedor y Atención = ninguna de estas.
alter type public.user_role add value if not exists 'traffic';

create table public.company_role_permissions (
  company_id uuid not null references public.companies (id) on delete cascade,
  role       text not null check (role in ('traffic', 'seller', 'support')),
  section    text not null check (section in ('operation', 'services', 'fleet', 'fares')),
  allowed    boolean not null,
  primary key (company_id, role, section)
);
alter table public.company_role_permissions enable row level security;
create policy company_role_permissions_select on public.company_role_permissions for select to authenticated
  using (company_id = public.current_company_id() and public.is_company_admin());
grant select on public.company_role_permissions to authenticated;

create function public.has_permission(p_section text) returns boolean
language plpgsql stable security definer set search_path = public as $$
declare v_role text := public.current_user_role()::text; v_company uuid := public.current_company_id(); v_allowed boolean;
begin
  if v_role = 'company_admin' then return true; end if;
  if v_role is null or v_company is null or v_role not in ('traffic', 'seller', 'support') then return false; end if;
  select allowed into v_allowed from public.company_role_permissions where company_id = v_company and role = v_role and section = p_section;
  if found then return v_allowed; end if;
  return v_role = 'traffic' and p_section in ('operation', 'services', 'fleet');
end $$;
revoke all on function public.has_permission(text) from public, anon;
grant execute on function public.has_permission(text) to authenticated;

-- secciones a las que accede quien llama (para armar el menú)
create function public.my_permissions() returns text[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(s order by s) filter (where public.has_permission(s)), '{}')
    from unnest(array['operation', 'services', 'fleet', 'fares']) s;
$$;
revoke all on function public.my_permissions() from public, anon;
grant execute on function public.my_permissions() to authenticated;

-- permisos efectivos de un rol de la empresa (con los valores por defecto aplicados), solo el Administrador
create function public.role_permissions(p_role text) returns text[]
language plpgsql stable security definer set search_path = public as $$
declare v_company uuid := public.current_company_id();
begin
  if public.current_user_role() <> 'company_admin' then raise exception 'FORBIDDEN'; end if;
  if p_role not in ('traffic', 'seller', 'support') then raise exception 'ROLE_INVALID: rol inválido'; end if;
  return coalesce((select array_agg(s order by s) from unnest(array['operation', 'services', 'fleet', 'fares']) s
                    where coalesce((select allowed from public.company_role_permissions where company_id = v_company and role = p_role and section = s),
                                   p_role = 'traffic' and s in ('operation', 'services', 'fleet'))), '{}');
end $$;
revoke all on function public.role_permissions(text) from public, anon;
grant execute on function public.role_permissions(text) to authenticated;

create function public.save_role_permissions(p_role text, p_sections text[]) returns void
language plpgsql security definer set search_path = public as $$
declare v_company uuid := public.current_company_id(); s text;
begin
  if public.current_user_role() <> 'company_admin' then raise exception 'FORBIDDEN'; end if;
  if p_role not in ('traffic', 'seller', 'support') then raise exception 'ROLE_INVALID: rol inválido'; end if;
  if exists (select 1 from unnest(coalesce(p_sections, '{}')) x where x not in ('operation', 'services', 'fleet', 'fares')) then
    raise exception 'SECTION_INVALID: sección inválida';
  end if;
  foreach s in array array['operation', 'services', 'fleet', 'fares'] loop
    insert into public.company_role_permissions (company_id, role, section, allowed) values (v_company, p_role, s, s = any (coalesce(p_sections, '{}')))
    on conflict (company_id, role, section) do update set allowed = excluded.allowed;
  end loop;
end $$;
revoke all on function public.save_role_permissions(text, text[]) from public, anon;
grant execute on function public.save_role_permissions(text, text[]) to authenticated;

-- lecturas que necesita quien trabaja las secciones (no son del rol Administrador)
create policy profiles_select_permissions on public.profiles for select to authenticated
  using (company_id = public.current_company_id() and (public.has_permission('operation') or public.has_permission('fleet')));
create policy driver_messages_select_permissions on public.driver_messages for select to authenticated
  using (company_id = public.current_company_id() and public.has_permission('operation'));
create policy driver_message_reads_select_permissions on public.driver_message_reads for select to authenticated
  using (exists (select 1 from public.driver_messages m where m.id = driver_message_reads.message_id
                  and m.company_id = public.current_company_id() and public.has_permission('operation')));
create policy company_holidays_select_permissions on public.company_holidays for select to authenticated
  using (company_id = public.current_company_id() and (public.has_permission('services') or public.has_permission('operation')));

-- ---------------------------------------------------------------- funciones y políticas pasan a preguntar por permiso
CREATE OR REPLACE FUNCTION public.clone_layout(p_layout uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_src public.seat_layouts;
  v_new uuid;
begin
  if not public.has_permission('fleet') then raise exception 'FORBIDDEN'; end if;
  select * into v_src from public.seat_layouts where id = p_layout and company_id = public.current_company_id();
  if not found then raise exception 'NOT_FOUND'; end if;

  insert into public.seat_layouts (company_id, group_id, version, name, is_template)
  values (v_src.company_id, v_src.group_id,
          (select max(version) + 1 from public.seat_layouts where group_id = v_src.group_id),
          v_src.name, v_src.is_template)
  returning id into v_new;

  insert into public.layout_floors (layout_id, company_id, floor, rows, cols)
  select v_new, company_id, floor, rows, cols from public.layout_floors where layout_id = p_layout;

  insert into public.layout_cells (layout_id, company_id, floor, row_idx, col_idx, kind, label, accessible, blocked, unusable, seat_class)
  select v_new, company_id, floor, row_idx, col_idx, kind, label, accessible, blocked, unusable, seat_class
  from public.layout_cells where layout_id = p_layout;

  return v_new;
end $function$;

CREATE OR REPLACE FUNCTION public.admin_start_trip(p_trip uuid, p_reason text)
 RETURNS trips
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_trip public.trips;
begin
  if not public.has_permission('operation') then raise exception 'FORBIDDEN'; end if;
  if p_reason is null or length(trim(p_reason)) < 3 then raise exception 'REASON_REQUIRED'; end if;
  select * into v_trip from public.trips
   where id = p_trip and company_id = public.current_company_id() for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if v_trip.status <> 'scheduled' then raise exception 'INVALID_STATE: el viaje no está programado'; end if;
  if v_trip.vehicle_id is null then raise exception 'NO_VEHICLE: el viaje no tiene vehículo asignado'; end if;

  perform set_config('app.trip_rpc', 'on', true);
  update public.trips
     set status = 'in_progress', started_at = now(), started_manually = true, start_reason = trim(p_reason)
   where id = p_trip returning * into v_trip;
  return v_trip;
end $function$;

CREATE OR REPLACE FUNCTION public.save_service(p_service uuid, p_code text, p_active boolean, p_departures jsonb, p_stops jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_company  uuid := public.current_company_id();
  v_id       uuid;
  v_routes   uuid[];
  v_expected int;
  v_prev     int;
  v_keep     uuid[];
  v_dep      jsonb;
  v_dep_id   uuid;
  v_old      public.service_departures;
  v_days     text[];
  r          record;
  rt         uuid;
begin
  if not public.has_permission('services') then raise exception 'FORBIDDEN'; end if;
  if p_code is null or length(trim(p_code)) = 0 then raise exception 'CODE_REQUIRED: falta el codigo del servicio'; end if;
  if p_departures is null or jsonb_typeof(p_departures) <> 'array' or jsonb_array_length(p_departures) = 0 then
    raise exception 'DEPARTURES_REQUIRED: agregue al menos una salida';
  end if;
  if p_stops is null or jsonb_typeof(p_stops) <> 'array' then raise exception 'STOPS_MISMATCH: faltan los tiempos de las paradas'; end if;

  -- validar cada salida
  for v_dep in select * from jsonb_array_elements(p_departures) loop
    if coalesce(v_dep ->> 'time', '') = '' then raise exception 'TIME_REQUIRED: falta la hora de una salida'; end if;
    select coalesce(array_agg(x), '{}') into v_days from jsonb_array_elements_text(coalesce(v_dep -> 'day_types', '[]'::jsonb)) x;
    if cardinality(v_days) = 0 or not (v_days <@ array['weekday','saturday','sunday','holiday']) then
      raise exception 'DAYS_INVALID: elija al menos un tipo de dia en cada salida';
    end if;
    if not exists (select 1 from public.routes where id = (v_dep ->> 'route_id')::uuid and active and company_id = v_company) then
      raise exception 'ROUTE_INVALID: el recorrido no existe, no esta activo o no es de su empresa';
    end if;
  end loop;
  if (select count(*) from jsonb_array_elements(p_departures) e)
     <> (select count(distinct (e ->> 'route_id') || '|' || (e ->> 'time')) from jsonb_array_elements(p_departures) e) then
    raise exception 'DEPARTURE_DUPLICATED: hay dos salidas iguales (mismo sentido y hora)';
  end if;

  select array_agg(distinct (e ->> 'route_id')::uuid) into v_routes from jsonb_array_elements(p_departures) e;

  -- tiempos: exactamente las paradas de los recorridos usados, sin repetir
  select count(*) into v_expected from public.route_stops where route_id = any (v_routes);
  if jsonb_array_length(p_stops) <> v_expected
     or (select count(distinct e ->> 'route_stop_id') from jsonb_array_elements(p_stops) e) <> v_expected
     or exists (select 1 from jsonb_array_elements(p_stops) e
                 where not exists (select 1 from public.route_stops rs
                                    where rs.route_id = any (v_routes) and rs.id::text = e ->> 'route_stop_id')) then
    raise exception 'STOPS_MISMATCH: los tiempos deben cubrir todas las paradas de los recorridos del servicio';
  end if;
  foreach rt in array v_routes loop
    v_prev := 0;
    for r in
      select rs.position, coalesce((e ->> 'minutes_from_start')::int, -1) as m
        from public.route_stops rs
        join jsonb_array_elements(p_stops) e on e ->> 'route_stop_id' = rs.id::text
       where rs.route_id = rt order by rs.position
    loop
      if r.m < 0 then raise exception 'TIMES_INVALID: falta el minuto de la parada %', r.position; end if;
      if r.position = 1 and r.m <> 0 then raise exception 'TIMES_INVALID: la primera parada sale en el minuto 0'; end if;
      if r.m < v_prev then raise exception 'TIMES_INVALID: los minutos no pueden disminuir entre paradas'; end if;
      v_prev := r.m;
    end loop;
  end loop;

  -- servicio
  if p_service is null then
    insert into public.services (company_id, code, active) values (v_company, trim(p_code), coalesce(p_active, true))
    returning id into v_id;
  else
    perform 1 from public.services where id = p_service and company_id = v_company for update;
    if not found then raise exception 'NOT_FOUND'; end if;
    update public.services set code = trim(p_code), active = coalesce(p_active, active) where id = p_service;
    v_id := p_service;
  end if;
  perform set_config('app.service_rpc', 'on', true);

  -- salidas: actualizar las que vienen con id, crear las nuevas, quitar las que no vienen
  v_keep := '{}';
  for v_dep in select * from jsonb_array_elements(p_departures) loop
    select coalesce(array_agg(x), '{}') into v_days from jsonb_array_elements_text(v_dep -> 'day_types') x;
    v_dep_id := nullif(v_dep ->> 'id', '')::uuid;
    if v_dep_id is null then
      insert into public.service_departures (service_id, company_id, route_id, departure_time, next_day, day_types, active)
      values (v_id, v_company, (v_dep ->> 'route_id')::uuid, (v_dep ->> 'time')::time, coalesce((v_dep ->> 'next_day')::boolean, false), v_days, coalesce((v_dep ->> 'active')::boolean, true))
      returning id into v_dep_id;
    else
      select * into v_old from public.service_departures where id = v_dep_id and service_id = v_id and company_id = v_company for update;
      if not found then raise exception 'NOT_FOUND'; end if;
      if v_old.route_id <> (v_dep ->> 'route_id')::uuid and exists (select 1 from public.trips where departure_id = v_dep_id) then
        raise exception 'ROUTE_LOCKED: la salida ya tiene viajes; cree una nueva para cambiar de sentido';
      end if;
      update public.service_departures
         set route_id = (v_dep ->> 'route_id')::uuid, departure_time = (v_dep ->> 'time')::time,
             next_day = coalesce((v_dep ->> 'next_day')::boolean, false),
             day_types = v_days, active = coalesce((v_dep ->> 'active')::boolean, true)
       where id = v_dep_id;
      -- los viajes todavia sin iniciar acompañan el cambio de horario o de dia
      update public.trips t
         set scheduled_departure = public.departure_ts(t.service_date, (v_dep ->> 'time')::time, coalesce((v_dep ->> 'next_day')::boolean, false))
       where t.departure_id = v_dep_id and t.status = 'scheduled'
         and (v_old.departure_time <> (v_dep ->> 'time')::time or v_old.next_day <> coalesce((v_dep ->> 'next_day')::boolean, false));
    end if;
    v_keep := v_keep || v_dep_id;
  end loop;
  if exists (select 1 from public.service_departures d
              where d.service_id = v_id and d.id <> all (v_keep)
                and exists (select 1 from public.trips t where t.departure_id = d.id)) then
    raise exception 'DEPARTURE_HAS_TRIPS: una salida con viajes no se puede quitar; pausela';
  end if;
  delete from public.service_departures where service_id = v_id and id <> all (v_keep);

  delete from public.service_stops where service_id = v_id;
  insert into public.service_stops (service_id, route_stop_id, company_id, minutes_from_start, dwell_minutes)
  select v_id, (e ->> 'route_stop_id')::uuid, v_company,
         (e ->> 'minutes_from_start')::int, coalesce((e ->> 'dwell_minutes')::int, 0)
  from jsonb_array_elements(p_stops) e;
  return v_id;
end $function$;

CREATE OR REPLACE FUNCTION public.save_layout(p_layout uuid, p_name text, p_floors jsonb, p_cells jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_company uuid := public.current_company_id();
  v_src     public.seat_layouts;
  v_id      uuid;
begin
  if not public.has_permission('fleet') then raise exception 'FORBIDDEN'; end if;
  if p_name is null or length(trim(p_name)) = 0 then raise exception 'NAME_REQUIRED: falta el nombre de la disposición'; end if;
  if jsonb_typeof(p_floors) <> 'array' or jsonb_array_length(p_floors) not between 1 and 2 then
    raise exception 'INVALID_FLOORS';
  end if;
  if jsonb_typeof(p_cells) <> 'array' then raise exception 'INVALID_CELLS'; end if;

  if p_layout is null then
    insert into public.seat_layouts (company_id, name) values (v_company, trim(p_name)) returning id into v_id;
  else
    select * into v_src from public.seat_layouts where id = p_layout and company_id = v_company for update;
    if not found then raise exception 'NOT_FOUND'; end if;
    if v_src.locked_at is not null then
      insert into public.seat_layouts (company_id, group_id, version, name, is_template)
      values (v_company, v_src.group_id,
              (select max(version) + 1 from public.seat_layouts where group_id = v_src.group_id),
              trim(p_name), v_src.is_template)
      returning id into v_id;
    else
      v_id := v_src.id;
      update public.seat_layouts set name = trim(p_name) where id = v_id;
      delete from public.layout_cells where layout_id = v_id;
      delete from public.layout_floors where layout_id = v_id;
    end if;
  end if;

  insert into public.layout_floors (layout_id, company_id, floor, rows, cols)
  select v_id, v_company, f.floor, f.rows, f.cols
  from jsonb_to_recordset(p_floors) as f(floor int, rows int, cols int);

  insert into public.layout_cells (layout_id, company_id, floor, row_idx, col_idx, kind, label, accessible, blocked, unusable, seat_class)
  select v_id, v_company, c.floor, c.row_idx, c.col_idx, c.kind::public.cell_kind,
         nullif(trim(c.label), ''), coalesce(c.accessible, false), coalesce(c.blocked, false),
         coalesce(c.unusable, false),
         case when c.kind = 'seat' then coalesce(nullif(trim(c.seat_class), ''), 'Común') else 'Común' end
  from jsonb_to_recordset(p_cells) as c(floor int, row_idx int, col_idx int, kind text, label text,
                                        accessible boolean, blocked boolean, unusable boolean, seat_class text);
  return v_id;
end $function$;

CREATE OR REPLACE FUNCTION public.delete_seat_layout(p_layout uuid, p_replacement uuid DEFAULT NULL::uuid, p_create_copy boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_company uuid := public.current_company_id();
  v_source public.seat_layouts;
  v_target public.seat_layouts;
  v_replacement uuid := p_replacement;
  v_assigned int;
  v_reassigned int := 0;
  v_has_history boolean;
begin
  if not public.has_permission('fleet') then raise exception 'FORBIDDEN'; end if;

  select * into v_source
    from public.seat_layouts
   where id = p_layout and company_id = v_company
   for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if p_create_copy and p_replacement is not null then
    raise exception 'REPLACEMENT_INVALID: elija una disposición existente o cree una copia';
  end if;

  select count(*) into v_assigned
    from public.vehicles
   where company_id = v_company and layout_id = p_layout;

  if v_assigned > 0 then
    if p_create_copy then
      insert into public.seat_layouts (company_id, group_id, version, name, is_template)
      values (
        v_company, v_source.group_id,
        (select max(version) + 1 from public.seat_layouts where group_id = v_source.group_id),
        v_source.name || ' (copia)', v_source.is_template
      )
      returning id into v_replacement;

      insert into public.layout_floors (layout_id, company_id, floor, rows, cols)
      select v_replacement, company_id, floor, rows, cols
        from public.layout_floors where layout_id = p_layout;

      insert into public.layout_cells (
        layout_id, company_id, floor, row_idx, col_idx, kind, label,
        accessible, blocked, unusable, seat_class
      )
      select v_replacement, company_id, floor, row_idx, col_idx, kind, label,
             accessible, blocked, unusable, seat_class
        from public.layout_cells where layout_id = p_layout;
    elsif p_replacement is null then
      raise exception 'REPLACEMENT_REQUIRED: reasigne las unidades antes de eliminar';
    else
      select * into v_target
        from public.seat_layouts
       where id = p_replacement and company_id = v_company and id <> p_layout;
      if not found then raise exception 'REPLACEMENT_INVALID: la disposición nueva no pertenece a esta empresa'; end if;
    end if;

    if not exists (
      select 1 from public.seat_layout_capacity
       where layout_id = v_replacement and seats > 0
    ) then
      raise exception 'REPLACEMENT_EMPTY: la disposición nueva no tiene asientos utilizables';
    end if;

    update public.vehicles
       set layout_id = v_replacement
     where company_id = v_company and layout_id = p_layout;
    get diagnostics v_reassigned = row_count;
  elsif p_replacement is not null or p_create_copy then
    raise exception 'NO_ASSIGNED_VEHICLES: no hace falta una disposición de reemplazo';
  end if;

  v_has_history := v_source.locked_at is not null
    or exists (select 1 from public.trips where layout_id = p_layout);

  if v_has_history then
    if v_reassigned = 0 then
      raise exception 'LAYOUT_USED_BY_TRIPS: la disposición se conserva porque hay viajes históricos asociados';
    end if;
    return jsonb_build_object(
      'deleted', false,
      'replacement_id', v_replacement,
      'reassigned_vehicles', v_reassigned,
      'retained_for_history', true
    );
  end if;

  delete from public.seat_layouts
   where id = p_layout and company_id = v_company;

  return jsonb_build_object(
    'deleted', true,
    'replacement_id', v_replacement,
    'reassigned_vehicles', v_reassigned,
    'retained_for_history', false
  );
end $function$;

CREATE OR REPLACE FUNCTION public.delete_service(p_service uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_company uuid := public.current_company_id();
  v_service public.services;
  v_trips bigint;
  v_departures bigint;
begin
  if not public.has_permission('services') then raise exception 'FORBIDDEN'; end if;

  select * into v_service
    from public.services
   where id = p_service and company_id = v_company
   for update;
  if not found then raise exception 'NOT_FOUND'; end if;

  select count(*) into v_trips
    from public.trips
   where service_id = p_service;
  if v_trips > 0 then
    raise exception 'SERVICE_HAS_TRIPS: No se puede eliminar: el servicio tiene % viaje(s) asociado(s).', v_trips;
  end if;

  select count(*) into v_departures
    from public.service_departures
   where service_id = p_service and company_id = v_company;

  delete from public.services
   where id = p_service and company_id = v_company;

  return jsonb_build_object(
    'deleted', true,
    'deleted_departures', v_departures
  );
end $function$;

CREATE OR REPLACE FUNCTION public.save_clock_settings(p_mode text, p_photo_days integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.has_permission('fleet') then raise exception 'FORBIDDEN'; end if;
  if p_mode not in ('block', 'review') then raise exception 'INVALID_MODE: elegí bloquear o registrar para revisión'; end if;
  if p_photo_days not between 7 and 365 then raise exception 'INVALID_DAYS: los días de conservación van de 7 a 365'; end if;
  update public.companies set clock_out_of_zone = p_mode, clock_photo_days = p_photo_days where id = public.current_company_id();
end $function$;

CREATE OR REPLACE FUNCTION public.save_service_web_departures(p_service uuid, p_route uuid, p_stop_ids uuid[] DEFAULT '{}'::uuid[])
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_company uuid := public.current_company_id();
  v_selected uuid[] := coalesce(p_stop_ids, '{}'::uuid[]);
begin
  if not public.has_permission('services') then raise exception 'FORBIDDEN'; end if;
  if not exists (select 1 from public.services where id = p_service and company_id = v_company)
     or not exists (select 1 from public.service_departures where service_id = p_service and route_id = p_route and company_id = v_company) then
    raise exception 'SERVICE_ROUTE_INVALID';
  end if;
  if exists (
    select 1 from unnest(v_selected) selected(stop_id)
     where not exists (
       select 1 from public.route_stops chosen
        where chosen.id = selected.stop_id and chosen.route_id = p_route
          and chosen.position > (select min(first_stop.position) from public.route_stops first_stop where first_stop.route_id = p_route)
          and chosen.position < (select max(last_stop.position) from public.route_stops last_stop where last_stop.route_id = p_route)
          and exists (select 1 from public.service_stops ss where ss.service_id = p_service and ss.route_stop_id = chosen.id)
     )
  ) then raise exception 'INTERMEDIATE_STOP_INVALID'; end if;

  update public.service_stops ss
     set publish_from_web = ss.route_stop_id = any(v_selected)
    from public.route_stops stop
   where ss.service_id = p_service and stop.id = ss.route_stop_id and stop.route_id = p_route
     and stop.position > (select min(first_stop.position) from public.route_stops first_stop where first_stop.route_id = p_route)
     and stop.position < (select max(last_stop.position) from public.route_stops last_stop where last_stop.route_id = p_route);
end
$function$;

CREATE OR REPLACE FUNCTION public.publish_trips(p_date date)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_n int;
begin
  if not public.has_permission('operation') then raise exception 'FORBIDDEN'; end if;
  update public.trips set published_at = now()
   where company_id = public.current_company_id() and service_date = p_date
     and published_at is null and status = 'scheduled';
  get diagnostics v_n = row_count;
  return v_n;
end $function$;

CREATE OR REPLACE FUNCTION public.set_legajo(p_profile uuid, p_legajo text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_target public.profiles;
begin
  select * into v_target from public.profiles where id = p_profile;
  if not found then raise exception 'NOT_FOUND'; end if;
  if not (public.is_platform_admin()
          or (public.has_permission('fleet') and v_target.company_id = public.current_company_id())) then
    raise exception 'FORBIDDEN';
  end if;
  begin
    update public.profiles set legajo = nullif(trim(p_legajo), '') where id = p_profile;
  exception when unique_violation then
    raise exception 'LEGAJO_DUPLICATE: Ese legajo ya lo tiene otra persona.';
  end;
end $function$;

CREATE OR REPLACE FUNCTION public.set_service_layout(p_service uuid, p_layout uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_company uuid := public.current_company_id();
begin
  if not public.has_permission('services') then raise exception 'FORBIDDEN'; end if;
  if not exists (select 1 from public.services where id = p_service and company_id = v_company and deleted_at is null) then
    raise exception 'NOT_FOUND';
  end if;
  if p_layout is not null and not exists (select 1 from public.seat_layouts where id = p_layout and company_id = v_company) then
    raise exception 'LAYOUT_INVALID: la disposición no pertenece a la empresa';
  end if;
  update public.services set layout_id = p_layout where id = p_service;
end $function$;

CREATE OR REPLACE FUNCTION public.remove_service(p_service uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_company uuid := public.current_company_id();
  v_service public.services;
begin
  if not public.has_permission('services') then raise exception 'FORBIDDEN'; end if;
  select * into v_service from public.services
   where id = p_service and company_id = v_company and deleted_at is null for update;
  if not found then raise exception 'NOT_FOUND'; end if;

  if not exists (select 1 from public.trips where service_id = p_service) then
    delete from public.services where id = p_service;
    return jsonb_build_object('deleted', true, 'kept_history', false);
  end if;

  if exists (select 1 from public.trips where service_id = p_service and status = 'in_progress') then
    raise exception 'SERVICE_IN_PROGRESS: El servicio tiene un viaje en curso.';
  end if;
  if exists (select 1 from public.sale_tickets k join public.trips t on t.id = k.trip_id
              where t.service_id = p_service and t.status = 'scheduled'
                and t.service_date >= current_date and k.status = 'valid') then
    raise exception 'SERVICE_HAS_SALES: Hay pasajes vendidos para viajes futuros de este servicio. Cancelá esos viajes antes de eliminarlo.';
  end if;

  update public.trips set status = 'cancelled'
   where service_id = p_service and status = 'scheduled' and service_date >= current_date;
  -- libera el número para poder reutilizarlo
  update public.services
     set deleted_at = now(), active = false,
         code = code || ' (eliminado ' || left(id::text, 4) || ')'
   where id = p_service;
  update public.service_departures set active = false where service_id = p_service;
  return jsonb_build_object('deleted', true, 'kept_history', true);
end $function$;

CREATE OR REPLACE FUNCTION public.send_driver_message(p_body text, p_level text DEFAULT 'info'::text, p_trip uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_company uuid := public.current_company_id();
  v_id uuid;
begin
  if not public.has_permission('operation') then raise exception 'FORBIDDEN'; end if;
  if not public.company_feature_enabled(v_company, 'gps') then
    raise exception 'FEATURE_BLOCKED: Esta empresa no tiene habilitado el seguimiento GPS.';
  end if;
  if p_level not in ('info','important','urgent') then raise exception 'LEVEL_INVALID'; end if;
  if p_body is null or length(trim(p_body)) = 0 then raise exception 'BODY_REQUIRED: Escribí el mensaje.'; end if;
  if p_trip is not null and not exists (select 1 from public.trips where id = p_trip and company_id = v_company) then
    raise exception 'NOT_FOUND';
  end if;
  insert into public.driver_messages (company_id, trip_id, level, body, created_by)
  values (v_company, p_trip, p_level, trim(p_body), auth.uid()) returning id into v_id;
  return v_id;
end $function$;

CREATE OR REPLACE FUNCTION public.resolve_incident(p_incident uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.has_permission('operation') then raise exception 'FORBIDDEN'; end if;
  update public.incidents set resolved_at = now(), resolved_by = auth.uid()
   where id = p_incident and company_id = public.current_company_id() and resolved_at is null;
  if not found then raise exception 'NOT_FOUND'; end if;
end $function$;

CREATE OR REPLACE FUNCTION public.admin_end_trip(p_trip uuid, p_ended_at timestamp with time zone, p_reason text)
 RETURNS trips
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_trip public.trips;
  v_end  timestamptz;
begin
  if not public.has_permission('operation') then raise exception 'FORBIDDEN'; end if;
  if p_reason is null or length(trim(p_reason)) < 3 then raise exception 'REASON_REQUIRED: escribí el motivo'; end if;
  select * into v_trip from public.trips
   where id = p_trip and company_id = public.current_company_id() for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if v_trip.status <> 'in_progress' then raise exception 'INVALID_STATE: el viaje no está en curso'; end if;
  v_end := coalesce(p_ended_at, now());
  if v_end > now() + interval '1 minute' then raise exception 'END_IN_FUTURE: la hora de fin no puede ser futura'; end if;
  if v_end < v_trip.started_at then raise exception 'END_BEFORE_START: la hora de fin es anterior al inicio'; end if;

  perform set_config('app.trip_rpc', 'on', true);
  update public.trips
     set status = 'completed', ended_at = v_end, ended_manually = true, end_reason = trim(p_reason)
   where id = p_trip returning * into v_trip;
  return v_trip;
end $function$;

CREATE OR REPLACE FUNCTION public.admin_set_trip_layout(p_trip uuid, p_layout uuid)
 RETURNS trips
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_company uuid := public.current_company_id();
  v_trip    public.trips;
  v_vehicle public.vehicles;
begin
  if not public.has_permission('operation') then raise exception 'FORBIDDEN'; end if;
  select * into v_trip from public.trips where id = p_trip and company_id = v_company for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if v_trip.status <> 'scheduled' then raise exception 'INVALID_STATE: solo se cambia en viajes programados'; end if;
  if not exists (select 1 from public.seat_layouts where id = p_layout and company_id = v_company) then
    raise exception 'LAYOUT_INVALID: la disposición no pertenece a la empresa';
  end if;
  if exists (select 1 from public.sale_tickets k where k.trip_id = p_trip) then
    raise exception 'TRIP_HAS_SALES: el viaje ya tiene pasajes; no se puede cambiar la disposición';
  end if;
  update public.trips set layout_id = p_layout where id = p_trip returning * into v_trip;
  -- la unidad asignada deja de servir si tiene otra disposición
  select * into v_vehicle from public.vehicles where id = v_trip.vehicle_id;
  if found and public._layout_group(v_vehicle.layout_id) is distinct from public._layout_group(p_layout) then
    update public.trips set vehicle_id = null where id = p_trip returning * into v_trip;
  end if;
  return v_trip;
end $function$;

CREATE OR REPLACE FUNCTION public.trip_expected_arrival(p_trip uuid)
 RETURNS timestamp with time zone
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_arrival timestamptz;
begin
  if not public.has_permission('operation') then raise exception 'FORBIDDEN'; end if;
  select t.scheduled_departure + make_interval(mins => coalesce(max(ss.minutes_from_start), 0))
    into v_arrival
    from public.trips t
    join public.service_departures d on d.id = t.departure_id
    left join public.route_stops rs on rs.route_id = d.route_id
    left join public.service_stops ss on ss.route_stop_id = rs.id and ss.service_id = t.service_id
   where t.id = p_trip and t.company_id = public.current_company_id()
   group by t.scheduled_departure;
  return v_arrival;
end $function$;

CREATE OR REPLACE FUNCTION public.review_punch(p_punch uuid, p_decision text, p_note text)
 RETURNS punch_reviews
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_row public.punch_reviews;
begin
  if not public.has_permission('fleet') then raise exception 'FORBIDDEN'; end if;
  if p_decision not in ('approved', 'rejected') then raise exception 'INVALID_DECISION: decisión inválida'; end if;
  if not exists (select 1 from public.shift_punches where id = p_punch and company_id = public.current_company_id()) then
    raise exception 'NOT_FOUND';
  end if;
  insert into public.punch_reviews (company_id, punch_id, reviewer_id, decision, note)
  values (public.current_company_id(), p_punch, auth.uid(), p_decision, nullif(btrim(p_note), ''))
  returning * into v_row;
  return v_row;
end $function$;

CREATE OR REPLACE FUNCTION public.remove_driver(p_driver uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare
  v_company uuid := public.current_company_id();
  v_driver  public.profiles;
  v_orphans int;
begin
  if not public.has_permission('fleet') then raise exception 'FORBIDDEN'; end if;
  select * into v_driver from public.profiles
   where id = p_driver and company_id = v_company and role = 'driver' and deleted_at is null for update;
  if not found then raise exception 'NOT_FOUND'; end if;

  -- el viaje en curso necesita el RPC autorizado para cambiar de conductor
  perform set_config('app.trip_rpc', 'on', true);
  update public.trips set driver_id = null
   where driver_id = p_driver and status in ('scheduled', 'in_progress');
  get diagnostics v_orphans = row_count;
  perform set_config('app.trip_rpc', 'off', true);

  update public.shifts set ended_at = now() where driver_id = p_driver and ended_at is null;

  begin
    delete from public.profiles where id = p_driver;
    delete from auth.users where id = p_driver;
    return jsonb_build_object('deleted', true, 'kept_history', false, 'trips_without_driver', v_orphans);
  exception when foreign_key_violation then
    update public.profiles set active = false, deleted_at = now() where id = p_driver;
    update auth.users
       set email = 'eliminado-' || p_driver::text || '@eliminado.invalid',
           banned_until = 'infinity'
     where id = p_driver;
    return jsonb_build_object('deleted', true, 'kept_history', true, 'trips_without_driver', v_orphans);
  end;
end $function$;

CREATE OR REPLACE FUNCTION public.save_fare_band(p_id uuid, p_name text, p_color text)
 RETURNS fare_bands
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_row public.fare_bands; v_company uuid := public.current_company_id();
begin
  if not public.has_permission('fares') then raise exception 'FORBIDDEN'; end if;
  if length(btrim(coalesce(p_name, ''))) < 1 or length(btrim(p_name)) > 40 then raise exception 'BAND_INVALID: poné un nombre de hasta 40 letras'; end if;
  if exists (select 1 from public.fare_bands where company_id = v_company and lower(btrim(name)) = lower(btrim(p_name)) and id is distinct from p_id) then
    raise exception 'BAND_DUPLICATE: ya hay una franja con ese nombre';
  end if;
  if p_id is null then
    insert into public.fare_bands (company_id, code, name, color, sort)
    values (v_company, public._fare_slug(p_name, v_company), btrim(p_name), coalesce(p_color, '#0f5b8a'),
            coalesce((select max(sort) from public.fare_bands where company_id = v_company), 0) + 1)
    returning * into v_row;
  else
    update public.fare_bands set name = btrim(p_name), color = coalesce(p_color, color)
     where id = p_id and company_id = v_company returning * into v_row;
    if not found then raise exception 'NOT_FOUND'; end if;
  end if;
  return v_row;
end $function$;

CREATE OR REPLACE FUNCTION public.publish_trips_range(p_from date, p_to date)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_n int;
begin
  if not public.has_permission('operation') then raise exception 'FORBIDDEN'; end if;
  if p_to < p_from or p_to - p_from > 60 then raise exception 'RANGE_INVALID: rango invalido'; end if;
  update public.trips set published_at = now()
   where company_id = public.current_company_id() and service_date between p_from and p_to
     and published_at is null and status = 'scheduled';
  get diagnostics v_n = row_count;
  return v_n;
end $function$;

CREATE OR REPLACE FUNCTION public.publish_all_trips()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_n int;
begin
  if not public.has_permission('operation') then raise exception 'FORBIDDEN'; end if;
  update public.trips set published_at = now()
   where company_id = public.current_company_id() and published_at is null and status = 'scheduled'
     and service_date >= (now() at time zone 'America/Argentina/Buenos_Aires')::date;
  get diagnostics v_n = row_count;
  return v_n;
end $function$;

CREATE OR REPLACE FUNCTION public._save_ticket_price_impl(p_route uuid, p_from_pos integer, p_to_pos integer, p_price numeric, p_seat_class text, p_day_type text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_company uuid := public.current_company_id();
  v_id uuid;
begin
  if not public.has_permission('fares') then raise exception 'FORBIDDEN'; end if;
  if p_route is null or p_from_pos < 1 or p_to_pos <= p_from_pos or p_price < 0 or p_day_type is null or not exists (select 1 from public.fare_bands fb where fb.company_id = public.current_company_id() and fb.code = p_day_type) then
    raise exception 'PRICE_INVALID: revisá el tramo y el precio';
  end if;
  if not exists (
    select 1 from public.service_departures departure
     where departure.route_id = p_route and departure.company_id = v_company
       and exists (select 1 from public.route_stops stop where stop.route_id = p_route and stop.position = p_from_pos)
       and exists (select 1 from public.route_stops stop where stop.route_id = p_route and stop.position = p_to_pos)
  ) then raise exception 'ROUTE_INVALID: el tramo no pertenece a un recorrido de tu empresa'; end if;

  perform 1 from public.companies where id = v_company for update;
  select price.id into v_id
    from public.ticket_prices price
   where price.company_id = v_company and price.route_id = p_route
     and price.from_pos = p_from_pos and price.to_pos = p_to_pos
     and public.normalize_seat_class(price.seat_class)
       is not distinct from public.normalize_seat_class(p_seat_class)
     and price.day_type = p_day_type
   order by price.created_at desc
   limit 1 for update;
  if p_price is null then
    -- sin precio: ese tipo de día no se vende en el tramo
    update public.ticket_prices set active = false where id = v_id;
    return v_id;
  end if;
  if v_id is null then
    insert into public.ticket_prices (company_id, route_id, from_pos, to_pos, price, seat_class, day_type)
    values (v_company, p_route, p_from_pos, p_to_pos, p_price, nullif(trim(p_seat_class), ''), p_day_type)
    returning id into v_id;
  else
    update public.ticket_prices set price = p_price, active = true where id = v_id;
  end if;
  return v_id;
end
$function$;

CREATE OR REPLACE FUNCTION public.apply_price_to_all(p_route uuid, p_price numeric, p_seat_class text DEFAULT NULL::text, p_day_types text[] DEFAULT ARRAY['weekday'::text, 'saturday'::text, 'sunday'::text, 'holiday'::text])
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_pair record;
  v_day text;
  v_n int := 0;
begin
  if not public.has_permission('fares') then raise exception 'FORBIDDEN'; end if;
  if p_route is null or p_price is null or p_price < 0 then raise exception 'PRICE_INVALID: revisá el precio'; end if;
  if p_day_types is null or cardinality(p_day_types) = 0 then raise exception 'PRICE_INVALID: elegí al menos un tipo de día'; end if;
  for v_pair in
    select f.position as from_pos, t.position as to_pos
      from public.route_stops f
      join public.route_stops t on t.route_id = f.route_id and t.position > f.position
     where f.route_id = p_route
       and coalesce(f.place_id::text, f.id::text) <> coalesce(t.place_id::text, t.id::text)
     order by f.position, t.position
  loop
    foreach v_day in array p_day_types loop
      perform public.save_ticket_price(p_route, v_pair.from_pos, v_pair.to_pos, p_price, p_seat_class, v_day);
    end loop;
    v_n := v_n + 1;
  end loop;
  if v_n = 0 then raise exception 'ROUTE_INVALID: el recorrido no tiene tramos entre localidades distintas'; end if;
  return v_n;
end $function$;

CREATE OR REPLACE FUNCTION public.pass_fare_pairs()
 RETURNS TABLE(place_a uuid, place_b uuid, place_a_name text, place_b_name text, seat_class text, base_price numeric, day_type text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.has_permission('fares') then raise exception 'FORBIDDEN'; end if;
  return query
    select least(fs.place_id::text, ts.place_id::text)::uuid, greatest(fs.place_id::text, ts.place_id::text)::uuid,
           (select name from public.places where id = least(fs.place_id::text, ts.place_id::text)::uuid),
           (select name from public.places where id = greatest(fs.place_id::text, ts.place_id::text)::uuid),
           tp.seat_class, max(tp.price)::numeric, tp.day_type
      from public.ticket_prices tp
      join public.route_stops fs on fs.route_id = tp.route_id and fs.position = tp.from_pos
      join public.route_stops ts on ts.route_id = tp.route_id and ts.position = tp.to_pos
     where tp.company_id = public.current_company_id() and tp.active
       and fs.place_id is not null and ts.place_id is not null and fs.place_id <> ts.place_id
     group by 1, 2, 3, 4, tp.seat_class, tp.day_type
     order by 3, 4, tp.seat_class nulls first, tp.day_type;
end $function$;

CREATE OR REPLACE FUNCTION public.generate_trips_preview(p_date date, p_day_type text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_type text := coalesce(p_day_type, public.company_day_type(public.current_company_id(), p_date));
begin
  if not public.has_permission('operation') then raise exception 'FORBIDDEN'; end if;
  return jsonb_build_object(
    'other_type', (select count(*) from public._trips_other_type(p_date, v_type, public.current_company_id())),
    'blocked', (select count(*) from public._trips_other_type(p_date, v_type, public.current_company_id()) where not replaceable),
    'types', coalesce((select jsonb_agg(distinct day_type) from public._trips_other_type(p_date, v_type, public.current_company_id())), '[]'::jsonb));
end $function$;

CREATE OR REPLACE FUNCTION public.generate_trips(p_date date, p_day_type text DEFAULT NULL::text, p_replace boolean DEFAULT false)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_company uuid := public.current_company_id();
  v_type text := coalesce(p_day_type, public.company_day_type(public.current_company_id(), p_date));
  r jsonb;
begin
  if not public.has_permission('operation') then raise exception 'FORBIDDEN'; end if;
  if v_type not in ('weekday','saturday','sunday','holiday') then raise exception 'DAY_TYPE_INVALID: tipo de dia invalido'; end if;
  r := public._generate_day(v_company, p_date, v_type, p_replace);
  if r->>'status' = 'blocked' then
    raise exception 'TRIPS_BLOCKED: hay % viajes de otro tipo de dia con ventas, conductor o ya iniciados; no se pueden reemplazar', r->>'blocked';
  elsif r->>'status' = 'replace_required' then
    raise exception 'REPLACE_REQUIRED: el dia ya tiene % viajes de otro tipo de dia', r->>'other_type';
  end if;
  return (r->>'created')::int;
end $function$;

CREATE OR REPLACE FUNCTION public.day_types_for_range(p_from date, p_days integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.has_permission('operation') then raise exception 'FORBIDDEN'; end if;
  if p_days < 1 or p_days > 60 then raise exception 'RANGE_INVALID: se pueden generar entre 1 y 60 dias'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('date', x::date, 'day_type', public.company_day_type(public.current_company_id(), x::date),
                      'holiday', (select h.name from public.company_holidays h where h.company_id = public.current_company_id() and h.holiday_date = x::date)) order by x)
                     from generate_series(p_from, p_from + (p_days - 1), interval '1 day') x), '[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION public.generate_trips_range_preview(p_dates date[], p_types text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.has_permission('operation') then raise exception 'FORBIDDEN'; end if;
  if coalesce(array_length(p_dates, 1), 0) <> coalesce(array_length(p_types, 1), 0) or coalesce(array_length(p_dates, 1), 0) > 60 then
    raise exception 'RANGE_INVALID: rango invalido';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('date', p_dates[i], 'day_type', p_types[i],
      'other_type', (select count(*) from public._trips_other_type(p_dates[i], p_types[i], public.current_company_id())),
      'blocked', (select count(*) from public._trips_other_type(p_dates[i], p_types[i], public.current_company_id()) where not replaceable)) order by i)
    from generate_series(1, coalesce(array_length(p_dates, 1), 0)) i), '[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION public.generate_trips_range(p_dates date[], p_types text[], p_replace boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_company uuid := public.current_company_id();
  v_out jsonb := '[]'::jsonb;
  i int; r jsonb;
begin
  if not public.has_permission('operation') then raise exception 'FORBIDDEN'; end if;
  if coalesce(array_length(p_dates, 1), 0) < 1 or array_length(p_dates, 1) > 60 or array_length(p_dates, 1) <> coalesce(array_length(p_types, 1), 0) then
    raise exception 'RANGE_INVALID: se pueden generar entre 1 y 60 dias';
  end if;
  for i in 1 .. array_length(p_dates, 1) loop
    if p_types[i] not in ('weekday','saturday','sunday','holiday') then raise exception 'DAY_TYPE_INVALID: tipo de dia invalido'; end if;
    r := public._generate_day(v_company, p_dates[i], p_types[i], p_replace);
    v_out := v_out || jsonb_build_array(r || jsonb_build_object('date', p_dates[i], 'day_type', p_types[i]));
  end loop;
  return v_out;
end $function$;

CREATE OR REPLACE FUNCTION public.save_fare_exception(p_date date, p_from_hour integer, p_to_hour integer, p_band uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_company uuid := public.current_company_id(); v_id uuid;
begin
  if not public.has_permission('fares') then raise exception 'FORBIDDEN'; end if;
  if p_date is null or p_from_hour is null or p_to_hour is null or p_from_hour < 0 or p_to_hour > 24 or p_from_hour >= p_to_hour then
    raise exception 'EXCEPTION_INVALID: revisá la fecha y el rango de horas';
  end if;
  if not exists (select 1 from public.fare_bands where id = p_band and company_id = v_company) then raise exception 'NOT_FOUND'; end if;
  insert into public.fare_band_exceptions (company_id, on_date, from_hour, to_hour, band_id)
  values (v_company, p_date, p_from_hour, p_to_hour, p_band) returning id into v_id;
  return v_id;
end $function$;

CREATE OR REPLACE FUNCTION public.delete_fare_band(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_band public.fare_bands; v_company uuid := public.current_company_id();
begin
  if not public.has_permission('fares') then raise exception 'FORBIDDEN'; end if;
  select * into v_band from public.fare_bands where id = p_id and company_id = v_company;
  if not found then raise exception 'NOT_FOUND'; end if;
  if v_band.is_default then raise exception 'BAND_IN_USE: las franjas iniciales no se pueden quitar, solo renombrar'; end if;
  if exists (select 1 from public.fare_band_weekly where band_id = p_id)
     or exists (select 1 from public.fare_band_exceptions where band_id = p_id)
     or exists (select 1 from public.ticket_prices where company_id = v_company and day_type = v_band.code)
     or exists (select 1 from public.pass_products where company_id = v_company and v_band.code = any (day_types))
     or exists (select 1 from public.passes where company_id = v_company and v_band.code = any (day_types))
     or exists (select 1 from public.trips where company_id = v_company and fare_band = v_band.code) then
    raise exception 'BAND_IN_USE: la franja se usa en la semana base, excepciones, tarifas, abonos o viajes; sacala de ahí primero';
  end if;
  delete from public.fare_bands where id = p_id;
end $function$;

CREATE OR REPLACE FUNCTION public.delete_fare_exception(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.has_permission('fares') then raise exception 'FORBIDDEN'; end if;
  delete from public.fare_band_exceptions where id = p_id and company_id = public.current_company_id();
end $function$;

CREATE OR REPLACE FUNCTION public.save_fare_week(p_grid jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_company uuid := public.current_company_id(); d int; h int; v_code text; v_id uuid;
begin
  if not public.has_permission('fares') then raise exception 'FORBIDDEN'; end if;
  if jsonb_typeof(p_grid) <> 'array' or jsonb_array_length(p_grid) <> 7 then raise exception 'GRID_INVALID: la semana tiene que tener 7 días'; end if;
  for d in 1..7 loop
    if jsonb_typeof(p_grid -> (d - 1)) <> 'array' or jsonb_array_length(p_grid -> (d - 1)) <> 24 then
      raise exception 'GRID_INVALID: cada día tiene que tener 24 horas';
    end if;
    for h in 0..23 loop
      v_code := p_grid -> (d - 1) ->> h;
      select id into v_id from public.fare_bands where company_id = v_company and code = v_code;
      if v_id is null then raise exception 'GRID_INVALID: franja inexistente (%)', v_code; end if;
      insert into public.fare_band_weekly (company_id, dow, hour, band_id) values (v_company, d, h, v_id)
      on conflict (company_id, dow, hour) do update set band_id = excluded.band_id;
    end loop;
  end loop;
  perform public._refresh_fare_bands(v_company, null);
end $function$;

-- políticas
alter policy seat_layouts_admin on public.seat_layouts using (((company_id = current_company_id()) AND has_permission('fleet'))) with check (((company_id = current_company_id()) AND has_permission('fleet')));

alter policy ticket_prices_delete on public.ticket_prices using (((company_id = current_company_id()) AND has_permission('fares')));

alter policy layout_floors_admin on public.layout_floors using (((company_id = current_company_id()) AND has_permission('fleet'))) with check (((company_id = current_company_id()) AND has_permission('fleet')));

alter policy layout_cells_admin on public.layout_cells using (((company_id = current_company_id()) AND has_permission('fleet'))) with check (((company_id = current_company_id()) AND has_permission('fleet')));

alter policy vehicles_admin on public.vehicles using (((company_id = current_company_id()) AND has_permission('fleet'))) with check (((company_id = current_company_id()) AND has_permission('fleet')));

alter policy trips_admin on public.trips using (((company_id = current_company_id()) AND has_permission('operation'))) with check (((company_id = current_company_id()) AND has_permission('operation')));

alter policy company_holidays_update on public.company_holidays using (((company_id = current_company_id()) AND has_permission('services'))) with check (((company_id = current_company_id()) AND has_permission('services')));

alter policy company_holidays_delete on public.company_holidays using (((company_id = current_company_id()) AND has_permission('services')));

alter policy services_update on public.services using (((company_id = current_company_id()) AND has_permission('services'))) with check (((company_id = current_company_id()) AND has_permission('services')));

alter policy services_delete on public.services using (((company_id = current_company_id()) AND has_permission('services')));

alter policy company_holidays_insert on public.company_holidays with check (((company_id = current_company_id()) AND has_permission('services')));

alter policy service_departures_update on public.service_departures using (((company_id = current_company_id()) AND has_permission('services'))) with check (((company_id = current_company_id()) AND has_permission('services')));

alter policy route_times_admin on public.route_times using (((company_id = current_company_id()) AND has_permission('services'))) with check (((company_id = current_company_id()) AND has_permission('services')));

alter policy tp_insert on public.ticket_prices with check (((company_id = current_company_id()) AND has_permission('fares')));

alter policy tp_update on public.ticket_prices using (((company_id = current_company_id()) AND has_permission('fares')));

alter policy tp_delete on public.ticket_prices using (((company_id = current_company_id()) AND has_permission('fares')));

alter policy pass_products_insert on public.pass_products with check (((company_id = current_company_id()) AND has_permission('fares')));

alter policy pass_products_update on public.pass_products using (((company_id = current_company_id()) AND has_permission('fares'))) with check (((company_id = current_company_id()) AND has_permission('fares')));

alter policy pass_products_delete on public.pass_products using (((company_id = current_company_id()) AND has_permission('fares')));

alter policy clock_zones_admin on public.clock_zones using (((company_id = current_company_id()) AND has_permission('fleet'))) with check (((company_id = current_company_id()) AND has_permission('fleet')));

alter policy shift_punches_select on public.shift_punches using (((company_id = current_company_id()) AND (has_permission('fleet') OR (driver_id = auth.uid()))));

alter policy punch_reviews_select on public.punch_reviews using (((company_id = current_company_id()) AND has_permission('fleet')));

-- seguimiento GPS (Operación del día)
CREATE OR REPLACE FUNCTION public._admin_live_trips_impl(p_company_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(trip_id uuid, company_id uuid, company_name text, service_code text, service_date date, scheduled_departure timestamp with time zone, started_at timestamp with time zone, route_id uuid, route_name text, route_path jsonb, vehicle_number text, vehicle_plate text, driver_name text, latitude double precision, longitude double precision, accuracy_m real, heading real, location_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_role public.user_role := public.current_user_role();
  v_company uuid := public.current_company_id();
begin
  if (v_role = 'company_admin' or (v_role::text in ('traffic', 'seller', 'support') and public.has_permission('operation'))) then
    if p_company_id is not null and p_company_id is distinct from v_company then raise exception 'FORBIDDEN'; end if;
  elsif not public.has_platform_permission('gps') then
    raise exception 'FORBIDDEN';
  end if;
  return query
  select t.id, t.company_id, c.name, s.code, t.service_date, t.scheduled_departure, t.started_at,
         r.id, r.name, r.path, v.internal_number, v.plate, p.full_name,
         live.latitude, live.longitude, live.accuracy_m, live.heading, live.recorded_at
    from public.trips t
    join public.companies c on c.id = t.company_id
    join public.services s on s.id = t.service_id
    join public.service_departures d on d.id = t.departure_id
    join public.routes r on r.id = d.route_id
    left join public.vehicles v on v.id = t.vehicle_id
    left join public.profiles p on p.id = t.driver_id
    left join public.trip_live_positions live on live.trip_id = t.id
   where t.status = 'in_progress'
     and (((v_role = 'company_admin' or (v_role::text in ('traffic', 'seller', 'support') and public.has_permission('operation'))) and t.company_id = v_company)
       or (v_role in ('platform_admin', 'platform_staff') and (p_company_id is null or t.company_id = p_company_id)))
   order by c.name, s.code, t.scheduled_departure;
end
$function$;

CREATE OR REPLACE FUNCTION public.admin_live_trip_schedule(p_company_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(trip_id uuid, route_stops jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_role public.user_role := public.current_user_role();
  v_company uuid := public.current_company_id();
begin
  if (v_role = 'company_admin' or (v_role::text in ('traffic', 'seller', 'support') and public.has_permission('operation'))) then
    if p_company_id is not null and p_company_id is distinct from v_company then raise exception 'FORBIDDEN'; end if;
  elsif not public.has_platform_permission('gps') then
    raise exception 'FORBIDDEN';
  end if;
  return query
  select t.id,
         coalesce((
           select jsonb_agg(jsonb_build_object(
             'id', rs.id,
             'name', rs.name,
             'lat', rs.lat,
             'lng', rs.lng,
             'minutes_from_start', ss.minutes_from_start,
             'dwell_minutes', coalesce(ss.dwell_minutes, 0)
           ) order by rs.position)
             from public.route_stops rs
             left join public.service_stops ss
               on ss.service_id = t.service_id and ss.route_stop_id = rs.id
            where rs.route_id = d.route_id
         ), '[]'::jsonb)
    from public.trips t
    join public.service_departures d
      on d.id = t.departure_id and d.service_id = t.service_id and d.company_id = t.company_id
   where t.status = 'in_progress'
     and (((v_role = 'company_admin' or (v_role::text in ('traffic', 'seller', 'support') and public.has_permission('operation'))) and t.company_id = v_company)
       or (v_role in ('platform_admin', 'platform_staff') and (p_company_id is null or t.company_id = p_company_id)));
end
$function$;
