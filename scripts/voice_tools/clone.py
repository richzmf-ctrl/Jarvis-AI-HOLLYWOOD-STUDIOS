import sys, time, numpy as np, soundfile as sf, sherpa_onnx
M=sys.argv[1]; V=sys.argv[2]; P=f"{M}/sherpa-onnx-pocket-tts-int8-2026-01-26"
def f0(x, sr):
    fr=int(0.04*sr); vals=[]
    for i in range(0, len(x)-fr, fr):
        s=x[i:i+fr]; 
        if np.sqrt((s**2).mean())<0.02: continue
        c=np.correlate(s,s,'full')[fr-1:]; lo,hi=int(sr/400),int(sr/70)
        l=lo+np.argmax(c[lo:hi]); 
        if c[l]>0.3*c[0]: vals.append(sr/l)
    return np.median(vals) if vals else 0
tts=sherpa_onnx.OfflineTts(sherpa_onnx.OfflineTtsConfig(model=sherpa_onnx.OfflineTtsModelConfig(pocket=sherpa_onnx.OfflineTtsPocketModelConfig(
 lm_flow=f"{P}/lm_flow.int8.onnx", lm_main=f"{P}/lm_main.int8.onnx", encoder=f"{P}/encoder.onnx", decoder=f"{P}/decoder.int8.onnx",
 text_conditioner=f"{P}/text_conditioner.onnx", vocab_json=f"{P}/vocab.json", token_scores_json=f"{P}/token_scores.json"), num_threads=4)))
for sid in sys.argv[3:]:
    ref, sr = sf.read(f"{V}/kitten_{sid}.wav", dtype="float32")
    g=sherpa_onnx.GenerationConfig(); g.reference_audio=ref; g.reference_sample_rate=sr; g.num_steps=5
    g.extra={"seed":"42"}
    t=time.time(); a=tts.generate("Coach, I can still make the relay. Give me one more lap.", g); el=time.time()-t
    out=np.array(a.samples); sf.write(f"{V}/clone_{sid}.wav", out, a.sample_rate, subtype="PCM_16")
    print(sid, "refF0 %.0f cloneF0 %.0f dur %.2f rtf %.2f"%(f0(ref,sr), f0(out,a.sample_rate), len(out)/a.sample_rate, el/(len(out)/a.sample_rate)))
