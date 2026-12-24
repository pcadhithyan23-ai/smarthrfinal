import { Buffer } from 'node:buffer';
import nodemailer from 'npm:nodemailer@6.10.1';
import { createClient, type SupabaseClient } from 'npm:@supabase/supabase-js@2';
import { PDFDocument, StandardFonts, rgb } from 'npm:pdf-lib@1.17.1';

const cors = {'Access-Control-Allow-Origin':'*','Access-Control-Allow-Headers':'authorization, x-client-info, apikey, content-type'};
const reply = (body: unknown, status=200) => new Response(JSON.stringify(body), {status, headers:{...cors,'Content-Type':'application/json'}});
const esc = (v: unknown) => String(v ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]!));
const money = (v: unknown) => 'INR '+Number(v??0).toFixed(2);
const rupees = (v: unknown) => '₹'+Number(v??0).toLocaleString('en-IN',{minimumFractionDigits:2,maximumFractionDigits:2});
function monthLabel(v: unknown) {
 const s=String(v??''); const m=/^(\d{4})-(\d{2})(?:-\d{2})?$/.exec(s);
 if(m && Number(m[2])>=1 && Number(m[2])<=12) return new Intl.DateTimeFormat('en-GB',{month:'long',year:'numeric',timeZone:'UTC'}).format(new Date(Date.UTC(Number(m[1]),Number(m[2])-1,1)));
 return s;
}
interface PayslipBreakup {
 fixedBasic: number | null;
 fixedHra: number;
 fixedAllowances: number;
 lopAmount: number;
 lopDays: number | null;
 dailyRate: number | null;
 payableDays: number | null;
}

const numVal = (v: unknown): number => {
 const n = Number(v ?? 0);
 return Number.isFinite(n) ? n : 0;
};

function buildEarningsRows(item: Record<string,unknown>): [string, number][] {
 const basic = numVal(item.basic);
 const hra = numVal(item.hra);
 const allowances = numVal(item.allowances);
 const bonus = numVal(item.bonus);
 const incentive = numVal(item.incentive);
 const arrears = numVal(item.arrears);
 const ot = numVal(item.overtime_pay);
 const gross = numVal(item.gross);
 const sum = basic + hra + allowances + bonus + incentive + arrears + ot;
 const rows: [string, number][] = [
  ['Earned Basic', basic],
  ['HRA', hra],
  ['Allowances', allowances],
  ['Bonus', bonus],
  ['Incentive', incentive],
  ['Arrears', arrears],
  ['Overtime Pay', ot],
 ];
 if (gross - sum > 0.009) rows.push(['Other Earnings', gross - sum]);
 return rows;
}

function buildDeductionRows(item: Record<string,unknown>): [string, number][] {
 const pf = numVal(item.pf_deduction);
 const esi = numVal(item.esi_deduction);
 const pt = numVal(item.pt_deduction);
 const tds = numVal(item.tds_deduction);
 const adv = numVal(item.advance_deduction);
 const loan = numVal(item.loan_deduction);
 const other = numVal(item.other_deduction);
 const total = numVal(item.deductions);
 const sum = pf + esi + pt + tds + adv + loan + other;
 const rows: [string, number][] = [
  ['PF (Employee)', pf],
  ['ESI (Employee)', esi],
  ['Professional Tax', pt],
  ['TDS / Income Tax', tds],
  ['Advance Recovery', adv],
  ['Loan Recovery', loan],
  ['Other Deductions', other],
 ];
 if (total - sum > 0.009) rows.push(['Additional Adjustments', total - sum]);
 return rows;
}

// deno-lint-ignore no-explicit-any
async function loadPayslipBreakup(db: SupabaseClient<any>, payMonth: string, item: Record<string,unknown>): Promise<PayslipBreakup> {
 const empId = String(item.employee_id ?? '');
 const [structRes, verRes, dailyRes, lopRes] = await Promise.all([
  db.from('salary_structures').select('basic,hra,allowances').eq('employee_id', empId).maybeSingle().then(r => r.data, () => null),
  db.from('salary_structure_versions').select('effective_from,basic,hra,allowances').eq('employee_id', empId).order('effective_from', {ascending:true}).then(r => r.data, () => null),
  db.from('employee_daily_wage').select('daily_rate').eq('employee_id', empId).maybeSingle().then(r => r.data, () => null),
  db.rpc('payroll_paid_day_preview', {p_month: payMonth}).then(r => r.data, () => null),
 ]);
 const mMatch = /^(\d{4})-(\d{2})/.exec(String(payMonth ?? ''));
 const dailyRate = dailyRes && numVal((dailyRes as Record<string, unknown>).daily_rate) > 0
  ? numVal((dailyRes as Record<string, unknown>).daily_rate)
  : null;
 let payableDays: number | null = null;
 let lopDays: number | null = null;
 if (mMatch && Array.isArray(lopRes)) {
  const calDays = new Date(Date.UTC(Number(mMatch[1]), Number(mMatch[2]), 0)).getUTCDate();
  const row = (lopRes as Record<string, unknown>[]).find(r => String(r.employee_id ?? '') === empId);
  if (row && row.payable_days != null && Number.isFinite(Number(row.payable_days))) {
   payableDays = Number(row.payable_days);
   if (dailyRate === null && item.attendance_prorated === true) {
    lopDays = Math.max(0, Math.min(31, calDays - payableDays));
   }
  }
 }
 if (dailyRate !== null) {
  return { fixedBasic: null, fixedHra: 0, fixedAllowances: 0, lopAmount: 0, lopDays: null, dailyRate, payableDays };
 }
 let fixedBasic: number | null = null, fixedHra = 0, fixedAllowances = 0;
 if (mMatch && Array.isArray(verRes) && verRes.length > 0) {
  const yr = Number(mMatch[1]), mo = Number(mMatch[2]);
  const monthStart = Date.UTC(yr, mo - 1, 1);
  const monthEnd = Date.UTC(yr, mo, 0);
  let sumB = 0, sumH = 0, sumA = 0, totalDays = 0;
  for (let i = 0; i < verRes.length; i++) {
   const v = verRes[i] as Record<string, unknown>;
   const eff = Date.parse(String(v.effective_from ?? '').slice(0, 10) + 'T00:00:00Z');
   if (!Number.isFinite(eff)) continue;
   let endMs = monthEnd;
   if (i + 1 < verRes.length) {
    const nextEff = Date.parse(String((verRes[i + 1] as Record<string, unknown>).effective_from ?? '').slice(0, 10) + 'T00:00:00Z');
    if (Number.isFinite(nextEff)) endMs = nextEff - 86400000;
   }
   const fromMs = Math.max(eff, monthStart);
   const toMs = Math.min(endMs, monthEnd);
   if (toMs >= fromMs) {
    const days = Math.round((toMs - fromMs) / 86400000) + 1;
    sumB += numVal(v.basic) * days;
    sumH += numVal(v.hra) * days;
    sumA += numVal(v.allowances) * days;
    totalDays += days;
   }
  }
  if (totalDays > 0) {
   fixedBasic = sumB / totalDays;
   fixedHra = sumH / totalDays;
   fixedAllowances = sumA / totalDays;
  }
 }
 if (fixedBasic === null && structRes) {
  const s = structRes as Record<string, unknown>;
  fixedBasic = numVal(s.basic);
  fixedHra = numVal(s.hra);
  fixedAllowances = numVal(s.allowances);
 }
 const hasStructure = fixedBasic !== null;
 const resolvedBasic = fixedBasic ?? numVal(item.basic);
 const resolvedHra = hasStructure ? fixedHra : numVal(item.hra);
 const resolvedAllowances = hasStructure ? fixedAllowances : numVal(item.allowances);
 let lopAmount = 0;
 if (hasStructure && item.attendance_prorated === true) {
  const fixedTotal = resolvedBasic + resolvedHra + resolvedAllowances;
  const earnedTotal = numVal(item.basic) + numVal(item.hra) + numVal(item.allowances);
  const diff = fixedTotal - earnedTotal;
  if (diff > 0.009) lopAmount = Math.round(diff * 100) / 100;
 }
 return { fixedBasic: resolvedBasic, fixedHra: resolvedHra, fixedAllowances: resolvedAllowances, lopAmount, lopDays, dailyRate: null, payableDays };
}

function emailHtml(name: string, month: string, item: Record<string,unknown>, breakup: PayslipBreakup) {
 const n=esc(name), m=esc(month), net=esc(rupees(item.net)), gross=esc(rupees(item.gross)), deductions=esc(rupees(item.deductions));
 const earningsRows = buildEarningsRows(item).map(([label, val]) => `<tr><td style="padding:4px 0;color:#627792">${esc(label)}</td><td style="padding:4px 0" align="right">${esc(rupees(val))}</td></tr>`).join('');
 const deductionRows = buildDeductionRows(item).map(([label, val]) => `<tr><td style="padding:4px 0;color:#627792">${esc(label)}</td><td style="padding:4px 0" align="right">${esc(rupees(val))}</td></tr>`).join('');
 const attendedInfo = `${esc(item.attended_days ?? '—')} / ${esc(item.expected_work_days ?? '—')}` + (breakup.lopDays !== null ? ` &bull; LOP days: ${esc(breakup.lopDays)}` : '');
 const fixedStrip = breakup.dailyRate !== null
  ? `<div style="margin-top:10px;padding:10px 12px;background:#ffffff;border:1px solid #dce5f0;border-radius:6px;font-size:12px;color:#334e68">Daily Wage Rate: <strong>${esc(rupees(breakup.dailyRate))}/day</strong>${breakup.payableDays !== null ? ` &bull; Payable Present Days: <strong>${esc(breakup.payableDays)}</strong>` : ''}</div>`
  : (breakup.fixedBasic !== null
   ? `<div style="margin-top:10px;padding:10px 12px;background:#ffffff;border:1px solid #dce5f0;border-radius:6px;font-size:12px;color:#334e68">Monthly Basic (Fixed): <strong>${esc(rupees(breakup.fixedBasic))}</strong>${breakup.lopAmount > 0 ? ` &bull; Attendance LOP Cut: <strong style="color:#b42318">- ${esc(rupees(breakup.lopAmount))}</strong>` : ''}</div>`
   : '');
 return `<!doctype html><html><body style="margin:0;background:#e8edf4;font-family:Arial,sans-serif;color:#142d4e"><table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="background:#e8edf4"><tr><td align="center" style="padding:20px 10px"><table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="max-width:600px;background:#ffffff;border-radius:12px;overflow:hidden"><tr><td style="background:#0a1f3d;padding:28px;color:#ffffff"><table role="presentation" width="100%"><tr><td><div style="font-size:30px;font-weight:bold">Smart<span style="color:#53acff">Hr</span></div><div style="font-size:10px;letter-spacing:1px;color:#b3c5dc">ATTENDANCE &amp; PAYROLL</div></td><td align="right" style="font-size:11px;color:#d9e6f6">PAYROLL</td></tr></table><div style="border-top:2px solid #c9a86a;margin:22px 0"></div><div style="font-size:11px;letter-spacing:1px;color:#b3c5dc">${m.toUpperCase()} &bull; PAYROLL NOTIFICATION</div><h1 style="font-size:28px;line-height:1.2;margin:12px 0;color:#ffffff">Your salary has been credited.</h1><p style="font-size:14px;color:#c4d3e7;margin:0">A little appreciation for your hard work.</p></td></tr><tr><td style="padding:26px"><table role="presentation" width="100%"><tr><td><div style="font-size:11px;color:#627792">EMPLOYEE</div><div style="font-size:20px;font-weight:bold;margin:5px 0">${n}</div><div style="font-size:13px;color:#627792">Payroll period: ${m} &bull; Attended: ${attendedInfo}</div></td><td align="right"><span style="background:#e9f6ee;color:#16844a;padding:8px 12px;border-radius:6px;font-size:12px;font-weight:bold">PAID</span></td></tr></table><table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="margin-top:22px;background:#f4f7fb;border:1px solid #dce5f0;border-radius:10px"><tr><td style="padding:20px"><div style="font-size:11px;color:#627792;letter-spacing:1px">NET SALARY CREDITED</div><div style="font-size:34px;font-weight:bold;color:#0a1f3d;margin:8px 0">${net}</div><div style="font-size:12px;color:#16844a">Payment confirmed by payroll administrator</div>${fixedStrip}<table role="presentation" width="100%" style="border-top:1px solid #dce5f0;margin-top:14px;padding-top:10px;font-size:13px"><tr><td colspan="2" style="padding:6px 0 4px;font-size:11px;font-weight:bold;letter-spacing:0.8px;color:#0a1f3d">EARNINGS BREAKDOWN</td></tr>${earningsRows}<tr style="border-top:1px solid #dce5f0"><td style="padding:7px 0;font-weight:bold;color:#0a1f3d">Gross earnings</td><td style="padding:7px 0;font-weight:bold;color:#0a1f3d" align="right">${gross}</td></tr><tr><td colspan="2" style="padding:12px 0 4px;font-size:11px;font-weight:bold;letter-spacing:0.8px;color:#0a1f3d">DEDUCTIONS BREAKDOWN</td></tr>${deductionRows}<tr style="border-top:1px solid #dce5f0"><td style="padding:7px 0;font-weight:bold;color:#b42318">Total deductions</td><td style="padding:7px 0;font-weight:bold;color:#b42318" align="right">${deductions}</td></tr></table></td></tr></table><p style="font-size:16px;font-weight:bold;margin-top:24px">Dear ${n},</p><p style="font-size:14px;line-height:1.7;color:#52647b">Your salary payment for ${m} has been processed and confirmed by our payroll department. Please find your detailed salary statement attached to this email for your records.</p><table role="presentation" width="100%" style="border:1px solid #dce5f0;border-radius:8px;margin:22px 0"><tr><td style="padding:15px"><strong>Monthly Payslip</strong><br><span style="font-size:12px;color:#627792">${m} &bull; Detailed PDF document attached</span></td><td align="right" style="padding:15px;color:#c93838;font-weight:bold">PDF</td></tr></table><div style="background:#0a1f3d;color:#ffffff;padding:16px;border-radius:8px"><strong style="font-size:14px;color:#e2c48b">Private &amp; Confidential</strong><p style="font-size:12px;line-height:1.6;color:#b3c5dc;margin:8px 0 0">This salary statement is intended exclusively for the addressed employee. Please keep it confidential.</p></div><p style="font-size:14px;line-height:1.7;margin-top:24px">Warm regards,<br><strong>Human Resources &amp; Payroll</strong><br>SmartHr</p></td></tr><tr><td align="center" style="background:#f4f7fb;padding:20px;font-size:12px;color:#627792"><strong style="color:#142d4e">SmartHr</strong><br>Powered by Vizmart Apps<br><br>This is an automated payroll notification.<br>&copy; ${new Date().getFullYear()} SmartHr. All Rights Reserved.</td></tr></table></td></tr></table></body></html>`;
}
async function payslip(name:string, code:string, month:string, item:Record<string,unknown>, breakup:PayslipBreakup) {
 const pdf=await PDFDocument.create(); const page=pdf.addPage([595,842]);
 const font=await pdf.embedFont(StandardFonts.Helvetica), bold=await pdf.embedFont(StandardFonts.HelveticaBold);
 const navy=rgb(.039,.122,.239), gold=rgb(.788,.659,.416), muted=rgb(.35,.43,.53), pale=rgb(.95,.97,.99), white=rgb(1,1,1), green=rgb(.08,.45,.24), border=rgb(.86,.90,.95);
 const safe=(v:unknown)=>String(v??'').replace(/[^\x20-\x7E]/g,'?');
 const text=(v:unknown,x:number,y:number,size=10,strong=false,color=navy,max=500)=>{let s=safe(v);const f=strong?bold:font;while(s.length&&f.widthOfTextAtSize(s,size)>max)s=s.slice(0,-1);page.drawText(s,{x,y,size,font:f,color});};
 const right=(v:unknown,x:number,y:number,size=10,strong=false,color=navy)=>{const s=safe(v);text(s,x-(strong?bold:font).widthOfTextAtSize(s,size),y,size,strong,color);};
 const rect=(x:number,y:number,width:number,height:number,color:ReturnType<typeof rgb>)=>page.drawRectangle({x,y,width,height,color});
 rect(0,722,595,120,navy);rect(36,758,523,2,gold);
 text('SmartHr',36,796,26,true,white);text('ATTENDANCE & PAYROLL',36,779,9,false,white);right('PRIVATE & CONFIDENTIAL',559,798,9,false,white);
 text('SALARY PAYSLIP',36,736,16,true,white);right(month,559,736,12,false,white);
 rect(36,608,523,92,pale);
 text('EMPLOYEE',48,684,8.5,true,muted);text(name,48,665,14,true,navy,245);text('Employee ID: '+code,48,647,9.5,false,muted,245);
 text(`Attended: ${item.attended_days ?? '-'} / ${item.expected_work_days ?? '-'}` + (breakup.lopDays !== null ? `  |  LOP Days: ${breakup.lopDays}` : ''),48,625,9,false,navy,250);
 text('PAYROLL PERIOD',325,684,8.5,true,muted);text(month,325,665,13,true,navy,220);text('Payment confirmed (Paid)',325,647,9.5,true,green);
 text(`Approved OT: ${item.approved_overtime_minutes ?? 0} min`,325,625,9,false,navy,220);
 let tableTop = 588;
 if (breakup.dailyRate !== null) {
  rect(36,568,523,26,pale);
  const dwLine = `Daily Wage Rate: ${money(breakup.dailyRate)}/day`
   + (breakup.payableDays !== null ? `  |  Payable Present Days: ${breakup.payableDays}` : '');
  text(dwLine,46,577,8.5,false,navy,505);
  tableTop = 554;
 } else if (breakup.fixedBasic !== null) {
  rect(36,568,523,26,pale);
  const fixedLine = `Monthly Basic (Fixed): ${money(breakup.fixedBasic)}`
   + (breakup.fixedHra > 0 ? `  |  Fixed HRA: ${money(breakup.fixedHra)}` : '')
   + (breakup.fixedAllowances > 0 ? `  |  Fixed Allow: ${money(breakup.fixedAllowances)}` : '')
   + (breakup.lopAmount > 0 ? `  |  LOP Cut: - ${money(breakup.lopAmount)}` : '');
  text(fixedLine,46,577,8.5,false,navy,505);
  tableTop = 554;
 }
 const earningsRows: [string, unknown, boolean][] = [
  ...buildEarningsRows(item).map(([l, v]): [string, unknown, boolean] => [l, v, false]),
  ['Gross Earnings', item.gross, true],
 ];
 const deductionRows: [string, unknown, boolean][] = [
  ...buildDeductionRows(item).map(([l, v]): [string, unknown, boolean] => [l, v, false]),
  ['Total Deductions', item.deductions, true],
 ];
 const rowH = 22;
 const drawTable = (x:number,w:number,title:string,rows:[string,unknown,boolean][])=>{
  rect(x,tableTop-24,w,24,navy);text(title,x+10,tableTop-16,10.5,true,white);
  let y = tableTop - 24 - rowH;
  rows.forEach(([label,value,isTotal],i)=>{
   rect(x,y,w,rowH,isTotal ? pale : (i%2===0 ? pale : white));
   if (isTotal) page.drawRectangle({x,y:y+rowH-1,width:w,height:1,color:border});
   text(label,x+10,y+7,9.5,isTotal,navy,w-105);
   right(money(value),x+w-10,y+7,9.5,isTotal,navy);
   y -= rowH;
  });
 };
 drawTable(36,255,'EARNINGS',earningsRows);
 drawTable(304,255,'DEDUCTIONS',deductionRows);
 const maxRows = Math.max(earningsRows.length, deductionRows.length);
 const tableBottom = tableTop - 24 - maxRows * rowH;
 const bandY = tableBottom - 62;
 rect(36,bandY,523,46,navy);
 text('NET SALARY CREDITED',49,bandY+19,12,true,white);
 right(money(item.net),546,bandY+17,18,true,white);
 let noteY = bandY - 20;
 if (breakup.lopAmount > 0) {
  text(`Attendance LOP Cut (${money(breakup.lopAmount)}) is already prorated from monthly fixed salary into Earned Earnings.`,36,noteY,8.5,false,muted,520);
  noteY -= 14;
 }
 text('Payment confirmed by administrator. This statement is not proof of bank transfer.',36,noteY,8.5,false,muted,520);
 rect(36,96,523,50,pale);text('PRIVATE & CONFIDENTIAL',48,128,10,true);text('This statement is intended only for the addressed employee.',48,111,9,false,muted);
 rect(36,74,523,1,gold);text('SmartHr | Powered by Vizmart Apps',36,56,9.5,true);right('Page 1 of 1',559,56,9,false,muted);text('Generated electronically by SmartHr Payroll.',36,41,8.5,false,muted);
 return await pdf.save();
}

Deno.serve(async req => {
 if(req.method==='OPTIONS') return new Response('ok',{headers:cors});
 if(req.method!=='POST') return reply({message:'Request not supported.'},405);
 try {
 const db=createClient(Deno.env.get('SUPABASE_URL')!,Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
 const token=req.headers.get('Authorization')?.replace(/^Bearer /,'');
 if(!token) return reply({message:'Please sign in again.'},401);
 const {data:{user},error:authError}=await db.auth.getUser(token);
 if(authError||!user) return reply({message:'Please sign in again.'},401);
 const {data:actor}=await db.from('profiles').select('role,status').eq('id',user.id).single();
 if(actor?.role!=='super_admin'||actor.status!=='active') return reply({message:'Permission denied.'},403);
 const {run_id,item_id,confirmed_paid,mode}=await req.json();
 const {data:run,error:re}=await db.from('payroll_runs').select('id,pay_month,status').eq('id',run_id).single();
 if(re||run?.status!=='approved') return reply({message:'Approve payroll first.'},400);
 if(mode==='list') {
 const rows=[]; for(let offset=0;;offset+=500){const {data,error}=await db.from('payroll_items').select('*').eq('run_id',run_id).order('id').range(offset,offset+499); if(error||!data) throw error ?? new Error('Failed to load payroll items'); rows.push(...data); if(data.length<500) break;}
 const empIds=[...new Set(rows.map((r)=>r.employee_id).filter(Boolean))];
 const itemIds=[...new Set(rows.map((r)=>r.id).filter(Boolean))];
 const chunk=<T>(arr:T[],size:number)=>{const out:T[][]=[];for(let i=0;i<arr.length;i+=size)out.push(arr.slice(i,i+size));return out;};
 const profilesMap=new Map<string,{full_name?:string;status?:string}>();
 const recordsMap=new Map<string,{employee_code?:string}>();
 const paidSet=new Set<string>();
 const deliveryMap=new Map<string,{status?:string}>();
 const userMap=new Map<string,{email?:string;email_confirmed_at?:string|null}>();
 await Promise.all([
  ...chunk(empIds,100).map(async (ids)=>{
   const [pr,rr]=await Promise.all([
    db.from('profiles').select('id,full_name,status').in('id',ids),
    db.from('employee_records').select('user_id,employee_code').in('user_id',ids),
   ]);
   for(const p of pr.data??[]) profilesMap.set(String(p.id),p);
   for(const rec of rr.data??[]) recordsMap.set(String(rec.user_id),rec);
  }),
  ...chunk(itemIds,100).map(async (ids)=>{
   const [pm,dl]=await Promise.all([
    db.from('payroll_payment_confirmations').select('item_id').in('item_id',ids),
    db.from('salary_email_delivery').select('item_id,status').in('item_id',ids),
   ]);
   if(pm.error) throw pm.error;
   for(const pay of pm.data??[]) paidSet.add(String(pay.item_id));
   for(const d of dl.data??[]) deliveryMap.set(String(d.item_id),d);
  }),
 ]);
 for(const ids of chunk(empIds,10)){
  const fetched=await Promise.all(ids.map((eid)=>db.auth.admin.getUserById(String(eid))));
  ids.forEach((eid,i)=>{if(fetched[i]?.data?.user) userMap.set(String(eid),fetched[i].data.user!);});
 }
 const result=rows.map((r)=>{
  const eid=String(r.employee_id), iid=String(r.id);
  const p=profilesMap.get(eid), rec=recordsMap.get(eid), recipient=userMap.get(eid), l=deliveryMap.get(iid);
  const paid=paidSet.has(iid);
  return {...r,name:p?.full_name||'Employee',employee_code:rec?.employee_code,email:recipient?.email_confirmed_at?recipient.email:null,status:l?.status||'pending',paid,eligible:paid&&p?.status==='active'&&Number(r.net)>0&&!!recipient?.email_confirmed_at};
 });
 return reply({items:result,configured:!!(Deno.env.get('GMAIL_USER')&&Deno.env.get('GMAIL_APP_PASSWORD'))});
 }
 if(confirmed_paid!==true) return reply({message:'Confirm salary payment first.'},400);
 const key=Deno.env.get('GMAIL_APP_PASSWORD'), from=Deno.env.get('GMAIL_USER');
 if(!key||!from) return reply({message:'Email service is not configured.'},503);
 const {data:item,error:ie}=await db.from('payroll_items').select('*').eq('id',item_id).eq('run_id',run_id).single();
 if(ie||!item||Number(item.net)<=0) return reply({message:'Salary record is not eligible.'},400);
 const {data:payment,error:paymentError}=await db.from('payroll_payment_confirmations').select('item_id').eq('item_id',item.id).maybeSingle();
 if(paymentError||!payment) return reply({message:'Record completed bank payment first.'},400);
 const {data:p}=await db.from('profiles').select('full_name,status').eq('id',item.employee_id).single();
 const {data:{user:recipient}}=await db.auth.admin.getUserById(item.employee_id);
 if(p?.status!=='active'||!recipient?.email||!recipient.email_confirmed_at) return reply({message:'Employee email is not verified.'},400);
 const {data:record}=await db.from('employee_records').select('employee_code').eq('user_id',item.employee_id).maybeSingle();
 const {data:old}=await db.from('salary_email_delivery').select('status,updated_at').eq('item_id',item.id).maybeSingle();
 if(old?.status==='sent') return reply({status:'sent'});
 const staleSending = old?.status==='sending' && old.updated_at && (Date.now() - Date.parse(String(old.updated_at)) > 5 * 60 * 1000);
 if(old?.status==='sending' && !staleSending) return reply({status:'sending'});
 const month=monthLabel(run.pay_month), name=p.full_name||'Employee', code=record?.employee_code||'Not assigned';
 const breakup=await loadPayslipBreakup(db, String(run.pay_month), item);
 const bytes=await payslip(name,code,month,item,breakup);
 const claim=old?.status==='failed'
  ? await db.from('salary_email_delivery').update({status:'sending',updated_at:new Date().toISOString()}).eq('item_id',item.id).eq('status','failed').select('item_id')
  : (staleSending
   ? await db.from('salary_email_delivery').update({status:'sending',updated_at:new Date().toISOString()}).eq('item_id',item.id).eq('status','sending').eq('updated_at',old.updated_at).select('item_id')
   : await db.from('salary_email_delivery').insert({item_id:item.id,status:'sending'}).select('item_id'));
 if(claim.error||!claim.data?.length) return reply({status:'sending'});
 const transporter=nodemailer.createTransport({host:'smtp.gmail.com',port:465,secure:true,auth:{user:from,pass:key.replace(/\s/g,'')},connectionTimeout:15000,greetingTimeout:15000,socketTimeout:20000});
 let result;
 try {
 result=await transporter.sendMail({from:{name:'SmartHr Payroll',address:from},to:recipient.email,subject:`Salary credited - ${month} | SmartHr`,text:`Dear ${name},\nYour salary for ${month} has been confirmed as credited by your administrator.\nEmployee ID: ${code}\nGross salary: ${money(item.gross)}\nTotal deductions: ${money(item.deductions)}\nNet salary: ${money(item.net)}\nYour detailed payslip is attached.\nHR Department | SmartHr`,html:emailHtml(name,month,item,breakup),attachments:[{filename:'SmartHr-payslip.pdf',content:Buffer.from(bytes),contentType:'application/pdf'}]});
 } catch(_e) {
 const {error}=await db.from('salary_email_delivery').update({status:'failed',updated_at:new Date().toISOString()}).eq('item_id',item.id);
 return reply({status:error?'sending':'failed'});
 }
 const {error:saveError}=await db.from('salary_email_delivery').update({status:'sent',provider_id:result.messageId,updated_at:new Date().toISOString()}).eq('item_id',item.id);
 return reply({status:saveError?'sending':'sent'});
 }catch{ return reply({message:'Unable to complete the request. Please try again.'},500); }
});
