// Run with the existing SongVoter/tests/browser Playwright dependencies.
const {test} = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const {chromium} = require('playwright');

test('only the paired SongVoter document controls the selected player', async t => {
  const ext = path.resolve(process.env.REMOTE_DIR || 'extension');
  const ctx = await chromium.launchPersistentContext('', {
    executablePath:process.env.CHROMIUM_PATH || '/usr/bin/chromium',
    headless:false, args:['--ozone-platform=headless', '--disable-extensions-except=' + ext, '--load-extension=' + ext, '--mute-audio'],
  });
  t.after(() => ctx.close());
  ctx.setDefaultTimeout(5000);
  const worker = ctx.serviceWorkers()[0] || await ctx.waitForEvent('serviceworker');
  const id = new URL(worker.url()).hostname;
  const cdp = await ctx.browser().newBrowserCDPSession();
  const host = ctx.pages()[0], other = await ctx.newPage(), player = await ctx.newPage();
  const fixture = `<button onclick="this.textContent='wrong'">Wrong</button>
    <div id="movie_player"><video class="html5-main-video"></video>
    <button class="ytp-play-button" onclick="this.textContent='OK'">play</button></div>
    <ytmusic-player-bar><button id="play-pause-button" onclick="this.textContent='OK'">play</button></ytmusic-player-bar>
    <script>
      const video=document.querySelector('video');
      const canvas=document.createElement('canvas');
      video.muted=true;
      video.srcObject=canvas.captureStream(1);
      canvas.getContext('2d').fillRect(0,0,20,20);
      video.play();
    </script>`;
  await ctx.route('**/*', route => route.fulfill({ contentType:'text/html', body:
    route.request().url().startsWith('https://songvoter.party/') ?
      `<button onclick="window.dispatchEvent(new CustomEvent('songvoter-command',{detail:JSON.stringify(window.cmd),cancelable:true}))">Send</button>
       <script>window.addEventListener('songvoter-report', e => window.result=JSON.parse(e.detail))</script>` : fixture }));
  const send = async (page, action, data = {}) => {
    await page.evaluate(cmd => {window.cmd=cmd;window.result=null}, {action,...data});
    await page.bringToFront();
    await page.locator('button').click();
  };
  const status = (page, value) => page.waitForFunction(s => window.result?.status === s, value);
  await host.goto('https://songvoter.party/app?lang=en');
  await other.goto('https://songvoter.party/app');
  await send(host, 'connect');
  await status(host, 'detached');
  for (const site of ['www','music']) {
    await player.goto('https://' + site + '.youtube.com/watch?v=4NRXx6U8ABQ');
    await player.bringToFront();
    const {targetInfos} = await cdp.send('Target.getTargets',{filter:[{type:'tab'}]});
    const {targetId} = targetInfos.find(tab => tab.url === player.url());
    await cdp.send('Extensions.triggerAction',{id,targetId});
    await send(host, 'connect');
    await status(host, 'playing');
    assert.equal(await host.evaluate(() => window.result.id), '4NRXx6U8ABQ');
    await player.evaluate(() => {
      document.querySelector('#movie_player').classList.add('ad-showing');
      document.querySelector('video').dispatchEvent(new Event('playing'));
    });
    await status(host, 'waiting');
    assert.equal(await host.evaluate(() => window.result.id), null);
    await send(host, 'next');
    await status(host, 'missing');
    await player.evaluate(() => {
      document.querySelector('#movie_player').classList.remove('ad-showing');
      document.querySelector('video').dispatchEvent(new Event('timeupdate'));
    });
    await status(host, 'playing');
    await send(other, 'toggle');
    await status(other, 'detached');
    await send(host, 'open', {ids:['../../elsewhere']});
    await status(host, 'missing');
    await send(host, 'toggle');
    await player.locator((site === 'www' ? '.ytp-play-button' : '#play-pause-button') + ':text("OK")').waitFor();
    await send(host, 'open', {ids:['dX3k_QDnzHE']});
    await player.waitForURL('**/watch?v=dX3k_QDnzHE');
    await status(host, 'playing');
    assert.equal(await host.evaluate(() => window.result.id), 'dX3k_QDnzHE');
    await send(host, 'disconnect');
    await status(host, 'detached');
    await send(host, 'toggle');
    await status(host, 'detached');
  }
});
