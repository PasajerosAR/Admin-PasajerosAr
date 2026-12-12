import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { supabase } from '../lib/supabase';
import { must, useQuery } from '../lib/useQuery';
import { useAuth } from '../auth/AuthProvider';
import { INCIDENT_LABEL, type IncidentKind } from '../lib/types';
import { punctualityMinutes } from '../lib/punctuality';
import { formatTime, todayLocal } from '../ui';
import { NavIcon } from './AdminLayout';
import { since } from './DriversOnlinePage';

interface TripRow {
  id: string; status: string; scheduled_departure: string; started_at: string | null; ended_at: string | null;
  vehicle_id: string | null; published_at: string | null;
  services: { code: string } | null; service_departures: { routes: { name: string } | null } | null;
}
interface IncidentRow {
  id: string; kind: IncidentKind; note: string | null; created_at: string;
  trips: { services: { code: string } | null } | null; profiles: { full_name: string } | null;
}
interface VehicleRow { id: string; internal_number: string; status: string }
interface OnlineRow { state: 'online' | 'no_signal' | 'offline' }
type Tone = 'info' | 'ok' | 'warn' | 'bad';
interface Note { id: string; tone: Tone; text: string; sub?: string; at: number }

const REFRESH_MS = 30_000;
// Minutos de tolerancia para considerar que una salida cumplió su horario (también marca "retraso" en las novedades)
const PUNCTUAL_TOLERANCE_MIN = 5;
const BRAND = `${import.meta.env.BASE_URL}brand/`;

// Trazos de 24 px de los iconos propios del Inicio (los del menú se reutilizan con NavIcon)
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
const Ico = ({ d }: { d: keyof typeof PATHS }) => (
  <svg className="nav-icon" viewBox="0 0 24 24" aria-hidden="true"><path d={PATHS[d]} /></svg>
);
const TONE_ICON: Record<Tone, keyof typeof PATHS> = { info: 'info', ok: 'check', warn: 'alert', bad: 'alert' };

// Accesos rápidos: se ofrecen solo los que el usuario puede abrir (misma regla que el menú lateral)
const QUICK: [string, string, string][] = [
  ['/admin/servicios', 'Gestionar servicios', 'services'], ['/admin/vehiculos', 'Control de unidades', 'fleet'], ['/admin/conductores', 'Conductores', 'fleet'],
  ['/admin/ventas/vender', 'Emitir pasajes', 'sell'], ['/admin/ventas/reportes', 'Ver reportes', 'sales'], ['/admin/datos-empresa', 'Datos de la empresa', 'admin'],
  ['/admin/gps', 'Seguimiento GPS', 'gps'], ['/admin/en-linea', 'Conductores en línea', 'operation']
];

const dayBefore = (ymd: string) => {
  const d = new Date(`${ymd}T12:00:00`);
  d.setDate(d.getDate() - 1);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
};

// Inicio del panel de empresa: resumen del día con datos reales del sistema (sin cifras inventadas).
export function HomeDashboard() {
  const { profile, can, blockedFeatures } = useAuth();
  const today = todayLocal();
  const isAdmin = profile?.role === 'company_admin';
  const sales = !blockedFeatures.includes('fares');
  const gps = !blockedFeatures.includes('gps');

  const trips = useQuery(async () => must(await supabase.from('trips')
    .select('id,status,scheduled_departure,started_at,ended_at,vehicle_id,published_at,services(code),service_departures(routes(name))')
    .eq('service_date', today).neq('status', 'cancelled').not('published_at', 'is', null).order('scheduled_departure')) as unknown as TripRow[], [today]);
  const vehicles = useQuery(async () => must(await supabase.from('vehicles').select('id,internal_number,status')) as VehicleRow[], []);
  const online = useQuery(async () => must(await supabase.rpc('admin_drivers_online')) as OnlineRow[], []);
  // Pasajes de los viajes de hoy y de ayer (para la variación); solo para quien administra ventas
  const tickets = useQuery(async () => {
    if (!isAdmin || !sales) return null;
    const count = async (day: string) => (await supabase.from('sale_tickets').select('id,trips!inner(service_date)', { count: 'exact', head: true })
      .eq('trips.service_date', day).neq('status', 'cancelled')).count ?? 0;
    return { today: await count(today), yesterday: await count(dayBefore(today)) };
  }, [today, isAdmin, sales]);
  const incidents = useQuery(async () => {
    const from = new Date(Date.now() - 24 * 3600 * 1000).toISOString();
    return must(await supabase.from('incidents').select('id,kind,note,created_at,trips(services(code)),profiles!driver_id(full_name)')
      .is('resolved_at', null).gte('created_at', from).order('created_at', { ascending: false }).limit(4)) as unknown as IncidentRow[];
  }, []);

  const [now, setNow] = useState(() => Date.now());
  const reloadTrips = trips.reload, reloadOnline = online.reload, reloadIncidents = incidents.reload;
  useEffect(() => {
    const timer = window.setInterval(() => { setNow(Date.now()); reloadTrips(); reloadOnline(); reloadIncidents(); }, REFRESH_MS);
    return () => window.clearInterval(timer);
  }, [reloadTrips, reloadOnline, reloadIncidents]);

  const list = trips.data ?? [];
  const running = list.filter((t) => t.status === 'in_progress');
  const unitsRunning = new Set(running.map((t) => t.vehicle_id).filter(Boolean)).size;
  const unitsTotal = (vehicles.data ?? []).filter((v) => !['maintenance', 'out_of_service', 'retired'].includes(v.status)).length;
  const driversOnline = (online.data ?? []).filter((r) => r.state === 'online').length;
  const upcoming = list.filter((t) => t.status === 'scheduled').slice(0, 5);
  const unitLabel = (id: string | null) => (vehicles.data ?? []).find((v) => v.id === id)?.internal_number ?? null;
  // Cumplimiento de horarios: salidas ya iniciadas hoy que no superaron la tolerancia
  const started = list.filter((t) => t.started_at);
  const onTime = started.filter((t) => punctualityMinutes(new Date(t.scheduled_departure), new Date(t.started_at!)) >= -PUNCTUAL_TOLERANCE_MIN).length;
  const compliance = started.length > 0 ? Math.round((onTime / started.length) * 100) : null;

  // Novedades del día armadas con eventos reales: salidas iniciadas, viajes finalizados, salidas sin iniciar e incidencias
  const notes: Note[] = [
    ...list.flatMap((t): Note[] => {
      const code = t.services?.code ?? '-';
      const out: Note[] = [];
      if (t.started_at) out.push({ id: `s${t.id}`, tone: 'info', text: `Servicio ${code}: salida iniciada`, at: new Date(t.started_at).getTime() });
      if (t.ended_at) out.push({ id: `e${t.id}`, tone: 'ok', text: `Servicio ${code}: viaje finalizado`, at: new Date(t.ended_at).getTime() });
      const due = new Date(t.scheduled_departure).getTime();
      if (t.status === 'scheduled' && now - due > PUNCTUAL_TOLERANCE_MIN * 60000) {
        out.push({ id: `l${t.id}`, tone: 'warn', text: `Retraso en servicio ${code}`, sub: `Sin iniciar, estaba programado a las ${formatTime(t.scheduled_departure)}`, at: due });
      }
      return out;
    }),
    ...(incidents.data ?? []).map((i): Note => ({
      id: i.id, tone: i.kind === 'panic' || i.kind === 'accident' ? 'bad' : 'warn',
      text: `${INCIDENT_LABEL[i.kind]}${i.trips?.services?.code ? ` · servicio ${i.trips.services.code}` : ''}`,
      sub: `${i.profiles?.full_name ?? ''}${i.note ? ` · ${i.note}` : ''}`, at: new Date(i.created_at).getTime()
    }))
  ].sort((a, b) => b.at - a.at).slice(0, 5);

  const quick = QUICK.filter(([, , need]) => need === 'admin' ? isAdmin : need === 'sell' ? (isAdmin || profile?.role === 'seller') && sales
    : need === 'sales' ? sales : need === 'gps' ? gps && can('operation') : can(need)).slice(0, 6);

  const firstName = (profile?.full_name ?? '').trim().split(/\s+/)[0];
  const dateLabel = new Date(now).toLocaleDateString('es-AR', { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric', timeZone: 'America/Argentina/Buenos_Aires' });
  const num = (n: number | null | undefined) => (n === null || n === undefined ? '-' : String(n));
  const change = tickets.data && tickets.data.yesterday > 0 ? Math.round(((tickets.data.today - tickets.data.yesterday) / tickets.data.yesterday) * 100) : null;

  return (
    <section className="home" aria-label="Resumen del día">
      <header className="home-hello">
        <div>
          <b>¡Hola{firstName ? `, ${firstName}` : ''}!</b>
          <span>Bienvenido al panel de administración</span>
        </div>
        <time className="home-date" dateTime={today}><Ico d="calendar" />{dateLabel.charAt(0).toUpperCase() + dateLabel.slice(1)}</time>
      </header>

      <div className="home-stats">
        <div className="home-stat tone-blue">
          <span className="home-stat-icon"><NavIcon to="/admin/vehiculos" /></span>
          <b>{num(trips.data ? unitsRunning : null)}</b><span className="home-stat-label">Unidades en servicio</span>
          <small><i className="home-dot" />{online.data ? `${driversOnline} conductores en línea` : (vehicles.data ? `de ${unitsTotal} unidades` : ' ')}</small>
        </div>
        {tickets.data && (
          <div className="home-stat tone-green">
            <span className="home-stat-icon"><Ico d="users" /></span>
            <b>{tickets.data.today}</b><span className="home-stat-label">Pasajeros hoy</span>
            <small>{change === null ? 'en los viajes de hoy' : <><Ico d={change >= 0 ? 'arrowUp' : 'arrowDown'} />{change >= 0 ? '+' : ''}{change}% vs. ayer</>}</small>
          </div>
        )}
        <div className="home-stat tone-orange">
          <span className="home-stat-icon"><Ico d="calendar" /></span>
          <b>{compliance === null ? '-' : `${compliance}%`}</b><span className="home-stat-label">Cumplimiento de horarios</span>
          <small>{compliance === null ? 'Sin salidas iniciadas' : <><Ico d="check" />{onTime} de {started.length} en horario</>}</small>
        </div>
        <div className="home-stat tone-violet">
          <span className="home-stat-icon"><NavIcon to="/admin/recorridos" /></span>
          <b>{num(trips.data ? running.length : null)}</b><span className="home-stat-label">Servicios activos</span>
          <small><NavIcon to="/admin/vehiculos" />En recorrido</small>
        </div>
      </div>

      {quick.length > 0 && (
        <div className="card home-quick">
          <div className="card-head"><h2><Ico d="rocket" />Accesos rápidos</h2></div>
          <div className="home-quick-grid">
            {quick.map(([to, label]) => (
              <Link key={to} to={to} className="home-quick-item">
                <NavIcon to={to} />
                <span>{label}</span>
              </Link>
            ))}
          </div>
        </div>
      )}

      <div className="home-columns">
        <div className="card">
          <div className="card-head">
            <h2><Ico d="clock" />Próximas salidas</h2>
            <button type="button" className="home-link" onClick={() => document.getElementById('operacion-del-dia')?.scrollIntoView({ behavior: 'smooth' })}>Ver operación del día</button>
          </div>
          {trips.data && upcoming.length === 0
            ? <p className="empty">No quedan salidas por iniciar hoy.</p>
            : (
              <div className="table-wrap">
                <table className="home-table">
                  <thead><tr><th>Hora</th><th>Servicio</th><th>Recorrido</th><th>Unidad</th></tr></thead>
                  <tbody>
                    {upcoming.map((t) => (
                      <tr key={t.id}>
                        <td><b className="home-time">{formatTime(t.scheduled_departure)}</b></td>
                        <td>{t.services?.code ?? '-'}</td>
                        <td><span className="home-route"><Ico d="pin" />{(t.service_departures?.routes?.name ?? '-').replace(' - ', ' → ')}</span></td>
                        <td>{unitLabel(t.vehicle_id) ? <span className="pill info">{unitLabel(t.vehicle_id)}</span> : <span className="muted">Sin asignar</span>}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
        </div>

        <div className="home-banner" style={{ backgroundImage: `url(${BRAND}banner-bus.svg)` }} aria-hidden="true">
          <b>Seguimos conectando personas</b>
        </div>

        <div className="card">
          <div className="card-head">
            <h2><Ico d="bell" />Notificaciones{notes.length > 0 && <span className="home-badge">{notes.length}</span>}</h2>
            {gps && can('operation') && <Link to="/admin/gps" className="home-link">Ver todas</Link>}
          </div>
          {notes.length === 0
            ? <p className="empty">Sin novedades por ahora.</p>
            : (
              <ul className="home-news">
                {notes.map((n) => (
                  <li key={n.id} className={n.tone}>
                    <span className="home-news-icon"><Ico d={TONE_ICON[n.tone]} /></span>
                    <span>
                      <b>{n.text}</b>
                      {n.sub && <small className="muted">{n.sub}</small>}
                    </span>
                    <small className="muted home-news-time">{since(new Date(n.at).toISOString(), now)}</small>
                  </li>
                ))}
              </ul>
            )}
        </div>
      </div>
      <span id="operacion-del-dia" />
    </section>
  );
}
