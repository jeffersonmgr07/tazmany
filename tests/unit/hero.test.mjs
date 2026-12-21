import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';

function setup(reduce=false){
  const nodes={}, root={dataset:{},querySelector:key=>nodes[key]??={
    matches:()=>false,setAttribute(name,v){this[name]=v}
  }};
  const env={window:{},document:{getElementById:()=>root,querySelector:()=>null},
    matchMedia:()=>({matches:reduce}),setInterval:cb=>{env.tick=cb},clearInterval:()=>{}};
  vm.runInNewContext(fs.readFileSync('assets/hero/slider.js','utf8'),env);
  return {...env.window.TazmanyHero,nodes,root,tick:()=>env.tick()};
}
const catalog=[
  ['0-medellin-guatape-y-pueblos-de-antioquia','USD',52900,47610],
  ['3-alitas_bbq','PEN',2490,2241],
  ['0-argentina-ba-iguazu-5d4n','USD',89000,80100]
].map(([id,currency,normalPriceCents,publicPriceCents])=>({
  id:'listing-'+id,currency,normalPriceCents,publicPriceCents,editorial:true
}));
test('Precios en soles sin reconversión ni cambios en campañas',()=>{
  const {price}=setup();
  const rows=catalog.map(price);
  assert.deepEqual(rows.map(o=>o.publicPriceCents),[164990,2190,277990]);
  for (const row of rows){
    assert.equal(row.currency,'PEN');
    assert.deepEqual(price(row),row);
    assert.ok(row.publicPriceCents<=row.normalPriceCents*.90);
    assert.equal(row.publicPriceCents,row.offerPriceCents);
  }
  for(const o of [{...catalog[1],sandboxOnly:true,publicPriceCents:300},
    {...catalog[0],editorial:false},{...catalog[1],id:'otro'}]) assert.equal(price(o),o);
});
test('Orden independiente del catálogo, pausa, apertura de ficha y vuelta al inicio',()=>{
  const {nodes,render,price,tick}=setup();
  let opened;
  render(catalog.map(price).reverse(),id=>opened=id,String);
  for (const [i,file] of ['guatape.jpg','jijunas.webp','iguazu.jpg'].entries()){
    assert.equal(nodes.img.src,'assets/hero/'+file);
    nodes['.feature-card'].onclick();
    assert.equal(opened,catalog[i].id);
    tick();
  }
  nodes['.feature-toggle'].onclick();
  tick();
  assert.equal(nodes['.feature-sale'].textContent,'164990');
  nodes['.feature-prev'].onclick();
  assert.equal(nodes['.feature-sale'].textContent,'277990');
});
test('Respeta movimiento reducido y retira las ofertas ausentes',()=>{
  const {nodes,render,price,tick,root}=setup(true);
  render(catalog.slice(1).map(price),()=>{},String);
  tick();
  assert.equal(nodes.img.src,'assets/hero/jijunas.webp');
  nodes['.feature-next'].onclick();
  assert.equal(nodes.img.src,'assets/hero/iguazu.jpg');
  render([],()=>{},String);
  assert.equal(root.hidden,true);
});
