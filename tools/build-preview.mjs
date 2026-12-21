import fs from 'node:fs';
import path from 'node:path';
import {resources,validate} from './validate-project.mjs';

const target=process.env.TAZMANY_BUILD_TARGET || 'preview';
if (!['preview','github'].includes(target)) throw Error('Destino desconocido');
validate();
// Only this generated subdirectory belongs to the build. Keep historical dist files intact.
const out=path.join('dist',target);
if (fs.existsSync('dist') && fs.lstatSync('dist').isSymbolicLink()) throw Error('dist inválido');
fs.rmSync(out,{recursive:true,force:true});
for (const name of resources) {
  const dest=path.join(out,name);
  fs.mkdirSync(path.dirname(dest),{recursive:true});
  fs.copyFileSync(name,dest);
}
fs.writeFileSync(path.join(out,'.nojekyll'),'');
validate(out);
console.log('Sitio Supabase generado en '+out);
