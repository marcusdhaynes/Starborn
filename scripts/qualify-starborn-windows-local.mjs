
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import path from 'node:path';
const phase=process.argv[2],evidence=process.env.STARBORN_EVIDENCE,port=process.env.STARBORN_CDP_PORT;
const sleep=ms=>new Promise(r=>setTimeout(r,ms));async function wait(f,label,ms=45000){let end=Date.now()+ms,last;do{try{let x=await f();if(x)return x}catch(e){last=e}await sleep(250)}while(Date.now()<end);throw Error(label+': '+(last?.message||'not observed'))}
let target=await wait(async()=>{let x=await fetch('http://127.0.0.1:'+port+'/json/list').then(r=>r.json());return x.find(t=>t.type==='page'&&/^http:\/\/tauri\.localhost\//.test(t.url))},'local actual target');
const url=new URL(target.webSocketDebuggerUrl);assert.equal(url.hostname,'127.0.0.1');assert.equal(url.port,port);
let ws=new WebSocket(url),seq=0,pending=new Map();await new Promise((r,j)=>{ws.onopen=r;ws.onerror=j});
ws.onmessage=e=>{let x=JSON.parse(e.data);let p=pending.get(x.id);if(p){pending.delete(x.id);x.error?p.reject(Error(JSON.stringify(x.error))):p.resolve(x.result)}};
const send=(method,params={})=>new Promise((resolve,reject)=>{let id=++seq;pending.set(id,{resolve,reject});ws.send(JSON.stringify({id,method,params}));setTimeout(()=>{if(pending.delete(id))reject(Error(method+' timeout'))},60000).unref()});
async function ev(expression){let r=await send('Runtime.evaluate',{expression,awaitPromise:true,returnByValue:true});if(r.exceptionDetails)throw Error(r.exceptionDetails.exception?.description||r.exceptionDetails.text);return r.result.value}
const snap=async name=>{let r=await send('Page.captureScreenshot',{format:'png'});await fs.writeFile(path.join(evidence,name+'.png'),Buffer.from(r.data,'base64'))};
const click=async sel=>{let ok=await ev(`(()=>{let e=document.querySelector(${JSON.stringify(sel)});if(!e||!e.getClientRects().length)return false;e.click();return true})()`);assert.equal(ok,true,sel)};
const button=async txt=>{let ok=await ev(`(()=>{let e=[...document.querySelectorAll('button')].find(e=>e.textContent.trim().toLowerCase()===${JSON.stringify(txt.toLowerCase())}&&e.getClientRects().length&&!e.disabled);if(!e)return false;e.click();return true})()`);assert.equal(ok,true,txt)};
async function focus(selector,txt){assert.equal(await ev(`(()=>{let x=document.querySelector(${JSON.stringify(selector)});if(!x||!x.getClientRects().length)return false;x.focus();x.select();return document.activeElement===x})()`),true,selector);await send('Input.insertText',{text:txt});}
async function label(name,txt){assert.equal(await ev(`(()=>{let l=[...document.querySelectorAll('label')].find(l=>l.textContent.trim()===${JSON.stringify(name)});let x=l?.parentElement.querySelector('input');if(!x)return false;x.scrollIntoView({block:'center'});x.focus();x.select();return document.activeElement===x})()`),true,name);await send('Input.insertText',{text:txt});}
const local=key=>ev('localStorage.getItem('+JSON.stringify(key)+')');
async function hp(value){await wait(()=>ev(`!!document.querySelector("[id='02_stats_life_component'] input")&&document.querySelector("[id='02_stats_life_component'] input").getClientRects().length>0`),'sheet HP control');await focus("[id='02_stats_life_component'] input",String(value));await wait(async()=>await local('vtt_hp_current')===String(value),'real HP update '+value);}
async function pressOrb(duration){
 let p=await wait(()=>ev(`(()=>{let e=[...document.querySelectorAll('[class*="w-20 h-20 rounded-full border-2 cursor-pointer"]')].find(e=>{let q=e.getBoundingClientRect();return q.width>20&&q.height>20&&q.left>=0&&q.top>=0&&q.right<innerWidth&&q.bottom<innerHeight&&e.contains(document.elementFromPoint(q.left+q.width/2,q.top+q.height/2))});if(!e)return null;let q=e.getBoundingClientRect();return {x:q.left+q.width/2,y:q.top+q.height/2}})()`),'visible actual character orb');
 await send('Input.dispatchMouseEvent',{type:'mousePressed',button:'left',clickCount:1,x:p.x,y:p.y});await sleep(duration);await send('Input.dispatchMouseEvent',{type:'mouseReleased',button:'left',clickCount:1,x:p.x,y:p.y});
}
async function openCodex(){await pressOrb(100);
 await wait(()=>ev("document.body.innerText.toLowerCase().includes('hero name')&&document.body.innerText.toLowerCase().includes('bind codex')"),'actual character Codex');
}
async function openGame(){await click("button[aria-label='Open game sync']");await wait(()=>ev("document.body.innerText.toLowerCase().includes('host a game')"),'game menu')}
try{
 await send('Network.enable');
 await send('Network.setBlockedURLs',{urls:['https://*.googleapis.com/*','https://*.firebaseio.com/*','https://*.supabase.co/*','https://subversion.ai.studio/*','https://*.gstatic.com/*','https://api.github.com/*']});
 await wait(()=>ev("!!document.querySelector('button[aria-label=\"Open game sync\"]')&&document.body.innerText.toLowerCase().includes('game sync')"),'actual Starborn game UI');
 assert.equal(await ev('location.origin'),'http://tauri.localhost');console.log('PASS actual installed WebView2 local origin');
 const files=JSON.parse(await fs.readFile(path.join(evidence,'asset-manifest.json'),'utf8'));
 if(phase==='first'){
 for(let i=0;i<files.length;i+=10){let expected=files.slice(i,i+10);let actual=await ev(`(async()=>Promise.all(${JSON.stringify(expected.map(f=>f.name))}.map(async name=>{let r=await fetch('/'+name.split('/').map(encodeURIComponent).join('/'));if(!r.ok)throw Error(name+' '+r.status);let a=await r.arrayBuffer();let h=await crypto.subtle.digest('SHA-256',a);return {name,bytes:a.byteLength,sha:Array.from(new Uint8Array(h)).map(v=>v.toString(16).padStart(2,'0')).join('')}})))()`);assert.deepEqual(actual,expected);}
 console.log('PASS exact embedded asset bytes '+files.length);
 await snap('native-home');
 await pressOrb(700);
 await wait(()=>ev("!!document.querySelector('section[aria-label=Updates]')&&document.querySelector('section[aria-label=Updates]').textContent.includes('Automatic updates are unavailable for this Windows portable build.')"),'real Windows-only guard in native Settings');
 assert.equal(await ev("!!document.querySelector('section[aria-label=Updates] button')"),false);assert.equal(await ev("document.body.innerText.toLowerCase().includes('update available')"),false);await snap('native-windows-update-disabled');await button('Close');
 console.log('PASS actual Windows update section explicitly unavailable; no APK update/check UI or ribbon');
 await button('Retrieve Map');await wait(async()=>await local('tabletop_is_thrown')==='false','retrieve local map');
 await openCodex();
 await label('Hero Name','Fixture Hero');await label('Epithet/Mantle','Fixture Mantle');await label('Race','Fixture Race');await focus("textarea[placeholder*='cosmic origins']",'Synthetic local character biography only.');
 await snap('native-character-editor');await button('Bind Codex');
 await wait(async()=>{let a=JSON.parse(await local('setting_vtt_characters')||'[]');return a.some(c=>c.id==='default'&&c.name==='Fixture Hero')},'real codex save');
 assert.equal(await local('vtt_char_default_vtt_char_bio'),'Synthetic local character biography only.');
 console.log('PASS actual local character name/class/race/bio saved by UI');
 // Existing default guest HP sheet retained; use value <= current native max.
 let max=Number(await local('vtt_hp_max')||0);assert.ok(max>=10,'guest HP max available');
 const hp1= Math.min(47,max),hp2= Math.max(0,hp1-5);assert.notEqual(hp1,hp2);
 await hp(hp1);
 await openGame();await focus("input[placeholder='e.g. Lyra']",'Fixture GM');await focus("input[placeholder='e.g. The Starlight Circle']",'Fixture Offline Table');await button('Create game');
 await wait(()=>ev("document.body.innerText.toLowerCase().includes('local only — same device')&&document.body.innerText.toLowerCase().includes('fixture offline table')&&document.body.innerText.toLowerCase().includes('game is live')"),'truthful local-only game');
 const reg=JSON.parse(await local('starborn_game_registry')||'{}'),code=Object.keys(reg).find(k=>reg[k].name==='Fixture Offline Table');assert.match(code,/^[A-Z2-9]{6}$/);
 await snap('native-local-game');await button('Leave game');
 await wait(async()=>!!(await local('starborn_game_save_'+code)),'actual local game snapshot');
 const save=JSON.parse(await local('starborn_game_save_'+code));assert.equal(save.data.vtt_hp_current,String(hp1));assert.equal(save.data.vtt_char_default_vtt_char_bio,'Synthetic local character biography only.');
 await click("button[aria-label='Close game sync']");await hp(hp2);
 await fs.writeFile(path.join(evidence,'synthetic-state.json'),JSON.stringify({code,hp1,hp2}));console.log('PASS actual local game creation/snapshot and distinct outside-game HP adjustment, no remote sync');
 }else{
 let f=JSON.parse(await fs.readFile(path.join(evidence,'synthetic-state.json'),'utf8'));assert.equal(await local('vtt_hp_current'),String(f.hp2));assert.equal(await local('vtt_char_default_vtt_char_bio'),'Synthetic local character biography only.');assert.equal(await local('tabletop_is_thrown'),'false');
 await openCodex();assert.equal(await ev("([...document.querySelectorAll('label')].find(l=>l.textContent.trim()==='Hero Name')).parentElement.querySelector('input').value"),'Fixture Hero');assert.equal(await ev("document.querySelector(\"textarea[placeholder*='cosmic origins']\").value"),'Synthetic local character biography only.');await button('Cancel');
 console.log('PASS synthetic guest character and sheet retained across actual process exit/relaunch');
 await openGame();await button('Join a game');await focus("input[placeholder='e.g. M47KQ2']",f.code);await button('Join game');await wait(()=>ev("document.body.innerText.toLowerCase().includes('local only — same device')&&document.body.innerText.toLowerCase().includes('fixture offline table')&&document.body.innerText.toLowerCase().includes('game is live')"),'actual local saved-game rejoin GM');
 await wait(async()=>await local('vtt_hp_current')===String(f.hp1),'per-game HP restored not outside-game value');await snap('native-rejoin');await button('Leave game');console.log('PASS genuine local game rejoin restored exact previously saved HP and owner role after process reopen, no real account or external room');
 }
}catch(e){try{let d=await ev("({text:document.body.innerText.slice(0,3200),buttons:[...document.querySelectorAll('button')].filter(b=>b.getClientRects().length).map(b=>({text:b.textContent.trim().slice(0,80),label:b.getAttribute('aria-label'),title:b.getAttribute('title')||b.getAttribute('data-original-title')})).slice(0,90)})");await fs.writeFile(path.join(evidence,'failure-'+phase+'.json'),JSON.stringify(d,null,2));console.log('Synthetic UI diagnostics '+JSON.stringify(d));await snap('failure-'+phase)}catch{}throw e}finally{ws.close()}
