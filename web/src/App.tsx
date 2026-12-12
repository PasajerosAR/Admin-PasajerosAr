import { Navigate, Route, Routes } from 'react-router-dom';
import type { ReactNode } from 'react';
import { useAuth } from './auth/AuthProvider';
import { Login } from './auth/Login';
import { SetNewPassword } from './auth/SetNewPassword';
import { configured } from './lib/supabase';
import { Loading, Notice, SplashLoading } from './ui';
import { AdminLayout } from './admin/AdminLayout';
import { TripsPage } from './admin/TripsPage';
import { VehiclesPage } from './admin/VehiclesPage';
import { LayoutsPage } from './admin/LayoutsPage';
import { LayoutEditorPage } from './admin/LayoutEditorPage';
import { RoutesPage } from './admin/RoutesPage';
import { FirstSteps } from './admin/FirstSteps';
import { HomeDashboard } from './admin/HomeDashboard';
import { ConfigPage } from './admin/ConfigPage';
import { ServicesPage } from './admin/ServicesPage';
import { ClockPunchesPage } from './admin/ClockPunchesPage';
import { ClockZonesPage } from './admin/ClockZonesPage';
import { CompanyContactPage } from './admin/CompanyContactPage';
import { FranjasPage } from './admin/sales/FranjasPage';
import { HolidaysPage } from './admin/HolidaysPage';
import { PlacesPage } from './admin/PlacesPage';
import { CompaniesPage } from './admin/CompaniesPage';
import { PlatformStaffPage } from './admin/PlatformStaffPage';
import { DriversPage } from './admin/DriversPage';
import { LiveTripsPage } from './admin/LiveTripsPage';
import { DriversOnlinePage } from './admin/DriversOnlinePage';
import { PermisosPage } from './admin/sales/PermisosPage';
import { CompanyUsersPage } from './admin/sales/CompanyUsersPage';
import { CashClosePage } from './admin/sales/CashClosePage';
import { VentanillaPage } from './admin/sales/VentanillaPage';
import { TicketsPage } from './admin/sales/TicketsPage';
import { TarifasPage } from './admin/sales/TarifasPage';
import { AbonosPage } from './admin/sales/AbonosPage';
import { SalesDashboardPage } from './admin/sales/SalesDashboardPage';
import { SalesReportsPage } from './admin/sales/SalesReportsPage';
import { MercadoPagoPage } from './admin/sales/MercadoPagoPage';
import type { PlatformPermission } from './lib/types';
import { must } from './lib/useQuery';
import { supabase } from './lib/supabase';
import { DriverThemeProvider } from './auth/DriverTheme';
import { useQuery } from './lib/useQuery';

const STAFF_PATHS: Record<PlatformPermission['section'], string> = {
  companies: '/admin/empresas',
  routes: '/admin/recorridos',
  places: '/admin/localidades',
  gps: '/admin/gps',
  reports: '/admin/ventas/reportes',
  all: '/admin/empresas'
};

function StaffHome() {
  const permissions = useQuery<{ section: PlatformPermission['section'] }[]>(async () =>
    must(await supabase.from('platform_permissions').select('section')) as { section: PlatformPermission['section'] }[], []);
  if (permissions.loading) return <Loading />;
  if (permissions.error) return <Notice kind="error">{permissions.error}</Notice>;
  const section = permissions.data?.[0]?.section;
  return section ? <Navigate to={STAFF_PATHS[section]} replace /> : <Notice>Tu usuario no tiene permisos asignados.</Notice>;
}

function StaffRoute({ section, children }: { section: PlatformPermission['section']; children: ReactNode }) {
  const permission = useQuery(async () => must(await supabase.from('platform_permissions')
    .select('section').or(`section.eq.${section},section.eq.all`).limit(1)), [section]);
  if (permission.loading) return <Loading />;
  if (permission.error) return <Notice kind="error">{permission.error}</Notice>;
  return permission.data?.length ? <>{children}</> : <Navigate to="/admin" replace />;
}

// Tráfico sin "Operación del día": entra a la primera sección que tenga habilitada
function HomeByPermission() {
  const { can } = useAuth();
  const to = can('services') ? '/admin/servicios' : can('fleet') ? '/admin/vehiculos' : can('fares') ? '/admin/ventas/tarifas' : null;
  return to ? <Navigate to={to} replace /> : <Notice>Tu usuario todavía no tiene secciones habilitadas. Pedile al administrador de tu empresa que las configure en "Permisos".</Notice>;
}

export function App() {
  const { loading, session, profile, signOut, blockedFeatures, recovering, can } = useAuth();

  if (!configured) {
    return (
      <div className="center">
        <h1>Falta configurar Supabase</h1>
        <Notice kind="warn">Copiá <code>.env.example</code> a <code>.env.local</code> y completá VITE_SUPABASE_URL y VITE_SUPABASE_ANON_KEY.</Notice>
      </div>
    );
  }
  if (loading) return <SplashLoading />;
  if (!session) {
    return <DriverThemeProvider><Login /></DriverThemeProvider>;
  }
  if (recovering) return <DriverThemeProvider><SetNewPassword /></DriverThemeProvider>;
  if (!profile || !profile.active) {
    return (
      <div className="center">
        <Notice>Tu usuario no tiene un perfil activo. Pedile al administrador de tu empresa que lo habilite.</Notice>
        <button className="secondary" onClick={signOut}>Salir</button>
      </div>
    );
  }
  if (profile.role === 'platform_admin') {
    return (
      <Routes>
        <Route path="/admin" element={<AdminLayout />}>
          <Route index element={<CompaniesPage />} />
          <Route path="empresas" element={<CompaniesPage />} />
          <Route path="equipo" element={<PlatformStaffPage />} />
          <Route path="gps" element={<LiveTripsPage />} />
          <Route path="recorridos" element={<RoutesPage />} />
          <Route path="localidades" element={<PlacesPage />} />
          <Route path="ventas/reportes" element={<SalesReportsPage />} />
        </Route>
        <Route path="*" element={<Navigate to="/admin" replace />} />
      </Routes>
    );
  }

  if (profile.role === 'platform_staff') {
    return (
      <Routes>
        <Route path="/admin" element={<AdminLayout />}>
          <Route index element={<StaffHome />} />
          <Route path="gps" element={<StaffRoute section="gps"><LiveTripsPage /></StaffRoute>} />
          <Route path="recorridos" element={<StaffRoute section="routes"><RoutesPage /></StaffRoute>} />
          <Route path="localidades" element={<StaffRoute section="places"><PlacesPage /></StaffRoute>} />
          <Route path="ventas/reportes" element={<StaffRoute section="reports"><SalesReportsPage /></StaffRoute>} />
          <Route path="empresas" element={<StaffRoute section="companies"><CompaniesPage /></StaffRoute>} />
        </Route>
        <Route path="*" element={<Navigate to="/admin" replace />} />
      </Routes>
    );
  }

  if (profile.role === 'driver') {
    return (
      <div className="center">
        <Notice>Los conductores usan la app del conductor. Este panel es solo para administración.</Notice>
        <button className="secondary" onClick={signOut}>Salir</button>
      </div>
    );
  }
  const salesBlocked = blockedFeatures.includes('fares');
  return (
    <Routes>
      <Route path="/admin" element={<AdminLayout />}>
        <Route index element={profile.role === 'company_admin' || can('operation')
          ? <><HomeDashboard />{profile.role === 'company_admin' && <FirstSteps />}<TripsPage /></>
          : profile.role === 'traffic' ? <HomeByPermission />
            : (salesBlocked ? <Notice>Tu empresa no tiene habilitadas las ventas.</Notice>
              : <Navigate to={profile.role === 'seller' ? '/admin/ventas/vender' : '/admin/ventas/reportes'} replace />)} />
        <Route path="gps" element={can('operation') && !blockedFeatures.includes('gps') ? <LiveTripsPage /> : <Navigate to="/admin" replace />} />
        <Route path="en-linea" element={can('operation') ? <DriversOnlinePage /> : <Navigate to="/admin" replace />} />
        <Route path="vehiculos" element={can('fleet') ? <VehiclesPage /> : <Navigate to="/admin" replace />} />
        <Route path="disposiciones" element={can('fleet') ? <LayoutsPage /> : <Navigate to="/admin" replace />} />
        <Route path="disposiciones/:id" element={can('fleet') ? <LayoutEditorPage /> : <Navigate to="/admin" replace />} />
        <Route path="recorridos" element={can('services') || profile.role === 'support' ? <RoutesPage /> : <Navigate to="/admin" replace />} />
        <Route path="servicios" element={can('services') ? <ServicesPage /> : <Navigate to="/admin" replace />} />
        <Route path="feriados" element={can('services') ? <HolidaysPage /> : <Navigate to="/admin" replace />} />
        <Route path="marcajes" element={can('fleet') ? <ClockPunchesPage /> : <Navigate to="/admin" replace />} />
        <Route path="ventas/franjas" element={salesBlocked ? <Navigate to="/admin" replace /> : can('fares') ? <FranjasPage /> : <Navigate to="/admin" replace />} />
        <Route path="zonas-marcaje" element={can('fleet') ? <ClockZonesPage /> : <Navigate to="/admin" replace />} />
        <Route path="datos-empresa" element={profile.role === 'company_admin' ? <CompanyContactPage /> : <Navigate to="/admin" replace />} />
        <Route path="configuracion" element={profile.role === 'company_admin' ? <ConfigPage /> : <Navigate to="/admin" replace />} />
        <Route path="conductores" element={can('fleet') ? <DriversPage /> : <Navigate to="/admin" replace />} />
        <Route path="ventas" element={salesBlocked ? <Navigate to="/admin" replace /> : profile.role === 'company_admin' ? <SalesDashboardPage /> : <Navigate to="/admin" replace />} />
        <Route path="ventas/vender" element={salesBlocked ? <Navigate to="/admin" replace /> : profile.role === 'company_admin' || profile.role === 'seller' ? <VentanillaPage /> : <Navigate to="/admin" replace />} />
        <Route path="ventas/caja" element={salesBlocked ? <Navigate to="/admin" replace /> : profile.role === 'company_admin' || profile.role === 'seller' ? <CashClosePage /> : <Navigate to="/admin" replace />} />
        <Route path="ventas/abonos" element={salesBlocked ? <Navigate to="/admin" replace /> : profile.role === 'company_admin' || profile.role === 'seller' ? <AbonosPage /> : <Navigate to="/admin" replace />} />
        <Route path="ventas/mercadopago" element={salesBlocked ? <Navigate to="/admin" replace /> : profile.role === 'company_admin' ? <MercadoPagoPage /> : <Navigate to="/admin" replace />} />
        <Route path="ventas/pasajes" element={salesBlocked ? <Navigate to="/admin" replace /> : profile.role === 'company_admin' || profile.role === 'seller' || profile.role === 'support' ? <TicketsPage /> : <Navigate to="/admin" replace />} />
        <Route path="ventas/tarifas" element={salesBlocked ? <Navigate to="/admin" replace /> : can('fares') ? <TarifasPage /> : <Navigate to="/admin" replace />} />
        <Route path="ventas/permisos" element={profile.role === 'company_admin' ? <PermisosPage /> : <Navigate to="/admin" replace />} />
        <Route path="ventas/usuarios" element={salesBlocked ? <Navigate to="/admin" replace /> : profile.role === 'company_admin' ? <CompanyUsersPage /> : <Navigate to="/admin" replace />} />
        <Route path="ventas/reportes" element={salesBlocked ? <Navigate to="/admin" replace /> : <SalesReportsPage />} />
      </Route>
      <Route path="*" element={<Navigate to="/admin" replace />} />
    </Routes>
  );
}
