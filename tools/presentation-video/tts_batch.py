# Speaks a list of lines with the Kokoro voice: tts_batch.py <model dir> <voice> <speed> <lines.json> <out dir>
# lines.json = [{"id": "...", "text": "..."}]. Writes <id>.wav (skipped when it already exists) and prints id<TAB>seconds.
import json, os, sys
import soundfile as sf
from kokoro_onnx import Kokoro
model, voice, speed, lines, out = sys.argv[1], sys.argv[2], float(sys.argv[3]), sys.argv[4], sys.argv[5]
k = None
for item in json.load(open(lines)):
    path = os.path.join(out, item['id'] + '.wav')
    if not os.path.exists(path):
        if k is None:
            k = Kokoro(os.path.join(model, 'kokoro-v1.0.onnx'), os.path.join(model, 'voices-v1.0.bin'))
        s, sr = k.create(item['text'], voice=voice, speed=speed, lang='en-us')
        sf.write(path, s, sr)
    info = sf.info(path)
    print(item['id'] + '\t' + str(round(info.frames / info.samplerate, 3)), flush=True)
