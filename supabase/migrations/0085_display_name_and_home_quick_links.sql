-- 0085: nombre para el saludo del Inicio y accesos rápidos del Inicio elegidos por cada empresa.

-- 1) Cada usuario puede indicar cómo quiere que lo llamen (si no, se usa la primera palabra de su nombre).
alter table public.profiles
  add column display_name text check (display_name is null or char_length(display_name) between 1 and 40);

create function public.set_my_display_name(p_name text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'NOT_AUTHENTICATED'; end if;
  update public.profiles set display_name = nullif(btrim(p_name), '') where id = auth.uid();
end $$;
revoke all on function public.set_my_display_name(text) from public, anon;
grant execute on function public.set_my_display_name(text) to authenticated;

-- 2) Accesos rápidos del Inicio por empresa: lista ordenada de rutas del panel; vacía = los predeterminados.
alter table public.companies
  add column home_quick_links text[] not null default '{}'
  check (cardinality(home_quick_links) <= 8);

create function public.set_company_home_quick_links(p_links text[]) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_links text[] := coalesce(p_links, '{}');
begin
  if not public.is_company_admin() then raise exception 'FORBIDDEN'; end if;
  if cardinality(v_links) > 8 then raise exception 'LINKS_TOO_MANY: hasta 8 accesos'; end if;
  if exists (select 1 from unnest(v_links) l where l !~ '^/admin/[a-z0-9/-]+$') then
    raise exception 'LINK_INVALID: acceso desconocido';
  end if;
  update public.companies set home_quick_links = v_links where id = public.current_company_id();
end $$;
revoke all on function public.set_company_home_quick_links(text[]) from public, anon;
grant execute on function public.set_company_home_quick_links(text[]) to authenticated;
