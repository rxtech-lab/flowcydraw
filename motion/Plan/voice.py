import numpy as np, os,json,wave,hashlib
from kokoro_onnx import Kokoro
from pathlib import Path
s=Path(os.environ['S'])
k=Kokoro(str(s/'kokoro.onnx'),str(s/'voices.bin'))
rate=24000
def speak(line):
 for a,b in [('FlowcyDraw','Flow see Draw'),('Flowcy','Flow see'),('Excalidraw','Ex Cali Draw'),('iCloud','eye cloud'),('Turso','Tur so'),('Redis','Red iss'),('PNG','P N G'),('PDF','P D F'),('TestFlight','Test Flight'),('Xcode','X code')]:line=line.replace(a,b)
 f=s/(hashlib.sha1(line.encode()).hexdigest()+'.npy')
 if not f.exists():
  v,_=k.create(line,voice='af_heart',speed=.97,lang='en-us')
  v=v/np.sqrt(np.mean(v*v))*.105
  np.save(f,v)
 return np.load(f)
track=[]; scenes=[]; subs=[]; n=0
def add(data):
 global n
 track.append(data);n+=len(data)
def gap(t):add(np.zeros(round(rate*t)))
def time(t):
 ms=round(t*1000)
 return f'00:{ms//60000:02}:{ms//1000%60:02},{ms%1000:03}'
for i,block in enumerate(open('script.txt').read().strip().split('\n\n')):
 title,*lines=block.splitlines()
 start=n/rate; beats=[];gap(1.45 if i==0 else .55)
 for line in lines:
  beats.append(round(n/rate-start,3));a=n/rate;add(speak(line))
  subs.append(f'{len(subs)+1}\n{time(a)} --> {time(n/rate)}\n{line}\n')
  gap(.23)
 gap(2.6 if i==25 else .6)
 add(np.zeros((-n)%1000))
 scenes.append(dict(title=title,start=start,end=n/rate,beats=beats))
 print(i,title,round(n/rate,2),flush=True)
with wave.open('public/Voice.wav','wb') as w:
 w.setparams((1,2,rate,0,'NONE','NONE'));w.writeframes((np.tanh(np.concatenate(track))*32767).astype('<i2').tobytes())
open('FlowcyDraw.srt','w').write('\n'.join(subs))
open('src/timing.ts','w').write('export const scenes = '+json.dumps(scenes,indent=1)+';\n')
