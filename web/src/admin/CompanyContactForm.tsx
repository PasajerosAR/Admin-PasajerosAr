import { useEffect, useState, type FormEvent } from 'react';
import { supabase } from '../lib/supabase';
import { friendly } from '../lib/errors';
import { Notice } from '../ui';

interface Contact { id: string; address: string | null; contact_email: string | null; contact_phone: string | null }

// Datos de contacto públicos de la empresa: los pasajeros hacen sus reclamos directamente con ella.
// companyId vacío = la empresa del administrador que ingresó.
export function CompanyContactForm({ company, companyId, onSaved }: { company: Contact; companyId?: string; onSaved?: () => void }) {
  const [address, setAddress] = useState(company.address ?? '');
  const [email, setEmail] = useState(company.contact_email ?? '');
  const [phone, setPhone] = useState(company.contact_phone ?? '');
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ kind: 'error' | 'ok'; text: string } | null>(null);
  useEffect(() => {
    setAddress(company.address ?? ''); setEmail(company.contact_email ?? ''); setPhone(company.contact_phone ?? ''); setMsg(null);
  }, [company.id, company.address, company.contact_email, company.contact_phone]);

  const save = async (e: FormEvent) => {
    e.preventDefault();
    setBusy(true);
    const { error } = await supabase.rpc('update_company_contact', { p_address: address, p_email: email, p_phone: phone, p_company: companyId ?? null });
    setBusy(false);
    if (error) { setMsg({ kind: 'error', text: friendly(error) }); return; }
    setMsg({ kind: 'ok', text: 'Datos de contacto guardados.' });
    onSaved?.();
  };

  return (
    <form onSubmit={save}>
      {msg && <Notice kind={msg.kind}>{msg.text}</Notice>}
      <div className="form-grid">
        <label>Dirección<input value={address} onChange={(e) => setAddress(e.target.value)} maxLength={200} required /></label>
        <label>Correo para reclamos<input type="email" value={email} onChange={(e) => setEmail(e.target.value)} required /></label>
        <label>Celular<input type="tel" value={phone} onChange={(e) => setPhone(e.target.value)} maxLength={30} required /></label>
        <div className="form-actions"><button type="submit" className="compact" disabled={busy}>Guardar contacto</button></div>
      </div>
    </form>
  );
}
