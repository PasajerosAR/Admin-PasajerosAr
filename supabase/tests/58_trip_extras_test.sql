\set ON_ERROR_STOP on
-- datos extra de viajes: existe, es público y no devuelve nada sin viajes
set role anon;
do $$ begin
  if (select count(*) from public.public_trip_extras('{}'::uuid[], '{}'::uuid[], '{}'::uuid[])) <> 0 then
    raise exception 'FALLA [sin viajes no devuelve nada]';
  end if;
end $$;
reset role;
select 'PRUEBAS DE DATOS EXTRA DE VIAJES PASARON';
