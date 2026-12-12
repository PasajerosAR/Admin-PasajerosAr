import { Link } from 'react-router-dom';
import { NavIcon } from './icons';
import { useDayStats } from './DayStats';

// Accesos rápidos que eligió la empresa (Configuración); grandes en el Inicio y en una sola línea en el resto
export function QuickLinks({ compact = false }: { compact?: boolean }) {
  const { quick } = useDayStats();
  if (quick.length === 0) return null;
  return (
    <div className={`home-quick-grid${compact ? ' compact' : ''}`} role="navigation" aria-label="Accesos rápidos">
      {quick.map(([to, label]) => (
        <Link key={to} to={to} className="home-quick-item"><NavIcon to={to} /><span>{label}</span></Link>
      ))}
    </div>
  );
}
