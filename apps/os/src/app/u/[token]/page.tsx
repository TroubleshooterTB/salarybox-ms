'use client';

// Stop link from a message to customers: one tap and no more offers or news. Order updates still come.
import { use, useState } from 'react';

export default function StopPage({ params }: { params: Promise<{ token: string }> }) {
  const { token } = use(params);
  const [state, setState] = useState<'ask' | 'busy' | 'done' | 'bad'>('ask');
  const stop = async () => {
    setState('busy');
    const r = await fetch(`/api/stop/${token}`, { method: 'POST' }).catch(() => null);
    setState(r?.ok ? 'done' : 'bad');
  };
  return (
    <main className="mx-auto max-w-md px-5 py-16 text-ms-ink">
      <p className="text-xs uppercase tracking-wider text-ms-muted">Minimal Stroke</p>
      {state === 'done' ? (
        <>
          <h1 className="mt-2 text-2xl font-bold">Done</h1>
          <p className="mt-3 text-ms-muted">You will not get offers or news from us any more. Updates about your own orders will still reach you.</p>
        </>
      ) : state === 'bad' ? (
        <>
          <h1 className="mt-2 text-2xl font-bold">This link did not work</h1>
          <p className="mt-3 text-ms-muted">Please reply to the message with STOP and we will take you off the list.</p>
        </>
      ) : (
        <>
          <h1 className="mt-2 text-2xl font-bold">Stop offers and news?</h1>
          <p className="mt-3 text-ms-muted">We will stop sending you offers and new launches. Updates about your own orders will still reach you.</p>
          <button onClick={stop} disabled={state === 'busy'} className="mt-6 rounded-md bg-ms-ink px-5 py-3 font-semibold text-white">{state === 'busy' ? 'One moment…' : 'Yes, stop them'}</button>
        </>
      )}
    </main>
  );
}
