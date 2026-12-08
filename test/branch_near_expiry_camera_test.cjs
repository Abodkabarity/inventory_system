const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const source=fs.readFileSync('web/near_expiry_camera.js','utf8');

function setup() {
  const listeners={}, documentListeners={}, messages=[];
  const state={stop:0,trackStop:0,resolve:null,reject:null,callback:null};
  const video={srcObject:{getTracks:()=>[{stop:()=>state.trackStop++}]}};
  const status={textContent:''};
  const retry={hidden:true,addEventListener:(name,fn)=>listeners['retry:'+name]=fn};
  const parent={postMessage:(message,origin)=>messages.push({message:JSON.parse(message),origin})};
  const location={origin:'http://localhost:1234',search:'?channel=test-channel'};
  const context={URLSearchParams,location,parent,navigator:{mediaDevices:{}},
    document:{hidden:false,getElementById:id=>({preview:video,status,retry}[id]),addEventListener:(n,f)=>documentListeners[n]=f},
    addEventListener:(n,f)=>listeners[n]=f,
    ZXingBrowser:{BrowserMultiFormatReader:class {
      decodeFromConstraints(constraints,element,callback) {
        assert.equal(constraints.audio,false);
        assert.equal(element,video);
        state.callback=callback;
        return new Promise((resolve,reject)=>{state.resolve=resolve;state.reject=reject;});
      }
    }},
  };
  context.window=context;
  vm.runInNewContext(source,context);
  return {state,video,status,retry,parent,listeners,documentListeners,messages,context,controls:{stop:()=>state.stop++}};
}
const tick=()=>new Promise(resolve=>setImmediate(resolve));

(async()=>{
  const success=setup();
  success.state.resolve(success.controls);await tick();
  success.state.callback({getText:()=> '6291105570123'},null,success.controls);
  assert.equal(success.messages.length,1);
  assert.equal(success.messages[0].origin,'http://localhost:1234');
  assert.equal(success.messages[0].message.value,'6291105570123');
  assert.equal(success.state.trackStop,1);
  success.state.callback({getText:()=> '6291105570123'},null,success.controls);
  assert.equal(success.messages.length,1,'one result only');

  const delayed=setup();
  delayed.listeners.pagehide();
  delayed.state.resolve(delayed.controls);await tick();
  assert.equal(delayed.state.stop,1,'permission resolving after dialog closes still stops camera');
  delayed.state.callback({getText:()=> 'LATE'},null,delayed.controls);
  assert.equal(delayed.messages.length,0);

  const denied=setup();
  denied.state.reject(new Error('NotAllowedError'));await tick();
  assert.equal(denied.retry.hidden,false);
  assert.match(denied.status.textContent,/USB scanner/);

  const guarded=setup();
  guarded.state.resolve(guarded.controls);await tick();
  guarded.listeners.message({origin:'https://other.test',source:guarded.parent,data:JSON.stringify({channel:'test-channel',type:'stop'})});
  assert.equal(guarded.state.stop,0);
  guarded.listeners.message({origin:'http://localhost:1234',source:guarded.parent,data:JSON.stringify({channel:'test-channel',type:'stop'})});
  assert.equal(guarded.state.stop,1);
  console.log('PASS: browser-only camera result, duplicate suppression, permission denial, close/permission race, stream cleanup and message origin checks.');
})().catch(e=>{console.error(e);process.exitCode=1;});
