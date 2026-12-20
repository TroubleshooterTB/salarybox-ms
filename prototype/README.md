# Minimal Stroke OS: design prototype

This is a static, clickable demo for choosing the visual direction. It is not used by the live SalaryBox app and has no backend.

- Open `index.html` in a browser. The bar at the top switches between direction A, B and C and between light and dark.
- Screens: Sales "My day", GM morning brief, pipeline, configure and quote, sales kit, order tracker, costing queue, factory kiosk, franchise portal and design system.
- Product photos, prices and the fabric, wicker/rope and powder-coat swatches come from the Odoo catalogue (`img/`, `data.js`). Customers, people and figures are made up.

## Decision (20 Dec 2026)
Direction **A · Studio mono** is chosen as the Minimal Stroke OS design system:
Manrope, white / ink `#121316`, accent `#e8452c`, 6 px radius, ink sidebar, light and dark themes.
Directions B and C stay in this prototype for reference only. The `html[data-dir=a]` tokens in
`styles.css` are the source for the real app theme in Phase 0.
