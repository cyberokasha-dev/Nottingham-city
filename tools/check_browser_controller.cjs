const { chromium } = require('playwright');
const http = require('http');
const fs = require('fs');
const path = require('path');
const assert = require('node:assert/strict');
const base = path.resolve(__dirname, '../build/web');
const server = http.createServer((req, res) => {
  let file = path.join(base, new URL(req.url, 'http://localhost').pathname);
  if (file.endsWith('/')) file += 'index.html';
  try {
    res.setHeader('Content-Type', file.endsWith('.js') ? 'text/javascript' : file.endsWith('.wasm') ? 'application/wasm' : file.endsWith('.html') ? 'text/html' : 'application/octet-stream');
    res.end(fs.readFileSync(file));
  } catch { res.writeHead(404); res.end(); }
});
const peerStub = [
  "window.received=[];window.sequence=0;window.pad={t:'s',x:0,y:0,b:[],cc:0};",
  "window.pushPad=(x,y,b=[])=>{window.pad={t:'s',x:x,y:y,b:b,cc:0};};",
  "window.Peer=class{constructor(id){this.events={};setTimeout(()=>{this.events.open&&this.events.open(id);if(String(id).includes('account-'))return;const c={open:false,events:{},on(n,f){this.events[n]=f;},send(d){window.received.push(d);},close(){this.open=false;}};window.fakeConn=c;this.events.connection&&this.events.connection(c);setTimeout(()=>{c.open=true;c.events.open&&c.events.open();setInterval(()=>{if(c.open&&c.events.data)c.events.data(window.pad);},120);},30);},30);}on(n,f){this.events[n]=f;}destroy(){}reconnect(){}};"
].join('\n');
(async () => {
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const browser = await chromium.launch({ ...(process.env.CHROME_BIN ? { executablePath: process.env.CHROME_BIN } : {}), args: ['--no-sandbox', '--enable-unsafe-swiftshader'], headless: true });
  try {
    const page = await browser.newPage({ viewport: { width: 1100, height: 720 } });
    const pageErrors = [];
    page.on('pageerror', error => pageErrors.push(error.message));
    await page.route('**/peerjs.min.js', route => route.fulfill({ contentType: 'text/javascript', body: peerStub }));
    await page.route('**/qrcode.js', route => route.fulfill({ contentType: 'text/javascript', body: 'window.qrcode=()=>({addData(){},make(){},createDataURL(){return ""}});' }));
    await page.goto('http://127.0.0.1:' + server.address().port + '/', { timeout: 120000 });
    const pair = page.getByRole('button', { name: 'Phone controller', exact: true });
    await pair.waitFor({ timeout: 120000 });
    await pair.click();
    async function waitFor(predicate, label, arg = null, timeout = 30000) {
      try { await page.waitForFunction(predicate, arg, { timeout }); }
      catch (error) {
        console.error('SCRAPLAND controller wait failed: ' + label);
        console.error(JSON.stringify(await page.evaluate(() => ({ received: window.received?.slice(-8), connected: !!window.fakeConn }))));
        throw error;
      }
    }
    await waitFor(() => window.received?.some(d => d.t === 'ui' && d.context === 'play' && d.scrapland === true), 'initial SCRAPLAND state');
    let state = await page.evaluate(() => window.received.filter(d => d.t === 'ui' && d.scrapland === true).at(-1));
    assert.equal(state.context, 'play');
    assert.equal(Array.isArray(state.position) && state.position.length === 2, true);
    assert(Number.isFinite(state.battery) && state.battery > 0);
    assert(Number.isInteger(state.robot_count) && state.robot_count >= 1);
    const start = state.position;
    await page.evaluate(() => window.pushPad(0, -1));
    await waitFor(s => {
      const latest = window.received.filter(d => d.t === 'ui' && d.scrapland === true).at(-1);
      return latest?.position && Math.hypot(latest.position[0] - s[0], latest.position[1] - s[1]) > 0.6;
    }, 'robot movement', start, 20000);
    await page.evaluate(() => window.pushPad(0, 0));
    await page.evaluate(() => window.fakeConn.events.data({ t: 'cmd', seq: ++window.sequence, action: 'map' }));
    await waitFor(() => window.received.filter(d => d.t === 'ui').at(-1)?.context === 'map', 'industrial map opens');
    await page.evaluate(() => window.fakeConn.events.data({ t: 'cmd', seq: ++window.sequence, action: 'map' }));
    await waitFor(() => window.received.filter(d => d.t === 'ui').at(-1)?.context === 'play', 'industrial map closes');
    await page.evaluate(() => {
      window.fakeConn.events.data({ t: 'cmd', seq: ++window.sequence, action: 'phone' });
      window.fakeConn.events.data({ t: 'cmd', seq: ++window.sequence, action: 'characters' });
    });
    await page.waitForTimeout(350);
    state = await page.evaluate(() => window.received.filter(d => d.t === 'ui').at(-1));
    assert.equal(state.context, 'play', 'retired City phone and character menus stay closed');
    await page.evaluate(() => window.fakeConn.events.data({ t: 'cmd', seq: ++window.sequence, action: 'screen' }));
    await waitFor(() => window.received.filter(d => d.t === 'ui').at(-1)?.context === 'screen', 'screen cursor mode');
    await page.evaluate(() => window.fakeConn.events.data({ t: 'cmd', seq: ++window.sequence, action: 'play' }));
    await waitFor(() => window.received.filter(d => d.t === 'ui').at(-1)?.context === 'play', 'return to play');
    assert.deepEqual(pageErrors, [], 'browser has no uncaught JavaScript errors');
    console.log('SCRAPLAND_BROWSER_CONTROLLER_OK');
  } finally {
    await browser.close();
    server.close();
  }
})().catch(error => {
  console.error(error);
  server.close();
  process.exitCode = 1;
});