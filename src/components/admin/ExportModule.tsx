import { useState, useEffect } from 'react';
import * as XLSX from 'xlsx';
import { supabase } from '../../lib/supabase';
import { calculatePayroll, getDaysInMonth } from '../../lib/payrollEngine';
import { fetchInChunks } from '../../lib/chunkedFetch';
import { isOnRollsInMonth, staffOnly } from '../../lib/employeeFilters';
import { Download, FileSpreadsheet, Loader2, ChevronLeft, ChevronRight } from 'lucide-react';

import { getSignedUrls } from '../../lib/storageUrl';
export default function ExportModule({ selectedBranch }: { selectedBranch: string }) {
  const [loading, setLoading] = useState(false);
  const now = new Date();
  const [exportYear, setExportYear] = useState(now.getFullYear());
  const [exportMonth, setExportMonth] = useState(now.getMonth()); // 0-indexed
  const [isLocked, setIsLocked] = useState(false);
  const [locking, setLocking] = useState(false);

  const monthKey = `${exportYear}-${String(exportMonth + 1).padStart(2, '0')}`;

  const checkLockStatus = async () => {
    const { data } = await supabase.from('payroll_lockdown').select('*').eq('month_year', monthKey).maybeSingle();
    setIsLocked(!!data);
  };

  useEffect(() => {
    checkLockStatus();
  }, [exportYear, exportMonth]);

  const shiftMonth = (delta: number) => {
    let m = exportMonth + delta;
    let y = exportYear;
    if (m > 11) { m = 0; y++; }
    if (m < 0) { m = 11; y--; }
    setExportMonth(m);
    setExportYear(y);
  };

  const monthLabel = new Date(exportYear, exportMonth, 1).toLocaleString('default', { month: 'long', year: 'numeric' });

  const exportAttendance = async () => {
    setLoading(true);
    try {
      let profileQuery = supabase.from('profiles').select('*');
      if (selectedBranch && selectedBranch !== 'All Branches') {
        profileQuery = profileQuery.eq('branch', selectedBranch);
      }
      const { data: allProfiles } = await profileQuery;
      // Only people on the rolls this month (active, or left during/after this month).
      const profiles = (await staffOnly(allProfiles)).filter((p: any) => isOnRollsInMonth(p, exportYear, exportMonth));
      const startDate = new Date(exportYear, exportMonth, 1).toISOString();
      const endDate = new Date(exportYear, exportMonth + 1, 0, 23, 59, 59).toISOString();
      
      const profileIds = profiles?.map((p: any) => p.id) || [];
      
      const attendance = await fetchInChunks('attendance', 'user_id', profileIds, q => q.gte('timestamp', startDate).lte('timestamp', endDate));
      const leaves = await fetchInChunks('leave_requests', 'user_id', profileIds, q => q.eq('status', 'Approved').lte('start_date', endDate.split('T')[0]).gte('end_date', startDate.split('T')[0]));
      const { data: holidaysData } = await supabase.from('holidays').select('*').gte('date', startDate.split('T')[0]).lte('date', endDate.split('T')[0]);
      const holidays = holidaysData || [];

      const formatTime = (ts: string) =>
        new Date(ts).toLocaleTimeString('en-IN', { hour: '2-digit', minute: '2-digit', hour12: false, timeZone: 'Asia/Kolkata' });

      const rows = profiles?.map(p => {
        const pAtt = attendance?.filter(a => a.user_id === p.id) || [];
        const baseRow: any = { 'EMP ID': p.employee_id, 'Name': p.full_name, 'Branch': p.branch };
        const monthDays = getDaysInMonth(exportYear, exportMonth);
        for (let i = 1; i <= monthDays; i++) {
          const dayRecs = pAtt.filter(a => {
            const d = new Date(new Date(a.timestamp).toLocaleString('en-US', { timeZone: 'Asia/Kolkata' }));
            return d.getDate() === i;
          });

          const inPunch = dayRecs.filter(a => a.type === 'In').sort((a, b) => new Date(a.timestamp).getTime() - new Date(b.timestamp).getTime())[0];
          const outPunch = dayRecs.filter(a => a.type === 'Out').sort((a, b) => new Date(b.timestamp).getTime() - new Date(a.timestamp).getTime())[0];
          const lastRec = dayRecs.filter(a => a.type === 'Out').at(-1) ?? dayRecs.at(-1);

          const dStr = `${exportYear}-${String(exportMonth + 1).padStart(2, '0')}-${String(i).padStart(2, '0')}`;
          const approvedLeave = leaves?.find(l => l.user_id === p.id && dStr >= l.start_date && dStr <= l.end_date);
          const isHoliday = holidays.find(h => h.date === dStr && (h.branch === null || h.branch === 'All Branches' || p.multiple_branches?.includes(h.branch) || h.branch === p.branch));
          const currentDate = new Date(exportYear, exportMonth, i);

          let punchStatus = lastRec?.status;
          if (dayRecs.some(a => a.status === 'Half Day')) {
             punchStatus = 'Half Day';
          } else if (dayRecs.some(a => a.status === 'Late')) {
             punchStatus = 'Late';
          }

          if (punchStatus === 'Half Day' && approvedLeave && approvedLeave.leave_type !== 'Unpaid') {
            punchStatus = approvedLeave.is_half_day ? 'Half Day Leave' : 'Paid Leave';
          }

          let finalStatusStr = punchStatus;
          if (dayRecs.length === 0) {
            if (isHoliday) finalStatusStr = 'Holiday';
            else if (approvedLeave) finalStatusStr = approvedLeave.is_half_day ? 'Half Day Leave' : 'Paid Leave';
            else if (currentDate.getDay() === 0) finalStatusStr = 'Week Off';
            else if (currentDate > new Date()) finalStatusStr = 'N/A';
            else finalStatusStr = 'Absent';
          }

          let statusCode = '';
          if (finalStatusStr === 'Present') statusCode = 'P';
          else if (finalStatusStr === 'Half Day') statusCode = 'HD';
          else if (finalStatusStr === 'Late') statusCode = 'L';
          else if (finalStatusStr === 'Paid Leave') statusCode = 'PL';
          else if (finalStatusStr === 'Half Day Leave') statusCode = 'HD';
          else if (finalStatusStr === 'Absent') statusCode = 'A';
          else if (finalStatusStr === 'Holiday') statusCode = 'H';
          else if (finalStatusStr === 'Week Off') statusCode = 'WO';
          else if (finalStatusStr === 'N/A') statusCode = '-';
          
          if (!statusCode && approvedLeave && approvedLeave.leave_type === 'Unpaid') {
             statusCode = 'A';
          }

          baseRow[`D${i}_Status`] = statusCode || finalStatusStr || '';
          baseRow[`D${i}_IN`] = inPunch ? formatTime(inPunch.timestamp) : '';
          baseRow[`D${i}_OUT`] = outPunch ? formatTime(outPunch.timestamp) : '';
        }
        return baseRow;
      }) || [];

      const ws = XLSX.utils.json_to_sheet(rows);
      const wb = XLSX.utils.book_new();
      XLSX.utils.book_append_sheet(wb, ws, "Attendance");
      XLSX.writeFile(wb, `Attendance_${monthLabel.replace(' ', '_')}.xlsx`);
    } catch (e) { console.error(e); }
    setLoading(false);
  };

  const exportSalary = async () => {
    setLoading(true);
    try {
      // Current status of every employee, to drop anyone no longer on the rolls
      // for this month (e.g. deactivated after the month's payroll was saved).
      const { data: statusRows } = await supabase.from('profiles').select('id, is_active, date_of_leaving');
      const statusById = new Map((statusRows || []).map((s: any) => [s.id, s]));
      const targetMonthStr = `${exportYear}-${String(exportMonth + 1).padStart(2, '0')}`;
      const { data: runData } = await supabase.from('payroll_runs').select('data').eq('month_year', targetMonthStr).maybeSingle();

      if (!runData || !runData.data) {
         alert(`Payroll for ${monthLabel} has not been processed yet. Please go to the Final Payroll Engine tab, verify the matrix, and click "Save & Export CSV" to generate the salary data for this month.`);
         setLoading(false);
         return;
      }

      let filteredData = runData.data;
      if (selectedBranch && selectedBranch !== 'All Branches') {
         filteredData = runData.data.filter((p: any) => p.branch === selectedBranch);
      }
      filteredData = filteredData.filter((p: any) => {
        const status = statusById.get(p.id);
        return !status || isOnRollsInMonth(status, exportYear, exportMonth);
      });

      if (filteredData.length === 0) {
         alert(`No processed payroll found for ${selectedBranch} in ${monthLabel}. Please process it first in the Final Payroll Engine.`);
         setLoading(false);
         return;
      }

      const rows = filteredData.map((p: any) => ({
          'EMP ID': p.employee_id,
          'Name': p.full_name,
          'Branch': p.branch || '',
          'Designation': p.job_title || '',
          'Monthly Base CTC': Math.round(p.payroll.baseMonthSalary),
          'Payable Days': (p.payroll.payableDays + p.weeklyOffOTDays + (p.weeklyOffOTHalfDays * 0.5) + (p.holidayOTDays || 0) + ((p.holidayOTHalfDays || 0) * 0.5)).toFixed(1),
          'Gross Earned': Math.round(p.payroll.grossEarned),
          'OT Hours': Number(p.payroll.overtimeHours.toFixed(2)),
          'OT Hours Amount': Math.round(p.payroll.overtimePay),
          'OT Days': (p.weeklyOffOTDays || 0) + ((p.weeklyOffOTHalfDays || 0) * 0.5),
          'OT Days Amount': Math.round(p.payroll.weeklyOffOTPay || 0),
          'Field Visit KM': Number(p.payroll.fieldVisitKm.toFixed(2)),
          'Petrol Allowance': Math.round(p.payroll.fieldVisitAllowance),
          'Total Earnings': Math.round(p.payroll.totalEarnings),
          'Loan EMI': Math.round(p.payroll.loanDeduction),
          'Net Take Home': Math.round(p.payroll.netPay),
          'Total CTC to Company': Math.round(p.payroll.ctcToCompany)
      }));

      const ws = XLSX.utils.json_to_sheet(rows);
      const wb = XLSX.utils.book_new();
      XLSX.utils.book_append_sheet(wb, ws, "Salary_Register");
      XLSX.writeFile(wb, `Salary_${monthLabel.replace(' ', '_')}.xlsx`);
    } catch (e) { console.error(e); }
    setLoading(false);
  };

  const exportLeaves = async () => {
    setLoading(true);
    try {
      const { data: leaves } = await supabase.from('leave_requests').select('*, profiles(full_name, employee_id, branch)').order('created_at', { ascending: false });
      const rows = leaves?.map(l => ({
        'EMP ID': (l.profiles as any)?.employee_id,
        'Name': (l.profiles as any)?.full_name,
        'Branch': (l.profiles as any)?.branch,
        'Type': l.leave_type,
        'Start': l.start_date,
        'End': l.end_date,
        'Duration': l.is_half_day ? '0.5' : 'Full Day',
        'Status': l.status,
        'Reason': l.reason
      })) || [];
      const ws = XLSX.utils.json_to_sheet(rows);
      const wb = XLSX.utils.book_new();
      XLSX.utils.book_append_sheet(wb, ws, "Leave_Requests");
      XLSX.writeFile(wb, `Leave_Report_${monthLabel.replace(' ', '_')}.xlsx`);
    } catch (e) { console.error(e); }
    setLoading(false);
  };

  const exportFieldVisits = async () => {
    setLoading(true);
    try {
      const startDate = new Date(exportYear, exportMonth, 1).toISOString();
      const endDate = new Date(exportYear, exportMonth + 1, 0, 23, 59, 59).toISOString();
      const { data: visits } = await supabase.from('field_visits').select('*, profiles(full_name, employee_id, petrol_allowance_rate)').gte('start_time', startDate).lte('start_time', endDate);
      const { data: logs } = await supabase.from('field_visit_logs').select('*');
      // Photo links in the sheet open for 7 days (the photos are private).
      const photoLinks = await getSignedUrls((logs || []).map(l => l.selfie_url), 7 * 24 * 60 * 60);
      
      const rows = visits?.map(v => {
        const vLogs = logs?.filter(l => l.visit_id === v.id) || [];
        const hasReport = vLogs.some(l => l.action !== 'Auto' || l.selfie_url);
        const rate = (v.profiles as any)?.petrol_allowance_rate || 3.75;
        const allowance = hasReport ? (v.total_km * rate) : 0;

        return {
          'Date': v.date,
          'EMP ID': (v.profiles as any)?.employee_id,
          'Name': (v.profiles as any)?.full_name,
          'Start': new Date(v.start_time).toLocaleTimeString(),
          'End': v.end_time ? new Date(v.end_time).toLocaleTimeString() : 'Running',
          'KM Traveled': v.total_km,
          'Allowance Rate': rate,
          'Visit Allowance': allowance.toFixed(2),
          'Status': v.status,
          'Has Report': hasReport ? 'Yes' : 'No',
          'Checkpoints': vLogs.filter(l => l.action !== 'Auto').length,
          'Photos': vLogs.filter(l => l.selfie_url).map(l => photoLinks.get(l.selfie_url) || l.selfie_url).join(', ')
        };
      }) || [];
      
      const ws = XLSX.utils.json_to_sheet(rows);
      const wb = XLSX.utils.book_new();
      XLSX.utils.book_append_sheet(wb, ws, "Detailed_Field_Visits");
      XLSX.writeFile(wb, `Field_Visit_Detailed_Report_${monthLabel.replace(' ', '_')}.xlsx`);
    } catch (e) { console.error(e); }
    setLoading(false);
  };

  const exportLoanLedger = async () => {
    setLoading(true);
    try {
      const { data: loans } = await supabase.from('loans').select('*, profiles(full_name, employee_id)').order('transaction_date', { ascending: false });
      const rows = loans?.map(l => ({
        'Date': new Date(l.transaction_date).toLocaleDateString(),
        'EMP ID': (l.profiles as any)?.employee_id,
        'Name': (l.profiles as any)?.full_name,
        'Transaction Type': l.type,
        'Amount': l.loan_amount,
        'Remaining Balance': l.remaining_balance
      })) || [];
      const ws = XLSX.utils.json_to_sheet(rows);
      const wb = XLSX.utils.book_new();
      XLSX.utils.book_append_sheet(wb, ws, "Loan_Ledger");
      XLSX.writeFile(wb, `Loan_Ledger_Report.xlsx`);
    } catch (e) { console.error(e); }
    setLoading(false);
  };

  const handleLock = async () => {
    if (!window.confirm(`Are you sure you want to lock payroll for ${monthLabel}? This will prevent all attendance and leave edits for this period.`)) return;
    setLocking(true);
    // Lock in payroll_lockdown
    const { error } = await supabase.from('payroll_lockdown').upsert({ month_year: monthKey });
    // Ensure payroll_runs is also locked for db triggers
    await supabase.from('payroll_runs').update({ is_locked: true }).eq('month_year', monthKey);
    
    if (!error) setIsLocked(true);
    setLocking(false);
  };

  return (
    <div className="p-12 max-w-5xl mx-auto space-y-6">
      <div className="flex justify-between items-start">
        <div>
          <h2 className="text-2xl font-black tracking-tight text-slate-900">Export Centre</h2>
          <p className="text-slate-500 font-medium text-sm mt-1">Generate comprehensive payroll, attendance, and activity reports.</p>
        </div>
        <div className="flex items-center space-x-4">
          {!isLocked && (
            <button onClick={handleLock} disabled={locking} className="px-4 py-2 bg-slate-100 hover:bg-slate-200 text-slate-600 text-xs font-black uppercase tracking-widest rounded-xl transition flex items-center space-x-2">
              {locking ? <Loader2 className="w-3 h-3 animate-spin" /> : <Download className="w-3 h-3 rotate-180" />}
              <span>Finalize & Lock</span>
            </button>
          )}
          <div className="flex items-center space-x-3 bg-slate-50 p-2 rounded-2xl border border-slate-200">
            <button onClick={() => shiftMonth(-1)} className="p-2 hover:bg-slate-200 rounded-xl transition text-slate-600"><ChevronLeft className="w-5 h-5" /></button>
            <span className="px-4 font-bold text-slate-700 min-w-[130px] text-center">{monthLabel}</span>
            <button onClick={() => shiftMonth(1)} className="p-2 hover:bg-slate-200 rounded-xl transition text-slate-600"><ChevronRight className="w-5 h-5" /></button>
          </div>
        </div>
      </div>

      <div className="grid grid-cols-1 md:grid-cols-2 gap-6">
        <div className="bg-white rounded-3xl p-6 shadow-xl border border-slate-100 flex flex-col justify-between">
          <div>
            <h3 className="text-lg font-bold text-slate-800 flex items-center space-x-2">
              <FileSpreadsheet className="w-5 h-5 text-emerald-500" />
              <span>Attendance Matrix</span>
            </h3>
            <p className="text-slate-500 text-xs mt-1">Exact punch states (P/HD/L/A) for each calendar day.</p>
          </div>
          <button disabled={loading} onClick={exportAttendance} className="mt-4 px-4 py-3 bg-slate-100 hover:bg-slate-200 text-slate-700 font-bold rounded-xl flex items-center justify-center space-x-2 transition"><Download className="w-4 h-4" /><span>Download Matrix</span></button>
        </div>

        <div className="bg-white rounded-3xl p-6 shadow-xl border border-slate-100 flex flex-col justify-between">
          <div>
            <h3 className="text-lg font-bold text-slate-800 flex items-center space-x-2">
              <FileSpreadsheet className="w-5 h-5 text-brand-500" />
              <span>Salary Register</span>
            </h3>
            <p className="text-slate-500 text-xs mt-1">Includes Base, OT, Field KM, Petrol Allowance, and Deductions.</p>
          </div>
          <button disabled={loading} onClick={exportSalary} className="mt-4 px-4 py-3 bg-brand-500 text-white font-bold rounded-xl flex items-center justify-center space-x-2 hover:bg-brand-600 transition"><Download className="w-4 h-4" /><span>Generate Register</span></button>
        </div>

        <div className="bg-white rounded-3xl p-6 shadow-xl border border-slate-100 flex flex-col justify-between">
          <div>
            <h3 className="text-lg font-bold text-slate-800 flex items-center space-x-2">
              <FileSpreadsheet className="w-5 h-5 text-orange-500" />
              <span>Leave Report</span>
            </h3>
            <p className="text-slate-500 text-xs mt-1">All leave requests, statuses, and remaining balances.</p>
          </div>
          <button disabled={loading} onClick={exportLeaves} className="mt-4 px-4 py-3 bg-slate-100 hover:bg-slate-200 text-slate-700 font-bold rounded-xl flex items-center justify-center space-x-2 transition"><Download className="w-4 h-4" /><span>Export Leaves</span></button>
        </div>

        <div className="bg-white rounded-3xl p-6 shadow-xl border border-slate-100 flex flex-col justify-between">
          <div>
            <h3 className="text-lg font-bold text-slate-800 flex items-center space-x-2">
              <FileSpreadsheet className="w-5 h-5 text-violet-500" />
              <span>Field Visit Detailed Report</span>
            </h3>
            <p className="text-slate-500 text-xs mt-1">Detailed logs, KM traveled, allowance per visit, and photo proofs.</p>
          </div>
          <button disabled={loading} onClick={exportFieldVisits} className="mt-4 px-4 py-3 bg-slate-100 hover:bg-slate-200 text-slate-700 font-bold rounded-xl flex items-center justify-center space-x-2 transition"><Download className="w-4 h-4" /><span>Export Detailed Visits</span></button>
        </div>

        <div className="bg-white rounded-3xl p-6 shadow-xl border border-slate-100 flex flex-col justify-between md:col-span-2">
          <div>
            <h3 className="text-lg font-bold text-slate-800 flex items-center space-x-2">
              <FileSpreadsheet className="w-5 h-5 text-rose-500" />
              <span>Loan Ledger Report</span>
            </h3>
            <p className="text-slate-500 text-xs mt-1">Full transaction history of disbursements, credits, and balances.</p>
          </div>
          <button disabled={loading} onClick={exportLoanLedger} className="mt-4 px-4 py-3 bg-slate-100 hover:bg-slate-200 text-slate-700 font-bold rounded-xl flex items-center justify-center space-x-2 transition"><Download className="w-4 h-4" /><span>Export Loan Ledger</span></button>
        </div>
      </div>
    </div>
  );
}
