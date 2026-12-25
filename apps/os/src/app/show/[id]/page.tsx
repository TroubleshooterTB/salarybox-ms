'use client';

// Plays a project presentation full screen for our staff (TV mode), or with ?print=1 lays out every slide for
// "Save as PDF". Reads the presentation with the person's own sign-in.
import { useParams, useRouter, useSearchParams } from 'next/navigation';
import { Suspense, useEffect, useMemo, useState } from 'react';
import { Notice } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { useSignedUrls } from '@/lib/files';
import { type Deck, deckPaths } from '@/lib/presentation';
import { Player, PrintDeck } from '@/components/presentation/Player';

export default function Page() { return <Suspense><Show /></Suspense>; }

function Show() {
  const { id } = useParams<{ id: string }>();
  const sp = useSearchParams();
  const router = useRouter();
  const [d, setD] = useState<Deck | null>(null);
  const [err, setErr] = useState('');
  useEffect(() => {
    supabase.rpc('os_pres_get', { p_id: id }).then(({ data, error }) => (error ? setErr(rpcError(error)) : setD(data as Deck)));
  }, [id]);
  const paths = useMemo(() => (d ? deckPaths(d) : { files: [], catalogue: [] }), [d]);
  const fu = useSignedUrls('os-files', paths.files);
  const cu = useSignedUrls('os-catalogue', paths.catalogue);
  const ready = paths.files.every((p) => fu[p]) && paths.catalogue.every((p) => cu[p]);
  const [waited, setWaited] = useState(false);
  useEffect(() => { const t = setTimeout(() => setWaited(true), 6000); return () => clearTimeout(t); }, []);
  const url = (p: string | null | undefined) => (p ? fu[p] || cu[p] : undefined);
  if (err) return <div className="mx-auto max-w-lg p-6"><Notice tone="bad">{err}</Notice></div>;
  if (!d || (!ready && !waited)) return <div className="p-6 text-sm text-ms-muted">Getting the slides ready…</div>;
  if (sp.get('print') === '1') {
    return (
      <div className="bg-neutral-200 py-6 print:bg-white print:py-0">
        <p className="ms-print-hide mb-4 text-center text-sm text-ms-muted">In the print window choose “Save as PDF”. Each slide prints on its own 16:9 page.</p>
        <PrintDeck d={d} url={url} />
      </div>
    );
  }
  return <Player d={d} url={url} start={Number(sp.get('slide') || 0)} onExit={() => router.push(`/sales/presentations/${id}`)} />;
}
