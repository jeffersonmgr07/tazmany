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

Deno.serve(async(req:Request)=>{
 if(req.method==='OPTIONS')return new Response(null,{status:204,headers:cors});
 if(req.method!=='POST'||req.headers.get('origin')!==origin)return json({error:'FORBIDDEN'},403);
 const authorization=req.headers.get('authorization')||'';
 if(!authorization.startsWith('Bearer '))return json({error:'AUTH_REQUIRED'},401);
 try{
  const raw=await req.text();if(raw.length>2000)return json({error:'INVALID_PAYLOAD'},400);
  const p=JSON.parse(raw);if(p.action==='readiness'){const config=await rpc('tazmany_checkout_test',{action:'config',payload:{}},authorization.slice(7),anon);return json({isTest:true,databaseEnabled:config.sandboxEnabled,environmentEnabled:Deno.env.get('MP_SANDBOX_ENABLED')==='true',testTokenConfigured:token.startsWith('TEST-'),webhookSecretConfigured:webhookSecret.length>=16,ready:enabled&&config.sandboxEnabled});}if(!enabled)return json({error:'SANDBOX_NOT_CONFIGURED'},503);if(!uuid.test(p.campaignId)||!uuid.test(p.requestId)||!Number.isInteger(p.quantity)||p.quantity<1||p.quantity>10)return json({error:'INVALID_PAYLOAD'},400);
  const ord=await rpc('tazmany_checkout_test',{action:'reserve',payload:{campaignId:p.campaignId,requestId:p.requestId,quantity:p.quantity}},authorization.slice(7),anon);
  if(!ord.created)return json({orderId:ord.id,checkoutUrl:ord.checkoutUrl,expiresAt:ord.expiresAt,isTest:true});
  const returnUrl=origin+'/supabase-preview.html?view=customer&testOrder='+encodeURIComponent(ord.id);
  const preference={items:[{id:p.campaignId,title:'PRUEBA TAZMANY - '+ord.title,currency_id:'PEN',quantity:ord.quantity,unit_price:ord.unitMinor/100}],external_reference:ord.id,notification_url:base+'/functions/v1/tazmany-mp-test-webhook?source_news=webhooks',back_urls:{success:returnUrl,pending:returnUrl,failure:returnUrl},expires:true,expiration_date_from:new Date().toISOString(),expiration_date_to:ord.expiresAt,metadata:{tazmany_test:true},payment_methods:{excluded_payment_types:[{id:'ticket'},{id:'atm'},{id:'bank_transfer'}]}};
  const r=await fetch('https://api.mercadopago.com/checkout/preferences',{method:'POST',headers:{Authorization:'Bearer '+token,'Content-Type':'application/json','X-Idempotency-Key':ord.id},body:JSON.stringify(preference),signal:AbortSignal.timeout(12000)});
  if(!r.ok)return json({error:'PROVIDER_PREFERENCE_FAILED',orderId:ord.id},502);
  const v=await r.json();const url=new URL(v.sandbox_init_point);
  if(url.protocol!=='https:'||!['sandbox.mercadopago.com','sandbox.mercadopago.com.pe'].includes(url.hostname)||typeof v.id!=='string')return json({error:'INVALID_SANDBOX_URL',orderId:ord.id},502);
  await rpc('tazmany_payment_test_ops',{action:'preference',p:{orderId:ord.id,preferenceId:v.id,checkoutUrl:url.href}},service,service);
  return json({orderId:ord.id,checkoutUrl:url.href,expiresAt:ord.expiresAt,isTest:true});
 }catch(e){const msg=e instanceof Error?e.message:'';const safe=['AUTH_REQUIRED','FORBIDDEN','SANDBOX_DISABLED','PROFILE_REQUIRED','OFFER_NOT_AVAILABLE','INSUFFICIENT_STOCK','CUSTOMER_LIMIT','TOO_MANY_RESERVATIONS','CHECKOUT_PENDING','ORDER_EXPIRED','REQUEST_CONFLICT','INVALID_QUANTITY'];return json({error:safe.includes(msg)?msg:'CHECKOUT_FAILED'},safe.includes(msg)?409:502);}
});