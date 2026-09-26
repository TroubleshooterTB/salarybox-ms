const timestamp = '2026-08-31T04:14:00.000Z'; // e.g. 09:44 IST
const d = new Date(new Date(timestamp).toLocaleString('en-US', { timeZone: 'Asia/Kolkata' }));
console.log(`Original: ${timestamp}`);
console.log(`LocaleString: ${new Date(timestamp).toLocaleString('en-US', { timeZone: 'Asia/Kolkata' })}`);
console.log(`Parsed Date object: ${d}`);
console.log(`d.getDate(): ${d.getDate()}`);
