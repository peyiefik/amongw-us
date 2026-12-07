import http from 'node:http';
import {randomBytes,randomInt} from 'node:crypto';
import {readFile} from 'node:fs/promises';
const rooms=new Map();
const token=()=>randomBytes(24).toString('hex');
function fail(message){throw Error(message)}
function view(r,p){return {code:r.code,phase:r.phase,host:r.host===p.id,me:p.id,players:r.players.map(x=>({id:x.id,name:x.name,voted:!!r.votes[x.id]})),role:r.phase==='lobby'?null:r.impostor===p.id?'impostor':'raider',vote:r.votes[p.id]||null,results:r.phase==='results'?{impostor:r.impostor,votes:r.votes}:null}}
const server=http.createServer(async(req,res)=>{
const send=(status,data)=>{res.writeHead(status,{'Content-Type':'application/json','Cache-Control':'no-store'});res.end(JSON.stringify(data))};
try{
if(req.url==='/'&&req.method==='GET'){res.writeHead(200,{'Content-Type':'text/html; charset=utf-8'});return res.end(await readFile(new URL('./index.html',import.meta.url)))}
if(req.url!=='/api'||req.method!=='POST')return send(404,{error:'Not found'});
let raw='';for await(const chunk of req){raw+=chunk;if(raw.length>8192)return send(413,{error:'Request too large'})}
const b=JSON.parse(raw);let r=rooms.get(String(b.code||'').toUpperCase()),p;
if(['create','join'].includes(b.action)){
const name=String(b.name||'').trim();if(!name||name.length>30)fail('Enter a nickname (1–30 characters).');
if(b.action==='create'){let code;do{code=randomBytes(3).toString('hex').toUpperCase()}while(rooms.has(code));r={code,phase:'lobby',players:[],votes:{},impostor:null,updated:Date.now()};rooms.set(code,r)}
if(!r||r.phase!=='lobby')fail('Lobby unavailable.');
if(r.players.length>=10)fail('Squad is full.');
if(r.players.some(x=>x.name.toLowerCase()===name.toLowerCase()))fail('Nickname already taken.');
p={id:randomBytes(8).toString('hex'),secret:token(),name};r.players.push(p);if(!r.host)r.host=p.id;
}else{
if(!r)fail('Room not found.');p=r.players.find(x=>x.secret===b.secret);if(!p)fail('Session expired.');
const host=()=>{if(r.host!==p.id)fail('Commander only.')};
switch(b.action){
case 'state':break;
case 'start':host();if(r.phase!=='lobby'||r.players.length<3)fail('Need at least three players.');r.impostor=r.players[randomInt(r.players.length)].id;r.phase='raid';break;
case 'voting':host();if(r.phase!=='raid')fail('Raid not active.');r.phase='voting';break;
case 'vote':if(r.phase!=='voting'||r.votes[p.id])fail('Voting unavailable.');if(b.target===p.id||!r.players.some(x=>x.id===b.target))fail('Choose another player.');r.votes[p.id]=b.target;if(Object.keys(r.votes).length===r.players.length)r.phase='results';break;
case 'reveal':host();if(r.phase!=='voting')fail('Voting not active.');r.phase='results';break;
case 'reset':host();if(r.phase!=='results')fail('Finish the round first.');r.phase='lobby';r.impostor=null;r.votes={};break;
default:fail('Unknown action');
}}
r.updated=Date.now();send(200,{...view(r,p),secret:p.secret});
}catch(e){send(400,{error:e.message||'Invalid request'})}
});
setInterval(()=>{for(const [k,r] of rooms)if(Date.now()-r.updated>86400000)rooms.delete(k)},60000).unref();
server.listen(process.env.PORT||3000,'0.0.0.0',()=>console.log('AmonGW Us ready'));
