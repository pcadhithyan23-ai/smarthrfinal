import { Buffer } from 'node:buffer';
import nodemailer from 'npm:nodemailer@6.10.1';
import { createClient } from 'npm:@supabase/supabase-js@2';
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
function emailHtml(name: string, month: string, item: Record<string,unknown>) {
 const n=esc(name), m=esc(month), net=esc(rupees(item.net)), gross=esc(rupees(item.gross)), deductions=esc(rupees(item.deductions));
 return `<!doctype html><html><body style="margin:0;background:#e8edf4;font-family:Arial,sans-serif;color:#142d4e"><table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="background:#e8edf4"><tr><td align="center" style="padding:20px 10px"><table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="max-width:600px;background:#ffffff;border-radius:12px;overflow:hidden"><tr><td style="background:#0a1f3d;padding:28px;color:#ffffff"><table role="presentation" width="100%"><tr><td><div style="font-size:30px;font-weight:bold">Smart<span style="color:#53acff">Hr</span></div><div style="font-size:10px;letter-spacing:1px;color:#b3c5dc">ATTENDANCE &amp; PAYROLL</div></td><td align="right" style="font-size:11px;color:#d9e6f6">PAYROLL</td></tr></table><div style="border-top:2px solid #c9a86a;margin:22px 0"></div><div style="font-size:11px;letter-spacing:1px;color:#b3c5dc">${m.toUpperCase()} &bull; PAYROLL NOTIFICATION</div><h1 style="font-size:28px;line-height:1.2;margin:12px 0;color:#ffffff">Your salary has been credited.</h1><p style="font-size:14px;color:#c4d3e7;margin:0">A little appreciation for your hard work.</p></td></tr><tr><td style="padding:26px"><table role="presentation" width="100%"><tr><td><div style="font-size:11px;color:#627792">EMPLOYEE</div><div style="font-size:20px;font-weight:bold;margin:5px 0">${n}</div><div style="font-size:13px;color:#627792">Payroll period: ${m}</div></td><td align="right"><span style="background:#e9f6ee;color:#16844a;padding:8px 12px;border-radius:6px;font-size:12px;font-weight:bold">PAID</span></td></tr></table><table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="margin-top:22px;background:#f4f7fb;border:1px solid #dce5f0;border-radius:10px"><tr><td style="padding:20px"><div style="font-size:11px;color:#627792;letter-spacing:1px">NET SALARY CREDITED</div><div style="font-size:34px;font-weight:bold;color:#0a1f3d;margin:8px 0">${net}</div><div style="font-size:12px;color:#16844a">Payment confirmed by payroll administrator</div><table role="presentation" width="100%" style="border-top:1px solid #dce5f0;margin-top:16px;padding-top:12px;font-size:14px"><tr><td style="padding:5px 0;color:#627792">Gross earnings</td><td align="right">${gross}</td></tr><tr><td style="padding:5px 0;color:#627792">Total deductions</td><td align="right">${deductions}</td></tr></table></td></tr></table><p style="font-size:16px;font-weight:bold;margin-top:24px">Dear ${n},</p><p style="font-size:14px;line-height:1.7;color:#52647b">Your salary payment for ${m} has been processed and confirmed by our payroll department. Please find your detailed salary statement attached to this email for your records.</p><table role="presentation" width="100%" style="border:1px solid #dce5f0;border-radius:8px;margin:22px 0"><tr><td style="padding:15px"><strong>Monthly Payslip</strong><br><span style="font-size:12px;color:#627792">${m} &bull; PDF document attached</span></td><td align="right" style="padding:15px;color:#c93838;font-weight:bold">PDF</td></tr></table><div style="background:#0a1f3d;color:#ffffff;padding:16px;border-radius:8px"><strong style="font-size:14px;color:#e2c48b">Private &amp; Confidential</strong><p style="font-size:12px;line-height:1.6;color:#b3c5dc;margin:8px 0 0">This salary statement is intended exclusively for the addressed employee. Please keep it confidential.</p></div><p style="font-size:14px;line-height:1.7;margin-top:24px">Warm regards,<br><strong>Human Resources &amp; Payroll</strong><br>SmartHr</p></td></tr><tr><td align="center" style="background:#f4f7fb;padding:20px;font-size:12px;color:#627792"><strong style="color:#142d4e">SmartHr</strong><br>Powered by Vizmart Apps<br><br>This is an automated payroll notification.<br>&copy; ${new Date().getFullYear()} SmartHr. All Rights Reserved.</td></tr></table></td></tr></table></body></html>`;
}
async function payslip(name:string, code:string, month:string, item:Record<string,unknown>) {
 const pdf=await PDFDocument.create(); const page=pdf.addPage([595,842]);
 const font=await pdf.embedFont(StandardFonts.Helvetica), bold=await pdf.embedFont(StandardFonts.HelveticaBold);
 const navy=rgb(.039,.122,.239), gold=rgb(.788,.659,.416), muted=rgb(.35,.43,.53), pale=rgb(.95,.97,.99), white=rgb(1,1,1), green=rgb(.08,.45,.24);
 const safe=(v:unknown)=>String(v??'').replace(/[^\x20-\x7E]/g,'?');
 const text=(v:unknown,x:number,y:number,size=11,strong=false,color=navy,max=500)=>{let s=safe(v);const f=strong?bold:font;while(s.length&&f.widthOfTextAtSize(s,size)>max)s=s.slice(0,-1);page.drawText(s,{x,y,size,font:f,color});};
 const right=(v:unknown,x:number,y:number,size=11,strong=false,color=navy)=>{const s=safe(v);text(s,x-(strong?bold:font).widthOfTextAtSize(s,size),y,size,strong,color);};
 const rect=(x:number,y:number,width:number,height:number,color:ReturnType<typeof rgb>)=>page.drawRectangle({x,y,width,height,color});
 rect(0,718,595,124,navy);rect(36,758,523,2,gold);
 text('SmartHr',36,795,27,true,white);text('ATTENDANCE & PAYROLL',36,777,9,false,white);right('PRIVATE & CONFIDENTIAL',559,798,9,false,white);
 text('SALARY PAYSLIP',36,735,17,true,white);right(month,559,735,12,false,white);
 rect(36,620,523,76,pale);text('EMPLOYEE',48,679,9,true,muted);text(name,48,657,15,true,navy,245);text('Employee ID: '+code,48,637,10,false,muted,245);
 text('PAYROLL PERIOD',325,679,9,true,muted);text(month,325,657,13,true,navy,220);text('Payment confirmed',325,637,10,true,green);
 const table=(x:number,w:number,title:string,rows:[string,unknown][])=>{rect(x,574,w,28,navy);text(title,x+10,584,11,true,white);let y=550;rows.forEach(([label,value],i)=>{if(i%2===0)rect(x,y-7,w,26,pale);text(label,x+10,y,10,false,navy,w-100);right(money(value),x+w-10,y,10);y-=28;});};
 table(36,255,'EARNINGS',[['Basic',item.basic],['HRA',item.hra],['Allowances',item.allowances],['Bonus',item.bonus],['Overtime',item.overtime_pay],['Gross salary',item.gross]]);
 table(304,255,'DEDUCTIONS',[['Advance recovery',item.advance_deduction],['Loan recovery',item.loan_deduction],['Total deductions',item.deductions]]);
 rect(36,324,523,52,navy);text('NET SALARY CREDITED',49,345,12,true,white);right(money(item.net),546,343,20,true,white);
 text('Payment confirmed by administrator. Not a bank receipt.',36,294,10,false,muted);
 text('Deduction details shown are not necessarily exhaustive; total is from payroll.',36,277,9,false,muted);
 rect(36,108,523,60,pale);text('PRIVATE & CONFIDENTIAL',48,147,11,true);text('This statement is intended only for the addressed employee.',48,129,10,false,muted);
 rect(36,80,523,1,gold);text('SmartHr | Powered by Vizmart Apps',36,61,10,true);right('Page 1 of 1',559,61,9,false,muted);text('Generated electronically by SmartHr Payroll.',36,44,9,false,muted);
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
 const rows=[]; for(let offset=0;;offset+=500){const {data,error}=await db.from('payroll_items').select('*').eq('run_id',run_id).order('id').range(offset,offset+499); if(error) throw error; rows.push(...data); if(data.length<500) break;}
 const result=[]; for(const r of rows){const {data:p}=await db.from('profiles').select('full_name,status').eq('id',r.employee_id).maybeSingle(); const {data:payment,error:paymentError}=await db.from('payroll_payment_confirmations').select('item_id').eq('item_id',r.id).maybeSingle(); if(paymentError) throw paymentError; const {data:l}=await db.from('salary_email_delivery').select('status').eq('item_id',r.id).maybeSingle(); const {data:rec}=await db.from('employee_records').select('employee_code').eq('user_id',r.employee_id).maybeSingle(); const {data:{user:recipient}}=await db.auth.admin.getUserById(r.employee_id); result.push({...r,name:p?.full_name||'Employee',employee_code:rec?.employee_code,email:recipient?.email_confirmed_at?recipient.email:null,status:l?.status||'pending',paid:!!payment,eligible:!!payment&&p?.status==='active'&&Number(r.net)>0&&!!recipient?.email_confirmed_at});} return reply({items:result,configured:!!(Deno.env.get('GMAIL_USER')&&Deno.env.get('GMAIL_APP_PASSWORD'))});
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
 const {data:old}=await db.from('salary_email_delivery').select('status').eq('item_id',item.id).maybeSingle();
 if(old?.status==='sent') return reply({status:'sent'});
 if(old?.status==='sending') return reply({status:'sending'});
 const month=monthLabel(run.pay_month), name=p.full_name||'Employee', code=record?.employee_code||'Not assigned';
 const bytes=await payslip(name,code,month,item);
 const claim=old?.status==='failed'?await db.from('salary_email_delivery').update({status:'sending',updated_at:new Date().toISOString()}).eq('item_id',item.id).eq('status','failed').select('item_id'):await db.from('salary_email_delivery').insert({item_id:item.id,status:'sending'}).select('item_id');
 if(claim.error||!claim.data?.length) return reply({status:'sending'});
 const transporter=nodemailer.createTransport({host:'smtp.gmail.com',port:465,secure:true,auth:{user:from,pass:key.replace(/\s/g,'')},connectionTimeout:15000,greetingTimeout:15000,socketTimeout:20000});
 let result;
 try {
 result=await transporter.sendMail({from:{name:'SmartHr Payroll',address:from},to:recipient.email,subject:`Salary credited - ${month} | SmartHr`,text:`Dear ${name},\nYour salary for ${month} has been confirmed as credited by your administrator.\nEmployee ID: ${code}\nNet salary: ${money(item.net)}\nYour payslip is attached.\nHR Department | SmartHr`,html:emailHtml(name,month,item),attachments:[{filename:'SmartHr-payslip.pdf',content:Buffer.from(bytes),contentType:'application/pdf'}]});
 } catch(e) {
 const err=e as {code?:string,responseCode?:number};
 const definite=err.code==='EAUTH'||(typeof err.responseCode==='number'&&err.responseCode>=400&&err.responseCode<600);
 if(definite){const {error}=await db.from('salary_email_delivery').update({status:'failed',updated_at:new Date().toISOString()}).eq('item_id',item.id);return reply({status:error?'sending':'failed'});}
 return reply({status:'sending'});
 }
 const {error:saveError}=await db.from('salary_email_delivery').update({status:'sent',provider_id:result.messageId,updated_at:new Date().toISOString()}).eq('item_id',item.id);
 return reply({status:saveError?'sending':'sent'});
 }catch{ return reply({message:'Unable to complete the request. Please try again.'},500); }
});
