import { useState, useEffect } from 'react';
import { useRouter } from 'next/navigation';
import { MapContainer, TileLayer, Marker, Popup, useMap } from 'react-leaflet';
import 'leaflet/dist/leaflet.css';
import { supabase } from '../../lib/supabase';
import { 
  LogOut, Users, Settings, Clock, 
  IndianRupee, History, Map, 
  FileStack, UserCheck, Calendar, Globe, MapPin
} from 'lucide-react';
import L from 'leaflet';
import ExportModule from './ExportModule';
import AdminStaff from './AdminStaff';
import AdminSettings from './AdminSettings';
import AdminApprovals from './AdminApprovals';
import AdminCalendar from './AdminCalendar';
import AdminDailyAttendance from './AdminDailyAttendance';
import AdminLoans from './AdminLoans';
import AdminHistoricalAttendance from './AdminHistoricalAttendance';
import AdminBranches from './AdminBranches';
import AdminLeaveMatrix from './AdminLeaveMatrix';
import AuditLogs from './AuditLogs';
import PayrollProcessor from './PayrollProcessor';
import AdminHolidays from './AdminHolidays';
import AdminFieldVisits from './AdminFieldVisits';
import ExpenseApprovals from './ExpenseApprovals';
import NotificationBell from '../common/NotificationBell';
import OpenOsButton from '../common/OpenOsButton';
import { useLanguage } from '../../lib/i18n';
import useStore from '../../store';

import iconMarkerSrc from 'leaflet/dist/images/marker-icon.png';
import iconRetinaSrc from 'leaflet/dist/images/marker-icon-2x.png';
import iconShadowSrc from 'leaflet/dist/images/marker-shadow.png';

import { getSignedUrls } from '../../lib/storageUrl';
const iconMarkerURL = typeof iconMarkerSrc === 'string' ? iconMarkerSrc : (iconMarkerSrc as any).src;
const iconRetinaURL = typeof iconRetinaSrc === 'string' ? iconRetinaSrc : (iconRetinaSrc as any).src;
const iconShadowURL = typeof iconShadowSrc === 'string' ? iconShadowSrc : (iconShadowSrc as any).src;

const DefaultIcon = L.icon({
  iconUrl: iconMarkerURL,
  iconRetinaUrl: iconRetinaURL,
  shadowUrl: iconShadowURL,
  iconSize: [25, 41],
  iconAnchor: [12, 41]
});
L.Marker.prototype.options.icon = DefaultIcon;

const createSelfieIcon = (url: string) => L.divIcon({
  className: 'custom-selfie-icon',
  html: `<div style="width: 44px; height: 44px; border-radius: 50%; border: 3px solid #10b981; overflow: hidden; box-shadow: 0 4px 6px -1px rgb(0 0 0 / 0.1); background: white;">
          <img src="${url}" style="width: 100%; height: 100%; object-fit: cover;"/>
         </div>`,
  iconSize: [44, 44],
  iconAnchor: [22, 22]
});

const FieldIcon = L.icon({
  iconUrl: 'https://raw.githubusercontent.com/pointhi/leaflet-color-markers/master/img/marker-icon-2x-blue.png',
  shadowUrl: 'https://cdnjs.cloudflare.com/ajax/libs/leaflet/0.7.7/images/marker-shadow.png',
  iconSize: [25, 41],
  iconAnchor: [12, 41],
  popupAnchor: [1, -34],
  shadowSize: [41, 41]
});

const createLiveIcon = () => L.divIcon({
  className: 'custom-live-icon',
  html: `<div style="width: 40px; height: 40px; border-radius: 50%; border: 3px solid #3b82f6; overflow: hidden; box-shadow: 0 0 15px rgba(59,130,246, 0.6); background: white; display: flex; align-items: center; justify-content: center;">
          <svg viewBox="0 0 24 24" fill="none" stroke="#3b82f6" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" style="width: 20px; height: 20px;"><path d="M20 21v-2a4 4 0 0 0-4-4H8a4 4 0 0 0-4 4v2"></path><circle cx="12" cy="7" r="4"></circle></svg>
         </div>`,
  iconSize: [40, 40],
  iconAnchor: [20, 20]
});

const MapBoundsFitter = ({ attendance, activeFieldVisits, liveProfiles, selectedBranch }: any) => {
  const map = useMap();
  useEffect(() => {
    const bounds = L.latLngBounds([]);
    let hasPoints = false;
    
    attendance
      .filter((p: any) => p.latitude && p.longitude && (selectedBranch === 'All Branches' || p.profiles?.branch === selectedBranch))
      .forEach((p: any) => {
        bounds.extend([p.latitude, p.longitude]);
        hasPoints = true;
      });

    activeFieldVisits
      .filter((v: any) => v.lastLog && (selectedBranch === 'All Branches' || v.profiles?.branch === selectedBranch))
      .forEach((v: any) => {
        bounds.extend([v.lastLog.latitude, v.lastLog.longitude]);
        hasPoints = true;
      });

    liveProfiles
      .filter((p: any) => p.current_latitude && p.current_longitude && (selectedBranch === 'All Branches' || p.branch === selectedBranch))
      .forEach((p: any) => {
        bounds.extend([p.current_latitude, p.current_longitude]);
        hasPoints = true;
      });

    if (hasPoints) {
      map.fitBounds(bounds, { padding: [50, 50], maxZoom: 16 });
    }
  }, [attendance, activeFieldVisits, liveProfiles, selectedBranch, map]);
  
  return null;
};

export default function AdminDashboard() {
  const router = useRouter();
  const { language, setLanguage, t } = useLanguage();
  const { userRole, userProfile } = useStore();
  const [activeTab, setActiveTab] = useState<'map'|'staff'|'settings'|'approvals'|'calendar'|'daily'|'history'|'loans'|'export'|'branches'|'leaves'|'audit'|'payroll'|'holidays'|'field'|'reimbursements'>('daily');
  const [attendance, setAttendance] = useState<any[]>([]);
  const [branches, setBranches] = useState<any[]>([]);
  const [activeFieldVisits, setActiveFieldVisits] = useState<any[]>([]);
  const [liveProfiles, setLiveProfiles] = useState<any[]>([]);
  const [photoLinks, setPhotoLinks] = useState<globalThis.Map<string, string>>(new globalThis.Map());
  // Map markers show selfies through short-lived private links.
  useEffect(() => {
    const urls = [...attendance.map((p: any) => p.selfie_url), ...activeFieldVisits.map((v: any) => v.lastLog?.selfie_url)];
    let alive = true;
    getSignedUrls(urls).then((m) => { if (alive) setPhotoLinks(m); });
    return () => { alive = false; };
  }, [attendance, activeFieldVisits]);
  
  // Logic: If Branch Admin, force their assigned branch strictly.
  let initialBranch = localStorage.getItem('admin_branch') || 'All Branches';
  if (userRole === 'Branch Admin') {
    initialBranch = userProfile?.branch || 'Unassigned';
  }

  const [selectedBranch, setSelectedBranch] = useState<string>(initialBranch);

  const [isSidebarOpen, setIsSidebarOpen] = useState(false);

  const fetchData = async () => {
    // Initial branch fetch
    const { data: bData } = await supabase.from('branches').select('name').order('name');
    if (bData) setBranches(bData);
      
    const { data } = await supabase
      .from('attendance')
      .select('*, profiles(full_name, branch, department)')
      .order('timestamp', { ascending: false })
      .limit(100);
      
      
    if (data) setAttendance(data);

    const { data: pData } = await supabase
      .from('profiles')
      .select('*')
      .not('current_latitude', 'is', null)
      .not('current_longitude', 'is', null);
      
    if (pData) setLiveProfiles(pData);

    const { data: fData } = await supabase
      .from('field_visits')
      .select('*, profiles(full_name, branch, department)')
      .in('status', ['Active', 'Paused']);
    
    if (fData && fData.length > 0) {
      // For each visit, get the latest log
      const visitIds = fData.map(v => v.id);
      const { data: lData } = await supabase
        .from('field_visit_logs')
        .select('*')
        .in('visit_id', visitIds)
        .order('timestamp', { ascending: false });
      
      const visitsWithLastPos = fData.map(v => ({
        ...v,
        lastLog: lData?.find(l => l.visit_id === v.id)
      })).filter(v => v.lastLog);
      
      setActiveFieldVisits(visitsWithLastPos);
    } else {
      setActiveFieldVisits([]);
    }
  };

  useEffect(() => {
    fetchData();
    const interval = setInterval(fetchData, 30000); // 30s Polling for "live" feel
    return () => clearInterval(interval);
  }, []);

  const handleLogout = async () => {
    await supabase.auth.signOut();
  };

  const mapCenter: [number, number] = [18.5204, 73.8567];

  return (
    <div className="flex bg-slate-50 min-h-screen text-slate-800 font-sans relative">
      {/* Mobile Header */}
      <div className="lg:hidden fixed top-0 left-0 right-0 h-16 bg-white border-b border-slate-100 flex items-center justify-between px-4 z-[40] shadow-sm">
        <h1 className="text-xl font-black tracking-tighter text-slate-900 flex items-center space-x-2">
          <span className="w-8 h-8 bg-brand-500 rounded-xl flex items-center justify-center text-white text-xs shadow-lg shadow-brand-500/30">MS</span>
          <span>Minimal<span className="text-brand-500">Stroke</span></span>
        </h1>
        <button 
          onClick={() => setIsSidebarOpen(!isSidebarOpen)}
          className="p-2 text-slate-500 hover:bg-slate-50 rounded-xl transition"
        >
          <div className="w-6 h-5 flex flex-col justify-between">
            <span className={`h-0.5 bg-slate-600 rounded-full transition-all ${isSidebarOpen ? 'rotate-45 translate-y-2' : ''}`} />
            <span className={`h-0.5 bg-slate-600 rounded-full transition-all ${isSidebarOpen ? 'opacity-0' : ''}`} />
            <span className={`h-0.5 bg-slate-600 rounded-full transition-all ${isSidebarOpen ? '-rotate-45 -translate-y-2.5' : ''}`} />
          </div>
        </button>
      </div>

      {/* Sidebar Overlay for Mobile */}
      {isSidebarOpen && (
        <div 
          className="lg:hidden fixed inset-0 bg-slate-900/40 backdrop-blur-sm z-[45]"
          onClick={() => setIsSidebarOpen(false)}
        />
      )}

      <aside className={`
        fixed inset-y-0 left-0 lg:sticky lg:top-0 w-80 bg-white border-r border-slate-100 flex flex-col h-screen shrink-0 shadow-2xl lg:shadow-slate-200/50 z-[50] transition-transform duration-300
        ${isSidebarOpen ? 'translate-x-0' : '-translate-x-full lg:translate-x-0'}
      `}>
        <div className="p-8 border-b border-slate-50">
          <div className="flex items-center justify-between mb-8">
            <h1 className="text-2xl font-black tracking-tighter text-slate-900 flex items-center space-x-2">
              <span className="w-10 h-10 bg-brand-500 rounded-2xl flex items-center justify-center text-white shadow-xl shadow-brand-500/30">MS</span>
              <span>Minimal<span className="text-brand-500">Stroke</span></span>
            </h1>
            <div className="flex bg-slate-50 p-1 rounded-xl border border-slate-100">
              {(['en', 'hi', 'mr'] as const).map(l => (
                <button 
                  key={l}
                  onClick={() => setLanguage(l)}
                  className={`px-2 py-1 text-[10px] font-black uppercase rounded-lg transition ${language === l ? 'bg-white text-brand-500 shadow-sm' : 'text-slate-400 hover:text-slate-600'}`}
                >
                  {l}
                </button>
              ))}
            </div>
          </div>

          <div className="space-y-1 mb-8">
            <label className="text-[10px] font-black text-slate-400 uppercase tracking-widest ml-2 mb-2 block">Environment Context</label>
            {userRole === 'Branch Admin' ? (
              <div className="bg-slate-50 border border-slate-100 p-4 rounded-2xl flex items-center space-x-3">
                <div className="w-2 h-2 rounded-full bg-emerald-500 animate-pulse" />
                <span className="text-sm font-black text-slate-700">{selectedBranch} (Locked)</span>
              </div>
            ) : (
              <select 
                value={selectedBranch}
                onChange={(e) => {
                  setSelectedBranch(e.target.value);
                  localStorage.setItem('admin_branch', e.target.value);
                }}
                className="w-full bg-slate-50 border border-slate-100 p-4 rounded-2xl text-sm font-black text-slate-700 outline-none focus:ring-2 focus:ring-brand-500/20 transition"
              >
                <option>All Branches</option>
                {branches.map(b => (
                  <option key={b.name} value={b.name}>{b.name}</option>
                ))}
              </select>
            )}
          </div>
        </div>

        <nav className="flex-1 overflow-y-auto p-6 space-y-2 custom-scrollbar">
          {[
            { id: 'daily', icon: Clock, label: t('attendance') },
            { id: 'history', icon: History, label: 'History' },
            { id: 'staff', icon: Users, label: t('staff') },
            { id: 'approvals', icon: UserCheck, label: t('approvals') },
            { id: 'field', icon: MapPin, label: 'Field Visits' },
            { id: 'reimbursements', icon: IndianRupee, label: 'Expense Claims', roles: ['Super Admin', 'Admin'] },
            { id: 'loans', icon: IndianRupee, label: t('loans'), roles: ['Super Admin', 'Admin'] },
            { id: 'leaves', icon: FileStack, label: 'Leave Balances' },
            { id: 'branches', icon: Globe, label: t('branches'), roles: ['Super Admin'] },
            { id: 'payroll', icon: IndianRupee, label: 'Payroll', roles: ['Super Admin', 'Admin'] },
            { id: 'audit', icon: History, label: 'Audit Logs', roles: ['Super Admin'] },
            { id: 'holidays', icon: Calendar, label: 'Holiday Manager', roles: ['Super Admin', 'Admin'] },
            { id: 'map', icon: Map, label: 'Live Map' },
            { id: 'calendar', icon: Calendar, label: 'Calendar' },
            { id: 'export', icon: FileStack, label: t('export'), roles: ['Super Admin', 'Admin'] },
            { id: 'settings', icon: Settings, label: t('settings'), roles: ['Super Admin'] }
          ].filter(item => !item.roles || item.roles.includes(userRole as any)).map((item) => (
            <button
              key={item.id}
              onClick={() => {
                setActiveTab(item.id as any);
                setIsSidebarOpen(false);
              }}
              className={`w-full flex items-center space-x-4 px-6 py-4 rounded-2xl transition duration-300 group ${
                activeTab === item.id 
                  ? 'bg-brand-500 text-white shadow-xl shadow-brand-500/30' 
                  : 'text-slate-400 hover:bg-slate-50 hover:text-slate-700'
              }`}
            >
              <item.icon className="w-5 h-5" />
              <span className="font-bold text-sm tracking-tight">{item.label}</span>
            </button>
          ))}
        </nav>

        <div className="p-6 border-t border-slate-50 space-y-2">
          <OpenOsButton compact />
          <button onClick={() => router.push('/dashboard')} className="w-full py-3 text-slate-400 hover:text-slate-700 font-bold text-xs transition text-center">
            Return to App
          </button>
          <div className="flex items-center space-x-3 pr-4">
            <NotificationBell />
            <button onClick={handleLogout} className="flex items-center justify-center space-x-2 py-3 px-4 bg-rose-50 text-rose-600 rounded-xl font-bold text-xs hover:bg-rose-100 transition">
              <LogOut className="w-4 h-4" />
              <span>Logout</span>
            </button>
          </div>
          <div className="px-4 py-2 bg-brand-50 rounded-lg text-[8px] font-black uppercase tracking-[0.2em] text-brand-400 text-center border border-brand-100">
            Version: v2.5.0 • Last Updated: Apr 18, 2026 17:30
          </div>
        </div>
      </aside>

      <main className="flex-1 bg-slate-50 relative overflow-hidden flex flex-col h-screen lg:pt-0 pt-16">
        <div className="flex-1 overflow-auto relative">
           {activeTab === 'daily' && <AdminDailyAttendance selectedBranch={selectedBranch} />}
           {activeTab === 'history' && <AdminHistoricalAttendance selectedBranch={selectedBranch} />}
           {activeTab === 'staff' && <AdminStaff selectedBranch={selectedBranch} />}
           {activeTab === 'calendar' && <AdminCalendar selectedBranch={selectedBranch} />}
           {activeTab === 'approvals' && <AdminApprovals selectedBranch={selectedBranch} />}
           {activeTab === 'branches' && <AdminBranches />}
           {activeTab === 'reimbursements' && <ExpenseApprovals selectedBranch={selectedBranch} />}
           {activeTab === 'loans' && <AdminLoans selectedBranch={selectedBranch} />}
           {activeTab === 'settings' && <AdminSettings />}
           {activeTab === 'export' && <ExportModule selectedBranch={selectedBranch} />}
           {activeTab === 'leaves' && <AdminLeaveMatrix selectedBranch={selectedBranch} />}
           {activeTab === 'audit' && <AuditLogs />}
           {activeTab === 'payroll' && <PayrollProcessor selectedBranch={selectedBranch} />}
            {activeTab === 'holidays' && <AdminHolidays />}
            {activeTab === 'field' && <AdminFieldVisits />}

           {activeTab === 'map' && (
             <div className="h-full w-full z-0 relative shadow-inner">
               <MapContainer center={mapCenter} zoom={13} className="h-full w-full">
                 <TileLayer
                   attribution='&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors'
                   url="https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png"
                 />
                 <MapBoundsFitter attendance={attendance} activeFieldVisits={activeFieldVisits} liveProfiles={liveProfiles} selectedBranch={selectedBranch} />
                 
                 {/* Live Tracking Profiles */}
                 {liveProfiles
                   .filter(p => p.current_latitude && p.current_longitude && (selectedBranch === 'All Branches' || p.branch === selectedBranch))
                   .map((profile: any) => {
                     const isRecent = new Date(profile.last_location_update).getTime() > Date.now() - 5 * 60 * 1000;
                     return (
                     <Marker 
                       key={`live-${profile.id}`} 
                       position={[profile.current_latitude, profile.current_longitude]} 
                       icon={createLiveIcon()}
                     >
                       <Popup className="premium-popup">
                         <div className="text-center font-sans tracking-tight min-w-[140px]">
                           <h3 className="font-bold text-sm text-slate-800 mb-1">{profile.full_name}</h3>
                           <p className="text-[10px] font-black text-blue-500 uppercase tracking-widest mb-2">LIVE TRACKING</p>
                           <span className={`inline-block px-3 py-1 text-[10px] rounded-full font-bold uppercase tracking-widest ${isRecent ? 'bg-emerald-50 text-emerald-700 border border-emerald-200' : 'bg-amber-50 text-amber-700 border border-amber-200'}`}>
                             {isRecent ? 'Active Now' : 'Last Known'}
                           </span>
                           <p className="mt-2 text-[9px] font-bold text-slate-400">Updated: {new Date(profile.last_location_update).toLocaleTimeString()}</p>
                           {profile.branch && <p className="mt-1 text-[8px] font-black text-slate-400 uppercase tracking-widest">{profile.branch}</p>}
                         </div>
                       </Popup>
                     </Marker>
                   )})}
                 
                 {/* Static Punch Markers (Faded) */}
                 {attendance
                   .filter(p => p.latitude && p.longitude && (selectedBranch === 'All Branches' || p.profiles?.branch === selectedBranch))
                   .map((punch: any) => (
                   <Marker 
                     key={punch.id} 
                     position={[punch.latitude, punch.longitude]} 
                     icon={photoLinks.get(punch.selfie_url) ? createSelfieIcon(photoLinks.get(punch.selfie_url)!) : DefaultIcon}
                   >
                     <Popup className="premium-popup">
                       <div className="text-center font-sans tracking-tight min-w-[140px]">
                         <h3 className="font-bold text-sm text-slate-800 mb-1">{punch.profiles?.full_name || 'Verified Staff'}</h3>
                         <p className="text-xs font-semibold text-slate-500 mb-2 bg-slate-50 rounded py-1 border border-slate-100">{punch.type} Punch @ {new Date(punch.timestamp).toLocaleTimeString()}</p>
                         <span className="inline-block px-3 py-1 bg-emerald-50 text-emerald-700 border border-emerald-200 text-[10px] rounded-full font-bold uppercase tracking-widest">{punch.status}</span>
                         {punch.profiles?.branch && <p className="mt-2 text-[8px] font-black text-slate-400 uppercase tracking-widest">{punch.profiles.branch}</p>}
                       </div>
                     </Popup>
                   </Marker>
                 ))}

                  {activeFieldVisits
                    .filter(v => v.lastLog && (selectedBranch === 'All Branches' || v.profiles?.branch === selectedBranch))
                    .map((v: any) => (
                    <Marker 
                      key={`field-${v.id}`} 
                      position={[v.lastLog.latitude, v.lastLog.longitude]} 
                      icon={photoLinks.get(v.lastLog.selfie_url) ? createSelfieIcon(photoLinks.get(v.lastLog.selfie_url)!) : FieldIcon}
                    >
                      <Popup className="premium-popup">
                        <div className="text-center font-sans tracking-tight min-w-[140px]">
                          <div className="w-8 h-8 bg-blue-500 rounded-full flex items-center justify-center text-white mx-auto mb-2 shadow-lg">
                            <MapPin className="w-4 h-4" />
                          </div>
                          <h3 className="font-bold text-sm text-slate-800 mb-1">{v.profiles?.full_name}</h3>
                          <p className="text-[10px] font-black text-blue-500 uppercase tracking-widest mb-2">ON FIELD VISIT</p>
                          <div className="bg-slate-50 rounded-xl p-2 border border-slate-100 mb-2">
                             <p className="text-[9px] font-bold text-slate-400 uppercase tracking-tighter">Current Distance</p>
                             <p className="text-sm font-black text-slate-700">{v.total_km.toFixed(1)} KM</p>
                          </div>
                          <p className="text-[9px] font-bold text-slate-400">Last Active: {new Date(v.lastLog.timestamp).toLocaleTimeString()}</p>
                        </div>
                      </Popup>
                    </Marker>
                  ))}
                </MapContainer>
             </div>
           )}
        </div>
      </main>
    </div>
  );
}
