\set ON_ERROR_STOP on
-- nombre para el saludo y accesos rápidos del Inicio por empresa
select t.login('a1000000-0000-0000-0000-000000000001');
select t.expect_eq((select home_quick_links from public.companies where id = 'aaaaaaaa-0000-0000-0000-000000000001'), '{}'::text[], 'por defecto sin accesos elegidos');
select public.set_company_home_quick_links(array['/admin/servicios', '/admin/ventas/reportes']);
select t.expect_eq((select home_quick_links from public.companies where id = 'aaaaaaaa-0000-0000-0000-000000000001'), array['/admin/servicios', '/admin/ventas/reportes'], 'se guarda el orden elegido');
select t.expect_fail($q$select public.set_company_home_quick_links(array['https://sitio-malo.com'])$q$, 'LINK_INVALID');
select t.expect_fail($q$select public.set_company_home_quick_links(array['/admin/a','/admin/b','/admin/c','/admin/d','/admin/e','/admin/f','/admin/g','/admin/h','/admin/i'])$q$, 'LINKS_TOO_MANY');
select public.set_company_home_quick_links('{}');
select t.expect_eq((select home_quick_links from public.companies where id = 'aaaaaaaa-0000-0000-0000-000000000001'), '{}'::text[], 'restablecer deja la lista vacia');
select public.set_my_display_name('  Emanuel ');
select t.expect_eq((select display_name from public.profiles where id = 'a1000000-0000-0000-0000-000000000001'), 'Emanuel', 'nombre del saludo sin espacios sobrantes');
select public.set_my_display_name('   ');
select t.expect_eq((select display_name from public.profiles where id = 'a1000000-0000-0000-0000-000000000001'), null::text, 'vacio vuelve a usar el nombre completo');
select t.logout();

select t.login('a2000000-0000-0000-0000-000000000001');
select t.expect_fail($q$select public.set_company_home_quick_links(array['/admin/servicios'])$q$, 'FORBIDDEN');
select t.logout();
select 'PRUEBAS DE NOMBRE Y ACCESOS RAPIDOS PASARON';
