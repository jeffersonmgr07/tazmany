(function(){
'use strict';
const countries={PE:'Perú',CO:'Colombia',CL:'Chile',MX:'México',AR:'Argentina',EC:'Ecuador',BO:'Bolivia',BR:'Brasil',VE:'Venezuela',SR:'Surinam',GF:'Guyana Francesa',GY:'Guyana',PA:'Panamá',PR:'Puerto Rico'};
const {provinces,districts}=window.TazmanyPeru;
const province=new Map(provinces.map(([id,region,name])=>[id,{id,region,name}]));
const byCode=new Map(districts.map(([code,id,name,lat,lon])=>[code,{code,id,name,lat,lon}]));
const places=[...byCode.values()];
const sort=(a,b)=>a[1].localeCompare(b[1],'es');
const regions=[...new Set(provinces.map(p=>p[1]))].map(r=>[r,r]).sort(sort);
const clean=s=>s.normalize('NFD').replace(/[\u0300-\u036f]/g,'').toLowerCase().trim();
const el=id=>document.getElementById(id);
const flag=code=>'assets/location/flags/'+code.toLowerCase()+'.svg';
function nearest(lat,lon){
  const inside=ring=>{
    let yes=false;
    for(let i=0,j=ring.length-1;i<ring.length;j=i++){
      const [x,y]=ring[i],[xx,yy]=ring[j];
      if((y>lat)!==(yy>lat)&&lon<(xx-x)*(lat-y)/(yy-y)+x)yes=!yes;
    }
    return yes;
  };
  const country=window.TazmanyBorders.find(([,rings])=>rings.some(inside))?.[0];
  if(country&&country!=='PE')return {country};
  let best,km=Infinity;
  for(const p of places){
    if(!Number.isFinite(p.lat)||!Number.isFinite(p.lon))continue;
    const distance=111*Math.hypot(p.lat-lat,(p.lon-lon)*Math.cos(lat*Math.PI/180));
    if(distance<km){best=p;km=distance}
  }
  if(km>(country==='PE'?80:18))return null;
  return {country:'PE',code:best.code};
}
function codesFor(loc){
  const previous=(loc?.districtCodes||[]).filter(code=>byCode.has(code));
  const ids=[...new Set([loc?.primaryCityId||loc?.cityId||'city-lima',...(loc?.cityIds||[])])];
  const fromId=id=>previous.find(code=>byCode.get(code).id===id)||places.find(p=>p.id===id)?.code;
  return [...new Set([fromId(ids[0]),...previous.filter(code=>ids.includes(byCode.get(code).id)),...ids.map(fromId)].filter(Boolean))].slice(0,30);
}
function locationOf(codes){
  const districtCodes=[...new Set(codes.filter(code=>byCode.has(code)))];
  const cityIds=[...new Set(districtCodes.map(code=>byCode.get(code).id))];
  return {countryCode:'PE',cityId:cityIds[0],cityIds,districtCodes};
}
function attach(sync){
  let extras=[],revision=0;
  function soon(code){
    el('futureFlag').src=flag(code);
    el('futureTitle').textContent='Próximamente en '+countries[code];
    el('futureText').textContent='Tazmany estará disponible pronto en '+countries[code]+'. Por ahora puedes explorar las ofertas de Perú.';
    if(!el('futureDialog').open)el('futureDialog').showModal();
  }
  function options(node,rows,value){
    node.replaceChildren(...rows.map(([id,name])=>new Option(name,id)));
    if(rows.some(r=>r[0]===value))node.value=value;
    sync(node);
  }
  function picker(prefix){
    const [country,region,city,district]=['Country','Region','City','District'].map(s=>el(prefix+s));
    options(country,Object.entries(countries),'PE');
    function districtsOf(code){
      const rows=places.filter(p=>p.id===city.value).map(p=>[p.code,p.name]).sort(sort);
      options(district,rows,code||places.find(p=>p.id===city.value)?.code);
    }
    function citiesOf(id,code){
      const rows=provinces.filter(p=>p[1]===region.value).map(p=>[p[0],p[2]]).sort(sort);
      options(city,rows,id||rows.find(r=>r[1]===region.value)?.[0]);
      districtsOf(code);
    }
    function set(code){
      const p=byCode.get(code)||byCode.get('150101');
      country.value='PE';sync(country);
      options(region,regions,province.get(p.id).region);
      citiesOf(p.id,p.code);
    }
    country.onchange=()=>{
      const value=country.value;
      if(value!=='PE'){country.value='PE';sync(country);soon(value)}
    };
    region.onchange=()=>citiesOf();
    city.onchange=()=>districtsOf();
    return {set,district};
  }
  const main=picker('location'),other=picker('interest');
  const info=el('locationStatus'),query=el('interestSearch'),results=el('interestResults');
  const primary=()=>main.district.value;
  function render(){
    const group=el('selectedInterests');
    group.replaceChildren();
    for(const code of extras){
      const item=byCode.get(code),btn=document.createElement('button');
      btn.type='button';btn.textContent=item.name+' · '+province.get(item.id).name+' ×';
      btn.setAttribute('aria-label','Quitar '+item.name);
      btn.onclick=()=>{extras=extras.filter(x=>x!==code);render()};
      group.append(btn);
    }
  }
  el('locationForm').addEventListener('change',()=>{
    revision++;info.textContent='';
    extras=extras.filter(c=>c!==primary());render();
  });
  el('addInterests').onclick=()=>{
    revision++;other.set(primary());query.value='';results.replaceChildren();el('interestStatus').textContent='';
    el('interestDialog').showModal();
  };
  query.oninput=()=>{
    const term=clean(query.value);results.replaceChildren();
    if(term.length<2)return;
    const matches=places.filter(p=>clean(p.name).includes(term)).sort((a,b)=>Number(clean(b.name)===term)-Number(clean(a.name)===term)).slice(0,8);
    if(!matches.length)results.textContent='Sin coincidencias. Prueba con otro nombre.';
    for(const p of matches){
      const b=document.createElement('button'),prov=province.get(p.id);
      b.type='button';b.textContent=[p.name,prov.name,prov.region].join(' · ');
      b.onclick=()=>{other.set(p.code);results.replaceChildren();query.value='';el('interestStatus').textContent=''};
      results.append(b);
    }
  };
  el('interestForm').onsubmit=e=>{
    e.preventDefault();
    const code=other.district.value,msg=el('interestStatus');
    if(!code||code===primary()||extras.includes(code)){msg.textContent='Esa ubicación ya está seleccionada.';return}
    if(extras.length>=29){msg.textContent='Puedes guardar hasta 30 ubicaciones en total.';return}
    extras.push(code);render();el('interestDialog').close();
  };
  function reset(loc){
    revision++;
    const [first,...rest]=codesFor(loc);
    main.set(first);extras=rest;render();info.textContent='';
  }
  function detect(){
    const rev=++revision;
    if(!navigator.geolocation){info.textContent='Selecciona tu ubicación manualmente.';return}
    info.textContent='Buscando tu ubicación…';
    const current=()=>rev===revision&&el('locationDialog').open;
    navigator.geolocation.getCurrentPosition(({coords})=>{
      if(!current())return;
      const place=nearest(coords.latitude,coords.longitude);
      if(!place){info.textContent='No pudimos ubicarte con precisión. Elige tu distrito.';return}
      if(place.country!=='PE'){info.textContent='';soon(place.country);return}
      main.set(place.code);extras=extras.filter(c=>c!==place.code);render();
      info.textContent='Ubicación aproximada. Confirma tu distrito antes de continuar.';
    },()=>{if(current())info.textContent='No pudimos detectar tu ubicación. Puedes elegirla manualmente.'},{timeout:9000,maximumAge:120000});
  }
  return {reset,detect,selection:()=>locationOf([primary(),...extras])};
}
window.TazmanyLocation={attach,nearest,countries,codesFor,locationOf,flag,label:code=>byCode.get(code)?.name};
})();
