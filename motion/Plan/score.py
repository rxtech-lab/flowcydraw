"""First Visit, an original cue for felt keys, bass, soft strings and percussion."""
import numpy as np
from scipy.io import wavfile
from scipy.ndimage import uniform_filter1d
from functools import lru_cache

sr,voice=wavfile.read('public/Voice.wav')
voice=voice.astype('f')/32768
n=len(voice)
out=np.zeros((n,2),'f')
rng=np.random.default_rng(92)
beat=(n/sr-.45)/(4*177)
tau=np.pi*2
@lru_cache(None)
def sound(kind,p,length):
    t=np.arange(round(sr*length*beat))/sr
    w=t*tau*440*2**((p-69)/12)
    if kind=='pad':
        x=(np.sin(w)+.44*np.sin(w*1.002)+.16*np.sin(2*w))*(np.sin(np.pi*t/(t[-1]+.001))**1.5)
    elif kind=='tap':
        x=np.diff(rng.normal(size=len(t)+1))*.29*np.exp(-t*36)
    elif kind=='kick':
        x=np.sin(tau*(54*t-2*np.exp(-t*28)))*np.exp(-t*12)
    else:
        bass=kind=='low'
        x=(np.sin(w+.24*np.sin(2*w)*np.exp(-5*t))+.21*np.sin(2.002*w)*np.exp(-2*t)+.09*np.sin(3.009*w)*np.exp(-6*t))
        x*=np.exp(-t*(1.95 if bass else 1.48))*np.minimum(1,t*120)
    return (x*np.minimum(1,(t[-1]-t)*10)).astype('f')
def play(start,k,p,length,vol,pan=0):
    a=round((.12+beat*start)*sr)
    v=sound(k,p,length)[:n-a]
    out[a:a+len(v)]+=v[:,None]*(vol*rng.uniform(.91,1.06)*np.sqrt([1-pan,1+pan]))
# D major, moving through its relative minor during the room sequence.
ch=[(38,54,57,61,64),(33,52,57,59,61),(35,54,57,61,62),(31,50,54,57,59),
    (40,55,59,62,66),(37,52,57,61,64),(30,52,57,61,66),(33,52,55,59,62)]
orders=[[0,5,2,3,0,6,4,1],[3,5,2,0,4,3,7,1],[2,6,3,0,2,5,4,7],[4,6,2,1,3,5,7,1]]
motifs=[[0,2,3,1],[3,2,0,1],[1,0,2,0],[2,3,1,2]]
for bar in range(177):
    b=bar*4; section=bar//8
    idx=orders[[0,1,0,3,1,0,1,2,0,1,2,2,3,2,2,3,1,0,3,1,0,1][min(section,21)]][bar%8] if bar<176 else 0
    root,*ns=ch[idx]
    play(b,'low',root,3.8,.58)
    for i,p in enumerate(ns):
        play(b+.028*i,'key',p,4,.25,(i-1.5)*.26)
        if section not in (1,6,10,15,20) and i!=1: play(b,'pad',p,5.6 if bar<175 else 3.7,.092,(1-i)*.36)
    if bar==176: play(b+.15,'key',74,3.75,.35,.08);break
    if bar%4!=3 and section not in (9,12,16):
        for j,at in enumerate([.76,1.5,2.5,3.26] if section%2 else [.5,1.52,2,3.5]):
            if (bar+j)%5==2 or (bar%2 and j>1):continue
            play(b+at,'key',ns[motifs[(bar+section)%4][j]]+12,2.5,[.14,.19,.17,.12][j],.37*(-1)**j)
    if section in (2,3,4,5,7,8,11,12,13,14,17,18,19) and bar%8!=7:
        for at in [0,2.52]:play(b+at,'kick',0,1,.36)
        for j,at in enumerate([.51,1,1.52,2.52,3,3.53]):play(b+at,'tap',0,.35,.14 if j in (1,4) else .072,(-1)**j*.32)
        if bar%2==0:play(b+2,'low',root+12,1.4,.22)
for delay,g in [(.198,.085),(.37,.11),(.74,.09),(1.116,.069)]:
    d=int(delay*sr);out[d:]+=out[:-d,::-1]*g
env=uniform_filter1d(np.abs(voice),int(.85*sr))
out*=((1-.42*np.clip(env/.035,0,1))*np.minimum(1,np.arange(n)[::-1]/(sr*2.35)))[:,None]
out*=.017/np.sqrt(np.mean(out**2))
wavfile.write('public/Score.wav',sr,(out*32767).astype('<i2'))
print('Peak',np.max(np.abs(voice[:,None]+out)),'RMS',np.std(voice),np.std(out))
