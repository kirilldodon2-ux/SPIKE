/** SPIKE — Welcome / notch reveal study using the owner's real native footage. */
import { createRequire } from 'node:module';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { mkdir, writeFile } from 'node:fs/promises';
import { spawn } from 'node:child_process';
import { once } from 'node:events';

const here=dirname(fileURLToPath(import.meta.url)), root=resolve(here,'../..');
const captionLanguage=process.argv.includes('--captions-ru')?'ru':process.argv.includes('--captions-en')?'en':null;
const outro=process.argv.includes('--outro')||Boolean(captionLanguage);
const kristi=process.argv.includes('--kristi')||outro;
const sourceOutput=resolve(here,'output/live-study');
const output=resolve(here,captionLanguage?`output/live-final-${captionLanguage}`:outro?'output/live-kristi-outro':kristi?'output/live-kristi':'output/live-study');
const deps=process.env.SPIKE_PROMO_DEPS||'/Users/kirilldodon/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules';
const {createCanvas,loadImage,GlobalFonts}=createRequire(resolve(deps,'package.json'))('@napi-rs/canvas');
GlobalFonts.registerFromPath('/System/Library/Fonts/SFNS.ttf','SpikeSF');
const W=1920,H=1080,FPS=60,DURATION=kristi?18:15;
const canvas=createCanvas(W,H),ctx=canvas.getContext('2d');
const background=await loadImage(resolve(sourceOutput,'source-0.png'));
const icon=await loadImage(resolve(root,'docs/assets/spike-icon-light.png'));
// The supplied PNG already has real alpha. Animation masks stay in memory;
// each coloured source pixel belongs to one letter, with its original RGBA.
let art=null;
if(kristi){
 const original=await loadImage(process.env.SPIKE_PROMO_ART||resolve(here,'assets/kristi-spike-original.png'));
 const raw=createCanvas(original.width,original.height),rctx=raw.getContext('2d');rctx.drawImage(original,0,0);
 const pixels=rctx.getImageData(0,0,original.width,original.height).data;
 const colours=[[255,0,0],[64,255,0],[255,255,0],[175,0,255],[0,170,255]];
 const ids=new Uint8Array(original.width*original.height);
 const bounds=colours.map(()=>[original.width,original.height,-1,-1]);
 for(let i=0;i<pixels.length;i+=4){
  if(!pixels[i+3])continue;
  let best=0,distance=Infinity;
  for(let j=0;j<colours.length;j++){
   const d=colours[j].reduce((n,c,k)=>n+(pixels[i+k]-c)**2,0);
   if(d<distance){distance=d;best=j;}
  }
  const pos=i/4,x=pos%original.width,y=Math.floor(pos/original.width);ids[pos]=best;
  const b=bounds[best];b[0]=Math.min(b[0],x);b[1]=Math.min(b[1],y);b[2]=Math.max(b[2],x);b[3]=Math.max(b[3],y);
 }
 const layers=bounds.map(b=>{
  const [x,y,right,bottom]=b,w=right-x+1,h=bottom-y+1;
  if(w<=0||h<=0)throw new Error('Artist source must contain all five coloured letters.');
  const image=createCanvas(w,h),context=image.getContext('2d');
  return {x,y,w,h,image,context,data:context.createImageData(w,h)};
 });
 for(let i=0;i<pixels.length;i+=4){
  if(!pixels[i+3])continue;
  const pos=i/4,x=pos%original.width,y=Math.floor(pos/original.width),l=layers[ids[pos]];
  l.data.data.set(pixels.subarray(i,i+4),((y-l.y)*l.w+x-l.x)*4);
 }
 layers.forEach(l=>{l.context.putImageData(l.data,0,0);delete l.data;});
 const left=Math.min(...bounds.map(b=>b[0])),top=Math.min(...bounds.map(b=>b[1]));
 const right=Math.max(...bounds.map(b=>b[2])),bottom=Math.max(...bounds.map(b=>b[3]));
 art={layers,cx:(left+right+1)/2,cy:(top+bottom+1)/2,width:right-left+1,height:bottom-top+1,scale:1000/(right-left+1)};
}
// Continue the clean scenery by its edge colours. Copying/stetching the partial
// desktop would leave vertical seams, repeat the cursor and distort the mountains.
const sample=createCanvas(1110,952),sampleCtx=sample.getContext('2d');
sampleCtx.drawImage(background,0,0);
const samplePixels=sampleCtx.getImageData(0,0,1110,952).data;
const scenery=createCanvas(3024,1964),sceneryCtx=scenery.getContext('2d');
const sceneryPixels=sceneryCtx.createImageData(3024,1964);
for(let y=0;y<1964;y++){
 const sy=Math.min(y,760),p=Math.max(0,(y-760)/(1964-760));
 const li=(sy*1110+6)*4,ri=(sy*1110+1070)*4;
 for(let x=0;x<3024;x++){
  const h=Math.max(0,Math.min(1,(x-957)/1110)),at=(y*3024+x)*4;
  for(let c=0;c<3;c++){
   const sky=samplePixels[li+c]+(samplePixels[ri+c]-samplePixels[li+c])*h;
   sceneryPixels.data[at+c]=Math.round(sky+([169,132,103][c]-sky)*p);
  }
  sceneryPixels.data[at+3]=255;
 }
}
sceneryCtx.putImageData(sceneryPixels,0,0);
if(!outro){
sceneryCtx.fillStyle='#735440';sceneryCtx.beginPath();sceneryCtx.moveTo(0,1600);
sceneryCtx.bezierCurveTo(460,1540,560,1320,1050,1490);
sceneryCtx.bezierCurveTo(1410,1300,1680,1490,1980,1470);
sceneryCtx.bezierCurveTo(2300,1530,2760,1330,3024,1580);
sceneryCtx.lineTo(3024,1964);sceneryCtx.lineTo(0,1964);sceneryCtx.closePath();sceneryCtx.fill();
}
const shots=kristi?[
 {id:'open',from:2,to:5.1,source:.35,hold:.95,frames:186,height:424,caption:'Music. In motion.'},
 {id:'deep-clean',from:5.1,to:7.35,source:23.5,frames:135,height:852,caption:'Go deeper.'},
 {id:'colour',from:7.35,to:8.6,source:25.8,frames:75,height:852,caption:'Make it yours.'},
 {id:'identity',from:8.6,to:10.6,source:52.25,frames:120,height:852,caption:'Your mark. Your motion.'},
 {id:'visual',from:10.6,to:13.3,source:66,frames:162,height:852,caption:'Feel the rhythm.'},
 {id:'mirror',from:13.3,to:15.4,source:10.05,frames:126,height:424,caption:'A moment for you.'},
 {id:'close',from:15.4,to:16.35,source:80.6,frames:57,height:424,caption:''},
]:[
 {id:'open',from:1,to:4.1,source:.35,hold:.95,frames:186,height:424,caption:'Music. In motion.'},
 {id:'deep',from:4.1,to:6.35,source:22.7,frames:135,height:852,caption:'Go deeper.'},
 {id:'colour',from:6.35,to:7.6,source:25.8,frames:75,height:852,caption:'Make it yours.'},
 {id:'visual',from:7.6,to:10.3,source:66,frames:162,height:852,caption:'Feel the rhythm.'},
 {id:'mirror',from:10.3,to:12.4,source:10.05,frames:126,height:424,caption:'A moment for you.'},
 {id:'close',from:12.4,to:13.35,source:80.6,frames:57,height:424,caption:''},
];
await mkdir(output,{recursive:true});
const clamp=x=>Math.max(0,Math.min(1,x));
const ease=x=>1-(1-clamp(x))**4;
const smooth=x=>{x=clamp(x);return x*x*(3-2*x);};
const mix=(a,b,p)=>a+(b-a)*p;
const progress=(t,a,b)=>smooth((t-a)/(b-a));
// Editorial language variants share native footage, picture timing and sound.
// The recorded app UI is Russian; these captions do not simulate a localized app.
const copy={
 en:{welcome:'Welcome to',credit:'Artwork by Kristi',open:'Music on the left. In motion.',
 'deep-clean':'Deep settings. Live changes.',colour:'Colour. Glass. Your choice.',
 identity:'Your image. Your motion.',visual:'ASCII that moves with sound.',
 mirror:'Mirror on the right. A moment for you.',
 ending:'Two sides. One little space.',cta:'Free preview · GitHub · dodon.one'},
 ru:{welcome:'Знакомьтесь',credit:'Рисунок Кристи',open:'Музыка слева. В движении.',
 'deep-clean':'Глубже в настройки. Изменения сразу.',colour:'Цвет. Стекло. На ваш вкус.',
 identity:'Ваша картинка. Ваше движение.',visual:'ASCII в ритме музыки.',
 mirror:'Зеркало справа. Момент для себя.',
 ending:'Две стороны. Немного своего пространства.',cta:'Бесплатное превью · GitHub · dodon.one'},
};
const words=captionLanguage?copy[captionLanguage]:null;
function rr(x,y,w,h,r){ctx.beginPath();ctx.roundRect(x,y,w,h,r);}
function label(str,x,y,size,alpha=1,colour='#18191d',weight=500){
 ctx.save();ctx.globalAlpha*=clamp(alpha);ctx.fillStyle=colour;
 ctx.font=`${weight} ${size}px SpikeSF`;ctx.textAlign='center';ctx.textBaseline='middle';
 ctx.fillText(str,x,y);ctx.restore();
}
function artistIntro(t){
 const exit=progress(t,1.65,2.22),alpha=1-progress(t,1.78,2.22);
 label(words?.welcome||'Welcome',960,155,58,ease(t/.2)*(1-progress(t,1.55,1.96)),'#56525d',500);
 if(words)label(words.credit,960,946,26,progress(t,.25,.5)*(1-progress(t,1.50,1.8)),'#746c7c',400);
 if(alpha<=0)return;
 ctx.save();ctx.translate(960,mix(570,210,exit));ctx.scale(mix(1,.38,exit),mix(1,.38,exit));
 art.layers.forEach((l,i)=>{
  const p=clamp((t-(.1+i*.09))/.58),settle=1+2.1*(p-1)**3+1.1*(p-1)**2;
  const visible=smooth(p/.3);if(visible<=0)return;
  const tilt=[-.10,.075,-.07,.06,.09][i]*(1-settle)+Math.sin(t*4+i)*.008*smooth(p);
  const x=(l.x+l.w/2-art.cx)*art.scale,y=(l.y+l.h/2-art.cy)*art.scale;
  ctx.save();ctx.globalAlpha=alpha*visible;
  ctx.translate(x,y+80*(1-settle));ctx.rotate(tilt);const s=art.scale*mix(.80,1,settle);ctx.scale(s,s);
  ctx.drawImage(l.image,-l.w/2,-l.h/2);ctx.restore();
 });ctx.restore();
}
const cache=new Map();
async function footage(shot,index){
 index=Math.max(1,Math.min(shot.frames,index));
 const key=`${shot.id}/${String(index).padStart(5,'0')}.jpg`;
 if(!cache.has(key))cache.set(key,await loadImage(resolve(sourceOutput,'frames',key)));
 const value=cache.get(key);
 // Keep decoded image memory bounded during long exports and random still sampling.
 if(cache.size>8)cache.delete(cache.keys().next().value);
 return value;
}
function wallpaper(){
 // Unrecorded scenery is editorial; only the clipped native surface is footage.
 ctx.drawImage(scenery,-1512,0);
}
// Editorial tracing guides reveal the supplied raster along its strokes. They
// are animation masks, not replacement letterforms or the artist's brush history.
const tracing=[
 [[[.78,.07],[.63,.035],[.46,.06],[.32,.11],[.29,.18],[.37,.25],[.55,.32],[.73,.40],[.87,.51],[.94,.64],[.91,.76],[.80,.87],[.61,.94],[.40,.95],[.23,.90],[.12,.81],[.065,.69],[.065,.60]]],
 [[[.13,.035],[.13,.96]],[[.13,.11],[.38,.12],[.65,.20],[.82,.31],[.82,.39],[.63,.47],[.34,.51],[.13,.51]]],
 [[[.52,.11],[.33,.12],[.23,.21],[.40,.29],[.65,.28],[.76,.18],[.61,.10],[.52,.11]],[[.49,.43],[.46,.96]]],
 [[[.21,.025],[.21,.98]],[[.87,.57],[.66,.64],[.27,.74],[.64,.84],[.95,.96]]],
 [[[.15,.48],[.45,.46],[.74,.38],[.80,.26],[.68,.13],[.48,.08],[.27,.14],[.13,.28],[.08,.48],[.14,.67],[.30,.83],[.53,.87],[.79,.79],[.93,.74]]],
];
function artistEnding(t){
 const scale=Math.min(2780/art.width,1750/art.height);
 ctx.save();ctx.translate(0,1010);ctx.scale(scale,scale);
 art.layers.forEach((l,i)=>{
  const p=clamp((t-(16.50+i*.07))/.65);if(p<=0)return;
  const x=l.x-art.cx,y=l.y-art.cy;
  if(p>=1){ctx.drawImage(l.image,x,y);return;}
  if(!l.reveal){l.reveal=createCanvas(l.w,l.h);l.revealCtx=l.reveal.getContext('2d');}
  const m=l.revealCtx;m.clearRect(0,0,l.w,l.h);m.strokeStyle='#fff';m.lineCap='round';m.lineJoin='round';
  m.lineWidth=Math.min(l.w,l.h)*[.32,.55,.82,.57,.54][i];
  const paths=tracing[i].map(points=>points.map(([a,b])=>[a*l.w,b*l.h]));
  let total=0;for(const path of paths)for(let j=1;j<path.length;j++)total+=Math.hypot(path[j][0]-path[j-1][0],path[j][1]-path[j-1][1]);
  let remaining=p*total;
  for(const path of paths){
   if(remaining<=0)break;
   m.beginPath();m.moveTo(...path[0]);
   for(let j=1;j<path.length&&remaining>0;j++){
    const [a,b]=[path[j-1],path[j]],length=Math.hypot(b[0]-a[0],b[1]-a[1]),part=Math.min(1,remaining/length);
    m.lineTo(mix(a[0],b[0],part),mix(a[1],b[1],part));remaining-=length;
   }
   m.stroke();
  }
  m.globalCompositeOperation='source-in';m.drawImage(l.image,0,0);m.globalCompositeOperation='source-over';
  ctx.drawImage(l.reveal,x,y);
 });ctx.restore();
}
function device(image,shot,t,scale,top,alpha=1){
 if(alpha<=0)return;
 ctx.save();ctx.globalAlpha*=alpha;ctx.translate(W/2,top);ctx.scale(scale,scale);
 // Original, schematic laptop geometry; no Apple marketing artwork is used.
 ctx.save();ctx.shadowColor='rgba(31,24,49,.28)';ctx.shadowBlur=85;ctx.shadowOffsetY=30;
 const casing=ctx.createLinearGradient(-1548,0,1548,0);
 casing.addColorStop(0,'#565863');casing.addColorStop(.48,'#b6b9c4');casing.addColorStop(1,'#535762');
 ctx.fillStyle=casing;rr(-1548,-40,3096,2056,64);ctx.fill();ctx.restore();
 ctx.fillStyle='#111215';rr(-1534,-26,3068,2030,52);ctx.fill();
 ctx.save();rr(-1512,0,3024,1964,26);ctx.clip();wallpaper();
 let width=1066,height=shot.height,radius=68;
 const sourceTime=shot.source+Math.max(0,t-shot.from-(shot.hold||0));
 if(shot.id==='open'){
  const p=smooth((sourceTime-.79)/.31);
  width=mix(498,1066,p);height=mix(64,424,p);radius=mix(22,68,p);
 }else if(shot.id==='close'){
  const p=1-smooth((sourceTime-81.04)/.31);
  width=mix(498,1066,p);height=mix(64,424,p);radius=mix(22,68,p);
 }
 const sourceX=18+(1066-width)/2;
 ctx.save();rr(-width/2,0,width,height,[0,0,radius,radius]);ctx.clip();
 ctx.drawImage(image,sourceX,0,width,height,-width/2,0,width,height);ctx.restore();
 if(outro&&t>=16.35)artistEnding(t);
 // The physical cut-out is a presentation overlay, absent from screen recordings.
 ctx.fillStyle='#08090b';rr(-190,-3,380,67,[0,0,18,18]);ctx.fill();
 ctx.fillStyle='#151921';ctx.beginPath();ctx.arc(0,28,5,0,Math.PI*2);ctx.fill();
 ctx.restore();
 const deck=ctx.createLinearGradient(0,2010,0,2155);
 deck.addColorStop(0,'#c2c4ce');deck.addColorStop(.30,'#9396a1');deck.addColorStop(1,'#585c66');
 ctx.fillStyle=deck;ctx.beginPath();ctx.moveTo(-1548,2010);ctx.lineTo(1548,2010);
 ctx.lineTo(1735,2122);ctx.quadraticCurveTo(1758,2152,1708,2160);
 ctx.lineTo(-1708,2160);ctx.quadraticCurveTo(-1758,2152,-1735,2122);ctx.closePath();ctx.fill();
 ctx.fillStyle='rgba(53,56,65,.45)';rr(-270,2014,540,29,[0,0,18,18]);ctx.fill();
 ctx.restore();
}
function camera(t){
 // Preserve the approved native camera moves; the artist intro adds one second,
 // and the new Identity scene holds the Deep framing for two seconds.
 if(kristi)t-=t>=10.6?3:1;
 const arrival=ease((t-1)/.66),push=progress(t,1.82,2.86);
 let scale=mix(.374,1.20,push),top=mix(mix(1090,150,arrival),110,push);
 const deep=progress(t,3.83,4.28);scale=mix(scale,.94,deep);top=mix(top,85,deep);
 const mirror=progress(t,10.15,10.7);scale=mix(scale,1.2,mirror);top=mix(top,112,mirror);
 const pull=progress(t,13.02,13.85);scale=mix(scale,.374,pull);top=mix(top,140,pull);
 return {scale,top};
}
async function frame(t){
 ctx.resetTransform();ctx.globalAlpha=1;ctx.clearRect(0,0,W,H);
 const paper=ctx.createLinearGradient(0,0,W,H);
 paper.addColorStop(0,'#faf9fc');paper.addColorStop(.5,'#f4f0f8');paper.addColorStop(1,'#ece5f3');
 ctx.fillStyle=paper;ctx.fillRect(0,0,W,H);
 const glow=ctx.createRadialGradient(1010,580,5,1010,580,770);
 glow.addColorStop(0,'rgba(235,126,184,.13)');glow.addColorStop(.6,'rgba(190,179,240,.08)');glow.addColorStop(1,'rgba(190,179,240,0)');
 ctx.fillStyle=glow;ctx.fillRect(0,0,W,H);
 if(kristi)artistIntro(t);
 const intro=kristi?0:1-progress(t,.97,1.56),introIn=ease(t/.20);
 const lift=mix(34,0,ease(t/.45));
 label('Welcome',960,282+lift,58,intro*introIn,'#56525d',500);
 label('SPIKE',960,400+lift,144,intro*introIn,'#17171c',600);
 // This small Pulse is a temporary brand cue. The artist's forthcoming work gets
 // this intro beat; there is no fake or generated substitute for her illustration.
 if(intro>0){ctx.save();ctx.globalAlpha=intro*smooth((t-.14)/.28);ctx.drawImage(icon,904,527,112,112);ctx.restore();}
 if(t>=(kristi?2:1)){
  let shot=shots.find(s=>t>=s.from&&t<s.to)||shots.at(-1);
  const raw=1+Math.floor(Math.max(0,t-shot.from-(shot.hold||0))*FPS+1e-7);
  const image=await footage(shot,raw);
  const cam=camera(t);device(image,shot,outro&&t>=16.35?t:Math.min(t,shot.to-.001),cam.scale,cam.top);
  const captionAlpha=progress(t,shot.from+.11,shot.from+.31)*(1-progress(t,shot.to-.28,shot.to-.08))*(shot.id==='open'?progress(t,kristi?3.3:2.3,kristi?3.65:2.65):1);
  const y=shot.height===852?998:842;
  if(t<(kristi?15.4:12.4))label(words?.[shot.id]||shot.caption,960,y,40,captionAlpha,'#48414f',500);
 }
 const finish=progress(t,kristi?16.15:13.15,kristi?16.75:13.75);
 const footer=outro?progress(t,16.85,17.08):finish;
 label('SPIKE',960,58,58,finish,'#17171c',600);
 label(words?.ending||'Two sides. One little space.',960,985,34,footer,'#514a59',500);
 label(words?.cta||(outro&&t>=16.35?'Free preview · GitHub · dodon.one':'Free preview · GitHub'),960,1035,30,footer,'#746c7c',400);
}
await writeFile(resolve(output,'timeline.json'),JSON.stringify({fps:FPS,duration:DURATION,shots,captionLanguage,recordedUILanguage:'ru',copy:words||undefined,notch:'Schematic physical overlay; not in native recording',audio:'Original cues only, source audio excluded',illustration:kristi?'Kristi original PNG; alpha/colours preserved, five letter animation masks':'Pending Kristi original',ending:outro?'16.35–18s: in-screen stroke reveal + GitHub · dodon.one; desktop gradient without hill silhouette throughout':undefined},null,2));
if(process.argv.includes('--stills')){
 const checks=kristi?[['welcome',1.1],['art-entry',.35],['art-exit',1.9],['device',2.75],['reveal',3.55],['media',4.2],['deep',6.2],['colour',8.15],['identity',9.8],['visual',12.65],['mirror',14.5],['closing',15.9],['end',17.6]]:[['welcome',.65],['device',1.75],['reveal',2.55],['media',3.2],['deep',5.2],['colour',7.15],['visual',9.65],['mirror',11.5],['closing',12.9],['end',14.6]];
 for(const [name,t] of checks){
  await frame(t);await writeFile(resolve(output,`check-${name}.png`),canvas.toBuffer('image/png'));
 }
 if(outro)for(const t of [16.35,16.7,17.0,17.3,17.6,17.95]){await frame(t);await writeFile(resolve(output,`ending-${t.toFixed(2)}.png`),canvas.toBuffer('image/png'));}
 process.exit(0);
}
const encoder=spawn(process.env.SPIKE_FFMPEG||'/opt/homebrew/bin/ffmpeg',[
 '-hide_banner','-loglevel','warning','-y','-f','image2pipe','-framerate',String(FPS),'-vcodec','png','-i','pipe:0',
 ...(captionLanguage?['-an','-c:v','qtrle','-pix_fmt','argb',resolve(output,'captions.mov')]:
 ['-an','-c:v','libx264','-preset','fast','-crf','18','-pix_fmt','yuv420p','-movflags','+faststart',resolve(output,'silent.mp4')])
],{stdio:['pipe','ignore','inherit']});
const finished=once(encoder,'close');
for(let i=0;i<DURATION*FPS;i++){
 const t=i/FPS;
 if(captionLanguage){
  // Repaint only text bands over the approved v03 picture. The clean matte is
  // drawn by the same compositor, including any scenery/illustration beneath it.
  // Source actions, cursor, settings and device camera are kept from the base MP4.
  ctx.resetTransform();ctx.clearRect(0,0,W,H);ctx.save();ctx.beginPath();
  if(t<2){ctx.rect(300,108,1320,103);ctx.rect(300,914,1320,65);}
  else if(t<15.4){
   const shot=shots.find(s=>t>=s.from&&t<s.to);
   ctx.rect(300,shot.height===852?949:793,1320,101);
  }else if(t>=16.35)ctx.rect(300,954,1320,113);
  ctx.clip();await frame(t);ctx.restore();
 }else await frame(t);
 if(!captionLanguage&&i===Math.round((kristi?1.1:3.2)*FPS))await writeFile(resolve(output,'poster.png'),canvas.toBuffer('image/png'));
 if(!encoder.stdin.write(canvas.toBuffer('image/png')))await once(encoder.stdin,'drain');
 if(i%120===0)console.log(`Live montage ${i}/${DURATION*FPS}`);
}
encoder.stdin.end();const [code]=await finished;
if(code!==0)throw new Error(`FFmpeg exited ${code}`);
console.log('Live motion study rendered.');
