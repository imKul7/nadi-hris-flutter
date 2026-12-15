import { createServer } from 'node:http';
import { existsSync, createReadStream, statSync } from 'node:fs';
import { resolve, extname, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawn, spawnSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';

process.chdir(fileURLToPath(new URL('../',import.meta.url)));
const host='127.0.0.1';
const origin='http://127.0.0.1:8311';
const root=resolve('build/web');
const types={'.html':'text/html; charset=utf-8','.js':'application/javascript','.mjs':'application/javascript',
  '.json':'application/json','.wasm':'application/wasm','.png':'image/png','.css':'text/css',
  '.svg':'image/svg+xml','.ttf':'font/ttf','.woff2':'font/woff2','.otf':'font/otf','.ico':'image/x-icon'};
function serve(req,res){
  try {
    if (!['GET','HEAD'].includes(req.method)) {res.writeHead(405).end();return;}
    const path=decodeURIComponent(new URL(req.url,origin).pathname);
    const file=resolve(root,'.'+(path==='/'?'/index.html':path));
    if(!file.startsWith(root+sep)||!statSync(file).isFile()) throw Error();
    res.writeHead(200,{'Content-Type':types[extname(file)]||'application/octet-stream','Cache-Control':'no-store'});
    if(req.method==='HEAD') res.end();
    else createReadStream(file).on('error',()=>res.destroy()).pipe(res);
  }catch{res.writeHead(404).end();}
}
async function main(){
  const [major,minor]=process.versions.node.split('.').map(Number);
  if(major<22 || (major===22&&minor<13)) throw Error('Gunakan Node.js 22.13+ atau 24 LTS.');
  if(!existsSync(resolve(root,'main.dart.js')) || process.argv.includes('--build')){
    const flags=['build','web','--no-web-resources-cdn','--dart-define=NADI_API_URL=http://127.0.0.1:3311','--dart-define=NADI_LAPTOP=true'];
    const win=process.platform==='win32';
    const build=spawnSync(win?'cmd.exe':'flutter',win?['/d','/c','flutter',...flags]:flags,{stdio:'inherit'});
    if(build.status!==0) throw Error('Build web gagal. Gunakan ZIP hasil Actions atau periksa Flutter SDK.');
  }
  Object.assign(process.env,{NADI_DB_DRIVER:'sqlite',NADI_HOST:host,NODE_ENV:'development',NADI_DEMO_SEED:'1'});
  delete process.env.NADI_FIREBASE_PROJECT_ID;
  delete process.env.NADI_SEED_PASSWORD;
  const {start}=await import('../server/src/server.mjs');
  const file=resolve('server/data',process.argv.includes('--new')?'laptop-'+randomUUID()+'.sqlite':'laptop.sqlite');
  const web=createServer(serve);
  await new Promise((ok,fail)=>web.once('error',fail).listen(8311,host,ok));
  const {server,db}=await start({port:3311,driver:'sqlite',dbFile:file,laptopDemo:true});
  const info=await (await fetch('http://127.0.0.1:3311/health')).json();
  if(info.storage!=='sqlite'||info.status!=='ok')throw Error('Server lokal belum siap.');
  console.log('NADI HRIS siap:',origin,'\nDatabase latihan:',file,'\nBiarkan jendela ini terbuka. Tekan Ctrl+C untuk berhenti.');
  if(process.platform==='win32' && !process.argv.includes('--no-open')){
    spawn('cmd.exe',['/d','/c','start','',origin],{stdio:'ignore'}).on('error',()=>console.log('Buka browser:',origin));
  }
  process.once('SIGINT',async()=>{web.close();server.close();await db.close();});
}
process.on('uncaughtException',fail);
function fail(e){
  console.error(e.code==='EADDRINUSE'?'Port 3311 atau 8311 sedang dipakai. Tutup terminal demo lama lalu coba lagi.':e.message);
  process.exit(1);
}
main().catch(fail);
