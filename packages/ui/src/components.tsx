'use client';

/*
 * Minimal Stroke OS components: "Warm & premium".
 * Use inside an element with class "ms-os" (it provides the tokens from tokens.css).
 */
import type { ButtonHTMLAttributes, InputHTMLAttributes, ReactNode, SelectHTMLAttributes } from 'react';

const cx = (...c: (string | false | null | undefined)[]) => c.filter(Boolean).join(' ');

type Variant = 'primary' | 'accent' | 'ghost' | 'danger' | 'dark' | 'soft';
export function Button({ variant = 'primary', size = 'md', className, ...rest }:
  ButtonHTMLAttributes<HTMLButtonElement> & { variant?: Variant; size?: 'sm' | 'md' }) {
  return (
    <button
      {...rest}
      className={cx(
        'inline-flex items-center justify-center gap-1.5 rounded-full font-semibold transition active:scale-[0.98] disabled:opacity-40 disabled:cursor-not-allowed',
        size === 'sm' ? 'h-8 px-3.5 text-xs' : 'h-10 px-5 text-sm',
        (variant === 'primary' || variant === 'accent') && 'bg-ms-primary text-ms-on-primary shadow-sm hover:brightness-95',
        variant === 'dark' && 'bg-ms-dark text-ms-bg hover:opacity-90',
        variant === 'soft' && 'bg-ms-accent-soft text-ms-accent hover:brightness-95',
        variant === 'ghost' && 'border border-ms-line bg-ms-surface text-ms-ink hover:bg-ms-surface-2',
        variant === 'danger' && 'border border-ms-bad/40 text-ms-bad bg-ms-surface hover:bg-ms-bad-soft',
        className,
      )}
    />
  );
}

export function Card({ title, subtitle, icon, actions, children, className }:
  { title?: ReactNode; subtitle?: ReactNode; icon?: ReactNode; actions?: ReactNode; children: ReactNode; className?: string }) {
  return (
    <section className={cx('min-w-0 rounded-ms border border-ms-line/70 bg-ms-surface shadow-ms', className)}>
      {(title || actions) && (
        <header className="flex flex-wrap items-center justify-between gap-x-3 gap-y-2 px-5 pb-1 pt-4">
          <div className="flex min-w-0 items-center gap-2.5">
            {icon && <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-ms-accent-soft text-ms-accent [&>svg]:h-4 [&>svg]:w-4">{icon}</span>}
            <div className="min-w-0">
              <h2 className="truncate text-[15px] font-bold text-ms-ink">{title}</h2>
              {subtitle && <p className="text-xs text-ms-muted sm:truncate">{subtitle}</p>}
            </div>
          </div>
          <div className="flex flex-wrap items-center gap-2">{actions}</div>
        </header>
      )}
      <div className="px-5 pb-5 pt-3">{children}</div>
    </section>
  );
}

type Tone = 'neutral' | 'ok' | 'warn' | 'bad' | 'accent';
export function Badge({ tone = 'neutral', children }: { tone?: Tone; children: ReactNode }) {
  return (
    <span
      className={cx(
        'inline-flex items-center gap-1 rounded-full px-2.5 py-0.5 text-[11px] font-semibold whitespace-nowrap',
        tone === 'neutral' && 'bg-ms-surface-2 text-ms-muted ring-1 ring-inset ring-ms-line',
        tone === 'ok' && 'bg-ms-ok-soft text-ms-ok',
        tone === 'warn' && 'bg-ms-warn-soft text-ms-warn',
        tone === 'bad' && 'bg-ms-bad-soft text-ms-bad',
        tone === 'accent' && 'bg-ms-accent-soft text-ms-accent',
      )}
    >
      {children}
    </span>
  );
}

export function PageHeader({ title, subtitle, actions }: { title: ReactNode; subtitle?: ReactNode; actions?: ReactNode }) {
  return (
    <div className="mb-6 flex flex-wrap items-end justify-between gap-3">
      <div data-tour="page">
        <h1 className="text-2xl font-extrabold tracking-tight text-ms-ink md:text-[28px]">{title}</h1>
        {subtitle && <p className="mt-1.5 max-w-2xl text-sm text-ms-muted">{subtitle}</p>}
      </div>
      {actions && <div data-tour="actions" className="flex flex-wrap items-center gap-2">{actions}</div>}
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
const inputCls = 'h-10 rounded-[10px] border border-ms-line bg-ms-surface px-3 text-sm text-ms-ink outline-none transition placeholder:text-ms-muted/70 focus:border-ms-accent focus:ring-4 focus:ring-ms-accent-soft disabled:opacity-60';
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
    <div className="-mx-1 overflow-x-auto">
      <table className="w-full border-collapse text-sm">
        <thead>
          <tr className="text-left text-[11px] font-semibold uppercase tracking-wider text-ms-muted">
            {head.map((h, i) => <th key={i} className="whitespace-nowrap bg-ms-surface-2 px-3 py-2.5 font-semibold first:rounded-l-[10px] last:rounded-r-[10px]">{h}</th>)}
          </tr>
        </thead>
        <tbody className="text-ms-ink [&>tr]:border-b [&>tr]:border-ms-line/70 [&>tr:last-child]:border-0 [&>tr]:transition-colors hover:[&>tr]:bg-ms-surface-2/60 [&_td]:px-3 [&_td]:py-3 [&_td]:align-middle">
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
        'mb-3 rounded-ms px-4 py-3 text-sm font-medium',
        tone === 'bad' ? 'bg-ms-bad-soft text-ms-bad' : tone === 'ok' ? 'bg-ms-ok-soft text-ms-ok'
          : tone === 'warn' ? 'bg-ms-warn-soft text-ms-warn' : tone === 'accent' ? 'bg-ms-accent-soft text-ms-accent'
          : 'bg-ms-surface-2 text-ms-muted',
      )}
    >
      {children}
    </div>
  );
}

const toneBg: Record<Tone, string> = {
  neutral: 'bg-ms-surface-2 text-ms-muted', ok: 'bg-ms-ok-soft text-ms-ok', warn: 'bg-ms-warn-soft text-ms-warn',
  bad: 'bg-ms-bad-soft text-ms-bad', accent: 'bg-ms-accent-soft text-ms-accent',
};

export function Stat({ label, value, note, icon, tone = 'neutral' }:
  { label: string; value: ReactNode; note?: ReactNode; icon?: ReactNode; tone?: Tone }) {
  return (
    <div className="rounded-ms border border-ms-line/70 bg-ms-surface p-5 shadow-ms">
      <div className="flex items-center justify-between gap-2">
        <div className="text-xs font-semibold text-ms-muted">{label}</div>
        {icon && <span className={cx('flex h-8 w-8 items-center justify-center rounded-full [&>svg]:h-4 [&>svg]:w-4', toneBg[tone])}>{icon}</span>}
      </div>
      <div className="mt-2 text-[28px] font-extrabold leading-none tracking-tight text-ms-ink">{value}</div>
      {note && <div className="mt-2 text-xs text-ms-muted">{note}</div>}
    </div>
  );
}

/** A row of steps (e.g. an order's journey). current = index of the step in progress; steps before it are done. */
export function Steps({ steps, current }: { steps: string[]; current: number }) {
  return (
    <ol className="flex w-full items-start overflow-x-auto pb-1">
      {steps.map((s, i) => {
        const done = i < current, now = i === current;
        return (
          <li key={s} className="flex min-w-[84px] flex-1 flex-col items-center text-center">
            <div className="flex w-full items-center">
              <span className={cx('h-0.5 flex-1', i === 0 ? 'bg-transparent' : done || now ? 'bg-ms-accent' : 'bg-ms-line')} />
              <span className={cx('flex h-7 w-7 shrink-0 items-center justify-center rounded-full text-[11px] font-bold',
                done ? 'bg-ms-accent text-white' : now ? 'bg-ms-surface text-ms-accent ring-2 ring-ms-accent' : 'bg-ms-surface-2 text-ms-muted ring-1 ring-ms-line')}>
                {done ? '✓' : i + 1}
              </span>
              <span className={cx('h-0.5 flex-1', i === steps.length - 1 ? 'bg-transparent' : done ? 'bg-ms-accent' : 'bg-ms-line')} />
            </div>
            <span className={cx('mt-1.5 px-1 text-[11px] leading-tight', now ? 'font-bold text-ms-ink' : done ? 'text-ms-ink' : 'text-ms-muted')}>{s}</span>
          </li>
        );
      })}
    </ol>
  );
}

export function EmptyState({ icon, title, children }: { icon?: ReactNode; title: ReactNode; children?: ReactNode }) {
  return (
    <div className="flex flex-col items-center justify-center rounded-ms border border-dashed border-ms-line px-6 py-10 text-center">
      {icon && <span className="mb-3 flex h-11 w-11 items-center justify-center rounded-full bg-ms-accent-soft text-ms-accent [&>svg]:h-5 [&>svg]:w-5">{icon}</span>}
      <div className="text-sm font-bold text-ms-ink">{title}</div>
      {children && <div className="mt-1 max-w-sm text-xs text-ms-muted">{children}</div>}
    </div>
  );
}
