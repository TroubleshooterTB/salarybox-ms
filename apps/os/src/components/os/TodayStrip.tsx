'use client';

// The top of My day: my attendance today and a punch button, leave left, approvals waiting and this week's celebrations.
// Attendance, leave and punching stay SalaryBox's own (read here; punching opens the SalaryBox screen).
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { CalendarHeart, CheckCheck, Clock, Palmtree } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import { loadApprovals } from '@/lib/approvals';

const time = (iso: string) => new Date(iso).toLocaleTimeString('en-IN', { hour: 'numeric', minute: '2-digit' });

function Tile({ href, icon, label, value, note, tone }: { href: string; icon: React.ReactNode; label: string; value: React.ReactNode; note?: string; tone?: 'ok' | 'warn' | 'accent' }) {
  const c = tone === 'ok' ? 'bg-ms-ok-soft text-ms-ok' : tone === 'warn' ? 'bg-ms-warn-soft text-ms-warn' : 'bg-ms-accent-soft text-ms-accent';
  return (
    <Link href={href} className="flex items-center gap-3 rounded-ms border border-ms-line/70 bg-ms-surface px-4 py-3 shadow-ms transition hover:-translate-y-0.5 hover:shadow-ms-lg">
      <span className={`flex h-10 w-10 shrink-0 items-center justify-center rounded-[10px] ${c} [&>svg]:h-5 [&>svg]:w-5`}>{icon}</span>
      <span className="min-w-0">
        <span className="block text-xs text-ms-muted">{label}</span>
        <span className="block truncate text-[15px] font-extrabold text-ms-ink">{value}</span>
        {note && <span className="block truncate text-[11px] text-ms-muted">{note}</span>}
      </span>
    </Link>
  );
}

export default function TodayStrip() {
  const { session } = useStore();
  const me = session?.user?.id;
  const [att, setAtt] = useState<{ in?: string; out?: string } | null>(null);
  const [leave, setLeave] = useState<number | null>(null);
  const [appr, setAppr] = useState<number | null>(null);
  const [cele, setCele] = useState<{ n: number; first?: string } | null>(null);
  useEffect(() => {
    if (!me) return;
    const start = new Date(); start.setHours(0, 0, 0, 0);
    supabase.from('attendance').select('type, timestamp').eq('user_id', me).gte('timestamp', start.toISOString()).order('timestamp').then(({ data }) => {
      const rows = (data as { type: string; timestamp: string }[]) || [];
      const ins = rows.filter((r) => /^in/i.test(r.type)); const outs = rows.filter((r) => /^out/i.test(r.type));
      setAtt({ in: ins[0]?.timestamp, out: outs.length && outs[outs.length - 1].timestamp > (ins[ins.length - 1]?.timestamp || '') ? outs[outs.length - 1].timestamp : undefined });
    });
    supabase.from('leave_balances').select('*').eq('user_id', me).eq('year', new Date().getFullYear()).maybeSingle().then(({ data: b }) => {
      if (!b) return setLeave(null);
      const n = (k: string) => Number((b as Record<string, number>)[k] || 0);
      setLeave(n('privileged_leave_total') - n('privileged_leave_used') + n('sick_leave_total') - n('sick_leave_used') + n('casual_leave_total') - n('casual_leave_used'));
    });
    loadApprovals(me).then((x) => setAppr(x.length)).catch(() => setAppr(null));
    const today = new Date().toISOString().slice(0, 10); const in7 = new Date(Date.now() + 7 * 864e5).toISOString().slice(0, 10);
    supabase.from('staff_celebration_list').select('full_name, kind, on_day').gte('on_day', today).lte('on_day', in7).order('on_day').then(({ data }) => {
      const r = (data as { full_name: string; kind: string; on_day: string }[]) || [];
      setCele({ n: r.length, first: r[0] ? `${r[0].full_name.split(' ')[0]}'s ${r[0].kind === 'birthday' ? 'birthday' : 'work anniversary'}${r[0].on_day === today ? ' today' : ''}` : undefined });
    });
  }, [me]);
  return (
    <div className="mb-6 grid grid-cols-2 gap-3 lg:grid-cols-4">
      <Tile href="/dashboard" icon={<Clock />} label="Attendance today" tone={att?.in ? 'ok' : 'warn'}
        value={att === null ? '…' : att.out ? `Out at ${time(att.out)}` : att.in ? `In since ${time(att.in)}` : 'Not punched in'}
        note={att?.in ? 'Tap to punch out' : 'Tap to punch in'} />
      <Tile href="/me#salary" icon={<Palmtree />} label="Leave left this year" value={leave === null ? '—' : `${leave} day${leave === 1 ? '' : 's'}`} note="Ask for leave" />
      <Tile href="/approvals" icon={<CheckCheck />} label="Waiting for your approval" tone={appr ? 'warn' : 'accent'} value={appr === null ? '…' : appr} note={appr ? 'Decide in one list' : 'Nothing waiting'} />
      <Tile href="/me/team" icon={<CalendarHeart />} label="Celebrations this week" value={cele === null ? '…' : cele.n} note={cele?.first || 'Say thank you to someone'} />
    </div>
  );
}
