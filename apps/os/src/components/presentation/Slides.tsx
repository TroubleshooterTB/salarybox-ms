'use client';

// The slides of a project presentation, drawn on a 1920 × 1080 canvas and scaled to whatever holds them: the editor
// preview, the TV (full screen), the PDF (one slide per page) and the client's link. Prices show only when the
// presentation's price switch is on; nothing internal (costs, the enquiry, other customers) is ever drawn here.
import { type CSSProperties, type ReactNode, useEffect, useRef, useState } from 'react';
import { type Deck, type DeckArea, type DeckOption, type Look, type Slide, TEMPLATES, optionPieces, optionTotal, sizeLine, slotName } from '@/lib/presentation';

export const W = 1920;
export const H = 1080;
const rs = (n: number) => '₹' + Math.round(n || 0).toLocaleString('en-IN');
type Url = (p: string | null | undefined) => string | undefined;

/** Scales the 1920 × 1080 slide to the width of its box. `fixed` keeps the real size (for printing). */
export function SlideCanvas({ children, fixed, className }: { children: ReactNode; fixed?: boolean; className?: string }) {
  const box = useRef<HTMLDivElement>(null);
  const [k, setK] = useState(fixed ? 1 : 0);
  useEffect(() => {
    if (fixed || !box.current) return;
    const el = box.current;
    const fit = () => setK(el.clientWidth / W);
    fit();
    const ro = new ResizeObserver(fit);
    ro.observe(el);
    return () => ro.disconnect();
  }, [fixed]);
  if (fixed) return <div className={className} style={{ width: W, height: H, overflow: 'hidden', position: 'relative' }}>{children}</div>;
  return (
    <div ref={box} className={className} style={{ width: '100%', aspectRatio: '16 / 9', position: 'relative', overflow: 'hidden' }}>
      <div style={{ width: W, height: H, transform: `scale(${k})`, transformOrigin: '0 0', position: 'absolute', left: 0, top: 0, visibility: k ? 'visible' : 'hidden' }}>{children}</div>
    </div>
  );
}

function Swatch({ url, size = 44, look, title }: { url?: string; size?: number; look: Look; title?: string }) {
  return (
    <span title={title} style={{ width: size, height: size, borderRadius: '50%', display: 'inline-block', flex: 'none', border: `2px solid ${look.line}`,
      background: url ? `center / cover no-repeat url("${url}")` : look.card }} />
  );
}

function Img({ src, style, fit = 'cover', look }: { src?: string; style?: CSSProperties; fit?: 'cover' | 'contain'; look: Look }) {
  if (!src) return <div style={{ background: look.card, ...style }} />;
  // eslint-disable-next-line @next/next/no-img-element
  return <img src={src} alt="" style={{ objectFit: fit, display: 'block', background: fit === 'contain' ? 'transparent' : look.card, ...style }} />;
}

function Footer({ d, look, n, total }: { d: Deck; look: Look; n: number; total: number }) {
  return (
    <div style={{ position: 'absolute', left: 96, right: 96, bottom: 40, display: 'flex', justifyContent: 'space-between', fontSize: 20, color: look.muted, letterSpacing: 1 }}>
      <span>{(d.brand?.name || 'Minimal Stroke').toUpperCase()} · {d.title}</span>
      <span>{n} / {total}</span>
    </div>
  );
}

function Heading({ look, kicker, title, color }: { look: Look; kicker?: string; title: string; color?: string }) {
  return (
    <div style={{ position: 'absolute', left: 96, top: 72, right: 96 }}>
      {kicker && <div style={{ fontSize: 22, letterSpacing: 4, textTransform: 'uppercase', color: color || look.accent, fontWeight: 700 }}>{kicker}</div>}
      <div style={{ fontFamily: look.heading, fontSize: 60, lineHeight: 1.1, marginTop: 10, fontWeight: look.heading.includes('serif') && !look.heading.includes('sans') ? 400 : 700,
        textTransform: look.upper ? 'uppercase' : 'none', letterSpacing: look.upper ? 2 : 0 }}>{title}</div>
    </div>
  );
}

/** A small plan with this area marked, for the corner of its slides. */
function KeyPlan({ d, area, url, look, w = 360 }: { d: Deck; area: DeckArea; url: Url; look: Look; w?: number }) {
  const sh = d.sheets.find((s) => s.id === area.sheet_id);
  if (!sh || !area.shape) return null;
  const ratio = sh.width && sh.height ? sh.height / sh.width : 0.7;
  const h = Math.min(w * ratio, 170);
  const ww = h / ratio;
  return (
    <div style={{ position: 'absolute', right: 96, top: 64, width: ww, height: h, border: `1px solid ${look.line}`, background: '#fff', borderRadius: 8, overflow: 'hidden' }}>
      <Img src={url(sh.file_path)} fit="contain" look={look} style={{ width: '100%', height: '100%', opacity: 0.55 }} />
      <div style={{ position: 'absolute', left: `${area.shape.x * 100}%`, top: `${area.shape.y * 100}%`, width: `${area.shape.w * 100}%`, height: `${area.shape.h * 100}%`,
        border: `3px solid ${area.color}`, background: `${area.color}40`, borderRadius: 4 }} />
    </div>
  );
}

function ItemCard({ it, url, look, prices, big }: { it: DeckOption['items'][number]; url: Url; look: Look; prices: boolean; big?: boolean }) {
  const fin = it.finishes || [];
  return (
    <div style={{ background: look.card, borderRadius: 14, overflow: 'hidden', display: 'flex', flexDirection: 'column', minHeight: 0 }}>
      <Img src={url(it.image_path)} look={look} style={{ width: '100%', flex: 1, minHeight: 0, background: '#fff' }} fit="contain" />
      <div style={{ padding: big ? '20px 24px' : '14px 18px', borderTop: `1px solid ${look.line}` }}>
        <div style={{ display: 'flex', justifyContent: 'space-between', gap: 12, alignItems: 'baseline' }}>
          <div style={{ fontSize: big ? 30 : 24, fontWeight: 700, lineHeight: 1.15, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{it.name || it.description}</div>
          <div style={{ fontSize: big ? 26 : 22, color: look.muted, flex: 'none' }}>× {Number(it.qty)}</div>
        </div>
        <div style={{ fontSize: big ? 20 : 17, color: look.muted, marginTop: 4, minHeight: big ? 24 : 20 }}>{sizeLine(it.dims)}{it.brand ? `${sizeLine(it.dims) ? ' · ' : ''}${it.brand}` : ''}</div>
        {fin.length > 0 && (
          <div style={{ display: 'flex', gap: 10, marginTop: 10, alignItems: 'center', overflow: 'hidden' }}>
            {fin.slice(0, 5).map((f) => <Swatch key={f.slot} url={url(f.image_path)} size={big ? 40 : 32} look={look} title={`${slotName(f.slot)}: ${f.name}`} />)}
            <span style={{ fontSize: big ? 18 : 15, color: look.muted, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{fin.slice(0, 2).map((f) => f.name).join(' · ')}</span>
          </div>
        )}
        {it.note && <div style={{ fontSize: big ? 18 : 15, color: look.muted, marginTop: 6, fontStyle: 'italic', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{it.note}</div>}
        {prices && it.unit_mrp != null && <div style={{ fontSize: big ? 22 : 18, marginTop: 6, fontWeight: 600 }}>{rs(Number(it.unit_mrp) * Number(it.qty))}</div>}
      </div>
    </div>
  );
}

export function SlideView({ d, slide, url, n, total }: { d: Deck; slide: Slide; url: Url; n: number; total: number }) {
  const look = TEMPLATES[d.template] || TEMPLATES.gallery;
  const base: CSSProperties = { position: 'absolute', inset: 0, background: look.bg, color: look.fg, fontFamily: look.body, overflow: 'hidden' };
  const brand = d.brand?.name || 'Minimal Stroke';
  const date = new Date(d.updated_at).toLocaleDateString('en-IN', { month: 'long', year: 'numeric' });

  if (slide.kind === 'cover') {
    const img = url(d.cover_path) || url(d.areas.find((a) => a.render_path)?.render_path);
    return (
      <div style={base}>
        {img && <Img src={img} look={look} style={{ position: 'absolute', left: 0, top: 0, width: 1150, height: H }} />}
        <div style={{ position: 'absolute', left: img ? 1150 : 0, right: 0, top: 0, bottom: 0, padding: img ? '110px 90px' : '160px 160px', display: 'flex', flexDirection: 'column' }}>
          <div style={{ fontSize: 24, letterSpacing: 6, textTransform: 'uppercase', color: look.accent, fontWeight: 700 }}>{brand}</div>
          <div style={{ width: 90, height: 4, background: look.accent, marginTop: 28 }} />
          <div style={{ fontFamily: look.heading, fontSize: img ? 76 : 120, lineHeight: 1.05, marginTop: 48, textTransform: look.upper ? 'uppercase' : 'none' }}>{d.title}</div>
          {d.subtitle && <div style={{ fontSize: img ? 32 : 40, color: look.muted, marginTop: 28 }}>{d.subtitle}</div>}
          <div style={{ marginTop: 'auto', fontSize: 24, color: look.muted, lineHeight: 1.6 }}>
            {d.customer && <div>For {d.customer}{d.city ? `, ${d.city}` : ''}</div>}
            {d.partner_name && (
              <div style={{ display: 'flex', alignItems: 'center', gap: 16, marginTop: 8 }}>
                <span>With {d.partner_name}</span>
                {d.partner_logo_path && <Img src={url(d.partner_logo_path)} fit="contain" look={look} style={{ height: 56, width: 160, background: 'transparent' }} />}
              </div>
            )}
            <div>{d.by?.name ? `Prepared by ${d.by.name} · ` : ''}{date}</div>
          </div>
        </div>
      </div>
    );
  }

  if (slide.kind === 'about') {
    return (
      <div style={base}>
        <Heading look={look} kicker={brand} title="About this proposal" />
        <div style={{ position: 'absolute', left: 96, top: 300, width: 1300, fontSize: 38, lineHeight: 1.5, whiteSpace: 'pre-wrap' }}>{d.intro}</div>
        <div style={{ position: 'absolute', right: 96, top: 300, width: 300, borderLeft: `4px solid ${look.accent}`, paddingLeft: 32, fontSize: 24, color: look.muted, lineHeight: 1.7 }}>
          <div style={{ fontSize: 64, color: look.fg, fontFamily: look.heading }}>{d.areas.length}</div>
          <div>{d.areas.length === 1 ? 'area' : 'areas'} planned</div>
          <div style={{ fontSize: 64, color: look.fg, fontFamily: look.heading, marginTop: 20 }}>{Math.max(0, ...d.areas.map((a) => a.options.filter((o) => o.items.length).length))}</div>
          <div>options to choose from</div>
        </div>
        <Footer d={d} look={look} n={n} total={total} />
      </div>
    );
  }

  if (slide.kind === 'plan') {
    const sh = slide.sheet;
    const areas = d.areas.map((a, i) => ({ a, i })).filter((x) => x.a.sheet_id === sh.id);
    const ratio = sh.width && sh.height ? sh.width / sh.height : 1.4;
    const boxW = 1260, boxH = 760;
    const w = Math.min(boxW, boxH * ratio), h = w / ratio;
    return (
      <div style={base}>
        <Heading look={look} kicker={`The plan${sh.title ? ` · ${sh.title}` : ''}`} title="Where each area is" />
        <div style={{ position: 'absolute', left: 96 + (boxW - w) / 2, top: 210 + (boxH - h) / 2, width: w, height: h, background: '#fff', borderRadius: 10, border: `1px solid ${look.line}` }}>
          <Img src={url(sh.file_path)} fit="contain" look={look} style={{ width: '100%', height: '100%', background: '#fff' }} />
          {areas.filter((x) => x.a.shape).map(({ a, i }) => (
            <div key={a.id || i} style={{ position: 'absolute', left: `${a.shape!.x * 100}%`, top: `${a.shape!.y * 100}%`, width: `${a.shape!.w * 100}%`, height: `${a.shape!.h * 100}%`,
              border: `4px solid ${a.color}`, background: `${a.color}33`, borderRadius: 6 }}>
              <span style={{ position: 'absolute', left: -18, top: -18, width: 40, height: 40, borderRadius: '50%', background: a.color, color: '#fff', fontWeight: 800, fontSize: 22,
                display: 'flex', alignItems: 'center', justifyContent: 'center' }}>{i + 1}</span>
            </div>
          ))}
        </div>
        <div style={{ position: 'absolute', left: 1440, top: 220, right: 96 }}>
          {areas.map(({ a, i }) => (
            <div key={a.id || i} style={{ display: 'flex', gap: 18, alignItems: 'center', padding: '14px 0', borderBottom: `1px solid ${look.line}` }}>
              <span style={{ width: 40, height: 40, borderRadius: '50%', background: a.color, color: '#fff', fontWeight: 800, fontSize: 20, display: 'flex', alignItems: 'center', justifyContent: 'center', flex: 'none' }}>{i + 1}</span>
              <span style={{ fontSize: 28 }}>{a.name}</span>
            </div>
          ))}
        </div>
        <Footer d={d} look={look} n={n} total={total} />
      </div>
    );
  }

  if (slide.kind === 'compare') {
    const opts = slide.area.options.filter((o) => o.items.length);
    const colW = (W - 192 - (opts.length - 1) * 40) / opts.length;
    return (
      <div style={base}>
        <Heading look={look} kicker={`${slide.n} · ${slide.area.name}`} title={`${opts.length} options for this space`} color={slide.area.color} />
        <KeyPlan d={d} area={slide.area} url={url} look={look} w={300} />
        {opts.map((o, k) => {
          const pics = o.items.filter((i) => i.image_path).slice(0, 4);
          const fins = Array.from(new Map(o.items.flatMap((i) => i.finishes || []).map((f) => [f.id, f])).values()).slice(0, 6);
          return (
            <div key={o.id || k} style={{ position: 'absolute', left: 96 + k * (colW + 40), top: 270, width: colW, bottom: 110, background: look.card, borderRadius: 16, padding: 28, display: 'flex', flexDirection: 'column' }}>
              <div style={{ display: 'flex', alignItems: 'baseline', gap: 16 }}>
                <span style={{ fontFamily: look.heading, fontSize: 56, color: look.accent }}>{o.label || String.fromCharCode(65 + k)}</span>
                <span style={{ fontSize: 30, fontWeight: 700 }}>{o.name || `Option ${o.label || String.fromCharCode(65 + k)}`}</span>
              </div>
              <div style={{ display: 'grid', gridTemplateColumns: pics.length > 1 ? '1fr 1fr' : '1fr', gap: 12, marginTop: 18, height: 340 }}>
                {pics.map((p, j) => <Img key={j} src={url(p.image_path)} fit="contain" look={look} style={{ width: '100%', height: pics.length > 2 ? 164 : 340, background: '#fff', borderRadius: 10 }} />)}
              </div>
              <div style={{ marginTop: 20, fontSize: 22, lineHeight: 1.55, flex: 1, overflow: 'hidden' }}>
                {o.items.slice(0, 6).map((i, j) => <div key={j} style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{i.name || i.description} <span style={{ color: look.muted }}>× {Number(i.qty)}</span></div>)}
                {o.items.length > 6 && <div style={{ color: look.muted }}>and {o.items.length - 6} more</div>}
              </div>
              {fins.length > 0 && <div style={{ display: 'flex', gap: 10, marginTop: 10 }}>{fins.map((f) => <Swatch key={f.id} url={url(f.image_path)} size={40} look={look} title={f.name} />)}</div>}
              <div style={{ marginTop: 16, paddingTop: 14, borderTop: `1px solid ${look.line}`, display: 'flex', justifyContent: 'space-between', fontSize: 22, color: look.muted }}>
                <span>{optionPieces(o)} pieces</span>
                {d.show_prices && <span style={{ color: look.fg, fontWeight: 700, fontSize: 26 }}>{rs(optionTotal(o))}</span>}
              </div>
            </div>
          );
        })}
        <Footer d={d} look={look} n={n} total={total} />
      </div>
    );
  }

  if (slide.kind === 'option') {
    const o = slide.option;
    const render = url(slide.area.render_path);
    const items = o.items;
    const left = render ? 860 : 96;
    const areaW = W - left - 96;
    const cols = items.length <= 1 ? 1 : items.length <= 4 ? 2 : 3;
    const rows = Math.ceil(Math.min(items.length, 6) / cols);
    const gap = 24;
    const cardH = (H - 290 - 110 - (rows - 1) * gap) / rows;
    const multi = slide.area.options.filter((x) => x.items.length).length > 1;
    return (
      <div style={base}>
        <Heading look={look} kicker={`${slide.n} · ${slide.area.name}${multi ? ` · Option ${o.label}` : ''}`} title={o.name || slide.area.name} color={slide.area.color} />
        <KeyPlan d={d} area={slide.area} url={url} look={look} w={300} />
        {render && <Img src={render} look={look} style={{ position: 'absolute', left: 96, top: 270, width: 720, bottom: 110, borderRadius: 16 }} />}
        <div style={{ position: 'absolute', left, top: 270, width: areaW, display: 'grid', gridTemplateColumns: `repeat(${cols}, 1fr)`, gridAutoRows: cardH, gap }}>
          {items.slice(0, 6).map((it, j) => <ItemCard key={j} it={it} url={url} look={look} prices={d.show_prices} big={items.length <= 2} />)}
        </div>
        {(o.note || items.length > 6 || d.show_prices) && (
          <div style={{ position: 'absolute', left, right: 96, bottom: 80, display: 'flex', justifyContent: 'space-between', fontSize: 22, color: look.muted }}>
            <span>{o.note || ''}{items.length > 6 ? `${o.note ? ' · ' : ''}and ${items.length - 6} more pieces in the summary` : ''}</span>
            {d.show_prices && <span style={{ color: look.fg, fontWeight: 700 }}>Option total {rs(optionTotal(o))}</span>}
          </div>
        )}
        <Footer d={d} look={look} n={n} total={total} />
      </div>
    );
  }

  if (slide.kind === 'materials') {
    const f = slide.finishes.slice(0, 24);
    const cols = f.length <= 8 ? 4 : 6;
    return (
      <div style={base}>
        <Heading look={look} kicker="Materials" title="The material board" />
        <div style={{ position: 'absolute', left: 96, right: 96, top: 270, display: 'grid', gridTemplateColumns: `repeat(${cols}, 1fr)`, gap: 32 }}>
          {f.map((x) => (
            <div key={x.id} style={{ textAlign: 'center' }}>
              <Swatch url={url(x.image_path)} size={cols === 4 ? 180 : 130} look={look} />
              <div style={{ fontSize: 22, fontWeight: 700, marginTop: 12 }}>{x.name}</div>
              <div style={{ fontSize: 18, color: look.muted }}>{[x.code, slotName(x.slot)].filter(Boolean).join(' · ')}</div>
            </div>
          ))}
        </div>
        <Footer d={d} look={look} n={n} total={total} />
      </div>
    );
  }

  if (slide.kind === 'summary') {
    const maxOpts = Math.max(1, ...d.areas.map((a) => a.options.filter((o) => o.items.length).length));
    const labels = Array.from({ length: maxOpts }, (_, i) => String.fromCharCode(65 + i));
    const rowH = Math.min(110, (H - 420) / Math.max(1, d.areas.length));
    const picked = d.areas.map((a) => a.options.find((o) => o.id && o.id === a.picked_option_id) || null);
    const pickedTotal = picked.reduce((s, o) => s + (o ? optionTotal(o) : 0), 0);
    return (
      <div style={base}>
        <Heading look={look} kicker="Summary" title="Every area at a glance" />
        <div style={{ position: 'absolute', left: 96, right: 96, top: 260 }}>
          <div style={{ display: 'grid', gridTemplateColumns: `420px repeat(${maxOpts}, 1fr)`, fontSize: 20, color: look.muted, letterSpacing: 2, textTransform: 'uppercase', paddingBottom: 12, borderBottom: `2px solid ${look.fg}` }}>
            <span>Area</span>{labels.map((l) => <span key={l}>Option {l}</span>)}
          </div>
          {d.areas.map((a, i) => (
            <div key={a.id || i} style={{ display: 'grid', gridTemplateColumns: `420px repeat(${maxOpts}, 1fr)`, alignItems: 'center', height: rowH, borderBottom: `1px solid ${look.line}`, fontSize: 22 }}>
              <span style={{ display: 'flex', alignItems: 'center', gap: 14 }}>
                <span style={{ width: 16, height: 16, borderRadius: '50%', background: a.color, flex: 'none' }} /><b style={{ fontWeight: 700 }}>{a.name}</b>
              </span>
              {labels.map((_, k) => {
                const o = a.options.filter((x) => x.items.length)[k];
                const isPick = o && o.id && o.id === a.picked_option_id;
                return (
                  <span key={k} style={{ paddingRight: 16, color: o ? look.fg : look.muted, fontWeight: isPick ? 700 : 400 }}>
                    {o ? <>{isPick ? '✓ ' : ''}{o.name || `${optionPieces(o)} pieces`}{d.show_prices ? <span style={{ color: look.muted, fontWeight: 400 }}> · {rs(optionTotal(o))}</span> : null}</> : '—'}
                  </span>
                );
              })}
            </div>
          ))}
          {d.show_prices && picked.some(Boolean) && (
            <div style={{ marginTop: 28, fontSize: 28, display: 'flex', justifyContent: 'flex-end', gap: 24 }}>
              <span style={{ color: look.muted }}>Your choices so far</span><b>{rs(pickedTotal)}</b>
            </div>
          )}
          {d.show_prices && <div style={{ marginTop: 10, fontSize: 18, color: look.muted, textAlign: 'right' }}>Prices are MRP including GST. Delivery and installation are quoted separately.</div>}
        </div>
        <Footer d={d} look={look} n={n} total={total} />
      </div>
    );
  }

  // thanks
  return (
    <div style={base}>
      <div style={{ position: 'absolute', left: 160, top: 260, right: 160 }}>
        <div style={{ fontSize: 24, letterSpacing: 6, textTransform: 'uppercase', color: look.accent, fontWeight: 700 }}>{brand}</div>
        <div style={{ fontFamily: look.heading, fontSize: 130, marginTop: 30, textTransform: look.upper ? 'uppercase' : 'none' }}>Thank you</div>
        <div style={{ width: 90, height: 4, background: look.accent, marginTop: 40 }} />
        <div style={{ fontSize: 32, marginTop: 40, lineHeight: 1.6 }}>
          {d.by?.name && <div style={{ fontWeight: 700 }}>{d.by.name}{d.by.title ? <span style={{ color: look.muted, fontWeight: 400 }}> · {d.by.title}</span> : null}</div>}
          {d.by?.phone && <div style={{ color: look.muted }}>{d.by.phone}</div>}
          <div style={{ color: look.muted }}>{d.company?.legal_name || 'Minimal Stroke Studio Pvt. Ltd.'}{d.company?.city ? ` · ${d.company.city}` : ''}</div>
        </div>
      </div>
    </div>
  );
}
