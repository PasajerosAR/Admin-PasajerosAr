import { useState } from 'react';
import { supabase } from '../lib/supabase';
import { friendly } from '../lib/errors';
import { Notice, PageHead } from '../ui';
import { NavIcon } from './icons';
import { MAX_QUICK, useDayStats } from './DayStats';

// Configuración de la empresa: por ahora, qué accesos rápidos muestra el Inicio y la barra de todas las pantallas.
export function ConfigPage() {
  const { links, chosen, quick, reloadQuick } = useDayStats();
  const [draft, setDraft] = useState<string[] | null>(null);   // null = sin cambios sin guardar
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  const label = new Map(links);
  const current = (draft ?? (chosen.length ? chosen : quick.map(([to]) => to))).filter((to) => label.has(to));
  const free = links.filter(([to]) => !current.includes(to));

  const edit = (next: string[]) => { setDraft(next); setMsg(null); };
  const move = (i: number, step: number) => {
    const next = [...current];
    [next[i], next[i + step]] = [next[i + step]!, next[i]!];
    edit(next);
  };
  const save = async (list: string[]) => {
    setBusy(true); setMsg(null);
    const { error } = await supabase.rpc('set_company_home_quick_links', { p_links: list });
    setBusy(false);
    if (error) { setMsg({ ok: false, text: friendly(error) }); return; }
    setDraft(null); reloadQuick();
    setMsg({ ok: true, text: list.length ? 'Accesos rápidos guardados.' : 'Se restablecieron los accesos rápidos predeterminados.' });
  };

  return (
    <>
      <PageHead title="Configuración" subtitle="Personalizá lo que ve tu equipo al entrar al panel." />
      <div className="card config-quick">
        <div className="card-head"><h2>Accesos rápidos</h2></div>
        <p className="muted">Se muestran en el Inicio y en una barra arriba de las demás pantallas. Elegí hasta {MAX_QUICK} y ordenalos; cada usuario ve solo los que su rol puede abrir.</p>
        <ol className="config-list" aria-label="Accesos elegidos">
          {current.map((to, i) => (
            <li key={to}>
              <span className="config-item"><NavIcon to={to} />{label.get(to)}</span>
              <span className="config-actions">
                <button type="button" className="secondary icon-btn" aria-label={`Subir ${label.get(to)}`} disabled={i === 0 || busy} onClick={() => move(i, -1)}>↑</button>
                <button type="button" className="secondary icon-btn" aria-label={`Bajar ${label.get(to)}`} disabled={i === current.length - 1 || busy} onClick={() => move(i, 1)}>↓</button>
                <button type="button" className="secondary" disabled={busy} onClick={() => edit(current.filter((x) => x !== to))}>Quitar</button>
              </span>
            </li>
          ))}
          {current.length === 0 && <li className="muted">No hay accesos elegidos: se usarán los predeterminados.</li>}
        </ol>
        {free.length > 0 && (
          <>
            <h3 className="config-sub">Disponibles</h3>
            <div className="config-free">
              {free.map(([to, text]) => (
                <button key={to} type="button" className="secondary" disabled={busy || current.length >= MAX_QUICK} onClick={() => edit([...current, to])}><NavIcon to={to} />{text}</button>
              ))}
            </div>
          </>
        )}
        {msg && <Notice kind={msg.ok ? 'ok' : 'error'}>{msg.text}</Notice>}
        <div className="row">
          <button type="button" disabled={busy || draft === null} onClick={() => void save(current)}>Guardar</button>
          <button type="button" className="secondary" disabled={busy || (draft === null && chosen.length === 0)} onClick={() => void save([])}>Restablecer predeterminados</button>
        </div>
      </div>
    </>
  );
}
