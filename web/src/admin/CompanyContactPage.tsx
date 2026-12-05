import { supabase } from '../lib/supabase';
import { must, useQuery } from '../lib/useQuery';
import { Loading, Notice, PageHead } from '../ui';
import { useAuth } from '../auth/AuthProvider';
import { CompanyContactForm } from './CompanyContactForm';

// Datos de contacto de la empresa (los ve el pasajero para hacer reclamos).
export function CompanyContactPage() {
  const { profile } = useAuth();
  const company = useQuery(async () => must(await supabase.from('companies').select('id,address,city,province,contact_email,contact_phone').eq('id', profile?.company_id ?? '').single()) as
    { id: string; address: string | null; city: string | null; province: string | null; contact_email: string | null; contact_phone: string | null }, [profile?.company_id]);
  return (
    <>
      <PageHead title="Datos de la empresa" />
      <div className="card">
        <p className="muted">Estos datos son públicos: los pasajeros los ven en sus pasajes y en la ficha de la empresa para hacer reclamos directamente con ustedes.</p>
        {company.loading && !company.data && <Loading />}
        {company.error && <Notice kind="error">{company.error}</Notice>}
        {company.data && <CompanyContactForm company={company.data} onSaved={company.reload} />}
      </div>
    </>
  );
}
