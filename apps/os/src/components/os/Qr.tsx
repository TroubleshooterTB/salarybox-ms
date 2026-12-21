'use client';

// A QR code drawn in the browser (no network): job cards, badges, tablet links.
import QRCode from 'qrcode';
import { useEffect, useState } from 'react';

export function Qr({ value, size = 120, className }: { value: string; size?: number; className?: string }) {
  const [src, setSrc] = useState('');
  useEffect(() => {
    let live = true;
    QRCode.toDataURL(value, { margin: 1, width: size * 2, errorCorrectionLevel: 'M' }).then((u) => { if (live) setSrc(u); }).catch(() => {});
    return () => { live = false; };
  }, [value, size]);
  // eslint-disable-next-line @next/next/no-img-element
  return src ? <img src={src} width={size} height={size} alt="" className={className} /> : <div style={{ width: size, height: size }} className={className} />;
}
