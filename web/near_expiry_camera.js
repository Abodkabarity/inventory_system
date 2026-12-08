/* Browser-only Near Expiry scanner. No native app/plugin integration. */
(() => {
  'use strict';
  const channel = new URLSearchParams(location.search).get('channel');
  const video = document.getElementById('preview');
  const status = document.getElementById('status');
  const retry = document.getElementById('retry');
  let controls = null, stopped = false, detected = false, generation = 0;

  function stop() {
    stopped = true;
    generation++;
    if (controls) controls.stop();
    controls = null;
    const stream = video.srcObject;
    if (stream && stream.getTracks) stream.getTracks().forEach(track => track.stop());
    video.srcObject = null;
  }

  async function start() {
    stop();
    stopped = false;
    detected = false;
    const request = generation;
    retry.hidden = true;
    status.textContent = 'Allow camera access, then position the product barcode inside the guide.';
    try {
      if (!channel || !navigator.mediaDevices || !window.ZXingBrowser) throw new Error('Camera unavailable');
      const reader = new ZXingBrowser.BrowserMultiFormatReader();
      const active = await reader.decodeFromConstraints({
        audio: false,
        video: {facingMode: {ideal: 'environment'}, width: {ideal: 1280}, height: {ideal: 720}},
      }, video, (result, error, scanner) => {
        if (!result || detected || stopped || generation !== request) return;
        const value = result.getText();
        if (!value || value.length > 1024) return;
        detected = true;
        scanner.stop();
        stop();
        parent.postMessage(JSON.stringify({type: 'barcode', channel, value}), location.origin);
      });
      if (stopped || generation !== request) { active.stop(); return; }
      controls = active;
    } catch (_) {
      if (request !== generation) return;
      stop();
      status.textContent = 'Camera unavailable. Allow camera access and retry, or close this panel and use a USB scanner or type the barcode.';
      retry.hidden = false;
    }
  }

  retry.addEventListener('click', start);
  window.addEventListener('message', event => {
    if (event.origin !== location.origin || event.source !== parent || typeof event.data !== 'string') return;
    try {
      const data = JSON.parse(event.data);
      if (data && data.channel === channel && data.type === 'stop') stop();
    } catch (_) { /* Ignore unrelated browser messages. */ }
  });
  window.addEventListener('pagehide', stop);
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) {
      stop();
      status.textContent = 'Camera paused. Select Try camera again to continue.';
      retry.hidden = false;
    }
  });
  start();
})();
