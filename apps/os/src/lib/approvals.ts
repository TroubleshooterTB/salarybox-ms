// Everything waiting for this person's approval, from every area, in one list. Each item knows how to approve or
// decline itself with the same server function its own screen uses; the server still checks every decision.
// Leave and expense claims stay decided in SalaryBox: they show here with a link only.
import { supabase } from '@/lib/supabase';
import { money } from '@/lib/sales';

export interface ApprovalItem {
  key: string; kind: string; kindLabel: string; title: string; sub: string; amount: number | null; at: string | null;
  href: string; routine: boolean; why?: string;
  decide?: (approve: boolean, note: string | null) => Promise<string | null>;
}

const rpcErr = async (p: PromiseLike<{ error: { message: string } | null }>) => {
  const { error } = await p;
  return error ? error.message.replace(/^.*?:\s*/, '') : null;
};

export async function loadApprovals(me?: string): Promise<ApprovalItem[]> {
  const [q, po, bills, cost, rework, leave, claims, field, so] = await Promise.all([
    supabase.rpc('os_my_quote_approvals'),
    supabase.from('purchase_order_list').select('id, number, vendor_name, total, flags, submitted_at, submitted_by_name').eq('status', 'to_approve').eq('can_approve', true),
    supabase.from('vendor_bill_list').select('id, number, vendor_name, vendor_bill_no, total, flags, submitted_at, submitted_by_name').eq('status', 'to_approve').eq('can_approve', true),
    supabase.from('costing_queue').select('id, number, title, offered_unit_mrp, qty, margin_pct, floor_pct, approval_reason, requested_by_name, priced_at').eq('status', 'waiting_approval'),
    supabase.from('rework_request_list').select('id, card_number, description, order_number, qty, cause, created_at').eq('status', 'to_approve').eq('can_decide', true),
    supabase.from('leave_requests').select('id, user_id, leave_type, start_date, end_date, is_half_day, created_at').ilike('status', 'pending').limit(50),
    supabase.from('reimbursements').select('id, user_id, title, amount, category, created_at').ilike('status', 'pending').limit(50),
    supabase.from('field_expenses').select('id, user_id, amount, category, created_at').ilike('status', 'pending').limit(50),
    supabase.from('signoff_list').select('*').eq('status', 'pending'),
  ]);
  // A PO or bill whose sign-off by the GM or MD waits is shown once, as the sign-off.
  const waiting = new Set(((so.data as any[]) || []).map((x) => x.doc_id));
  const out: ApprovalItem[] = [];
  for (const r of ((q.data as any[]) || []).filter((x) => x.can_decide)) {
    out.push({
      key: 'q' + r.approval_id, kind: 'discount', kindLabel: r.reason === 'pricing' ? 'Price below the floor' : 'Discount',
      title: `${r.quote_number || 'Quote'} · ${r.contact_name || ''}`, sub: `${r.salesperson_name || ''} asks ${Number(r.requested_pct)}% off${r.request_note ? ` · “${r.request_note}”` : ''}`,
      amount: r.amount_total, at: r.requested_at, href: `/sales/quotes/${r.quote_id}`,
      routine: r.reason !== 'pricing', why: r.reason === 'pricing' ? 'Below the margin floor: open it to see the margin' : undefined,
      decide: (a, n) => rpcErr(supabase.rpc('os_quote_decide', { p_approval: r.approval_id, p_approve: a, p_note: n })),
    });
  }
  for (const r of ((po.data as any[]) || []).filter((x) => !waiting.has(x.id))) {
    const flags: string[] = r.flags || [];
    out.push({
      key: 'po' + r.id, kind: 'po', kindLabel: 'Purchase order', title: `${r.number} · ${r.vendor_name}`, sub: `Raised by ${r.submitted_by_name || 'Purchase'}`,
      amount: r.total, at: r.submitted_at, href: `/purchase/orders/${r.id}`, routine: flags.length === 0, why: flags.join('; ') || undefined,
      decide: (a, n) => rpcErr(supabase.rpc('os_po_decide', { p_po: r.id, p_approve: a, p_note: n })),
    });
  }
  for (const r of ((bills.data as any[]) || []).filter((x) => !waiting.has(x.id))) {
    const flags: string[] = r.flags || [];
    out.push({
      key: 'b' + r.id, kind: 'bill', kindLabel: 'Vendor bill', title: `${r.vendor_name} · bill ${r.vendor_bill_no || r.number}`, sub: `Entered by ${r.submitted_by_name || 'Accounts'}`,
      amount: r.total, at: r.submitted_at, href: `/accounts/bills/${r.id}`, routine: flags.length === 0, why: flags.join('; ') || undefined,
      decide: (a, n) => rpcErr(supabase.rpc('os_bill_decide', { p_bill: r.id, p_approve: a, p_note: n })),
    });
  }
  for (const r of ((so.data as any[]) || []).filter((x) => x.can_decide)) {
    out.push({
      key: 's' + r.id, kind: r.level === 'md' ? 'signoff_md' : 'signoff', kindLabel: `Sign-off by the ${r.level === 'md' ? 'MD' : 'GM'}`,
      title: r.title,
      sub: `Checked by ${r.asked_by_name || '—'}${r.justification ? ` · “${r.justification}”` : ''}`,
      amount: r.amount, at: r.asked_at, href: r.href, routine: false, why: (r.reasons || []).join('; ') || undefined,
      decide: (a, n) => rpcErr(supabase.rpc('os_signoff_decide', { p_id: r.id, p_approve: a, p_note: n })),
    });
  }
  for (const r of (cost.data as any[]) || []) {
    out.push({
      key: 'c' + r.id, kind: 'costing', kindLabel: 'Costing price', title: `${r.number} · ${r.title}`,
      sub: `MRP ${money(r.offered_unit_mrp)} × ${Number(r.qty)}${r.margin_pct != null ? ` · margin ${Math.round(r.margin_pct)}% (floor ${Math.round(r.floor_pct || 0)}%)` : ''}`,
      amount: r.offered_unit_mrp != null ? Number(r.offered_unit_mrp) * Number(r.qty || 1) : null, at: r.priced_at, href: `/costing/requests/${r.id}`,
      routine: false, why: r.approval_reason || undefined,
      decide: (a, n) => rpcErr(supabase.rpc('os_costing_request_decide', { p_request: r.id, p_approve: a, p_note: n })),
    });
  }
  for (const r of (rework.data as any[]) || []) {
    out.push({ key: 'r' + r.id, kind: 'rework', kindLabel: 'Failed pieces', title: `${r.order_number || ''} · ${r.card_number}`,
      sub: `${Number(r.qty)} piece${Number(r.qty) === 1 ? '' : 's'}: ${r.cause || r.description || ''} · choose rework, scrap or use as is`,
      amount: null, at: r.created_at, href: '/production/rework', routine: false });
  }
  // SalaryBox (decided there): never someone's own request
  for (const k of [leave, claims, field]) if (k.data) (k as any).data = (k.data as any[]).filter((x) => x.user_id !== me);
  // SalaryBox: names for the people asking
  const ids = [...new Set([...(leave.data || []), ...(claims.data || []), ...(field.data || [])].map((x: any) => x.user_id))];
  const names = new Map<string, string>();
  if (ids.length) {
    const { data } = await supabase.from('profiles').select('id, full_name').in('id', ids);
    for (const p of (data as any[]) || []) names.set(p.id, p.full_name);
  }
  for (const r of (leave.data as any[]) || []) {
    out.push({ key: 'l' + r.id, kind: 'leave', kindLabel: 'Leave', title: `${names.get(r.user_id) || 'Someone'} · ${r.leave_type || 'leave'}`,
      sub: `${r.start_date}${r.end_date && r.end_date !== r.start_date ? ` to ${r.end_date}` : ''}${r.is_half_day ? ' · half day' : ''} · decide in SalaryBox`,
      amount: null, at: r.created_at, href: '/admin', routine: false });
  }
  for (const r of [...((claims.data as any[]) || []), ...((field.data as any[]) || [])]) {
    out.push({ key: 'e' + r.id, kind: 'expense', kindLabel: 'Expense claim', title: `${names.get(r.user_id) || 'Someone'} · ${r.title || r.category || 'claim'}`,
      sub: 'Decide in SalaryBox', amount: r.amount, at: r.created_at, href: '/admin', routine: false });
  }
  return out.sort((a, b) => (a.at || '').localeCompare(b.at || ''));
}
