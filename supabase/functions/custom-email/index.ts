import { Buffer } from 'node:buffer';
import nodemailer from 'npm:nodemailer@6.10.1';
import { createClient } from 'npm:@supabase/supabase-js@2';

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

const reply = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, 'Content-Type': 'application/json' },
  });

const esc = (v: unknown) =>
  String(v ?? '').replace(/[&<>"']/g, (c) => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;',
  }[c]!));

const ALLOWED_EMAIL_MODULES = ['Employees', 'HR Letters', 'Payroll', 'Announcements & Events', 'Reports'];
const HR_DEFAULT_MODULES = new Set([
  'Employees',
  'Organization',
  'Attendance Management',
  'Leave',
  'Comp Off',
  'OT',
  'Timesheets',
  'Holidays',
  'Payroll',
  'Shifts',
  'Reports',
  'HR Letters',
  'Helpdesk',
  'Announcements & Events',
]);

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

interface AttachmentInput {
  filename: string;
  contentType?: string;
  base64: string;
}

interface CustomRecipientInput {
  email: string;
  name?: string;
}

function buildCustomEmailHtml(params: {
  recipientName: string;
  employeeCode?: string;
  subject: string;
  message: string;
  senderName: string;
  attachmentNames: string[];
}): string {
  const greetingName = esc(params.recipientName || 'Team Member');
  const codeLine = params.employeeCode
    ? `<div style="font-size:12px;color:#627792;margin-top:4px">Employee ID: ${esc(params.employeeCode)}</div>`
    : '';
  const bodyHtml = esc(params.message).replace(/\r?\n/g, '<br>');
  const attachmentSection = params.attachmentNames.length > 0
    ? `<div style="margin:18px 0;padding:14px 16px;background:#f4f7fb;border:1px solid #dce5f0;border-radius:10px">
         <div style="font-size:11px;font-weight:bold;letter-spacing:0.7px;color:#627792;margin-bottom:6px">ATTACHED DOCUMENTS (${params.attachmentNames.length})</div>
         ${params.attachmentNames.map((n) => `<div style="font-size:13px;color:#0a1f3d;margin:3px 0">&bull; ${esc(n)}</div>`).join('')}
       </div>`
    : '';

  return `<!doctype html>
<html>
<body style="margin:0;background:#e8edf4;font-family:Arial,sans-serif;color:#142d4e">
  <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="background:#e8edf4">
    <tr>
      <td align="center" style="padding:20px 10px">
        <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="max-width:600px;background:#ffffff;border-radius:12px;overflow:hidden;border:1px solid #d9e2ef">
          <tr>
            <td style="background:#0a1f3d;padding:26px 28px;color:#ffffff">
              <table role="presentation" width="100%">
                <tr>
                  <td>
                    <div style="font-size:28px;font-weight:bold">Smart<span style="color:#53acff">Hr</span></div>
                    <div style="font-size:10px;letter-spacing:1px;color:#b3c5dc">OFFICIAL WORKSPACE COMMUNICATION</div>
                  </td>
                  <td align="right" style="font-size:11px;letter-spacing:0.8px;color:#d9e6f6">NOTICE</td>
                </tr>
              </table>
              <div style="border-top:2px solid #53acff;margin:18px 0"></div>
              <h1 style="font-size:22px;line-height:1.3;margin:0;color:#ffffff">${esc(params.subject)}</h1>
            </td>
          </tr>
          <tr>
            <td style="padding:26px 28px">
              <p style="font-size:15px;font-weight:bold;margin:0 0 4px;color:#0a1f3d">Dear ${greetingName},</p>
              ${codeLine}
              <div style="font-size:14px;line-height:1.7;color:#283e56;margin-top:16px">${bodyHtml}</div>
              ${attachmentSection}
              <p style="font-size:14px;line-height:1.7;margin-top:22px;color:#142d4e">
                Warm regards,<br>
                <strong>${esc(params.senderName || 'SmartHr Administration')}</strong><br>
                SmartHr
              </p>
            </td>
          </tr>
          <tr>
            <td align="center" style="background:#f4f7fb;padding:18px;font-size:12px;color:#627792">
              <strong style="color:#142d4e">SmartHr</strong><br>
              Sent via SmartHr Official Email Center<br>
              &copy; ${new Date().getFullYear()} SmartHr. All Rights Reserved.
            </td>
          </tr>
        </table>
      </td>
    </tr>
  </table>
</body>
</html>`;
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return reply({ message: 'Method not allowed.' }, 405);

  try {
    // deno-lint-ignore no-explicit-any
    const db = createClient<any>(
      Deno.env.get('SUPABASE_URL')!,
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
    );

    const token = req.headers.get('Authorization')?.replace(/^Bearer /i, '').trim();
    if (!token) return reply({ message: 'Please sign in again.' }, 401);

    const { data: { user }, error: authError } = await db.auth.getUser(token);
    if (authError || !user) return reply({ message: 'Please sign in again.' }, 401);

    const { data: actor } = await db
      .from('profiles')
      .select('full_name,role,status')
      .eq('id', user.id)
      .single();

    if (!actor || actor.status !== 'active') {
      return reply({ message: 'Permission denied.' }, 403);
    }

    let authorized = actor.role === 'super_admin';
    if (!authorized && (actor.role === 'hr' || actor.role === 'manager')) {
      const { data: ump } = await db
        .from('user_module_permissions')
        .select('modules')
        .eq('user_id', user.id)
        .maybeSingle();
      if (ump && Array.isArray(ump.modules)) {
        authorized = ALLOWED_EMAIL_MODULES.some((m) => ump.modules.includes(m));
      } else {
        authorized = actor.role === 'hr' && ALLOWED_EMAIL_MODULES.some((m) => HR_DEFAULT_MODULES.has(m));
      }
    }
    if (!authorized) {
      return reply({ message: 'HR or Administrator permission required to send emails.' }, 403);
    }

    const from = Deno.env.get('GMAIL_USER');
    const pass = Deno.env.get('GMAIL_APP_PASSWORD');
    if (!from || !pass) {
      return reply({ message: 'Email service is not configured on the server.' }, 503);
    }

    const body = (await req.json()) as Record<string, unknown>;
    const subject = String(body?.subject ?? '').trim();
    const message = String(body?.message ?? '').trim();
    if (subject.length < 2 || subject.length > 200) {
      return reply({ message: 'Subject must contain 2 to 200 characters.' }, 400);
    }
    if (message.length < 3 || message.length > 20000) {
      return reply({ message: 'Message must contain 3 to 20,000 characters.' }, 400);
    }

    const employeeIds = Array.isArray(body?.employee_ids)
      ? [...new Set((body.employee_ids as unknown[]).map((v) => String(v ?? '').trim()).filter(Boolean))]
      : [];
    const customRecipientsRaw = Array.isArray(body?.custom_recipients)
      ? (body.custom_recipients as CustomRecipientInput[])
      : [];
    const attachmentsRaw = Array.isArray(body?.attachments)
      ? (body.attachments as AttachmentInput[])
      : [];

    if (employeeIds.length === 0 && customRecipientsRaw.length === 0) {
      return reply({ message: 'Select at least one employee or email recipient.' }, 400);
    }
    if (employeeIds.length + customRecipientsRaw.length > 200) {
      return reply({ message: 'Maximum 200 recipients can be emailed per batch.' }, 400);
    }
    if (attachmentsRaw.length > 5) {
      return reply({ message: 'Maximum 5 attachments allowed per email.' }, 400);
    }

    let totalAttachBytes = 0;
    const mailAttachments = attachmentsRaw.map((att, idx) => {
      const filename = String(att?.filename ?? `attachment_${idx + 1}`).replace(/[\r\n/\\]+/g, '_').trim();
      const rawB64 = String(att?.base64 ?? '').trim();
      const buf = Buffer.from(rawB64, 'base64');
      totalAttachBytes += buf.byteLength;
      if (buf.byteLength === 0 || totalAttachBytes > 8 * 1024 * 1024) {
        throw new Error('Attachments must be non-empty and total under 8 MB.');
      }
      return {
        filename: filename || `document_${idx + 1}`,
        content: buf,
        contentType: String(att?.contentType ?? '').trim() || undefined,
      };
    });

    const recipients: { email: string; name: string; employeeCode?: string }[] = [];
    const seenEmails = new Set<string>();
    const skipped: { target: string; reason: string }[] = [];

    if (employeeIds.length > 0) {
      const [{ data: profilesData }, { data: recordsData }] = await Promise.all([
        db.from('profiles').select('id,full_name,status').in('id', employeeIds),
        db.from('employee_records').select('user_id,employee_code').in('user_id', employeeIds),
      ]);
      const pMap = new Map((profilesData ?? []).map((p) => [String(p.id), p]));
      const cMap = new Map((recordsData ?? []).map((r) => [String(r.user_id), String(r.employee_code ?? '').trim()]));

      for (const empId of employeeIds) {
        const p = pMap.get(empId);
        const name = String(p?.full_name ?? 'Employee').trim() || 'Employee';
        const code = cMap.get(empId) || '';
        const { data: authData } = await db.auth.admin.getUserById(empId);
        const email = authData?.user?.email?.trim().toLowerCase() ?? '';
        if (!email || !EMAIL_RE.test(email)) {
          skipped.push({ target: name, reason: 'No valid email address' });
          continue;
        }
        if (seenEmails.has(email)) continue;
        seenEmails.add(email);
        recipients.push({ email, name, employeeCode: code || undefined });
      }
    }

    for (const c of customRecipientsRaw) {
      const email = String(c?.email ?? '').trim().toLowerCase();
      if (!email) continue;
      if (!EMAIL_RE.test(email)) {
        skipped.push({ target: email, reason: 'Invalid email format' });
        continue;
      }
      if (seenEmails.has(email)) continue;
      seenEmails.add(email);
      recipients.push({
        email,
        name: String(c?.name ?? '').trim() || email.split('@')[0],
      });
    }

    if (recipients.length === 0) {
      return reply({ message: 'No valid email addresses found in selected recipients.', skipped }, 400);
    }

    const transporter = nodemailer.createTransport({
      host: 'smtp.gmail.com',
      port: 465,
      secure: true,
      auth: { user: from, pass: pass.replace(/\s/g, '') },
      connectionTimeout: 15000,
      greetingTimeout: 15000,
      socketTimeout: 25000,
    });

    const senderName = String(actor.full_name ?? 'SmartHr Administration').trim() || 'SmartHr Administration';
    const attachNames = mailAttachments.map((a) => a.filename);
    let sent = 0;
    const failed: { email: string; reason: string }[] = [];

    for (const rec of recipients) {
      try {
        await transporter.sendMail({
          from: { name: 'SmartHr Workspace', address: from },
          to: rec.email,
          subject,
          text: `Dear ${rec.name},\n\n${message}\n\nWarm regards,\n${senderName}\nSmartHr`,
          html: buildCustomEmailHtml({
            recipientName: rec.name,
            employeeCode: rec.employeeCode,
            subject,
            message,
            senderName,
            attachmentNames: attachNames,
          }),
          attachments: mailAttachments,
        });
        sent++;
      } catch (sendErr) {
        failed.push({
          email: rec.email,
          reason: sendErr instanceof Error ? sendErr.message : 'SMTP delivery failed',
        });
      }
    }

    try {
      await db.from('audit_events').insert({
        actor_id: user.id,
        action: 'custom_bulk_email_sent',
        details: {
          subject,
          sent,
          failed_count: failed.length,
          skipped_count: skipped.length,
          attachment_count: attachNames.length,
          status: sent > 0 ? 'success' : 'failed',
        },
      });
    } catch {
      // Non-fatal audit logging guard.
    }

    return reply({
      status: sent > 0 ? 'sent' : 'failed',
      sent,
      failed,
      skipped,
      message: `Sent ${sent} of ${recipients.length} email(s).`,
    });
  } catch (err) {
    return reply({
      message: err instanceof Error ? err.message : 'Unable to send email right now.',
    }, 500);
  }
});
