/** Tailwind preset for Minimal Stroke OS (Studio mono). Classes use the "ms-" prefix so they never clash with SalaryBox styles. */
const v = (n) => `var(--ms-${n})`;
module.exports = {
  theme: {
    extend: {
      colors: {
        ms: {
          bg: v('bg'), surface: v('surface'), 'surface-2': v('surface-2'), ink: v('ink'), muted: v('muted'),
          line: v('line'), primary: v('primary'), 'on-primary': v('on-primary'), accent: v('accent'),
          'accent-soft': v('accent-soft'), side: v('side'), 'side-ink': v('side-ink'),
          'side-muted': v('side-muted'), 'side-active': v('side-active'), ok: v('ok'), warn: v('warn'), bad: v('bad'),
        },
      },
      borderRadius: { ms: v('radius') },
      fontFamily: { ms: [v('font')], 'ms-floor': [v('font-floor')] },
    },
  },
};
