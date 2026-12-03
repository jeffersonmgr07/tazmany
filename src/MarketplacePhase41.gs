// Incremento 4.1: operaciones comerciales y preferencias sin habilitar cobros.
function currencyForCity_(repository, cityId) {
  var city=repository.findById('CITIES',cityId);
  if(!city || city.status!=='ACTIVE')throw createPublicError_('INVALID_CITY','Selecciona una ciudad habilitada.');
  var country=repository.list('COUNTRIES').find(function(c){return c.iso_code===city.country_code && c.status==='ACTIVE';});
  if(!country || !/^[A-Z]{3}$/.test(String(country.currency||'')))throw createPublicError_('MARKET_NOT_ENABLED','El país no está habilitado.');
  return {cityId:city.id,cityName:city.name,countryCode:country.iso_code,currency:country.currency,locale:country.locale||'es-PE',minorUnits:country.currency_minor_units===''||country.currency_minor_units==null?2:Number(country.currency_minor_units)};
}
function resolveDistrictCity_(districtId){
  var repo=getDataRepository_();var district=repo.findById('DISTRICTS',districtId);
  if(!district||district.status!=='ACTIVE')throw createPublicError_('INVALID_DISTRICT','Selecciona un distrito habilitado.');
  var market=currencyForCity_(repo,district.city_id);
  if(market.countryCode!=='PE')throw createPublicError_('MARKET_NOT_ENABLED','El distrito no pertenece a un mercado habilitado.');
  return market.cityId;
}
function invalidatePublicCatalog_(repository){
  var keys=['public-bootstrap-v2-all'];repository.list('CITIES').forEach(function(c){keys.push('public-bootstrap-v2-'+c.id);});
  CacheService.getScriptCache().removeAll(keys);
}
function apiSetMerchantCampaignState(sessionToken,campaignId,action,idempotencyKey){
  return executeApi_(function(){
    var context=requirePermission_(sessionToken,'merchant.campaigns.manage');
    var id=assertSafeId_(campaignId,'campaignId');var command=validateEnum_(action,['PAUSE','RESUME','ARCHIVE'],'acción');
    return runIdempotent_('campaign-state:'+context.user.id,idempotencyKey,{id:id,action:command},function(){return setMerchantCampaignState_(context,id,command);});
  });
}
function setMerchantCampaignState_(context,id,action){
  var repo=getDataRepository_();var membership=getMerchantMembershipForUser_(context.user.id);var campaign=repo.findById('CAMPAIGNS',id);
  if(!membership||!campaign||campaign.merchant_id!==membership.merchant_id)throw createPublicError_('CAMPAIGN_NOT_FOUND','No encontramos esa campaña.');
  var merchant=repo.findById('MERCHANTS',membership.merchant_id);
  if(!merchant||merchant.status!=='ACTIVE'||['APROBADO','ACTIVO'].indexOf(String(merchant.onboarding_status))<0)throw createPublicError_('MERCHANT_NOT_APPROVED','El comercio debe estar aprobado.');
  var previous=String(campaign.status);var now=nowIso_();
  if(action==='PAUSE'){
    if(['ACTIVA','PROGRAMADA'].indexOf(previous)<0)throw createPublicError_('INVALID_CAMPAIGN_STATE','Esta oferta no puede pausarse.');
    campaign.status='PAUSADA';campaign.pause_source='MERCHANT';
  }else if(action==='RESUME'){
    var version=campaign.published_version_id&&repo.findById('CAMPAIGN_VERSIONS',campaign.published_version_id);
    if(previous!=='PAUSADA'||campaign.pause_source!=='MERCHANT'||!version||version.campaign_id!==id||version.status!=='APPROVED')throw createPublicError_('REVIEW_REQUIRED','Solo puedes reactivar una versión aprobada que hayas pausado tú.');
    assertAcceptedMerchantContract_(repo,membership.merchant_id);
    var next=resolveApprovedCampaignStatus_(campaign.sales_start_at,campaign.sales_end_at,campaign.inventory_total,campaign.inventory_sold,now);
    if(['ACTIVA','PROGRAMADA'].indexOf(next)<0)throw createPublicError_('OFFER_ENDED','La oferta está vencida o agotada.');
    campaign.status=next;campaign.pause_source='';
  }else if(action==='ARCHIVE'){
    if(['BORRADOR','RECHAZADA','CAMBIOS_SOLICITADOS','ACTIVA','PROGRAMADA','PAUSADA','AGOTADA','FINALIZADA'].indexOf(previous)<0)throw createPublicError_('INVALID_CAMPAIGN_STATE','No puedes archivar esta oferta en su estado actual.');
    campaign.status='ARCHIVADA';
  }else throw createPublicError_('INVALID_ACTION','Acción inválida.');
  campaign.updated_at=now;campaign.version=Number(campaign.version||0)+1;
  repo.upsert('CAMPAIGNS',[campaign]);invalidatePublicCatalog_(repo);
  appendAuditEvent_({actor_user_id:context.user.id,action:'MERCHANT_CAMPAIGN_'+action,entity_type:'CAMPAIGN',entity_id:id,metadata_json:JSON.stringify({previous:previous,status:campaign.status})});
  return {id:id,status:campaign.status};
}
function apiGetCityPreferences(sessionToken){
  return executeApi_(function(){var ctx=requirePermission_(sessionToken,'customer.profile.read');return readCityPreferences_(getDataRepository_(),ctx.user);});
}
function readCityPreferences_(repo,user){
  var ids=repo.list('USER_CITY_PREFERENCES').filter(function(p){return p.user_id===user.id&&p.status==='ACTIVE';}).map(function(p){return p.city_id;});
  var primary=user.city_id||TAZMANY_CONFIG.DEFAULT_CITY_ID;return {primaryCityId:primary,cityIds:[primary].concat(ids.filter(function(id){return id!==primary;}))};
}
function apiSaveCityPreferences(sessionToken,payload,idempotencyKey){
  return executeApi_(function(){
    var ctx=requirePermission_(sessionToken,'customer.profile.write');payload=payload||{};
    var primary=assertSafeId_(payload.primaryCityId,'primaryCityId');
    var ids=[primary].concat(Array.isArray(payload.cityIds)?payload.cityIds:[]).map(function(id){return assertSafeId_(id,'cityId');}).filter(function(id,i,a){return a.indexOf(id)===i;});
    if(ids.length>30)throw createPublicError_('CITY_LIMIT','Selecciona hasta 30 ciudades.');
    return runIdempotent_('city-preferences:'+ctx.user.id,idempotencyKey,{primaryCityId:primary,cityIds:ids},function(){
      var repo=getDataRepository_();ids.forEach(function(id){currencyForCity_(repo,id);});
      var now=nowIso_();var rows=repo.list('USER_CITY_PREFERENCES').filter(function(r){return r.user_id===ctx.user.id;});
      var byCity={};rows.forEach(function(r){r.status='INACTIVE';r.is_primary=false;r.updated_at=now;r.version=Number(r.version||0)+1;byCity[r.city_id]=r;});
      ids.forEach(function(id){var r=byCity[id]||{id:Utilities.getUuid(),user_id:ctx.user.id,city_id:id,created_at:now,version:0};r.status='ACTIVE';r.is_primary=id===primary;r.updated_at=now;r.version=Number(r.version||0)+1;byCity[id]=r;});
      repo.upsert('USER_CITY_PREFERENCES',Object.keys(byCity).map(function(id){return byCity[id];}));
      var user=repo.findById('USERS',ctx.user.id);user.city_id=primary;user.updated_at=now;user.version=Number(user.version||0)+1;repo.upsert('USERS',[user]);invalidateCustomerDashboardCache_(user.id);
      return readCityPreferences_(repo,user);
    });
  });
}
function effectiveCouponStatus_(coupon,now){
  if(coupon.status==='AVAILABLE' && coupon.expires_at && new Date(coupon.expires_at).getTime()<=now)return 'EXPIRED';
  return String(coupon.status);
}
function setupTazmanyPhase41(){
  return withScriptLock_(function(){
    var ss=getMasterSpreadsheet_();['CAMPAIGNS','COUNTRIES','CASHBACK_LEDGER','USER_CITY_PREFERENCES'].forEach(function(name){ensureSheet_(ss,name,TAZMANY_SCHEMA[name]);});
    var repo=getDataRepository_();invalidatePublicCatalog_(repo);
    return {ok:true,commercialPolicy:TAZMANY_CONFIG.COMMERCIAL_POLICY,checkoutEnabled:false};
  });
}
