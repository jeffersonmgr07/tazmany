function getMerchantDashboardForContext_(context) {
  var repository = getDataRepository_();
  var membership = repository.list('MERCHANT_USERS').find(function (item) {
    return item.user_id === context.user.id && item.status === 'ACTIVE';
  });
  var merchantId = membership ? membership.merchant_id : '';

  if (!merchantId) throw createPublicError_('MERCHANT_MEMBERSHIP_REQUIRED', 'Tu cuenta no está vinculada a un comercio activo.');
  var merchantRecord = repository.findById('MERCHANTS', merchantId);
  if (!merchantRecord || merchantRecord.status !== 'ACTIVE') throw createPublicError_('MERCHANT_UNAVAILABLE', 'El comercio no está disponible.');
  var campaigns = repository.list('CAMPAIGNS').filter(function (item) { return item.merchant_id === merchantId; });
  var coupons = repository.list('COUPONS').filter(function (item) { return item.merchant_id === merchantId; });
  var settlements = repository.list('SETTLEMENTS').filter(function (item) { return item.merchant_id === merchantId; });
  var now=Date.now();var today=Utilities.formatDate(new Date(now),TAZMANY_CONFIG.TIME_ZONE,'yyyy-MM-dd');
  var paidOrders=repository.list('ORDERS').filter(function(o){return o.status==='PAID'&&o.payment_status==='APPROVED'&&o.currency==='PEN';});
  var paidById=indexById_(paidOrders);var campaignById=indexById_(campaigns);
  var items=repository.list('ORDER_ITEMS').filter(function(i){return paidById[i.order_id]&&campaignById[i.campaign_id];});
  var payments=repository.list('PAYMENTS').filter(function(p){return p.status==='APPROVED'&&paidById[p.order_id];});
  var paymentByOrder={};payments.forEach(function(p){if(p.approved_at)paymentByOrder[p.order_id]=p.approved_at;});
  var dayKeys=[];for(var d=6;d>=0;d--)dayKeys.push(Utilities.formatDate(new Date(now-d*86400000),TAZMANY_CONFIG.TIME_ZONE,'yyyy-MM-dd'));
  var weekly=dayKeys.map(function(day){return items.reduce(function(sum,i){var at=paymentByOrder[i.order_id];return sum+(at&&Utilities.formatDate(new Date(at),TAZMANY_CONFIG.TIME_ZONE,'yyyy-MM-dd')===day?Number(i.total_cents||0):0);},0);});
  var branches=indexById_(repository.list('BRANCHES'));var couponIndex=indexById_(coupons);
  var redemptions=repository.list('COUPON_REDEMPTIONS').filter(function(r){return r.merchant_id===merchantId&&couponIndex[r.coupon_id]&&!r.reversed_at&&r.redeemed_at&&['REVERSED','CANCELLED'].indexOf(r.status)<0;}).sort(function(a,b){return new Date(b.redeemed_at)-new Date(a.redeemed_at);});
  return {
    demo: false,
    merchant: {
      id: merchantId, name: merchantRecord.trade_name, initials: initialsFromName_(merchantRecord.trade_name),
      plan: merchantRecord.onboarding_status === 'APROBADO' ? 'Comercio verificado' : merchantRecord.onboarding_status,
      branchCount: repository.list('BRANCHES').filter(function (item) { return item.merchant_id === merchantId && item.status === 'ACTIVE'; }).length
    },
    summary: {
      salesTodayCents: weekly[6],
      salesTotalCents: items.reduce(function(sum,i){return sum+Number(i.total_cents||0);},0),
      redemptionsToday: redemptions.filter(function(r){return Utilities.formatDate(new Date(r.redeemed_at),TAZMANY_CONFIG.TIME_ZONE,'yyyy-MM-dd')===today;}).length,
      activeCoupons: coupons.filter(function(c){return effectiveCouponStatus_(c,now)==='AVAILABLE';}).length,
      redeemedCoupons: coupons.filter(function(c){return effectiveCouponStatus_(c,now)==='REDEEMED';}).length,
      expiredCoupons: coupons.filter(function(c){return effectiveCouponStatus_(c,now)==='EXPIRED';}).length,
      soldCoupons: coupons.filter(function(c){return ['AVAILABLE','REDEEMED','EXPIRED'].indexOf(effectiveCouponStatus_(c,now))>=0;}).length,
      nextPayoutCents: settlements.filter(function (item) { return item.status === 'SCHEDULED'; }).reduce(function (sum, item) { return sum + Number(item.net_cents || 0); }, 0)
    },
    weeklySales: weekly, weeklySalesUnit: 'CENTS', weeklyLabels: dayKeys.map(function(day){return day.slice(8)+'/'+day.slice(5,7);}),
    campaigns: campaigns.map(function (campaign) {
      return {
        id: campaign.id, title: campaign.title, imageUrl: campaign.image_url, status: campaign.status, pauseSource: campaign.pause_source || '',
        sold: Number(campaign.inventory_sold || 0), inventory: Number(campaign.inventory_total || 0),
        revenueCents: items.filter(function(i){return i.campaign_id===campaign.id;}).reduce(function(sum,i){return sum+Number(i.total_cents||0);},0)
      };
    }),
    recentRedemptions: redemptions.slice(0,15).map(function(r){var c=couponIndex[r.coupon_id];return {code:'TAZ-•••-'+String(c.public_code||'').slice(-4),offer:(campaignById[c.campaign_id]||{}).title||'Cupón',branch:(branches[r.branch_id]||{}).name||'',time:Utilities.formatDate(new Date(r.redeemed_at),TAZMANY_CONFIG.TIME_ZONE,'dd/MM HH:mm')};})
  };
}

function getMerchantDashboardDemo_() {
  return getMerchantDashboardForContext_({ user: { id: 'user-merchant-owner' }, permissions: permissionsForRoles_(['MERCHANT_OWNER']) });
}
