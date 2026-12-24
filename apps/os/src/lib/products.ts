// Products area: shared types and words.
import { supabase } from '@/lib/supabase';
import { compressImage } from '@/lib/files';

export interface ProductRow {
  id: string; code: string | null; legacy_code: string | null; name: string; description: string | null; spec_text: string | null;
  status: 'draft' | 'to_approve' | 'active' | 'retired'; is_catalogue: boolean; archived: boolean; product_type: string;
  mrp: number | null; proposed_mrp: number | null; price_includes_gst: boolean; gst_rate: number | null; hsn_code: string | null;
  dims: Dims | null; image_path: string | null; lead_days: number | null;
  brand_id: string | null; brand_code: string | null; brand_name: string | null;
  series_id: string | null; series_name: string | null; collection_id: string | null; collection_name: string | null;
  category_id: string | null; category_name: string | null; source: string | null;
  created_at: string; updated_at: string; submitted_at: string | null; decided_at: string | null; decision_note: string | null;
  created_by_name: string | null; submitted_by_name: string | null; photos: number;
  quote_lines: number; order_lines: number; sold_last_year: number; last_ordered: string | null;
  pending_mrp: number | null; pending_from: string | null; pending_status: 'proposed' | 'scheduled' | null; pending_id: string | null;
  needs_tidy: boolean;
}
export interface Dims { l?: number; w?: number; h?: number; sh?: number; bh?: number; dia?: number }

export const STATUS_LABEL: Record<ProductRow['status'], string> = {
  draft: 'Draft', to_approve: 'Waiting for GM', active: 'In the catalogue', retired: 'Retired',
};
export const STATUS_TONE: Record<ProductRow['status'], 'neutral' | 'warn' | 'ok' | 'bad'> = {
  draft: 'neutral', to_approve: 'warn', active: 'ok', retired: 'bad',
};
export const TYPE_LABEL: Record<string, string> = { made: 'We make it', traded: 'Bought and sold', spare: 'Spare part', service: 'Service' };
export const DIM_LABEL: [keyof Dims, string][] = [['l', 'Length'], ['w', 'Depth'], ['h', 'Height'], ['sh', 'Seat height'], ['bh', 'Back height'], ['dia', 'Diameter']];

export const rupees = (n: number | null | undefined) => (n == null ? '—' : '₹' + Math.round(Number(n)).toLocaleString('en-IN'));
export const dimsText = (d: Dims | null | undefined) => {
  if (!d) return '';
  const parts = DIM_LABEL.filter(([k]) => d[k]).map(([k]) => `${k.toUpperCase()} ${d[k]}`);
  return parts.length ? parts.join(' × ') + ' mm' : '';
};

/** Upload a product photo to the catalogue store and return its path. */
export async function uploadProductPhoto(productId: string, original: File): Promise<string> {
  const file = await compressImage(original, 1600);
  const ext = (file.name.split('.').pop() || 'jpg').toLowerCase().replace(/[^a-z0-9]/g, '') || 'jpg';
  const path = `products/${productId}/${crypto.randomUUID()}.${ext}`;
  const { error } = await supabase.storage.from('os-catalogue').upload(path, file, { contentType: file.type || undefined });
  if (error) throw error;
  return path;
}

export interface Named { id: string; name: string }
export interface Brand { id: string; code: string; name: string }
export interface Series { id: string; brand_id: string; name: string; display_name: string | null }
export interface Collection { id: string; brand_id: string; series_id: string | null; code: string; name: string; tagline: string | null; is_active: boolean }
export interface Category { id: string; name: string; full_name: string | null; hsn_code: string | null; gst_rate: number | null; is_active: boolean }

/** Brands, series, collections and categories for pickers. */
export async function loadMasters() {
  const [b, s, c, k] = await Promise.all([
    supabase.from('brands').select('id, code, name').order('code'),
    supabase.from('brand_series').select('id, brand_id, name, display_name').order('sort'),
    supabase.from('collections').select('id, brand_id, series_id, code, name, tagline, is_active').order('sort').order('name'),
    supabase.from('product_categories').select('id, name, full_name, hsn_code, gst_rate, is_active').order('full_name'),
  ]);
  return {
    brands: (b.data as Brand[]) || [], series: (s.data as Series[]) || [],
    collections: (c.data as Collection[]) || [], categories: (k.data as Category[]) || [],
  };
}
export type Masters = Awaited<ReturnType<typeof loadMasters>>;
