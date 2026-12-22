'use client';

// A team's emails read from its company mailbox (purchase, accounts or partners). Mark each one done with a note of
// where it went (e.g. "Attached to PO/26-27/0041"), or set it aside. Only that team sees its mailbox.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { errorText } from '@/lib/os';
import { when } from '@/lib/sales';

interface Mail { id: string; mailbox_name: string; from_name: string | null; from_email: string | null; subject: string | null; body: string | null; received_at: string;
  attachments: { name: string; size: number }[]; status: 'new' | 'done' | 'ignored'; link_note: string | null; handled_by_name: string | null; handled_at: string | null }

const HINT: Record<string, string> = {
  purchase: 'Vendor quotes, bills and delivery notes from the purchase mailbox. Attach the file to the purchase order or bill, then mark it done.',
  accounts: 'Payment advices and remittances from the accounts mailbox. Match them in Bank matching or on the order, then mark done.',
  partners: 'Mail from dealers and franchises. Turn it into a partner order or a request, then mark done.',
};

export default function MailList({ kind }: { kind: 'purchase' | 'accounts' | 'partners' }) {
  const [rows, setRows] = useState<Mail[]>([]);
  const [show, setShow] = useState('new');
  const [open, setOpen] = useState<string | null>(null);
  const [note, setNote] = useState<Record<string, string>>({});
  const [err, setErr] = useState('');
  const load = useCallback(async () => {
    let q = supabase.from('mail_item_list').select('*').eq('kind', kind).order('received_at', { ascending: false }).limit(200);
    if (show !== 'all') q = q.eq('status', show);
    const { data, error } = await q;
    setErr(errorText(error)); setRows((data as Mail[]) || []);
  }, [kind, show]);
  useEffect(() => { void load(); }, [load]);
  const mark = async (id: string, status: string) => {
    const { error } = await supabase.rpc('os_mail_item_done', { p_id: id, p_status: status, p_note: note[id] || null });
    if (error) setErr(errorText(error)); else { setOpen(null); void load(); }
  };
  return (
    <>
      <PageHeader title="Emails" subtitle={HINT[kind]} actions={<div className="w-40"><Select value={show} onChange={(e) => setShow(e.target.value)}>
        <option value="new">To handle</option><option value="done">Done</option><option value="ignored">Set aside</option><option value="all">All</option></Select></div>} />
      {err && <div className="mb-3"><Notice tone="bad">{err}</Notice></div>}
      {rows.length === 0 && <Card><p className="text-sm text-ms-muted">{show === 'new' ? 'Nothing waiting. New mail is read at each run once the mailbox is connected in Studio → Connections.' : 'Nothing here.'}</p></Card>}
      <div className="grid gap-2">
        {rows.map((m) => (
          <Card key={m.id}>
            <button className="block w-full text-left" onClick={() => setOpen(open === m.id ? null : m.id)}>
              <div className="flex flex-wrap items-center gap-2">
                <span className="font-semibold">{m.subject || '(no subject)'}</span>
                {m.attachments?.length > 0 && <Badge>{m.attachments.length} file{m.attachments.length > 1 ? 's' : ''}</Badge>}
                {m.status !== 'new' && <Badge tone={m.status === 'done' ? 'ok' : 'neutral'}>{m.status === 'done' ? 'Done' : 'Set aside'}</Badge>}
              </div>
              <div className="text-xs text-ms-muted">{m.from_name || m.from_email} {m.from_name && m.from_email && `<${m.from_email}>`} · {when(m.received_at)}
                {m.link_note && ` · ${m.link_note}`}{m.handled_by_name && ` · by ${m.handled_by_name}`}</div>
            </button>
            {open === m.id && (
              <div className="mt-3 border-t border-ms-line pt-3">
                <pre className="max-h-80 overflow-auto whitespace-pre-wrap font-sans text-sm">{m.body || '(empty)'}</pre>
                {m.attachments?.length > 0 && <p className="mt-2 text-xs text-ms-muted">Files: {m.attachments.map((a) => a.name).join(', ')} (open them in the mailbox to download)</p>}
                <div className="mt-3 flex flex-wrap items-center gap-2">
                  <div className="w-72"><Input placeholder="Where it went, e.g. Attached to PO/26-27/0041" value={note[m.id] || ''} onChange={(e) => setNote({ ...note, [m.id]: e.target.value })} /></div>
                  {m.status === 'new' ? <>
                    <Button size="sm" onClick={() => mark(m.id, 'done')}>Done</Button>
                    <Button size="sm" variant="ghost" onClick={() => mark(m.id, 'ignored')}>Set aside</Button>
                  </> : <Button size="sm" variant="ghost" onClick={() => mark(m.id, 'new')}>Back to handle</Button>}
                </div>
              </div>
            )}
          </Card>
        ))}
      </div>
    </>
  );
}
