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
  const pathname=new URL(req.url,'http://localhost').pathname;
  if(pathname==='/')return res.end('<script src="picking_ledger.js?v=3"></script><button onclick="window.reply=pickStoreLedger()">Choose</button>');
  if(!/^\/(vendor\/)?[\w.-]+\.js$/.test(pathname)){res.statusCode=404;return res.end();}
  res.setHeader('Content-Type','application/javascript');
  res.end(fs.readFileSync(path.join(root,pathname)));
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
    return page.evaluate(()=>window.reply);
  };
  const t=Date.now();
  const data=await read(raw);
  assert.ok(!data.error,data.error);
  assert.equal(data.hash,crypto.createHash('sha256').update(raw).digest('hex'));
  const rows=JSON.parse(data.rows);
  const sheet=await (await JSZip.loadAsync(raw)).file('xl/worksheets/sheet0.xml').async('string');
  const range=sheet.match(/<dimension ref="(A1:([MO])\d+)"/);
  const manual=range[2]==='O';
  const qtyCell=manual?'H2':'J2';
  const qty=sheet.match(new RegExp('(<c r="'+qtyCell+'"[^>]*><v>)([^<]+)</v>'));
  assert.equal(rows.length,data.count);
  assert.equal(rows[0][9],qty[2]);
  assert.ok(rows.every(r=>r.length===13 && r[0]==='Main Virtual'));
  if(manual)assert.ok(rows.every(r=>r[7]===null && r[8]===null));
  if(manual){
    for(const match of sheet.matchAll(/<c r="G(\d+)"[^>]*><v>1<\/v><\/c>/g)){
      const r=rows[Number(match[1])-2];
      assert.equal(r[6],r[5]?'1900-01-01':null);
    }
  }
  console.log('Canonical rows SHA256',crypto.createHash('sha256').update(data.rows).digest('hex'));
  console.log('PASS file selection and browser worker',data.count,data.products,data.batches,data.totals,Date.now()-t,'ms');
  // The real file chooser must retain leading/trailing/internal spaces in
  // batch identifiers. Do not let numeric quantity normalization touch them.
  {
    const z=await JSZip.loadAsync(raw);
    const source=await z.file('xl/sharedStrings.xml').async('string');
    const parts=source.match(/<si>[\s\S]*?<\/si>/g);
    const firstBatch=sheet.match(/<c r="F2"[^>]*t="s"[^>]*><v>(\d+)<\/v>/);
    assert.ok(firstBatch);
    z.file('xl/sharedStrings.xml',source.replace(parts[Number(firstBatch[1])],
      '<si><t xml:space="preserve"> 000042 A </t></si>'));
    const reply=await read(await z.generateAsync({type:'nodebuffer',compression:'DEFLATE'}));
    assert.ok(!reply.error,reply.error);
    assert.equal(JSON.parse(reply.rows)[0][5],' 000042 A ');
    console.log('PASS import retains exact batch spaces and leading zeroes');
  }
  // Check the ERP blank-branch exception without accepting mixed warehouses.
  const modified = async xml => {
    const z=await JSZip.loadAsync(raw);
    z.file('xl/worksheets/sheet0.xml',xml);
    return read(await z.generateAsync({type:'nodebuffer'}));
  };
  const withoutBranch=(xml,n)=>xml.replace(new RegExp('<c r="A'+n+'"[^>]*><v>[^<]+</v></c>'),'');
  const blank=withoutBranch(sheet,3);
  assert.notEqual(blank,sheet);
  const single=await modified(blank);
  assert.ok(!single.error,single.error);
  assert.equal(JSON.parse(single.rows)[1][0],'Main Virtual');
  assert.ok((await modified(withoutBranch(sheet,2))).error);
  assert.ok((await modified(withoutBranch(blank,4))).error);
  assert.ok((await modified(sheet.replace(/<c r="A3"[^>]*><v>[^<]+<\/v>/,'<c r="A3" t="s"><v>1</v>'))).error);
  assert.ok((await read(Buffer.from('corrupt'))).error);
  for(const [which,from,to,error] of [['sharedStrings','Actual Qty','Fake',/Incorrect columns/],
    ['sharedStrings','Actual Qty','Reserved',/Incorrect columns/],
    ['sharedStrings','Main Virtual','BRANCH',/not for Main Virtual/],
    ['sharedStrings','Main Virtual','STORE',/not for Main Virtual/],
    ['worksheets/sheet0',range[1],'A1:'+range[2]+'10',/incomplete/],
    ['worksheets/sheet0',qty[0],qty[1]+(Number(qty[2])===0?'1':'0')+'</v>',/Actual Qty does not match/]]){
    const z=await JSZip.loadAsync(raw), key='xl/'+which+'.xml';
    const src=await z.file(key).async('string');
    assert.ok(src.includes(from));
    z.file(key,src.replace(from,to));
    const result=await read(await z.generateAsync({type:'nodebuffer',compression:'DEFLATE'}));
    assert.match(result.error,error);
    console.log('PASS rejected',result.error);
  }
 }catch(e){console.error(e);process.exitCode=1;}finally{await browser?.close();server.close();}
});
