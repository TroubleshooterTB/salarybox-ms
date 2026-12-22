'use client';

// Factory gate log, made for the security guard's phone: visitors, vendor and transporter vehicles, material in and
// out. Returnable items (sent for repair, tools lent) carry a return date; ones not back are flagged to Admin.
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { GATE_KIND, openStored, uploadOfficeFile } from '@/lib/office';

interface Entry { id: string; plant_name: string | null; direction: string; kind: string; name: string; phone: string | null; company: string | null; vehicle_no: string | null; meeting: string | null; purpose: string | null; reference: string | null; items: string | null; returnable: boolean; return_due: string | null; returned_at: string | null; photo_path: string | null; at: string; left_at: string | null; recorded_by: string | null }

type Lang = 'en' | 'hi' | 'mr';
const T: Record<string, Record<Lang, string>> = {
  in: { en: 'Coming in', hi: 'अंदर आ रहे', mr: 'आत येत आहे' },
  out: { en: 'Going out', hi: 'बाहर जा रहे', mr: 'बाहेर जात आहे' },
  name: { en: 'Name', hi: 'नाम', mr: 'नाव' },
  phone: { en: 'Phone', hi: 'फ़ोन', mr: 'फोन' },
  company: { en: 'Company', hi: 'कंपनी', mr: 'कंपनी' },
  vehicle: { en: 'Vehicle number', hi: 'गाड़ी नंबर', mr: 'गाडी नंबर' },
  meeting: { en: 'Meeting whom', hi: 'किससे मिलना है', mr: 'कोणाला भेटायचे' },
  items: { en: 'Items / material', hi: 'सामान', mr: 'माल / सामान' },
  ref: { en: 'PO / challan no.', hi: 'PO / चालान नंबर', mr: 'PO / चलन नंबर' },
  photo: { en: 'Photo', hi: 'फ़ोटो', mr: 'फोटो' },
  returnable: { en: 'Comes back (returnable)', hi: 'वापस आएगा', mr: 'परत येणार' },
  due: { en: 'Back by', hi: 'वापसी की तारीख', mr: 'परत येण्याची तारीख' },
  save: { en: 'Save entry', hi: 'एंट्री सेव करें', mr: 'नोंद सेव्ह करा' },
  left: { en: 'Left', hi: 'चले गए', mr: 'गेले' },
  back: { en: 'Came back', hi: 'वापस आया', mr: 'परत आले' },
  inside: { en: 'Inside now', hi: 'अभी अंदर', mr: 'आता आत' },
  notback: { en: 'Not back yet', hi: 'अभी वापस नहीं आया', mr: 'अजून परत आले नाही' },
  today: { en: 'Today', hi: 'आज', mr: 'आज' },
  visitor: { en: 'Visitor', hi: 'मेहमान', mr: 'पाहुणे' },
  vendor_vehicle: { en: 'Vendor vehicle', hi: 'सप्लायर की गाड़ी', mr: 'सप्लायरची गाडी' },
  transporter: { en: 'Transporter', hi: 'ट्रांसपोर्टर', mr: 'ट्रान्सपोर्टर' },
  material: { en: 'Material', hi: 'सामान', mr: 'माल' },
  other: { en: 'Other', hi: 'अन्य', mr: 'इतर' },
};

export default function GatePage() {
  const office = useWorkspaceAccess().can('office', 'view');
  const [lang, setLang] = useState<Lang>('en');
  const [rows, setRows] = useState<Entry[]>([]);
  const [f, setF] = useState<Record<string, string>>({ direction: 'in', kind: 'visitor' });
  const [ret, setRet] = useState(false);
  const [photo, setPhoto] = useState<File | null>(null);
  const [day, setDay] = useState(new Date().toISOString().slice(0, 10));
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const t = (k: string) => T[k]?.[lang] || k;
  useEffect(() => { const l = localStorage.getItem('ms-gate-lang'); if (l === 'hi' || l === 'mr' || l === 'en') setLang(l); }, []);
  const load = useCallback(async () => { const { data } = await supabase.from('gate_entry_list').select('*').order('at', { ascending: false }).limit(300); setRows((data as Entry[]) || []); }, []);
  useEffect(() => { load(); }, [load]);
  const inside = useMemo(() => rows.filter((r) => r.direction === 'in' && r.kind !== 'material' && !r.left_at && r.at.slice(0, 10) === new Date().toISOString().slice(0, 10)), [rows]);
  const out = useMemo(() => rows.filter((r) => r.returnable && !r.returned_at), [rows]);
  const dayRows = useMemo(() => rows.filter((r) => new Date(r.at).toLocaleDateString('en-CA', { timeZone: 'Asia/Kolkata' }) === day), [rows, day]);

  const save = async () => {
    setMsg(null);
    try {
      const path = photo ? await uploadOfficeFile('gate', photo) : null;
      const { error } = await supabase.rpc('os_gate_add', { p: { ...f, returnable: ret, photo_path: path } });
      if (error) throw error;
      setMsg({ tone: 'ok', text: `${f.name} recorded.` }); setF({ direction: f.direction, kind: f.kind }); setRet(false); setPhoto(null); load();
    } catch (e) { setMsg({ tone: 'bad', text: rpcError(e as { message?: string }) }); }
  };
  const mark = async (id: string, what: 'left' | 'returned') => {
    const { error } = await supabase.rpc('os_gate_mark', { p_id: id, p_what: what });
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else load();
  };
  const row = (r: Entry) => (
    <div key={r.id} className="flex flex-wrap items-center gap-2 py-2.5">
      <div className="min-w-0 basis-full sm:basis-0 sm:flex-1">
        <div className="text-sm font-semibold">{r.name}{r.company ? <span className="font-normal text-ms-muted"> · {r.company}</span> : ''}</div>
        <div className="text-xs text-ms-muted">
          {GATE_KIND[r.kind]} · {when(r.at)}{r.vehicle_no ? ` · ${r.vehicle_no}` : ''}{r.meeting ? ` · meeting ${r.meeting}` : ''}{r.items ? ` · ${r.items}` : ''}{r.reference ? ` · ${r.reference}` : ''}{r.phone ? ` · ${r.phone}` : ''}
          {r.left_at ? ` · left ${when(r.left_at)}` : ''}
        </div>
      </div>
      <Badge tone={r.direction === 'in' ? 'ok' : 'accent'}>{r.direction === 'in' ? t('in') : t('out')}</Badge>
      {r.returnable && (r.returned_at ? <Badge tone="ok">{t('back')}</Badge> : <Badge tone={r.return_due && r.return_due < new Date().toISOString().slice(0, 10) ? 'bad' : 'warn'}>{t('due')} {shortDate(r.return_due)}</Badge>)}
      {r.photo_path && <Button size="sm" variant="ghost" onClick={() => openStored(r.photo_path!)}>{t('photo')}</Button>}
      {r.direction === 'in' && r.kind !== 'material' && !r.left_at && <Button size="sm" variant="ghost" onClick={() => mark(r.id, 'left')}>{t('left')}</Button>}
      {r.returnable && !r.returned_at && <Button size="sm" variant="ghost" onClick={() => mark(r.id, 'returned')}>{t('back')}</Button>}
    </div>
  );

  return (
    <>
      <PageHeader title="Gate log" subtitle="Who and what came in and went out of the factory gate. Items sent out to come back are tracked until they return."
        actions={<Select value={lang} onChange={(e) => { const l = e.target.value as Lang; setLang(l); localStorage.setItem('ms-gate-lang', l); }}><option value="en">English</option><option value="hi">हिंदी</option><option value="mr">मराठी</option></Select>} />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="grid gap-4 lg:grid-cols-[minmax(0,420px)_1fr]">
        <Card title={f.direction === 'in' ? t('in') : t('out')}>
          <div className="mb-3 grid grid-cols-2 gap-2">
            {(['in', 'out'] as const).map((d) => (
              <button key={d} onClick={() => setF({ ...f, direction: d })} className={`rounded-ms border px-3 py-3 text-sm font-bold ${f.direction === d ? 'border-ms-accent bg-ms-accent-soft text-ms-accent' : 'border-ms-line text-ms-muted'}`}>{t(d)}</button>
            ))}
          </div>
          <div className="mb-3 flex flex-wrap gap-1.5">
            {Object.keys(GATE_KIND).map((k) => (
              <button key={k} onClick={() => setF({ ...f, kind: k })} className={`rounded-ms border px-2.5 py-1.5 text-xs font-semibold ${f.kind === k ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted'}`}>{t(k)}</button>
            ))}
          </div>
          <div className="space-y-2">
            <Field label={t('name')}><Input value={f.name || ''} onChange={(e) => setF({ ...f, name: e.target.value })} /></Field>
            <div className="grid grid-cols-2 gap-2">
              <Field label={t('phone')}><Input inputMode="tel" value={f.phone || ''} onChange={(e) => setF({ ...f, phone: e.target.value })} /></Field>
              <Field label={t('vehicle')}><Input value={f.vehicle_no || ''} placeholder="MH12AB1234" onChange={(e) => setF({ ...f, vehicle_no: e.target.value })} /></Field>
            </div>
            <Field label={t('company')}><Input value={f.company || ''} onChange={(e) => setF({ ...f, company: e.target.value })} /></Field>
            {f.kind === 'visitor'
              ? <Field label={t('meeting')}><Input value={f.meeting || ''} onChange={(e) => setF({ ...f, meeting: e.target.value })} /></Field>
              : <>
                  <Field label={t('items')}><Input value={f.items || ''} onChange={(e) => setF({ ...f, items: e.target.value })} /></Field>
                  <Field label={t('ref')}><Input value={f.reference || ''} onChange={(e) => setF({ ...f, reference: e.target.value })} /></Field>
                </>}
            <Field label={t('photo')}><Input type="file" accept="image/*" capture="environment" onChange={(e) => setPhoto(e.target.files?.[0] || null)} /></Field>
            {f.direction === 'out' && <Toggle checked={ret} onChange={setRet} label={t('returnable')} />}
            {ret && <Field label={t('due')}><Input type="date" value={f.return_due || ''} onChange={(e) => setF({ ...f, return_due: e.target.value })} /></Field>}
            <Button className="w-full" onClick={save}>{t('save')}</Button>
          </div>
        </Card>
        <div className="space-y-4">
          {inside.length > 0 && <Card title={`${t('inside')} (${inside.length})`}><div className="divide-y divide-ms-line">{inside.map(row)}</div></Card>}
          {out.length > 0 && <Card title={`${t('notback')} (${out.length})`}><div className="divide-y divide-ms-line">{out.map(row)}</div></Card>}
          <Card title={day === new Date().toISOString().slice(0, 10) ? t('today') : shortDate(day)} actions={office && <Input type="date" value={day} onChange={(e) => setDay(e.target.value)} />}>
            {dayRows.length === 0 && <p className="text-sm text-ms-muted">No entries.</p>}
            <div className="divide-y divide-ms-line">{dayRows.map(row)}</div>
          </Card>
        </div>
      </div>
    </>
  );
}
