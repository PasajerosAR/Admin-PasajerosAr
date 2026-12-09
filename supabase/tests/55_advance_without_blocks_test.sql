\set ON_ERROR_STOP on
-- el cambio de sentido no se bloquea por estado de la salida siguiente, horario ni otros viajes en curso
select t.login('a1000000-0000-0000-0000-000000000001');
select public.save_service(null, '955', true,
  '[{"route_id":"33333333-0000-0000-0000-000000000001","time":"07:00","day_types":["saturday"]},
    {"route_id":"33333333-0000-0000-0000-000000000001","time":"08:00","day_types":["saturday"]},
    {"route_id":"33333333-0000-0000-0000-000000000001","time":"09:00","day_types":["saturday"]}]'::jsonb,
  '[{"route_stop_id":"44444444-0000-0000-0000-000000000001","minutes_from_start":0},
    {"route_stop_id":"44444444-0000-0000-0000-000000000002","minutes_from_start":20},
    {"route_stop_id":"44444444-0000-0000-0000-000000000003","minutes_from_start":100}]'::jsonb);
select public.generate_trips(date '2026-11-21', 'saturday');
select t.logout();
create temp table nb as
select s.id as service_id,
       (select d.id from public.service_departures d where d.service_id = s.id and d.departure_time = time '07:00') as d7,
       (select d.id from public.service_departures d where d.service_id = s.id and d.departure_time = time '08:00') as d8,
       (select d.id from public.service_departures d where d.service_id = s.id and d.departure_time = time '09:00') as d9
  from public.services s where s.code = '955';
grant all on nb to authenticated;
alter table public.trips disable trigger user;
update public.trips set status = 'completed', ended_at = now() where driver_id = 'a3000000-0000-0000-0000-000000000001' and status = 'in_progress';
alter table public.trips enable trigger user;
select t.login('a3000000-0000-0000-0000-000000000001');
select public.start_service((select service_id from nb), (select d9 from nb), 'saturday',
  '22222222-0000-0000-0000-000000000002', 'Inicio de prueba sin bloqueos', date '2026-11-21');
-- otro viaje en curso en la misma unidad (no frena)
select t.logout();
alter table public.trips disable trigger user;
update public.trips set status = 'in_progress', started_at = now(), vehicle_id = '22222222-0000-0000-0000-000000000002'
 where departure_id = (select d8 from nb) and service_date = date '2026-11-21';
alter table public.trips enable trigger user;
select t.login('a3000000-0000-0000-0000-000000000001');
-- 09:00 -> 08:00: horario anterior y salida ya iniciada
select t.age_trips();
select public.advance_service_trip((select id from public.trips where departure_id = (select d9 from nb) and service_date = date '2026-11-21'),
  (select d8 from nb), false, true);
select t.expect_eq((select status::text from public.trips where departure_id = (select d8 from nb) and service_date = date '2026-11-21'), 'in_progress', 'retoma la salida ya iniciada');
select t.expect_eq((select driver_id from public.trips where departure_id = (select d8 from nb) and service_date = date '2026-11-21'), 'a3000000-0000-0000-0000-000000000001'::uuid, 'queda con el conductor que cambio de sentido');
-- 08:00 -> 07:00 y despues de nuevo a 08:00 ya finalizada
select t.age_trips();
select public.advance_service_trip((select id from public.trips where departure_id = (select d8 from nb) and service_date = date '2026-11-21'),
  (select d7 from nb), false, true);
select t.age_trips();
select public.advance_service_trip((select id from public.trips where departure_id = (select d7 from nb) and service_date = date '2026-11-21'),
  (select d8 from nb), false, true);
select t.expect_eq((select status::text from public.trips where departure_id = (select d8 from nb) and service_date = date '2026-11-21'), 'in_progress', 'retoma una salida ya finalizada');
select t.expect_eq((select count(*) from public.trips where departure_id = (select d8 from nb) and service_date = date '2026-11-21'), 1::bigint, 'no duplica el viaje');
select t.logout();
\echo 'PRUEBAS DE CAMBIO SIN BLOQUEOS PASARON'
