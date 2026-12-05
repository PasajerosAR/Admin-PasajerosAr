import { useState, type FormEvent } from 'react';
import { supabase } from '../lib/supabase';
import { friendly } from '../lib/errors';
import { must, useQuery } from '../lib/useQuery';
import { FilterBox, Loading, Notice, PageHead } from '../ui';
import { fold } from '../lib/text';
import type { Company } from '../lib/types';
import { useAuth } from '../auth/AuthProvider';
import { COMPANY_FEATURES, featureLabel } from '../lib/features';
import { CompanyContactForm } from './CompanyContactForm';
import { changePasswordFor, changeUsername } from '../lib/userAdmin';

const EMPTY = { company_name: '', address: '', city: '', province: '', contact_email: '', contact_phone: '', full_name: '', legajo: '', username: '', email: '', password: '' };

// Interruptores de funciones: encendido = la empresa la usa; apagado = queda bloqueada (se guarda en blocked_features).
const FEATURE_GROUPS: { title: string; keys: string[] }[] = [
  { title: 'Plataforma', keys: ['web', 'gps', 'scanner', 'incidents', 'clock', 'counter'] },
  { title: 'Ventas y cobros', keys: ['fares', 'pay_cash', 'pay_transfer', 'pay_qr'] }
];
function FeatureChecks({ blocked, onChange }: { blocked: string[]; onChange: (next: string[]) => void }) {
  const known = new Set(FEATURE_GROUPS.flatMap((g) => g.keys));
  const groups = [...FEATURE_GROUPS, ...(COMPANY_FEATURES.some((f) => !known.has(f.key)) ? [{ title: 'Otras', keys: COMPANY_FEATURES.filter((f) => !known.has(f.key)).map((f) => f.key) }] : [])];
  return (
    <div className="feature-groups">
      {groups.map((g) => (
        <fieldset key={g.title} className="feature-group">
          <legend>{g.title}</legend>
          <div className="feature-switches">
            {g.keys.map((key) => {
              const f = COMPANY_FEATURES.find((x) => x.key === key);
              if (!f) return null;
              const isBlocked = blocked.includes(key);
              return (
                <label key={key} className={`feature-switch${isBlocked ? ' is-off' : ''}`} title={f.help}>
                  <input type="checkbox" role="switch" checked={!isBlocked}
                    onChange={(e) => onChange(e.target.checked ? blocked.filter((k) => k !== key) : [...blocked, key])} />
                  <i aria-hidden="true" />
                  <span>{f.label}</span>
                </label>
              );
            })}
          </div>
        </fieldset>
      ))}
      <p className="muted feature-hint">Apagá lo que esta empresa no va a usar. Pasá el cursor por cada función para ver qué bloquea.</p>
    </div>
  );
}

export function CompaniesPage() {
  const { profile } = useAuth();
  const [form, setForm] = useState(EMPTY);
  const [newBlocked, setNewBlocked] = useState<string[]>([]);
  const [editing, setEditing] = useState<{ id: string; blocked: string[] } | null>(null);
  const [busy, setBusy] = useState(false);
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [search, setSearch] = useState('');
  const [status, setStatus] = useState<'all' | 'active' | 'suspended'>('all');
  const [uploadingLogoFor, setUploadingLogoFor] = useState('');
  const [msg, setMsg] = useState<{ kind: 'error' | 'ok'; text: string } | null>(null);
  const companies = useQuery(async () => must(await supabase.from('companies').select('*').is('deleted_at', null).order('name')) as Company[], []);
  const canCreate = profile?.role === 'platform_admin';
  const selectedCompanyId = (companies.data ?? []).find((c) => c.id === selectedId)?.id ?? '';
  const admins = useQuery(async () => canCreate && selectedCompanyId
    ? must(await supabase.from('profiles').select('id,full_name,username').eq('company_id', selectedCompanyId).eq('role', 'company_admin').order('full_name')) as { id: string; full_name: string; username: string | null }[]
    : [], [canCreate, selectedCompanyId]);
  const editCode = async (c: Company) => {
    const value = window.prompt(`Código de empresa de ${c.name} (2 a 12 letras o números). Si lo cambiás, avisale a la empresa: es lo que usan para ingresar con usuario.`, c.login_code ?? '');
    if (value === null) return;
    const { error } = await supabase.rpc('set_company_login_code', { p_company: c.id, p_code: value });
    if (error) setMsg({ kind: 'error', text: friendly(error) }); else { setMsg({ kind: 'ok', text: 'Código actualizado.' }); companies.reload(); }
  };
  const actOn = async (p: Promise<{ kind: 'error' | 'ok'; text: string } | null>) => { const m = await p; if (m) { setMsg(m); if (m.kind === 'ok') admins.reload(); } };
  const permission = useQuery<{ can_edit: boolean } | null>(async () => profile?.role === 'platform_staff'
    ? must(await supabase.from('platform_permissions').select('can_edit')
      .or('section.eq.companies,section.eq.all').order('can_edit', { ascending: false }).limit(1).maybeSingle()) as { can_edit: boolean } | null
    : null, [profile?.role]);
  const canEdit = canCreate || permission.data?.can_edit === true;

  const create = async (e: FormEvent) => {
    e.preventDefault();
    setBusy(true);
    const { error, data } = await supabase.functions.invoke('create-company-admin', { body: { ...form, blocked_features: newBlocked } });
    setBusy(false);
    const serverError = (data as { error?: string } | null)?.error;
    if (error || serverError) { setMsg({ kind: 'error', text: serverError ?? friendly(error) }); return; }
    setMsg({ kind: 'ok', text: 'Empresa creada. Pasale al administrador su correo y la contraseña inicial.' });
    setForm(EMPTY); setNewBlocked([]); companies.reload();
  };

  const saveFeatures = async () => {
    if (!editing) return;
    setBusy(true);
    const { error } = await supabase.from('companies').update({ blocked_features: editing.blocked }).eq('id', editing.id);
    setBusy(false);
    if (error) { setMsg({ kind: 'error', text: friendly(error) }); return; }
    setMsg({ kind: 'ok', text: 'Funciones de la empresa actualizadas.' });
    setEditing(null); companies.reload();
  };

  const toggle = async (c: Company) => {
    const { error } = await supabase.from('companies').update({ active: !c.active }).eq('id', c.id);
    if (error) setMsg({ kind: 'error', text: friendly(error) }); else companies.reload();
  };

  const remove = async (c: Company) => {
    if (!window.confirm(`Eliminar la empresa ${c.name}? Desaparece de la lista y de la web; sus viajes, ventas y registros se conservan. Sus viajes futuros se cancelan.`)) return;
    const { error } = await supabase.rpc('remove_company', { p_company: c.id });
    if (error) setMsg({ kind: 'error', text: friendly(error) });
    else { setMsg({ kind: 'ok', text: `Empresa ${c.name} eliminada.` }); setSelectedId(null); companies.reload(); }
  };

  const uploadLogo = async (company: Company, file?: File) => {
    if (!file) return;
    if (!['image/jpeg', 'image/png', 'image/webp'].includes(file.type) || file.size > 3 * 1024 * 1024) {
      setMsg({ kind: 'error', text: 'Elegí una imagen JPG, PNG o WebP de hasta 3 MB.' });
      return;
    }
    const extension = file.type === 'image/jpeg' ? 'jpg' : file.type === 'image/png' ? 'png' : 'webp';
    const path = `${company.id}/${crypto.randomUUID()}.${extension}`;
    setUploadingLogoFor(company.id);
    setMsg(null);
    const { error: uploadError } = await supabase.storage.from('company-logos').upload(path, file, {
      cacheControl: '3600',
      contentType: file.type,
      upsert: false
    });
    if (uploadError) {
      setUploadingLogoFor('');
      setMsg({ kind: 'error', text: friendly(uploadError) });
      return;
    }
    const { error: saveError } = await supabase.rpc('save_company_logo', {
      p_company: company.id,
      p_logo_path: path
    });
    if (saveError) {
      const { error: cleanupError } = await supabase.storage.from('company-logos').remove([path]);
      setUploadingLogoFor('');
      setMsg({
        kind: 'error',
        text: cleanupError
          ? `${friendly(saveError)} No se pudo limpiar el archivo que se había subido.`
          : friendly(saveError)
      });
      return;
    }
    let success = 'Logo actualizado.';
    if (company.logo_path) {
      const { error: removeError } = await supabase.storage.from('company-logos').remove([company.logo_path]);
      if (removeError) success = 'Logo actualizado; quedó una copia anterior en el almacenamiento.';
    }
    setUploadingLogoFor('');
    setMsg({ kind: 'ok', text: success });
    companies.reload();
  };

  const needle = fold(search);
  const list = (companies.data ?? []).filter((c) => (status === 'all' || (status === 'active') === c.active)
    && (!needle || fold(c.name).includes(needle)));
  const selected = (companies.data ?? []).find((c) => c.id === selectedId) ?? null;

  const set = (k: keyof typeof EMPTY) => (e: { target: { value: string } }) => setForm({ ...form, [k]: e.target.value });

  return (
    <>
      <PageHead title="Empresas" />
      {msg && <Notice kind={msg.kind}>{msg.text}</Notice>}
      {canCreate && (
        <form className="card" onSubmit={create}>
          <div className="card-head"><h2>Nueva empresa</h2></div>
          <div className="form-grid">
            <label>Nombre de la empresa<input value={form.company_name} onChange={set('company_name')} required /></label>
            <label>Dirección de la empresa<input value={form.address} onChange={set('address')} maxLength={200} required /></label>
            <label>Ciudad<input value={form.city} onChange={set('city')} maxLength={80} required /></label>
            <label>Provincia<input value={form.province} onChange={set('province')} maxLength={80} required /></label>
            <label>Correo para reclamos<input type="email" value={form.contact_email} onChange={set('contact_email')} required /></label>
            <label>Celular de contacto<input type="tel" value={form.contact_phone} onChange={set('contact_phone')} maxLength={30} required /></label>
            <label>Administrador: nombre completo<input value={form.full_name} onChange={set('full_name')} required /></label>
            <label>Legajo<input value={form.legajo} onChange={set('legajo')} maxLength={20} /></label>
            <label>Usuario (opcional)<input value={form.username} onChange={set('username')} maxLength={30} autoCapitalize="none" spellCheck={false} /></label>
            <label>Correo<input type="email" value={form.email} onChange={set('email')} required /></label>
            <label>Contraseña inicial<input type="text" minLength={8} value={form.password} onChange={set('password')} required /></label>
            <div className="span-12"><FeatureChecks blocked={newBlocked} onChange={setNewBlocked} /></div>
            <div className="form-actions"><button type="submit" disabled={busy}>Crear empresa</button></div>
          </div>
        </form>
      )}
      <div className="card list-card">
        <div className="list-head">
          <FilterBox value={search} onChange={setSearch} placeholder="Buscar empresa" />
          <label className="inline">Estado
            <select value={status} onChange={(e) => setStatus(e.target.value as typeof status)}>
              <option value="all">Todas</option><option value="active">Activas</option><option value="suspended">Suspendidas</option>
            </select>
          </label>
          <span className="list-head-spacer" />
        </div>
        {companies.loading ? <Loading /> : (
          <div className="table-wrap">
            <table>
              <thead><tr><th>Empresa</th><th>Funciones</th><th>Alta</th><th>Estado</th><th /></tr></thead>
              <tbody>
                {list.length === 0 && <tr><td colSpan={5} className="muted">{(companies.data ?? []).length === 0 ? 'Todavía no hay empresas.' : 'Ninguna empresa coincide.'}</td></tr>}
                {list.map((c) => (
                  <tr key={c.id} className={selectedId === c.id ? 'row-selected' : ''}>
                    <td><b>{c.name}</b></td>
                    <td>{(c.blocked_features ?? []).length === 0 ? <span className="pill ok">Todas</span> : <span className="pill warn">{(c.blocked_features ?? []).length} bloqueada(s)</span>}</td>
                    <td>{new Date(c.created_at).toLocaleDateString('es-AR')}</td>
                    <td>{c.active ? <span className="pill ok">Activa</span> : <span className="pill warn">Suspendida</span>}</td>
                    <td className="td-actions"><button className="secondary compact" onClick={() => { setSelectedId(selectedId === c.id ? null : c.id); setEditing(null); }}>{selectedId === c.id ? 'Cerrar ficha' : 'Abrir ficha'}</button></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>

      {selected && (
        <div className="card company-file">
          <div className="company-file-head">
            {selected.logo_path
              ? <img className="company-logo-preview"
                src={supabase.storage.from('company-logos').getPublicUrl(selected.logo_path).data.publicUrl}
                alt={`Logo de ${selected.name}`} />
              : <div className="company-logo-empty">{selected.name.slice(0, 2).toUpperCase()}</div>}
            <div className="company-file-title">
              <h2>{selected.name}</h2>
              <div className="company-file-meta">
                {selected.active ? <span className="pill ok">Activa</span> : <span className="pill warn">Suspendida</span>}
                <span className="muted">Alta: {new Date(selected.created_at).toLocaleDateString('es-AR')}</span>
                {canEdit && <label className="file-pick">
                  <span className="link-button">{selected.logo_path ? 'Cambiar logo' : 'Subir logo'}</span>
                  <input type="file" accept="image/jpeg,image/png,image/webp" hidden disabled={uploadingLogoFor === selected.id}
                    onChange={(event) => { const file = event.target.files?.[0]; event.target.value = ''; void uploadLogo(selected, file); }} />
                </label>}
                {uploadingLogoFor === selected.id && <span className="muted">Subiendo...</span>}
              </div>
            </div>
            {canEdit && (
              <div className="company-state-btns">
                <button className="secondary compact" onClick={() => toggle(selected)}>{selected.active ? 'Suspender' : 'Activar'}</button>
                <button className="danger compact" onClick={async () => { await remove(selected); }}>Eliminar</button>
              </div>
            )}
          </div>

          <div className="company-file-grid">
            <section className="company-file-col company-file-contact">
              <h3>Contacto</h3>
              {canEdit
                ? <CompanyContactForm company={selected as Required<Pick<Company, 'id'>> & { address: string | null; city: string | null; province: string | null; contact_email: string | null; contact_phone: string | null }} companyId={selected.id} onSaved={companies.reload} />
                : <p className="muted">{[selected.address, selected.city, selected.province, selected.contact_email, selected.contact_phone].filter(Boolean).join(' · ') || 'Sin datos cargados'}</p>}
            </section>

            {canCreate && (
              <section className="company-file-col company-file-admins">
                <h3>Administradores</h3>
                <p className="muted">Código para ingresar con usuario: <b>{selected.login_code}</b>{' '}
                  <button type="button" className="secondary compact" onClick={() => void editCode(selected)}>Cambiar</button></p>
                {(admins.data ?? []).map((a) => (
                  <div key={a.id} className="company-admin-row">
                    <span>{a.full_name}{a.username ? <small className="muted"> · {a.username}</small> : null}</span>
                    <button type="button" className="secondary compact" onClick={() => void actOn(changeUsername(a))}>Usuario</button>
                    <button type="button" className="secondary compact" onClick={() => void actOn(changePasswordFor(a))}>Clave</button>
                  </div>
                ))}
              </section>
            )}

            <section className="company-file-col company-file-features">
              <div className="company-features-head">
                <h3>Funciones</h3>
                {canCreate && (
                  <button type="button" className="compact" disabled={busy || editing?.id !== selected.id} onClick={saveFeatures}>
                    Guardar funciones
                  </button>
                )}
              </div>
              {canCreate ? (
                <FeatureChecks blocked={editing?.id === selected.id ? editing.blocked : selected.blocked_features ?? []}
                  onChange={(next) => setEditing({ id: selected.id, blocked: next })} />
              ) : (
                <div className="pill-list">
                  {(selected.blocked_features ?? []).length === 0
                    ? <span className="pill ok">Todas habilitadas</span>
                    : (selected.blocked_features ?? []).map((k) => <span key={k} className="pill warn">Sin {featureLabel(k).toLowerCase()}</span>)}
                </div>
              )}
            </section>
          </div>
        </div>
      )}
    </>
  );
}
