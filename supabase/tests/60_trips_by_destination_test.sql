\set ON_ERROR_STOP on
-- listado solo con destino
create temp table dest as
select destination_place_id as place_id from public.public_company_trips(null, null, null, null, 1, 20) limit 1;
grant all on dest to anon;
set role anon;
do $$ begin
  if (select count(*) from public.public_company_trips(null, null, (select place_id from dest), null, 1, 20)) < 1 then
    raise exception 'FALLA [solo destino deberia traer viajes]';
  end if;
  if (select count(*) from public.public_company_trips(null, null, (select place_id from dest), null, 1, 20) where destination_place_id <> (select place_id from dest)) <> 0 then
    raise exception 'FALLA [todos los viajes deben llegar al destino pedido]';
  end if;
end $$;
do $$ begin
  perform * from public.public_company_trips(null, (select place_id from dest), null, null, 1, 20);
  raise exception 'FALLA [origen sin destino sigue siendo invalido]';
exception when others then
  if sqlerrm not like 'PLACES_INVALID%' then raise; end if;
end $$;
reset role;
select 'PRUEBAS DE LISTADO SOLO CON DESTINO PASARON';
