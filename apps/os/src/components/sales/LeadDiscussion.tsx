'use client';

// Team discussion on an enquiry. Type @ to tag a colleague; they are told and can open the enquiry.

import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { Button, Card } from '@ms/ui/components';
import { MessagesSquare } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { ago, rpcError } from '@/lib/sales';

interface Comment { id: string; body: string; mentions: string[]; by_name: string | null; created_by: string | null; created_at: string }
interface Person { id: string; full_name: string; role_name: string | null }

function render(body: string, people: Person[]) {
  const names = people.map((p) => p.full_name).sort((a, b) => b.length - a.length);
  if (!names.length) return body;
  const re = new RegExp(`@(${names.map((n) => n.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('|')})`, 'g');
  const parts = body.split(re);
  return parts.map((p, i) => (i % 2 === 1 ? <span key={i} className="rounded bg-ms-accent-soft px-1 font-semibold text-ms-accent">@{p}</span> : p));
}

export default function LeadDiscussion({ leadId }: { leadId: string }) {
  const [items, setItems] = useState<Comment[]>([]);
  const [people, setPeople] = useState<Person[]>([]);
  const [text, setText] = useState('');
  const [tagged, setTagged] = useState<Person[]>([]);
  const [query, setQuery] = useState<string | null>(null);
  const [err, setErr] = useState('');
  const [busy, setBusy] = useState(false);
  const box = useRef<HTMLTextAreaElement>(null);

  const load = useCallback(async () => {
    const { data } = await supabase.from('lead_comment_list').select('*').eq('lead_id', leadId).order('created_at');
    setItems((data as Comment[]) || []);
  }, [leadId]);
  useEffect(() => { load(); }, [load]);
  useEffect(() => { supabase.from('sales_people_tag_list').select('*').order('full_name').then(({ data }) => setPeople((data as Person[]) || [])); }, []);

  const matches = useMemo(() => query == null ? [] :
    people.filter((p) => p.full_name.toLowerCase().includes(query.toLowerCase())).slice(0, 6), [query, people]);

  const onChange = (v: string) => {
    setText(v);
    const caret = box.current?.selectionStart ?? v.length;
    const m = /@([\w. ]{0,20})$/.exec(v.slice(0, caret));
    setQuery(m ? m[1] : null);
  };
  const pick = (p: Person) => {
    const caret = box.current?.selectionStart ?? text.length;
    const before = text.slice(0, caret).replace(/@([\w. ]{0,20})$/, `@${p.full_name} `);
    setText(before + text.slice(caret));
    setTagged((t) => (t.some((x) => x.id === p.id) ? t : [...t, p]));
    setQuery(null);
    setTimeout(() => box.current?.focus(), 0);
  };
  const send = async () => {
    setErr(''); setBusy(true);
    const ids = tagged.filter((p) => text.includes('@' + p.full_name)).map((p) => p.id);
    const { error } = await supabase.rpc('os_lead_comment', { p_lead: leadId, p_body: text, p_mentions: ids });
    setBusy(false);
    if (error) return setErr(rpcError(error));
    setText(''); setTagged([]); load();
  };

  return (
    <div id="discussion"><Card title="Team discussion" subtitle="Type @ to tag a colleague" icon={<MessagesSquare className="h-4 w-4" />}>
      {items.length === 0 ? <p className="mb-3 text-sm text-ms-muted">No discussion yet. Ask a colleague for their view on this enquiry.</p> : (
        <ol className="mb-3 space-y-3">
          {items.map((c) => (
            <li key={c.id} className="rounded-[12px] bg-ms-surface-2 px-3 py-2">
              <div className="text-xs text-ms-muted"><span className="font-semibold text-ms-ink">{c.by_name || 'Someone'}</span> · {ago(c.created_at)}</div>
              <p className="mt-0.5 whitespace-pre-wrap text-sm">{render(c.body, people)}</p>
            </li>
          ))}
        </ol>
      )}
      <div className="relative">
        <textarea ref={box} rows={2} value={text} onChange={(e) => onChange(e.target.value)} placeholder="Write a note… @Neha what discount can we give?"
          className="w-full rounded-ms border border-ms-line bg-ms-surface px-3 py-2 text-sm outline-none focus:border-ms-ink" />
        {matches.length > 0 && (
          <div className="absolute z-20 w-full overflow-hidden rounded-ms border border-ms-line bg-ms-surface shadow-ms">
            {matches.map((p) => (
              <button key={p.id} type="button" onClick={() => pick(p)} className="flex w-full justify-between px-3 py-2 text-left text-sm hover:bg-ms-surface-2">
                <span>{p.full_name}</span><span className="text-xs text-ms-muted">{p.role_name}</span>
              </button>
            ))}
          </div>
        )}
      </div>
      {err && <p className="mt-1 text-xs text-ms-bad">{err}</p>}
      <div className="mt-2 flex justify-end"><Button size="sm" onClick={send} disabled={busy || !text.trim()}>{busy ? 'Sending…' : 'Send'}</Button></div>
    </Card></div>
  );
}
