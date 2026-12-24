import { Buffer } from 'node:buffer';
import nodemailer from 'npm:nodemailer@6.10.1';
import { createClient, type SupabaseClient } from 'npm:@supabase/supabase-js@2';

// deno-lint-ignore no-explicit-any
type AdminClient = SupabaseClient<any>;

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

function formatIssueDate(v: unknown): string {
  const s = String(v ?? '').slice(0, 10);
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(s);
  if (!m) return String(v ?? 'Not specified');
  const yr = Number(m[1]);
  const mo = Number(m[2]);
  const dy = Number(m[3]);
  if (mo < 1 || mo > 12 || dy < 1 || dy > 31) return s;
  return new Intl.DateTimeFormat('en-GB', {
    day: '2-digit',
    month: 'long',
    year: 'numeric',
    timeZone: 'UTC',
  }).format(new Date(Date.UTC(yr, mo - 1, dy)));
}

interface LetterTheme {
  pill: string;
  headline: string;
  subtitle: string;
  accentColor: string;
  pillBg: string;
  pillFg: string;
  dividerColor: string;
  actionNote: string;
}

function getLetterTheme(letterType: string): LetterTheme {
  switch (letterType) {
    case 'Appreciation Letter':
      return {
        pill: 'APPRECIATION',
        headline: 'Recognition for your contribution.',
        subtitle: 'Thank you for your dedication, consistency, and positive impact.',
        accentColor: '#16844a',
        pillBg: '#e9f6ee',
        pillFg: '#16844a',
        dividerColor: '#c9a86a',
        actionNote:
          'Please download the attached official PDF letter and acknowledge receipt in SmartHr under My HR Letters.',
      };
    case 'Warning Letter':
      return {
        pill: 'FORMAL NOTICE',
        headline: 'Official HR notice for your review.',
        subtitle: 'Please carefully review the attached letter and the expectations noted.',
        accentColor: '#b45309',
        pillBg: '#fef3c7',
        pillFg: '#b45309',
        dividerColor: '#f59e0b',
        actionNote:
          'Please review the attached PDF carefully and confirm receipt in SmartHr under My HR Letters.',
      };
    case 'Show Cause Notice':
      return {
        pill: 'RESPONSE REQUIRED',
        headline: 'Official notice requiring your response.',
        subtitle: 'Please review the attached Show Cause Notice and submit your explanation.',
        accentColor: '#c2410c',
        pillBg: '#ffedd5',
        pillFg: '#c2410c',
        dividerColor: '#ea580c',
        actionNote:
          'Open the attached PDF for full details, then open SmartHr → My HR Letters to acknowledge receipt and submit your written explanation.',
      };
    case 'Suspension Letter':
      return {
        pill: 'SUSPENSION NOTICE',
        headline: 'Important employment status notice.',
        subtitle: 'Please read the attached official communication thoroughly.',
        accentColor: '#b42318',
        pillBg: '#fee2e2',
        pillFg: '#b42318',
        dividerColor: '#ef4444',
        actionNote:
          'Please download the attached official PDF letter and acknowledge receipt inside SmartHr under My HR Letters.',
      };
    default:
      return {
        pill: 'OFFICIAL LETTER',
        headline: 'You have received an official HR letter.',
        subtitle: 'Please find the official communication attached to this email.',
        accentColor: '#0b5ec7',
        pillBg: '#eff6ff',
        pillFg: '#0b5ec7',
        dividerColor: '#53acff',
        actionNote:
          'Please download the attached PDF document for your records and acknowledge receipt in SmartHr under My HR Letters.',
      };
  }
}

function safePdfFilename(letterType: string): string {
  const slug = letterType
    .trim()
    .replace(/[^A-Za-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '');
  return `SmartHr-${slug || 'HR-Letter'}.pdf`;
}

function buildLetterEmailHtml(params: {
  employeeName: string;
  employeeCode: string;
  departmentName?: string | null;
  designationName?: string | null;
  letterType: string;
  subject: string;
  reason: string;
  issueDateLabel: string;
  pdfFilename: string;
}): string {
  const theme = getLetterTheme(params.letterType);
  const n = esc(params.employeeName);
  const code = esc(params.employeeCode);
  const type = esc(params.letterType);
  const subj = esc(params.subject);
  const reasonHtml = esc(params.reason).replace(/\r?\n/g, '<br>');
  const dateLabel = esc(params.issueDateLabel);
  const filename = esc(params.pdfFilename);
  const orgDetails = [params.designationName, params.departmentName]
    .filter((v) => v && String(v).trim().length > 0)
    .map((v) => esc(v))
    .join(' &bull; ');

  return `<!doctype html>
<html>
<body style="margin:0;background:#e8edf4;font-family:Arial,sans-serif;color:#142d4e">
  <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="background:#e8edf4">
    <tr>
      <td align="center" style="padding:20px 10px">
        <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="max-width:600px;background:#ffffff;border-radius:12px;overflow:hidden;border:1px solid #d9e2ef">
          <tr>
            <td style="background:#0a1f3d;padding:28px;color:#ffffff">
              <table role="presentation" width="100%">
                <tr>
                  <td>
                    <div style="font-size:30px;font-weight:bold">Smart<span style="color:#53acff">Hr</span></div>
                    <div style="font-size:10px;letter-spacing:1px;color:#b3c5dc">HUMAN RESOURCES &amp; COMPLIANCE</div>
                  </td>
                  <td align="right" style="font-size:11px;letter-spacing:0.8px;color:#d9e6f6">HR LETTERS</td>
                </tr>
              </table>
              <div style="border-top:2px solid ${theme.dividerColor};margin:22px 0"></div>
              <div style="font-size:11px;letter-spacing:1px;color:#b3c5dc">${type.toUpperCase()} &bull; OFFICIAL COMMUNICATION</div>
              <h1 style="font-size:26px;line-height:1.25;margin:12px 0;color:#ffffff">${esc(theme.headline)}</h1>
              <p style="font-size:14px;color:#c4d3e7;margin:0">${esc(theme.subtitle)}</p>
            </td>
          </tr>
          <tr>
            <td style="padding:26px">
              <table role="presentation" width="100%">
                <tr>
                  <td style="vertical-align:top">
                    <div style="font-size:11px;color:#627792;letter-spacing:0.6px">EMPLOYEE</div>
                    <div style="font-size:20px;font-weight:bold;margin:5px 0;color:#0a1f3d">${n}</div>
                    <div style="font-size:13px;color:#627792">Employee ID: ${code}${orgDetails ? ` &bull; ${orgDetails}` : ''}</div>
                  </td>
                  <td align="right" style="vertical-align:top">
                    <span style="display:inline-block;background:${theme.pillBg};color:${theme.pillFg};padding:7px 12px;border-radius:6px;font-size:11px;font-weight:bold;letter-spacing:0.5px">${esc(theme.pill)}</span>
                  </td>
                </tr>
              </table>

              <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="margin-top:20px;background:#f4f7fb;border:1px solid #dce5f0;border-radius:10px">
                <tr>
                  <td style="padding:20px">
                    <table role="presentation" width="100%" style="font-size:13px">
                      <tr>
                        <td style="padding:4px 0;color:#627792;width:120px">Letter Type</td>
                        <td style="padding:4px 0;font-weight:bold;color:#0a1f3d" align="right">${type}</td>
                      </tr>
                      <tr>
                        <td style="padding:4px 0;color:#627792">Issue Date</td>
                        <td style="padding:4px 0;font-weight:bold;color:#0a1f3d" align="right">${dateLabel}</td>
                      </tr>
                    </table>
                    <div style="border-top:1px solid #dce5f0;margin:14px 0"></div>
                    <div style="font-size:11px;color:#627792;letter-spacing:0.8px">SUBJECT</div>
                    <div style="font-size:16px;font-weight:bold;color:#0a1f3d;margin:6px 0 14px">${subj}</div>
                    <div style="font-size:11px;color:#627792;letter-spacing:0.8px">HR REMARKS / SUMMARY</div>
                    <div style="font-size:14px;line-height:1.65;color:#283e56;margin-top:6px">${reasonHtml}</div>
                  </td>
                </tr>
              </table>

              <p style="font-size:15px;font-weight:bold;margin:22px 0 8px;color:#0a1f3d">Dear ${n},</p>
              <p style="font-size:14px;line-height:1.7;color:#52647b;margin:0">${esc(theme.actionNote)}</p>

              <table role="presentation" width="100%" style="border:1px solid #dce5f0;border-radius:8px;margin:20px 0">
                <tr>
                  <td style="padding:15px">
                    <strong style="color:#0a1f3d">${filename}</strong><br>
                    <span style="font-size:12px;color:#627792">${type} &bull; Official signed/issued PDF document attached</span>
                  </td>
                  <td align="right" style="padding:15px;color:#c93838;font-weight:bold;font-size:13px">PDF</td>
                </tr>
              </table>

              <div style="background:#0a1f3d;color:#ffffff;padding:16px;border-radius:8px">
                <strong style="font-size:14px;color:#e2c48b">Private &amp; Confidential</strong>
                <p style="font-size:12px;line-height:1.6;color:#b3c5dc;margin:8px 0 0">
                  This HR communication and attached PDF are intended exclusively for the addressed employee. Please review and acknowledge in the SmartHr app.
                </p>
              </div>

              <p style="font-size:14px;line-height:1.7;margin-top:22px;color:#142d4e">
                Warm regards,<br>
                <strong>Human Resources Department</strong><br>
                SmartHr
              </p>
            </td>
          </tr>
          <tr>
            <td align="center" style="background:#f4f7fb;padding:20px;font-size:12px;color:#627792">
              <strong style="color:#142d4e">SmartHr</strong><br>
              Powered by Vizmart Apps<br><br>
              This is an official HR notification generated via SmartHr.<br>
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

async function tryUpdateEmailStatus(
  db: AdminClient,
  letterId: string,
  fields: Record<string, unknown>,
): Promise<void> {
  try {
    await db.from('hr_letters').update(fields).eq('id', letterId);
  } catch {
    // Allow sending even before optional PHASE128 email_status migration runs.
  }
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return reply({ message: 'Method not allowed.' }, 405);

  let letterId = '';
  let db: AdminClient | null = null;
  let wasPreviouslySent = false;

  try {
    // deno-lint-ignore no-explicit-any
    db = createClient<any>(
      Deno.env.get('SUPABASE_URL')!,
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
    );

    const token = req.headers.get('Authorization')?.replace(/^Bearer /i, '').trim();
    if (!token) return reply({ message: 'Please sign in again.' }, 401);

    const {
      data: { user },
      error: authError,
    } = await db.auth.getUser(token);
    if (authError || !user) return reply({ message: 'Please sign in again.' }, 401);

    const { data: actor } = await db
      .from('profiles')
      .select('role,status')
      .eq('id', user.id)
      .single();

    if (!actor || actor.status !== 'active') {
      return reply({ message: 'Permission denied.' }, 403);
    }

    let canHrLetters = actor.role === 'super_admin';
    if (!canHrLetters && (actor.role === 'hr' || actor.role === 'manager')) {
      const { data: ump } = await db
        .from('user_module_permissions')
        .select('modules')
        .eq('user_id', user.id)
        .maybeSingle();
      if (ump) {
        canHrLetters = Array.isArray(ump.modules) && ump.modules.includes('HR Letters');
      } else {
        canHrLetters = actor.role === 'hr' && HR_DEFAULT_MODULES.has('HR Letters');
      }
    }
    if (!canHrLetters) return reply({ message: 'HR Letters access required.' }, 403);

    let body: Record<string, unknown>;
    try {
      body = (await req.json()) as Record<string, unknown>;
    } catch {
      return reply({ message: 'Invalid JSON request body.' }, 400);
    }
    letterId = String(body?.letter_id ?? '').trim();
    const resend = body?.resend === true;
    if (!letterId) return reply({ message: 'Letter id is required.' }, 400);

    const from = Deno.env.get('GMAIL_USER');
    const pass = Deno.env.get('GMAIL_APP_PASSWORD');
    if (!from || !pass) {
      return reply({ message: 'Email service is not configured.' }, 503);
    }

    const { data: letter, error: letterErr } = await db
      .from('hr_letters')
      .select('*')
      .eq('id', letterId)
      .single();

    if (letterErr || !letter) {
      return reply({ message: 'HR letter not found.' }, 404);
    }
    if (letter.withdrawn_at != null) {
      return reply({ message: 'Withdrawn HR letters cannot be emailed.' }, 400);
    }
    wasPreviouslySent = letter.email_status === 'sent';
    if (!resend && wasPreviouslySent) {
      return reply({ status: 'sent', message: 'Email already sent.' });
    }
    if (!resend && letter.email_status === 'sending') {
      return reply({ status: 'sending', message: 'HR letter email is already sending.' }, 409);
    }
    const pdfPath = String(letter.pdf_path ?? '').trim();
    if (!pdfPath) {
      return reply({ message: 'HR letter PDF attachment is missing.' }, 400);
    }

    const employeeId = String(letter.employee_id ?? '');
    const [{ data: empProfile }, { data: empRecord }, { data: { user: recipient } }] =
      await Promise.all([
        db.from('profiles').select('full_name,status').eq('id', employeeId).maybeSingle(),
        db
          .from('employee_records')
          .select('employee_code,department_id,designation_id')
          .eq('user_id', employeeId)
          .maybeSingle(),
        db.auth.admin.getUserById(employeeId),
      ]);

    const fallbackStatus = wasPreviouslySent ? 'sent' : 'failed';
    if (!empProfile || empProfile.status !== 'active') {
      await tryUpdateEmailStatus(db, letterId, { email_status: fallbackStatus });
      return reply({ message: 'Employee account is not active.' }, 400);
    }
    if (!recipient?.email || !recipient.email_confirmed_at) {
      await tryUpdateEmailStatus(db, letterId, { email_status: fallbackStatus });
      return reply({ message: 'Employee does not have a verified email address.' }, 400);
    }

    let departmentName: string | null = null;
    let designationName: string | null = null;
    if (empRecord?.department_id) {
      const { data: dep } = await db
        .from('departments')
        .select('name')
        .eq('id', empRecord.department_id)
        .maybeSingle();
      departmentName = dep?.name ?? null;
    }
    if (empRecord?.designation_id) {
      const { data: des } = await db
        .from('designations')
        .select('name')
        .eq('id', empRecord.designation_id)
        .maybeSingle();
      designationName = des?.name ?? null;
    }

    const { data: pdfBlob, error: downloadErr } = await db.storage
      .from('hr-letters')
      .download(pdfPath);
    if (downloadErr || !pdfBlob) {
      await tryUpdateEmailStatus(db, letterId, { email_status: fallbackStatus });
      return reply({ message: 'Unable to load the HR letter PDF attachment.' }, 500);
    }

    const pdfBytes = new Uint8Array(await pdfBlob.arrayBuffer());
    if (pdfBytes.byteLength === 0 || pdfBytes.byteLength > 10 * 1024 * 1024) {
      await tryUpdateEmailStatus(db, letterId, { email_status: fallbackStatus });
      return reply({ message: 'HR letter PDF attachment is invalid or too large.' }, 400);
    }

    if (typeof letter.email_status === 'string') {
      const { data: claimed } = await db
        .from('hr_letters')
        .update({ email_status: 'sending' })
        .eq('id', letterId)
        .eq('email_status', letter.email_status)
        .select('id');
      if (!claimed?.length) {
        return reply({ status: 'sending', message: 'Email delivery already in progress.' }, 409);
      }
    } else {
      await tryUpdateEmailStatus(db, letterId, { email_status: 'sending' });
    }

    const employeeName = String(empProfile.full_name ?? 'Employee').trim() || 'Employee';
    const employeeCode = String(empRecord?.employee_code ?? '').trim() || 'Not assigned';
    const letterType = String(letter.letter_type ?? 'HR Letter').trim() || 'HR Letter';
    const subjectText = String(letter.subject ?? '').trim();
    const reasonText = String(letter.reason ?? '').trim();
    const issueDateLabel = formatIssueDate(letter.issue_date);
    const pdfFilename = safePdfFilename(letterType);

    const emailSubject =
      letterType === 'Appreciation Letter'
        ? `Appreciation Letter: ${subjectText} | SmartHr`
        : letterType === 'Warning Letter'
        ? `Official HR Notice: ${subjectText} | SmartHr`
        : `${letterType}: ${subjectText} | SmartHr`;

    const textBody = [
      `Dear ${employeeName},`,
      '',
      `You have received an official ${letterType} from Human Resources via SmartHr.`,
      `Employee ID: ${employeeCode}`,
      `Issue Date: ${issueDateLabel}`,
      `Subject: ${subjectText}`,
      `Remarks: ${reasonText}`,
      '',
      'Please open the attached PDF document and acknowledge receipt in the SmartHr app (My HR Letters).',
      '',
      'Human Resources Department | SmartHr',
    ].join('\n');

    const htmlBody = buildLetterEmailHtml({
      employeeName,
      employeeCode,
      departmentName,
      designationName,
      letterType,
      subject: subjectText,
      reason: reasonText,
      issueDateLabel,
      pdfFilename,
    });

    const transporter = nodemailer.createTransport({
      host: 'smtp.gmail.com',
      port: 465,
      secure: true,
      auth: { user: from, pass: pass.replace(/\s/g, '') },
      connectionTimeout: 15000,
      greetingTimeout: 15000,
      socketTimeout: 20000,
    });

    await transporter.sendMail({
      from: { name: 'SmartHr HR Department', address: from },
      to: recipient.email,
      subject: emailSubject,
      text: textBody,
      html: htmlBody,
      attachments: [
        {
          filename: pdfFilename,
          content: Buffer.from(pdfBytes),
          contentType: 'application/pdf',
        },
      ],
    });

    await tryUpdateEmailStatus(db, letterId, {
      email_status: 'sent',
      email_sent_at: new Date().toISOString(),
    });

    return reply({
      status: 'sent',
      email: recipient.email,
      message: 'HR letter email sent with PDF attached.',
    });
  } catch {
    if (db && letterId) {
      await tryUpdateEmailStatus(db, letterId, {
        email_status: wasPreviouslySent ? 'sent' : 'failed',
      });
    }
    return reply({ status: 'failed', message: 'Unable to send HR letter email right now.' }, 502);
  }
});
