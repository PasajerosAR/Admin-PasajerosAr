// Iconos del panel: los del menú (por ruta) y los propios del Inicio (por nombre). Trazos de 24 px.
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
  '/admin/configuracion': 'M4 6h9M17 6h3M4 12h3M11 12h9M4 18h11M19 18h1M15 4v4M9 10v4M17 16v4',
  '/admin/ventas/reportes': 'M6 3h9l4 4v14H6zM14 3v5h5M9 13h7M9 17h7'
};
export function NavIcon({ to }: { to: string }) {
  return <svg className="nav-icon" viewBox="0 0 24 24" aria-hidden="true"><path d={ICONS[to] ?? 'M6 3h9l4 4v14H6zM14 3v5h5'} /></svg>;
}

const PATHS = {
  users: 'M16 19v-1.5a3.5 3.5 0 00-3.5-3.5h-5A3.5 3.5 0 004 17.5V19M10 11a3 3 0 100-6 3 3 0 000 6zM20 19v-1.5a3.5 3.5 0 00-2.5-3.35M15 5.2a3 3 0 010 5.6',
  calendar: 'M5 5h14v15H5zM5 9h14M9 3v4M15 3v4M9 14l2 2 4-4',
  rocket: 'M5 15c-1.5 1-2 4-2 4s3-.5 4-2M12 15l-3-3M9 12c1-4 4-8 11-8 0 7-4 10-8 11M9 12l-4 .5M12 15l-.5 4M15.5 8.5h.01',
  clock: 'M12 21a9 9 0 100-18 9 9 0 000 18zM12 7v5l3 2',
  bell: 'M6 16v-5a6 6 0 1112 0v5l1.5 2h-15zM10 20a2 2 0 004 0',
  pin: 'M12 21s-6-5.5-6-10a6 6 0 0112 0c0 4.5-6 10-6 10zM12 12a2 2 0 100-4 2 2 0 000 4z',
  info: 'M12 21a9 9 0 100-18 9 9 0 000 18zM12 11v5M12 8h.01',
  check: 'M12 21a9 9 0 100-18 9 9 0 000 18zM8 12l3 3 5-6',
  alert: 'M12 4l9 16H3zM12 10v4M12 17h.01',
  arrowUp: 'M12 19V5M6 11l6-6 6 6',
  arrowDown: 'M12 5v14M6 13l6 6 6-6'
};
export type IcoName = keyof typeof PATHS;
export const Ico = ({ d }: { d: IcoName }) => (
  <svg className="nav-icon" viewBox="0 0 24 24" aria-hidden="true"><path d={PATHS[d]} /></svg>
);
