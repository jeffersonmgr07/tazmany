const base=Deno.env.get('SUPABASE_URL')!;
const anon=Deno.env.get('SUPABASE_ANON_KEY')!;
const service=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
const token=Deno.env.get('MP_TEST_ACCESS_TOKEN')||'';
const webhookSecret=Deno.env.get('MP_TEST_WEBHOOK_SECRET')||'';
const enabled=Deno.env.get('MP_SANDBOX_ENABLED')==='true'&&token.startsWith('TEST-')&&webhookSecret.length>=16;
const origin='https://tazmany.com';
const cors={'Access-Control-Allow-Origin':origin,'Access-Control-Allow-Headers':'authorization, apikey, content-type, x-client-info','Access-Control-Allow-Methods':'POST, OPTIONS','Vary':'Origin'};
function json(data:unknown,status=200){return new Response(JSON.stringify(data),{status,headers:{'Content-Type':'application/json','Cache-Control':'no-store',...cors}});}
async function rpc(name:string,p:unknown,bearer:string,key:string){const r=await fetch(base+'/rest/v1/rpc/'+name,{method:'POST',headers:{apikey:key,Authorization:'Bearer '+bearer,'Content-Type':'application/json'},body:JSON.stringify(p),signal:AbortSignal.timeout(10000)});const v=await r.json();if(!r.ok)throw new Error(typeof v.message==='string'?v.message:'DATABASE_ERROR');return v;}
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const enc=new TextEncoder();
function hex(bytes:ArrayBuffer){return Array.from(new Uint8Array(bytes),x=>x.toString(16).padStart(2,'0')).join('');}
async function verify(req:Request,id:string){
 const h=req.headers.get('x-signature')||'',rid=req.headers.get('x-request-id')||'';
 const parts=h.split(',').map(x=>x.trim().split('='));
 const ts=parts.find(x=>x[0]==='ts')?.[1]||'',sig=parts.find(x=>x[0]==='v1')?.[1]||'';
 if(!rid||rid.length>200||!/^\d{10,13}$/.test(ts)||! /^[a-f0-9]{64}$/i.test(sig))return false;
 const t=Number(ts)*(ts.length<=10?1000:1);if(Math.abs(Date.now()-t)>10*60*1000)return false;
 const key=await crypto.subtle.importKey('raw',enc.encode(webhookSecret),{name:'HMAC',hash:'SHA-256'},false,['verify']);
 const bytes=Uint8Array.from(sig.match(/../g)!,x=>parseInt(x,16));
 return crypto.subtle.verify('HMAC',key,bytes,enc.encode('id:'+id+';request-id:'+rid+';ts:'+ts+';'));
}
Deno.serve(async(req:Request)=>{
 if(req.method!=='POST')return json({error:'METHOD_NOT_ALLOWED'},405);
 if(!enabled)return json({error:'SANDBOX_NOT_CONFIGURED'},503);
 try{
  const url=new URL(req.url),id=url.searchParams.get('data.id')||'';
  if(!/^\d{1,30}$/.test(id)||!await verify(req,id))return json({error:'INVALID_SIGNATURE'},401);
  const raw=await req.text();if(raw.length>20000)return json({error:'INVALID_PAYLOAD'},400);
  const body=JSON.parse(raw);
  if(body.type!=='payment'||String(body.data?.id)!==id||body.live_mode!==false)return json({error:'INVALID_TEST_EVENT'},400);
  const r=await fetch('https://api.mercadopago.com/v1/payments/'+id,{headers:{Authorization:'Bearer '+token},signal:AbortSignal.timeout(8000)});
  if(!r.ok)return json({error:'PROVIDER_LOOKUP_FAILED'},502);
  const p=await r.json();
  if(String(p.id)!==id||p.live_mode!==false)return json({error:'LIVE_PAYMENT_FORBIDDEN'},400);
  if(!uuid.test(p.external_reference||''))return json({ignored:true});
  const amount=Number(p.transaction_amount);const cents=Math.round(amount*100);
  if(!Number.isFinite(amount)||!Number.isSafeInteger(cents)||cents<0||Math.abs(amount*100-cents)>0.00001||!p.date_last_updated)return json({error:'INVALID_PAYMENT'},400);
  const hash=hex(await crypto.subtle.digest('SHA-256',enc.encode(raw)));
  await rpc('tazmany_payment_test_ops',{action:'reconcile',p:{orderId:p.external_reference,paymentId:id,status:p.status,currency:p.currency_id,amountMinor:cents,liveMode:false,eventId:String(body.id||req.headers.get('x-request-id')),payloadHash:hash,updatedAt:p.date_last_updated}},service,service);
  return json({received:true});
 }catch{return json({error:'RECONCILIATION_FAILED'},502);}
});