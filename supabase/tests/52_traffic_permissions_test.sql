\set ON_ERROR_STOP on
begin;
update public.companies set blocked_features = '{}';
insert into auth.users (id, email) values ('a7000000-0000-0000-0000-000000000052', 'trafico@test');
insert into public.profiles (id, company_id, role, full_name) values ('a7000000-0000-0000-0000-000000000052', 'aaaaaaaa-0000-0000-0000-000000000001', 'traffic', 'Trafico Prueba');

-- valores por defecto: Tráfico = operación, servicios y flota; sin tarifas
select t.login('a7000000-0000-0000-0000-000000000052');
select t.expect_eq(public.my_permissions(), array['fleet', 'operation', 'services']::text[], 'Tráfico arranca con operación, servicios y flota');
select t.expect_fail($q$select public.save_fare_band(null, 'Prohibida', null)$q$, 'FORBIDDEN');
select t.expect_fail($q$select public.set_username('a7000000-0000-0000-0000-000000000052', 'x1')$q$, 'FORBIDDEN');
select t.expect_fail($q$select public.save_role_permissions('traffic', array['fares'])$q$, 'FORBIDDEN');
select t.expect_eq((select count(*)::int from public.profiles where role = 'driver') > 0, true, 'Tráfico ve a los conductores de su empresa');
select t.expect_eq((select count(*)::int from public.profiles where company_id <> 'aaaaaaaa-0000-0000-0000-000000000001') = 0, true, 'Tráfico no ve otras empresas');
select t.expect_eq((select count(*)::int from public.services) > 0 and (select count(*)::int from public.vehicles) > 0 and (select count(*)::int from public.seat_layouts) > 0
  and (select count(*)::int from public.service_departures) > 0 and (select count(*)::int from public.routes) > 0, true, 'Tráfico lee servicios, flota, disposiciones, horarios y recorridos');
select t.expect_eq((select count(*)::int from public.trips where company_id <> 'aaaaaaaa-0000-0000-0000-000000000001'), 0, 'Tráfico no ve viajes de otras empresas');
select t.logout();

-- el Administrador cambia los permisos
select t.login('a1000000-0000-0000-0000-000000000001');
select t.expect_eq(public.role_permissions('traffic'), array['fleet', 'operation', 'services']::text[], 'el administrador ve los permisos efectivos');
select t.expect_eq(public.role_permissions('seller'), array[]::text[], 'el vendedor arranca sin estas secciones');
select public.save_role_permissions('traffic', array['operation', 'fares']);
select t.expect_fail($q$select public.save_role_permissions('traffic', array['usuarios'])$q$, 'SECTION_INVALID');
select t.expect_fail($q$select public.save_role_permissions('driver', array['fares'])$q$, 'ROLE_INVALID');
select t.logout();

select t.login('a7000000-0000-0000-0000-000000000052');
select t.expect_eq(public.my_permissions(), array['fares', 'operation']::text[], 'el cambio rige para Tráfico');
select public.save_fare_band(null, 'Con permiso', null);
select t.expect_eq((select count(*)::int from public.fare_bands where name = 'Con permiso'), 1, 'con permiso de tarifas puede crear franjas');
select t.logout();

-- el Vendedor puede recibir una sección y la usa
select t.login('a1000000-0000-0000-0000-000000000001');
select public.save_role_permissions('seller', array['fares']);
select t.logout();
select t.login('c1000000-0000-0000-0000-000000000001');
select t.expect_eq(public.my_permissions(), array['fares']::text[], 'el vendedor recibe tarifas');
select t.logout();

-- otra empresa no hereda los cambios
select t.login('b1000000-0000-0000-0000-000000000001');
select t.expect_eq(public.my_permissions(), array['fares', 'fleet', 'operation', 'services']::text[], 'el administrador de otra empresa conserva todo');
select t.logout();
rollback;
select 'PRUEBAS DE PERMISOS PASARON';
