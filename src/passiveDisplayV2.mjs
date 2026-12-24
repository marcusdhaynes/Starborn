// Starborn app-specific, passive display-only gate. Production deliberately
// disabled: no live trust pin, fetch URL, background job, or public key.
export const PRODUCTION_TRUST = null;
export const FIXTURE_KEY_ID = 'starborn-passive-fixture-v2';
export const STORAGE_KEY = 'starborn:passive-display:v2';
const MAX_MANIFEST=2048, MAX_OBJECT=256;
const te=new TextEncoder(), td=new TextDecoder('utf-8',{fatal:true});
const bytes=x=>x instanceof Uint8Array;
const exact=(o,ks)=>o&&typeof o==='object'&&!Array.isArray(o)&&Object.keys(o).sort().join(',')===ks.split(',').sort().join(',');
function canonical(v){
  if(v===null||typeof v==='boolean'||typeof v==='string'||Number.isSafeInteger(v))return JSON.stringify(v);
  if(Array.isArray(v))return '['+v.map(canonical).join(',')+']';
  if(v&&typeof v==='object')return '{'+Object.keys(v).sort().map(k=>JSON.stringify(k)+':'+canonical(v[k])).join(',')+'}';
  throw Error('schema');
}
function read(b,max){if(!bytes(b)||b.length>max||!b.length)throw Error('size');const s=td.decode(b),v=JSON.parse(s);if(canonical(v)!==s)throw Error('canonical');return v;}
function b64decode(s,max){if(typeof s!=='string'||s.length>max||!(/^[A-Za-z0-9+/]+={0,2}$/).test(s))throw Error('base64');const b=Uint8Array.from(atob(s),c=>c.charCodeAt(0));if(btoa(String.fromCharCode(...b))!==s)throw Error('base64 canonical');return b;}
const b64=b=>btoa(String.fromCharCode(...b));
const hash=async b=>Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',b)),v=>v.toString(16).padStart(2,'0')).join('');
export async function verifyPassiveFixture(manifest,object,pin,minimum=0){
  if(!Number.isSafeInteger(minimum)||minimum<0)throw Error('floor');
  const top=read(manifest,MAX_MANIFEST);if(!exact(top,'body,signature'))throw Error('fields');
  const m=top.body;if(!exact(m,'appId,channel,keyId,sequence,sha256,sizeBytes,schemaVersion')||
    m.appId!=='starborn'||m.channel!=='fixture'||m.keyId!==FIXTURE_KEY_ID||m.schemaVersion!==2||
    !Number.isSafeInteger(m.sequence)||m.sequence<=minimum||!Number.isSafeInteger(m.sizeBytes)||
    m.sizeBytes<1||m.sizeBytes>MAX_OBJECT||!(/^[0-9a-f]{64}$/).test(m.sha256))throw Error('identity');
  if(!bytes(object)||object.length!==m.sizeBytes||await hash(object)!==m.sha256)throw Error('hash');
  const key=await crypto.subtle.importKey('spki',b64decode(pin,256),{name:'ECDSA',namedCurve:'P-256'},false,['verify']);
  const signature=b64decode(top.signature,128);
  if(signature.length!==64||!await crypto.subtle.verify({name:'ECDSA',hash:'SHA-256'},key,signature,te.encode(canonical(m))))throw Error('signature');
  const v=read(object,MAX_OBJECT);if(!exact(v,'focusRing,selection')||!['normal','high-contrast'].includes(v.focusRing)||!['normal','high-contrast'].includes(v.selection))throw Error('passive schema');
  return Object.freeze({sequence:m.sequence,focusRing:v.focusRing,selection:v.selection});
}
export class PassiveFixtureSlot {
  #store;#root;#pin;
  constructor(store,root,fixturePin){this.#store=store;this.#root=root;this.#pin=fixturePin;}
  #read(){const text=this.#store.getItem(STORAGE_KEY);if(text===null)return {floor:0,current:null,previous:null};if(text.length>12000)throw Error('slot size');const s=JSON.parse(text);if(!exact(s,'floor,current,previous')||!Number.isSafeInteger(s.floor)||s.floor<0)throw Error('slot');return s;}
  async #valid(slot){if(!exact(slot,'manifest,object'))throw Error('slot');return verifyPassiveFixture(b64decode(slot.manifest,4096),b64decode(slot.object,512),this.#pin);}
  async stage(manifest,object){
    const old=this.#read(), next=await verifyPassiveFixture(manifest,object,this.#pin,old.floor);
    // Single app-namespaced write, prior data retained. Never access app/auth stores.
    this.#store.setItem(STORAGE_KEY,JSON.stringify({floor:next.sequence,current:{manifest:b64(manifest),object:b64(object)},previous:old.current}));
    return next.sequence;
  }
  async boot(){
    let value=null;
    try{const s=this.#read();try{value=await this.#valid(s.current);}catch{try{value=await this.#valid(s.previous);}catch{}}}catch{}
    if(!value){this.#root.removeAttribute('data-starborn-passive-focus');this.#root.removeAttribute('data-starborn-passive-selection');return false;}
    this.#root.setAttribute('data-starborn-passive-focus',value.focusRing);
    this.#root.setAttribute('data-starborn-passive-selection',value.selection);
    return true;
  }
}
// Actual entry stays off. No query-param/test-mode bypass, no global bridge,
// no production account, persistence, transport or remote code access.
export function startPassiveDisplay(){return PRODUCTION_TRUST===null ? 'disabled' : 'unconfigured';}
export { canonical, hash };
