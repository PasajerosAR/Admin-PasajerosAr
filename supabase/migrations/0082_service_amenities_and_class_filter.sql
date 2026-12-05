-- 0082: comodidades del servicio (Wi-Fi, aire, TV, baño) y filtro por tipo de servicio en la lista pública de viajes.

-- 1) Comodidades: se cargan en el Servicio (no en la unidad).
alter table public.services
  add column amenities text[] not null default '{}'
  check (amenities <@ array['wifi', 'ac', 'tv', 'bano']::text[]);

create function public.set_service_amenities(p_service uuid, p_amenities text[]) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_company uuid := public.current_company_id();
  v_clean text[];
begin
  if not public.is_company_admin() then raise exception 'FORBIDDEN'; end if;
  if not exists (select 1 from public.services where id = p_service and company_id = v_company and deleted_at is null) then
    raise exception 'NOT_FOUND';
  end if;
  v_clean := coalesce((select array_agg(distinct item order by item) from unnest(coalesce(p_amenities, '{}')) item), '{}');
  if not (v_clean <@ array['wifi', 'ac', 'tv', 'bano']::text[]) then
    raise exception 'AMENITY_INVALID: comodidad desconocida';
  end if;
  update public.services set amenities = v_clean where id = p_service;
end $$;
revoke all on function public.set_service_amenities(uuid, text[]) from public, anon;
grant execute on function public.set_service_amenities(uuid, text[]) to authenticated;

-- 2) Datos extra de la lista: ahora también las comodidades del servicio.
drop function public.public_trip_extras(uuid[], uuid[], uuid[]);
create function public.public_trip_extras(p_trips uuid[], p_from_stops uuid[], p_to_stops uuid[])
returns table (trip_id uuid, departure_at timestamptz, arrival_at timestamptz, stops_between int, seat_classes text[], amenities text[])
language sql stable security definer set search_path = public as $$
  select t.id,
         t.scheduled_departure + make_interval(mins => coalesce(fs.minutes_from_start, 0) + coalesce(fs.dwell_minutes, 0)),
         t.scheduled_departure + make_interval(mins => coalesce(ts.minutes_from_start, 0)),
         (select count(*)::int from public.route_stops mid
           where mid.route_id = rf.route_id and mid.position > rf.position and mid.position < rt.position),
         (select coalesce(array_agg(distinct coalesce(nullif(btrim(c.seat_class), ''), 'Común')), '{}')
            from public.layout_cells c
           where c.layout_id = t.layout_id and c.kind = 'seat' and not c.blocked and not c.unusable),
         coalesce(sv.amenities, '{}')
    from unnest(p_trips, p_from_stops, p_to_stops) as x(trip_id, from_stop, to_stop)
    join public.trips t on t.id = x.trip_id
    join public.services sv on sv.id = t.service_id
    join public.route_stops rf on rf.id = x.from_stop
    join public.route_stops rt on rt.id = x.to_stop and rt.route_id = rf.route_id and rt.position > rf.position
    left join public.service_stops fs on fs.service_id = t.service_id and fs.route_stop_id = rf.id
    left join public.service_stops ts on ts.service_id = t.service_id and ts.route_stop_id = rt.id
   where cardinality(p_trips) <= 60
     and public.trip_feature_enabled(t.id, 'web')
$$;
revoke all on function public.public_trip_extras(uuid[], uuid[], uuid[]) from public;
grant execute on function public.public_trip_extras(uuid[], uuid[], uuid[]) to anon, authenticated;

-- 3) Filtro por tipo de servicio (clase de asiento): el viaje aparece si tiene al menos una de las clases pedidas.
drop function public.public_company_trips(uuid, uuid, uuid, date, integer, integer);
drop function public._public_company_trips_impl(uuid, uuid, uuid, date, integer, integer);

CREATE FUNCTION public._public_company_trips_impl(p_company uuid, p_from_place uuid DEFAULT NULL::uuid, p_to_place uuid DEFAULT NULL::uuid, p_date date DEFAULT NULL::date, p_page integer DEFAULT 1, p_page_size integer DEFAULT 10, p_seat_classes text[] DEFAULT NULL::text[])
 RETURNS TABLE(trip_id uuid, company_name text, service_code text, route_name text, service_date date, scheduled_departure timestamp with time zone, from_stop_id uuid, from_stop_name text, to_stop_id uuid, to_stop_name text, price numeric, available_seats integer, origin_place_id uuid, destination_place_id uuid, total_count bigint, in_transit boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_today date := (now() at time zone 'America/Argentina/Buenos_Aires')::date;
begin
  if p_company is not null and not exists (
    select 1 from public.companies company
     where company.id = p_company and company.active
  ) then
    raise exception 'COMPANY_INVALID';
  end if;
  if (p_from_place is null) <> (p_to_place is null)
     or (p_from_place is not null and p_from_place = p_to_place) then
    raise exception 'PLACES_INVALID: elegí un origen y un destino distintos';
  end if;
  if p_date is not null and (p_date < v_today or p_date > v_today + 180) then
    raise exception 'DATE_INVALID: la fecha debe estar dentro de los próximos 180 días';
  end if;
  if p_page is null or p_page < 1 or p_page_size is null or p_page_size not between 1 and 20 then
    raise exception 'PAGINATION_INVALID';
  end if;

  return query
  select trip.id, company.name, service.code, route.name,
         trip.service_date, segment.segment_departure,
         segment.from_stop_id, from_place.name, segment.to_stop_id, to_place.name,
         fare.price,
         greatest(coalesce(capacity.seats, 0) - coalesce(reserved.count, 0), 0)::int,
         segment.from_place_id, segment.to_place_id, count(*) over (),
         (trip.status = 'in_progress' and segment.segment_departure <= now() + interval '5 minutes')
    from public.trips trip
    join public.companies company on company.id = trip.company_id and company.active
    join public.services service on service.id = trip.service_id and service.active
    join public.service_departures departure
      on departure.id = trip.departure_id and departure.active
    join public.routes route
      on route.id = departure.route_id and route.active and route.company_id = trip.company_id
    join lateral (
      select from_stop.id as from_stop_id, from_stop.place_id as from_place_id,
             from_stop.position as from_position,
             trip.scheduled_departure + make_interval(mins => coalesce(source_time.minutes_from_start, 0) + coalesce(source_time.dwell_minutes, 0)) as segment_departure,
             to_stop.id as to_stop_id, to_stop.place_id as to_place_id,
             to_stop.position as to_position
        from public.route_stops from_stop
        join public.route_stops to_stop
          on to_stop.route_id = from_stop.route_id
         and from_stop.position < to_stop.position
        left join public.service_stops source_time
         on source_time.service_id = trip.service_id and source_time.route_stop_id = from_stop.id
       left join lateral (
          select min(ticket_price.price) as price
            from public.ticket_prices ticket_price
           where ticket_price.company_id = trip.company_id
             and ticket_price.route_id = route.id
             and ticket_price.from_pos = from_stop.position
             and ticket_price.to_pos = to_stop.position
             and ticket_price.active and ticket_price.day_type = trip.fare_band
        ) pair_fare on true
       where from_stop.route_id = route.id
         and (
           (p_from_place is not null
            and from_stop.place_id = p_from_place
            and to_stop.place_id = p_to_place
            and (from_stop.position = (select min(first_stop.position) from public.route_stops first_stop where first_stop.route_id = route.id)
                 or coalesce(source_time.publish_from_web, false)))
           or
           (p_from_place is null
            and (from_stop.position = (
              select min(first_stop.position)
                from public.route_stops first_stop
               where first_stop.route_id = route.id
            ) or coalesce(source_time.publish_from_web, false))
            and to_stop.position = (
              select max(last_stop.position)
                from public.route_stops last_stop
               where last_stop.route_id = route.id
            ))
         )
       order by (pair_fare.price is null), pair_fare.price,
                from_stop.position, to_stop.position desc
       limit case when p_from_place is null then 2147483647 else 1 end
    ) segment on true
    join public.places from_place on from_place.id = segment.from_place_id
    join public.places to_place on to_place.id = segment.to_place_id
    left join lateral (
      select count(*) as seats
        from public.layout_cells cell
       where cell.layout_id = trip.layout_id and cell.kind = 'seat'
         and not cell.blocked and not cell.unusable
    ) capacity on true
    left join lateral (
      select count(distinct occupied.seat_label) as count
        from (
          select ticket.seat_label
            from public.sale_tickets ticket
            join public.route_stops booked_from on booked_from.id = ticket.from_stop_id
            join public.route_stops booked_to on booked_to.id = ticket.to_stop_id
           where ticket.trip_id = trip.id and ticket.status in ('valid', 'boarded')
             and booked_from.position < segment.to_position
             and booked_to.position > segment.from_position
          union
          select item.seat_label
            from public.passenger_checkout_order_tickets item
            join public.passenger_checkout_orders hold on hold.id = item.order_id
            join public.route_stops held_from on held_from.id = item.from_stop_id
            join public.route_stops held_to on held_to.id = item.to_stop_id
           where item.trip_id = trip.id and hold.status = 'pending'
             and hold.expires_at > now()
             and held_from.position < segment.to_position
             and held_to.position > segment.from_position
          union
          select hold.seat_label
            from public.passenger_checkout_orders hold
            join public.route_stops held_from on held_from.id = hold.from_stop_id
            join public.route_stops held_to on held_to.id = hold.to_stop_id
           where hold.trip_id = trip.id and hold.status = 'pending'
             and hold.expires_at > now()
             and held_from.position < segment.to_position
             and held_to.position > segment.from_position
             and not exists (
               select 1 from public.passenger_checkout_order_tickets item
                where item.order_id = hold.id
             )
        ) occupied
    ) reserved on true
    left join lateral (
      select min(ticket_price.price) as price
        from public.ticket_prices ticket_price
       where ticket_price.company_id = trip.company_id
         and ticket_price.route_id = route.id
         and ticket_price.from_pos = segment.from_position
         and ticket_price.to_pos = segment.to_position
         and ticket_price.active and ticket_price.day_type = trip.fare_band
    ) fare on true
   where (p_company is null or trip.company_id = p_company)
     and public.company_feature_enabled(trip.company_id, 'web')
     and trip.service_date between v_today - 1 and v_today + 180
     and (segment.segment_departure at time zone 'America/Argentina/Buenos_Aires')::date >= v_today
     and (p_date is null or (segment.segment_departure at time zone 'America/Argentina/Buenos_Aires')::date = p_date)
     and trip.published_at is not null
     and (p_seat_classes is null or cardinality(p_seat_classes) = 0 or exists (
           select 1 from public.layout_cells class_cell
            where class_cell.layout_id = trip.layout_id and class_cell.kind = 'seat'
              and not class_cell.blocked and not class_cell.unusable
              and coalesce(nullif(btrim(class_cell.seat_class), ''), 'Común') = any (p_seat_classes)
         ))
     and (
       (trip.status = 'scheduled' and segment.segment_departure > now() + interval '5 minutes')
       or (trip.status = 'in_progress'
           and coalesce(public._trip_end_cutoff(trip.service_id, route.id, trip.scheduled_departure), 'infinity'::timestamptz) > now())
     )
     and trip.day_type = any (departure.day_types)
     and (coalesce(capacity.seats, 0) > coalesce(reserved.count, 0)
          or (trip.status = 'in_progress' and segment.segment_departure <= now() + interval '5 minutes'))
   order by segment.segment_departure, route.name, service.code
   limit p_page_size
  offset (p_page - 1) * p_page_size;
end
$function$;

create function public.public_company_trips(
  p_company uuid,
  p_from_place uuid default null,
  p_to_place uuid default null,
  p_date date default null,
  p_page integer default 1,
  p_page_size integer default 10,
  p_seat_classes text[] default null
)
returns table (
  trip_id uuid, company_name text, service_code text, route_name text,
  service_date date, scheduled_departure timestamptz, from_stop_id uuid,
  from_stop_name text, to_stop_id uuid, to_stop_name text, price numeric,
  available_seats int, origin_place_id uuid, destination_place_id uuid,
  total_count bigint, in_transit boolean
)
language plpgsql stable security definer set search_path = public as $$
begin
  if p_company is not null and not public.company_feature_enabled(p_company, 'web') then
    return;
  end if;
  if p_seat_classes is not null and cardinality(p_seat_classes) > 10 then
    raise exception 'FILTER_INVALID';
  end if;
  return query select * from public._public_company_trips_impl(p_company, p_from_place, p_to_place, p_date, p_page, p_page_size, p_seat_classes);
end;
$$;

revoke all on function public._public_company_trips_impl(uuid, uuid, uuid, date, integer, integer, text[]) from public, anon, authenticated;
revoke all on function public.public_company_trips(uuid, uuid, uuid, date, integer, integer, text[]) from public, anon, authenticated;
grant execute on function public.public_company_trips(uuid, uuid, uuid, date, integer, integer, text[]) to anon, authenticated;
