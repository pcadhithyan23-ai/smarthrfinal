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

const ALLOWED_ROLES = new Set(['employee', 'manager', 'hr', 'super_admin']);
const ALLOWED_STATUS = new Set(['active', 'pending']);

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return reply({ message: 'Method not allowed.' }, 405);

  try {
    const db = createClient(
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

    if (actor?.role !== 'super_admin' || actor?.status !== 'active') {
      return reply({ message: 'Only an active Super Admin can create accounts.' }, 403);
    }

    const payload = await req.json();
    const fullName = String(payload?.full_name ?? '').trim();
    const email = String(payload?.email ?? '').trim().toLowerCase();
    const password = String(payload?.password ?? '');
    const role = String(payload?.role ?? 'hr').trim().toLowerCase();
    const status = String(payload?.status ?? 'active').trim().toLowerCase();

    if (fullName.length < 2 || fullName.length > 120) {
      return reply({ message: 'Enter a valid full name (at least 2 characters).' }, 400);
    }
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
      return reply({ message: 'Enter a valid email address.' }, 400);
    }
    if (password.length < 8) {
      return reply({ message: 'Password must be at least 8 characters.' }, 400);
    }
    if (!ALLOWED_ROLES.has(role)) {
      return reply({ message: 'Invalid role selected.' }, 400);
    }
    if (!ALLOWED_STATUS.has(status)) {
      return reply({ message: 'Invalid account status.' }, 400);
    }

    const { data: created, error: createError } = await db.auth.admin.createUser({
      email,
      password,
      email_confirm: true,
      user_metadata: { full_name: fullName },
    });

    if (createError || !created?.user) {
      const msg = (createError?.message ?? '').toLowerCase();
      if (msg.includes('already') || msg.includes('registered') || msg.includes('exists')) {
        return reply({ message: 'An account with this email already exists.' }, 409);
      }
      return reply(
        { message: createError?.message || 'Unable to create user account.' },
        400,
      );
    }

    const userId = created.user.id;
    let profileUpdated = false;
    try {
      const { data: existing } = await db
        .from('profiles')
        .select('id')
        .eq('id', userId)
        .maybeSingle();

      if (existing) {
        const { error: upErr } = await db
          .from('profiles')
          .update({ full_name: fullName, role, status })
          .eq('id', userId);
        profileUpdated = !upErr;
      } else {
        const { error: insErr } = await db
          .from('profiles')
          .insert({ id: userId, full_name: fullName, role, status });
        profileUpdated = !insErr;
      }
    } catch {
      profileUpdated = false;
    }

    return reply({
      user_id: userId,
      email,
      full_name: fullName,
      role,
      status,
      profile_updated: profileUpdated,
    });
  } catch {
    return reply({ message: 'Unable to create user account. Please try again.' }, 500);
  }
});
