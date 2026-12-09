\set ON_ERROR_STOP on
-- freno del servidor: un viaje recien iniciado no se encadena solo; el forzado si pasa
select t.login('a1000000-0000-0000-0000-000000000001');
select public.save_service(null, '261', true,
  '[{"route_id":"33333333-0000-0000-0000-000000000001","time":"07:00","day_types":["saturday"]},
    {"route_id":"33333333-0000-0000-0000-000000000001","time":"08:00","day_types":["saturday"]},
    {"route_id":"33333333-0000-0000-0000-000000000001","time":"09:00","day_types":["saturday"]}]'::jsonb,
  '[{"route_stop_id":"44444444-0000-0000-0000-000000000001","minutes_from_start":0},
    {"route_stop_id":"44444444-0000-0000-0000-000000000002","minutes_from_start":20},
    {"route_stop_id":"44444444-0000-0000-0000-000000000003","minutes_from_start":100}]'::jsonb);
select public.generate_trips(date '2026-11-28', 'saturday');
select t.logout();
create temp table br as
select s.id as service_id,
       (select d.id from public.service_departures d where d.service_id = s.id and d.departure_time = time '07:00') as d7,
       (select d.id from public.service_departures d where d.service_id = s.id and d.departure_time = time '08:00') as d8,
       (select d.id from public.service_departures d where d.service_id = s.id and d.departure_time = time '09:00') as d9
  from public.services s where s.code = '261';
grant all on br to authenticated;
alter table public.trips disable trigger user;
update public.trips set status = 'completed', ended_at = now() where driver_id = 'a3000000-0000-0000-0000-000000000001' and status = 'in_progress';
alter table public.trips enable trigger user;
select t.login('a3000000-0000-0000-0000-000000000001');
select public.start_service((select service_id from br), (select d7 from br), 'saturday',
  '22222222-0000-0000-0000-000000000002', 'Inicio de prueba del freno', date '2026-11-28');
-- recien iniciado: ni la llegada automatica ni el cambio normal pasan
select t.expect_fail(format($q$select public.advance_service_trip(%L, %L, false, true)$q$,
  (select id from public.trips where departure_id = (select d7 from br) and service_date = date '2026-11-28'), (select d8 from br)), 'TOO_SOON');
select t.expect_fail(format($q$select public.advance_service_trip(%L, %L, false, false)$q$,
  (select id from public.trips where departure_id = (select d7 from br) and service_date = date '2026-11-28'), (select d8 from br)), 'TOO_SOON');
select t.expect_eq((select status::text from public.trips where departure_id = (select d7 from br) and service_date = date '2026-11-28'), 'in_progress', 'el viaje sigue en curso');
-- el cambio forzado por el conductor no se frena
select public.advance_service_trip((select id from public.trips where departure_id = (select d7 from br) and service_date = date '2026-11-28'), (select d8 from br), true);
select t.expect_eq((select status::text from public.trips where departure_id = (select d8 from br) and service_date = date '2026-11-28'), 'in_progress', 'el forzado cambia de sentido');
-- el nuevo viaje tambien recien empezo: no se encadena solo (sin cascada)
select t.expect_fail(format($q$select public.advance_service_trip(%L, %L, false, true)$q$,
  (select id from public.trips where departure_id = (select d8 from br) and service_date = date '2026-11-28'), (select d9 from br)), 'TOO_SOON');
-- con mas de 2 minutos de viaje, la llegada si avanza
select t.age_trips();
select public.advance_service_trip((select id from public.trips where departure_id = (select d8 from br) and service_date = date '2026-11-28'), (select d9 from br), false, true);
select t.expect_eq((select status::text from public.trips where departure_id = (select d9 from br) and service_date = date '2026-11-28'), 'in_progress', 'la llegada normal avanza');
select t.logout();
\echo 'PRUEBAS DEL FRENO DE CAMBIO DE SENTIDO PASARON'
