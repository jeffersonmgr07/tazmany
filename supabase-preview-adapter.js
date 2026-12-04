/* Isolated preview; the project publishable key is intended for browser use. */
(function(){
'use strict';
if(!window.supabase){window.TazmanySupabase={unavailable:true};return;}
const client=window.supabase.createClient('https://uwxaqhvnqhiaaeujkgqm.supabase.co',"sb_publishable_kyKRkofTw7vYiZPoAju-Mw_966f58A_",{auth:{storageKey:'tazmany-supabase-preview-auth',persistSession:true,autoRefreshToken:true,detectSessionInUrl:true,flowType:'pkce'}});
const errors={AUTH_REQUIRED:'Inicia sesión con un correo confirmado.',FORBIDDEN:'Acceso restringido.',INVALID_PROFILE:'Revisa nombres y teléfono.',INVALID_CITY:'Selecciona una ciudad disponible.',INVALID_CITIES:'Revisa tus ciudades de interés.',CITY_LIMIT:'Selecciona hasta 30 ciudades.',LEGAL_ACCEPTANCE_REQUIRED:'Acepta los términos y privacidad.',INVALID_MERCHANT_PROFILE:'Revisa los datos comerciales.',INVALID_MARKET:'Selecciona una categoría y ciudad válidas.',VERIFICATION_NOT_ENABLED:'El envío del expediente requiere la próxima fase.',MERCHANT_PROFILE_LOCKED:'No puedes editar este expediente.',email_address_not_authorized:'El correo de prueba solo admite direcciones autorizadas del equipo.',provider_disabled:'Google todavía no está habilitado en Supabase.'};
function fail(e){const msg=String(e?.message||'');throw {code:msg==='AUTH_REQUIRED'?msg:e?.code||msg,message:errors[msg]||errors[e?.code]||'No se pudo completar la operación. Revisa tus datos o la configuración de acceso.'};}
function checked(r){if(r.error)fail(r.error);return r.data}
async function account(action,payload={}){return checked(await client.rpc('tazmany_account',{action,payload}));}
async function session(){const d=checked(await client.auth.getSession());if(!d.session)return null;return {...await account('session'),sessionToken:'supabase-preview-session'};}
function callback(view){const u=new URL(location.pathname,location.origin);if(['merchant','customer','admin'].includes(view))u.searchParams.set('view',view);return u.href;}
async function google(view){checked(await client.auth.signInWithOAuth({provider:'google',options:{redirectTo:callback(view)}}));}
async function call(name,args=[]){
switch(name){
case 'apiGetPublicBootstrap':{const d=checked(await client.rpc('tazmany_catalog'));return {...d,offers:(d.offers||[]).map(o=>({...o,categoryName:d.categories.find(c=>c.id===o.categoryId)?.name||'',districtLabel:'',normalPriceCents:o.regularPriceMinor,offerPriceCents:o.publicPriceMinor,publicPriceCents:o.publicPriceMinor,clubPriceCents:o.clubPriceMinor,discountPercent:Math.round(100*(1-o.publicPriceMinor/o.regularPriceMinor)),rating:0,reviewCount:0,tags:[],lowStock:o.remainingStock<=10,publicCashbackPercent:1,clubCashbackPercent:3})),featuredMerchants:[],config:{features:{merchantAcquisitionPublic:true,checkoutEnabled:false,clubBillingEnabled:false},commerce:{orderReservationsEnabled:false,paymentsEnabled:false},auth:{googleEnabled:true,otpEnabled:true,termsVersion:'2026-08-27',privacyVersion:'2026-08-27'}}};}
case 'apiRequestEmailOtp':checked(await client.auth.signInWithOtp({email:args[0],options:{shouldCreateUser:true,emailRedirectTo:callback(args[3])}}));return {challengeId:'supabase-otp',emailMasked:args[0]};
case 'apiVerifyEmailOtp':checked(await client.auth.verifyOtp({email:args[0],token:args[2],type:'email'}));return session();
case 'apiGetSession':{const a=await session();if(!a)fail({message:'AUTH_REQUIRED'});return a}
case 'apiLogout':checked(await client.auth.signOut({scope:'local'}));return {loggedOut:true};
case 'apiGetMyProfile':return account('profile');
case 'apiSaveCustomerProfile':return account('save_profile',args[1]);
case 'apiGetCityPreferences':return account('preferences');
case 'apiSaveCityPreferences':return account('save_preferences',args[1]);
case 'apiGetMerchantWorkspace':return account('merchant');
case 'apiSaveMerchantOnboarding':return account('save_merchant',args[1]);
case 'apiGetCustomerDashboard':return account('customer');
case 'apiGetAdminModerationDashboard':return account('admin');
default:throw {code:'NOT_MIGRATED',message:'Operación no habilitada todavía en esta versión de prueba.'};
}}
window.TazmanySupabase={call,session,google};
})();
