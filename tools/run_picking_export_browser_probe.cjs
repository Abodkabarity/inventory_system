// The isolated test Chrome must already be running on port 9341; no user profile.
const fs = require('node:fs');
(async () => {
  const target = await (await fetch('http://127.0.0.1:9341/json/new?' + encodeURIComponent(
    'http://127.0.0.1:9327/tool/picking_export_folders_browser.html'), { method: 'PUT' })).json();
  const ws = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((resolve, reject) => { ws.onopen = resolve; ws.onerror = reject; });
  let id = 0;
  const pending = new Map();
  ws.onmessage = event => {
    const message = JSON.parse(event.data);
    if (message.id) { pending.get(message.id)?.(message); pending.delete(message.id); }
  };
  const call = (method, params) => new Promise(resolve => {
    const next = ++id; pending.set(next, resolve);
    ws.send(JSON.stringify({ id: next, method, params }));
  });
  try {
    let report;
    for (let i = 0; i < 80; i++) {
      const result = await call('Runtime.evaluate', { expression: 'window.folderBrowserReport || null', returnByValue: true });
      report = result.result?.result?.value;
      if (report) break;
      await new Promise(resolve => setTimeout(resolve, 500));
    }
    if (!report) throw new Error('Timed out waiting for native browser folder test');
    fs.writeFileSync('outputs/export_folders_20261217/browser_result.json', JSON.stringify(report, null, 2));
    console.log(JSON.stringify(report, null, 2));
    if (!report.passed) process.exitCode = 1;
  } finally {
    await call('Page.close', {}); ws.close();
  }
})().catch(error => { console.error(error); process.exitCode = 1; });
