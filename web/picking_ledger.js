// Only load the spreadsheet reader when a Store user actually selects a file.
window.pickStoreLedger = () => new Promise((resolve) => {
  const input = document.createElement('input');
  input.type = 'file';
  input.accept = '.xlsx';
  input.oncancel = () => resolve(null);
  input.onchange = () => {
    const file = input.files[0];
    if (!file) return resolve(null);
    if (!/\.xlsx$/i.test(file.name) || !file.size || file.size > 16 * 1024 * 1024) {
      return resolve({error: 'Choose the original ERP .xlsx file (up to 16 MB).'});
    }
    let worker, timer;
    const finish = result => {
      clearTimeout(timer);
      worker?.terminate();
      resolve(result);
    };
    try {
      worker = new Worker(new URL('picking_ledger_worker.js?v=2', document.baseURI));
      timer = setTimeout(() => finish({error: 'File check timed out. Download a new report.'}), 45000);
      worker.onerror = () => finish({error: 'Could not start the file reader. Refresh the page.'});
      worker.onmessage = event => finish(event.data);
      worker.postMessage(file);
    } catch (_) {
      finish({error: 'Could not open the file reader.'});
    }
  };
  input.click();
});
