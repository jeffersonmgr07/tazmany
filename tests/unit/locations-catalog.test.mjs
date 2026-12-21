import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
const ctx=vm.createContext({window:{}});
for(const name of ['countries','peru','picker'])vm.runInContext(fs.readFileSync('assets/location/'+name+'.js','utf8'),ctx);
const api=ctx.window.TazmanyLocation;
const {provinces,districts}=ctx.window.TazmanyPeru;
test('14 países con bandera y límites para sugerencias',()=>{
  assert.equal(Object.keys(api.countries).length,14);
  for(const code of Object.keys(api.countries)){
    assert.ok(fs.readFileSync(api.flag(code),'utf8').includes('<svg'));
    assert.ok(ctx.window.TazmanyBorders.some(([iso])=>iso===code));
  }
});
test('todas las provincias tienen distritos y los ubigeos son únicos',()=>{
  assert.equal(new Set(provinces.map(p=>p[1])).size,25);
  assert.equal(provinces.length,196);
  assert.equal(new Set(districts.map(r=>r[0])).size,1893);
  for(const [id] of provinces)assert.ok(districts.some(r=>r[1]===id));
  assert.equal(api.codesFor(null)[0],'150101');
});
test('sugerencias locales, países próximos y posición desconocida',()=>{
  assert.equal(api.nearest(-12.12,-77.03).code,'150122');
  assert.equal(api.nearest(-6.49,-76.36).code,'220901');
  assert.equal(api.nearest(4.71,-74.07).country,'CO');
  assert.equal(api.nearest(-33.45,-70.65).country,'CL');
  assert.equal(api.nearest(0,0),null);
});
test('varios distritos por provincia sin duplicar la provincia',()=>{
  const saved=api.locationOf(['150123','150122','080101','150123']);
  assert.equal(saved.cityId,'city-lima');
  assert.equal(saved.cityIds.length,2);
  assert.equal(api.codesFor(saved).join(','),'150123,150122,080101');
});
test('precios base positivos y 68 fichas distintas',()=>{
  const sql=fs.readFileSync('supabase/migrations/20261221003907_tazmany_locations_and_editorial_catalog.sql','utf8');
  const rows=JSON.parse(sql.split('$items$')[1]);
  assert.equal(new Set(rows.map(r=>r.id)).size,68);
  assert.ok(rows.every(r=>Number.isInteger(r.regularPriceMinor)&&r.regularPriceMinor>0));
  assert.deepEqual(rows.filter(r=>r.merchantName==='My Cusco Trip').map(r=>Math.round(r.regularPriceMinor*.90)),[56250,65700,76950]);
  assert.match(sql,/333,300,300/);
  assert.match(sql,/round\(base_minor\*0\.90\)/);
});
