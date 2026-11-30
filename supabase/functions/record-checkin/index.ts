import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { corsHeaders } from '../_shared/cors.ts';
Deno.serve(async (req)=>{
 if(req.method==='OPTIONS')return new Response('ok',{headers:corsHeaders});
 try {
  const url=Deno.env.get('SUPABASE_URL')!;
  const keyMap=JSON.parse(Deno.env.get('SUPABASE_PUBLISHABLE_KEYS')||'{}') as Record<string,string>;
  const key=keyMap.default||Deno.env.get('SUPABASE_ANON_KEY');
  if(!key)throw new Error('Chave publicável do Supabase indisponível');
  const client=createClient(url,key,{global:{headers:{Authorization:req.headers.get('Authorization')||''}}});
  const {data:{user},error:authError}=await client.auth.getUser(); if(authError||!user)throw new Error('Autenticação necessária');
  const {qr_token,activity_id}=await req.json();
  if(typeof qr_token!=='string'||typeof activity_id!=='string')throw new Error('QR ou atividade inválidos');
  const {data:checkin,error}=await client.rpc('record_checkin',{p_qr_token:qr_token,p_activity:activity_id});
  if(error)throw error;
  return new Response(JSON.stringify({ok:true,checkin_id:checkin.id}),{headers:{...corsHeaders,'Content-Type':'application/json'}});
 } catch(e) {return new Response(JSON.stringify({error:e instanceof Error?e.message:'Falha ao registrar visto'}),{status:400,headers:{...corsHeaders,'Content-Type':'application/json'}})}
});
