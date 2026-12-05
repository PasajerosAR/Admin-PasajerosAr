-- Datos extra para la lista de viajes de la web: hora de llegada, paradas intermedias y clases de asiento.
-- Se piden aparte (por viaje y tramo) para no tocar las búsquedas existentes.
create function public.public_trip_extras(p_trips uuid[], p_from_stops uuid[], p_to_stops uuid[])
returns table (trip_id uuid, departure_at timestamptz, arrival_at timestamptz, stops_between int, seat_classes text[])
language sql stable security definer set search_path = public as $$
  select t.id,
         t.scheduled_departure + make_interval(mins => coalesce(fs.minutes_from_start, 0) + coalesce(fs.dwell_minutes, 0)),
         t.scheduled_departure + make_interval(mins => coalesce(ts.minutes_from_start, 0)),
         (select count(*)::int from public.route_stops mid
           where mid.route_id = rf.route_id and mid.position > rf.position and mid.position < rt.position),
         (select coalesce(array_agg(distinct coalesce(c.seat_class, 'common')), '{}')
            from public.layout_cells c
           where c.layout_id = t.layout_id and c.kind = 'seat' and not c.blocked and not c.unusable)
    from unnest(p_trips, p_from_stops, p_to_stops) as x(trip_id, from_stop, to_stop)
    join public.trips t on t.id = x.trip_id
    join public.route_stops rf on rf.id = x.from_stop
    join public.route_stops rt on rt.id = x.to_stop and rt.route_id = rf.route_id and rt.position > rf.position
    left join public.service_stops fs on fs.service_id = t.service_id and fs.route_stop_id = rf.id
    left join public.service_stops ts on ts.service_id = t.service_id and ts.route_stop_id = rt.id
   where cardinality(p_trips) <= 60
     and public.trip_feature_enabled(t.id, 'web')
$$;
revoke all on function public.public_trip_extras(uuid[], uuid[], uuid[]) from public;
grant execute on function public.public_trip_extras(uuid[], uuid[], uuid[]) to anon, authenticated;
