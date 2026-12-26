// Chapter 8 · Dispatch and installation.
const { tour, card } = require('./_tour');

module.exports = { steps: [
  card('Dispatch and installation', 'Packed right, paid, delivered with proof, installed with a smile', 'Chapter 8',
    'Chapter eight. Dispatch and installation. The last mile, where the customer finally sees what we made. It has to be perfect.'),
  tour('/dispatch', 'To pack and ship', 'Pack, wait for invoice and payment, book the vehicle', 'To pack and ship. Pack what is ready, print box labels with QR codes, wait for the invoice and the balance payment, then book the vehicle. A retail order cannot leave until it is fully paid.'),
  tour('/dispatch/on-the-way', 'On the way', 'Loading, on the road, delivered', 'On the way. Every box is scanned at loading. A missing box blocks the truck. On delivery, the receiver’s name, a photo and their signature are captured on the phone.'),
  tour('/dispatch/containers', 'Containers', 'Export orders grouped per port', 'Containers. Export orders still to ship by sea, grouped into containers per port, with volumes from the packed boxes.'),
  tour('/dispatch/install', 'Installations', 'A team and a date for every job', 'Installations. Every job gets a team and a date. Ceilings are checked before a swing is hung. And you see who is where this week. The installer’s phone shows the job, the checklist, before and after photos, and the customer’s signature.'),
  tour('/dispatch/teams', 'Installation teams', 'Our fitters and contractors', 'Installation teams. Our own fitters and outside contractors, with their rate per job.'),
  tour('/dispatch/reports', 'Problems and ratings', 'Damage, problems and customer ratings', 'Problems and ratings. Damage the customer reports within twenty four hours, problems found at installation, and every customer rating. A low rating alerts the salesperson and operations at once.'),
  tour('/dispatch/bills', 'Bills to approve', 'Contractor bills checked against jobs', 'Contractor bills are checked against jobs that are signed off. No paying twice, no paying for unfinished work.'),
  tour('/dispatch/specs', 'How products are packed', 'Boxes per product', 'And how products are packed: the boxes for each product, their size and weight. Labels, volume and freight are worked out from this.'),
]};
