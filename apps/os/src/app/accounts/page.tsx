'use client';

// Accounts day: everything waiting on Accounts in one place, money coming in first, then money going out,
// then the daily checks. Each tile opens the page where the work is done.
import { useEffect, useState } from 'react';
import { PageHeader } from '@ms/ui/components';
import { Banknote, CalendarClock, FileCheck2, FileText, Landmark, ReceiptText, Wallet, WalletCards } from 'lucide-react';
import LinkTile from '@/components/os/LinkTile';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { money } from '@/lib/sales';
import { ymdLocal, type Payable } from '@/lib/accounts';
import type { DispatchOrder } from '@/lib/dispatch';

interface Day {
  toInvoice: number; toCollect: number; collectOrders: number; payCheck: number; payCheckSum: number; bankOpen: number;
  billsToEnter: number; billsToApprove: number; overdue: number; due7: number; msme: number;
  cashNotClosed: string[]; cashToVerify: number;
}

export default function AccountsDay() {
  const [d, setD] = useState<Day | null>(null);
  useEffect(() => {
    (async () => {
      const [orders, pays, bank, enter, bills, payables, points, closings] = await Promise.all([
        allPages(() => supabase.from('dispatch_order_list').select('*').in('status', ['ready', 'dispatched', 'delivered']).order('order_id')),
        allPages(() => supabase.from('sales_order_payment_list').select('amount').eq('status', 'pending').order('id')),
        supabase.from('bank_line_list').select('status').in('status', ['suggested', 'unmatched']),
        allPages(() => supabase.from('bill_to_enter').select('*').order('vendor_id').order('order_id')),
        supabase.from('vendor_bill_list').select('status').eq('status', 'to_approve'),
        allPages(() => supabase.from('payables_list').select('*').order('vendor_id')),
        supabase.from('cash_point_list').select('*'),
        supabase.from('cash_closing_list').select('status').eq('status', 'submitted'),
      ]);
      const o = (orders.data as DispatchOrder[]) || [];
      const owing = o.filter((r) => r.due && r.due.balance > 1);
      const pl = (payables.data as Payable[]) || [];
      const yday = ymdLocal(new Date(Date.now() - 864e5));
      const pts = (points.data as { name: string; is_active: boolean; last_closed: string | null }[]) || [];
      setD({
        toInvoice: o.filter((r) => !r.invoice_number).length,
        toCollect: owing.reduce((a, r) => a + (r.due?.balance || 0), 0), collectOrders: owing.length,
        payCheck: (pays.data || []).length, payCheckSum: ((pays.data as { amount: number }[]) || []).reduce((a, p) => a + Number(p.amount), 0),
        bankOpen: (bank.data || []).length,
        billsToEnter: (enter.data || []).length, billsToApprove: (bills.data || []).length,
        overdue: pl.reduce((a, r) => a + Number(r.overdue || 0), 0), due7: pl.reduce((a, r) => a + Number(r.due_7 || 0), 0),
        msme: pl.filter((r) => r.is_msme && Number(r.overdue || 0) + Number(r.due_7 || 0) > 0).length,
        cashNotClosed: pts.filter((p) => p.is_active && (!p.last_closed || p.last_closed < yday)).map((p) => p.name),
        cashToVerify: (closings.data || []).length,
      });
    })();
  }, []);

  return (
    <>
      <PageHeader title="Accounts day" subtitle="What is waiting on Accounts today. Tap a tile to do it." />
      {!d ? <p className="text-sm text-ms-muted">Loading…</p> : (
        <div className="space-y-6">
          <Section title="Money coming in">
            <LinkTile href="/orders/payments" icon={<Wallet />} big={d.payCheck} label="Payments to check" tone={d.payCheck ? 'warn' : 'neutral'}
              sub={d.payCheck ? `${money(d.payCheckSum)} recorded by sales, not yet checked` : 'All checked'} />
            <LinkTile href="/accounts/bank" icon={<Landmark />} big={d.bankOpen} label="Bank lines to match" tone={d.bankOpen ? 'warn' : 'neutral'}
              sub={d.bankOpen ? 'Confirm or match them to an order' : 'Nothing to match'} />
            <LinkTile href="/accounts/invoices" icon={<FileText />} big={d.toInvoice} label="Tax invoices to raise" tone={d.toInvoice ? 'accent' : 'neutral'}
              sub={d.toInvoice ? 'Orders ready to go out without an invoice' : 'All invoiced'} />
            <LinkTile href="/accounts/balances" icon={<Banknote />} big={money(d.toCollect)} label="to collect"
              sub={`${d.collectOrders} order${d.collectOrders === 1 ? '' : 's'} ready or delivered with a balance`} />
          </Section>
          <Section title="Money going out">
            <LinkTile href="/accounts/payables" icon={<CalendarClock />} big={money(d.overdue)} label="overdue to vendors" tone={d.overdue ? 'bad' : 'neutral'}
              sub={`${money(d.due7)} more due in 7 days${d.msme ? ` · ${d.msme} small business (MSME) vendor${d.msme === 1 ? '' : 's'} first` : ''}`} />
            <LinkTile href="/accounts/bills" icon={<ReceiptText />} big={d.billsToEnter} label="Bills to enter" tone={d.billsToEnter ? 'accent' : 'neutral'}
              sub="Goods received, job work back and finished installations" />
            <LinkTile href="/accounts/bills" icon={<FileCheck2 />} big={d.billsToApprove} label="Bills waiting for approval" tone={d.billsToApprove ? 'warn' : 'neutral'}
              sub="With Purchase, Logistics or the GM" />
          </Section>
          <Section title="Daily checks">
            <LinkTile href="/accounts/cash" icon={<WalletCards />} big={d.cashNotClosed.length} label="Cash points not closed" tone={d.cashNotClosed.length ? 'bad' : 'ok'}
              sub={d.cashNotClosed.length ? d.cashNotClosed.join(', ') : 'Every cash point closed yesterday'} />
            <LinkTile href="/accounts/cash" icon={<WalletCards />} big={d.cashToVerify} label="Cash closings to verify" tone={d.cashToVerify ? 'warn' : 'neutral'}
              sub="Check the deposit against the bank slip" />
          </Section>
        </div>
      )}
    </>
  );
}

function Section({ title, children }: { title: string; children: React.ReactNode }) {
  return (
    <section>
      <h2 className="mb-3 text-xs font-bold uppercase tracking-wider text-ms-muted">{title}</h2>
      <div className="grid gap-3 sm:grid-cols-2">{children}</div>
    </section>
  );
}
