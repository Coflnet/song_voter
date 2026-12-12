const youtube = 'https://www.youtube.com';
const music = 'https://music.youtube.com';
const session = chrome.storage.session;
const pairing = async () => (await session.get('pair')).pair;
const inject = async (pair, func, ...args) =>
  (await chrome.scripting.executeScript({target:{tabId:pair.player}, func, args}))[0]?.result;
const send = (pair, data) => chrome.tabs.sendMessage(pair.host, data, {documentId:pair.document});

async function detach(pair) {
  if (!pair) return;
  await session.remove('pair');
  await chrome.action.setTitle({tabId:pair.player, title:'Select this YouTube player for SongVoter'}).catch(() => {});
  await chrome.action.setBadgeText({tabId:pair.player, text:''}).catch(() => {});
  if (pair.host) {
    await inject(pair, () => globalThis.songVoterListener?.abort()).catch(() => {});
    await send(pair, {status:'detached'}).catch(() => {});
  }
}

chrome.action.onClicked.addListener(async tab => {
  const origin = tab.url && new URL(tab.url).origin;
  if (origin !== music && origin !== youtube) {
    await chrome.tabs.create({url:'https://songvoter.party/remote/'});
    return;
  }
  await detach(await pairing());
  await session.set({pair:{player:tab.id, origin}});
  await chrome.action.setBadgeText({tabId:tab.id, text:'SET'});
  await chrome.action.setTitle({tabId:tab.id, title:'Return to SongVoter and choose Connect player'});
});

chrome.tabs.onRemoved.addListener(async id => {
  const pair = await pairing();
  if (id === pair?.host || id === pair?.player) await detach(pair);
});

chrome.tabs.onUpdated.addListener(async (id, change) => {
  if (change.status !== 'complete') return;
  const pair = await pairing();
  if (!pair?.host) return;
  if (id === pair.player) {
    try { await inject(pair, observe, pair.origin, true); } catch { await detach(pair); }
  }
});

chrome.runtime.onMessage.addListener((message, sender, reply) => {
  if (!sender.tab || sender.frameId !== 0) return;
  handle(message, sender).then(reply, () => reply({status:'detached'}));
  return true;
});

async function handle(message, sender) {
  const pair = await pairing();
  if (!pair) return {status:'detached'};
  if (sender.tab.id === pair.player && sender.origin === pair.origin && pair.host) {
    try { await send(pair, message); } catch { await detach(pair); }
    return;
  }
  if (sender.origin !== 'https://songvoter.party' || new URL(sender.url).pathname !== '/app') return;
  const {action, ids = [], playlist = null} = message;
  if (action === 'connect' && !pair.host) {
    pair.host = sender.tab.id;
    pair.document = sender.documentId;
    await session.set({pair});
  }
  if (sender.documentId !== pair.document || sender.tab.id !== pair.host) return {status:'detached'};
  if (action === 'disconnect') return detach(pair);
  if (action === 'connect') {
    await inject(pair, observe, pair.origin);
    await chrome.action.setBadgeText({tabId:pair.player, text:'ON'});
    return;
  }
  if (action === 'open' && (!Array.isArray(ids) || !ids.length || ids.length > 30 ||
      ids.some(id => typeof id !== 'string' || !/^[\w-]{11}$/.test(id)) ||
      (playlist != null && !/^[\w-]{10,100}$/.test(playlist)))) return {status:'missing'};
  const status = await inject(pair, press, pair.origin, action, ids, playlist);
  if (status === 'missing') return {status};
}

// Injected in the isolated world of the chosen tab. Media events, including
// native playlist changes, are the only updates after the initial snapshot.
function observe(origin, navigation) {
  if (location.origin !== origin) throw new Error('Player changed');
  // YouTube also emits complete during same-document playlist changes.
  if (navigation && globalThis.songVoterListener?.signal.aborted === false) return;
  globalThis.songVoterListener?.abort();
  const controller = globalThis.songVoterListener = new AbortController();
  const options = {capture:true, signal:controller.signal};
  let last, waiting = false;
  function report(event) {
    // When an ad ends, the player may resume before it removes the ad UI.
    if (event?.type === 'timeupdate' && !waiting) return;
    const video = document.querySelector('#movie_player video.html5-main-video, ytmusic-player video');
    if (event && video !== event.target) return;
    const id = new URL(location.href).searchParams.get('v');
    waiting = !!video?.closest('.ad-showing');
    if (event?.type === 'pause' && (!video.readyState || video.ended)) return;
    const active = video && !video.ended && !video.error && video.readyState >= 2 && /^[\w-]{11}$/.test(id);
    const status = waiting ? 'waiting' : !active ? 'idle' : video.paused ? 'paused' : 'playing';
    const current = active && !waiting ? id : null;
    if (last === status + current) return;
    last = status + current;
    chrome.runtime.sendMessage({status, id:current, music:origin === 'https://music.youtube.com'}).catch(() => controller.abort());
  }
  for (const event of ['playing','pause','ended','error','timeupdate']) {
    document.addEventListener(event, report, options);
  }
  report();
}

function press(origin, action, ids, playlist) {
  if (location.origin !== origin) return 'missing';
  const music = origin === 'https://music.youtube.com';
  if (document.querySelector('#movie_player.ad-showing')) return 'missing';
  if (action === 'open') {
    if (ids.length > 1 && !playlist) {
      if (music) return 'missing';
      location.assign('/watch_videos?video_ids=' + ids.join(','));
    } else {
      location.assign('/watch?v=' + ids[0] + (playlist ? '&list=' + playlist : ''));
    }
    return 'opened';
  }
  // Music serves two layouts. Match the controls independently of language.
  const selectors = music ? {
    previous: 'ytmusic-player-bar .previous-button, .ytmusicPlayerControlsPreviousButton',
    toggle: 'ytmusic-player-bar #play-pause-button, .ytmusicPlayerControlsPlayPauseButton',
    next: 'ytmusic-player-bar .next-button, .ytmusicPlayerControlsNextButton',
  } : {
    previous: '#movie_player .ytp-prev-button',
    toggle: '#movie_player .ytp-play-button',
    next: '#movie_player .ytp-next-button',
  };
  if (!Object.hasOwn(selectors, action)) return 'missing';
  const control = document.querySelector(selectors[action]);
  const button = control?.querySelector('button') ?? control;
  if (!button?.getClientRects().length || button.disabled ||
      button.getAttribute('aria-disabled') === 'true' || button.hasAttribute('disabled')) return 'missing';
  button.click();
  return 'pressed';
}
