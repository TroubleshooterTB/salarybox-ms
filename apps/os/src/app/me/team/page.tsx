'use client';

// Thanks and celebrations: thank a colleague for something they did (they get an alert, everyone can cheer), and see
// birthdays and work anniversaries coming up. Your birthday shows only if you add it, and only the day and month.
import { useCallback, useEffect, useState } from 'react';
import { Button, Card, EmptyState, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { CalendarHeart, Heart, PartyPopper } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { ago, rpcError } from '@/lib/sales';

interface Th { id: string; from_name: string; to_name: string; to_department: string | null; message: string; value: string | null; created_at: string; cheers: number; cheered: boolean }
interface Ce { user_id: string; full_name: string; department: string | null; kind: 'birthday' | 'work_anniversary'; on_day: string; years: number | null }
interface P { id: string; full_name: string; department: string | null }
const VALUES = ['Went the extra mile', 'Helped a customer', 'Great teamwork', 'Quality work', 'Saved the day', 'New idea'];
const dayLabel = (d: string) => {
  const t = new Date(); t.setHours(0, 0, 0, 0);
  const x = new Date(d + 'T00:00'); const diff = Math.round((x.getTime() - t.getTime()) / 864e5);
  return diff === 0 ? 'Today' : diff === 1 ? 'Tomorrow' : x.toLocaleDateString('en-IN', { weekday: 'short', day: 'numeric', month: 'short' });
};

export default function Thanks() {
  const [thanks, setThanks] = useState<Th[]>([]);
  const [cele, setCele] = useState<Ce[]>([]);
  const [people, setPeople] = useState<P[]>([]);
  const [f, setF] = useState({ to: '', message: '', value: '' });
  const [bday, setBday] = useState({ date: '', show: true });
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => {
    const [t, c, b] = await Promise.all([
      supabase.from('staff_thanks_list').select('*').order('created_at', { ascending: false }).limit(40),
      supabase.from('staff_celebration_list').select('*').lte('on_day', new Date(Date.now() + 30 * 864e5).toISOString().slice(0, 10)).order('on_day').limit(40),
      supabase.from('my_birthday').select('*').maybeSingle(),
    ]);
    setThanks((t.data as Th[]) || []); setCele((c.data as Ce[]) || []);
    if (b.data) setBday({ date: (b.data as { birth_date: string }).birth_date, show: (b.data as { show_to_team: boolean }).show_to_team });
  }, []);
  useEffect(() => { load(); supabase.from('staff_directory').select('id, full_name, department').order('full_name').then(({ data }) => setPeople((data as P[]) || [])); }, [load]);
  const send = async () => {
    setMsg(null);
    const { error } = await supabase.rpc('os_thanks_send', { p_to: f.to, p_message: f.message, p_value: f.value || null });
    if (error) return setMsg({ tone: 'bad', text: rpcError(error) });
    setMsg({ tone: 'ok', text: `Sent. ${people.find((p) => p.id === f.to)?.full_name.split(' ')[0] || 'They'} will see it.` });
    setF({ to: '', message: '', value: '' }); load();
  };
  const cheer = async (t: Th) => {
    setThanks((x) => x.map((y) => (y.id === t.id ? { ...y, cheered: !t.cheered, cheers: y.cheers + (t.cheered ? -1 : 1) } : y)));
    const { error } = await supabase.rpc('os_thanks_cheer', { p_id: t.id, p_on: !t.cheered });
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); load(); }
  };
  const saveBday = async () => {
    const { error } = await supabase.rpc('os_birthday_save', { p_date: bday.date || null, p_show: bday.show, p_user: null });
    setMsg(error ? { tone: 'bad', text: rpcError(error) } : { tone: 'ok', text: 'Saved.' }); load();
  };
  return (
    <>
      <PageHeader title="Thanks and celebrations" subtitle="Thank a colleague for something they did, and see birthdays and work anniversaries coming up." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="grid items-start gap-5 lg:grid-cols-[1.4fr_1fr]">
        <div className="space-y-5">
          <Card title="Say thank you" icon={<Heart />}>
            <div className="grid gap-3">
              <Field label="To">
                <Select value={f.to} onChange={(e) => setF({ ...f, to: e.target.value })}>
                  <option value="">Choose a colleague</option>
                  {people.map((p) => <option key={p.id} value={p.id}>{p.full_name}{p.department ? ` · ${p.department}` : ''}</option>)}
                </Select>
              </Field>
              <div className="flex flex-wrap gap-1.5">
                {VALUES.map((v) => (
                  <button key={v} type="button" onClick={() => setF({ ...f, value: f.value === v ? '' : v })}
                    className={`rounded-full border px-3 py-1 text-xs font-semibold ${f.value === v ? 'border-ms-accent bg-ms-accent text-white' : 'border-ms-line text-ms-muted'}`}>{v}</button>
                ))}
              </div>
              <textarea value={f.message} onChange={(e) => setF({ ...f, message: e.target.value })} rows={3} maxLength={400}
                placeholder="e.g. Thank you for staying late to finish the Sharma swing frames before Diwali."
                className="w-full rounded-ms border border-ms-line bg-ms-surface px-3 py-2 text-sm outline-none focus:border-ms-ink" />
              <div><Button onClick={send} disabled={!f.to || f.message.trim().length < 3}>Send thanks</Button></div>
            </div>
          </Card>
          <Card title="Thank-you wall">
            {thanks.length === 0 ? <EmptyState icon={<Heart />} title="No thanks yet">Be the first to thank someone.</EmptyState> : (
              <ul className="divide-y divide-ms-line/70">
                {thanks.map((t) => (
                  <li key={t.id} className="py-3">
                    <div className="text-sm"><b>{t.from_name}</b> thanked <b>{t.to_name}</b>{t.value ? <span className="ml-1.5 rounded-full bg-ms-accent-soft px-2 py-0.5 text-[11px] font-semibold text-ms-accent">{t.value}</span> : null}</div>
                    <p className="mt-1 text-sm">{t.message}</p>
                    <div className="mt-1 flex items-center gap-3 text-xs text-ms-muted">
                      <span>{ago(t.created_at)}</span>
                      <button onClick={() => cheer(t)} className={`inline-flex items-center gap-1 font-semibold ${t.cheered ? 'text-ms-accent' : 'hover:text-ms-ink'}`}>
                        <PartyPopper className="h-3.5 w-3.5" /> {t.cheers > 0 ? t.cheers : ''} {t.cheered ? 'Cheered' : 'Cheer'}</button>
                    </div>
                  </li>
                ))}
              </ul>
            )}
          </Card>
        </div>
        <div className="space-y-5">
          <Card title="Coming up" subtitle="The next 30 days" icon={<CalendarHeart />}>
            {cele.length === 0 ? <p className="text-sm text-ms-muted">Nothing in the next 30 days.</p> : (
              <ul className="divide-y divide-ms-line/70">
                {cele.map((c) => (
                  <li key={c.user_id + c.kind} className="flex items-center justify-between gap-3 py-2 text-sm">
                    <span className="min-w-0"><span className="block truncate font-semibold">{c.kind === 'birthday' ? '🎂' : '🎉'} {c.full_name}</span>
                      <span className="block text-xs text-ms-muted">{c.kind === 'birthday' ? 'Birthday' : `${c.years} year${c.years === 1 ? '' : 's'} with us`}{c.department ? ` · ${c.department}` : ''}</span></span>
                    <span className="shrink-0 text-xs font-semibold">{dayLabel(c.on_day)}</span>
                  </li>
                ))}
              </ul>
            )}
          </Card>
          <Card title="My birthday" subtitle="Optional. Colleagues see only the day and month.">
            <div className="flex flex-wrap items-end gap-3">
              <Field label="Date of birth"><Input type="date" value={bday.date} onChange={(e) => setBday({ ...bday, date: e.target.value })} /></Field>
              <label className="flex items-center gap-2 pb-2 text-sm"><input type="checkbox" checked={bday.show} onChange={(e) => setBday({ ...bday, show: e.target.checked })} /> Show to the team</label>
              <Button size="sm" onClick={saveBday} disabled={!bday.date}>Save</Button>
            </div>
          </Card>
        </div>
      </div>
    </>
  );
}
