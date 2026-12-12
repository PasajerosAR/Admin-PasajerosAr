import { useEffect, useState } from 'react';
import { supabase } from '../../lib/supabase';
import { friendly } from '../../lib/errors';
import { Loading, Notice, PageHead } from '../../ui';

const ROLES: [string, string, string][] = [
  ['traffic', 'Tráfico', 'Organiza la operación diaria. Por defecto: Operación del día, Servicios y Flota.'],
  ['seller', 'Vendedor', 'Vende en ventanilla, cobra y cierra caja. Podés sumarle secciones.'],
  ['support', 'Atención', 'Consulta pasajes y reportes (solo lectura). Podés sumarle secciones.']
];
const SECTIONS: [string, string, string][] = [
  ['operation', 'Operación del día', 'Viajes del día, asignación de conductores y vehículos, seguimiento GPS.'],
  ['services', 'Servicios', 'Servicios, feriados y recorridos.'],
  ['fleet', 'Flota y personal', 'Vehículos, disposiciones de asientos, conductores, marcajes y zonas de marcaje.'],
  ['fares', 'Tarifas', 'Tarifas y franjas horarias.']
];

export function PermisosPage() {
  const [role, setRole] = useState('traffic');
  const [sections, setSections] = useState<string[] | null>(null);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ kind: 'error' | 'ok'; text: string } | null>(null);

  useEffect(() => {
    let alive = true;
    setSections(null); setMsg(null);
    supabase.rpc('role_permissions', { p_role: role }).then(({ data, error }) => {
      if (!alive) return;
      if (error) { setMsg({ kind: 'error', text: friendly(error) }); setSections([]); return; }
      setSections((data as string[] | null) ?? []);
    });
    return () => { alive = false; };
  }, [role]);

  const toggle = (section: string) =>
    setSections((cur) => (cur ?? []).includes(section) ? (cur ?? []).filter((x) => x !== section) : [...(cur ?? []), section]);

  const save = async () => {
    setBusy(true); setMsg(null);
    const { error } = await supabase.rpc('save_role_permissions', { p_role: role, p_sections: sections ?? [] });
    setBusy(false);
    setMsg(error ? { kind: 'error', text: friendly(error) } : { kind: 'ok', text: 'Permisos guardados. Se aplican la próxima vez que cada persona abra el panel.' });
  };

  return (
    <>
      <PageHead title="Permisos por rol" />
      <p className="muted">
        El Administrador siempre tiene acceso a todo. Elegí un rol y marcá las secciones a las que puede entrar.
        Usuarios, contraseñas, Mercado Pago y el logo son siempre solo del Administrador.
      </p>
      {msg && <Notice kind={msg.kind}>{msg.text}</Notice>}
      <div className="card stack permisos-card">
        <label>
          Rol
          <select value={role} onChange={(e) => setRole(e.target.value)}>
            {ROLES.map(([value, label]) => <option key={value} value={value}>{label}</option>)}
          </select>
        </label>
        <p className="muted">{ROLES.find(([value]) => value === role)?.[2]}</p>
        {sections === null ? <Loading /> : (
          <>
            {SECTIONS.map(([key, label, help]) => (
              <label key={key} className="check">
                <input type="checkbox" checked={sections.includes(key)} onChange={() => toggle(key)} />
                <span><b>{label}</b><br /><small className="muted">{help}</small></span>
              </label>
            ))}
            <button onClick={save} disabled={busy}>{busy ? 'Guardando...' : 'Guardar'}</button>
          </>
        )}
      </div>
    </>
  );
}
