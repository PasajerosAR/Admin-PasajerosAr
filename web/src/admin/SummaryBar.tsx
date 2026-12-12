import { StatCards } from './StatCards';
import { QuickLinks } from './QuickLinks';

// Resumen fijo arriba de todas las pantallas del panel de empresa (menos el Inicio, que tiene la versión grande)
export function SummaryBar() {
  return (
    <div className="summary-bar">
      <StatCards compact />
      <QuickLinks compact />
    </div>
  );
}
