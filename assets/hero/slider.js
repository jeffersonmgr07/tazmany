window.TazmanyHero = (() => {
  // Venta SUNAT del 20/12/2026, en milésimas de sol por dólar.
  const rate = 3478;
  const wings = 'listing-3-alitas_bbq';
  const slides = [
    ['listing-0-medellin-guatape-y-pueblos-de-antioquia','Guatapé y Medellín','6 días · 5 noches','guatape.jpg'],
    [wings,'Alitas BBQ','8 piezas con papas','jijunas.webp'],
    ['listing-0-argentina-ba-iguazu-5d4n','Iguazú y Buenos Aires','5 días · 4 noches','iguazu.jpg']
  ];
  function price(o) {
    if (!o.editorial || o.sandboxOnly) return o;
    const usd = o.currency === 'USD';
    if (!usd && !(o.id === wings && o.currency === 'PEN')) return o;
    const factor = usd ? rate : 1000;
    const regular = Math.round(o.normalPriceCents * factor / 1000);
    const max = Math.floor(o.publicPriceCents * factor / 1000);
    const step = usd ? 1000 : 100;
    const sale = Math.floor((max + 10) / step) * step - 10;
    const amount = sale > 0 ? sale : max;
    return {...o, currency:'PEN', normalPriceCents:regular, publicPriceCents:amount,
      offerPriceCents:amount, clubPriceCents:amount, regularPriceMinor:regular,
      publicPriceMinor:amount, clubPriceMinor:amount,
      discountPercent:Math.round(100*(1-amount/regular))};
  }
  let timer;
  function render(offers, openOffer, money) {
    const root = document.getElementById('featuredSlider');
    const list = slides.map(([id,name,info,file]) => ({
      offer:offers.find(o=>o.id===id && o.editorial && !o.sandboxOnly && o.currency==='PEN'),
      name,info,file
    })).filter(x=>x.offer);
    const key = JSON.stringify(list.map(({offer:o})=>[o.id,o.normalPriceCents,o.publicPriceCents,o.merchantName]));
    if(root.dataset.key===key) return;
    root.dataset.key=key;
    clearInterval(timer);
    root.hidden=!list.length;
    if(!list.length) return;
    const find = selector=>root.querySelector(selector);
    const card=find('.feature-card'), toggle=find('.feature-toggle');
    const controls=find('.feature-controls');
    controls.hidden=list.length<2;
    let index=0, paused=matchMedia('(prefers-reduced-motion: reduce)').matches;
    function show(next) {
      index=(next+list.length)%list.length;
      const {offer:o,name,info,file}=list[index];
      const img=find('img');
      img.src='assets/hero/'+file;
      img.alt=name;
      find('.feature-brand').textContent=o.merchantName;
      find('.feature-name').textContent=name;
      find('.feature-info').textContent=info;
      find('.feature-label').textContent=o.id===wings?'Por porción':'Desde · por persona';
      find('.feature-sale').textContent=money(o.publicPriceCents);
      find('del').textContent=money(o.normalPriceCents);
      find('.feature-saving').textContent='−'+o.discountPercent+'%';
      find('.feature-count').textContent=(index+1)+' / '+list.length;
      if (!matchMedia('(prefers-reduced-motion: reduce)').matches)
        card.animate?.([{opacity:.6,transform:'translateX(8px)'},{opacity:1,transform:'none'}],{duration:340});
    }
    function playState() {
      toggle.textContent=paused?'▶':'Ⅱ';
      toggle.setAttribute('aria-label',paused?'Reproducir ofertas':'Pausar ofertas');
      card.setAttribute('aria-live',paused?'polite':'off');
    }
    card.onclick=()=>openOffer(list[index].offer.id);
    toggle.onclick=()=>{paused=!paused;playState()};
    find('.feature-prev').onclick=()=>show(index-1);
    find('.feature-next').onclick=()=>show(index+1);
    show(0);
    playState();
    if(list.length>1) timer=setInterval(()=>{
      if(!paused && !document.hidden && !document.querySelector('dialog[open]') &&
        !card.matches(':hover,:focus')) show(index+1);
    },5500);
  }
  return {price,render};
})();
