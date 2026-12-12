import { useEffect, useRef, useState } from 'react';
import L from 'leaflet';
import 'leaflet/dist/leaflet.css';
import { supabase } from '../lib/supabase';
import { errorCode, friendly } from '../lib/errors';
import { DAY_TYPES, DAY_TYPE_LABEL, dayTypeOf, type DayType } from '../lib/dayType';
import type { ServiceDeparture } from '../lib/types';
import { must, useQuery } from '../lib/useQuery';
import { Loading, Notice, PageHead, formatDateTime, todayLocal } from '../ui';

type State = 'online' | 'no_signal' | 'offline';
interface Row {
  driver_id: string; full_name: string; legajo: string | null; state: State;
  lat: number | null; lng: number | null; accuracy_m: number | null; seen_at: string | null;
  shift_started_at: string | null; trip_id: string | null; trip_service: string | null; trip_route: string | null; trip_started_at: string | null;
}
interface Zone { id: string; name: string; lat: number; lng: number; radius_m: number }
type Action = { kind: 'in' | 'out' | 'end'; row: Row };

const STATE_LABEL: Record<State, string> = { online: 'En línea', no_signal: 'Sin señal', offline: 'Desconectado' };
const STATE_PILL: Record<State, string> = { online: 'ok', no_signal: 'warn', offline: 'info' };
const STATE_COLOR: Record<State, string> = { online: '#16a34a', no_signal: '#d97706', offline: '#94a3b8' };
const REFRESH_MS = 15_000;
const START: L.LatLngTuple = [-31.7333, -60.5236];

export const since = (iso: string | null, now: number) => {
  if (!iso) return '-';
  const s = Math.max(0, Math.round((now - new Date(iso).getTime()) / 1000));
  return s < 60 ? `hace ${s} s` : s < 3600 ? `hace ${Math.floor(s / 60)} min` : formatDateTime(iso);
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

// Iniciar un servicio a un conductor: igual que en la app del conductor (tipo de día, fecha, servicio, sentido, salida y unidad).
function StartServiceForm({ row, onDone, onCancel }: { row: Row; onDone: (text: string) => void; onCancel: () => void }) {
  const [date, setDate] = useState(todayLocal);
  const [dayType, setDayType] = useState<DayType>(() => dayTypeOf(new Date(`${todayLocal()}T12:00:00`)));
  const [serviceId, setServiceId] = useState('');
  const [routePick, setRoutePick] = useState<string | null>(null);
  const [depPick, setDepPick] = useState<string | null>(null);
  const [vehicleId, setVehicleId] = useState('');
  const [touched, setTouched] = useState(false);
  const [reason, setReason] = useState('');
  const [needReason, setNeedReason] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const services = useQuery(async () => must(await supabase.from('services').select('id,code').eq('active', true).order('code')) as { id: string; code: string }[], []);
  const allDeps = useQuery(async () => must(await supabase.from('service_departures').select('id,service_id,route_id,departure_time,next_day,day_types').eq('active', true).order('departure_time')) as ServiceDeparture[], []);
  const routes = useQuery(async () => must(await supabase.from('routes').select('id,name')) as { id: string; name: string }[], []);
  const vehicles = useQuery(async () => must(await supabase.from('vehicles').select('id,internal_number,plate,status').order('internal_number')) as { id: string; internal_number: string; plate: string; status: string }[], []);
  const compat = useQuery(async () => must(await supabase.rpc('service_layout_vehicles')) as Record<string, string[]>, []);
  const assigned = useQuery(async () => serviceId
    ? must(await supabase.rpc('service_assigned_vehicles', { p_service: serviceId, p_date: date })) as { departure_id: string; vehicle_id: string }[]
    : [], [serviceId, date]);

  const available = (services.data ?? []).filter((x) => (allDeps.data ?? []).some((d) => d.service_id === x.id && d.day_types.includes(dayType)));
  const forType = (allDeps.data ?? []).filter((d) => d.service_id === serviceId && d.day_types.includes(dayType));
  const routeIds = [...new Set(forType.map((d) => d.route_id))];
  const sentido = routePick && routeIds.includes(routePick) ? routePick : routeIds[0] ?? null;
  const options = forType.filter((d) => d.route_id === sentido);
  const picked = options.find((d) => d.id === depPick) ?? options[0] ?? null;
  const routeName = (id: string | null) => routes.data?.find((x) => x.id === id)?.name ?? '-';
  const allowed = serviceId ? compat.data?.[serviceId] : undefined;
  const free = (vehicles.data ?? []).filter((v) => !['maintenance', 'out_of_service', 'retired'].includes(v.status) && (!allowed || allowed.includes(v.id)));
  const assignedId = (assigned.data ?? []).find((t) => t.departure_id === picked?.id)?.vehicle_id ?? null;
  const assignedVehicle = (vehicles.data ?? []).find((v) => v.id === assignedId) ?? null;
  const assignedUsable = !!assignedVehicle && free.some((v) => v.id === assignedVehicle.id);

  useEffect(() => { if (assignedId && assignedUsable && !touched) setVehicleId(assignedId); }, [assignedId, assignedUsable, touched]);
  useEffect(() => { if (vehicleId && vehicles.data && compat.data && !free.some((v) => v.id === vehicleId)) setVehicleId(''); }, [serviceId, vehicles.data, compat.data]); // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { if (allDeps.data && serviceId && !available.some((x) => x.id === serviceId)) setServiceId(''); }, [dayType, allDeps.data]); // eslint-disable-line react-hooks/exhaustive-deps

  const changeDate = (value: string) => {
    setDate(value);
    if (value) { const [y, m, d] = value.split('-').map(Number); setDayType(dayTypeOf(new Date(y, m - 1, d))); }
    setRoutePick(null); setDepPick(null); setNeedReason(false);
  };
  const ready = !!(serviceId && picked && date && vehicleId && free.some((v) => v.id === vehicleId) && (!needReason || reason.trim().length >= 3));
  const confirm = async () => {
    if (!picked) return;
    setBusy(true); setError(null);
    const { error: e } = await supabase.rpc('admin_start_service_for_driver', {
      p_driver: row.driver_id, p_service: serviceId, p_departure: picked.id, p_day_type: dayType, p_vehicle: vehicleId,
      p_reason: reason.trim() || null, p_service_date: date
    });
    setBusy(false);
    if (e) { setNeedReason(errorCode(e) === 'REASON_REQUIRED'); setError(friendly(e)); return; }
    onDone('Servicio iniciado. A la app del conductor le llega solo para continuar.');
  };

  return (
    <div className="card stack">
      <h2>Iniciar servicio · {row.full_name}</h2>
      {error && <Notice kind="error">{error}</Notice>}
      <div>
        <div className="muted">Tipo de día</div>
        <div className="online-chips">
          {DAY_TYPES.map((t) => (
            <button key={t} type="button" className={t === dayType ? '' : 'secondary'} aria-pressed={t === dayType}
              onClick={() => { setDayType(t); setRoutePick(null); setDepPick(null); setNeedReason(false); }}>{DAY_TYPE_LABEL[t]}</button>
          ))}
        </div>
      </div>
      <label>Fecha del servicio
        <input type="date" value={date} onChange={(e) => changeDate(e.target.value)} />
      </label>
      <label>Servicio ({DAY_TYPE_LABEL[dayType].toLowerCase()})
        <select value={serviceId} disabled={allDeps.loading}
          onChange={(e) => { setServiceId(e.target.value); setRoutePick(null); setDepPick(null); setTouched(false); setNeedReason(false); }}>
          <option value="">{available.length === 0 ? 'No hay servicios para este día' : 'Elegir servicio...'}</option>
          {available.map((x) => <option key={x.id} value={x.id}>{x.code}</option>)}
        </select>
      </label>
      {serviceId && picked && (
        <>
          <div>
            <div className="muted">Sentido</div>
            <div className="online-chips">
              {routeIds.map((id) => (
                <button key={id} type="button" className={id === sentido ? '' : 'secondary'} aria-pressed={id === sentido}
                  onClick={() => { setRoutePick(id); setDepPick(null); setNeedReason(false); }}>{routeName(id)}</button>
              ))}
            </div>
          </div>
          <div>
            <div className="muted">Salida</div>
            <div className="online-chips">
              {options.map((d) => (
                <button key={d.id} type="button" className={d.id === picked.id ? '' : 'secondary'} aria-pressed={d.id === picked.id}
                  onClick={() => { setDepPick(d.id); setNeedReason(false); }}>{d.departure_time.slice(0, 5)}{d.next_day ? ' +1' : ''}</button>
              ))}
            </div>
          </div>
          <label>Unidad
            <select value={vehicleId} onChange={(e) => { setVehicleId(e.target.value); setTouched(true); }}>
              <option value="">Elegir...</option>
              {[...free].sort((a, b) => Number(b.id === assignedId) - Number(a.id === assignedId)).map((v) => (
                <option key={v.id} value={v.id}>Interno {v.internal_number} ({v.plate}){v.id === assignedId ? ' · asignada' : ''}</option>
              ))}
            </select>
          </label>
          {assignedVehicle && assignedUsable && (
            <p className="muted">{vehicleId === assignedId ? `Unidad asignada a este servicio: Interno ${assignedVehicle.internal_number} (${assignedVehicle.plate}).` : `Elegiste otra unidad. La asignada era el Interno ${assignedVehicle.internal_number}.`}</p>
          )}
          {assignedVehicle && !assignedUsable && <Notice kind="warn">La unidad asignada (Interno {assignedVehicle.internal_number}) no está disponible. Elegí otra.</Notice>}
          {allowed && <p className="muted">Este servicio tiene una disposición de asientos definida: solo se ofrecen las unidades que la tienen.</p>}
          {needReason && (
            <label>Motivo (la salida está fuera de horario)
              <input value={reason} maxLength={200} onChange={(e) => setReason(e.target.value)} placeholder="Motivo" />
            </label>
          )}
        </>
      )}
      <div className="row">
        <button type="button" disabled={!ready || busy} onClick={confirm}>{busy ? 'Iniciando...' : 'Iniciar servicio'}</button>
        <button type="button" className="secondary" onClick={onCancel}>Cancelar</button>
      </div>
    </div>
  );
}

export function DriversOnlinePage() {
  const rows = useQuery(async () => must(await supabase.rpc('admin_drivers_online')) as Row[], []);
  const zones = useQuery(async () => must(await supabase.from('clock_zones').select('id,name,lat,lng,radius_m').eq('active', true)) as Zone[], []);
  const [now, setNow] = useState(() => Date.now());
  const [filter, setFilter] = useState<State | 'all'>('all');
  const [focus, setFocus] = useState<Row | null>(null);
  const [action, setAction] = useState<Action | null>(null);
  const [reason, setReason] = useState('');
  const [starting, setStarting] = useState<Row | null>(null);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ kind: 'error' | 'ok'; text: string } | null>(null);

  const reload = rows.reload;
  useEffect(() => {
    const timer = window.setInterval(() => { setNow(Date.now()); reload(); }, REFRESH_MS);
    return () => window.clearInterval(timer);
  }, [reload]);

  const list = rows.data ?? [];
  const count = (s: State) => list.filter((r) => r.state === s).length;
  const shown = filter === 'all' ? list : list.filter((r) => r.state === filter);

  const open = (kind: Action['kind'], row: Row) => { setAction({ kind, row }); setStarting(null); setReason(''); setMsg(null); };
  const confirm = async () => {
    if (!action) return;
    setBusy(true); setMsg(null);
    const id = action.row.driver_id;
    const { error } = action.kind === 'end'
        ? await supabase.rpc('admin_end_trip', { p_trip: action.row.trip_id, p_ended_at: null, p_reason: reason })
        : await supabase.rpc('admin_punch_shift', { p_driver: id, p_kind: action.kind, p_reason: reason });
    setBusy(false);
    if (error) { setMsg({ kind: 'error', text: friendly(error) }); return; }
    setMsg({ kind: 'ok', text: action.kind === 'end' ? 'Servicio finalizado.' : action.kind === 'in' ? 'Entrada marcada.' : 'Salida marcada.' });
    setAction(null); reload();
  };
  const title = action ? { in: 'Marcar entrada', out: 'Marcar salida', end: 'Finalizar el servicio' }[action.kind] : '';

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
      {starting && <StartServiceForm row={starting} onCancel={() => setStarting(null)} onDone={(text) => { setStarting(null); setMsg({ kind: 'ok', text }); reload(); }} />}
      {action && (
        <div className="card stack">
          <h2>{title} · {action.row.full_name}</h2>
          {action.kind === 'end' && <p className="muted">Se finaliza ahora ({action.row.trip_service ? `#${action.row.trip_service}` : 'servicio'} · {action.row.trip_route ?? '-'}).</p>}
          {(action.kind === 'in' || action.kind === 'out') && <p className="muted">Queda registrado como hecho por vos, sin foto y con la última posición del teléfono.</p>}
          <label>Motivo (queda registrado)
            <input value={reason} maxLength={200} onChange={(e) => setReason(e.target.value)} placeholder="Ej: no pudo marcar desde su celular" />
          </label>
          <div className="row">
            <button type="button" disabled={busy || reason.trim().length < 3} onClick={confirm}>{busy ? 'Guardando...' : 'Confirmar'}</button>
            <button type="button" className="secondary" onClick={() => setAction(null)}>Cancelar</button>
          </div>
        </div>
      )}
      <div className="online-layout">
        <div className="card">
          {rows.loading && rows.data === null ? <Loading /> : (
            <div className="table-wrap">
              <table className="stack-table">
                <thead><tr><th>Conductor</th><th>Estado</th><th>Jornada</th><th>Servicio activo</th><th>Acciones</th></tr></thead>
                <tbody>
                  {shown.map((r) => (
                    <tr key={r.driver_id} className={focus?.driver_id === r.driver_id ? 'sel-row' : ''}>
                      <td data-label="Conductor"><div><b>{r.full_name}</b>{r.legajo && <><br /><small className="muted">Legajo {r.legajo}</small></>}</div></td>
                      <td data-label="Estado"><div><span className={`pill ${STATE_PILL[r.state]}`}>{STATE_LABEL[r.state]}</span>{r.state !== 'offline' && <><br /><small className="muted">{since(r.seen_at, now)}</small></>}</div></td>
                      <td data-label="Jornada"><div>{r.shift_started_at ? <>Abierta<br /><small className="muted">desde {formatDateTime(r.shift_started_at)}</small></> : <span className="muted">Cerrada</span>}</div></td>
                      <td data-label="Servicio activo"><div>{r.trip_id ? <>#{r.trip_service ?? '-'}<br /><small className="muted">{r.trip_route ?? '-'}</small></> : <span className="muted">-</span>}</div></td>
                      <td className="online-actions">
                        {r.lat !== null && r.state !== 'offline' && <button type="button" className="secondary" onClick={() => setFocus(r)}>Ver en mapa</button>}
                        {r.state !== 'offline' && !r.shift_started_at && <button type="button" className="secondary" onClick={() => open('in', r)}>Marcar entrada</button>}
                        {r.state !== 'offline' && r.shift_started_at && !r.trip_id && <button type="button" className="secondary" onClick={() => open('out', r)}>Marcar salida</button>}
                        {r.state !== 'offline' && !r.trip_id && <button type="button" onClick={() => { setAction(null); setStarting(r); setMsg(null); }}>Iniciar servicio</button>}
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
