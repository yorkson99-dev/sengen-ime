#!/usr/bin/env node
// M-B offline migration tool. No runtime dependency, no source changes.
// The frozen combined T0 map is a read-only migration input, never overwritten.
import {readFileSync,lstatSync,mkdirSync,writeFileSync,rmSync,readdirSync} from "node:fs";
import {join,resolve,dirname} from "node:path";
import {fileURLToPath} from "node:url";
import {createHash} from "node:crypto";
import {TextDecoder} from "node:util";
function failUnless(ok,msg){if(!ok)throw Error(msg)}
function parseMap(text){
 const [H,V,K]=["#PRAGMA:VANGUARD_HOMA_LEXICON_HEADER","#PRAGMA:VANGUARD_HOMA_LEXICON_VALUES","#PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP"];
 failUnless(typeof text==="string"&&text.endsWith("\n")&&!text.includes("\r"),"noncanonical text encoding");
 const lines=text.slice(0,-1).split("\n"),v=lines.indexOf(V),k=lines.indexOf(K);failUnless(lines[0]===H&&v>0&&k>v&&lines.lastIndexOf(V)===v&&lines.lastIndexOf(K)===k,"invalid markers");
 const header=new Map();for(const line of lines.slice(1,v)){const p=line.split("\t");failUnless(p.length===2&&p[0]&&!header.has(p[0]),"invalid header");header.set(...p)}
 const rows=lines.slice(v+1,k),keys=lines.slice(k+1);
 failUnless(header.get("VERSION")==="2.0"&&header.get("TYPE")==="TYPING"&&header.get("READING_SEPARATOR")==="-"&&header.get("ENTRY_COUNT")===String(rows.length)&&header.get("KEY_COUNT")===String(keys.length),"invalid version or counts");
 const groups=new Map();let cursor=0;
 for(const line of keys){const p=line.split("\t"),[key,offset,size]=p;failUnless(p.length===3&&key&&!groups.has(key)&&offset===String(cursor)&&/^[1-9]\d*$/.test(size)&&Number(size)<=rows.length-cursor,"invalid indexed span");const group=rows.slice(cursor,cursor+Number(size));failUnless(group.every(x=>x&&x.includes("\t")),"invalid row");groups.set(key,group);cursor+=Number(size)}
 failUnless(cursor===rows.length&&groups.size>0,"incomplete map");
 return {header,groups};
}
function encodeMap(header,groups){
 const h=new Map(header),rows=[],keys=[];
 for(const [key,g] of groups){if(!g.length)continue;keys.push(key+"\t"+rows.length+"\t"+g.length);for(const row of g)rows.push(row);}
 failUnless(keys.length>0,"empty asset");
 h.set("ENTRY_COUNT",String(rows.length));h.set("KEY_COUNT",String(keys.length));
 return ["#PRAGMA:VANGUARD_HOMA_LEXICON_HEADER",...[...h].map(x=>x.join("\t")),"#PRAGMA:VANGUARD_HOMA_LEXICON_VALUES",...rows,"#PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP",...keys].join("\n")+"\n";
}
function rowType(row){
 const p=row.split("\t");
 if(row.startsWith(">")){failUnless(p.length===2&&/^>[1-9]\d*$/.test(p[0])&&p[1],"invalid grouped row");return Number(p[0].slice(1))}
 if(row.startsWith("@")){failUnless(p.length===3&&p[0].length>1&&Number.isFinite(Number(p[0].slice(1))),"invalid typing row");return null;}
 if(row.startsWith("!")){failUnless(p.length>=5&&/^[1-9]\d*$/.test(p[1]),"invalid contextual row");return Number(p[1]);}
 // Explicit type in format C; legacy ambiguous formats are not silently split.
 failUnless(p.length>=3&&/^[1-9]\d*$/.test(p[2])&&p[1].trim()&&Number.isFinite(Number(p[1])),"unsupported legacy row");
 return Number(p[2]);
}
function isFunctional(type){return [4,8,9,10].includes(type)}
function functionalFromTSV(text,expectedCounts={4:223,9:728,10:8}){
 failUnless(text.endsWith("\n")&&!text.includes("\r"),"invalid functional TSV encoding");
 const groups=new Map(),seen=new Set(),counts={};
 for(const line of text.slice(0,-1).split("\n")){
   const p=line.split("\t"),[key,kind,value]=p;
   failUnless(p.length===3&&key&&value&&/^>(4|9|10)$/.test(kind)&&(kind===">4")===key.startsWith("_"),"invalid functional TSV row");
   const identity=key+"\t"+kind;failUnless(!seen.has(identity),"duplicate functional group");seen.add(identity);const type=kind.slice(1);counts[type]=(counts[type]||0)+1;
   if(!groups.has(key))groups.set(key,[]);groups.get(key).push(kind+"\t"+value);
 }
 failUnless(JSON.stringify(Object.entries(counts).sort())===JSON.stringify(Object.entries(expectedCounts).sort()),"functional count mismatch");
 if(expectedCounts[4]===223)for(const ch of "ABCDEFGHIJKLMNOPQRSTUVWXYZ")failUnless(seen.has("_letter_"+ch+"\t>4"),"missing Shift letter");
 const ordered=new Map([...groups].sort((a,b)=>a[0]<b[0]?-1:a[0]>b[0]?1:0));
 const header=new Map([["VERSION","2.0"],["TYPE","TYPING"],["READING_SEPARATOR","-"],["DEFAULT_PROB_4","0"],["DEFAULT_PROB_9","-13"],["DEFAULT_PROB_10","-1"]]);
 return {groups:ordered,header,counts,text:encodeMap(header,ordered)};
}
function splitMap(merged,reference){
 const input=parseMap(merged),language=new Map(),actual=new Map(),weights={4:"0",9:"-13",10:"-1"};
 const keys=[...input.groups.keys()];
 const scalarLess=(a,b)=>{const x=Array.from(a,c=>c.codePointAt(0)),y=Array.from(b,c=>c.codePointAt(0));for(let i=0;i<Math.min(x.length,y.length);i++){if(x[i]!==y[i])return x[i]<y[i]}return x.length<y.length};
 failUnless(keys.every((key,i)=>i===0||scalarLess(keys[i-1],key)),"source key order is not canonical");
 for(const [k,w] of Object.entries(weights))failUnless(input.header.get("DEFAULT_PROB_"+k)===w,"functional weight mismatch");
 let mixed=0,languageRows=0,funcRows=0;
 for(const [key,rows] of input.groups){
   const l=[],f=[];let seenFunction=false;
   for(const row of rows){
     const ty=rowType(row);
     if(isFunctional(ty)){
       failUnless(/^>(4|9|10)\t/.test(row),"unexpected functional representation");
       f.push(row);seenFunction=true;
     }else{
       failUnless(!key.startsWith("_")&&!seenFunction,"nonfunctional reserved key or interleaved rows");
       l.push(row);
     }
   }
   if(l.length){language.set(key,l);languageRows+=l.length}
   if(f.length){actual.set(key,f);funcRows+=f.length}
   if(l.length&&f.length)mixed++;
 }
 failUnless(actual.size===reference.groups.size&&[...reference.groups].every(([key,g])=>JSON.stringify(g)===JSON.stringify(actual.get(key))),"functional source mismatch/order");
 const lh=new Map([...input.header].filter(([key])=>!/^DEFAULT_PROB_(4|8|9|10)$/.test(key)));
 const lt=encodeMap(lh,language),ft=reference.text,lp=parseMap(lt),fp=parseMap(ft);
 failUnless(lp.groups.size===language.size&&fp.groups.size===actual.size&&[...lp.groups.values()].every(g=>g.every(row=>!isFunctional(rowType(row)))),"split invalid");
 // Verify every original per-key row and order, including shared phonetic keys.
 const union=new Set([...lp.groups.keys(),...fp.groups.keys()]);
 failUnless(union.size===input.groups.size&&[...input.groups].every(([k,g])=>JSON.stringify(g)===JSON.stringify([...(lp.groups.get(k)||[]),...(fp.groups.get(k)||[])])),"roundtrip mismatch");
 failUnless([...input.header].every(([k,v])=>k==="ENTRY_COUNT"||k==="KEY_COUNT"||/^DEFAULT_PROB_(4|8|9|10)$/.test(k)||lp.header.get(k)===v),"language metadata changed");
 return {language:lt,functional:ft,stats:{originalKeys:input.groups.size,languageKeys:language.size,functionalKeys:actual.size,sharedKeys:mixed,languageRows,functionalGroups:funcRows,allOriginalRowsPreserved:true,languageWeightsPreserved:true,functionalWeightsPreserved:true}};
}
function selfTest(){
 const reference=functionalFromTSV("_letter_A\t>4\tＡ|A\nㄧ\t>9\t☀️|🌞\nㄧ\t>10\tㄧ\n",{4:1,9:1,10:1});
 const h=new Map([["VERSION","2.0"],["TYPE","TYPING"],["READING_SEPARATOR","-"],["DEFAULT_PROB_4","0"],["DEFAULT_PROB_7","-11"],["DEFAULT_PROB_9","-13"],["DEFAULT_PROB_10","-1"]]);
 const g=new Map([["_letter_A",[">4\tＡ|A"]],["ㄧ",["@-2\t一\t一",">7\t一",">9\t☀️|🌞",">10\tㄧ"]],["ㄧˇ",["@-3\t以\t以"]]]);
 const source=encodeMap(h,g),result=splitMap(source,reference);let n=0;
 const check=x=>{failUnless(x,"self-test "+n);n++};
 check(result.stats.sharedKeys===1&&result.stats.functionalGroups===3);
 check(parseMap(result.language).groups.get("ㄧ").join("\n")==="@-2\t一\t一\n>7\t一");
 check(!parseMap(result.language).header.has("DEFAULT_PROB_9"));
 check(parseMap(result.functional).header.size===8&&!parseMap(result.functional).header.has("DEFAULT_PROB_7"));
 check(splitMap(source.replace("@-2\t一\t一","@-9\t一\t一"),reference).functional===result.functional);
 const ref2=functionalFromTSV("_letter_A\t>4\tＡ|A\nㄧ\t>9\t🌞|☀️\nㄧ\t>10\tㄧ\n",{4:1,9:1,10:1});
 check(splitMap(source.replace("☀️|🌞","🌞|☀️"),ref2).language===result.language);
 for(const bad of [
 source.replace("DEFAULT_PROB_9\t-13","DEFAULT_PROB_9\t-12"),
 source.replace("☀️|🌞","🌞|☀️"),
 source.replace(">9\t☀️|🌞",">8\t☀️|🌞"),
 source.replace(">9\t☀️|🌞","!☀️\t9\t-13\t甲\t-1"),
 source.replace("@-2\t一\t一\n>7\t一\n>9\t☀️|🌞",">9\t☀️|🌞\n@-2\t一\t一\n>7\t一"),
 source.replace("ㄧˇ\t5\t1","ㄧˇ\t4\t1"),
 source.replace("ENTRY_COUNT\t6","ENTRY_COUNT\t5"),
 source.replace("_letter_A\t0\t1","_letter_A\t1\t1"),
 source.replace("@-3\t以\t以","以\t-3\t10"),
 ]){let rejected=false;try{splitMap(bad,reference)}catch{rejected=true}check(rejected)}
 for(const bad of ["_letter_A\t>4\tA\n_letter_A\t>4\tA\n","ㄧ\t>4\tA\n","_letter_A\t>8\tA\n"]){let rejected=false;try{functionalFromTSV(bad,{4:1})}catch{rejected=true}check(rejected)}
 return n;
}
const sha=b=>createHash("sha256").update(b).digest("hex");
function pinned(path,digest,limit){
 const st=lstatSync(path);failUnless(st.isFile()&&st.size>0&&st.size<=limit,"invalid input file");
 const b=readFileSync(path);failUnless(b.length<=limit&&sha(b)===digest,"input SHA mismatch");
 return new TextDecoder("utf-8",{fatal:true}).decode(b);
}
try {
 const a=process.argv.slice(2);
 if(a.length===1&&a[0]==="--self-test")console.log("M-B self-tests: "+selfTest());
 else{
  failUnless(a.length===3&&["--split-frozen-t0","--verify-split-directory","--verify-bundle"].includes(a[0]),"usage: node Scripts/sengen-split-t0-assets.mjs MODE T0_TEXTMAP OUTPUT_OR_RESOURCES");
  const sourceSha="6b3fa4e1303464032d370bad021d364e0625766dd89162fcdd776fd814da1ab3",functionSha="85260949a6ba8912c33ca79dff5caf0bfdf7351fa396c72fb5b1daab41555b49";
  const root=resolve(dirname(fileURLToPath(import.meta.url)),"..");
  const frozen=pinned(join(root,"data/chihane/functional/vanguard-4.9.2.tsv"),functionSha,1024*1024);
  const result=splitMap(pinned(a[1],sourceSha,128*1024*1024),functionalFromTSV(frozen));
  const out=resolve(a[2]),names=["ChihaneLanguage.txtMap","SengenFunctional.txtMap","split-receipt.json"];
  const receipt={schema:"sengen.t0m.split-assets.v1",sourceSha,functionalSourceSha:functionSha,languageSha:sha(result.language),functionalSha:sha(result.functional),stats:result.stats,runtime:"NOT_RUN",scope:"DATA_EQUIVALENCE_ONLY"};
  if(a[0]!=="--split-frozen-t0"){
   const found=new Map(names.map(n=>[n,[]]));
   function scan(dir){
    failUnless(lstatSync(dir).isDirectory(),"invalid asset directory");
    for(const entry of readdirSync(dir,{withFileTypes:true})){
      const p=join(dir,entry.name);
      if(entry.name==="VanguardFactoryDict4Typing.txtMap")throw Error("legacy combined asset in split output");
      if(found.has(entry.name)){failUnless(entry.isFile()&&!entry.isSymbolicLink(),"invalid asset member");found.get(entry.name).push(p);}
      else if(a[0]==="--verify-bundle"&&entry.isDirectory()&&!entry.isSymbolicLink())scan(p);
    }
   }
   scan(out);
   failUnless([...found.values()].every(x=>x.length===1),"missing or duplicate split asset");
   const [lp,fp,rp]=names.map(n=>found.get(n)[0]);
   failUnless(dirname(lp)===dirname(fp)&&dirname(lp)===dirname(rp),"split asset pair must share resource directory");
   pinned(lp,receipt.languageSha,128*1024*1024);pinned(fp,receipt.functionalSha,1024*1024);
   failUnless(JSON.stringify(JSON.parse(readFileSync(rp,"utf8")))===JSON.stringify(receipt),"receipt differs from recomputed frozen split");
   console.log(JSON.stringify(receipt,null,2));
  }else{
  mkdirSync(out,{mode:0o700}); // must not exist; never overwrite baseline
  const created=[];
  try{
   for(const [i,content] of [result.language,result.functional,JSON.stringify(receipt,null,2)+"\n"].entries()){const file=join(out,names[i]);writeFileSync(file,content,{flag:"wx",mode:0o600});created.push(file);}
  }catch(e){for(const file of created)rmSync(file,{force:true});throw e}
  console.log(JSON.stringify(receipt,null,2));
  }
 }
}catch(e){console.error("M-B split blocked: "+e.message);process.exitCode=2;}
