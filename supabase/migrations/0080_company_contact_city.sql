-- Contacto de empresa: se suman ciudad y provincia.
alter table public.companies
  add column city text,
  add column province text;
alter table public.companies
  add constraint companies_city_length check (city is null or length(trim(city)) between 2 and 80),
  add constraint companies_province_length check (province is null or length(trim(province)) between 2 and 80);

drop function public.public_company_contacts();
create function public.public_company_contacts()
returns table (company_id uuid, company_name text, address text, city text, province text, contact_email text, contact_phone text)
language sql stable security definer set search_path = public as $$
  select c.id, c.name, c.address, c.city, c.province, c.contact_email, c.contact_phone
    from public.companies c
   where c.deleted_at is null and c.active
$$;
revoke all on function public.public_company_contacts() from public;
grant execute on function public.public_company_contacts() to anon, authenticated;

drop function public.update_company_contact(text, text, text, uuid);
create function public.update_company_contact(p_address text, p_city text, p_province text, p_email text, p_phone text, p_company uuid default null)
returns void
language plpgsql security definer set search_path = public as $$
declare
  v_company uuid;
begin
  if p_company is not null and public.has_platform_permission('companies', true) then
    v_company := p_company;
  elsif public.is_company_admin() and (p_company is null or p_company = public.current_company_id()) then
    v_company := public.current_company_id();
  else
    raise exception 'FORBIDDEN';
  end if;
  if nullif(trim(coalesce(p_address, '')), '') is null
     or nullif(trim(coalesce(p_city, '')), '') is null
     or nullif(trim(coalesce(p_province, '')), '') is null
     or nullif(trim(coalesce(p_email, '')), '') is null
     or nullif(trim(coalesce(p_phone, '')), '') is null then
    raise exception 'CONTACT_REQUIRED';
  end if;
  update public.companies
     set address = trim(p_address), city = trim(p_city), province = trim(p_province),
         contact_email = lower(trim(p_email)), contact_phone = trim(p_phone)
   where id = v_company and deleted_at is null;
  if not found then raise exception 'COMPANY_NOT_FOUND'; end if;
end $$;
revoke all on function public.update_company_contact(text, text, text, text, text, uuid) from public, anon;
grant execute on function public.update_company_contact(text, text, text, text, text, uuid) to authenticated;
