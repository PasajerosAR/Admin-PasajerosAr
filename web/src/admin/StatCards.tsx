import type { ReactNode } from 'react';
import { Ico, NavIcon } from './icons';
import { useDayStats } from './DayStats';

// Las cuatro tarjetas del día. Se usan grandes en el Inicio y compactas (clase "compact") en el resto de las pantallas.
export function StatCards({ compact = false }: { compact?: boolean }) {
  const d = useDayStats();
  const num = (n: number | null) => (n === null ? '-' : String(n));
  const cards: { tone: string; icon: ReactNode; value: string; label: string; foot: ReactNode }[] = [
    {
      tone: 'blue', icon: <NavIcon to="/admin/vehiculos" />, value: num(d.tripsLoaded ? d.unitsRunning : null), label: 'Unidades en servicio',
      foot: <><i className="home-dot" />{d.onlineLoaded ? `${d.driversOnline} conductores en línea` : (d.vehiclesLoaded ? `de ${d.unitsTotal} unidades` : ' ')}</>
    },
    ...(d.tickets ? [{
      tone: 'green', icon: <Ico d="users" />, value: String(d.tickets.today), label: 'Pasajeros hoy',
      foot: d.change === null ? <>en los viajes de hoy</> : <><Ico d={d.change >= 0 ? 'arrowUp' : 'arrowDown'} />{d.change >= 0 ? '+' : ''}{d.change}% vs. ayer</>
    }] : []),
    {
      tone: 'orange', icon: <Ico d="calendar" />, value: d.compliance === null ? '-' : `${d.compliance}%`, label: 'Cumplimiento de horarios',
      foot: d.compliance === null ? <>Sin salidas iniciadas</> : <><Ico d="check" />{d.onTime} de {d.startedCount} en horario</>
    },
    {
      tone: 'violet', icon: <NavIcon to="/admin/recorridos" />, value: num(d.tripsLoaded ? d.servicesRunning : null), label: 'Servicios activos',
      foot: <><NavIcon to="/admin/vehiculos" />En recorrido</>
    }
  ];
  return (
    <div className={`home-stats${compact ? ' compact' : ''}`}>
      {cards.map((c) => (
        <div key={c.label} className={`home-stat tone-${c.tone}`}>
          <span className="home-stat-icon">{c.icon}</span>
          <b>{c.value}</b><span className="home-stat-label">{c.label}</span>
          <small>{c.foot}</small>
        </div>
      ))}
    </div>
  );
}
