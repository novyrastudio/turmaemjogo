import { createClient } from 'npm:@supabase/supabase-js@2';
import { corsHeaders } from '../_shared/cors.ts';

const bad=(message:string,status=400)=>new Response(JSON.stringify({error:message}),{status,headers:{...corsHeaders,'Content-Type':'application/json'}});
function matchesImage(bytes:Uint8Array,type:string){
 if(type==='image/jpeg')return bytes.length>=3&&bytes[0]===0xff&&bytes[1]===0xd8&&bytes[2]===0xff;
 if(type==='image/png')return bytes.length>=8&&[137,80,78,71,13,10,26,10].every((value,index)=>bytes[index]===value);
 if(type==='image/webp')return bytes.length>=12&&String.fromCharCode(...bytes.slice(0,4))==='RIFF'&&String.fromCharCode(...bytes.slice(8,12))==='WEBP';
 return false;
}

Deno.serve(async(req)=>{
 if(req.method==='OPTIONS')return new Response('ok',{headers:corsHeaders});
 let uploadedPath:string|undefined;let admin:any;
 try{
  if(req.method!=='POST')return bad('Método inválido',405);
  const url=Deno.env.get('SUPABASE_URL');
  const publishable=JSON.parse(Deno.env.get('SUPABASE_PUBLISHABLE_KEYS')||'{}') as Record<string,string>;
  const secrets=JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS')||'{}') as Record<string,string>;
  const userKey=publishable.default||Deno.env.get('SUPABASE_ANON_KEY');
  const adminKey=secrets.default||Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  const bearer=req.headers.get('Authorization')||'';
  if(!url||!userKey||!adminKey||!bearer.startsWith('Bearer '))return bad('Sessão segura não encontrada',401);
  const userClient=createClient(url,userKey,{global:{headers:{Authorization:bearer}},auth:{autoRefreshToken:false,persistSession:false}});
  const {data:{user},error:authError}=await userClient.auth.getUser();
  if(authError||!user||!user.is_anonymous)return bad('Entre como estudante para enviar sua leitura',401);
  const {data:profile,error:profileError}=await userClient.rpc('student_current_profile');
  const studentId=profile?.[0]?.id as string|undefined;
  if(profileError||!studentId)return bad('Perfil de estudante não encontrado',403);
  const body=await req.formData();const file=body.get('image');
  if(file!==null&&!(file instanceof File))return bad('Arquivo de imagem inválido');
  let imagePath=String(body.get('image_path')||'')||null;
  admin=createClient(url,adminKey,{auth:{autoRefreshToken:false,persistSession:false}});
  if(file instanceof File&&file.size>0){
   if(file.size>5*1024*1024)return bad('A imagem deve ter no máximo 5 MB');
   const extension=file.type==='image/jpeg'?'jpg':file.type==='image/png'?'png':file.type==='image/webp'?'webp':null;
   if(!extension)return bad('Formato inválido. Envie JPG, PNG ou WebP.');
   const bytes=new Uint8Array(await file.arrayBuffer());
   if(!matchesImage(bytes,file.type))return bad('O conteúdo do arquivo não corresponde ao formato da imagem.');
   imagePath=`${studentId}/${crypto.randomUUID()}.${extension}`;uploadedPath=imagePath;
   const {error:uploadError}=await admin.storage.from('book-readings').upload(imagePath,bytes,{contentType:file.type,upsert:false});
   if(uploadError)throw uploadError;
  }
  const args={p_title:String(body.get('title')||''),p_author:String(body.get('author')||''),p_completed_on:String(body.get('completed_on')||''),p_summary:String(body.get('summary')||''),p_image_path:imagePath,p_status:String(body.get('status')||''),p_challenge:String(body.get('challenge_id')||'')||null,p_entry:String(body.get('entry_id')||'')||null};
  const {data:entryId,error:saveError}=await userClient.rpc('save_reading_submission',args);
  if(saveError)throw saveError;
  return new Response(JSON.stringify({ok:true,entry_id:entryId,image_path:imagePath}),{headers:{...corsHeaders,'Content-Type':'application/json'}});
 }catch(error){
  if(uploadedPath&&admin)await admin.storage.from('book-readings').remove([uploadedPath]);
  return bad(error instanceof Error?error.message:'Não foi possível enviar a leitura');
 }
});
