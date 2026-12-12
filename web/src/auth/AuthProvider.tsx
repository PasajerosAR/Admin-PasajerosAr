import { createContext, useContext, useEffect, useState, type ReactNode } from 'react';
import type { Session } from '@supabase/supabase-js';
import { supabase } from '../lib/supabase';
import type { Profile } from '../lib/types';

interface AuthState {
  loading: boolean;
  session: Session | null;
  profile: Profile | null;
  permissions: string[];       // secciones configurables a las que accede el usuario (Administrador: todas)
  can: (section: string) => boolean;
  blockedFeatures: string[];   // funciones que el administrador general le bloqueó a la empresa del usuario
  signIn: (identifier: string, password: string, company?: string) => Promise<string | null>;
  signOut: () => Promise<void>;
  updateDisplayName: (name: string) => Promise<string | null>;   // nombre con el que lo saluda el panel; devuelve el error si falla
  recovering: boolean;            // entró por el enlace de "olvidé mi contraseña": falta elegir la nueva
  finishRecovery: () => void;
}

const Ctx = createContext<AuthState | null>(null);

export function AuthProvider({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<Session | null>(null);
  const [profile, setProfile] = useState<Profile | null>(null);
  const [loading, setLoading] = useState(true);
  const [profileUid, setProfileUid] = useState<string | null>(null);   // usuario cuyo perfil ya se consultó
  const [blockedFeatures, setBlockedFeatures] = useState<string[]>([]);
  const [recovering, setRecovering] = useState(false);
  const [permissions, setPermissions] = useState<string[]>([]);

  useEffect(() => {
    supabase.auth.getSession().then(({ data }) => { setSession(data.session); if (!data.session) setLoading(false); });
    const { data } = supabase.auth.onAuthStateChange((e, s) => { if (e === 'PASSWORD_RECOVERY') setRecovering(true); setSession(s); if (!s) { setProfile(null); setProfileUid(null); setLoading(false); } });
    return () => data.subscription.unsubscribe();
  }, []);

  useEffect(() => {
    if (!session) return;
    let alive = true;
    supabase.from('profiles').select('*').eq('id', session.user.id).maybeSingle().then(({ data }) => {
      if (alive) { setProfile((data as Profile | null) ?? null); setProfileUid(session.user.id); setLoading(false); }
    });
    return () => { alive = false; };
  }, [session]);

  // Bloqueos y permisos se cargan juntos: hasta que llegan, la app sigue en "cargando" (si no, al hacer F5 las pantallas
  // se ven como no permitidas por un instante y te mandan al inicio).
  const accessKey = profile?.company_id ? `${profile.company_id}|${profile.role}` : null;
  const [accessLoaded, setAccessLoaded] = useState<string | null>(null);
  useEffect(() => {
    if (!profile?.company_id) { setBlockedFeatures([]); setPermissions([]); setAccessLoaded(null); return; }
    let alive = true;
    const key = `${profile.company_id}|${profile.role}`;
    Promise.all([
      supabase.from('companies').select('blocked_features').eq('id', profile.company_id).maybeSingle(),
      supabase.rpc('my_permissions')
    ]).then(([company, perms]) => {
      if (!alive) return;
      setBlockedFeatures((company.data as { blocked_features: string[] } | null)?.blocked_features ?? []);
      setPermissions((perms.data as string[] | null) ?? []);
      setAccessLoaded(key);
    }, () => { if (alive) setAccessLoaded(key); });
    return () => { alive = false; };
  }, [profile?.company_id, profile?.role]);

  // Con "@" ingresa con el correo; si no, con empresa (código) + usuario, que se resuelve en el servidor.
  const signIn = async (identifier: string, password: string, company = '') => {
    if (identifier.includes('@')) {
      const { error } = await supabase.auth.signInWithPassword({ email: identifier, password });
      return error ? 'Correo o contraseña incorrectos.' : null;
    }
    const bad = 'Empresa, usuario o contraseña incorrectos.';
    const { data, error } = await supabase.functions.invoke('login-username', { body: { company, username: identifier, password } });
    const tokens = data as { access_token?: string; refresh_token?: string } | null;
    if (error) {
      const status = (error as { context?: { status?: number } }).context?.status;
      return status === 401 ? bad : 'No se pudo conectar con el servidor para ingresar con usuario. Probá de nuevo o ingresá con el correo.';
    }
    if (!tokens?.access_token || !tokens.refresh_token) return bad;
    const { error: e2 } = await supabase.auth.setSession({ access_token: tokens.access_token, refresh_token: tokens.refresh_token });
    return e2 ? bad : null;
  };
  const signOut = async () => { await supabase.auth.signOut(); };
  const updateDisplayName = async (name: string) => {
    const { error } = await supabase.rpc('set_my_display_name', { p_name: name });
    if (error) return error.message;
    setProfile((p) => (p ? { ...p, display_name: name.trim() || null } : p));
    return null;
  };

  return <Ctx.Provider value={{ loading: loading || (!!session && profileUid !== session.user.id) || (accessKey !== null && accessLoaded !== accessKey), session, profile, blockedFeatures, permissions, can: (s: string) => permissions.includes(s), signIn, signOut, updateDisplayName, recovering, finishRecovery: () => setRecovering(false) }}>{children}</Ctx.Provider>;
}

export function useAuth(): AuthState {
  const v = useContext(Ctx);
  if (!v) throw new Error('useAuth fuera de AuthProvider');
  return v;
}
