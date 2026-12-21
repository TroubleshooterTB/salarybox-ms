'use client';

/*
 * Minimal Stroke OS components: direction A, "Studio mono".
 * Use inside an element with class "ms-os" (it provides the tokens from tokens.css).
 */
import type { ButtonHTMLAttributes, InputHTMLAttributes, ReactNode, SelectHTMLAttributes } from 'react';

const cx = (...c: (string | false | null | undefined)[]) => c.filter(Boolean).join(' ');

type Variant = 'primary' | 'accent' | 'ghost' | 'danger';
export function Button({ variant = 'primary', size = 'md', className, ...rest }:
  ButtonHTMLAttributes<HTMLButtonElement> & { variant?: Variant; size?: 'sm' | 'md' }) {
  return (
    <button
      {...rest}
      className={cx(
        'inline-flex items-center justify-center gap-1.5 rounded-ms font-semibold transition disabled:opacity-40 disabled:cursor-not-allowed',
        size === 'sm' ? 'h-8 px-3 text-xs' : 'h-9 px-4 text-sm',
        variant === 'primary' && 'bg-ms-primary text-ms-on-primary hover:opacity-90',
        variant === 'accent' && 'bg-ms-accent text-white hover:opacity-90',
        variant === 'ghost' && 'border border-ms-line bg-ms-surface text-ms-ink hover:bg-ms-surface-2',
        variant === 'danger' && 'border border-ms-bad text-ms-bad bg-ms-surface hover:bg-ms-surface-2',
        className,
      )}
    />
  );
}

export function Card({ title, actions, children, className }:
  { title?: ReactNode; actions?: ReactNode; children: ReactNode; className?: string }) {
  return (
    <section className={cx('rounded-ms border border-ms-line bg-ms-surface', className)}>
      {(title || actions) && (
        <header className="flex items-center justify-between gap-3 border-b border-ms-line px-4 py-3">
          <h2 className="text-sm font-bold text-ms-ink">{title}</h2>
          <div className="flex items-center gap-2">{actions}</div>
        </header>
      )}
      <div className="p-4">{children}</div>
    </section>
  );
}

type Tone = 'neutral' | 'ok' | 'warn' | 'bad' | 'accent';
export function Badge({ tone = 'neutral', children }: { tone?: Tone; children: ReactNode }) {
  return (
    <span
      className={cx(
        'inline-flex items-center rounded-ms px-2 py-0.5 text-[11px] font-semibold whitespace-nowrap',
        tone === 'neutral' && 'bg-ms-surface-2 text-ms-muted',
        tone === 'ok' && 'bg-ms-surface-2 text-ms-ok',
        tone === 'warn' && 'bg-ms-surface-2 text-ms-warn',
        tone === 'bad' && 'bg-ms-surface-2 text-ms-bad',
        tone === 'accent' && 'bg-ms-accent-soft text-ms-accent',
      )}
    >
      {children}
    </span>
  );
}

export function PageHeader({ title, subtitle, actions }: { title: ReactNode; subtitle?: ReactNode; actions?: ReactNode }) {
  return (
    <div className="mb-5 flex flex-wrap items-end justify-between gap-3">
      <div>
        <h1 className="text-xl font-extrabold tracking-tight text-ms-ink">{title}</h1>
        {subtitle && <p className="mt-1 text-sm text-ms-muted">{subtitle}</p>}
      </div>
      {actions && <div className="flex items-center gap-2">{actions}</div>}
    </div>
  );
}

export function Field({ label, hint, children }: { label: string; hint?: string; children: ReactNode }) {
  return (
    <label className="block">
      <span className="mb-1 block text-xs font-semibold text-ms-muted">{label}</span>
      {children}
      {hint && <span className="mt-1 block text-[11px] text-ms-muted">{hint}</span>}
    </label>
  );
}

// Full width unless the caller gives its own width (cx only joins classes, it does not resolve conflicts)
const widthCls = (c?: string) => (c && /(^|\s)(w-|min-w-|max-w-)/.test(c) ? '' : 'w-full');
const inputCls = 'h-9 rounded-ms border border-ms-line bg-ms-surface px-3 text-sm text-ms-ink outline-none focus:border-ms-ink disabled:opacity-60';
export function Input({ className, ...rest }: InputHTMLAttributes<HTMLInputElement>) {
  return <input {...rest} className={cx(inputCls, widthCls(className), className)} />;
}
export function Select({ className, children, ...rest }: SelectHTMLAttributes<HTMLSelectElement>) {
  return <select {...rest} className={cx(inputCls, widthCls(className), 'pr-8', className)}>{children}</select>;
}

export function Toggle({ checked, onChange, disabled, label }:
  { checked: boolean; onChange: (v: boolean) => void; disabled?: boolean; label?: string }) {
  return (
    <button
      type="button"
      role="switch"
      aria-checked={checked}
      aria-label={label}
      disabled={disabled}
      onClick={() => onChange(!checked)}
      className={cx(
        'relative inline-flex h-5 w-9 shrink-0 items-center rounded-full transition disabled:opacity-40',
        checked ? 'bg-ms-accent' : 'bg-ms-line',
      )}
    >
      <span className={cx('inline-block h-4 w-4 rounded-full bg-white shadow transition', checked ? 'translate-x-4' : 'translate-x-0.5')} />
    </button>
  );
}

export function Table({ head, children }: { head: ReactNode[]; children: ReactNode }) {
  return (
    <div className="overflow-x-auto">
      <table className="w-full border-collapse text-sm">
        <thead>
          <tr className="border-b border-ms-line text-left text-[11px] uppercase tracking-wider text-ms-muted">
            {head.map((h, i) => <th key={i} className="whitespace-nowrap px-3 py-2 font-semibold">{h}</th>)}
          </tr>
        </thead>
        <tbody className="text-ms-ink [&>tr]:border-b [&>tr]:border-ms-line [&>tr:last-child]:border-0 [&_td]:px-3 [&_td]:py-2 [&_td]:align-middle">
          {children}
        </tbody>
      </table>
    </div>
  );
}

export function Notice({ tone = 'neutral', children }: { tone?: Tone; children: ReactNode }) {
  return (
    <div
      className={cx(
        'rounded-ms border px-3 py-2 text-sm',
        tone === 'bad' ? 'border-ms-bad text-ms-bad' : tone === 'ok' ? 'border-ms-ok text-ms-ok'
          : tone === 'warn' ? 'border-ms-warn text-ms-warn' : 'border-ms-line text-ms-muted',
      )}
    >
      {children}
    </div>
  );
}

export function Stat({ label, value, note }: { label: string; value: ReactNode; note?: ReactNode }) {
  return (
    <div className="rounded-ms border border-ms-line bg-ms-surface p-4">
      <div className="text-[11px] font-semibold uppercase tracking-wider text-ms-muted">{label}</div>
      <div className="mt-1 text-2xl font-extrabold tracking-tight text-ms-ink">{value}</div>
      {note && <div className="mt-1 text-xs text-ms-muted">{note}</div>}
    </div>
  );
}
