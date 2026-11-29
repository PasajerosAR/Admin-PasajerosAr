\set ON_ERROR_STOP on
-- Conductores en línea: presencia, marcaje manual del administrador y asignación de un servicio. Se deshace al final.
begin;
update public.companies set blocked_features = '{}';
insert into auth.users (id, email) values ('a7000000-0000-0000-0000-000000000053', 'chofer.linea@test'), ('a7000000-0000-0000-0000-000000000054', 'trafico.linea@test');
insert into public.profiles (id, company_id, role, full_name) values
  ('a7000000-0000-0000-0000-000000000053', 'aaaaaaaa-0000-0000-0000-000000000001', 'driver', 'Chofer En Linea'),
  ('a7000000-0000-0000-0000-000000000054', 'aaaaaaaa-0000-0000-0000-000000000001', 'traffic', 'Trafico En Linea');
insert into public.trips (company_id, service_id, departure_id, day_type, service_date, scheduled_departure, vehicle_id, status)
select 'aaaaaaaa-0000-0000-0000-000000000001', s.id, (select d.id from public.service_departures d where d.service_id = s.id limit 1), 'weekday', date '2031-01-05', timestamptz '2031-01-05 10:00-03', v.id, 'scheduled'
  from public.services s join public.vehicles v on v.company_id = s.company_id
 where s.company_id = 'aaaaaaaa-0000-0000-0000-000000000001'
   and exists (select 1 from public.service_departures d where d.service_id = s.id)
   and (s.layout_id is null or public._layout_group(v.layout_id) is not distinct from public._layout_group(s.layout_id))
 limit 1;
create temp table tt as select id from public.trips where service_date = '2031-01-05';
grant select on tt to authenticated;

-- sin aviso: aparece desconectado
select t.login('c1000000-0000-0000-0000-000000000001');
select t.expect_fail($q$select * from public.admin_drivers_online()$q$, 'FORBIDDEN');
select t.expect_fail($q$select public.admin_punch_shift('a7000000-0000-0000-0000-000000000053', 'in', 'prueba')$q$, 'FORBIDDEN');
select t.login('a7000000-0000-0000-0000-000000000054');   -- Tráfico tiene "operación" por defecto
select t.expect_eq((select state from public.admin_drivers_online() where driver_id = 'a7000000-0000-0000-0000-000000000053'), 'offline', 'sin aviso, desconectado');
select t.expect_fail($q$select public.admin_punch_shift('a7000000-0000-0000-0000-000000000053', 'in', 'prueba')$q$, 'DRIVER_OFFLINE');
select t.login('a7000000-0000-0000-0000-000000000053');
select t.expect_fail($q$select * from public.admin_drivers_online()$q$, 'FORBIDDEN');
select public.driver_ping(-31.7333, -60.5236, 12);

-- en línea con posición
select t.login('a7000000-0000-0000-0000-000000000054');
select t.expect_eq((select state from public.admin_drivers_online() where driver_id = 'a7000000-0000-0000-0000-000000000053'), 'online', 'con aviso reciente, en línea');
select t.expect_eq((select lat from public.admin_drivers_online() where driver_id = 'a7000000-0000-0000-0000-000000000053'), -31.7333::double precision, 'se ve su posición');
select t.expect_eq((select count(*)::int from public.admin_drivers_online() where driver_id in ('a7000000-0000-0000-0000-000000000054')), 0, 'solo aparecen conductores');
select t.logout();

-- sin señal (aviso viejo)
update public.driver_presence set seen_at = now() - interval '3 minutes' where driver_id = 'a7000000-0000-0000-0000-000000000053';
select t.login('a7000000-0000-0000-0000-000000000054');
select t.expect_eq((select state from public.admin_drivers_online() where driver_id = 'a7000000-0000-0000-0000-000000000053'), 'no_signal', 'aviso viejo, sin señal');
select t.login('a7000000-0000-0000-0000-000000000053');
select public.driver_ping(null, null, null);   -- aviso sin posición: conserva la última
select t.login('a7000000-0000-0000-0000-000000000054');
select t.expect_eq((select lat from public.admin_drivers_online() where driver_id = 'a7000000-0000-0000-0000-000000000053'), -31.7333::double precision, 'sin posición nueva conserva la última');

-- marcaje manual de entrada (sin zonas: solo abre la jornada)
select t.expect_fail($q$select public.admin_punch_shift('a7000000-0000-0000-0000-000000000053', 'in', ' ')$q$, 'REASON_REQUIRED');
select t.expect_fail($q$select public.admin_punch_shift('a7000000-0000-0000-0000-000000000053', 'zzz', 'motivo')$q$, 'INVALID_KIND');
select public.admin_punch_shift('a7000000-0000-0000-0000-000000000053', 'in', 'No pudo marcar');
select t.expect_eq((select count(*)::int from public.shifts where driver_id = 'a7000000-0000-0000-0000-000000000053' and ended_at is null), 1, 'la jornada quedó abierta');
select t.expect_fail($q$select public.admin_punch_shift('a7000000-0000-0000-0000-000000000053', 'in', 'otra vez')$q$, 'ALREADY_IN');
select t.login('a1000000-0000-0000-0000-000000000001');
select t.expect_eq((select count(*)::int from public.audit_log where action = 'admin_punch_in'), 1, 'queda en el registro de auditoría');
select t.login('a7000000-0000-0000-0000-000000000054');

-- asignar e iniciar un servicio (mismas reglas que el conductor: servicio + salida + tipo de día + unidad)
create temp table tp as select service_id, departure_id, vehicle_id from public.trips where id = (select id from tt);
grant select on tp to authenticated;
select t.expect_fail($q$select public.admin_start_service_for_driver('a7000000-0000-0000-0000-000000000053', (select service_id from tp), (select departure_id from tp), 'zzz', (select vehicle_id from tp), null, date '2031-01-05')$q$, 'DAY_TYPE_INVALID');
select public.admin_start_service_for_driver('a7000000-0000-0000-0000-000000000053', (select service_id from tp), (select departure_id from tp), 'weekday', (select vehicle_id from tp), 'Lo inicia tráfico', date '2031-01-05');
select t.expect_eq((select status::text from public.trips where id = (select id from tt)), 'in_progress', 'el servicio quedó en curso');
select t.expect_eq((select driver_id from public.trips where id = (select id from tt)), 'a7000000-0000-0000-0000-000000000053'::uuid, 'asignado al conductor');
select t.expect_fail($q$select public.admin_start_service_for_driver('a7000000-0000-0000-0000-000000000053', (select service_id from tp), (select departure_id from tp), 'weekday', (select vehicle_id from tp), 'otra vez', date '2031-01-05')$q$, 'TRIP_IN_PROGRESS');
select t.expect_fail($q$select public.admin_punch_shift('a7000000-0000-0000-0000-000000000053', 'out', 'salida')$q$, 'TRIP_IN_PROGRESS');
select t.expect_eq((select trip_id from public.admin_drivers_online() where driver_id = 'a7000000-0000-0000-0000-000000000053'), (select id from tt), 'la lista muestra su servicio activo');

-- el conductor lo ve para continuar
select t.login('a7000000-0000-0000-0000-000000000053');
select t.expect_eq((select count(*)::int from public.trips where status = 'in_progress' and driver_id = auth.uid()), 1, 'al conductor le aparece para continuar');
select t.expect_eq((select refresh_at is not null from public.driver_presence where driver_id = auth.uid()), true, 'la orden de la central avisa a su app');
create temp table rt as select refresh_at from public.driver_presence where driver_id = auth.uid();
select public.driver_ping(-31.7334, -60.5237, 10);
select t.expect_eq((select refresh_at from public.driver_presence where driver_id = auth.uid()), (select refresh_at from rt), 'los avisos de posición no disparan la actualización');

-- finalizar desde tráfico y cerrar la jornada
select t.login('a7000000-0000-0000-0000-000000000054');
select public.admin_end_trip((select id from tt), null, 'Cierre desde la central');
select public.admin_punch_shift('a7000000-0000-0000-0000-000000000053', 'out', 'No pudo marcar');
select t.expect_eq((select count(*)::int from public.shifts where driver_id = 'a7000000-0000-0000-0000-000000000053' and ended_at is null), 0, 'jornada cerrada');
-- sin restricciones de estado: el administrador reabre un viaje ya cerrado (motivo opcional)
select public.admin_start_service_for_driver('a7000000-0000-0000-0000-000000000053', (select service_id from tp), (select departure_id from tp), 'weekday', (select vehicle_id from tp), null, date '2031-01-05');
select t.expect_eq((select status::text from public.trips where id = (select id from tt)), 'in_progress', 'el administrador reabre un viaje cerrado');
select public.admin_end_trip((select id from tt), null, 'Cierre desde la central');
select public.admin_punch_shift('a7000000-0000-0000-0000-000000000053', 'out', 'No pudo marcar');

-- con zona de marcaje: el marcaje manual queda registrado sin foto, con quién lo hizo
select t.login('a1000000-0000-0000-0000-000000000001');
insert into public.clock_zones (company_id, name, lat, lng, radius_m) values ('aaaaaaaa-0000-0000-0000-000000000001', 'Galpón', -31.7338, -60.5236, 100);
select public.admin_punch_shift('a7000000-0000-0000-0000-000000000053', 'in', 'Sin cámara');
select t.expect_eq((select count(*)::int from public.shift_punches where driver_id = 'a7000000-0000-0000-0000-000000000053' and not manual), 0, 'todos los marcajes del conductor son manuales');
select t.expect_eq((select manual from public.shift_punches where driver_id = 'a7000000-0000-0000-0000-000000000053' and kind = 'in' and shift_id = (select id from public.shifts where driver_id = 'a7000000-0000-0000-0000-000000000053' and ended_at is null)), true, 'marcaje manual registrado');
select t.expect_eq((select manual_by from public.shift_punches where driver_id = 'a7000000-0000-0000-0000-000000000053' and kind = 'in' and shift_id = (select id from public.shifts where driver_id = 'a7000000-0000-0000-0000-000000000053' and ended_at is null)), 'a1000000-0000-0000-0000-000000000001'::uuid, 'queda quién lo hizo');
select t.expect_eq((select count(*)::int from public.shift_punches where driver_id = 'a7000000-0000-0000-0000-000000000053' and photo_path is not null), 0, 'sin foto');

-- cierra sesión: desconectado, y ya no se puede marcar en su nombre
select t.login('a7000000-0000-0000-0000-000000000053');
select public.driver_offline();
select t.login('a1000000-0000-0000-0000-000000000001');
select t.expect_eq((select state from public.admin_drivers_online() where driver_id = 'a7000000-0000-0000-0000-000000000053'), 'offline', 'al cerrar sesión queda desconectado');
select t.expect_fail($q$select public.admin_punch_shift('a7000000-0000-0000-0000-000000000053', 'out', 'prueba')$q$, 'DRIVER_OFFLINE');

-- otra empresa no ve ni toca
select t.login('b1000000-0000-0000-0000-000000000001');
select t.expect_eq((select count(*)::int from public.admin_drivers_online() where driver_id = 'a7000000-0000-0000-0000-000000000053'), 0, 'otra empresa no lo ve');
select t.expect_fail($q$select public.admin_punch_shift('a7000000-0000-0000-0000-000000000053', 'out', 'prueba')$q$, 'NOT_FOUND');
select t.logout();
rollback;
select 'PRUEBAS DE CONDUCTORES EN LINEA PASARON';
