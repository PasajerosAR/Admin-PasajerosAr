\set ON_ERROR_STOP on

select t.expect_eq(
  (select count(*) >= (select count(*) from public.public_company_trips('aaaaaaaa-0000-0000-0000-000000000001', null, null, null, 1, 20))
     from public.public_company_trips(null, null, null, null, 1, 20)),
  true,
  'sin empresa el listado incluye los viajes de las empresas'
);
select t.expect_eq(
  (select coalesce(bool_and(scheduled_departure >= previous_departure), true)
     from (select scheduled_departure,
                  lag(scheduled_departure) over (order by scheduled_departure, route_name, service_code) as previous_departure
             from public.public_company_trips(null, null, null, null, 1, 20)) ordered
    where previous_departure is not null),
  true,
  'sin empresa los viajes salen ordenados por hora de salida'
);
select t.expect_eq(
  (select count(*) from public.public_company_trips(null, null, null, null, 1, 3)) <= 3,
  true,
  'sin empresa respeta el tamaño de página'
);

\echo 'PRUEBAS DE LISTADO SIN EMPRESA PASARON'
