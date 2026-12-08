from phonemizer.backend import EspeakBackend
import sys, time, numpy as np, soundfile as sf, sherpa_onnx
M = sys.argv[1]; OUT = sys.argv[2]
k = sherpa_onnx.OfflineTts(sherpa_onnx.OfflineTtsConfig(model=sherpa_onnx.OfflineTtsModelConfig(
    kitten=sherpa_onnx.OfflineTtsKittenModelConfig(model=f"{M}/kitten-micro-en-v0_8/model.onnx",
        voices=f"{M}/kitten-micro-en-v0_8/voices.bin", tokens=f"{M}/kitten-micro-en-v0_8/tokens.txt",
        data_dir=f"{M}/kitten-micro-en-v0_8/espeak-ng-data"), num_threads=4)))
print("kitten speakers", k.num_speakers, k.sample_rate)
text = "The pool lights hum before dawn. I have trained for this moment my whole life, and nothing, not the cold water or the crowd, is going to take it from me."
for sid in range(k.num_speakers):
    g = sherpa_onnx.GenerationConfig(); g.sid = sid; g.speed = 1.0
    ph = EspeakBackend("en-us", preserve_punctuation=True, with_stress=True).phonemize([text])[0]
    g.phoneme_codepoints = [[ord(c) for c in ph]]
    a = k.generate("", g)
    sf.write(f"{OUT}/kitten_{sid}.wav", np.array(a.samples), a.sample_rate, subtype="PCM_16")
    print(sid, len(a.samples)/a.sample_rate)
