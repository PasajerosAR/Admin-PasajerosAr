-- Datos de contacto de cada empresa (publicos): los reclamos se hacen directamente con la empresa.
-- Las empresas ya cargadas quedan vacias hasta que las completen; las nuevas los exigen desde el alta (edge function).
alter table public.companies
  add column contact_email text,
  add column contact_phone text,
  add column address text;

alter table public.companies
  add constraint companies_contact_email_format check (contact_email is null or contact_email ~* '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
  add constraint companies_contact_phone_format check (contact_phone is null or length(regexp_replace(contact_phone, '\D', '', 'g')) between 8 and 15),
  add constraint companies_address_length check (address is null or length(trim(address)) between 5 and 200);

-- Lectura publica: los viajes y pasajes solo traen el nombre de la empresa.
create function public.public_company_contacts()
returns table (company_id uuid, company_name text, address text, contact_email text, contact_phone text)
language sql stable security definer set search_path = public as $$
  select c.id, c.name, c.address, c.contact_email, c.contact_phone
    from public.companies c
   where c.deleted_at is null and c.active
$$;
revoke all on function public.public_company_contacts() from public;
grant execute on function public.public_company_contacts() to anon, authenticated;

-- Edicion: el administrador de la empresa (la propia) o la plataforma (cualquiera, indicando p_company).
create function public.update_company_contact(p_address text, p_email text, p_phone text, p_company uuid default null)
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
     or nullif(trim(coalesce(p_email, '')), '') is null
     or nullif(trim(coalesce(p_phone, '')), '') is null then
    raise exception 'CONTACT_REQUIRED';
  end if;
  update public.companies
     set address = trim(p_address), contact_email = lower(trim(p_email)), contact_phone = trim(p_phone)
   where id = v_company and deleted_at is null;
  if not found then raise exception 'COMPANY_NOT_FOUND'; end if;
end $$;
revoke all on function public.update_company_contact(text, text, text, uuid) from public, anon;
grant execute on function public.update_company_contact(text, text, text, uuid) to authenticated;
