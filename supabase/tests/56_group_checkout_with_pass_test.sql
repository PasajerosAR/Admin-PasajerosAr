\set ON_ERROR_STOP on
-- compra grupal con abono: el titular usa un viaje del abono y se pagan los demas pasajes
select t.login('a1000000-0000-0000-0000-000000000001');
select public.generate_trips(date '2027-06-15', 'weekday');
select public.publish_trips(date '2027-06-15');
select t.logout();
create temp table pt as
select t.id as trip_id, t.layout_id from public.trips t
 where t.service_date = date '2027-06-15' and t.layout_id is not null and t.company_id = 'aaaaaaaa-0000-0000-0000-000000000001'
 order by t.scheduled_departure limit 1;
create temp table ps as
select (select id from public.route_stops where route_id = (select d.route_id from public.trips t join public.service_departures d on d.id = t.departure_id where t.id = (select trip_id from pt)) order by position limit 1) as first_stop,
       (select id from public.route_stops where route_id = (select d.route_id from public.trips t join public.service_departures d on d.id = t.departure_id where t.id = (select trip_id from pt)) order by position desc limit 1) as last_stop;
select t.login('a1000000-0000-0000-0000-000000000001');
create temp table sold56 as select public.pass_sell('c1000000-0000-0000-0000-000000000001', '30222111', 'Luis Perez', null, 'cash') as r;
select t.logout();
create temp table pp as select (r->>'pass_id')::uuid as pass_id from sold56;
update public.passes set expires_at = now() + interval '2 years' where id = (select pass_id from pp);
select set_config('test.uid', 'a9000000-0000-0000-0000-000000000001', false);
select set_config('test.role', 'service_role', false);
select t.expect_eq((select trips_left from public.passes where id = (select pass_id from pp)), 10, 'el abono parte con 10 viajes');

create or replace function pg_temp.items(p_pass uuid, a text, b text) returns jsonb language sql as $$
  select jsonb_build_array(
    jsonb_build_object('layout_cell_id', (select id from public.layout_cells where layout_id = (select layout_id from pt) and label = a), 'use_pass', p_pass),
    jsonb_build_object('layout_cell_id', (select id from public.layout_cells where layout_id = (select layout_id from pt) and label = b),
      'passenger_name', 'Acompañante Uno', 'passenger_dni', '87654321', 'passenger_email', 'acomp@test.com'));
$$;
-- reglas
select t.expect_fail(format($q$select public.begin_passenger_checkout('a9000000-0000-0000-0000-000000000001', %L, %L, %L,
  jsonb_build_array(jsonb_build_object('layout_cell_id', (select id from public.layout_cells where layout_id = %L and label = '1'), 'use_pass', %L)), '1122334455')$q$,
  (select trip_id from pt), (select first_stop from ps), (select last_stop from ps), (select layout_id from pt), (select pass_id from pp)), 'CHECKOUT_INVALID');
select t.expect_fail(format($q$select public.begin_passenger_checkout('a9000000-0000-0000-0000-000000000001', %L, %L, %L, pg_temp.items(gen_random_uuid(), '1', '2'), '1122334455')$q$,
  (select trip_id from pt), (select first_stop from ps), (select last_stop from ps)), 'PASS_NOT_FOUND');

create temp table gp as
select public.begin_passenger_checkout('a9000000-0000-0000-0000-000000000001', (select trip_id from pt), (select first_stop from ps), (select last_stop from ps),
  pg_temp.items((select pass_id from pp), '1', '2'), '1122334455') as r;
select t.expect_eq((select (r->>'price')::numeric from gp), 1000::numeric, 'solo se cobra el pasaje del acompañante');
select t.expect_eq((select jsonb_array_length(r->'tickets') from gp), 1, 'a Mercado Pago va un solo pasaje');
select t.expect_eq((select count(*) from public.passenger_checkout_order_tickets where order_id = (select (r->>'order_id')::uuid from gp)), 2::bigint, 'se reservan los dos asientos');
select t.expect_eq((select trips_left from public.passes where id = (select pass_id from pp)), 10, 'el viaje del abono no se descuenta hasta que se paga');

create temp table gf as
select public.finalize_passenger_checkout((select (r->>'order_id')::uuid from gp), 'test-pay-pass-1', 1000, 'ARS') as r;
select t.expect_eq((select r->>'status' from gf), 'approved', 'el pago aprobado emite los pasajes');
select t.expect_eq((select trips_left from public.passes where id = (select pass_id from pp)), 9, 'al aprobar se descuenta un viaje del abono');
select t.expect_eq((select count(*) from public.sale_tickets where sale_id = (select (r->>'sale_id')::uuid from gf)), 1::bigint, 'la venta de Mercado Pago tiene un pasaje');
select t.expect_eq((select count(*) from public.sale_tickets where sale_id = (select (r->>'pass_sale_id')::uuid from gf) and pass_id is not null and price = 0 and seat_label = '1'), 1::bigint, 'el titular tiene su pasaje con abono en el asiento elegido');

-- el abono se vacia antes de pagar: se devuelve todo y no se emite nada
create temp table pt2 as
select t.id as trip_id from public.trips t
 join public.service_departures d on d.id = t.departure_id
 where t.service_date = date '2027-06-15' and t.company_id = 'aaaaaaaa-0000-0000-0000-000000000001' and t.id <> (select trip_id from pt)
   and d.route_id = (select d1.route_id from public.trips t1 join public.service_departures d1 on d1.id = t1.departure_id where t1.id = (select trip_id from pt))
 order by t.scheduled_departure limit 1;
update public.trips set layout_id = (select layout_id from pt) where id = (select trip_id from pt2);
create temp table gp2 as
select public.begin_passenger_checkout('a9000000-0000-0000-0000-000000000001', (select trip_id from pt2), (select first_stop from ps), (select last_stop from ps),
  pg_temp.items((select pass_id from pp), '1', '2'), '1122334455') as r;
update public.passes set trips_left = 0 where id = (select pass_id from pp);
create temp table gf2 as
select public.finalize_passenger_checkout((select (r->>'order_id')::uuid from gp2), 'test-pay-pass-2', 1000, 'ARS') as r;
select t.expect_eq((select r->>'status' from gf2), 'refund_required', 'si el abono ya no sirve, se devuelve el pago');
select t.expect_eq((select count(*) from public.sale_tickets where trip_id = (select trip_id from pt2)), 0::bigint, 'no se emite ningun pasaje');

-- correo
update auth.users set email = 'luis.nuevo@test.com' where id = 'a9000000-0000-0000-0000-000000000001';
select t.expect_eq((select email from public.passenger_profiles where user_id = 'a9000000-0000-0000-0000-000000000001'), 'luis.nuevo@test.com', 'el correo del perfil sigue a la cuenta');

-- baja de cuenta
select t.expect_fail($q$select public.anonymize_passenger_account('a9000000-0000-0000-0000-000000000001')$q$, 'ACCOUNT_HAS_');
alter table public.trips disable trigger user;
update public.trips set status = 'completed' where id = (select trip_id from pt);
alter table public.trips enable trigger user;
update public.passes set trips_left = 0 where holder_dni = '30222111';
select t.expect_fail($q$select public.anonymize_passenger_account('a9000000-0000-0000-0000-000000000001')$q$, 'ACCOUNT_HAS_PAYMENT');
update public.passenger_checkout_orders set status = 'cancelled' where status in ('pending', 'refund_required');
update public.pass_checkout_orders set status = 'cancelled' where status in ('pending', 'refund_required');
select public.anonymize_passenger_account('a9000000-0000-0000-0000-000000000001');
select t.expect_eq((select count(*) from public.sale_tickets where passenger_dni = '30222111' or passenger_name like 'Luis%' or passenger_dni = '87654321' or passenger_user_id = 'a9000000-0000-0000-0000-000000000001'), 0::bigint, 'ningun pasaje conserva datos personales');
select t.expect_eq((select count(*) from public.passes where holder_dni = '30222111'), 0::bigint, 'los abonos pierden el titular');
select t.expect_eq((select count(*) from public.passenger_profiles where user_id = 'a9000000-0000-0000-0000-000000000001'), 0::bigint, 'se borra el perfil');
select t.expect_eq((select count(*) > 0 from public.sale_tickets where passenger_name = 'Usuario eliminado'), true, 'las ventas quedan como registro anonimo');
\echo 'PRUEBAS DE COMPRA CON ABONO Y BAJA DE CUENTA PASARON'
