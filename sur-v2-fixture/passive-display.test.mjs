import test from 'node:test';
import assert from 'node:assert/strict';
import {verifyPassiveFixture,PassiveFixtureSlot,PRODUCTION_TRUST,STORAGE_KEY,FIXTURE_KEY_ID,startPassiveDisplay,canonical,hash} from '../src/passiveDisplayV2.mjs';
const enc=new TextEncoder(), b64=b=>btoa(String.fromCharCode(...new Uint8Array(b)));
const keypair=()=>crypto.subtle.generateKey({name:'ECDSA',namedCurve:'P-256'},true,['sign','verify']);
const pair=await keypair(), other=await keypair();
const pin=b64(await crypto.subtle.exportKey('spki',pair.publicKey)), wrong=b64(await crypto.subtle.exportKey('spki',other.publicKey));
async function fixture(sequence,payload,changes={},key=pair.privateKey){
 const object=enc.encode(canonical(payload));
 const body={appId:'starborn',channel:'fixture',keyId:FIXTURE_KEY_ID,schemaVersion:2,sequence,sizeBytes:object.length,sha256:await hash(object),...changes};
 const signature=b64(await crypto.subtle.sign({name:'ECDSA',hash:'SHA-256'},key,enc.encode(canonical(body))));
 return {manifest:enc.encode(canonical({body,signature})),object};
}
const compact={focusRing:'high-contrast',selection:'high-contrast'}, normal={focusRing:'normal',selection:'normal'};
const fake=()=>{
 const values=new Map([['firebase:synthetic','keep-auth-placeholder'],['starborn:synthetic-character','TEST ONLY']]);
 const seen=[],attrs=new Map();
 return {values,seen,attrs,root:{setAttribute:(k,v)=>attrs.set(k,v),removeAttribute:k=>attrs.delete(k)},store:{
   getItem:k=>{seen.push(k);return values.get(k)??null},setItem:(k,v)=>{seen.push(k);values.set(k,v)}
 }};
};
test('production startup disabled; no global storage/transport or DOM',()=>{assert.equal(PRODUCTION_TRUST,null);assert.equal(startPassiveDisplay(),'disabled')});
test('WebCrypto P256 exact fixture and strictly passive schema',async()=>{
 const f=await fixture(1,compact);assert.deepEqual(await verifyPassiveFixture(f.manifest,f.object,pin),{sequence:1,...compact});
 for(const p of [{...compact,script:'alert(1)'},{...compact,account:'dummy'},{...compact,url:'https://invalid.example'},{...compact,gameState:'dummy'},{...compact,diceFormula:'3d6'},{...compact,room:'dummy'},{focusRing:'high-contrast',selection:'execute'},{focusRing:'x'.repeat(500),selection:'normal'}]){const q=await fixture(1,p);await assert.rejects(verifyPassiveFixture(q.manifest,q.object,pin));}
});
test('wrong app/key/channel/pin, replay, tamper, noncanonical manifest and object rejected',async()=>{
 const f=await fixture(1,compact);await assert.rejects(verifyPassiveFixture(f.manifest,f.object,wrong));
 await assert.rejects(verifyPassiveFixture(f.manifest,f.object,pin,1));
 await assert.rejects(verifyPassiveFixture(f.manifest,enc.encode(canonical(normal)),pin));
 await assert.rejects(verifyPassiveFixture(new Uint8Array([32,...f.manifest]),f.object,pin));
 for(const changes of [{appId:'other'},{channel:'stable'},{keyId:'shared'},{sequence:0},{schemaVersion:1},{sizeBytes:500},{url:'https://invalid.example'}]){
 const q=await fixture(1,compact,changes);await assert.rejects(verifyPassiveFixture(q.manifest,q.object,pin));}
});
test('app-namespaced atomic slot and offline boot; prior authenticated slot fallback; unrelated data untouched',async()=>{
 const f=fake(),s=new PassiveFixtureSlot(f.store,f.root,pin),a=await fixture(1,compact),b=await fixture(2,normal);
 assert.equal(await s.boot(),false);assert.equal(await s.stage(a.manifest,a.object),1);assert.equal(await s.boot(),true);
 assert.equal(f.attrs.get('data-starborn-passive-focus'),'high-contrast');
 assert.equal(await s.stage(b.manifest,b.object),2);assert.equal(await s.boot(),true);
 assert.equal(f.attrs.get('data-starborn-passive-selection'),'normal');
 await assert.rejects(s.stage(a.manifest,a.object));
 const corrupted=JSON.parse(f.values.get(STORAGE_KEY));corrupted.current.object='YmFk';f.values.set(STORAGE_KEY,JSON.stringify(corrupted));
 assert.equal(await s.boot(),true);assert.equal(f.attrs.get('data-starborn-passive-focus'),'high-contrast');
 corrupted.previous.object='YmFk';f.values.set(STORAGE_KEY,JSON.stringify(corrupted));
 assert.equal(await s.boot(),false);assert.equal(f.attrs.size,0);
 assert.ok(f.seen.every(k=>k===STORAGE_KEY));assert.equal(f.values.get('firebase:synthetic'),'keep-auth-placeholder');
 assert.equal(f.values.get('starborn:synthetic-character'),'TEST ONLY');
});
