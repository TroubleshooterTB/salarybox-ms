'use client';

// Shows the client's own page for an item (from the spec PDF the reader used), so the Cost Accountant can check
// every figure against the drawing without leaving the item. The PDF is opened once in the browser and kept.

import { useEffect, useMemo, useRef, useState } from 'react';
import { ChevronLeft, ChevronRight, ExternalLink, ZoomIn, ZoomOut } from 'lucide-react';
import { type Attachment, signedUrls } from '@/lib/files';
import { useLang } from '@/lib/costingLang';

type PdfDoc = { numPages: number; getPage: (n: number) => Promise<{ getViewport: (o: { scale: number }) => { width: number; height: number }; render: (o: object) => { promise: Promise<void> }; cleanup: () => void }> };
const cache = new Map<string, Promise<PdfDoc>>();

async function openPdf(a: Attachment): Promise<PdfDoc> {
  if (!cache.has(a.id)) {
    cache.set(a.id, (async () => {
      const pdfjs = await import('pdfjs-dist');
      if (!pdfjs.GlobalWorkerOptions.workerPort) {
        pdfjs.GlobalWorkerOptions.workerPort = new Worker(new URL('pdfjs-dist/build/pdf.worker.min.mjs', import.meta.url), { type: 'module' });
      }
      const url = (await signedUrls(a.bucket, [a.path], 3600))[a.path];
      const data = new Uint8Array(await (await fetch(url)).arrayBuffer());
      return (await pdfjs.getDocument({ data }).promise) as unknown as PdfDoc;
    })());
  }
  return cache.get(a.id)!;
}

/** "29", "23-25", "file.pdf: 12; 14" → the file name (if any) and the first page */
export function parsePages(pages: string | null | undefined): { file: string | null; page: number | null } {
  if (!pages) return { file: null, page: null };
  const m = pages.match(/^(.+?\.pdf)\s*:\s*(.*)$/i);
  const rest = m ? m[2] : pages;
  const n = rest.match(/\d+/);
  return { file: m ? m[1] : null, page: n ? Number(n[0]) : null };
}

/** The item's own spec file and page (the drawing the reader used), or null when there is no PDF. */
export function pickSource(files: Attachment[], pages: string | null | undefined): { att: Attachment; page: number | null } | null {
  const pdfs = files.filter((f) => /\.pdf$/i.test(f.filename) && f.label !== 'working');
  const want = parsePages(pages);
  const byName = want.file ? pdfs.find((f) => f.filename === want.file) : null;
  const spec = byName || pdfs.find((f) => !/finish|material|swatch|palette/i.test(f.filename)) || pdfs[0];
  return spec ? { att: spec, page: want.page } : null;
}

export default function SourcePage({ files, pages }: { files: Attachment[]; pages: string | null }) {
  const { t } = useLang();
  const pdfs = useMemo(() => files.filter((f) => /\.pdf$/i.test(f.filename) && f.label !== 'working'), [files]);
  const want = parsePages(pages);
  const [fileId, setFileId] = useState<string>('');
  const [page, setPage] = useState(1);
  const [count, setCount] = useState(0);
  const [zoom, setZoom] = useState(1);
  const [state, setState] = useState<'idle' | 'loading' | 'ok' | 'error'>('idle');
  const canvas = useRef<HTMLCanvasElement>(null);
  const box = useRef<HTMLDivElement>(null);

  // follow the item: its own file and page
  useEffect(() => {
    const spec = pickSource(files, pages)?.att;
    if (spec) setFileId(spec.id);
    setPage(want.page || 1);
  }, [pages, pdfs]); // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    const a = pdfs.find((f) => f.id === fileId);
    if (!a || !canvas.current) return;
    let stop = false;
    setState('loading');
    (async () => {
      try {
        const doc = await openPdf(a);
        if (stop) return;
        setCount(doc.numPages);
        const pg = await doc.getPage(Math.min(Math.max(page, 1), doc.numPages));
        const w = (box.current?.clientWidth || 600) * zoom;
        const v1 = pg.getViewport({ scale: 1 });
        const scale = (w / v1.width) * (window.devicePixelRatio || 1);
        const vp = pg.getViewport({ scale });
        const c = canvas.current!;
        c.width = Math.round(vp.width); c.height = Math.round(vp.height);
        c.style.width = `${Math.round(w)}px`;
        await pg.render({ canvasContext: c.getContext('2d')!, viewport: vp, canvas: c }).promise;
        pg.cleanup();
        if (!stop) setState('ok');
      } catch { if (!stop) setState('error'); }
    })();
    return () => { stop = true; };
  }, [fileId, page, zoom, pdfs]);

  if (!pdfs.length) return <p className="p-4 text-xs text-ms-muted">—</p>;
  const a = pdfs.find((f) => f.id === fileId);
  return (
    <div className="flex h-full flex-col">
      <div className="flex flex-wrap items-center gap-1.5 border-b border-ms-line px-2 py-1.5 text-xs">
        <span className="font-bold uppercase tracking-wider text-ms-muted">{t('source_page')}</span>
        {pdfs.length > 1 && (
          <select className="max-w-[160px] truncate rounded-ms border border-ms-line bg-ms-surface px-1 py-0.5" value={fileId} onChange={(e) => { setFileId(e.target.value); setPage(1); }}>
            {pdfs.map((f) => <option key={f.id} value={f.id}>{f.filename}</option>)}
          </select>
        )}
        <div className="ml-auto flex items-center gap-1">
          <button className="rounded p-1 hover:bg-ms-surface-2" onClick={() => setPage((p) => Math.max(1, p - 1))} aria-label="Previous page"><ChevronLeft className="h-4 w-4" /></button>
          <span className="tabular-nums">{t('page')} {page}{count ? ` / ${count}` : ''}</span>
          <button className="rounded p-1 hover:bg-ms-surface-2" onClick={() => setPage((p) => (count ? Math.min(count, p + 1) : p + 1))} aria-label="Next page"><ChevronRight className="h-4 w-4" /></button>
          <button className="rounded p-1 hover:bg-ms-surface-2" onClick={() => setZoom((z) => Math.max(0.6, z - 0.25))} aria-label="Zoom out"><ZoomOut className="h-4 w-4" /></button>
          <button className="rounded p-1 hover:bg-ms-surface-2" onClick={() => setZoom((z) => Math.min(3, z + 0.25))} aria-label="Zoom in"><ZoomIn className="h-4 w-4" /></button>
          {a && <button className="rounded p-1 hover:bg-ms-surface-2" aria-label="Open the file"
            onClick={async () => { const u = (await signedUrls(a.bucket, [a.path], 600))[a.path]; if (u) window.open(`${u}#page=${page}`, '_blank', 'noopener'); }}><ExternalLink className="h-4 w-4" /></button>}
        </div>
      </div>
      <div ref={box} className="relative min-h-0 flex-1 overflow-auto bg-ms-surface-2 p-2">
        {state === 'loading' && <div className="absolute left-3 top-3 rounded bg-ms-surface px-2 py-1 text-xs text-ms-muted shadow">…</div>}
        {state === 'error' && <p className="p-4 text-xs text-ms-bad">Could not open this file.</p>}
        <canvas ref={canvas} className="mx-auto block bg-white shadow" />
      </div>
    </div>
  );
}
