import fs from 'node:fs';
import vm from 'node:vm';
import path from 'node:path';
import {pathToFileURL} from 'node:url';

export const resources = [
  'assets/hero/slider.js','assets/hero/slider.css','assets/hero/guatape.jpg','assets/hero/jijunas.webp','assets/hero/iguazu.jpg',
  'assets/location/LICENSE.txt','assets/location/peru.js','assets/location/countries.js','assets/location/picker.js',
  ...'pe co cl mx ar ec bo br ve sr gf gy pa pr'.split(' ').map(code=>'assets/location/flags/'+code+'.svg'),
  'index.html', 'supabase-preview.html', 'supabase-preview-adapter.js',
  'admin/index.html', 'negocios/index.html', 'privacidad.html', 'terminos.html',
  'assets/legal.css', 'assets/brand/tazmany-logo.png', 'assets/brand/tazmany-isotipo.png',
  'assets/vendor/qrcode-generator-2.0.4.js', 'assets/vendor/qrcode-generator-LICENSE.txt', 'CNAME'
];
export function validate(root = '.') {
  const read = name => fs.readFileSync(path.join(root,name),'utf8');
  for (const name of resources) {
    const file=fs.lstatSync(path.join(root,name));
    if (!file.isFile() || !file.size) throw Error('Recurso inválido: '+name);
  }
  const html=read('index.html');
  if (html!==read('supabase-preview.html')) throw Error('La vista OAuth debe coincidir con index.html');
  const config=JSON.parse(html.match(/window\.TAZMANY_CONFIG\s*=\s*(\{.*?\});/s)?.[1] || 'null');
  const adapter=read('supabase-preview-adapter.js');
  if (config?.environment!=='supabase-sandbox' || config.isStaticPreview!==false ||
      !/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(config.apiBaseUrl) ||
      !adapter.includes("createClient('"+config.apiBaseUrl+"'") ||
      config.features.checkoutEnabled!==false || config.features.clubBillingEnabled!==false ||
      config.commerce.paymentsEnabled!==false) throw Error('Configuración Supabase sandbox inválida');
  for (const name of ['supabase-preview-adapter.js','assets/vendor/qrcode-generator-2.0.4.js']) {
    if (!html.includes('src="'+name)) throw Error('Script ausente: '+name);
    new vm.Script(read(name),{filename:name});
  }
  if (!html.includes('@supabase/supabase-js@') || /<\?!=/.test(html) ||
      read('CNAME').trim()!=='tazmany.com') throw Error('Sitio incompleto');
  for (const [,js] of html.matchAll(/<script>([\s\S]*?)<\/script>/g)) new vm.Script(js);
  for (const [portal,view] of [['admin','admin'],['negocios','merchant']]) {
    if (!read(portal+'/index.html').includes('/?view='+view)) throw Error('Portal inválido: '+portal);
  }
}
if (process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href) {
  validate();
  console.log('Sitio Supabase verificado');
}
