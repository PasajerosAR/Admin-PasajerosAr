import { adminClient, authenticatedUser, corsHeaders, json } from '../_shared/mercadopago.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const blocked: Record<string, string> = {
  ACCOUNT_HAS_TICKETS: 'Tenés pasajes vigentes. Esperá a viajar o pedí la devolución antes de eliminar la cuenta.',
  ACCOUNT_HAS_PASS: 'Tenés un abono con viajes sin usar. Usalo o pedí su baja antes de eliminar la cuenta.',
  ACCOUNT_HAS_PAYMENT: 'Tenés un pago en curso. Esperá a que termine para eliminar la cuenta.'
};

// Elimina la cuenta del pasajero: confirma la clave, anonimiza sus ventas y borra el usuario.
Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Método no permitido.' }, 405);
  try {
    const user = await authenticatedUser(req);
    const body = await req.json();
    const password = typeof body.password === 'string' ? body.password : '';
    if (!user.email || !password) return json({ error: 'Ingresá tu contraseña para confirmar.' }, 400);

    // confirma la clave con un cliente aparte para no tocar la sesión del servidor
    const checker = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_ANON_KEY')!, {
      auth: { persistSession: false, autoRefreshToken: false }
    });
    const { error: passwordError } = await checker.auth.signInWithPassword({ email: user.email, password });
    if (passwordError) return json({ error: 'La contraseña no es correcta.' }, 400);

    const admin = adminClient();
    const { error: anonymizeError } = await admin.rpc('anonymize_passenger_account', { p_user: user.id });
    if (anonymizeError) {
      const code = Object.keys(blocked).find((candidate) => anonymizeError.message.includes(candidate));
      if (code) return json({ error: blocked[code], code }, 409);
      return json({ error: 'No se pudo eliminar la cuenta.' }, 500);
    }
    const { error: deleteError } = await admin.auth.admin.deleteUser(user.id);
    if (deleteError) return json({ error: 'Se borraron tus datos, pero no se pudo cerrar la cuenta. Escribinos para completarlo.' }, 500);
    return json({ deleted: true });
  } catch (error) {
    const message = error instanceof Error ? error.message : '';
    if (message === 'UNAUTHENTICATED') return json({ error: 'Iniciá sesión para continuar.' }, 401);
    return json({ error: 'No se pudo eliminar la cuenta.' }, 500);
  }
});
