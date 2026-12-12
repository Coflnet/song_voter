// The bridge is only present in the top-level SongVoter app. Navigation, playback
// and pairing require a recent gesture in the host tab.
if (location.pathname === '/app') {
  const report = data => window.dispatchEvent(new CustomEvent('songvoter-report', {detail: JSON.stringify(data)}));
  chrome.runtime.onMessage.addListener(data => { report(data); });
  window.addEventListener('songvoter-command', async event => {
    try {
      const command = JSON.parse(event.detail);
      if (command.action !== 'disconnect' && !navigator.userActivation.isActive) return;
      event.preventDefault();
      const response = await chrome.runtime.sendMessage(command);
      if (response) report(response);
    } catch {
      report({status:'detached'});
    }
  });
  window.addEventListener('pagehide', () => chrome.runtime.sendMessage({action:'disconnect'}).catch(() => {}));
}
