"""Compare actual synthesized output against full precision; fail if audio is damaged."""
import argparse, json, math, pathlib, time, re
import numpy as np
import soundfile as sf
from scipy.signal import stft
from scipy.spatial.distance import cdist
import sherpa_onnx as s

TEXTS=[
 "Bro built a fridge with wheels so it could bring him snacks. Now it delivers food downtown, and he still has to get up. His fridge has a job.",
 "Imagine building a fridge that drives to you.",
 "You attach four wheels and a tiny steering wheel.",
 "It runs off and starts delivering snacks downtown.",
 "You wanted milk. Now your fridge has a job.",
 "The lamp was still warm.",
 "Wait, what?",
 "A toaster that makes toast, but refuses to give it back.",
 "Bro.",
 "No way.",
 "The quick brown fox jumps over the lazy dog."
]
def engine(root):
 root=str(root)
 config=s.OfflineTtsConfig(model=s.OfflineTtsModelConfig(kokoro=s.OfflineTtsKokoroModelConfig(model=root+'/model.onnx',voices=root+'/voices.bin',tokens=root+'/tokens.txt',data_dir=root+'/espeak-ng-data',lexicon=root+'/lexicon-us-en.txt,'+root+'/lexicon-zh.txt'),num_threads=2,provider='cpu'),max_num_sentences=1,silence_scale=.2)
 assert config.validate()
 return s.OfflineTts(config)
def generate(engine,text,sid):
 t=time.monotonic();a=engine.generate(text,sid=sid,speed=1.06);y=np.array(a.samples,dtype=np.float32)
 assert a.sample_rate==24000 and len(y)>2400 and np.isfinite(y).all()
 rms=float(np.sqrt(np.mean(y*y)));clip=float(np.mean(np.abs(y)>=.999))
 assert .004<rms<.5 and clip<.005,(rms,clip)
 return y,time.monotonic()-t
def spectrum(y):
 f,t,z=stft(y,24000,nperseg=512,noverlap=352,boundary=None)
 p=np.abs(z)**2
 # Log mel-frequency band energies (48 filters), normalize each frame's spectral shape.
 mel=lambda hz:2595*np.log10(1+hz/700)
 inv=lambda m:700*(10**(m/2595)-1)
 edges=inv(np.linspace(mel(80),mel(11000),50))
 weights=np.maximum(0,np.minimum((f[None,:]-edges[:-2,None])/(edges[1:-1,None]-edges[:-2,None]),(edges[2:,None]-f[None,:])/(edges[2:,None]-edges[1:-1,None])))
 e=10*np.log10(np.maximum(weights@p,1e-9)).T
 e-=e.mean(axis=1,keepdims=True)
 return e
def similarity(a,b):
 A=spectrum(a);B=spectrum(b)
 # Align via dynamic time warping. Cosine similarity is robust to small timing
 # changes and unrelated waveform phase; use median aligned spectral shape.
 D=cdist(A,B,'cosine');D=np.nan_to_num(D,nan=1.0)
 m,n=D.shape;cost=np.full((m+1,n+1),np.inf);cost[0,0]=0
 for i in range(1,m+1):
  for j in range(1,n+1):
   cost[i,j]=D[i-1,j-1]+min(cost[i-1,j-1],cost[i-1,j]+.05,cost[i,j-1]+.05)
 i,j=m,n;vals=[]
 while i>0 and j>0:
  vals.append(1-D[i-1,j-1])
  move=np.argmin([cost[i-1,j-1],cost[i-1,j]+.05,cost[i,j-1]+.05])
  if move==0:i-=1;j-=1
  elif move==1:i-=1
  else:j-=1
 return float(np.median(vals))
def tone(y,hz):
 # Flag persistent narrowband tones around the previously reported frequencies.
 f,t,z=stft(y,24000,nperseg=2048,noverlap=1024,boundary=None)
 p=20*np.log10(np.maximum(np.abs(z),1e-8));i=int(np.argmin(abs(f-hz)))
 ref=np.median(np.concatenate((p[i-8:i-2],p[i+3:i+9]),axis=0),axis=0)
 active=np.max(p,axis=0)>-55
 return float(np.median((p[i]-ref)[active])) if active.any() else 0
def main():
 p=argparse.ArgumentParser();p.add_argument('full',type=pathlib.Path);p.add_argument('compact',type=pathlib.Path);p.add_argument('out',type=pathlib.Path);a=p.parse_args();a.out.mkdir(parents=True,exist_ok=True)
 full=engine(a.full);compact=engine(a.compact);rows=[]
 for i,text in enumerate(TEXTS):
  y,tf=generate(full,text,14);z,tc=generate(compact,text,0)
  ratio=len(z)/len(y);sim=similarity(y,z);rms_ratio=float(np.sqrt(np.mean(z*z)/np.mean(y*y)))
  tone_delta=[tone(z,h)-tone(y,h) for h in (4800,9600)]
  row=dict(text=text,full_seconds=len(y)/24000,compact_seconds=len(z)/24000,duration_ratio=ratio,spectral_similarity=sim,rms_ratio=rms_ratio,tone_delta_db=tone_delta,full_compute_s=tf,compact_compute_s=tc)
  rows.append(row);print(json.dumps(row),flush=True)
  assert .82<ratio<1.18,(i,'duration',ratio)
  assert sim>.88,(i,'spectral',sim)
  assert .65<rms_ratio<1.5,(i,'level',rms_ratio)
  assert max(tone_delta)<8,(i,'tone',tone_delta)
  if i in (0,1,5,6,8):
   sf.write(a.out/f'{i:02d}-full.wav',y,24000);sf.write(a.out/f'{i:02d}-compact.wav',z,24000)
 # Repeat short utterances where ordinary stock INT8 has been reported to fail.
 for _ in range(4):
  for i in (5,6,8,9):generate(compact,TEXTS[i],0)
 (a.out/'quality.json').write_text(json.dumps(rows,indent=2))
 print('PASS: 11 paired synthesis comparisons and 16 repeated compact short-utterance tests',flush=True)
if __name__=='__main__':main()
