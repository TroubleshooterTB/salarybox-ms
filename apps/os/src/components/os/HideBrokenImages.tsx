'use client';

// A picture that fails to load is left as empty space instead of the browser's broken-picture icon, on every page
// (screens, printed quotes and the customer, vendor and partner link pages). Pages that list missing pictures for
// staff still get their own error handlers, which run as before.
import { useEffect } from 'react';

export default function HideBrokenImages() {
  useEffect(() => {
    const hide = (img: HTMLImageElement) => { img.style.visibility = 'hidden'; img.dataset.broken = '1'; };
    const on = (e: Event) => { const t = e.target; if (t instanceof HTMLImageElement) hide(t); };
    window.addEventListener('error', on, true);
    // pictures that failed before this ran
    document.querySelectorAll('img').forEach((img) => { if (img.complete && img.naturalWidth === 0 && img.getAttribute('src')) hide(img); });
    // a picture given a new address gets another chance
    const mo = new MutationObserver((ms) => ms.forEach((m) => { const t = m.target; if (t instanceof HTMLImageElement && t.dataset.broken) { t.style.visibility = ''; delete t.dataset.broken; } }));
    mo.observe(document.body, { subtree: true, attributes: true, attributeFilter: ['src'] });
    return () => { window.removeEventListener('error', on, true); mo.disconnect(); };
  }, []);
  return null;
}
