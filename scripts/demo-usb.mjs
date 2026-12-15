// Android classroom build. No Firebase project, production credentials or primary DB.
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { randomUUID } from 'node:crypto';

const root = fileURLToPath(new URL('../', import.meta.url));
process.chdir(root);
const args = new Set(process.argv.slice(2));
const port = 3311;
const address = 'http://127.0.0.1:3311';
const testOnly = args.has('--check');
const serverOnly = args.has('--server-only');
const windows = process.platform === 'win32';
const sdk = process.env.ANDROID_HOME || process.env.ANDROID_SDK_ROOT ||
  join(process.env.LOCALAPPDATA || '', 'Android', 'Sdk');
const binary = join(sdk, 'platform-tools', windows ? 'adb.exe' : 'adb');
const adb = existsSync(binary) ? binary : 'adb';

function run(command, params, capture = false) {
  const r = spawnSync(command, params, {encoding:'utf8', stdio:capture ? 'pipe' : 'inherit'});
  if (r.error || r.status !== 0) {
    throw new Error(r.error?.message || r.stderr || command+' gagal. Periksa pesan di atas.');
  }
  return r.stdout;
}

function build() {
  process.env.NADI_CLASSROOM_BUILD = '1';
  const flags = ['build','apk','--debug','--dart-define=NADI_API_URL='+address,
    '--dart-define=NADI_CLASSROOM=true'];
  if (windows) run('cmd.exe', ['/d','/c','flutter', ...flags]);
  else run('flutter',flags);
}

async function main() {
  if (args.has('--build-only')) { build(); return; }
  const {env} = process;
  env.NODE_ENV = 'development';
  env.NADI_DB_DRIVER = 'sqlite';
  env.NADI_HOST = '127.0.0.1';
  env.NADI_DEMO_SEED = '1';
  delete env.NADI_FIREBASE_PROJECT_ID;
  delete env.NADI_SEED_PASSWORD;
  const {start} = await import('../server/src/server.mjs');
  const file = testOnly ? ':memory:' : resolve('server/data',args.has('--new')
    ? 'kelas-'+randomUUID()+'.sqlite' : 'kelas.sqlite');
  let serial;
  if (!testOnly && !serverOnly) {
    const devices = run(adb,['devices'],true).split(/\r?\n/)
      .filter(line=>/^\S+\s+device$/.test(line.trim()) && !line.startsWith('emulator-'));
    if (devices.length!==1) throw new Error('Hubungkan satu HP Android. Aktifkan USB debugging dan izinkan laptop di HP.');
    serial = devices[0].split(/\s/)[0];
    if (!args.has('--reuse')) build();
  }
  const {server,db,port:bound} = await start({dbFile:file,driver:'sqlite',port:testOnly ? 0 : port});
  try {
    const health = await (await fetch('http://127.0.0.1:'+bound+'/health')).json();
    if (health.status!=='ok'||health.storage!=='sqlite') throw new Error('API kelas belum siap');
    console.log('NADI HRIS API aktif. SQLite:',file);
    if (testOnly) { server.close(); await db.close(); return; }
    if (serial) {
      const device = (...params)=>run(adb,['-s',serial,...params]);
      device('reverse','tcp:3311','tcp:3311');
      if (!args.has('--reuse')) device('install','-r','build/app/outputs/flutter-apk/app-debug.apk');
      device('shell','am','start','-n','com.imkul7.nadihris.kelas/com.imkul7.nadihris.MainActivity');
    }
    console.log('Biarkan terminal dan kabel USB terhubung. Ctrl+C untuk berhenti.');
    process.once('SIGINT',async()=>{
      if (serial) spawnSync(adb,['-s',serial,'reverse','--remove','tcp:3311']);
      server.close();
      await db.close();
    });
  } catch (error) {
    server.close();
    await db.close();
    throw error;
  }
}
main().catch(error=>{console.error(error.message);process.exitCode=1;});
