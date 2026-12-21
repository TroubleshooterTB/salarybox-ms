'use client';

// A finger-drawn signature, saved as a PNG file on the record (delivery proof).
import { useEffect, useRef, useState } from 'react';
import { Button } from '@ms/ui/components';

export default function SignaturePad({ onSave, busy }: { onSave: (file: File) => void; busy?: boolean }) {
  const ref = useRef<HTMLCanvasElement>(null);
  const drawing = useRef(false);
  const [empty, setEmpty] = useState(true);

  useEffect(() => {
    const c = ref.current; if (!c) return;
    const r = c.getBoundingClientRect();
    c.width = r.width * 2; c.height = r.height * 2;
    const g = c.getContext('2d')!; g.scale(2, 2); g.lineWidth = 2.2; g.lineCap = 'round'; g.strokeStyle = '#121316';
    g.fillStyle = '#ffffff'; g.fillRect(0, 0, r.width, r.height);
  }, []);

  const pos = (e: React.PointerEvent) => { const r = ref.current!.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top]; };
  const down = (e: React.PointerEvent) => {
    drawing.current = true; ref.current!.setPointerCapture(e.pointerId);
    const g = ref.current!.getContext('2d')!; const [x, y] = pos(e); g.beginPath(); g.moveTo(x, y);
  };
  const move = (e: React.PointerEvent) => {
    if (!drawing.current) return;
    const g = ref.current!.getContext('2d')!; const [x, y] = pos(e); g.lineTo(x, y); g.stroke(); setEmpty(false);
  };
  const clear = () => {
    const c = ref.current!; const g = c.getContext('2d')!; const r = c.getBoundingClientRect();
    g.fillStyle = '#ffffff'; g.fillRect(0, 0, r.width, r.height); setEmpty(true);
  };
  const save = () => ref.current!.toBlob((b) => { if (b) onSave(new File([b], 'signature.png', { type: 'image/png' })); }, 'image/png');

  return (
    <div>
      <canvas ref={ref} className="h-36 w-full touch-none rounded-ms border border-ms-line bg-white"
        onPointerDown={down} onPointerMove={move} onPointerUp={() => { drawing.current = false; }} onPointerLeave={() => { drawing.current = false; }} />
      <div className="mt-2 flex gap-2">
        <Button size="sm" variant="ghost" onClick={clear} disabled={empty || busy}>Clear</Button>
        <Button size="sm" onClick={save} disabled={empty || busy}>Save signature</Button>
      </div>
    </div>
  );
}
