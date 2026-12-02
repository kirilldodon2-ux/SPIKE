/** SPIKE — local 10-second motion study. No app capture or network. */
import { createRequire } from 'node:module';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { mkdir, writeFile } from 'node:fs/promises';
import { spawn } from 'node:child_process';
import { once } from 'node:events';

const here = dirname(fileURLToPath(import.meta.url));
const root = resolve(here, '../..');
const deps = process.env.SPIKE_PROMO_DEPS || '/Users/kirilldodon/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules';
const require = createRequire(resolve(deps, 'package.json'));
const { createCanvas, loadImage, GlobalFonts } = require('@napi-rs/canvas');
GlobalFonts.registerFromPath('/System/Library/Fonts/SFNS.ttf', 'SpikeSF');
const W=1920, H=1080, FPS=60, DURATION=10;
const canvas=createCanvas(W,H), ctx=canvas.getContext('2d');
const compactLayer=createCanvas(498,64), compactCtx=compactLayer.getContext('2d');
const names=['spike-colour-pink','spike-colour-purple','spike-colour-orange','spike-colour-sand','spike-glass','spike-mirror','spike-icon-light','spike-icon-dark'];
const images=Object.fromEntries(await Promise.all(names.map(async n=>[n,await loadImage(resolve(root,`docs/assets/${n}.png`))])));
await mkdir(resolve(here,'output'),{recursive:true});
const clamp=v=>Math.max(0,Math.min(1,v));
const smooth=v=>{v=clamp(v); return v*v*(3-2*v);};
const ease=v=>1-Math.pow(1-clamp(v),4);
const mix=(a,b,v)=>a+(b-a)*v;
const window=(t,start,end,fade=.26)=>smooth((t-start)/fade)*smooth((end-t)/fade);
function text(str,x,y,size=42,alpha=1,colour='#16171a',weight=500){
 ctx.save();ctx.globalAlpha=alpha;ctx.fillStyle=colour;ctx.font=`${Math.round(weight/100)*100} ${size}px SpikeSF`;ctx.textAlign='center';ctx.textBaseline='middle';ctx.fillText(str,x,y);ctx.restore();
}
function rr(x,y,w,h,r=28){ctx.beginPath();ctx.roundRect(x,y,w,h,r);}
function plate(x,y,w,h,r=28,alpha=1){
 ctx.save();ctx.globalAlpha=alpha;ctx.shadowColor='rgba(39,31,52,.12)';ctx.shadowBlur=45;ctx.shadowOffsetY=20;ctx.fillStyle='#eee8ef';rr(x,y,w,h,r);ctx.fill();ctx.restore();
}
// Tight crops frame only the existing surface. The original screenshots stay intact.
function compact(img,x,y,w,h,alpha=1,crop=[22,0,498,64]){
 ctx.save();ctx.globalAlpha*=alpha;rr(x,y,w,h,[0,0,h*.34,h*.34]);ctx.clip();
 ctx.drawImage(img,...crop,x,y,w,h);ctx.restore();
}
function compactSequence(t,alpha){
 if(alpha<=0)return;
 const p=ease((t-.10)/.90), w=mix(940,1280,p), h=w*64/498;
 const x=(W-w)/2, y=mix(478,437,p);
 const starts=[1.20,1.32,1.44,1.56,1.68,1.80];
 const bands=['spike-colour-pink','spike-colour-purple','spike-colour-orange','spike-colour-sand','spike-colour-purple','spike-colour-pink'];
 // Assemble colour changes at integer source pixels, then apply scene opacity once.
 // The intact intro/closed bar must never be painted through six antialiased masks.
 compactCtx.clearRect(0,0,498,64);compactCtx.globalAlpha=1;
 compactCtx.drawImage(images['spike-colour-pink'],22,0,498,64,0,0,498,64);
 for(let i=0;i<6;i++){
  const on=smooth((t-starts[i])/.34);
  if(on>0){
   compactCtx.globalAlpha=on;
   compactCtx.drawImage(images[bands[i]],22+i*83,0,83,64,i*83,0,83,64);
  }
 }
 compactCtx.globalAlpha=1;
 const gap=16*Math.sin(Math.PI*smooth((t-1.2)/1.6));
 ctx.save();ctx.globalAlpha=alpha;
 if(gap<.1){
  compact(compactLayer,x,y,w,h,1,[0,0,498,64]);
 }else{
  for(let i=0;i<6;i++){
   const bw=w/6,offset=(i-2.5)*gap,bx=x+i*bw+offset;
   const dy=Math.sin(Math.PI*smooth((t-starts[i])/.92))*(i%2===0?-14:14);
   ctx.save();rr(bx,y+dy,bw,h,[0,0,i===5?h*.34:0,i===0?h*.34:0]);ctx.clip();
   ctx.drawImage(compactLayer,i*83,0,83,64,bx,y+dy,bw,h);ctx.restore();
  }
 }
 ctx.restore();
 text('SPIKE',W/2,270,90,alpha,'#16171a',640);
 const base=1-smooth((t-1.0)/.20);
 const colourTitle=smooth((t-1.22)/.20);
 text('A little space on either side.',W/2,755,37,alpha*base,'#66666e',420);
 text('Make it yours.',W/2,755,37,alpha*colourTitle,'#66666e',420);
}
function screenshot(img,crop,x,y,w,h,alpha=1){
 ctx.save();ctx.globalAlpha=alpha;
 // Flat top / round bottom preserves the captured notch surface silhouette.
 rr(x,y,w,h,[0,0,78*w/1066,78*w/1066]);ctx.clip();
 ctx.drawImage(img,...crop,x,y,w,h);ctx.restore();
}
function feature(t,alpha){
 if(alpha<=0)return;
 const a=ease((t-3.04)/.66), scale=mix(.94,1,a);
 const w=1420*scale,h=w*424/1066,x=(W-w)/2,y=mix(293,260,a);
 plate(x,y,w,h,[0,0,78*w/1066,78*w/1066],alpha);
 screenshot(images['spike-glass'],[38,0,1066,424],x,y,w,h,alpha);
 const mirror=smooth((t-5.18)/.76);
 if(mirror>0){
  ctx.save();ctx.beginPath();ctx.rect(x+w*(1-mirror),y,w*mirror,h);ctx.clip();
  screenshot(images['spike-mirror'],[18,0,1066,424],x,y,w,h,alpha);ctx.restore();
  if(mirror<1){ctx.save();ctx.globalAlpha=alpha*.22;ctx.fillStyle='#ffffff';ctx.fillRect(x+w*(1-mirror)-2,y,4,h);ctx.restore();}
 }
 const titleA=1-smooth((t-5.13)/.30),titleB=smooth((t-5.60)/.30);
 text('Music on the left.',W/2,914,42,alpha*titleA,'#313238',480);
 text('Mirror on the right.',W/2,914,42,alpha*titleB,'#313238',480);
}
function endCard(t,alpha){
 if(alpha<=0)return;
 const p=ease((t-7.6)/.8);
 const size=206, y=mix(255,235,p), x=W/2-size/2;
 const dark=smooth((t-8.32)/.60), back=smooth((t-9.15)/.55);
 ctx.save();ctx.globalAlpha=alpha;ctx.shadowColor='rgba(40,24,56,.12)';ctx.shadowBlur=35;ctx.shadowOffsetY=14;ctx.drawImage(images['spike-icon-light'],x,y,size,size);ctx.restore();
 ctx.save();ctx.globalAlpha=alpha*dark*(1-back);ctx.drawImage(images['spike-icon-dark'],x,y,size,size);ctx.restore();
 text('SPIKE',W/2,555,112,alpha,'#16171a',650);
 text('Two sides. One little space.',W/2,656,40,alpha,'#575761',420);
 text('Free preview · GitHub',W/2,823,26,alpha,'#6e6e78',450);
}
function frame(t){
 ctx.resetTransform();ctx.globalAlpha=1;ctx.clearRect(0,0,W,H);
 const bg=ctx.createLinearGradient(0,0,W,H);bg.addColorStop(0,'#f8f7fa');bg.addColorStop(.55,'#f4f2f6');bg.addColorStop(1,'#efeaf2');ctx.fillStyle=bg;ctx.fillRect(0,0,W,H);
 compactSequence(t,window(t,-.22,3.28,.32));
 feature(t,window(t,3.00,7.73,.34));
 endCard(t,smooth((t-7.48)/.44));
}
if(process.argv.includes('--stills')){
 for(const [name,t] of [['intro-early',.10],['intro',.50],['intro-last',1.19],['colour',2.23],['closed',2.90],['music',4.4],['mirror',6.5],['end',9.3]]){
  frame(t);await writeFile(resolve(here,`output/check-${name}.png`),canvas.toBuffer('image/png'));
 }
 process.exit(0);
}
const exportPath=resolve(here,'output/spike-promo-video.mp4');
const encoder=spawn(process.env.SPIKE_FFMPEG||'/opt/homebrew/bin/ffmpeg',[
 '-hide_banner','-loglevel','warning','-y','-f','image2pipe','-framerate',String(FPS),'-vcodec','png','-i','pipe:0',
 '-an','-c:v','libx264','-preset','fast','-crf','18','-pix_fmt','yuv420p','-movflags','+faststart',exportPath
],{stdio:['pipe','ignore','inherit']});
let error;encoder.on('error',e=>{error=e;});
const finished=once(encoder,'close');
for(let i=0;i<DURATION*FPS;i++){
 frame(i/FPS);
 if(i===Math.round(2.23*FPS))await writeFile(resolve(here,'output/poster.png'),canvas.toBuffer('image/png'));
 if(!encoder.stdin.write(canvas.toBuffer('image/png')))await once(encoder.stdin,'drain');
 if(i%120===0)console.log(`Rendered ${i}/${DURATION*FPS} frames`);
}
encoder.stdin.end();
const [code]=await finished;if(error)throw error;if(code!==0)throw new Error(`FFmpeg exited ${code}`);
console.log(`Done: ${exportPath}`);
