/** Tailwind preset for Minimal Stroke OS (Warm & premium). Classes use the "ms-" prefix so they never clash with SalaryBox styles. */
const v = (n) => `var(--ms-${n})`;
module.exports = {
  theme: {
    extend: {
      colors: {
        ms: {
          bg: v('bg'), surface: v('surface'), 'surface-2': v('surface-2'), ink: v('ink'), muted: v('muted'),
          line: v('line'), primary: v('primary'), 'on-primary': v('on-primary'), accent: v('accent'),
          'accent-soft': v('accent-soft'), dark: v('dark'), side: v('side'), 'side-ink': v('side-ink'),
          'side-muted': v('side-muted'), 'side-active': v('side-active'),
          ok: v('ok'), 'ok-soft': v('ok-soft'), warn: v('warn'), 'warn-soft': v('warn-soft'),
          bad: v('bad'), 'bad-soft': v('bad-soft'), info: v('info'), 'info-soft': v('info-soft'),
        },
      },
      borderRadius: { ms: v('radius') },
      boxShadow: { ms: v('shadow'), 'ms-lg': v('shadow-lg') },
      fontFamily: { ms: [v('font')], 'ms-floor': [v('font-floor')] },
    },
  },
};
