import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
const read=name=>fs.readFileSync(new URL('../../src/'+name,import.meta.url),'utf8');
test('politica confirmada, preferencias y vigencia',()=>{
 const ctx=vm.createContext({});
 vm.runInContext(read('Config.gs')+'\n'+read('MarketplacePhase41.gs'),ctx);
 assert.equal(ctx.TAZMANY_CONFIG.COMMERCIAL_POLICY.COMMISSION_BASIS_POINTS,1000);
 assert.equal(ctx.TAZMANY_CONFIG.COMMERCIAL_POLICY.CASHBACK_VALIDITY_DAYS,180);
 assert.equal(ctx.TAZMANY_CONFIG.FEATURES.CHECKOUT_ENABLED,false);
 assert.equal(ctx.effectiveCouponStatus_({status:'AVAILABLE',expires_at:'2020-01-01'},Date.now()),'EXPIRED');
 assert.deepEqual(Array.from(ctx.readCityPreferences_({list:()=>[{user_id:'u',city_id:'city-arequipa',status:'ACTIVE'}]},{id:'u',city_id:'city-lima'}).cityIds),['city-lima','city-arequipa']);
});
test('control de acceso y moderacion de ofertas',()=>{
 const campaign={id:'c',merchant_id:'m',status:'PAUSADA',pause_source:'ADMIN'};
 const ctx=vm.createContext({getDataRepository_:()=>({findById:(table)=>table==='CAMPAIGNS'?campaign:{status:'ACTIVE',onboarding_status:'ACTIVO'}}),getMerchantMembershipForUser_:id=>({merchant_id:id==='owner'?'m':'other'}),createPublicError_:(code,msg)=>Object.assign(new Error(msg),{code}),nowIso_:()=>new Date().toISOString()});
 vm.runInContext(read('MarketplacePhase41.gs'),ctx);
 assert.throws(()=>ctx.setMerchantCampaignState_({user:{id:'other'}},'c','ARCHIVE'),{code:'CAMPAIGN_NOT_FOUND'});
 assert.throws(()=>ctx.setMerchantCampaignState_({user:{id:'owner'}},'c','RESUME'),{code:'REVIEW_REQUIRED'});
});
