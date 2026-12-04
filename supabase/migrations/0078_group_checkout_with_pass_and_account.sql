-- Compra grupal con abono (el titular viaja con un viaje del abono y se pagan los demas pasajes con Mercado Pago),
-- sincronizacion del correo del pasajero y baja de cuenta con anonimizacion de las ventas.

-- 1) abono dentro de la compra
alter table public.passenger_checkout_orders add column if not exists pass_id uuid references public.passes (id);
alter table public.passenger_checkout_orders add column if not exists tickets_emailed_at timestamptz;
alter table public.passenger_checkout_order_tickets add column if not exists use_pass boolean not null default false;
-- el pasaje del titular con abono no se cobra: precio 0
alter table public.passenger_checkout_order_tickets drop constraint if exists passenger_checkout_order_tickets_price_check;
alter table public.passenger_checkout_order_tickets add constraint passenger_checkout_order_tickets_price_check check (price >= 0);

-- valida con las mismas reglas del uso real y deshace todo (no consume el viaje del abono)
create function public._pass_check(p_pass uuid, p_trip uuid, p_from uuid, p_to uuid, p_label text)
returns void language plpgsql security definer set search_path = public as $$
begin
  begin
    perform public._pass_redeem(p_pass, p_trip, p_from, p_to, p_label, 'web', null);
    raise exception 'PASS_CHECK_OK';
  exception when others then
    if sqlerrm <> 'PASS_CHECK_OK' then raise; end if;
  end;
end $$;
revoke all on function public._pass_check(uuid, uuid, uuid, uuid, text) from public, anon, authenticated;

create or replace function public._begin_passenger_checkout_impl(p_user uuid, p_trip uuid, p_from_stop uuid, p_to_stop uuid, p_tickets jsonb, p_phone text)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_trip public.trips;
  v_passenger public.passenger_profiles;
  v_item_pass boolean;
  v_company_id uuid;
  v_route_id uuid;
  v_route_name text;
  v_service_code text;
  v_from_pos int;
  v_to_pos int;
  v_input jsonb;
  v_items jsonb := '[]'::jsonb;
  v_first jsonb;
  v_cell_id uuid;
  v_seat_label text;
  v_seat_class text;
  v_passenger_name text;
  v_passenger_dni text;
  v_passenger_email text;
  v_price numeric(10, 2);
  v_total numeric(10, 2) := 0;
  v_order_id uuid;
  v_expires_at timestamptz;
  v_from_name text;
  v_to_name text;
  v_index int := 0;
  v_pass_id uuid;
begin
  if auth.role() <> 'service_role' then raise exception 'FORBIDDEN'; end if;
  if p_user is null or p_trip is null or p_from_stop is null or p_to_stop is null
     or p_tickets is null
     or length(trim(coalesce(p_phone, ''))) < 7 or length(trim(p_phone)) > 40 then
    raise exception 'CHECKOUT_INVALID';
  end if;
  if jsonb_typeof(p_tickets) is distinct from 'array' then raise exception 'CHECKOUT_INVALID'; end if;
  if jsonb_array_length(p_tickets) < 1 or jsonb_array_length(p_tickets) > 4 then
    raise exception 'CHECKOUT_INVALID';
  end if;

  select * into v_passenger from public.passenger_profiles where user_id = p_user;
  if not found then raise exception 'PASSENGER_PROFILE_REQUIRED'; end if;

  select * into v_trip from public.trips
   where id = p_trip and status in ('scheduled', 'in_progress')
     and public._stop_departure(service_id, scheduled_departure, p_from_stop) > clock_timestamp() + interval '5 minutes'
     and (status = 'scheduled'
          or coalesce(public._trip_end_cutoff(service_id, (select d.route_id from public.service_departures d where d.id = departure_id), scheduled_departure), 'infinity'::timestamptz) > clock_timestamp())
   for update;
  if not found then raise exception 'TRIP_UNAVAILABLE'; end if;
  v_company_id := v_trip.company_id;
  if not exists (
    select 1 from public.mp_company_connections
     where company_id = v_company_id and active and test_mode
  ) then raise exception 'MERCADOPAGO_NOT_CONNECTED'; end if;

  select departure.route_id, route.name, service.code
    into v_route_id, v_route_name, v_service_code
    from public.service_departures departure
    join public.routes route on route.id = departure.route_id
    join public.services service on service.id = v_trip.service_id
   where departure.id = v_trip.departure_id
     and departure.service_id = v_trip.service_id
     and departure.company_id = v_company_id;
  if not found or v_trip.layout_id is null then raise exception 'TRIP_UNAVAILABLE'; end if;

  select position, name into v_from_pos, v_from_name
    from public.route_stops where id = p_from_stop and route_id = v_route_id;
  if not found then raise exception 'STOP_INVALID'; end if;
  select position, name into v_to_pos, v_to_name
    from public.route_stops where id = p_to_stop and route_id = v_route_id;
  if not found or v_from_pos >= v_to_pos then raise exception 'STOP_INVALID'; end if;

  update public.passenger_checkout_orders
     set status = 'expired'
   where trip_id = p_trip and status = 'pending' and expires_at <= clock_timestamp();

  for v_input in select value from jsonb_array_elements(p_tickets)
  loop
    v_index := v_index + 1;
    if jsonb_typeof(v_input) <> 'object'
       or coalesce(v_input ->> 'layout_cell_id', '') !~*
          '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
      raise exception 'CHECKOUT_INVALID';
    end if;
    v_cell_id := (v_input ->> 'layout_cell_id')::uuid;
    if exists (
      select 1 from jsonb_array_elements(v_items) as stored(item)
       where stored.item ->> 'layout_cell_id' = v_cell_id::text
    ) then raise exception 'CHECKOUT_INVALID'; end if;

    select label, seat_class into v_seat_label, v_seat_class
      from public.layout_cells
     where id = v_cell_id and layout_id = v_trip.layout_id
       and kind = 'seat' and not blocked and not unusable;
    if not found or v_seat_label is null then raise exception 'SEAT_UNAVAILABLE'; end if;

    v_item_pass := false;
    if v_index = 1 then
      v_passenger_name := trim(v_passenger.first_name || ' ' || v_passenger.last_name);
      v_passenger_dni := v_passenger.dni;
      v_passenger_email := v_passenger.email;
      -- el abono lo usa solo el titular de la cuenta, y solo si hay otros pasajes que pagar
      if nullif(v_input ->> 'use_pass', '') is not null then
        if v_input ->> 'use_pass' !~*
           '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
           or jsonb_array_length(p_tickets) < 2 then
          raise exception 'CHECKOUT_INVALID';
        end if;
        v_pass_id := (v_input ->> 'use_pass')::uuid;
        v_item_pass := true;
        if not exists (select 1 from public.passes where id = v_pass_id and holder_dni = v_passenger.dni) then
          raise exception 'PASS_NOT_FOUND: el abono no existe o fue dado de baja';
        end if;
      end if;
    else
      v_passenger_name := trim(coalesce(v_input ->> 'passenger_name', ''));
      v_passenger_dni := regexp_replace(trim(coalesce(v_input ->> 'passenger_dni', '')), '[^0-9]', '', 'g');
      v_passenger_email := lower(trim(coalesce(v_input ->> 'passenger_email', '')));
      if length(v_passenger_name) < 2 or length(v_passenger_name) > 150
         or v_passenger_dni !~ '^[0-9]{7,10}$'
         or v_passenger_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
        raise exception 'PASSENGER_INVALID';
      end if;
    end if;

    if not v_item_pass then
      select price into v_price from public.ticket_prices
       where company_id = v_company_id and route_id = v_route_id
         and from_pos = v_from_pos and to_pos = v_to_pos and active and day_type = v_trip.fare_band
         and (seat_class is null or public.normalize_seat_class(seat_class)
           = public.normalize_seat_class(v_seat_class))
       order by (seat_class is not null) desc, created_at desc
       limit 1;
      if not found or v_price <= 0 then raise exception 'FARE_NOT_FOUND'; end if;
    else
      v_price := 0;
    end if;

    if exists (
      select 1 from public.sale_tickets ticket
        join public.route_stops booked_from on booked_from.id = ticket.from_stop_id
        join public.route_stops booked_to on booked_to.id = ticket.to_stop_id
       where ticket.trip_id = p_trip and ticket.seat_label = v_seat_label
         and ticket.status in ('valid', 'boarded')
         and booked_from.position < v_to_pos and booked_to.position > v_from_pos
    ) or exists (
      select 1 from public.passenger_checkout_order_tickets held_ticket
        join public.passenger_checkout_orders held_order on held_order.id = held_ticket.order_id
        join public.route_stops held_from on held_from.id = held_ticket.from_stop_id
        join public.route_stops held_to on held_to.id = held_ticket.to_stop_id
       where held_ticket.trip_id = p_trip and held_ticket.seat_label = v_seat_label
         and held_order.status = 'pending' and held_order.expires_at > clock_timestamp()
         and held_from.position < v_to_pos and held_to.position > v_from_pos
    ) or exists (
      select 1 from public.passenger_checkout_orders legacy_order
        join public.route_stops held_from on held_from.id = legacy_order.from_stop_id
        join public.route_stops held_to on held_to.id = legacy_order.to_stop_id
       where legacy_order.trip_id = p_trip and legacy_order.seat_label = v_seat_label
         and legacy_order.status = 'pending' and legacy_order.expires_at > clock_timestamp()
         and held_from.position < v_to_pos and held_to.position > v_from_pos
         and not exists (
           select 1 from public.passenger_checkout_order_tickets held_ticket
            where held_ticket.order_id = legacy_order.id
         )
    ) then
      raise exception 'SEAT_TAKEN';
    end if;

    -- el abono se valida ahora (reglas reales de uso) pero el viaje se descuenta recien cuando Mercado Pago aprueba el pago
    if v_item_pass then
      perform public._pass_check(v_pass_id, p_trip, p_from_stop, p_to_stop, v_seat_label);
    end if;

    v_total := v_total + v_price;
    v_items := v_items || jsonb_build_array(jsonb_build_object(
      'layout_cell_id', v_cell_id, 'seat_label', v_seat_label,
      'passenger_name', v_passenger_name, 'passenger_dni', v_passenger_dni,
      'passenger_email', v_passenger_email, 'passenger_phone', trim(p_phone),
      'price', v_price, 'from_stop_id', p_from_stop, 'to_stop_id', p_to_stop,
      'use_pass', v_item_pass
    ));
  end loop;

  if v_total <= 0 then raise exception 'CHECKOUT_INVALID'; end if;

  v_first := v_items -> 0;
  insert into public.passenger_checkout_orders (
    company_id, mp_connection_id, passenger_user_id, trip_id, from_stop_id, to_stop_id,
    layout_cell_id, seat_label, passenger_name, passenger_dni, passenger_email,
    passenger_phone, price, pass_id
  ) values (
    v_company_id, v_company_id, p_user, p_trip, p_from_stop, p_to_stop,
    (v_first ->> 'layout_cell_id')::uuid, v_first ->> 'seat_label',
    v_first ->> 'passenger_name', v_first ->> 'passenger_dni', v_first ->> 'passenger_email',
    trim(p_phone), v_total, v_pass_id
  ) returning id, expires_at into v_order_id, v_expires_at;

  insert into public.passenger_checkout_order_tickets (
    order_id, trip_id, from_stop_id, to_stop_id, layout_cell_id, seat_label,
    passenger_name, passenger_dni, passenger_email, passenger_phone, price, use_pass
  )
  select v_order_id, p_trip, item.from_stop_id, item.to_stop_id, item.layout_cell_id,
         item.seat_label, item.passenger_name, item.passenger_dni, item.passenger_email,
         item.passenger_phone, item.price, item.use_pass
    from jsonb_to_recordset(v_items) as item (
      layout_cell_id uuid, seat_label text, passenger_name text, passenger_dni text,
      passenger_email text, passenger_phone text, price numeric,
      from_stop_id uuid, to_stop_id uuid, use_pass boolean
    );

  return jsonb_build_object(
    'order_id', v_order_id, 'company_id', v_company_id, 'price', v_total,
    'service_code', v_service_code, 'route_name', v_route_name,
    'service_date', v_trip.service_date,
    -- a Mercado Pago solo van los pasajes que se pagan
    'tickets', (select coalesce(jsonb_agg(i), '[]'::jsonb) from jsonb_array_elements(v_items) i where not (i ->> 'use_pass')::boolean),
    'from_stop', v_from_name, 'to_stop', v_to_name,
    'expires_at', v_expires_at
  );
end
$function$;

create or replace function public.finalize_passenger_checkout(p_order uuid, p_payment_id text, p_amount numeric, p_currency text)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_order public.passenger_checkout_orders;
  v_trip public.trips;
  v_route_id uuid;
  v_from_pos int;
  v_to_pos int;
  v_sale_id uuid;
  v_ticket_id uuid;
  v_qr text;
  v_item record;
  v_ticket_ids jsonb := '[]'::jsonb;
  v_pass_item record;
  v_pass_result jsonb;
begin
  if auth.role() <> 'service_role' then raise exception 'FORBIDDEN'; end if;
  select * into v_order from public.passenger_checkout_orders
   where id = p_order for update;
  if not found then raise exception 'ORDER_NOT_FOUND'; end if;
  if v_order.status = 'approved' then
    if v_order.mp_payment_id <> p_payment_id then raise exception 'PAYMENT_ID_CONFLICT'; end if;
    return jsonb_build_object('status', 'approved', 'sale_id', v_order.sale_id);
  end if;
  if p_payment_id is null or p_amount <> v_order.price or p_currency <> 'ARS' then
    raise exception 'PAYMENT_AMOUNT_INVALID';
  end if;
  if v_order.status in ('expired', 'cancelled') then
    update public.passenger_checkout_orders
       set status = 'refund_required', mp_payment_id = p_payment_id
     where id = v_order.id;
    return jsonb_build_object('status', 'refund_required');
  end if;
  if v_order.status <> 'pending' then
    return jsonb_build_object('status', v_order.status);
  end if;

  if v_order.expires_at <= clock_timestamp() then
    update public.passenger_checkout_orders
       set status = 'refund_required', mp_payment_id = p_payment_id
     where id = v_order.id;
    return jsonb_build_object('status', 'refund_required');
  end if;

  select * into v_trip from public.trips where id = v_order.trip_id for update;
  select route_id into v_route_id from public.service_departures
   where id = v_trip.departure_id and service_id = v_trip.service_id;
  if exists (
    select 1 from public.passenger_checkout_order_tickets item
      join public.route_stops item_from on item_from.id = item.from_stop_id
      join public.route_stops item_to on item_to.id = item.to_stop_id
      join public.sale_tickets ticket on ticket.trip_id = item.trip_id
        and ticket.seat_label = item.seat_label and ticket.status in ('valid', 'boarded')
      join public.route_stops booked_from on booked_from.id = ticket.from_stop_id
      join public.route_stops booked_to on booked_to.id = ticket.to_stop_id
     where item.order_id = v_order.id
       and booked_from.position < item_to.position and booked_to.position > item_from.position
  ) or (
    not exists (select 1 from public.passenger_checkout_order_tickets where order_id = v_order.id)
    and exists (
      select 1 from public.sale_tickets ticket
        join public.route_stops booked_from on booked_from.id = ticket.from_stop_id
        join public.route_stops booked_to on booked_to.id = ticket.to_stop_id
       where ticket.trip_id = v_order.trip_id and ticket.seat_label = v_order.seat_label
         and ticket.status in ('valid', 'boarded')
         and booked_from.position < (select position from public.route_stops where id = v_order.to_stop_id)
         and booked_to.position > (select position from public.route_stops where id = v_order.from_stop_id)
    )
  ) then
    update public.passenger_checkout_orders
       set status = 'refund_required', mp_payment_id = p_payment_id
     where id = v_order.id;
    return jsonb_build_object('status', 'refund_required');
  end if;

  -- el titular viaja con abono: se descuenta el viaje ahora; si ya no se puede (se vacio, vencio), se devuelve todo el pago
  if v_order.pass_id is not null then
    select * into v_pass_item from public.passenger_checkout_order_tickets
     where order_id = v_order.id and use_pass limit 1;
    begin
      -- la reserva propia no cuenta como asiento ocupado: la orden deja de estar pendiente (si falla, se deshace)
      update public.passenger_checkout_orders set status = 'approved' where id = v_order.id;
      v_pass_result := public._pass_redeem(v_order.pass_id, v_order.trip_id, v_pass_item.from_stop_id,
        v_pass_item.to_stop_id, v_pass_item.seat_label, 'web', null);
    exception when others then
      update public.passenger_checkout_orders
         set status = 'refund_required', mp_payment_id = p_payment_id
       where id = v_order.id;
      return jsonb_build_object('status', 'refund_required');
    end;
  end if;

  insert into public.sales (
    company_id, seller_id, trip_id, payment_method, mp_payment_id, total, notes, channel
  ) values (
    v_order.company_id, null, v_order.trip_id, 'mp', p_payment_id,
    v_order.price, 'Checkout web Mercado Pago', 'web'
  ) returning id into v_sale_id;

  if exists (select 1 from public.passenger_checkout_order_tickets where order_id = v_order.id) then
    for v_item in
      select * from public.passenger_checkout_order_tickets
       where order_id = v_order.id and not use_pass order by created_at, id
    loop
      v_qr := gen_random_uuid()::text;
      insert into public.sale_tickets (
        company_id, sale_id, trip_id, seat_label, layout_cell_id,
        from_stop_id, to_stop_id, passenger_name, passenger_dni, passenger_email,
        passenger_phone, price, qr_code, passenger_user_id, status
      ) values (
        v_order.company_id, v_sale_id, v_order.trip_id, v_item.seat_label, v_item.layout_cell_id,
        v_item.from_stop_id, v_item.to_stop_id, v_item.passenger_name, v_item.passenger_dni,
        v_item.passenger_email, v_item.passenger_phone, v_item.price, v_qr,
        v_order.passenger_user_id, 'valid'
      ) returning id into v_ticket_id;
      v_ticket_ids := v_ticket_ids || jsonb_build_array(v_ticket_id);
    end loop;
  else
    select position into v_from_pos from public.route_stops
     where id = v_order.from_stop_id and route_id = v_route_id;
    select position into v_to_pos from public.route_stops
     where id = v_order.to_stop_id and route_id = v_route_id;
    v_qr := gen_random_uuid()::text;
    insert into public.sale_tickets (
      company_id, sale_id, trip_id, seat_label, layout_cell_id,
      from_stop_id, to_stop_id, passenger_name, passenger_dni, passenger_email,
      passenger_phone, price, qr_code, passenger_user_id, status
    ) values (
      v_order.company_id, v_sale_id, v_order.trip_id, v_order.seat_label, v_order.layout_cell_id,
      v_order.from_stop_id, v_order.to_stop_id, v_order.passenger_name, v_order.passenger_dni,
      v_order.passenger_email, v_order.passenger_phone, v_order.price, v_qr,
      v_order.passenger_user_id, 'valid'
    ) returning id into v_ticket_id;
    v_ticket_ids := jsonb_build_array(v_ticket_id);
  end if;

  update public.passenger_checkout_orders
     set status = 'approved', mp_payment_id = p_payment_id, sale_id = v_sale_id
   where id = v_order.id;
  return jsonb_build_object(
    'status', 'approved', 'sale_id', v_sale_id,
    'ticket_id', v_ticket_ids ->> 0, 'ticket_ids', v_ticket_ids,
    'pass_sale_id', v_pass_result ->> 'sale_id'
  );
end
$function$;

-- 2) el correo del pasajero sigue a su cuenta
create function public.sync_passenger_email()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.email is distinct from old.email and new.email is not null
     and exists (select 1 from public.passenger_profiles where user_id = new.id) then
    update public.passenger_profiles set email = lower(new.email) where user_id = new.id;
    update public.passes set holder_email = lower(new.email)
     where holder_email is not null
       and holder_dni = (select dni from public.passenger_profiles where user_id = new.id);
  end if;
  return new;
end $$;
create trigger sync_passenger_email after update of email on auth.users
  for each row execute function public.sync_passenger_email();

-- 3) baja de cuenta: se borran los datos personales y las ventas pasadas quedan anonimas
create function public.anonymize_passenger_account(p_user uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_dni text;
begin
  if auth.role() <> 'service_role' then raise exception 'FORBIDDEN'; end if;
  select dni into v_dni from public.passenger_profiles where user_id = p_user;
  if v_dni is null then raise exception 'PASSENGER_PROFILE_REQUIRED'; end if;

  if exists (
    select 1 from public.sale_tickets ticket join public.trips trip on trip.id = ticket.trip_id
     where (ticket.passenger_user_id = p_user or regexp_replace(trim(ticket.passenger_dni), '[^0-9]', '', 'g') = v_dni)
       and ticket.status in ('valid', 'boarded') and trip.status in ('scheduled', 'in_progress')
  ) then raise exception 'ACCOUNT_HAS_TICKETS: tenés pasajes vigentes'; end if;
  if exists (
    select 1 from public.passes where holder_dni = v_dni and status = 'active'
       and trips_left > 0 and expires_at > clock_timestamp()
  ) then raise exception 'ACCOUNT_HAS_PASS: tenés un abono con viajes sin usar'; end if;
  if exists (
    select 1 from public.passenger_checkout_orders where passenger_user_id = p_user
       and status in ('pending', 'refund_required') and (status = 'refund_required' or expires_at > clock_timestamp())
  ) or exists (
    select 1 from public.pass_checkout_orders where passenger_user_id = p_user and status in ('pending', 'refund_required')
  ) then raise exception 'ACCOUNT_HAS_PAYMENT: tenés un pago en curso'; end if;

  update public.sale_tickets
     set passenger_name = 'Usuario eliminado', passenger_dni = '0000000', passenger_email = 'eliminado@pasajeros.ar',
         passenger_phone = '0000000', passenger_user_id = null
   where passenger_user_id = p_user or regexp_replace(trim(passenger_dni), '[^0-9]', '', 'g') = v_dni;
  update public.passes
     set holder_name = 'Usuario eliminado', holder_dni = '0000000', holder_email = null
   where holder_dni = v_dni;
  -- las compras (con sus pasajeros adicionales) se borran junto con la cuenta; la venta queda registrada con el pago
  delete from public.passenger_checkout_orders where passenger_user_id = p_user;
  delete from public.pass_checkout_orders where passenger_user_id = p_user;
  delete from public.passenger_profiles where user_id = p_user;
end $$;
revoke all on function public.anonymize_passenger_account(uuid) from public, anon, authenticated;
grant execute on function public.anonymize_passenger_account(uuid) to service_role;
