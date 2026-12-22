// One interface over the carriers. Shiprocket: SHIPROCKET_EMAIL, SHIPROCKET_PASSWORD (an API user made in Shiprocket →
// Settings → API), SHIPROCKET_WEBHOOK_TOKEN. Porter (business API): PORTER_API_KEY, and the drop and pickup points need map
// coordinates, so GOOGLE_MAPS_KEY is used to find them from the address. Porter's API is issued to business accounts with
// its own document: check the field names below against it when the key arrives.
import { call, env } from './common';

export type Provider = 'shiprocket' | 'shiprocket_cargo' | 'porter';
export interface Payload {
  order_number: string; invoice_number: string | null; invoice_date: string | null; value: number;
  name: string | null; phone: string; email: string | null; address: string; city: string | null; state: string | null; pincode: string;
  pickup_location: string | null; pickup: Record<string, string> | null;
  boxes: { code: string; label: string | null; l: number | null; w: number | null; h: number | null; kg: number | null }[];
}
export interface Booking { provider_order_id: string; awb: string | null; carrier: string | null; tracking_url: string | null; freight: number | null; vehicle?: string | null; driver?: string | null; driver_phone?: string | null }
export interface Track { status: string; url: string | null; event: Record<string, unknown> | null }

export const providerReady = (p: Provider) =>
  p === 'shiprocket' ? !!(env('SHIPROCKET_EMAIL') && env('SHIPROCKET_PASSWORD'))
    : p === 'shiprocket_cargo' ? !!env('SHIPROCKET_CARGO_TOKEN') : !!env('PORTER_API_KEY');

// ── Shiprocket ──────────────────────────────────────────────────────────────────────────────────────────────────
const SR = 'https://apiv2.shiprocket.in/v1/external';
let srToken: { t: string; at: number } | null = null;
async function srAuth() {
  if (srToken && Date.now() - srToken.at < 8 * 86400e3) return srToken.t;   // tokens last 10 days
  const r = await call<{ token: string }>(`${SR}/auth/login`, { method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ email: env('SHIPROCKET_EMAIL'), password: env('SHIPROCKET_PASSWORD') }) });
  srToken = { t: r.token, at: Date.now() };
  return r.token;
}
const srH = async () => ({ Authorization: `Bearer ${await srAuth()}`, 'Content-Type': 'application/json' });

async function shiprocketBook(p: Payload): Promise<Booking> {
  // Shiprocket takes one package per order here: total weight and the largest box. Several heavy boxes go better by transporter.
  const kg = p.boxes.reduce((n, b) => n + Number(b.kg || 0), 0) || 1;
  const big = p.boxes.reduce((a, b) => (Number(b.l || 0) * Number(b.w || 0) * Number(b.h || 0) > Number(a.l || 0) * Number(a.w || 0) * Number(a.h || 0) ? b : a), p.boxes[0]);
  const [first, ...rest] = (p.name || 'Customer').split(' ');
  const created = await call<{ order_id: number; shipment_id: number }>(`${SR}/orders/create/adhoc`, {
    method: 'POST', headers: await srH(),
    body: JSON.stringify({
      order_id: p.order_number, order_date: new Date().toISOString().slice(0, 16).replace('T', ' '),
      pickup_location: p.pickup_location || 'Primary',
      billing_customer_name: first, billing_last_name: rest.join(' ') || '.', billing_address: p.address.slice(0, 190),
      billing_city: p.city || '', billing_pincode: p.pincode, billing_state: p.state || '', billing_country: 'India',
      billing_email: p.email || '', billing_phone: p.phone.slice(-10), shipping_is_billing: true,
      order_items: [{ name: `Furniture · ${p.order_number}`, sku: p.order_number, units: 1, selling_price: Math.round(p.value) }],
      payment_method: 'Prepaid', sub_total: Math.round(p.value),
      length: Number(big?.l || 50), breadth: Number(big?.w || 50), height: Number(big?.h || 50), weight: kg,
      invoice_number: p.invoice_number || undefined,
    }),
  });
  const awb = await call<{ response?: { data?: { awb_code?: string; courier_name?: string; freight_charges?: number } } }>(`${SR}/courier/assign/awb`, {
    method: 'POST', headers: await srH(), body: JSON.stringify({ shipment_id: created.shipment_id }),
  }).catch(() => null);   // no courier yet: the booking stays and the AWB can be assigned in Shiprocket
  const d = awb?.response?.data;
  return { provider_order_id: String(created.shipment_id), awb: d?.awb_code || null, carrier: d?.courier_name || 'Shiprocket',
    tracking_url: d?.awb_code ? `https://shiprocket.co/tracking/${d.awb_code}` : null, freight: d?.freight_charges ?? null };
}
async function shiprocketTrack(awb: string): Promise<Track> {
  const r = await call<{ tracking_data?: { track_url?: string; shipment_track?: { current_status?: string }[]; shipment_track_activities?: { date: string; activity: string; location: string }[] } }>(
    `${SR}/courier/track/awb/${encodeURIComponent(awb)}`, { headers: await srH() });
  const t = r.tracking_data;
  const last = t?.shipment_track_activities?.[0];
  return { status: t?.shipment_track?.[0]?.current_status || 'Unknown', url: t?.track_url || null, event: last ? { at: last.date, what: last.activity, where: last.location } : null };
}

// ── Porter ──────────────────────────────────────────────────────────────────────────────────────────────────────
const PT = 'https://pfe-apigw.porter.in/v1';
const ptH = () => ({ 'x-api-key': env('PORTER_API_KEY'), 'Content-Type': 'application/json' });
async function geocode(addr: string): Promise<{ lat: number; lng: number }> {
  if (!env('GOOGLE_MAPS_KEY')) throw new Error('Porter needs map points: add GOOGLE_MAPS_KEY, or book in the Porter app and type the booking id');
  const r = await call<{ results: { geometry: { location: { lat: number; lng: number } } }[] }>(
    `https://maps.googleapis.com/maps/api/geocode/json?region=in&address=${encodeURIComponent(addr)}&key=${env('GOOGLE_MAPS_KEY')}`);
  if (!r.results?.[0]) throw new Error('Could not find the address on the map');
  return r.results[0].geometry.location;
}
async function porterBook(p: Payload): Promise<Booking> {
  const pick = p.pickup as { address?: string; phone?: string; name?: string } | null;
  const from = await geocode(pick?.address || 'Chakan, Pune');
  const to = await geocode(`${p.address}, ${p.city || ''} ${p.pincode}`);
  const addr = (a: { lat: number; lng: number }, text: string, name: string, phone: string) => ({
    address: { apartment_address: '', street_address1: text.slice(0, 200), street_address2: '', landmark: '', city: p.city || '', state: p.state || '', pincode: p.pincode, country: 'India', lat: a.lat, lng: a.lng,
      contact_details: { name, phone_number: phone.slice(-10) } } });
  const r = await call<{ order_id: string; request_id?: string; tracking_url?: string; estimated_fare_details?: { minor_amount?: number } }>(`${PT}/orders/create`, {
    method: 'POST', headers: ptH(),
    body: JSON.stringify({
      request_id: `${p.order_number}-${Date.now()}`, delivery_instructions: { instructions_list: [{ type: 'text', description: `Order ${p.order_number}: ${p.boxes.length} boxes` }] },
      pickup_details: addr(from, pick?.address || 'Factory', pick?.name || 'Minimal Stroke', pick?.phone || ''),
      drop_details: addr(to, p.address, p.name || 'Customer', p.phone),
    }),
  });
  return { provider_order_id: r.order_id, awb: null, carrier: 'Porter', tracking_url: r.tracking_url || null,
    freight: r.estimated_fare_details?.minor_amount != null ? r.estimated_fare_details.minor_amount / 100 : null };
}
async function porterTrack(id: string): Promise<Track> {
  const r = await call<{ status?: string; partner_info?: { name?: string; vehicle_number?: string } ; tracking_url?: string }>(`${PT}/orders/${encodeURIComponent(id)}`, { headers: ptH() });
  return { status: r.status || 'Unknown', url: r.tracking_url || null, event: r.partner_info ? { driver: r.partner_info.name, vehicle: r.partner_info.vehicle_number } : null };
}

// ── Shiprocket Cargo (part-truck freight, B2B) ─────────────────────────────────────────────────────────────────────
// SHIPROCKET_CARGO_TOKEN: the API token from the Shiprocket Cargo panel (Settings → API). Shiprocket Cargo shares its API
// document with account holders only, so the paths and field names below follow its published order form and must be
// checked against that document when the token arrives; until then bookings are typed by hand (LR number).
const CG = () => env('SHIPROCKET_CARGO_URL') || 'https://api-cargo.shiprocket.in/api';
const cgH = () => ({ Authorization: `Token ${env('SHIPROCKET_CARGO_TOKEN')}`, 'Content-Type': 'application/json' });
async function cargoBook(p: Payload): Promise<Booking> {
  const kg = p.boxes.reduce((n, b) => n + Number(b.kg || 0), 0) || 1;
  const r = await call<{ id?: number | string; order_id?: number | string; awb?: string; lr_number?: string; tracking_url?: string; total_charges?: number }>(`${CG()}/order/create/`, {
    method: 'POST', headers: cgH(),
    body: JSON.stringify({
      client_order_id: p.order_number, pickup_warehouse: p.pickup_location || 'Primary', invoice_number: p.invoice_number, invoice_date: p.invoice_date,
      invoice_value: Math.round(p.value), payment_mode: 'prepaid', total_weight: kg, no_of_packages: p.boxes.length,
      consignee: { name: p.name || 'Customer', phone: p.phone.slice(-10), email: p.email || undefined, address: p.address.slice(0, 250), city: p.city || '', state: p.state || '', pincode: p.pincode },
      packages: p.boxes.map((b) => ({ reference: b.code, length: Number(b.l || 50), width: Number(b.w || 50), height: Number(b.h || 50), weight: Number(b.kg || 1) })),
      item_description: `Furniture · ${p.order_number}`,
    }),
  });
  const id = String(r.order_id ?? r.id ?? '');
  if (!id) throw new Error('Shiprocket Cargo did not return a booking id');
  const lr = r.lr_number || r.awb || null;
  return { provider_order_id: id, awb: lr, carrier: 'Shiprocket Cargo', tracking_url: r.tracking_url || (lr ? `https://cargo.shiprocket.in/tracking/?awb=${encodeURIComponent(lr)}` : null), freight: r.total_charges ?? null };
}
async function cargoTrack(key: string): Promise<Track> {
  const r = await call<{ status?: string; current_status?: string; tracking_url?: string; scans?: { date?: string; status?: string; location?: string }[] }>(
    `${CG()}/order/track/?awb=${encodeURIComponent(key)}`, { headers: cgH() });
  const last = r.scans?.[r.scans.length - 1];
  return { status: r.current_status || r.status || 'Unknown', url: r.tracking_url || null, event: last ? { at: last.date, what: last.status, where: last.location } : null };
}

export const book = (p: Provider, payload: Payload) =>
  p === 'shiprocket' ? shiprocketBook(payload) : p === 'shiprocket_cargo' ? cargoBook(payload) : porterBook(payload);
export const track = (p: Provider, key: string) =>
  p === 'shiprocket' ? shiprocketTrack(key) : p === 'shiprocket_cargo' ? cargoTrack(key) : porterTrack(key);
