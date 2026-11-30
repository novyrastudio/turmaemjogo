import { createClient } from 'npm:@supabase/supabase-js@2';
import { corsHeaders } from '../_shared/cors.ts';

function sameSecret(a: string, b: string) {
  const x = new TextEncoder().encode(a), y = new TextEncoder().encode(b);
  if (x.length !== y.length) return false;
  let diff = 0;
  for (let i = 0; i < x.length; i++) diff |= x[i] ^ y[i];
  return diff === 0;
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  try {
    if (req.method !== 'POST') throw new Error('Método inválido');
    const { setup_code, name, email, password } = await req.json();
    const setupSecret = Deno.env.get('TEACHER_SETUP_CODE');
    if (!setupSecret || typeof setup_code !== 'string' || !sameSecret(setup_code, setupSecret)) throw new Error('Código de configuração inválido');
    if (typeof name !== 'string' || name.trim().length < 2 || name.length > 80) throw new Error('Nome inválido');
    if (typeof email !== 'string' || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 254) throw new Error('E-mail inválido');
    if (typeof password !== 'string' || password.length < 12 || password.length > 128) throw new Error('Use uma senha com pelo menos 12 caracteres');

    const url = Deno.env.get('SUPABASE_URL');
    const secrets = JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS') || '{}') as Record<string, string>;
    const adminKey = secrets.default || Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
    if (!url || !adminKey) throw new Error('Configuração segura do backend indisponível');
    const admin = createClient(url, adminKey, { auth: { autoRefreshToken: false, persistSession: false } });
    const { data: reserved, error: reserveError } = await admin.rpc('reserve_teacher_bootstrap', { p_email: email });
    if (reserveError) throw reserveError;
    if (!reserved) throw new Error('A primeira conta já foi configurada');

    let userId: string | undefined;
    const { data: created, error: createError } = await admin.auth.admin.createUser({
      email: email.toLowerCase().trim(), password, email_confirm: true,
      user_metadata: { display_name: name.trim() },
    });
    if (created.user) userId = created.user.id;
    if (createError && !userId) {
      const { data: users, error: listError } = await admin.auth.admin.listUsers({ page: 1, perPage: 1000 });
      if (listError) throw createError;
      const existing = users.users.find((u) => u.email?.toLowerCase() === email.toLowerCase().trim());
      if (!existing) throw createError;
      const { data: updated, error: updateError } = await admin.auth.admin.updateUserById(existing.id, { password, email_confirm: true, user_metadata: { display_name: name.trim() } });
      if (updateError) throw updateError;
      userId = updated.user.id;
    }
    if (!userId) throw new Error('Não foi possível criar a conta');
    const { error: profileError } = await admin.from('teachers').upsert({ id: userId, display_name: name.trim() });
    if (profileError) throw profileError;
    const { error: completeError } = await admin.from('teacher_bootstrap').update({ status: 'complete' }).eq('singleton', true).eq('email', email.toLowerCase().trim());
    if (completeError) throw completeError;
    return new Response(JSON.stringify({ ok: true }), { headers: { ...corsHeaders, 'Content-Type': 'application/json' } });
  } catch (error) {
    return new Response(JSON.stringify({ error: error instanceof Error ? error.message : 'Falha ao configurar a primeira conta' }), { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } });
  }
});
