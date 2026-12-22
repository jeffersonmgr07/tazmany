/* Supabase sandbox; the project publishable key is intended for browser use. */
(function(){
'use strict';
if(!window.supabase){window.TazmanySupabase={unavailable:true};return;}
const client=window.supabase.createClient('https://uwxaqhvnqhiaaeujkgqm.supabase.co',"sb_publishable_kyKRkofTw7vYiZPoAju-Mw_966f58A_",{auth:{storageKey:'tazmany-supabase-preview-auth',persistSession:true,autoRefreshToken:true,detectSessionInUrl:true,flowType:'pkce'}});
const errors={
WEEK_STILL_OPEN:'Espera al próximo lunes en Lima para revisar esta semana.',
INVALID_CASHBACK:'El saldo cambió. Vuelve a abrir la oferta.',
REFUND_UNAVAILABLE:'Solo se reembolsan unidades sin canjear. Con cashback se requiere devolución total.',
CREDIT_IN_USE:'Primero resuelve la compra que utilizó este saldo.',
BRANCH_REQUIRED:'Falta vincular una sucursal activa.',
INVALID_SUBSCRIPTION:'Revisa el correo, la ciudad y la autorización para recibir ofertas.',
INVALID_CONTRACT:'Vuelve a abrir el documento y confirma la versión vigente.',
INVALID_SESSION:'La sesión ya no está disponible.',
INVALID_SETTLEMENT:'La liquidación no admite esta acción.',SETTLEMENT_REVIEW_REQUIRED:'Hay un pago o canje que requiere revisión. No se puede cerrar la liquidación.',PORTAL_FORBIDDEN:'Esta cuenta pertenece al portal de negocios. Usa una cuenta de comprador distinta.',ADMIN_EMAIL_MISMATCH:'Confirma el correo del administrador designado. Debe coincidir con la cuenta verificada.',INVALID_MERCHANT_ADMIN:'Completa nombres, apellidos y celular del administrador.',MERCHANT_ACCESS_ACCEPTANCE_REQUIRED:'El administrador debe aceptar el acceso y el tratamiento de sus datos.',INVALID_PERSON_TYPE:'Selecciona persona natural o jurídica.',PERSON_TYPE_LOCKED:'No puedes cambiar el tipo de persona después de cargar documentos. Contacta con soporte.',INVALID_BANK:'Revisa el banco, titular, número de cuenta y CCI de 20 dígitos.',COUPON_NOT_VALID:'El cupón no es válido para esta sede, ya fue utilizado, está vencido o su pago está en revisión.',INVALID_WEEK:'Selecciona un lunes de las últimas 52 semanas.',SANDBOX_DISABLED:'Las compras de prueba están desactivadas.',SANDBOX_NOT_CONFIGURED:'Falta configurar Mercado Pago en modo de prueba.',PROFILE_REQUIRED:'Completa tu perfil antes de probar la compra.',INSUFFICIENT_STOCK:'No quedan suficientes cupones.',CUSTOMER_LIMIT:'Alcanzaste el límite por cliente.',CHECKOUT_PENDING:'La solicitud anterior está pendiente; espera el vencimiento de la reserva.',TOO_MANY_RESERVATIONS:'Tienes demasiadas reservas de prueba pendientes.',ORDER_EXPIRED:'La reserva venció.',PROVIDER_PREFERENCE_FAILED:'Mercado Pago no pudo crear la preferencia.',INVALID_SANDBOX_URL:'No recibimos un enlace válido del entorno de pruebas.',REQUEST_CONFLICT:'La solicitud no coincide con la reserva anterior.',INVALID_CAMPAIGN:'Revisa precios, stock, fechas, imagen y condiciones. El precio Club no puede superar el público.',INVALID_CAMPAIGN_STATE:'La oferta no admite esta acción en su estado actual.',OFFER_NOT_AVAILABLE:'Esta oferta ya no está disponible.',CHECKOUT_MIGRATION_REQUIRED:'La edición requiere actualizar el motor de ventas.',DOCUMENTS_REQUIRED:'Adjunta uno de los documentos permitidos.',INCOMPLETE_EXPEDIENT:'Completa el documento de identidad, contactos, dirección y ubicación antes de enviar.',INVALID_BRANCH:'Revisa el nombre, dirección y distrito de la sede.',INVALID_REPRESENTATIVE:'Revisa los datos del representante.',INVALID_DOCUMENT:'Documento no válido o no disponible.',INVALID_MERCHANT_STATE:'El expediente ya no admite esta acción.',SELF_REVIEW_FORBIDDEN:'No puedes aprobar tu propio comercio. Otro administrador debe revisarlo.',INVALID_REVIEW:'Revisa la decisión y el motivo.',MERCHANT_NOT_APPROVED:'Tu comercio debe ser aprobado.',REVIEW_CONFIRMATION_REQUIRED:'Confirma que revisaste el expediente.',AUTH_REQUIRED:'Inicia sesión con un correo confirmado.',FORBIDDEN:'Acceso restringido.',INVALID_PROFILE:'Revisa nombres y teléfono.',INVALID_CITY:'Selecciona una ciudad disponible.',INVALID_CITIES:'Revisa tus ciudades de interés.',CITY_LIMIT:'Selecciona hasta 30 ciudades.',LEGAL_ACCEPTANCE_REQUIRED:'Acepta los términos y privacidad.',INVALID_MERCHANT_PROFILE:'Revisa los datos comerciales.',INVALID_MARKET:'Selecciona una categoría y ciudad válidas.',VERIFICATION_NOT_ENABLED:'El envío del expediente requiere la próxima fase.',MERCHANT_PROFILE_LOCKED:'No puedes editar este expediente.',email_address_not_authorized:'El correo de prueba solo admite direcciones autorizadas del equipo.',provider_disabled:'Google todavía no está habilitado en Supabase.'};
function fail(e){const msg=String(e?.message||'');throw {code:msg==='AUTH_REQUIRED'?msg:e?.code||msg,message:errors[msg]||errors[e?.code]||'No se pudo completar la operación. Revisa tus datos o la configuración de acceso.'};}
function checked(r){if(r.error)fail(r.error);return r.data}
async function account(action,payload={}){return checked(await client.rpc('tazmany_account',{action,payload}));}
async function campaign(action,payload={}){return checked(await client.rpc('tazmany_campaign_ops',{action,payload}));}
async function merchant(action,payload={}){return checked(await client.rpc('tazmany_merchant_ops',{action,payload}));}
async function downloadDocument(path){const blob=checked(await client.storage.from('merchant-documents').download(path));const url=URL.createObjectURL(blob);const link=document.createElement('a');link.href=url;link.download='documento.'+path.split('.').pop();document.body.append(link);link.click();link.remove();setTimeout(()=>URL.revokeObjectURL(url),30000);}
async function uploadDocument(p){const w=await merchant('workspace');if(!w.hasMerchant)fail({message:'INVALID_MERCHANT_STATE'});const mime={'application/pdf':'pdf','image/png':'png','image/jpeg':'jpg'};if(!mime[p.mimeType])fail({message:'INVALID_DOCUMENT'});const data=await fetch(p.dataBase64).then(r=>r.blob());if(!data.size||data.size>5242880||data.type!==p.mimeType)fail({message:'INVALID_DOCUMENT'});const path=w.merchant.id+'/'+crypto.randomUUID()+'.'+mime[p.mimeType];checked(await client.storage.from('merchant-documents').upload(path,data,{contentType:p.mimeType,cacheControl:'0',upsert:false}));return merchant('register_document',{path,documentType:p.documentType,fileName:p.fileName});}
async function session(){const d=checked(await client.auth.getSession());if(!d.session)return null;return {...await account('session'),sessionToken:'supabase-preview-session'};}
function callback(view){const u=new URL('/supabase-preview.html',location.origin);if(['merchant','customer','admin'].includes(view))u.searchParams.set('view',view);return u.href;}
async function google(view,options={}){const data=checked(await client.auth.signInWithOAuth({provider:'google',options:{redirectTo:callback(view),skipBrowserRedirect:!!options.popup,queryParams:options.email?{login_hint:options.email,prompt:'select_account'}:{}}}));return data.url;}
async function call(name,args=[]){
switch(name){
case 'apiSubscribeToOffers':
  return checked(await client.rpc('tazmany_subscribe_offers',{payload:args[0]}));
case 'apiListSessions':
  return checked(await client.rpc('tazmany_my_sessions',{action:'list'}));
case 'apiRevokeSession':
  return checked(await client.rpc('tazmany_my_sessions',{action:'revoke',target:args[1]}));
case 'apiReadMerchantContract':
case 'apiGenerateMerchantFrameworkContract':
case 'apiAcceptMerchantContract': {
  const action=name==='apiReadMerchantContract'?'read':name==='apiAcceptMerchantContract'?'accept':'generate';
  return checked(await client.rpc('tazmany_framework_ops',{action,payload:args[1]}));
}
case 'apiGetSandboxCheckoutConfig':return checked(await client.rpc('tazmany_checkout_test',{action:'config',payload:{}}));
case 'apiGetSandboxOrder':return checked(await client.rpc('tazmany_checkout_test',{action:'status',payload:{id:args[1]}}));
case 'apiGetSandboxReadiness':return call('apiCreateSandboxCheckout',[null,{action:'readiness'}]);
case 'apiTestWallet':return checked(await client.rpc('tazmany_checkout_test',{action:args[1],payload:args[2]||{}}));
case 'apiTestFinance':return checked(await client.rpc('tazmany_test_finance',{action:args[1],payload:args[2]||{}}));
case 'apiTestSettlement':return checked(await client.rpc('tazmany_test_settlement_ops',{action:args[1],payload:args[2]||{}}));
case 'apiCreateSandboxCheckout':{const s=checked(await client.auth.getSession());if(!s.session)fail({message:'AUTH_REQUIRED'});const r=await fetch('https://uwxaqhvnqhiaaeujkgqm.supabase.co/functions/v1/tazmany-mp-test-checkout',{method:'POST',headers:{Authorization:'Bearer '+s.session.access_token,apikey:"sb_publishable_kyKRkofTw7vYiZPoAju-Mw_966f58A_",'Content-Type':'application/json'},body:JSON.stringify(args[1])});const v=await r.json();if(!r.ok)fail({message:v.error||'CHECKOUT_FAILED'});return v;}
case 'apiGetPublicBootstrap':{const d=checked(await client.rpc('tazmany_s12_catalog'));return {...d,offers:(d.offers||[]).map(o=>({...o,categoryName:d.categories.find(c=>c.id===o.categoryId)?.name||'',districtLabel:'',normalPriceCents:o.regularPriceMinor,offerPriceCents:o.publicPriceMinor,publicPriceCents:o.publicPriceMinor,clubPriceCents:o.clubPriceMinor,discountPercent:Math.round(100*(1-o.publicPriceMinor/o.regularPriceMinor)),rating:0,reviewCount:0,tags:o.tags||[],lowStock:!o.editorial&&o.remainingStock<=10,publicCashbackPercent:1,clubCashbackPercent:3})),featuredMerchants:[],config:{features:{merchantAcquisitionPublic:true,checkoutEnabled:false,clubBillingEnabled:false},commerce:{orderReservationsEnabled:false,paymentsEnabled:false},auth:{googleEnabled:true,otpEnabled:true,termsVersion:'2026-08-27',privacyVersion:'2026-08-27'}}};}
case 'apiRequestEmailOtp':checked(await client.auth.signInWithOtp({email:args[0],options:{shouldCreateUser:args[3]!=='admin'&&args[4]!==false,emailRedirectTo:callback(args[3])}}));return {challengeId:'supabase-otp',emailMasked:args[0]};
case 'apiVerifyEmailOtp':checked(await client.auth.verifyOtp({email:args[0],token:args[2],type:'email'}));return session();
case 'apiGetSession':{const a=await session();if(!a)fail({message:'AUTH_REQUIRED'});return a}
case 'apiLogout':checked(await client.auth.signOut({scope:'local'}));return {loggedOut:true};
case 'apiGetMyProfile':return account('profile');
case 'apiSaveCustomerProfile':return account('save_profile',args[1]);
case 'apiGetCityPreferences':return checked(await client.rpc('tazmany_location_preferences',{action:'get'}));
case 'apiSaveCityPreferences':return checked(await client.rpc('tazmany_location_preferences',{action:'save',payload:args[1]}));
case 'apiGetRegistrationCatalog':return checked(await client.rpc('tazmany_registration_catalog'));
case 'apiGetMerchantWorkspace':{const w=await merchant('workspace');return {...w,geography:checked(await client.rpc('tazmany_geo_catalog'))};}
case 'apiSaveMerchantOnboarding':return merchant('save',args[1]);
case 'apiSaveMerchantBank':return merchant('save_bank',{bankAccount:args[1]});
case 'apiUploadMerchantDocument':return uploadDocument(args[1]);
case 'apiGetMerchantDashboard':{const d=await merchant('dashboard');return {...d,campaigns:await campaign('list')}}
case 'apiGetCampaignEditor':return campaign('editor',{id:args[1]});
case 'apiSaveCampaignDraft':return campaign('save',args[1]);
case 'apiSubmitCampaign':return campaign('submit',{id:args[1]});
case 'apiSetMerchantCampaignState':return campaign('state',{id:args[1],decision:args[2]});
case 'apiReviewCampaign':return campaign('review',{id:args[1],decision:args[2],reason:args[3],confirmed:args[2]==='APPROVE'});
case 'apiGetOfferDetails':{const d=await call('apiGetPublicBootstrap');const o=d.offers.find(x=>x.id===args[0]);if(!o)fail({message:'OFFER_NOT_AVAILABLE'});return o;}
case 'apiReviewMerchant':return merchant('review_merchant',{id:args[1],decision:args[2],reason:args[3],confirmed:args[2]==='APPROVE'});
case 'apiGetCustomerDashboard':{const d=await account('customer');return {...d,testData:checked(await client.rpc('tazmany_test_coupon_ops',{action:'customer',payload:{}}))};}
case 'apiGetTestCouponMerchant':return checked(await client.rpc('tazmany_test_coupon_ops',{action:'merchant',payload:{}}));
case 'apiRedeemTestCoupon':return checked(await client.rpc('tazmany_test_coupon_ops',{action:'redeem',payload:args[1]}));
case 'apiGetTestSettlementPreview':return checked(await client.rpc('tazmany_test_coupon_ops',{action:'finance',payload:args[1]||{}}));
case 'apiGetAdminModerationDashboard':{const d=await merchant('admin_dashboard');return {...d,campaigns:await campaign('queue')}}
default:throw {code:'NOT_MIGRATED',message:'Operación no habilitada todavía en esta versión de prueba.'};
}}
window.TazmanySupabase={call,session,google,downloadDocument};
})();
