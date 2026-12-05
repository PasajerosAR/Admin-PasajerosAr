// Edge Function de Supabase (Deno). El administrador general crea una empresa y su primer administrador.
// Necesita el service role, por eso no puede hacerse desde el navegador.
// NO PROBADA en este entorno (requiere un proyecto de Supabase real): ver README.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type'
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } });

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  try {
    const url = Deno.env.get('SUPABASE_URL')!;
    const authHeader = req.headers.get('Authorization') ?? '';

    // 1. quien llama: debe ser administrador de empresa
    const asCaller = createClient(url, Deno.env.get('SUPABASE_ANON_KEY')!, { global: { headers: { Authorization: authHeader } } });
    const { data: who } = await asCaller.auth.getUser();
    if (!who.user) return json({ error: 'No autenticado.' }, 401);

    const admin = createClient(url, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
    const { data: caller } = await admin.from('profiles').select('company_id, role, active').eq('id', who.user.id).maybeSingle();
    if (!caller || !caller.active || caller.role !== 'platform_admin') {
      return json({ error: 'Solo el administrador general puede crear empresas.' }, 403);
    }

    // 2. validar datos
    const b = await req.json();
    const company_name = String(b.company_name ?? '').trim();
    if (!company_name) return json({ error: 'Falta el nombre de la empresa.' }, 400);
    const address = String(b.address ?? '').trim();
    const city = String(b.city ?? '').trim();
    const province = String(b.province ?? '').trim();
    const contact_email = String(b.contact_email ?? '').trim().toLowerCase();
    const contact_phone = String(b.contact_phone ?? '').trim();
    if (address.length < 5) return json({ error: 'Falta la dirección de la empresa.' }, 400);
    if (city.length < 2) return json({ error: 'Falta la ciudad de la empresa.' }, 400);
    if (province.length < 2) return json({ error: 'Falta la provincia de la empresa.' }, 400);
    if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(contact_email)) return json({ error: 'El correo de contacto no es válido.' }, 400);
    if (contact_phone.replace(/\D/g, '').length < 8) return json({ error: 'Falta el celular de contacto.' }, 400);
    const full_name = String(b.full_name ?? '').trim();
    const email = String(b.email ?? '').trim().toLowerCase();
    const password = String(b.password ?? '');
    if (!full_name) return json({ error: 'Falta el nombre.' }, 400);
    if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) return json({ error: 'El correo no es válido.' }, 400);
    if (password.length < 8) return json({ error: 'La contraseña debe tener al menos 8 caracteres.' }, 400);

    // funciones bloqueadas desde el alta (la base valida que las claves existan)
    const blocked_features = Array.isArray(b.blocked_features) ? b.blocked_features.map(String) : [];

    // 3. crear empresa, usuario y perfil; si algo falla se deshace lo anterior
    const { data: company, error: e0 } = await admin.from('companies').insert({ name: company_name, blocked_features, address, city, province, contact_email, contact_phone }).select('id').single();
    if (e0 || !company) return json({ error: e0?.message ?? 'No se pudo crear la empresa.' }, 400);

    const { data: created, error: e1 } = await admin.auth.admin.createUser({ email, password, email_confirm: true });
    if (e1 || !created.user) {
      await admin.from('companies').delete().eq('id', company.id);
      return json({ error: e1?.message ?? 'No se pudo crear el usuario.' }, 400);
    }

    const { error: e2 } = await admin.from('profiles').insert({
      id: created.user.id, company_id: company.id, role: 'company_admin', full_name, legajo: String(b.legajo ?? '').trim() || null, username: String(b.username ?? '').trim() || null
    });
    if (e2) {
      await admin.auth.admin.deleteUser(created.user.id);
      await admin.from('companies').delete().eq('id', company.id);
      return json({ error: e2.code === '23505' ? 'Ese legajo o ese usuario ya lo tiene otra persona de la empresa.' : e2.code === '23514' ? 'El usuario solo puede tener letras, números, punto, guion y guion bajo, sin espacios (hasta 30).' : e2.message }, 400);
    }
    return json({ id: company.id });
  } catch (e) {
    return json({ error: String(e) }, 500);
  }
});
