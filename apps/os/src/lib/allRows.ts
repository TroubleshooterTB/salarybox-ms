import { supabase } from '@/lib/supabase';

// The server sends at most 1,000 rows per request (a project setting shared with SalaryBox, so it stays as it is).
// Long lists (store items, stock, materials, rates) are read in pages of 1,000 here instead.

// eslint-disable-next-line @typescript-eslint/no-explicit-any
type Pageable = { range: (from: number, to: number) => PromiseLike<{ data: any[] | null; error: any }> };

/** Every row of a query, read in pages: pass a function that builds the query (with its filters and order). Resolves
 *  like a normal query ({ data, error }), so it drops in where `.limit(n)` was used for lists that can pass 1,000. */
// eslint-disable-next-line @typescript-eslint/no-explicit-any
export async function allPages<T = any>(make: () => Pageable, max = 100000): Promise<{ data: T[]; error: any }> {
  const out: T[] = [];
  for (let from = 0; from < max; from += 1000) {
    const { data, error } = await make().range(from, from + 999);
    if (error) return { data: out, error };
    if (!data) break;
    out.push(...(data as T[]));
    if (data.length < 1000) break;
  }
  return { data: out, error: null };
}

/** Every row of a list with simple equal-to filters, in a stable order (end the order with a unique column such as id). */
export async function allRows<T>(table: string, cols: string, filter: Record<string, unknown>, order: string[]): Promise<T[]> {
  const { data } = await allPages<T>(() => {
    let q = supabase.from(table).select(cols);
    for (const [k, v] of Object.entries(filter)) q = q.eq(k, v as never);
    for (const o of order) q = q.order(o);
    return q;
  });
  return data;
}
