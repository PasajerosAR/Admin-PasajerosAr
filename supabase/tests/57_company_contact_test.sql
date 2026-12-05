\set ON_ERROR_STOP on
-- datos de contacto de empresa
select t.expect_eq((select address from public.public_company_contacts() where company_id = 'aaaaaaaa-0000-0000-0000-000000000001') is null, true, 'empresas viejas sin datos');

select t.login('a1000000-0000-0000-0000-000000000001');
select public.update_company_contact('Av. Ramirez 123', 'Parana', 'Entre Rios', 'Reclamos@Empresa.com ', '343 4123456');
select t.expect_eq((select contact_email from public.companies where id = 'aaaaaaaa-0000-0000-0000-000000000001'), 'reclamos@empresa.com', 'se guarda en minusculas');
select t.expect_fail($q$select public.update_company_contact('', 'Parana', 'Entre Rios', 'a@b.com', '3434123456')$q$, 'CONTACT_REQUIRED');
select t.expect_fail($q$select public.update_company_contact('Calle 1234', 'Parana', 'Entre Rios', 'sin-arroba', '3434123456')$q$, 'companies_contact_email_format');
select t.expect_fail($q$select public.update_company_contact('Calle 1234', 'Parana', 'Entre Rios', 'a@b.com', '123')$q$, 'companies_contact_phone_format');
select t.expect_fail($q$select public.update_company_contact('Calle 1234', 'Parana', 'Entre Rios', 'a@b.com', '3434123456', 'bbbbbbbb-0000-0000-0000-000000000001')$q$, 'FORBIDDEN');
select t.expect_fail($q$select public.update_company_contact('Calle 1234', '', 'Entre Rios', 'a@b.com', '3434123456')$q$, 'CONTACT_REQUIRED');
select t.logout();

select t.login('a2000000-0000-0000-0000-000000000001');
select t.expect_fail($q$select public.update_company_contact('Calle 1234', 'Parana', 'Entre Rios', 'a@b.com', '3434123456')$q$, 'FORBIDDEN');
select t.logout();

select t.login('f0000000-0000-0000-0000-000000000001');
select public.update_company_contact('Calle Falsa 123', 'Santa Fe', 'Santa Fe', 'b@empresa.com', '3434999999', 'aaaaaaaa-0000-0000-0000-000000000001');
select t.logout();

select t.expect_eq((select address from public.public_company_contacts() where company_id = 'aaaaaaaa-0000-0000-0000-000000000001'), 'Calle Falsa 123', 'la plataforma edita cualquiera');
select t.expect_eq((select city from public.public_company_contacts() where company_id = 'aaaaaaaa-0000-0000-0000-000000000001'), 'Santa Fe', 'ciudad publica');
set role anon;
do $$ begin
  if (select count(*) from public.public_company_contacts() where company_id = 'aaaaaaaa-0000-0000-0000-000000000001') <> 1 then
    raise exception 'FALLA [lectura publica]';
  end if;
end $$;
reset role;
select 'PRUEBAS DE CONTACTO DE EMPRESA PASARON';
