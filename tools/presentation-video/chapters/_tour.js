// A step that opens a screen, shows its name, and moves around it while the line is spoken.
//   tour(path, title, subtitle, say, { spots: ['text to highlight', …], scroll: px, do: async (h) => … })
module.exports.tour = (path, title, sub, say, o = {}) => ({
  pre: (h) => h.go(path, o.wait || 2200),
  say,
  do: async (h) => {
    await h.banner(title, sub, 4500);
    if (o.do) await o.do(h);
    for (const t of o.spots || []) await h.spot(t, 2600).catch(() => {});
    if (o.scroll !== 0) await h.scroll(o.scroll || 500, 2600);
  },
});
module.exports.card = (title, sub, kicker, say) => ({ pre: (h) => h.card(title, sub, kicker), say });
