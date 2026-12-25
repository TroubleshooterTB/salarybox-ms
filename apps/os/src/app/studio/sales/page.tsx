'use client';

// Sales settings: company details printed on quotes, quote terms, discount limits per role, and the lists Sales
// picks from (segments, lead sources, stages, lost reasons). Every change is audited by the database.
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Table, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { useStudioAccess } from '@/components/studio/StudioShell';
import { errorText } from '@/lib/os';

type Tab = 'company' | 'terms' | 'discounts' | 'segments' | 'sources' | 'stages' | 'lost';
const TABS: [Tab, string][] = [
  ['company', 'Company details'], ['terms', 'Quote terms'], ['discounts', 'Discount limits'],
  ['segments', 'Segments'], ['sources', 'Lead sources'], ['stages', 'Pipeline stages'], ['lost', 'Lost reasons'],
];

export default function SalesSettingsPage() {
  const access = useStudioAccess();
  const canEdit = access.can('studio.settings', 'edit');
  const [tab, setTab] = useState<Tab>('company');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const report = useCallback((e: unknown, ok = 'Saved.') => setMsg(e ? { tone: 'bad', text: errorText(e) } : { tone: 'ok', text: ok }), []);

  return (
    <>
      <PageHeader
        title="Sales settings"
        subtitle="What quotes print, who can give how much discount, and the lists salespeople choose from. Changes apply to new work straight away; quotes already sent keep what they were made with."
      />
      <div className="mb-4 flex flex-wrap gap-1">
        {TABS.map(([t, label]) => (
          <button key={t} onClick={() => { setTab(t); setMsg(null); }}
            className={`rounded-ms border px-3 py-1.5 text-sm ${tab === t ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted hover:text-ms-ink'}`}>
            {label}
          </button>
        ))}
      </div>
      {!canEdit && <div className="mb-4"><Notice>You can view these settings. Only Studio settings editors can change them.</Notice></div>}
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {tab === 'company' && <CompanyTab canEdit={canEdit} report={report} />}
      {tab === 'terms' && <TermsTab canEdit={canEdit} report={report} />}
      {tab === 'discounts' && <><DiscountTab canEdit={canEdit} report={report} /><div className="mt-4"><BrandDiscountTab canEdit={canEdit} report={report} /></div></>}
      {tab === 'segments' && (
        <ListTab table="sales_segments" canEdit={canEdit} report={report} addLabel="Add segment"
          note="Every lead and quote has a segment. It sets the quote's validity, the default booking advance and whether the cover page is ticked."
          cols={[
            { key: 'quote_validity_days', label: 'Quote valid (days)', kind: 'int', min: 1, max: 365, def: 15 },
            { key: 'advance_pct', label: 'Advance %', kind: 'num', min: 0, max: 100, def: 50 },
            { key: 'cover_page', label: 'Cover page', kind: 'bool', def: false },
          ]} />
      )}
      {tab === 'sources' && (
        <ListTab table="lead_sources" canEdit={canEdit} report={report} addLabel="Add source"
          note="Where enquiries come from. The response time is how soon a new lead must get its first call or message; after that it is flagged on My day and the Sales Head is alerted."
          cols={[{ key: 'sla_minutes', label: 'Respond within', kind: 'minutes', min: 5, max: 10080, def: 480 }]} />
      )}
      {tab === 'stages' && (
        <ListTab table="lead_stages" canEdit={canEdit} report={report} fixed
          note="Names and win chance can be changed. The stages themselves are fixed because reports and the order flow depend on them. Win chance weights the expected pipeline value."
          cols={[
            { key: 'probability', label: 'Win chance %', kind: 'num', min: 0, max: 100, def: 0 },
            { key: 'is_closed', label: 'Closed', kind: 'flag' },
            { key: 'is_won', label: 'Won', kind: 'flag' },
          ]} />
      )}
      {tab === 'lost' && (
        <ListTab table="lost_reasons" canEdit={canEdit} report={report} addLabel="Add reason"
          note="A lead can only be marked lost with one of these reasons. Ticked reasons also need a written note."
          cols={[{ key: 'needs_note', label: 'Needs a note', kind: 'bool', def: false }]} />
      )}
    </>
  );
}

type Report = (e: unknown, ok?: string) => void;

// ---------------------------------------------------------------- settings stored in os_settings
async function loadSetting<T>(key: string): Promise<T | null> {
  const { data } = await supabase.from('os_settings').select('value').eq('key', key).maybeSingle();
  return (data?.value as T) ?? null;
}
async function saveSetting(key: string, value: unknown, description: string) {
  const { data: u } = await supabase.auth.getUser();
  return supabase.from('os_settings').upsert({ key, value, description, updated_at: new Date().toISOString(), updated_by: u.user?.id ?? null });
}

interface Bank { name?: string; account?: string; ifsc?: string; branch?: string }
interface Company { legal_name: string; gstin: string | null; pan?: string | null; address: string | null; city: string | null; phone: string | null;
  email: string | null; upi?: string | null; bank?: Bank | null; [k: string]: unknown }
const EMPTY_CO: Company = { legal_name: '', gstin: null, pan: null, address: null, city: null, phone: null, email: null, upi: null, bank: null };
const GSTIN_RE = /^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$/;

function CompanyTab({ canEdit, report }: { canEdit: boolean; report: Report }) {
  const [saved, setSaved] = useState<Company>(EMPTY_CO);
  const [f, setF] = useState<Company>(EMPTY_CO);
  useEffect(() => { loadSetting<Company>('company.profile').then((v) => { const c = { ...EMPTY_CO, ...(v || {}) }; setSaved(c); setF(c); }); }, []);
  const set = (k: string, v: string) => setF((p) => ({ ...p, [k]: k === 'gstin' || k === 'pan' ? v.toUpperCase().replace(/\s/g, '') : v }));
  const setBank = (k: keyof Bank, v: string) => setF((p) => ({ ...p, bank: { ...(p.bank || {}), [k]: k === 'ifsc' ? v.toUpperCase().replace(/\s/g, '') : v } }));
  const ifscBad = !!f.bank?.ifsc && !/^[A-Z]{4}0[A-Z0-9]{6}$/.test(f.bank.ifsc);
  const gstinBad = !!f.gstin && !GSTIN_RE.test(f.gstin);
  const emailBad = !!f.email && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(f.email);
  const dirty = JSON.stringify(f) !== JSON.stringify(saved);
  const missing = (['gstin', 'address', 'phone', 'email'] as const).filter((k) => !saved[k]);

  const save = async () => {
    const bank = f.bank && Object.values(f.bank).some((v) => String(v || '').trim())
      ? { name: f.bank.name?.trim() || '', account: f.bank.account?.trim() || '', ifsc: f.bank.ifsc?.trim() || '', branch: f.bank.branch?.trim() || '' } : null;
    const clean: Company = {
      ...f,
      legal_name: f.legal_name.trim(), pan: f.pan?.trim() || null, upi: f.upi?.trim() || null, bank,
      gstin: f.gstin?.trim() || null, address: f.address?.trim() || null, city: f.city?.trim() || null,
      phone: f.phone?.trim() || null, email: f.email?.trim().toLowerCase() || null,
    };
    if (!clean.legal_name) return report('The company name is needed.');
    const { error } = await saveSetting('company.profile', clean, 'Company name, GSTIN and address printed on quotes and invoices');
    report(error);
    if (!error) { setSaved(clean); setF(clean); }
  };

  return (
    <div className="grid gap-4 lg:grid-cols-[1fr_360px]">
      <Card title="Printed on every quote and invoice">
        <div className="grid gap-3 sm:grid-cols-2">
          <div className="sm:col-span-2"><Field label="Registered name *"><Input disabled={!canEdit} value={f.legal_name} onChange={(e) => set('legal_name', e.target.value)} /></Field></div>
          <Field label="GSTIN" hint={gstinBad ? 'This does not look like a GSTIN (15 characters, e.g. 27ABCDE1234F1Z5).' : 'One GSTIN for all three brands.'}>
            <Input disabled={!canEdit} value={f.gstin || ''} maxLength={15} placeholder="27ABCDE1234F1Z5"
              className={gstinBad ? 'border-ms-bad font-mono' : 'font-mono'} onChange={(e) => set('gstin', e.target.value)} />
          </Field>
          <Field label="City"><Input disabled={!canEdit} value={f.city || ''} onChange={(e) => set('city', e.target.value)} /></Field>
          <div className="sm:col-span-2"><Field label="Registered address" hint="One line; it prints under the company name.">
            <Input disabled={!canEdit} value={f.address || ''} onChange={(e) => set('address', e.target.value)} placeholder="Office no., building, road, area, Pune 411045" />
          </Field></div>
          <Field label="Office phone" hint="The company number, not a personal one. Each salesperson's own number prints beside their name.">
            <Input disabled={!canEdit} value={f.phone || ''} onChange={(e) => set('phone', e.target.value)} placeholder="+91 20 0000 0000" />
          </Field>
          <Field label="Office email" hint={emailBad ? 'Check the email address.' : undefined}>
            <Input disabled={!canEdit} type="email" value={f.email || ''} onChange={(e) => set('email', e.target.value)} placeholder="hello@minimalstroke.com" />
          </Field>
          <Field label="PAN"><Input disabled={!canEdit} className="font-mono" maxLength={10} value={f.pan || ''} onChange={(e) => set('pan', e.target.value)} /></Field>
          <Field label="UPI ID" hint="Printed as a QR on invoices for the balance."><Input disabled={!canEdit} value={f.upi || ''} onChange={(e) => set('upi', e.target.value)} placeholder="name@bank" /></Field>
          <div className="sm:col-span-2 mt-2 text-xs font-semibold uppercase tracking-wider text-ms-muted">Bank account printed on invoices</div>
          <Field label="Bank"><Input disabled={!canEdit} value={f.bank?.name || ''} onChange={(e) => setBank('name', e.target.value)} /></Field>
          <Field label="Branch"><Input disabled={!canEdit} value={f.bank?.branch || ''} onChange={(e) => setBank('branch', e.target.value)} /></Field>
          <Field label="Account number"><Input disabled={!canEdit} className="font-mono" value={f.bank?.account || ''} onChange={(e) => setBank('account', e.target.value.replace(/\s/g, ''))} /></Field>
          <Field label="IFSC" hint={ifscBad ? 'An IFSC is 11 characters, e.g. PUNB0014110.' : undefined}>
            <Input disabled={!canEdit} className={ifscBad ? 'border-ms-bad font-mono' : 'font-mono'} maxLength={11} value={f.bank?.ifsc || ''} onChange={(e) => setBank('ifsc', e.target.value)} /></Field>
        </div>
        {canEdit && (
          <div className="mt-4 flex items-center gap-3">
            <Button disabled={!dirty || gstinBad || emailBad || ifscBad} onClick={save}>Save company details</Button>
            {dirty && <span className="text-xs text-ms-warn">Unsaved changes</span>}
          </div>
        )}
      </Card>
      <div className="space-y-4">
        <Card title="How it prints">
          <div className="rounded-ms border border-ms-line p-3 text-right text-[11px] leading-relaxed text-ms-muted">
            <div className="font-semibold text-ms-ink">{f.legal_name || 'Company name'}</div>
            {f.address && <div>{f.address}</div>}
            {f.gstin && <div>GSTIN {f.gstin}</div>}
            <div>{[f.phone, f.email, 'brand website'].filter(Boolean).join(' · ')}</div>
          </div>
          <p className="mt-2 text-[11px] text-ms-muted">Brand name, tagline and website come from Brands &amp; plants.</p>
        </Card>
        {missing.length > 0 && (
          <Notice tone="warn">Not filled in yet: {missing.map((m) => ({ gstin: 'GSTIN', address: 'address', phone: 'phone', email: 'email' })[m]).join(', ')}. Quotes print without them until they are saved.</Notice>
        )}
      </div>
    </div>
  );
}

// ---------------------------------------------------------------- quote terms
const FIELDS: [string, string, string][] = [
  ['{valid_until}', 'Valid-until date', '04 Jan 2027'],
  ['{validity_days}', 'Days the quote is valid', '15'],
  ['{advance_pct}', 'Booking advance %', '50'],
  ['{gst_mode}', 'GST wording', 'include GST'],
  ['{brand}', 'Selling brand', 'Minimal Stroke'],
];
const sample = (t: string) => FIELDS.reduce((s, [k, , v]) => s.replaceAll(k, v), t);

function TermsTab({ canEdit, report }: { canEdit: boolean; report: Report }) {
  const [saved, setSaved] = useState<string[]>([]);
  const [lines, setLines] = useState<string[]>([]);
  const [focus, setFocus] = useState(0);
  useEffect(() => { loadSetting<string[]>('sales.quote_terms').then((v) => { setSaved(v || []); setLines(v || []); }); }, []);
  const dirty = JSON.stringify(lines) !== JSON.stringify(saved);
  const unknown = useMemo(() => {
    const ok = new Set(FIELDS.map(([k]) => k));
    return [...new Set(lines.flatMap((l) => l.match(/\{[a-z_]+\}/g) || []).filter((m) => !ok.has(m)))];
  }, [lines]);

  const edit = (i: number, v: string) => setLines((p) => p.map((x, j) => (j === i ? v : x)));
  const move = (i: number, d: -1 | 1) => setLines((p) => {
    const j = i + d; if (j < 0 || j >= p.length) return p;
    const n = [...p]; [n[i], n[j]] = [n[j], n[i]]; return n;
  });
  const insertField = (k: string) => { if (!lines.length) return; edit(focus, (lines[focus] || '').trimEnd() + ' ' + k); };
  const save = async () => {
    const clean = lines.map((l) => l.trim()).filter(Boolean);
    const { error } = await saveSetting('sales.quote_terms', clean, 'Default terms printed on quotes (live fields in braces)');
    report(error);
    if (!error) { setSaved(clean); setLines(clean); }
  };

  return (
    <div className="grid gap-4 lg:grid-cols-[1fr_380px]">
      <Card title={`Terms (${lines.length})`}>
        <p className="mb-3 text-xs text-ms-muted">
          One line per term, printed in this order on every brand&apos;s quotes. Words in braces are filled from the quote, so the
          terms always match its own validity, advance and GST setting.
        </p>
        <div className="space-y-2">
          {lines.map((l, i) => (
            <div key={i} className="flex items-start gap-2">
              <span className="w-5 pt-2 text-right text-xs text-ms-muted">{i + 1}.</span>
              <textarea rows={2} disabled={!canEdit} value={l} onFocus={() => setFocus(i)} onChange={(e) => edit(i, e.target.value)}
                className="min-h-9 flex-1 rounded-ms border border-ms-line bg-ms-surface px-3 py-2 text-sm text-ms-ink outline-none focus:border-ms-ink disabled:opacity-60" />
              {canEdit && (
                <div className="flex flex-col gap-0.5">
                  <button className="text-xs text-ms-muted hover:text-ms-ink disabled:opacity-30" disabled={i === 0} onClick={() => move(i, -1)} aria-label="Move up">▲</button>
                  <button className="text-xs text-ms-muted hover:text-ms-ink disabled:opacity-30" disabled={i === lines.length - 1} onClick={() => move(i, 1)} aria-label="Move down">▼</button>
                  <button className="text-xs text-ms-bad" onClick={() => setLines((p) => p.filter((_, j) => j !== i))} aria-label="Remove">✕</button>
                </div>
              )}
            </div>
          ))}
        </div>
        {canEdit && (
          <div className="mt-4 flex flex-wrap items-center gap-2">
            <Button variant="ghost" size="sm" onClick={() => { setLines((p) => [...p, '']); setFocus(lines.length); }}>+ Add term</Button>
            <Button size="sm" disabled={!dirty || unknown.length > 0} onClick={save}>Save terms</Button>
            {dirty && <Button variant="ghost" size="sm" onClick={() => setLines(saved)}>Undo changes</Button>}
            {dirty && <span className="text-xs text-ms-warn">Unsaved changes</span>}
          </div>
        )}
        {unknown.length > 0 && <div className="mt-3"><Notice tone="bad">Unknown field {unknown.join(', ')}. Use one of the fields on the right.</Notice></div>}
      </Card>
      <div className="space-y-4">
        <Card title="Live fields">
          <div className="space-y-1.5">
            {FIELDS.map(([k, label, v]) => (
              <div key={k} className="flex items-center justify-between gap-2 text-xs">
                <span><code className="rounded bg-ms-line/40 px-1 font-mono">{k}</code> <span className="text-ms-muted">{label}</span></span>
                {canEdit && <Button size="sm" variant="ghost" onClick={() => insertField(k)}>Insert</Button>}
              </div>
            ))}
          </div>
          <p className="mt-2 text-[11px] text-ms-muted">Insert adds the field to the end of the term you last clicked.</p>
        </Card>
        <Card title="Preview (sample quote)">
          <ol className="list-decimal space-y-1 pl-4 text-[11px] leading-relaxed text-ms-ink">
            {lines.filter((l) => l.trim()).map((l, i) => <li key={i}>{sample(l)}</li>)}
          </ol>
        </Card>
      </div>
    </div>
  );
}

// ---------------------------------------------------------------- discount limits
interface Limit { role_code: string; max_pct: number }
function DiscountTab({ canEdit, report }: { canEdit: boolean; report: Report }) {
  const [rows, setRows] = useState<Limit[]>([]);
  const [roles, setRoles] = useState<{ code: string; name: string }[]>([]);
  const [add, setAdd] = useState('');
  const load = useCallback(async () => {
    const [l, r] = await Promise.all([
      supabase.from('sales_discount_limits').select('role_code, max_pct').order('max_pct'),
      supabase.from('role_templates').select('code, name').order('name'),
    ]);
    if (l.error) report(l.error);
    setRows((l.data as Limit[]) || []); setRoles(r.data || []);
  }, [report]);
  useEffect(() => { load(); }, [load]);
  const roleName = (c: string) => roles.find((r) => r.code === c)?.name || c;
  const free = roles.filter((r) => !rows.some((x) => x.role_code === r.code));

  const save = async (role: string, pct: number) => {
    const { data: u } = await supabase.auth.getUser();
    const { error } = await supabase.from('sales_discount_limits')
      .upsert({ role_code: role, max_pct: pct, updated_at: new Date().toISOString(), updated_by: u.user?.id ?? null });
    report(error); if (!error) load();
  };
  const remove = async (role: string) => {
    if (!confirm(`Remove the discount limit for ${roleName(role)}? People with only this role will need approval for any discount.`)) return;
    const { error } = await supabase.from('sales_discount_limits').delete().eq('role_code', role);
    report(error, 'Removed.'); if (!error) load();
  };

  return (
    <Card title="Highest discount each role can give without approval">
      <p className="mb-3 text-xs text-ms-muted">
        Discount is counted per line, off MRP. Above the limit the quote cannot be sent until someone with a higher limit approves it.
        A person with several roles gets the highest of their limits. The Super Admin always counts as at least the GM limit.
      </p>
      <Table head={['Role', 'Up to', '', '']}>
        {rows.map((r) => <LimitRow key={r.role_code} name={roleName(r.role_code)} r={r} canEdit={canEdit} onSave={(p) => save(r.role_code, p)} onRemove={() => remove(r.role_code)} />)}
      </Table>
      {canEdit && free.length > 0 && (
        <div className="mt-4 flex flex-wrap items-center gap-2">
          <Select className="w-64" value={add} onChange={(e) => setAdd(e.target.value)}>
            <option value="">Give another role a limit…</option>
            {free.map((r) => <option key={r.code} value={r.code}>{r.name}</option>)}
          </Select>
          <Button size="sm" variant="ghost" disabled={!add} onClick={() => { save(add, 0); setAdd(''); }}>Add</Button>
        </div>
      )}
    </Card>
  );
}
// Discount anyone in sales may give on one brand's products without approval (for example Urban Jula 40%).
interface BrandLimit { brand_id: string; max_pct: number }
function BrandDiscountTab({ canEdit, report }: { canEdit: boolean; report: Report }) {
  const [rows, setRows] = useState<BrandLimit[]>([]);
  const [brands, setBrands] = useState<{ id: string; name: string }[]>([]);
  const [add, setAdd] = useState('');
  const load = useCallback(async () => {
    const [l, b] = await Promise.all([
      supabase.from('sales_brand_discount_limits').select('brand_id, max_pct'),
      supabase.from('brands').select('id, name').order('name'),
    ]);
    if (l.error) report(l.error);
    setRows((l.data as BrandLimit[]) || []); setBrands(b.data || []);
  }, [report]);
  useEffect(() => { load(); }, [load]);
  const name = (id: string) => brands.find((b) => b.id === id)?.name || id;
  const free = brands.filter((b) => !rows.some((x) => x.brand_id === b.id));
  const save = async (brand: string, pct: number) => {
    const { data: u } = await supabase.auth.getUser();
    const { error } = await supabase.from('sales_brand_discount_limits')
      .upsert({ brand_id: brand, max_pct: pct, updated_at: new Date().toISOString(), updated_by: u.user?.id ?? null });
    report(error); if (!error) load();
  };
  const remove = async (brand: string) => {
    if (!confirm(`Remove the ${name(brand)} discount? Each person's own limit applies again.`)) return;
    const { error } = await supabase.from('sales_brand_discount_limits').delete().eq('brand_id', brand);
    report(error, 'Removed.'); if (!error) load();
  };
  return (
    <Card title="Discount by brand, for everyone in sales">
      <p className="mb-3 text-xs text-ms-muted">
        On this brand&apos;s products anyone in sales can give up to this discount to end customers without approval. If their own limit is higher, theirs applies.
      </p>
      <Table head={['Brand', 'Up to', '', '']}>
        {rows.map((r) => <LimitRow key={r.brand_id} name={name(r.brand_id)} r={{ role_code: r.brand_id, max_pct: r.max_pct }} canEdit={canEdit} onSave={(p) => save(r.brand_id, p)} onRemove={() => remove(r.brand_id)} />)}
      </Table>
      {canEdit && free.length > 0 && (
        <div className="mt-4 flex flex-wrap items-center gap-2">
          <Select className="w-64" value={add} onChange={(e) => setAdd(e.target.value)}>
            <option value="">Give a brand a discount…</option>
            {free.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}
          </Select>
          <Button size="sm" variant="ghost" disabled={!add} onClick={() => { save(add, 0); setAdd(''); }}>Add</Button>
        </div>
      )}
    </Card>
  );
}
function LimitRow({ name, r, canEdit, onSave, onRemove }: { name: string; r: Limit; canEdit: boolean; onSave: (p: number) => void; onRemove: () => void }) {
  const [v, setV] = useState(String(r.max_pct));
  useEffect(() => setV(String(r.max_pct)), [r.max_pct]);
  const n = Number(v);
  const bad = v === '' || !Number.isFinite(n) || n < 0 || n > 100;
  const dirty = !bad && n !== Number(r.max_pct);
  return (
    <tr>
      <td className="font-semibold">{name}</td>
      <td>
        <div className="flex items-center gap-1">
          <Input className={`w-20 ${bad ? 'border-ms-bad' : ''}`} type="number" min={0} max={100} step={0.5} disabled={!canEdit} value={v} onChange={(e) => setV(e.target.value)} />
          <span className="text-ms-muted">%</span>
        </div>
      </td>
      <td>{Number(r.max_pct) >= 100 && <Badge>No limit</Badge>}</td>
      <td className="text-right">
        {canEdit && dirty && <Button size="sm" onClick={() => onSave(n)}>Save</Button>}
        {canEdit && !dirty && <Button size="sm" variant="ghost" onClick={onRemove}>Remove</Button>}
      </td>
    </tr>
  );
}

// ---------------------------------------------------------------- simple lists (segments, sources, stages, lost reasons)
type ColKind = 'int' | 'num' | 'bool' | 'minutes' | 'flag';
interface Col { key: string; label: string; kind: ColKind; min?: number; max?: number; def?: number | boolean }
type Row = Record<string, unknown> & { code: string; name: string; sort: number; is_active: boolean };

const slug = (s: string) => s.toLowerCase().normalize('NFKD').replace(/[^a-z0-9]+/g, '_').replace(/^_+|_+$/g, '').slice(0, 40);
const fmtMinutes = (m: number) => (m % 1440 === 0 ? `${m / 1440} d` : m % 60 === 0 ? `${m / 60} h` : `${m} min`);

function ListTab({ table, cols, note, canEdit, report, addLabel, fixed }:
  { table: string; cols: Col[]; note: string; canEdit: boolean; report: Report; addLabel?: string; fixed?: boolean }) {
  const [rows, setRows] = useState<Row[]>([]);
  const [newName, setNewName] = useState('');
  const load = useCallback(async () => {
    const { data, error } = await supabase.from(table).select('*').order('sort').order('name');
    if (error) report(error);
    setRows((data as Row[]) || []);
  }, [table, report]);
  useEffect(() => { load(); }, [load]);

  const save = async (code: string, patch: Partial<Row>) => {
    const { error } = await supabase.from(table).update(patch).eq('code', code);
    report(error); if (!error) load();
  };
  const create = async () => {
    const name = newName.trim();
    const code = slug(name);
    if (!code) return report('Type a name first.');
    if (rows.some((r) => r.code === code)) return report('That name is already in the list.');
    const row: Record<string, unknown> = { code, name, sort: (rows.reduce((m, r) => Math.max(m, r.sort), 0) || 0) + 10 };
    cols.forEach((c) => { if (c.def !== undefined) row[c.key] = c.def; });
    const { error } = await supabase.from(table).insert(row);
    report(error, `Added “${name}”.`); if (!error) { setNewName(''); load(); }
  };
  const move = async (i: number, d: -1 | 1) => {
    const a = rows[i], b = rows[i + d]; if (!a || !b) return;
    const [sa, sb] = a.sort === b.sort ? [b.sort + d, a.sort] : [b.sort, a.sort];
    const r1 = await supabase.from(table).update({ sort: sa }).eq('code', a.code);
    const r2 = await supabase.from(table).update({ sort: sb }).eq('code', b.code);
    report(r1.error || r2.error, 'Order saved.'); load();
  };

  return (
    <Card>
      <p className="mb-3 text-xs text-ms-muted">{note} Items are never deleted, because old leads still point at them; switch one off to hide it from new work.</p>
      <Table head={['', 'Name', ...cols.map((c) => c.label), 'In use', '']}>
        {rows.map((r, i) => (
          <ListRow key={r.code} r={r} cols={cols} canEdit={canEdit} first={i === 0} last={i === rows.length - 1}
            onMove={(d) => move(i, d)} onSave={(p) => save(r.code, p)} fixed={fixed} />
        ))}
      </Table>
      {canEdit && !fixed && (
        <div className="mt-4 flex flex-wrap items-center gap-2">
          <Input className="w-64" placeholder="Name" value={newName} onChange={(e) => setNewName(e.target.value)}
            onKeyDown={(e) => { if (e.key === 'Enter') create(); }} />
          <Button size="sm" variant="ghost" disabled={!newName.trim()} onClick={create}>{addLabel || 'Add'}</Button>
        </div>
      )}
    </Card>
  );
}

function ListRow({ r, cols, canEdit, first, last, onMove, onSave, fixed }:
  { r: Row; cols: Col[]; canEdit: boolean; first: boolean; last: boolean; onMove: (d: -1 | 1) => void; onSave: (p: Partial<Row>) => void; fixed?: boolean }) {
  const editable = cols.filter((c) => c.kind === 'int' || c.kind === 'num' || c.kind === 'minutes');
  const initial = () => Object.fromEntries([['name', r.name], ...editable.map((c) => [c.key, String(r[c.key] ?? '')])]) as Record<string, string>;
  const [f, setF] = useState<Record<string, string>>(initial);
  // eslint-disable-next-line react-hooks/exhaustive-deps
  useEffect(() => setF(initial()), [r]);
  const errs = editable.filter((c) => {
    const n = Number(f[c.key]);
    return f[c.key] === '' || !Number.isFinite(n) || (c.kind !== 'num' && !Number.isInteger(n)) || (c.min !== undefined && n < c.min) || (c.max !== undefined && n > c.max);
  }).map((c) => c.key);
  const dirty = f.name.trim() !== r.name || editable.some((c) => Number(f[c.key]) !== Number(r[c.key]));
  const ok = dirty && !errs.length && f.name.trim();

  return (
    <tr className={r.is_active ? '' : 'opacity-50'}>
      <td className="w-6">
        {canEdit && (
          <div className="flex flex-col leading-none">
            <button className="text-[10px] text-ms-muted hover:text-ms-ink disabled:opacity-20" disabled={first} onClick={() => onMove(-1)} aria-label="Move up">▲</button>
            <button className="text-[10px] text-ms-muted hover:text-ms-ink disabled:opacity-20" disabled={last} onClick={() => onMove(1)} aria-label="Move down">▼</button>
          </div>
        )}
      </td>
      <td><Input className="w-52" disabled={!canEdit} value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} /></td>
      {cols.map((c) => (
        <td key={c.key}>
          {c.kind === 'bool' && <Toggle checked={!!r[c.key]} disabled={!canEdit} onChange={(v) => onSave({ [c.key]: v } as Partial<Row>)} label={c.label} />}
          {c.kind === 'flag' && (r[c.key] ? <Badge>Yes</Badge> : <span className="text-ms-muted">–</span>)}
          {(c.kind === 'int' || c.kind === 'num' || c.kind === 'minutes') && (
            <div className="flex items-center gap-1.5">
              <Input className={`w-20 ${errs.includes(c.key) ? 'border-ms-bad' : ''}`} type="number" min={c.min} max={c.max}
                step={c.kind === 'num' ? 0.5 : 1} disabled={!canEdit} value={f[c.key]} onChange={(e) => setF({ ...f, [c.key]: e.target.value })} />
              {c.kind === 'minutes' && <span className="whitespace-nowrap text-xs text-ms-muted">min · {Number(f[c.key]) > 0 ? fmtMinutes(Number(f[c.key])) : '–'}</span>}
            </div>
          )}
        </td>
      ))}
      <td>{fixed ? <Toggle checked={r.is_active} disabled onChange={() => {}} label="In use" /> : <Toggle checked={r.is_active} disabled={!canEdit} onChange={(v) => onSave({ is_active: v })} label="In use" />}</td>
      <td className="text-right">
        {canEdit && ok && (
          <Button size="sm" onClick={() => onSave({ name: f.name.trim(), ...Object.fromEntries(editable.map((c) => [c.key, Number(f[c.key])])) } as Partial<Row>)}>Save</Button>
        )}
      </td>
    </tr>
  );
}
