// Varied-phrasing tests for the smart search parser (rules + meaning split).
// Run: node web/search-parser.test.mjs
import {readFileSync} from 'node:fs';
import assert from 'node:assert';
const html=readFileSync(new URL('../docs/index.html',import.meta.url),'utf8');
const src=html.split('// [search-parser]')[1].split('// [/search-parser]')[0];
const people=[],photos=[]; // parser globals, overridden via injection below
const parseSearch=new Function('people','photos',src+';return parseSearch')(people,photos);
const P=[{id:'p1',name:'Pavan'},{id:'p2',name:'Naveen'},{id:'p3',name:'Mary Jane'}];
const PL=['Hyderabad','New York','beach'];
const NOW=new Date(2026,11,25); // 25 Dec 2026
const t=(q)=>parseSearch(q,P,PL,NOW);
let n=0;const eq=(q,k,v)=>{assert.deepStrictEqual(t(q)[k],v,q+' -> '+k);n++};

// meaning only / person + meaning
eq('black jacket','ids',[]);eq('black jacket','text','black jacket');
eq('Pavan in black jacket','ids',['p1']);eq('Pavan in black jacket','text','black jacket');
eq('pavan on scooty','text','scooty');
eq("show me Pavan's photos wearing a black jacket please",'text','black jacket');
eq('photos of pavan','text','');
// and = intersection, or = union, not = exclude
eq('Pavan and Naveen all photos','ids',['p1','p2']);eq('Pavan and Naveen all photos','mode','and');
eq('Pavan & Naveen together','ids',['p1','p2']);
eq('Pavan or Naveen','mode','or');eq('Pavan or Naveen','ids',['p1','p2']);
eq('Pavan without Naveen','excludeIds',['p2']);eq('not Naveen, Pavan','excludeIds',['p2']);
// chips / syntax (optional, never required)
eq('name:Pavan black jacket','ids',['p1']);eq('name:Pavan black jacket','text','black jacket');
eq('name:Pavan and name:Naveen on date:2024-11-02 in black jacket','ids',['p1','p2']);
eq('name:"Mary Jane" at beach','ids',['p3']);
eq('person:pav scooty','ids',['p1']); // unique prefix
eq('-name:Naveen Pavan','excludeIds',['p2']);
// dates: syntax + natural, many user styles
for(const q of['date:2024','in 2024','photos from 2024','during 2024'])
  assert.equal(t(q).date.label,'2024',q),n++;
for(const q of['date:2024-11','Nov 2024','in November 2024'])
  assert.equal(t(q).date.label,'Nov 2024',q),n++;
for(const q of['date:2024-11-02','Nov 2 2024','2 Nov 2024','on 2nd November 2024','2024-11-02'])
  assert.equal(t(q).date.from,new Date(2024,10,2).getTime(),q),n++;
eq('last month','date',{from:new Date(2026,10,1).getTime(),to:new Date(2026,11,1).getTime(),label:'last month'});
assert.equal(t('date:last-year').date.label,'2025');n++;
assert.equal(t('before 2024').date.to,new Date(2024,0,1).getTime());n++;
assert.equal(t('after 2024').date.from,new Date(2025,0,1).getTime());n++;
eq('Pavan last Diwali','text','last diwali'); // unknown event stays meaning, not a fake date
// places: syntax + known-place natural; unknown place stays meaning
eq('place:Hyderabad Pavan','places',['Hyderabad']);eq('Pavan in Hyderabad','places',['Hyderabad']);
eq('Mary Jane in New York','places',['New York']);eq('place:"New York"','places',['New York']);
eq('Pavan at beach','places',['beach']);eq('Pavan in Goa','text','goa');
// typos / prefixes / case / punctuation
eq('PAVAN!!! black jacket','ids',['p1']);eq('pav black jacket','ids',['p1']);
eq('pavna black jacket','ids',['p1']);eq('naveen, pavan','ids',['p2','p1']);
// negation of meaning, complex mix
eq('Pavan in black jacket, not blurry','negative','blurry');
eq('Pavan in black jacket, not blurry','text','black jacket');
const mix=t('show Pavan and Naveen together in Hyderabad, Nov 2024, black jacket, not blurry');
assert.deepStrictEqual(mix.ids,['p1','p2']);assert.deepStrictEqual(mix.places,['Hyderabad']);
assert.equal(mix.date.label,'Nov 2024');assert.equal(mix.text,'black jacket');
assert.equal(mix.negative,'blurry');n++;
// chips preview reflects understanding
assert.ok(t('name:Pavan date:2024 place:Hyderabad black jacket').chips
  .join(' ').includes('name:Pavan'));n++;
console.log(`search-parser: ${n} assertions passed`);
