'use client';

// My Google Calendar: connect it once and the interviews and customer visits I am booked for go on my own calendar,
// with Google's invite to the other people. Disconnect at any time.
import { useCallback, useEffect, useState } from 'react';
import { Button, Card, Notice } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { serverCall } from '@/lib/connect';
import { when } from '@/lib/sales';

const BACK: Record<string, { tone: 'ok' | 'bad'; text: string }> = {
  connected: { tone: 'ok', text: 'Google Calendar connected. Your next interviews and visits go on it.' },
  failed: { tone: 'bad', text: 'Google did not connect. Try again, or ask the Super Admin.' },
  again: { tone: 'bad', text: 'Google did not give lasting access. Try again and allow calendar access.' },
};

export default function GoogleCalendarCard() {
  const [acct, setAcct] = useState<{ email: string; connected_at: string; last_error: string | null } | null | undefined>(undefined);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const load = useCallback(async () => {
    const { data } = await supabase.from('my_google_account').select('*').maybeSingle();
    setAcct((data as typeof acct) ?? null);
  }, []);
  useEffect(() => {
    void load();
    const s = new URLSearchParams(window.location.search).get('calendar');
    if (s && BACK[s]) setMsg(BACK[s]);
  }, [load]);
  const connect = async () => {
    setBusy(true); setMsg(null);
    const r = await serverCall<{ url?: string }>('/api/os/connect/google/start');
    setBusy(false);
    if (r.error || !r.url) setMsg({ tone: 'bad', text: r.error || 'Could not start' }); else window.location.href = r.url;
  };
  const disconnect = async () => {
    setBusy(true);
    const r = await serverCall('/api/os/connect/google/disconnect');
    setBusy(false);
    setMsg(r.error ? { tone: 'bad', text: r.error } : { tone: 'ok', text: 'Disconnected. New invites go on the company calendar, if there is one.' });
    void load();
  };
  if (acct === undefined) return null;
  return (
    <Card title="My Google Calendar" className="mb-5">
      <p className="text-sm text-ms-muted">Interviews and customer visits you are booked for go on your own Google Calendar, and the other people get Google&apos;s invite.</p>
      {msg && <div className="mt-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {acct ? (
        <div className="mt-3 flex flex-wrap items-center gap-3 text-sm">
          <span>Connected as <b>{acct.email}</b> since {when(acct.connected_at, false)}</span>
          {acct.last_error && <span className="text-ms-bad">Last problem: {acct.last_error}</span>}
          <Button size="sm" variant="ghost" disabled={busy} onClick={disconnect}>Disconnect</Button>
        </div>
      ) : (
        <div className="mt-3"><Button size="sm" disabled={busy} onClick={connect}>Connect Google Calendar</Button></div>
      )}
    </Card>
  );
}
