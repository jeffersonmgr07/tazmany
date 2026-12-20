import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {execFileSync} from 'node:child_process';
import {resources,validate} from '../../tools/validate-project.mjs';

const source=fs.readFileSync('supabase-preview-adapter.js','utf8');
function adapter(rpc) {
  const window={supabase:{createClient:()=>({rpc})}};
  vm.runInNewContext(source,{window});
  return window.TazmanySupabase.call;
}
for(const [name,args,fn,params] of [
  ['apiSubscribeToOffers',[{marketingConsent:true}],'subscribe_offers',{payload:{marketingConsent:true}}],
  ['apiListSessions',['local'],'my_sessions',{action:'list'}],
  ['apiRevokeSession',['local','other'],'my_sessions',{action:'revoke',target:'other'}],
  ...[['ReadMerchantContract','read'],['GenerateMerchantFrameworkContract','generate'],['AcceptMerchantContract','accept']].map(([key,action])=>{
    const payload={merchantId:'merchant',accepted:true,hash:'version',contractId:'doc'};
    return ['api'+key,['local',payload],'framework_ops',{action,payload}];
  })
]) test(name+' usa la RPC y los argumentos correctos',async()=>{
  let called=0;
  const call=adapter(async (method,data)=>{
    called++;
    assert.equal(method,'tazmany_'+fn);
    assert.deepEqual(JSON.parse(JSON.stringify(data)),params);
    return {data:'ok'};
  });
  assert.equal(await call(name,args),'ok');
  assert.equal(called,1);
});
test('no presenta un error de Supabase como aceptación', async()=>{
  await assert.rejects(adapter(()=>({error:{message:'INVALID_CONTRACT'}}))('apiAcceptMerchantContract',[]),
    e=>e.code==='INVALID_CONTRACT');
});
test('ambos destinos conservan la raíz y excluyen archivos privados',t=>{
  const root=fs.mkdtempSync(path.join(os.tmpdir(),'tazmany-'));
  t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
  for(const file of resources){
    fs.mkdirSync(path.dirname(path.join(root,file)),{recursive:true});
    fs.copyFileSync(file,path.join(root,file));
  }
  const original=fs.readFileSync('index.html');
  for(const target of ['github','preview']){
    const out=path.join(root,'dist',target);
    fs.mkdirSync(out,{recursive:true});
    fs.writeFileSync(path.join(out,'stale.txt'),'old');
    execFileSync(process.execPath,[path.resolve('tools/build-preview.mjs')],{cwd:root,
      env:{...process.env,TAZMANY_BUILD_TARGET:target,TAZMANY_API_BASE_URL:'https://old.example'}});
    validate(out);
    assert.deepEqual(fs.readFileSync(path.join(root,'index.html')),original);
    assert.deepEqual(fs.readFileSync(path.join(out,'index.html')),original);
    assert.equal(fs.existsSync(path.join(out,'stale.txt')),false);
  }
  fs.appendFileSync(path.join(root,'supabase-preview.html'),'obsolete');
  assert.throws(()=>validate(root),/OAuth/);
});

test('el diálogo acepta únicamente el documento devuelto y el cierre excluye la sesión actual',async()=>{
  const html=fs.readFileSync('index.html','utf8');
  const nodes={};
  const button={dataset:{revokeSession:'other'},closest:()=>({remove(){button.removed=true}})};
  const document={getElementById:id=>nodes[id]??={showModal(){},querySelectorAll:()=>[button]}};
  const calls=[];
  const ctx=vm.createContext({document,window:{confirm:()=>true},sessionToken:()=>'',deviceLabel:()=>'PC',
    state:{merchantWorkspace:{merchant:{id:'m'}}},setStatus(){},date:()=>'',closeProfileMenu(){},
    hydrateIcons(){},escapeHtml:String,showToast(){},callServerStrict:adapter(async(method,data)=>{
      calls.push(data);
      if(data.action==='list')return {data:[{id:'here',current:true},{id:'other',current:false}]};
      return {data:{hash:'abc',document:'Comercio <texto>',id:'doc',accepted:data.action==='accept'}};
    })});
  const section=(a,b)=>html.slice(html.indexOf(a),html.indexOf(b,html.indexOf(a)));
  vm.runInContext(section('let currentContract=', 'async function loadAdmin(')+
    section('async function openSessionsDialog()', 'function handleProtectedError('),ctx);
  await ctx.generateContract();
  assert.match(nodes.contractState.textContent,/Comercio <texto>/);
  assert.equal(nodes.acceptContractButton.disabled,false);
  await ctx.acceptContract();
  assert.equal(calls[1].payload.hash,'abc');
  assert.equal(calls[1].payload.contractId,'doc');
  assert.equal(nodes.acceptContractButton.disabled,true);
  await ctx.openSessionsDialog();
  assert.doesNotMatch(nodes.sessionsList.innerHTML,/data-revoke-session="here"/);
  assert.match(nodes.sessionsList.innerHTML,/data-revoke-session="other"/);
  await button.onclick();
  assert.equal(calls.at(-1).target,'other');
  assert.equal(button.removed,true);
});
