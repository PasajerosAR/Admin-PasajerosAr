import { useEffect, useState } from 'react';
import { NavLink, Outlet, useLocation } from 'react-router-dom';
import { useAuth } from '../auth/AuthProvider';
import { must, useQuery } from '../lib/useQuery';
import { supabase } from '../lib/supabase';
import type { PlatformPermission } from '../lib/types';
import { Notice, todayLocal } from '../ui';
import { fold } from '../lib/text';
import { ProfileMenu } from './ProfileMenu';

const PLATFORM_LINKS: [string, string, boolean][] = [
  ['/admin', 'Empresas', true],
  ['/admin/equipo', 'Equipo de plataforma', false],
  ['/admin/recorridos', 'Catálogo de recorridos', false],
  ['/admin/localidades', 'Localidades', false],
  ['/admin/gps', 'Seguimiento GPS', false],
  ['/admin/ventas/reportes', 'Reportes globales', false]
];
// Títulos de grupo del menú: se muestra antes del primer enlace de cada grupo
const PLATFORM_GROUPS: Record<string, string> = {
  '/admin': 'Empresas', '/admin/recorridos': 'Catálogo', '/admin/gps': 'Control'
};
const COMPANY_GROUPS: Record<string, string> = {
  '/admin': 'Día a día', '/admin/servicios': 'Servicios', '/admin/vehiculos': 'Flota y personal', '/admin/ventas': 'Ventas y cobros'
};
const LINKS: [string, string, boolean][] = [
  ['/admin', 'Inicio', true],
  ['/admin/gps', 'Seguimiento GPS', false],
  ['/admin/en-linea', 'Conductores en línea', false],
  ['/admin/servicios', 'Servicios', false],
  ['/admin/feriados', 'Feriados', false],
  ['/admin/recorridos', 'Recorridos', false],
  ['/admin/vehiculos', 'Flota', false],
  ['/admin/disposiciones', 'Disposiciones de asientos', false],
  ['/admin/conductores', 'Conductores', false],
  ['/admin/marcajes', 'Marcajes', false],
  ['/admin/zonas-marcaje', 'Zonas de marcaje', false],
  ['/admin/ventas', 'Resumen de ventas', false],
  ['/admin/ventas/vender', 'Ventanilla', false],
  ['/admin/ventas/pasajes', 'Pasajes', false],
  ['/admin/ventas/abonos', 'Abonos', false],
  ['/admin/ventas/caja', 'Cierre de caja', false],
  ['/admin/ventas/tarifas', 'Tarifas', false],
  ['/admin/ventas/franjas', 'Franjas horarias', false],
  ['/admin/ventas/mercadopago', 'Mercado Pago', false],
  ['/admin/ventas/usuarios', 'Usuarios de empresa', false],
  ['/admin/datos-empresa', 'Datos de la empresa', false],
  ['/admin/ventas/permisos', 'Permisos', false],
  ['/admin/ventas/reportes', 'Reportes de ventas', false]
];
const SELLER_LINKS: [string, string, boolean][] = [
  ['/admin/ventas/vender', 'Ventanilla', false],
  ['/admin/ventas/pasajes', 'Pasajes', false],
  ['/admin/ventas/abonos', 'Abonos', false],
  ['/admin/ventas/caja', 'Cierre de caja', false],
  ['/admin/ventas/reportes', 'Reportes de ventas', false]
];
const SUPPORT_LINKS: [string, string, boolean][] = [
  ['/admin/ventas/pasajes', 'Pasajes', false],
  ['/admin/ventas/reportes', 'Reportes de ventas', false]
];
// Enlaces que habilita cada sección de permisos (Tráfico, Vendedor y Atención según lo que configure el Administrador)
const SECTION_LINKS: Record<string, string[]> = {
  operation: ['/admin', '/admin/gps', '/admin/en-linea'],
  services: ['/admin/servicios', '/admin/feriados', '/admin/recorridos'],
  fleet: ['/admin/vehiculos', '/admin/disposiciones', '/admin/conductores', '/admin/marcajes', '/admin/zonas-marcaje'],
  fares: ['/admin/ventas/tarifas', '/admin/ventas/franjas']
};
const STAFF_LINKS: [string, string, boolean, PlatformPermission['section']][] = [
  ['/admin/empresas', 'Empresas', false, 'companies'],
  ['/admin/gps', 'Seguimiento GPS', false, 'gps'],
  ['/admin/recorridos', 'Catálogo de recorridos', false, 'routes'],
  ['/admin/localidades', 'Localidades', false, 'places'],
  ['/admin/ventas/reportes', 'Reportes globales', false, 'reports']
];

// Iconos del menú (trazos simples de 24 px); los enlaces sin icono usan el de "documento".
const ICONS: Record<string, string> = {
  '/admin': 'M4 5h7v7H4zM13 5h7v4h-7zM13 11h7v8h-7zM4 14h7v5H4z',
  '/admin/empresas': 'M4 20V6l8-3 8 3v14M9 20v-5h6v5M8 9h2M14 9h2M8 12h2M14 12h2',
  '/admin/equipo': 'M9 11a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM3 19c0-3 3-5 6-5s6 2 6 5M16 6a3 3 0 0 1 0 5M18 14c2 .6 3 2.3 3 5',
  '/admin/gps': 'M12 21s7-6.2 7-11.5a7 7 0 0 0-14 0C5 14.800 12 21 12 21zM12 12a2.500 2.500 0 1 0 0-5 2.500 2.500 0 0 0 0 5z',
  '/admin/en-linea': 'M12 12a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM5 20c0-3.500 3-5.500 7-5.500s7 2 7 5.500M4 9a8 8 0 0 1 16 0',
  '/admin/servicios': 'M4 6h16M4 12h16M4 18h10',
  '/admin/recorridos': 'M6 19a2 2 0 1 0 0-4 2 2 0 0 0 0 4zM18 9a2 2 0 1 0 0-4 2 2 0 0 0 0 4zM8 17h6a3 3 0 0 0 0-6h-4a3 3 0 0 1 0-6h6',
  '/admin/localidades': 'M12 21s6-5.400 6-10a6 6 0 0 0-12 0c0 4.600 6 10 6 10zM12 13a2 2 0 1 0 0-4 2 2 0 0 0 0 4z',
  '/admin/vehiculos': 'M4 16V7a2 2 0 0 1 2-2h12a2 2 0 0 1 2 2v9M3 16h18v2H3zM7 21v-3M17 21v-3M4 11h16',
  '/admin/disposiciones': 'M5 4h5v5H5zM14 4h5v5h-5zM5 13h5v5H5zM14 13h5v5h-5z',
  '/admin/conductores': 'M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4 21c0-4 3.500-6 8-6s8 2 8 6',
  '/admin/marcajes': 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 7v5l3 2',
  '/admin/zonas-marcaje': 'M12 21s6-5.400 6-10a6 6 0 0 0-12 0c0 4.600 6 10 6 10zM9 11l2 2 4-4',
  '/admin/ventas': 'M5 20V10M12 20V4M19 20v-7',
  '/admin/ventas/franjas': 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 7v5l3 2',
  '/admin/ventas/vender': 'M3 7h18v10H3zM3 11h18M7 15h3',
  '/admin/ventas/pasajes': 'M4 8a2 2 0 0 0 0 4v4h16v-4a2 2 0 0 1 0-4V6H4zM14 6v12',
  '/admin/ventas/abonos': 'M4 6h16v12H4zM4 10h16M8 14h3',
  '/admin/ventas/caja': 'M4 7h16v12H4zM8 7V5h8v2M12 11v4M10 13h4',
  '/admin/ventas/tarifas': 'M20 12l-8 8-9-9V4h7zM8 8h.01',
  '/admin/ventas/mercadopago': 'M3 8h18v10H3zM3 12h18M16 15h2',
  '/admin/datos-empresa': 'M4 21V7l8-4 8 4v14M9 21v-6h6v6M9 10h.01M15 10h.01',
  '/admin/ventas/permisos': 'M12 3l7 3v5c0 5-3 8-7 10-4-2-7-5-7-10V6zM9 12l2 2 4-4',
  '/admin/ventas/usuarios': 'M9 11a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM3 19c0-3 3-5 6-5s6 2 6 5M17 8v6M14 11h6',
  '/admin/ventas/reportes': 'M6 3h9l4 4v14H6zM14 3v5h5M9 13h7M9 17h7'
};
export function NavIcon({ to }: { to: string }) {
  return <svg className="nav-icon" viewBox="0 0 24 24" aria-hidden="true"><path d={ICONS[to] ?? 'M6 3h9l4 4v14H6zM14 3v5h5'} /></svg>;
}

export function AdminLayout() {
  const { profile, signOut, blockedFeatures, permissions: mySections } = useAuth();
  const [menuOpen, setMenuOpen] = useState(false);   // menú desplegable (solo se usa en pantallas chicas)
  const [navHidden, setNavHidden] = useState(false);  // menú lateral oculto en pantallas grandes
  const { pathname } = useLocation();
  const [query, setQuery] = useState('');
  useEffect(() => { setMenuOpen(false); setQuery(''); }, [pathname]);
  const platform = profile?.role === 'platform_admin';
  const companyCode = useQuery(async () => profile?.company_id && ['company_admin', 'traffic', 'seller'].includes(profile.role)
    ? must(await supabase.from('companies').select('login_code').eq('id', profile.company_id).single()) as { login_code: string }
    : null, [profile?.company_id, profile?.role]);
  const permissions = useQuery(async () => profile?.role === 'platform_staff'
    ? must(await supabase.from('platform_permissions').select('section,can_edit')) as Pick<PlatformPermission, 'section' | 'can_edit'>[]
    : [], [profile?.role]);
  const staffSections = new Set((permissions.data ?? []).map((permission) => permission.section));
  const staffLinks = STAFF_LINKS.filter(([, , , section]) => staffSections.has(section) || staffSections.has('all'));
  // Secciones que la empresa no tiene habilitadas (bloqueadas por el administrador general)
  const enabled = (links: [string, string, boolean][]) => links.filter(([to]) => !(
    (to === '/admin/gps' && blockedFeatures.includes('gps')) || (to.startsWith('/admin/ventas') && blockedFeatures.includes('fares')) || ((to === '/admin/marcajes' || to === '/admin/zonas-marcaje') && blockedFeatures.includes('clock'))
  ));
  // Base del rol + secciones habilitadas en "Permisos", en el orden del menú completo
  const extraLinks = (role: string, sections: string[]) => {
    const base = role === 'seller' ? SELLER_LINKS : role === 'support' ? SUPPORT_LINKS : [];
    const extra = new Set(sections.flatMap((section) => SECTION_LINKS[section] ?? []));
    return LINKS.filter(([to]) => extra.has(to) || base.some(([b]) => b === to));
  };
  const links = platform ? PLATFORM_LINKS
    : profile?.role === 'platform_staff' ? staffLinks
      : profile?.role === 'company_admin' ? enabled(LINKS)
        : (profile?.role === 'seller' || profile?.role === 'support' || profile?.role === 'traffic') ? enabled(extraLinks(profile.role, mySections))
          : [];
  const groups = platform ? PLATFORM_GROUPS : (profile?.role === 'company_admin' || profile?.role === 'traffic') ? COMPANY_GROUPS : {};
  const title = platform ? 'Administración general'
    : profile?.role === 'platform_staff' ? 'Equipo de plataforma'
      : profile?.role === 'traffic' ? 'Tráfico'
      : profile?.role === 'support' ? 'Atención al cliente (solo lectura)'
        : profile?.role === 'seller' ? 'Ventas'
          : 'Administrador';
  // Grupos plegables: se recuerda cuáles dejó cerrados; el grupo de la sección actual y las búsquedas siempre se ven
  const [closed, setClosed] = useState<string[]>(() => { try { return JSON.parse(localStorage.getItem('admin-nav-closed') ?? '[]') as string[]; } catch { return []; } });
  const toggleGroup = (name: string) => setClosed((prev) => {
    const next = prev.includes(name) ? prev.filter((x) => x !== name) : [...prev, name];
    try { localStorage.setItem('admin-nav-closed', JSON.stringify(next)); } catch { /* sin almacenamiento: queda solo en esta sesión */ }
    return next;
  });
  const q = fold(query);
  const shown = q ? links.filter(([, label]) => fold(label).includes(q)) : links;
  // sección actual: el enlace más específico que coincide con la ruta
  const navGroups: { title: string; items: (readonly [string, string, boolean, ...unknown[]])[] }[] = [];
  shown.forEach((link) => {
    if (groups[link[0]] || navGroups.length === 0) navGroups.push({ title: groups[link[0]] ?? '', items: [] });
    navGroups[navGroups.length - 1].items.push(link);
  });
  const currentTo = [...links].filter(([to, , end]) => (end ? pathname === to : pathname === to || pathname.startsWith(to + '/')))
    .sort((a, b) => b[0].length - a[0].length)[0]?.[0] ?? '';
  const current = [...links].filter(([to, , end]) => (end ? pathname === to : pathname === to || pathname.startsWith(to + '/')))
    .sort((a, b) => b[0].length - a[0].length)[0]?.[1] ?? title;
  // grupo del menú al que pertenece la sección actual (migas de pan del encabezado)
  const currentGroup = (() => {
    let g = '';
    for (const [to] of links) { if (groups[to]) g = groups[to]; if (to === currentTo) return g; }
    return '';
  })();
  // encabezado del Inicio de empresa: saludo y fecha
  const home = pathname === '/admin' && !!profile?.company_id && profile.role !== 'platform_staff';
  const firstName = (profile?.full_name ?? '').trim().split(/\s+/)[0];
  const dateLabel = new Date().toLocaleDateString('es-AR', { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric', timeZone: 'America/Argentina/Buenos_Aires' });
  return (
    <div className={`admin${navHidden ? ' nav-collapsed' : ''}`}>
      <nav id="admin-nav" className={menuOpen ? 'open' : ''} aria-label="Menú del panel" style={{ '--skyline': `url(${import.meta.env.BASE_URL}brand/silueta-ciudad.svg)` } as React.CSSProperties}>
        <div className="who">
          <img className="brand-logo" src={`${import.meta.env.BASE_URL}brand/logo-bus.svg`} alt="" />
          <b>Pasajeros<span>AR</span></b>
          <span className="brand-tag">Transporte de pasajeros</span>
          <small>{profile?.full_name}<br />{title}</small>
          {companyCode.data?.login_code && <small className="company-login-code">ID Empresa: {companyCode.data.login_code}</small>}
        </div>
        <input type="search" className="nav-search" placeholder="Buscar sección…" aria-label="Buscar sección del menú" value={query} onChange={(e) => setQuery(e.target.value)} />
        {navGroups.map((group) => {
          const open = !!q || !group.title || !closed.includes(group.title) || group.items.some(([to]) => to === currentTo);
          return (
            <div key={group.title || 'todo'} className="nav-block">
              {!q && group.title && (
                <button type="button" className="nav-group" aria-expanded={open} onClick={() => toggleGroup(group.title)}>
                  <span>{group.title}</span><svg viewBox="0 0 24 24" aria-hidden="true"><path d={open ? 'M6 9l6 6 6-6' : 'M9 6l6 6-6 6'} /></svg>
                </button>
              )}
              {open && group.items.map(([to, label, end]) => (
                <NavLink key={to} to={to} end={end} className={({ isActive }) => (isActive ? 'active' : '')}><NavIcon to={to} />{label}</NavLink>
              ))}
            </div>
          );
        })}
        {q && shown.length === 0 && <span className="nav-empty">Sin resultados</span>}
        <a href="#salir" className="nav-exit" onClick={(e) => { e.preventDefault(); void signOut(); }}><svg className="nav-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="M9 4H5v16h4M16 8l4 4-4 4M20 12H9" /></svg>Cerrar sesión</a>
      </nav>
      <div className="admin-body">
        <header className={`admin-topbar${home ? ' home-top' : ''}`}>
          <button type="button" className="menu-toggle secondary" aria-expanded={menuOpen} aria-controls="admin-nav" onClick={() => setMenuOpen((v) => !v)}>
            <svg viewBox="0 0 24 24" aria-hidden="true">{menuOpen ? <path d="M6 6l12 12M18 6 6 18" /> : <path d="M4 7h16M4 12h16M4 17h16" />}</svg>
            Menú
          </button>
          <button type="button" className="nav-collapse" aria-label={navHidden ? 'Mostrar el menú lateral' : 'Ocultar el menú lateral'} aria-pressed={navHidden} onClick={() => setNavHidden((v) => !v)}>
            <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 7h16M4 12h16M4 17h16" /></svg>
          </button>
          {home && (
            <div className="home-greet">
              <b>¡Hola{firstName ? `, ${firstName}` : ''}!</b>
              <span>Bienvenido al panel de administración</span>
            </div>
          )}
          <span className="admin-topbar-title">{currentGroup && currentGroup !== current && <>{currentGroup} / </>}<b>{current}</b></span>
          {home && <time className="home-date" dateTime={todayLocal()}>{dateLabel.charAt(0).toUpperCase() + dateLabel.slice(1)}</time>}
        </header>
        <ProfileMenu />
        <main>
          {profile?.role === 'platform_staff' && permissions.error && <Notice kind="error">{permissions.error}</Notice>}
          <Outlet />
        </main>
      </div>
    </div>
  );
}
