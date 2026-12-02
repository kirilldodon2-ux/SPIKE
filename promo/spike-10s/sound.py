"""Original procedural sound design for the motion study; no sampled music."""
from pathlib import Path
import math,random,wave,struct,sys
live='--live' in sys.argv
kristi='--kristi' in sys.argv
rate=48000;duration=18 if kristi else 15 if live else 10;out=[0.0]*(rate*duration);random.seed(42)
# Sparse, quiet clicks + a warm two-note pulse; no busy soundtrack.
cues=[(.20,120,.19,.10),(1.22,420,.055,.045),(1.45,510,.055,.045),(1.69,600,.055,.045),(3.18,180,.17,.09),(5.48,230,.17,.075),(7.64,196,.36,.10),(7.89,294,.42,.07)]
if live:
 cues=[(.12,196,.22,.075),(.32,294,.23,.055),(1.03,120,.18,.09),(2.42,360,.06,.04),(4.14,220,.12,.045),(6.5,510,.06,.04),(7.73,420,.055,.045),(9.15,120,.18,.065),(10.35,230,.17,.07),(11.82,630,.06,.025),(12.5,196,.22,.07),(13.4,196,.36,.08),(13.62,294,.42,.06)]
if kristi:
 cues=[(at+(0 if at<1 else 1 if at<7.6 else 3),freq,length,gain) for at,freq,length,gain in cues]
 cues.extend([(.52,392,.12,.023),(8.72,420,.055,.032),(9.45,510,.055,.025)])
for at,freq,length,gain in cues:
 start=round(at*rate)
 for i in range(round(length*rate)):
  t=i/rate;env=math.sin(math.pi*min(1,t/.008)/2)*math.exp(-t/(length*.26))
  tone=math.sin(2*math.pi*freq*t)+.18*math.sin(2*math.pi*freq*2*t)
  out[start+i]+=gain*env*tone
# Gentle transition air, safely below the pulses.
air=[1.0,1.86,4.0,10.25,12.52] if live else [3.04,5.18,7.48]
if kristi: air=[at+(1 if at<7.6 else 3) for at in air]
for at in air:
 start=round(at*rate);n=round(.34*rate);last=0
 for i in range(n):
  last=.90*last+.10*random.uniform(-1,1)
  out[start+i]+=.025*math.sin(math.pi*i/n)**2*last
path=Path(__file__).parent/'output'/('live-kristi' if kristi else 'live-study' if live else '')/'sound.wav'
path.parent.mkdir(parents=True,exist_ok=True)
with wave.open(str(path),'wb') as w:
 w.setnchannels(2);w.setsampwidth(2);w.setframerate(rate)
 for x in out:
  v=round(max(-1,min(1,x))*32767);w.writeframesraw(struct.pack('<hh',v,v))
peak=max(abs(x) for x in out);rms=math.sqrt(sum(x*x for x in out)/len(out))
print(f'Original sound: {duration}s / 48kHz stereo; peak {20*math.log10(peak):.1f}dBFS, RMS {20*math.log10(rms):.1f}dBFS')
