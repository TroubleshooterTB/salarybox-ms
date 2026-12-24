// What the Offline page keeps on the phone or tablet: the catalogue (MRP only, never costs or partner prices) with
// photos, and walk-ins written down without network until they are sent.
export interface OfflineItem {
  id: string; name: string; code: string | null; brand: string | null; category: string | null; collection: string | null;
  dims: Record<string, unknown> | null; mrp: number; has_photo: boolean;
}
export interface OfflineCatalogue { saved_at: string; items: OfflineItem[]; segments: { code: string; name: string }[] }
export interface Walkin {
  id: string; at: string; name: string; phone: string; email?: string; city?: string; interest?: string; note?: string;
  segment?: string; source?: string; error?: string;
}

export const CAT_KEY = 'ms-offline-catalogue';
export const WALK_KEY = 'ms-offline-walkins';
export const PHOTOS = 'ms-offline-photos';
export const photoKey = (id: string) => `/offline-photo/${id}`;

export function readCatalogue(): OfflineCatalogue | null {
  try { const v = localStorage.getItem(CAT_KEY); return v ? JSON.parse(v) : null; } catch { return null; }
}
export function readWalkins(): Walkin[] {
  try { return JSON.parse(localStorage.getItem(WALK_KEY) || '[]'); } catch { return []; }
}
export function writeWalkins(list: Walkin[]) {
  localStorage.setItem(WALK_KEY, JSON.stringify(list));
  window.dispatchEvent(new Event('ms-walkins'));
}
