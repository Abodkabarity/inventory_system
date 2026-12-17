// Run against an existing local ERP download. No remote requests, no data writes.
const {chromium}=require('playwright');
const assert=require('node:assert/strict');
const http=require('node:http');
const fs=require('node:fs');
const path=require('node:path');
const JSZip=require('jszip');
const crypto=require('node:crypto');
const raw=fs.readFileSync(process.argv[2]);
const root=path.resolve(__dirname,'..','web');
const server=http.createServer((req,res)=>{
  if(req.url==='/')return res.end('<script src="picking_ledger.js"></script><button onclick="window.reply=pickStoreLedger()">Choose</button>');
  if(!/^\/(vendor\/)?[\w.-]+\.js$/.test(req.url)){res.statusCode=404;return res.end();}
  res.setHeader('Content-Type','application/javascript');
  res.end(fs.readFileSync(path.join(root,req.url)));
});
server.listen(0,'127.0.0.1',async()=>{
 let browser;
 try{
  browser=await chromium.launch({channel:'chrome',headless:true});
  const page=await browser.newPage();
  page.on('pageerror',e=>console.error(e));
  await page.goto('http://127.0.0.1:'+server.address().port);
  const read=async bytes=>{
    const choose=page.waitForEvent('filechooser');
    await page.click('button');
    await (await choose).setFiles({name:'store.xlsx',mimeType:'application/octet-stream',buffer:bytes});
    return page.evaluate(async()=>{
      const r=await window.reply;
      delete r.rows;
      return r;
    });
  };
  const t=Date.now();
  const data=await read(raw);
  assert.ok(!data.error,data.error);
  assert.equal(data.hash,crypto.createHash('sha256').update(raw).digest('hex'));
  console.log('PASS file selection and browser worker',data.count,data.products,data.batches,data.totals,Date.now()-t,'ms');
  assert.ok((await read(Buffer.from('corrupt'))).error);
  for(const [which,from,to] of [['sharedStrings','Actual Qty','Fake'],['sharedStrings','STORE','BRANCH'],
    ['worksheets/sheet0','A1:M'+(data.count+1),'A1:M10'],['worksheets/sheet0','<v>26.00000000</v>','<v>17</v>']]){
    const z=await JSZip.loadAsync(raw), key='xl/'+which+'.xml';
    const src=await z.file(key).async('string');
    assert.ok(src.includes(from));
    z.file(key,src.replace(from,to));
    const result=await read(await z.generateAsync({type:'nodebuffer',compression:'DEFLATE'}));
    assert.ok(result.error,from);
    console.log('PASS rejected',result.error);
  }
 }catch(e){console.error(e);process.exitCode=1;}finally{await browser?.close();server.close();}
});
