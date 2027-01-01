'use strict';
importScripts('vendor/jszip-3.10.1.min.js', 'vendor/sax-1.6.1.js');

const headers = ['Branch','Item Code','Bar Code','Bar Code2','Item Name','Batch No',
  'Expiry Date','Category','Sub Category','Qty','Reserved','Pending','Actual Qty'];
class Invalid extends Error {}
function check(ok, message = 'Invalid workbook. Choose the original ERP batch report.') {
  if (!ok) throw new Invalid(message);
}

// Manual ERP downloads replace the two categories with warehouse and cost
// columns. Only send the 13 fields understood by store_pick_stock_import.
const manualHeaders = headers.filter(h=>h!=='Category' && h!=='Sub Category')
  .concat(['Main WH Qty','Other WH Qty','Unit Cost','Total Cost']);
const columnError = 'Incorrect columns. Choose the Main Virtual Stock Ledger report with By Batch enabled.';
function columnMap(cells) {
  const expected = cells.length===headers.length ? headers : manualHeaders;
  check(cells.length===expected.length && expected.every(h=>cells.includes(h)), columnError);
  return headers.map(h=>cells.indexOf(h));
}

// Fail closed on corrupt XML even if the damaged cell is still valid text.
const crcTable = Uint32Array.from({length:256}, (_,v)=>{
  for(let i=0;i<8;i++) v=(v>>>1)^((v&1)?0xedb88320:0);
  return v;
});
function checkedXml(entry) {
  return new Promise((resolve,reject)=>{
    const size=entry._data.uncompressedSize;
    const bytes=new Uint8Array(size);
    let offset=0, crc=-1;
    const stream=entry.internalStream('uint8array');
    stream.on('data',chunk=>{
      if(offset+chunk.length>size){
        stream.pause();
        reject(new Invalid('Invalid worksheet size.'));
        return;
      }
      bytes.set(chunk,offset);
      offset+=chunk.length;
      for(let i=0;i<chunk.length;i++)crc=(crc>>>8)^crcTable[(crc^chunk[i])&255];
    });
    stream.on('error',reject);
    stream.on('end',()=>{
      if(offset!==size || (crc^-1)!==(entry._data.crc32|0)) {
        reject(new Invalid('The workbook is damaged. Download a new report.'));
      } else resolve(bytes);
    });
    stream.resume();
  });
}

function parse(xml, open, close = () => {}, text = () => {}) {
  check(!/<!DOCTYPE|<!ENTITY/i.test(xml));
  const parser = sax.parser(true, {strictEntities:true});
  parser.onopentag = node => open(node.name, node.attributes);
  parser.onclosetag = close;
  parser.ontext = text;
  parser.oncdata = text;
  parser.write(xml).close();
}

// ERP numbers are decimal strings. Preserve signed quantities and sum exactly.
function decimal(input, row) {
  const value = String(input).trim();
  check(/^-?(?:\d{1,3}(?:,\d{3})+|\d{1,22})(?:\.\d{1,16})?$/.test(value),
        'Check the quantities on row ' + row + '.');
  const [whole, fraction = ''] = value.replaceAll(',', '').replace('-', '').split('.');
  return BigInt(whole + fraction.padEnd(16,'0')) * (value.startsWith('-') ? -1n : 1n);
}
function amount(n) {
  const s = (n < 0n ? -n : n).toString().padStart(17,'0');
  return (n < 0n ? '-' : '') + s.slice(0,-16) + '.' + s.slice(-16);
}
function expiry(value, row) {
  if (!value) return null;
  if (/^\d+(?:\.\d+)?$/.test(value) && +value >= 1 && +value < 2958466) {
    // Match Excel's fictitious leap day and ignore time-of-day as the ERP uploader does.
    const days=Math.floor(+value);
    return new Date(Date.UTC(1899,11,days<60?31:30) + days*86400000).toISOString().slice(0,10);
  }
  const iso = value.replace(/^(\d\d)[\/-](\d\d)[\/-](\d{4})$/, '$3-$2-$1');
  check(/^\d{4}-\d\d-\d\d$/.test(iso) && Number.isFinite(Date.parse(iso)) &&
        new Date(iso).toISOString().slice(0,10) === iso, 'Check the expiry date on row ' + row + '.');
  return iso;
}

async function read(file) {
  const bytes = await file.arrayBuffer();
  const zip = await JSZip.loadAsync(bytes);
  const entries = Object.values(zip.files);
  check(entries.length < 40 && entries.reduce((n,x)=>n+(x._data?.uncompressedSize || 0),0) <= 96*1024*1024);
  const sheets = entries.filter(e=>/^xl\/worksheets\/sheet\d+\.xml$/.test(e.name));
  check(sheets.length===1 && !zip.file('xl/vbaProject.bin'),'Choose a single-sheet ERP .xlsx file.');
  const xml = async name => {
    const entry=zip.file(name);
    check(entry && entry._data.uncompressedSize < 80*1024*1024);
    const data=await checkedXml(entry);
    return new TextDecoder('utf-8',{fatal:true}).decode(data);
  };
  let sheetCount=0;
  parse(await xml('xl/workbook.xml'), (tag,a)=>{
    if(tag==='sheet') sheetCount++;
    if(tag==='workbookPr') check(!['1','true'].includes(a.date1904));
  });
  check(sheetCount===1);
  const strings=[];
  let current='', reading=false;
  parse(await xml('xl/sharedStrings.xml'), tag=>{
    if(tag==='si') current='';
    if(tag==='t') reading=true;
  }, tag=>{
    if(tag==='t') reading=false;
    if(tag==='si') strings.push(current);
  }, t=>{if(reading) current+=t;});

  let missingBranch = false;
  const rows=[], items=new Set(), batches=new Set(), totals=[0n,0n,0n,0n];
  let expected=0, width=0, columns, row=0, cells, type, index, value, inValue=false;
  parse(await xml(sheets[0].name), (tag,a)=>{
    if(tag==='dimension') {
      const range=/^A1:([A-Z])(\d+)$/.exec(a.ref);
      check(range && !width && !row, columnError);
      width=range[1].charCodeAt(0)-64;
      check(width===headers.length || width===manualHeaders.length, columnError);
      expected=Number(range[2]);
    }
    if(tag==='row') {
      check(+a.r===++row && row<=100001, 'The report has missing rows or is too large.');
      cells=Array(width).fill(null);
    }
    if(tag==='c') {
      check(/^[A-Z]\d+$/.test(a.r) && Number(a.r.slice(1))===row);
      index=a.r.charCodeAt(0)-65;
      check(index<width, columnError);
      type=a.t;
      check(!type || type==='n' || type==='s');
      value='';
    }
    if(tag==='v') inValue=true;
    check(tag!=='f','Choose an unedited ERP report without formulas.');
  }, tag=>{
    if(tag==='v') inValue=false;
    if(tag==='c' && value!==''){
      if(type==='s') check(/^\d+$/.test(value) && +value<strings.length);
      const cell=type==='s'?strings[+value]:value;
      check(cells[index]===null);
      cells[index]=cell===''?null:cell;
    }
    if(tag!=='row') return;
    if(row===1){
      columns=columnMap(cells);
      return;
    }
    cells=columns.map(i=>i<0 ? null : cells[i]);
    // An ERP export can have a single missing branch cell among named rows.
    if (cells[0] === null && rows.length > 0 && !missingBranch) {
      missingBranch = true;
      cells[0] = 'Main Virtual';
    }
    check(cells[0]==='Main Virtual','Row '+row+' is not for Main Virtual.');
    check(cells[1]?.trim() && cells[4]?.trim(),'Missing product information on row '+row+'.');
    // In the warehouse layout ERP uses Excel serial 1 for the blank date
    // of an unbatched item. Never clear the expiry of a numbered batch.
    const noBatchDate=width===manualHeaders.length && !cells[5] && cells[6]==='1';
    cells[6]=noBatchDate ? null : expiry(cells[6],row);
    const nums=cells.slice(9).map(v=>decimal(v,row));
    check(nums[0]-nums[1]+nums[2]===nums[3],'Actual Qty does not match on row '+row+'.');
    nums.forEach((n,i)=>{totals[i]+=n; cells[9+i]=cells[9+i].replaceAll(',','').trim();});
    items.add(cells[1]);
    if(cells[5]) batches.add(JSON.stringify([cells[1],cells[5],cells[6]]));
    rows.push(cells);
  }, t=>{if(inValue) value+=t;});
  check(row===expected && rows.length===expected-1 && rows.length>0 && batches.size>0,
    'The batch report is empty or incomplete. Download it again.');
  const digest=await crypto.subtle.digest('SHA-256',bytes);
  const hash=Array.from(new Uint8Array(digest),n=>n.toString(16).padStart(2,'0')).join('');
  return {name:file.name, fileTime:new Date(file.lastModified).toISOString(),
    hash, products:items.size, batches:batches.size, count:rows.length,
    totals:totals.map(amount), rows:JSON.stringify(rows)};
}
self.onmessage=async event=>{
  try { self.postMessage(await read(event.data)); }
  catch(e) { self.postMessage({error:e instanceof Invalid?e.message:'Could not read the file. Choose the original ERP .xlsx report.'}); }
};
