import type { SupabaseClient } from '@supabase/supabase-js';

/** A stored file's bytes, or why it could not be fetched. Call only after the attachment row was read with the
 *  person's own access: if their storage download fails, the server's access is used for that same file. */
export async function fetchFile(db: SupabaseClient, service: SupabaseClient, bucket: string, path: string): Promise<Buffer | string> {
  let why = '';
  for (const c of [db, service]) {
    try {
      const dl = await c.storage.from(bucket).download(path);
      if (dl.data) return Buffer.from(await dl.data.arrayBuffer());
      why = dl.error?.message || 'no data';
    } catch (e) { why = e instanceof Error ? e.message : 'download failed'; }
  }
  return 'could not be fetched: ' + why;
}
