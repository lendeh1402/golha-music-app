import math
import os
import struct
import wave

os.makedirs("assets/audio", exist_ok=True)
output_path = "assets/audio/golha_demo.wav"

sample_rate = 44100
# فواصل ملودیک الهام‌گرفته از فضای دستگاه ماهور/شور (هرتز)
notes = [293.66, 329.63, 369.99, 392.00, 440.00, 392.00, 369.99, 329.63]
note_duration = 0.65

samples = []
for freq in notes:
  n_samples = int(sample_rate * note_duration)
  for i in range(n_samples):
    t = i / sample_rate
    # پوششی نرم (fade in/out) برای جلوگیری از صدای تق‌تق
    env = math.sin(math.pi * min(1.0, i / (sample_rate * 0.05)))
    env *= math.sin(math.pi * min(1.0, (n_samples - i) / (sample_rate * 0.08)))
    # ترکیب موج اصلی و هارمونیک نرم شبیه ساز زهی
    val = 0.65 * math.sin(2 * math.pi * freq * t) + 0.25 * math.sin(
        2 * math.pi * (freq * 2) * t
    )
    sample_int = int(max(-1.0, min(1.0, val * env)) * 32767 * 0.6)
    samples.append(sample_int)

with wave.open(output_path, "w") as wav_file:
  wav_file.setnchannels(1)
  wav_file.setsampwidth(2)
  wav_file.setframerate(sample_rate)
  packed = b"".join(struct.pack("<h", s) for s in samples)
  wav_file.writeframes(packed)

print("ساخته شد:", output_path)
