'use client';

// A contractor's installation job, opened from WhatsApp with no login: the site, who to call, what to install,
// then the same steps as our own team (at site, checklist, photos, customer signs).
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Card, Notice } from '@ms/ui/components';
import InstallWork, { type WorkJob } from '@/components/dispatch/InstallWork';
import { SLOT, dayLabel, type JobItem, type Slot } from '@/lib/install';
import { waHref } from '@/lib/sales';
import { linkPost, linkUpload } from '@/lib/linkClient';

interface JobView extends WorkJob {
  kind: 'install_job'; id: string; date: string | null; slot: Slot | null; plan_note: string | null; team: string | null;
  site_check: string; site_check_note: string | null; order_number: string | null; customer: string | null;
  site_address: string | null; site_city: string | null; site_pincode: string | null; site_contact_name: string | null;
  site_contact_phone: string | null; site_access: string | null; site_notes: string | null; swing_hanging: string | null;
  items: JobItem[]; boxes: number;
}

export default function ContractorJob() {
  const { token } = useParams<{ token: string }>();
  const [j, setJ] = useState<JobView | null>(null);
  const [err, setErr] = useState('');
  const load = useCallback(async () => {
    const r = await fetch(`/api/link/${token}`, { cache: 'no-store' });
    const d = await r.json().catch(() => ({}));
    if (!r.ok) setErr(d.error || 'This link could not be opened.'); else setJ(d as JobView);
  }, [token]);
  useEffect(() => { load(); }, [load]);

  if (err) return <main className="mx-auto max-w-lg p-6"><Notice tone="warn">{err}</Notice></main>;
  if (!j) return <main className="mx-auto max-w-lg p-6 text-sm text-ms-muted">Loading the job…</main>;
  const phone = j.site_contact_phone;

  return (
    <main className="mx-auto max-w-lg space-y-4 p-4 pb-16">
      <header>
        <div className="text-xs font-semibold uppercase tracking-widest text-ms-muted">Minimal Stroke · installation job</div>
        <h1 className="mt-1 text-xl font-bold">{j.order_number} · {j.customer}</h1>
        <p className="text-sm text-ms-muted">{dayLabel(j.date)}{j.slot && ` · ${SLOT[j.slot]}`} · {j.team}</p>
        {j.plan_note && <p className="mt-1 text-sm">Note from us: {j.plan_note}</p>}
      </header>

      <Card title="Site">
        <div className="space-y-1 text-sm">
          <div>{j.site_address}</div>
          <div>{[j.site_city, j.site_pincode].filter(Boolean).join(' ')}</div>
          {j.site_contact_name && <div className="pt-1">{j.site_contact_name}</div>}
          {phone && (
            <div className="flex gap-3 pt-1">
              <a className="font-semibold underline" href={'tel:' + phone.replace(/[^\d+]/g, '')}>Call {phone}</a>
              <a className="font-semibold underline" href={waHref(phone)} target="_blank" rel="noopener noreferrer">WhatsApp</a>
            </div>
          )}
          {j.site_access && <div className="pt-1 text-ms-muted">Access: {j.site_access}</div>}
          {j.site_notes && <div className="text-ms-muted">{j.site_notes}</div>}
          {j.swing_hanging === 'ceiling' && <div className="text-ms-muted">Swing hangs from the ceiling{j.site_check_note && ` · ${j.site_check_note}`}</div>}
        </div>
      </Card>

      <Card title={`What to install · ${j.boxes} boxes`}>
        <ul className="space-y-1 text-sm">
          {j.items.map((i, k) => <li key={k}>{Number(i.qty)} × {i.name}{i.note && <span className="text-ms-muted"> · {i.note}</span>}</li>)}
        </ul>
      </Card>

      <InstallWork job={j} onChange={load} api={{
        act: (action, p) => linkPost(token, { action, ...p }),
        upload: (kind, file) => linkUpload(token, kind, file),
      }} />
    </main>
  );
}
