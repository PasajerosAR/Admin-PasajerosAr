import { Link } from 'react-router-dom';
import { useAuth } from '../auth/AuthProvider';
import { formatTime } from '../ui';
import { Ico, type IcoName } from './icons';
import { since } from './DriversOnlinePage';
import { useDayStats, type Tone } from './DayStats';
import { StatCards } from './StatCards';
import { QuickLinks } from './QuickLinks';

const BRAND = `${import.meta.env.BASE_URL}brand/`;
const TONE_ICON: Record<Tone, IcoName> = { info: 'info', ok: 'check', warn: 'alert', bad: 'alert' };

// Inicio del panel de empresa: resumen del día con datos reales del sistema (sin cifras inventadas).
export function HomeDashboard() {
  const { can } = useAuth();
  const d = useDayStats();
  return (
    <section className="home" aria-label="Resumen del día">
      <StatCards />

      {d.quick.length > 0 && (
        <div className="card home-quick">
          <div className="card-head"><h2><Ico d="rocket" />Accesos rápidos</h2></div>
          <QuickLinks />
        </div>
      )}

      <div className="home-columns">
        <div className="card">
          <div className="card-head">
            <h2><Ico d="clock" />Próximas salidas</h2>
            <button type="button" className="home-link" onClick={() => document.getElementById('operacion-del-dia')?.scrollIntoView({ behavior: 'smooth' })}>Ver operación del día</button>
          </div>
          {d.tripsLoaded && d.upcoming.length === 0
            ? <p className="empty">No quedan salidas por iniciar hoy.</p>
            : (
              <div className="table-wrap">
                <table className="home-table">
                  <thead><tr><th>Hora</th><th>Servicio</th><th>Recorrido</th><th>Unidad</th></tr></thead>
                  <tbody>
                    {d.upcoming.map((t) => (
                      <tr key={t.id}>
                        <td><b className="home-time">{formatTime(t.scheduled_departure)}</b>{new Date(t.scheduled_departure).toDateString() !== new Date(d.now).toDateString() && <div className="muted">{new Date(t.scheduled_departure).toLocaleDateString('es-AR', { day: '2-digit', month: '2-digit' })}</div>}</td>
                        <td>{t.services?.code ?? '-'}</td>
                        <td><span className="home-route"><Ico d="pin" />{(t.service_departures?.routes?.name ?? '-').replace(' - ', ' → ')}</span></td>
                        <td>{d.unitLabel(t.vehicle_id) ? <span className="pill info">{d.unitLabel(t.vehicle_id)}</span> : <span className="muted">Sin asignar</span>}</td>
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
            <h2><Ico d="bell" />Notificaciones{d.notes.length > 0 && <span className="home-badge">{d.notes.length}</span>}</h2>
            {d.gps && can('operation') && <Link to="/admin/gps" className="home-link">Ver todas</Link>}
          </div>
          {d.notes.length === 0
            ? <p className="empty">Sin novedades por ahora.</p>
            : (
              <ul className="home-news">
                {d.notes.map((n) => (
                  <li key={n.id} className={n.tone}>
                    <span className="home-news-icon"><Ico d={TONE_ICON[n.tone]} /></span>
                    <span>
                      <b>{n.text}</b>
                      {n.sub && <small className="muted">{n.sub}</small>}
                    </span>
                    <small className="muted home-news-time">{since(new Date(n.at).toISOString(), d.now)}</small>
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
