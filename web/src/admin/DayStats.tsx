import { createContext, useContext, useEffect, useState, type ReactNode } from 'react';
import { supabase } from '../lib/supabase';
import { must, useQuery } from '../lib/useQuery';
import { useAuth } from '../auth/AuthProvider';
import { INCIDENT_LABEL, type IncidentKind } from '../lib/types';
import { punctualityMinutes } from '../lib/punctuality';
import { formatTime, todayLocal } from '../ui';

export interface TripRow {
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
export type Tone = 'info' | 'ok' | 'warn' | 'bad';
export interface Note { id: string; tone: Tone; text: string; sub?: string; at: number }
export type QuickLink = readonly [to: string, label: string];

const REFRESH_MS = 30_000;
// Minutos de tolerancia para considerar que una salida cumplió su horario (también marca "retraso" en las novedades)
const PUNCTUAL_TOLERANCE_MIN = 5;
// Accesos rápidos que se muestran mientras la empresa no elija los suyos en Configuración
const DEFAULT_QUICK = ['/admin/servicios', '/admin/vehiculos', '/admin/conductores', '/admin/ventas/vender', '/admin/ventas/reportes', '/admin/datos-empresa', '/admin/gps', '/admin/en-linea'];
export const MAX_QUICK = 8;

// Lista final de accesos: los elegidos por la empresa (o los predeterminados), solo los que el usuario puede abrir
export const resolveQuick = (chosen: string[], links: readonly QuickLink[]): QuickLink[] => {
  const label = new Map(links);
  return (chosen.length ? chosen : DEFAULT_QUICK).filter((to) => label.has(to)).slice(0, chosen.length ? MAX_QUICK : 6).map((to) => [to, label.get(to)!] as const);
};

const dayAfter = (ymd: string) => {
  const d = new Date(`${ymd}T12:00:00`);
  d.setDate(d.getDate() + 1);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
};

const dayBefore = (ymd: string) => {
  const d = new Date(`${ymd}T12:00:00`);
  d.setDate(d.getDate() - 1);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
};

function useDayStatsData(links: readonly QuickLink[]) {
  const { profile, blockedFeatures } = useAuth();
  const today = todayLocal();
  const isAdmin = profile?.role === 'company_admin';
  const sales = !blockedFeatures.includes('fares');
  const gps = !blockedFeatures.includes('gps');

  const trips = useQuery(async () => must(await supabase.from('trips')
    .select('id,status,scheduled_departure,started_at,ended_at,vehicle_id,published_at,services(code),service_departures(routes(name))')
    .eq('service_date', today).neq('status', 'cancelled').not('published_at', 'is', null).order('scheduled_departure')) as unknown as TripRow[], [today]);
  // Salidas publicadas de mañana: completan "Próximas salidas" cuando hoy ya no quedan o pasa la medianoche
  const tomorrow = useQuery(async () => must(await supabase.from('trips')
    .select('id,status,scheduled_departure,started_at,ended_at,vehicle_id,published_at,services(code),service_departures(routes(name))')
    .eq('service_date', dayAfter(today)).eq('status', 'scheduled').not('published_at', 'is', null).order('scheduled_departure').limit(5)) as unknown as TripRow[], [today]);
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
  const chosenQuery = useQuery(async () => profile?.company_id
    ? (must(await supabase.from('companies').select('home_quick_links').eq('id', profile.company_id).single()) as { home_quick_links: string[] }).home_quick_links
    : [], [profile?.company_id]);

  const [now, setNow] = useState(() => Date.now());
  const reloadTomorrow = tomorrow.reload, reloadTrips = trips.reload, reloadOnline = online.reload, reloadIncidents = incidents.reload;
  useEffect(() => {
    const timer = window.setInterval(() => { setNow(Date.now()); reloadTrips(); reloadTomorrow(); reloadOnline(); reloadIncidents(); }, REFRESH_MS);
    return () => window.clearInterval(timer);
  }, [reloadTrips, reloadTomorrow, reloadOnline, reloadIncidents]);

  const list = trips.data ?? [];
  const running = list.filter((t) => t.status === 'in_progress');
  const unitsTotal = (vehicles.data ?? []).filter((v) => !['maintenance', 'out_of_service', 'retired'].includes(v.status)).length;
  const driversOnline = (online.data ?? []).filter((r) => r.state === 'online').length;
  // Cumplimiento de horarios: salidas ya iniciadas hoy que no superaron la tolerancia
  const started = list.filter((t) => t.started_at);
  const onTime = started.filter((t) => punctualityMinutes(new Date(t.scheduled_departure), new Date(t.started_at!)) >= -PUNCTUAL_TOLERANCE_MIN).length;
  const change = tickets.data && tickets.data.yesterday > 0 ? Math.round(((tickets.data.today - tickets.data.yesterday) / tickets.data.yesterday) * 100) : null;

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

  const chosen = chosenQuery.data ?? [];
  return {
    today, now, isAdmin, sales, gps,
    tripsLoaded: !!trips.data, vehiclesLoaded: !!vehicles.data, onlineLoaded: !!online.data,
    unitsRunning: new Set(running.map((t) => t.vehicle_id).filter(Boolean)).size, unitsTotal,
    servicesRunning: running.length, driversOnline,
    upcoming: [...list, ...(tomorrow.data ?? [])].filter((t) => t.status === 'scheduled' && new Date(t.scheduled_departure).getTime() >= now).sort((a, b) => a.scheduled_departure.localeCompare(b.scheduled_departure)).slice(0, 5),
    unitLabel: (id: string | null) => (vehicles.data ?? []).find((v) => v.id === id)?.internal_number ?? null,
    startedCount: started.length, onTime, compliance: started.length > 0 ? Math.round((onTime / started.length) * 100) : null,
    tickets: tickets.data ?? null, change, notes,
    links, chosen, quick: resolveQuick(chosen, links), reloadQuick: chosenQuery.reload
  };
}
type DayStats = ReturnType<typeof useDayStatsData>;

const Ctx = createContext<DayStats | null>(null);

// Datos del día compartidos por el Inicio, la barra resumen de las demás pantallas y Configuración (se consultan una sola vez)
export function DayStatsProvider({ links, children }: { links: readonly QuickLink[]; children: ReactNode }) {
  return <Ctx.Provider value={useDayStatsData(links)}>{children}</Ctx.Provider>;
}
export function useDayStats(): DayStats {
  const value = useContext(Ctx);
  if (!value) throw new Error('useDayStats fuera de DayStatsProvider');
  return value;
}
