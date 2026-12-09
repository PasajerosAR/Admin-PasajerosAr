-- 0084: freno en el servidor para el cambio de sentido.
-- Un viaje que acaba de empezar (menos de 2 minutos) no puede cerrarse solo para pasar al siguiente: así ninguna
-- versión de la app puede encadenar vueltas en cascada. El cambio forzado por el conductor (p_force) no se frena.
create or replace function public.advance_service_trip(p_trip uuid, p_next_departure uuid, p_force boolean default false, p_arrived boolean default false)
returns trips
language plpgsql security definer set search_path to 'public'
as $function$
declare
  v_company uuid := public.current_company_id();
  v_trip public.trips;
  v_next public.trips;
  v_departure public.service_departures;
  v_vehicle public.vehicles;
  v_onboard int;
  v_scheduled timestamptz;
  v_next_exists boolean := false;
begin
  if public.current_user_role() <> 'driver' then raise exception 'FORBIDDEN'; end if;

  select * into v_trip
    from public.trips
   where id = p_trip and driver_id = auth.uid() and company_id = v_company
   for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if v_trip.status <> 'in_progress' then raise exception 'INVALID_STATE: el viaje no esta en curso'; end if;
  if not p_force and v_trip.started_at > now() - interval '2 minutes' then
    raise exception 'TOO_SOON: el viaje recien comenzo; el cambio de sentido no puede encadenarse solo';
  end if;
  if v_trip.vehicle_id is null then raise exception 'NO_VEHICLE: el viaje no tiene unidad asignada'; end if;
  if not exists (select 1 from public.shifts where driver_id = auth.uid() and ended_at is null) then
    raise exception 'NO_OPEN_SHIFT: inicie la jornada primero';
  end if;

  v_onboard := public.trip_onboard(p_trip);
  if v_onboard > 0 and not (p_force or p_arrived) then
    raise exception 'ONBOARD_REMAINING: quedan % pasajeros registrados a bordo', v_onboard;
  end if;

  select d.* into v_departure
    from public.service_departures d
    join public.services s on s.id = d.service_id
   where d.id = p_next_departure
     and d.service_id = v_trip.service_id
     and d.company_id = v_company
     and d.active and s.active
     and v_trip.day_type = any(d.day_types);
  if not found then raise exception 'NEXT_TRIP_INVALID: la proxima salida no pertenece al servicio o no circula hoy'; end if;
  if p_next_departure = v_trip.departure_id then
    raise exception 'NEXT_TRIP_INVALID: la proxima salida debe ser distinta al viaje actual';
  end if;

  v_scheduled := public.departure_ts(v_trip.service_date, v_departure.departure_time, v_departure.next_day);

  select * into v_vehicle from public.vehicles
   where id = v_trip.vehicle_id and company_id = v_company;
  if not found then raise exception 'NO_VEHICLE: no se encontro la unidad del viaje'; end if;

  -- si el viaje ya existe se retoma cualquiera sea su estado (programado, en curso o finalizado); uno cancelado no se reabre
  select * into v_next from public.trips
   where departure_id = p_next_departure and service_date = v_trip.service_date
     and id <> p_trip and status <> 'cancelled'
   order by (status = 'scheduled') desc, created_at
   limit 1
   for update;
  v_next_exists := found;

  perform set_config('app.trip_rpc', 'on', true);
  update public.trips set status = 'completed', ended_at = now()
   where id = p_trip;

  if v_next_exists then
    update public.trips
       set driver_id = auth.uid(),
           vehicle_id = v_trip.vehicle_id,
           layout_id = v_vehicle.layout_id,
           day_type = v_trip.day_type,
           status = 'in_progress',
           started_at = now(),
           ended_at = null,
           started_manually = p_force,
           start_reason = case when p_force then 'Cambio de sentido forzado durante el viaje' end
     where id = v_next.id
     returning * into v_next;
  else
    insert into public.trips (
      company_id, service_id, departure_id, service_date, scheduled_departure,
      day_type, vehicle_id, layout_id, driver_id, status, started_at, started_manually, start_reason
    )
    values (
      v_company, v_trip.service_id, p_next_departure, v_trip.service_date, v_scheduled,
      v_trip.day_type, v_trip.vehicle_id, v_vehicle.layout_id, auth.uid(), 'in_progress', now(),
      p_force, case when p_force then 'Cambio de sentido forzado durante el viaje' end
    )
    returning * into v_next;
  end if;

  return v_next;
end $function$;
