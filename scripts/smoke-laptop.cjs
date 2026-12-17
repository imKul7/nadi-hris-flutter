const puppeteer = require('puppeteer-core');
const assert = require('node:assert/strict');
(async () => {
  const browser = await puppeteer.launch({executablePath:'/usr/bin/google-chrome',headless:true,
    args:['--no-sandbox','--enable-unsafe-swiftshader']});
  try {
    const page = await browser.newPage();
    page.on('pageerror',e=>console.log(e.message));
    page.on('requestfailed',r=>console.log('Failure', r.url().slice(0,100)));
    await page.setRequestInterception(true);
    page.on('request',req=>/^https?:/.test(req.url())&&!req.url().startsWith('http://127.0.0.1:')?req.abort():req.continue());
    await page.goto('http://127.0.0.1:8311/');
    await page.waitForFunction(()=>document.querySelector('flutter-view')?.shadowRoot?.querySelector('canvas') ||
      document.querySelector('flutter-view canvas') || document.querySelector('flt-glass-pane')?.shadowRoot?.querySelector('canvas'),
      {timeout:45000});
    const summary = await page.evaluate(async()=>{
      const base='http://127.0.0.1:3311';
      const health=await(await fetch(base+'/health')).json();
      const roles=[];
      for (const name of ['raka','maya','dimas','nadia']) {
        const login=await(await fetch(base+'/api/login',{method:'POST',headers:{'Content-Type':'application/json'},
          body:JSON.stringify({email:name+'@nadi.test',password:'NadiDemo!2026'})})).json();
        const dash=await fetch(base+'/api/dashboard',{headers:{Authorization:'Bearer '+login.token}});
        if (!dash.ok) throw Error('Dashboard '+name);
        roles.push(login.user.role);
      }
      return {roles,storage:health.storage};
    });
    assert.deepEqual(summary,{roles:['karyawan','manajer','kepala_departemen','hrd'],storage:'sqlite'});
    console.log('Flutter rendered locally. Browser API login and dashboard for 4 roles OK.');
  } finally {await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
