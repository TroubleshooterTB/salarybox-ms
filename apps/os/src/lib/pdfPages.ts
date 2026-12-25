// Turns each page of a PDF (an architect's drawing set) into a JPEG in the browser, so the pages can be shown on
// slides and marked with areas. Nothing is sent anywhere to do this.
export interface PageImage { file: File; width: number; height: number; page: number }

export async function pdfToImages(pdf: File, opts: { maxSide?: number; maxPages?: number; onPage?: (n: number, of: number) => void } = {}): Promise<PageImage[]> {
  const maxSide = opts.maxSide ?? 2400;
  const pdfjs = await import('pdfjs-dist');
  if (!pdfjs.GlobalWorkerOptions.workerPort) {
    pdfjs.GlobalWorkerOptions.workerPort = new Worker(new URL('pdfjs-dist/build/pdf.worker.min.mjs', import.meta.url), { type: 'module' });
  }
  const doc = await pdfjs.getDocument({ data: new Uint8Array(await pdf.arrayBuffer()) }).promise;
  const n = Math.min(doc.numPages, opts.maxPages ?? 30);
  const out: PageImage[] = [];
  const base = pdf.name.replace(/\.pdf$/i, '').replace(/[^A-Za-z0-9._-]+/g, '-').slice(0, 60) || 'drawing';
  for (let p = 1; p <= n; p++) {
    opts.onPage?.(p, n);
    const page = await doc.getPage(p);
    const v1 = page.getViewport({ scale: 1 });
    const scale = Math.min(4, maxSide / Math.max(v1.width, v1.height));
    const vp = page.getViewport({ scale });
    const canvas = document.createElement('canvas');
    canvas.width = Math.round(vp.width);
    canvas.height = Math.round(vp.height);
    const ctx = canvas.getContext('2d')!;
    ctx.fillStyle = '#ffffff';
    ctx.fillRect(0, 0, canvas.width, canvas.height);
    await page.render({ canvas, canvasContext: ctx, viewport: vp }).promise;
    const blob: Blob = await new Promise((res, rej) => canvas.toBlob((b) => (b ? res(b) : rej(new Error('Could not read the page'))), 'image/jpeg', 0.86));
    out.push({ file: new File([blob], `${base}-p${p}.jpg`, { type: 'image/jpeg' }), width: canvas.width, height: canvas.height, page: p });
    page.cleanup();
  }
  await doc.destroy();
  return out;
}

/** The pixel size of an image file. */
export function imageSize(file: File): Promise<{ width: number; height: number }> {
  return new Promise((res) => {
    const u = URL.createObjectURL(file);
    const im = new Image();
    im.onload = () => { res({ width: im.naturalWidth, height: im.naturalHeight }); URL.revokeObjectURL(u); };
    im.onerror = () => { res({ width: 0, height: 0 }); URL.revokeObjectURL(u); };
    im.src = u;
  });
}
