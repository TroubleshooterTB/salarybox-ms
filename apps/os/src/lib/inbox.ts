'use client';

// Lead inbox: shared types, labels and the CSV reader used by "Import a list".

export interface InboxItem {
  id: string; channel_code: string; channel_name: string; channel_kind: string; received_at: string;
  status: 'new' | 'converted' | 'merged' | 'needs_review' | 'spam' | 'ignored'; review_reason: string | null;
  extract_status: string; name: string | null; phone: string | null; email: string | null; subject: string | null;
  body: string | null; city: string | null; pincode: string | null; product_interest: string | null;
  ai_summary: string | null; budget: string | null; segment_code: string | null; brand_id: string | null;
  campaign: string | null; utm: Record<string, string> | null; lead_id: string | null; lead_title: string | null;
  assigned_to: string | null; assigned_name: string | null; rule_id: string | null; rule_name: string | null;
  decided_by: string | null; decided_by_name: string | null; decided_at: string | null; note: string | null;
  created_by: string | null; created_by_name: string | null; full_view: boolean;
}

export interface Preview {
  fields: Record<string, string | null>;
  rule: { id: string; name: string } | null;
  suggested_owner: string | null; suggested_owner_name: string | null; set_segment: string | null;
  matches: { lead_id: string; title: string; stage_code: string | null; owner_name: string | null; created_at: string }[];
}

export interface Channel {
  code: string; name: string; kind: string; source_code: string; brand_id: string | null; segment_code: string | null;
  campaign: string | null; is_active: boolean; token_hint: string | null; token_created_at: string | null;
  config: Record<string, unknown> | null; notes: string | null; last_received_at: string | null; received_count: number; sort: number;
}

export interface Rule {
  id: string; name: string; sort: number; is_active: boolean; channel_codes: string[]; source_codes: string[];
  brand_ids: string[]; segment_codes: string[]; cities: string[]; pincode_prefixes: string[]; keywords: string[];
  set_segment: string | null; set_brand: string | null; mode: 'fixed' | 'round_robin' | 'least_open'; user_ids: string[];
  assigned_count: number; note: string | null; user_names: string[];
}

export const STATUS: Record<InboxItem['status'], { label: string; tone: 'neutral' | 'ok' | 'warn' | 'bad' | 'accent' }> = {
  new: { label: 'Reading…', tone: 'neutral' },
  needs_review: { label: 'Needs review', tone: 'warn' },
  converted: { label: 'New lead', tone: 'ok' },
  merged: { label: 'Added to lead', tone: 'ok' },
  spam: { label: 'Spam', tone: 'bad' },
  ignored: { label: 'Not sales', tone: 'neutral' },
};

export const MODE: Record<Rule['mode'], string> = {
  round_robin: 'Take turns', least_open: 'Fewest open leads', fixed: 'Always the first person',
};

export const CHANNEL_KIND: Record<string, string> = {
  webhook: 'Website form', meta_leads: 'Meta lead ads', whatsapp: 'WhatsApp', instagram: 'Instagram DMs',
  email: 'Forwarded email', manual: 'Pasted by staff', import: 'Imported list',
};

/** Splits CSV or tab-separated text (pasted from Excel) into rows. Handles quoted cells. */
export function readTable(text: string): string[][] {
  const t = text.replace(/\r\n?/g, '\n').trim();
  if (!t) return [];
  const firstLine = t.split('\n')[0];
  const sep = firstLine.includes('\t') ? '\t' : firstLine.split(';').length > firstLine.split(',').length ? ';' : ',';
  const rows: string[][] = [];
  let row: string[] = [], cell = '', q = false;
  for (let i = 0; i < t.length; i++) {
    const c = t[i];
    if (q) {
      if (c === '"' && t[i + 1] === '"') { cell += '"'; i++; }
      else if (c === '"') q = false;
      else cell += c;
    } else if (c === '"' && cell === '') q = true;
    else if (c === sep) { row.push(cell.trim()); cell = ''; }
    else if (c === '\n') { row.push(cell.trim()); rows.push(row); row = []; cell = ''; }
    else cell += c;
  }
  row.push(cell.trim()); rows.push(row);
  return rows.filter((r) => r.some((x) => x));
}

/** Which list column feeds which enquiry field, guessed from the header. */
export const IMPORT_FIELDS: [string, string, RegExp][] = [
  ['name', 'Name', /^(full ?)?name$|customer|client|contact ?person|party/i],
  ['phone', 'Mobile', /phone|mobile|contact ?(no|number)|whats ?app|cell/i],
  ['email', 'Email', /e-?mail/i],
  ['city', 'City', /city|location|town|area|region/i],
  ['pincode', 'Pincode', /pin|zip|postal/i],
  ['product_interest', 'Interested in', /product|interest|requirement|looking|category/i],
  ['segment', 'Segment', /segment|type of business|business type/i],
  ['brand', 'Brand (MS/LU/UJ)', /^brand$/i],
  ['body', 'Notes', /note|remark|comment|message|details/i],
];

export function guessColumns(head: string[]): Record<string, number> {
  const m: Record<string, number> = {};
  for (const [key, , re] of IMPORT_FIELDS) {
    const i = head.findIndex((h, idx) => re.test(h) && !Object.values(m).includes(idx));
    if (i >= 0) m[key] = i;
  }
  return m;
}
