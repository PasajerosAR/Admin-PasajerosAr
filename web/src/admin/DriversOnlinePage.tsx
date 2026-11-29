import { useEffect, useRef, useState } from 'react';
import L from 'leaflet';
import 'leaflet/dist/leaflet.css';
import { supabase } from '../lib/supabase';
import { friendly } from '../lib/errors';
import { must, useQuery } from '../lib/useQuery';
import { Loading, Notice, PageHead, formatTime, todayLocal } from '../ui';

type State = 'online' | 'no_signal' | 'offline';
interface Row {
  driver_id: string; full_name: string; legajo: string | null; state: State;
  lat: number | null; lng: number | null; accuracy_m: number | null; seen_at: string | null;
  shift_started_at: string | null; trip_id: string | null; trip_service: string | null; trip_route: string | null; trip_started_at: string | null;
}
interface TripOption {
  id: string; scheduled_departure: string; vehicle_id: string | null;
  vehicles: { internal_number: string } | null; services: { code: string } | null; service_departures: { routes: { name: string } | null } | null;
}
interface Zone { id: string; name: string; lat: number; lng: number; radius_m: number }
type Action = { kind: 'in' | 'out' | 'start' | 'end'; row: Row };

const STATE_LABEL: Record<State, string> = { online: 'En línea', no_signal: 'Sin señal', offline: 'Desconectado' };
const STATE_PILL: Record<State, string> = { online: 'ok', no_signal: 'warn', offline: 'info' };
const STATE_COLOR: Record<State, string> = { online: '#16a34a', no_signal: '#d97706', offline: '#94a3b8' };
const REFRESH_MS = 15_000;
const START: L.LatLngTuple = [-31.7333, -60.5236];

const since = (iso: string | null, now: number) => {
  if (!iso) return '-';
  const s = Math.max(0, Math.round((now - new Date(iso).getTime()) / 1000));
  return s < 60 ? `hace ${s} s` : s < 3600 ? `hace ${Math.floor(s / 60)} min` : formatTime(iso);
};

// Mapa chico: zonas de marcaje y la posición de cada conductor con la sesión iniciada.
function OnlineMap({ rows, zones, focus }: { rows: Row[]; zones: Zone[]; focus: Row | null }) {
  const el = useRef<HTMLDivElement>(null);
  const map = useRef<L.Map | null>(null);
  const layer = useRef<L.LayerGroup | null>(null);
  const fitted = useRef(false);
  useEffect(() => {
    if (!el.current || map.current) return;
    const m = L.map(el.current).setView(START, 13);
    L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png', {
      maxZoom: 19, attribution: '© colaboradores de <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>'
    }).addTo(m);
    layer.current = L.layerGroup().addTo(m);
    map.current = m;
    return () => { m.remove(); map.current = null; };
  }, []);
  useEffect(() => {
    const m = map.current, g = layer.current;
    if (!m || !g) return;
    g.clearLayers();
    const points: L.LatLngTuple[] = [];
    zones.forEach((z) => {
      L.circle([z.lat, z.lng], { radius: z.radius_m, color: '#0f5b8a', weight: 1.5, fillOpacity: 0.1 }).bindTooltip(z.name).addTo(g);
      points.push([z.lat, z.lng]);
    });
    rows.filter((r) => r.state !== 'offline' && r.lat !== null && r.lng !== null).forEach((r) => {
      L.circleMarker([r.lat as number, r.lng as number], { radius: 7, color: '#fff', weight: 2, fillColor: STATE_COLOR[r.state], fillOpacity: 1 })
        .bindTooltip(`${r.full_name}${r.legajo ? ` (${r.legajo})` : ''}`).addTo(g);
      points.push([r.lat as number, r.lng as number]);
    });
    if (!fitted.current && points.length > 0) {
      fitted.current = true;
      m.fitBounds(L.latLngBounds(points), { padding: [24, 24], maxZoom: 17 });
    }
  }, [rows, zones]);
  useEffect(() => {
    if (focus && focus.lat !== null && focus.lng !== null) map.current?.setView([focus.lat, focus.lng], 17);
  }, [focus]);
  return <div ref={el} className="online-map" />;
}

export function DriversOnlinePage() {
  const rows = useQuery(async () => must(await supabase.rpc('admin_drivers_online')) as Row[], []);
  const zones = useQuery(async () => must(await supabase.from('clock_zones').select('id,name,lat,lng,radius_m').eq('active', true)) as Zone[], []);
  const [now, setNow] = useState(() => Date.now());
  const [filter, setFilter] = useState<State | 'all'>('all');
  const [focus, setFocus] = useState<Row | null>(null);
  const [action, setAction] = useState<Action | null>(null);
  const [reason, setReason] = useState('');
  const [tripId, setTripId] = useState('');
  const [vehicleId, setVehicleId] = useState('');
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ kind: 'error' | 'ok'; text: string } | null>(null);

  const reload = rows.reload;
  useEffect(() => {
    const timer = window.setInterval(() => { setNow(Date.now()); reload(); }, REFRESH_MS);
    return () => window.clearInterval(timer);
  }, [reload]);

  const trips = useQuery(async () => action?.kind === 'start'
    ? must(await supabase.from('trips')
      .select('id,scheduled_departure,vehicle_id,vehicles(internal_number),services(code),service_departures(routes(name))')
      .eq('status', 'scheduled').eq('service_date', todayLocal()).order('scheduled_departure')) as unknown as TripOption[]
    : [], [action?.kind]);
  const vehicles = useQuery(async () => action?.kind === 'start'
    ? must(await supabase.from('vehicles').select('id,internal_number').in('status', ['available', 'assigned']).order('internal_number')) as { id: string; internal_number: string }[]
    : [], [action?.kind]);

  const list = rows.data ?? [];
  const count = (s: State) => list.filter((r) => r.state === s).length;
  const shown = filter === 'all' ? list : list.filter((r) => r.state === filter);
  const chosenTrip = (trips.data ?? []).find((t) => t.id === tripId) ?? null;

  const open = (kind: Action['kind'], row: Row) => { setAction({ kind, row }); setReason(''); setTripId(''); setVehicleId(''); setMsg(null); };
  const confirm = async () => {
    if (!action) return;
    setBusy(true); setMsg(null);
    const id = action.row.driver_id;
    const { error } = action.kind === 'start'
      ? await supabase.rpc('admin_start_trip_for_driver', { p_trip: tripId, p_driver: id, p_reason: reason, p_vehicle: chosenTrip?.vehicle_id ? null : vehicleId || null })
      : action.kind === 'end'
        ? await supabase.rpc('admin_end_trip', { p_trip: action.row.trip_id, p_ended_at: null, p_reason: reason })
        : await supabase.rpc('admin_punch_shift', { p_driver: id, p_kind: action.kind, p_reason: reason });
    setBusy(false);
    if (error) { setMsg({ kind: 'error', text: friendly(error) }); return; }
    setMsg({ kind: 'ok', text: action.kind === 'start' ? 'Servicio iniciado. Al conductor le aparece para continuar.'
      : action.kind === 'end' ? 'Servicio finalizado.' : action.kind === 'in' ? 'Entrada marcada.' : 'Salida marcada.' });
    setAction(null); reload();
  };
  const title = action ? { in: 'Marcar entrada', out: 'Marcar salida', start: 'Iniciar un servicio', end: 'Finalizar el servicio' }[action.kind] : '';

  return (
    <>
      <PageHead title="Conductores en línea" subtitle="Conductores con la sesión iniciada. Se actualiza solo cada 15 segundos." />
      {msg && <Notice kind={msg.kind}>{msg.text}</Notice>}
      {rows.error && <Notice kind="error">{rows.error}</Notice>}
      <div className="online-chips">
        {([['all', `Todos (${list.length})`], ['online', `En línea (${count('online')})`], ['no_signal', `Sin señal (${count('no_signal')})`], ['offline', `Desconectados (${count('offline')})`]] as [State | 'all', string][]).map(([key, label]) => (
          <button key={key} type="button" className={filter === key ? '' : 'secondary'} onClick={() => setFilter(key)}>{label}</button>
        ))}
      </div>
      {action && (
        <div className="card stack">
          <h2>{title} · {action.row.full_name}</h2>
          {action.kind === 'start' && (
            <label>Servicio de hoy
              <select value={tripId} onChange={(e) => setTripId(e.target.value)}>
                <option value="">Elegí un servicio</option>
                {(trips.data ?? []).map((t) => (
                  <option key={t.id} value={t.id}>{formatTime(t.scheduled_departure)} · #{t.services?.code ?? '-'} · {t.service_departures?.routes?.name ?? '-'}{t.vehicles ? ` · Interno ${t.vehicles.internal_number}` : ' · sin unidad'}</option>
                ))}
              </select>
            </label>
          )}
          {action.kind === 'start' && chosenTrip && !chosenTrip.vehicle_id && (
            <label>Unidad
              <select value={vehicleId} onChange={(e) => setVehicleId(e.target.value)}>
                <option value="">Elegí la unidad</option>
                {(vehicles.data ?? []).map((v) => <option key={v.id} value={v.id}>Interno {v.internal_number}</option>)}
              </select>
            </label>
          )}
          {action.kind === 'start' && (trips.data ?? []).length === 0 && !trips.loading && <p className="muted">No hay servicios programados para hoy.</p>}
          {action.kind === 'end' && <p className="muted">Se finaliza ahora ({action.row.trip_service ? `#${action.row.trip_service}` : 'servicio'} · {action.row.trip_route ?? '-'}).</p>}
          {(action.kind === 'in' || action.kind === 'out') && <p className="muted">Queda registrado como hecho por vos, sin foto y con la última posición del teléfono.</p>}
          <label>Motivo (queda registrado)
            <input value={reason} maxLength={200} onChange={(e) => setReason(e.target.value)} placeholder="Ej: no pudo marcar desde su celular" />
          </label>
          <div className="row">
            <button type="button" disabled={busy || reason.trim().length < 3 || (action.kind === 'start' && (!tripId || (!!chosenTrip && !chosenTrip.vehicle_id && !vehicleId)))} onClick={confirm}>{busy ? 'Guardando...' : 'Confirmar'}</button>
            <button type="button" className="secondary" onClick={() => setAction(null)}>Cancelar</button>
          </div>
        </div>
      )}
      <div className="online-layout">
        <div className="card">
          {rows.loading && rows.data === null ? <Loading /> : (
            <div className="table-wrap">
              <table>
                <thead><tr><th>Conductor</th><th>Estado</th><th>Jornada</th><th>Servicio activo</th><th>Acciones</th></tr></thead>
                <tbody>
                  {shown.map((r) => (
                    <tr key={r.driver_id} className={focus?.driver_id === r.driver_id ? 'sel-row' : ''}>
                      <td><b>{r.full_name}</b>{r.legajo && <><br /><small className="muted">Legajo {r.legajo}</small></>}</td>
                      <td><span className={`pill ${STATE_PILL[r.state]}`}>{STATE_LABEL[r.state]}</span>{r.state !== 'offline' && <><br /><small className="muted">{since(r.seen_at, now)}</small></>}</td>
                      <td>{r.shift_started_at ? <>Abierta<br /><small className="muted">desde {formatTime(r.shift_started_at)}</small></> : <span className="muted">Cerrada</span>}</td>
                      <td>{r.trip_id ? <>#{r.trip_service ?? '-'}<br /><small className="muted">{r.trip_route ?? '-'}</small></> : <span className="muted">-</span>}</td>
                      <td className="online-actions">
                        {r.lat !== null && r.state !== 'offline' && <button type="button" className="secondary" onClick={() => setFocus(r)}>Ver en mapa</button>}
                        {r.state !== 'offline' && !r.shift_started_at && <button type="button" className="secondary" onClick={() => open('in', r)}>Marcar entrada</button>}
                        {r.state !== 'offline' && r.shift_started_at && !r.trip_id && <button type="button" className="secondary" onClick={() => open('out', r)}>Marcar salida</button>}
                        {r.state !== 'offline' && !r.trip_id && <button type="button" onClick={() => open('start', r)}>Iniciar servicio</button>}
                        {r.trip_id && <button type="button" className="danger" onClick={() => open('end', r)}>Finalizar servicio</button>}
                      </td>
                    </tr>
                  ))}
                  {shown.length === 0 && <tr><td colSpan={5} className="muted">No hay conductores en este estado.</td></tr>}
                </tbody>
              </table>
            </div>
          )}
        </div>
        <div className="card online-map-card">
          <OnlineMap rows={list} zones={zones.data ?? []} focus={focus} />
          <small className="muted">Círculos: zonas de marcaje. Puntos: verde en línea, naranja sin señal.</small>
        </div>
      </div>
    </>
  );
}
