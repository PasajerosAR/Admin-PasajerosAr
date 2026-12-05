\set ON_ERROR_STOP on
-- comodidades del servicio y filtro por tipo de servicio
create temp table sv as
select s.id as service_id from public.services s
 where s.company_id = 'aaaaaaaa-0000-0000-0000-000000000001' and s.deleted_at is null order by s.code limit 1;
grant all on sv to authenticated;

select t.expect_eq((select amenities from public.services where id = (select service_id from sv)), '{}'::text[], 'servicios viejos sin comodidades');
select t.login('a1000000-0000-0000-0000-000000000001');
select public.set_service_amenities((select service_id from sv), array['tv', 'wifi', 'wifi']);
select t.expect_eq((select amenities from public.services where id = (select service_id from sv)), array['tv', 'wifi'], 'se guardan sin repetidos');
select t.expect_fail($q$select public.set_service_amenities((select service_id from sv), array['jacuzzi'])$q$, 'AMENITY_INVALID');
select t.expect_fail($q$select public.set_service_amenities('99999999-0000-0000-0000-000000000009', array['tv'])$q$, 'NOT_FOUND');
select t.logout();

select t.login('a2000000-0000-0000-0000-000000000001');
select t.expect_fail($q$select public.set_service_amenities((select service_id from sv), array['ac'])$q$, 'FORBIDDEN');
select t.logout();

set role anon;
do $$ begin
  if (select count(*) from public.public_company_trips('aaaaaaaa-0000-0000-0000-000000000001', null, null, null, 1, 20, array['ZZZ-inexistente'])) <> 0 then
    raise exception 'FALLA [clase inexistente no deberia traer viajes]';
  end if;
  if (select count(*) from public.public_company_trips('aaaaaaaa-0000-0000-0000-000000000001', null, null, null, 1, 20, array['Común', 'Semicama', 'Cama', 'Premium', 'Cama premium']))
     <> (select count(*) from public.public_company_trips('aaaaaaaa-0000-0000-0000-000000000001', null, null, null, 1, 20)) then
    raise exception 'FALLA [todas las clases = sin filtro]';
  end if;
  if (select count(*) from public.public_company_trips('aaaaaaaa-0000-0000-0000-000000000001', null, null, null, 1, 20, '{}'::text[]))
     <> (select count(*) from public.public_company_trips('aaaaaaaa-0000-0000-0000-000000000001', null, null, null, 1, 20)) then
    raise exception 'FALLA [lista vacia = sin filtro]';
  end if;
end $$;
reset role;
select 'PRUEBAS DE COMODIDADES DE SERVICIO PASARON';
