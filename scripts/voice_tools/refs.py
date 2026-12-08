import sys, numpy as np, soundfile as sf, librosa
V=sys.argv[1]
plan={"kai":(2,-1),"theo":(4,-5),"marcus":(2,-4),"dorian":(0,-6),"ezra":(6,-7),
      "imani":(3,0),"juniper":(7,-1),"selene":(1,-1),"lark":(5,1),"noor":(0,1)}
for name,(sid,st) in plan.items():
    y,sr=librosa.load(f"{V}/kitten_{sid}.wav", sr=None)
    if st: y=librosa.effects.pitch_shift(y, sr=sr, n_steps=st)
    y=librosa.resample(y, orig_sr=sr, target_sr=16000)
    y=0.85*y/np.max(np.abs(y))
    sf.write(f"{V}/kitten_{name}.wav", y, 16000, subtype="PCM_16")
