#!/usr/bin/env python3
"""Synthesises the rest-over sounds (Settings › Rest timer › Sound) from
sine partials and a little noise, so every sample in them is ours: they are
dedicated to the public domain (CC0 1.0) like the rest of this script's
output. No recordings, no samples from anywhere else.

    python3 tool/sounds/rest_sounds.py

writes, for each sound in SOUNDS:

  android/app/src/main/res/raw/rest_<id>.ogg   Ogg Vorbis (ffmpeg, libvorbis)
  ios/Runner/Sounds/rest_<id>.caf              IMA4 in CAF (afconvert, macOS)

The ids are `RestSound`'s in lib/services/rest_sounds.dart. Android plays a
sound only through a notification channel, whose sound is fixed once the
channel exists, so changing one of these files means bumping that sound's
`version` there: the channel ids carry it, and the next launch makes new
channels with the new file. Each sound stays under 2.5 s and peaks at
-1 dBFS; iOS refuses notification sounds over 30 s.

Needs ffmpeg (with libvorbis) and afconvert; pure Python otherwise.
"""
import math
import os
import random
import struct
import subprocess
import tempfile
import wave

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
ANDROID = os.path.join(ROOT, 'android', 'app', 'src', 'main', 'res', 'raw')
IOS = os.path.join(ROOT, 'ios', 'Runner', 'Sounds')
RATE = 44100
PEAK = 10 ** (-1 / 20)  # -1 dBFS


def silence(seconds):
    return [0.0] * int(seconds * RATE)


def mix(into, sound, at):
    """Adds [sound] into [into] from [at] seconds, growing it as needed."""
    start = int(at * RATE)
    end = start + len(sound)
    if end > len(into):
        into.extend([0.0] * (end - len(into)))
    for i, s in enumerate(sound):
        into[start + i] += s


def partials(seconds, parts, attack=0.002):
    """Decaying sines: each part is (frequency Hz, amplitude, decay τ s)."""
    n = int(seconds * RATE)
    out = [0.0] * n
    for f, a, tau in parts:
        w = 2 * math.pi * f / RATE
        k = math.exp(-1 / (tau * RATE))
        env = a
        for i in range(n):
            out[i] += env * math.sin(w * i)
            env *= k
    ramp = int(attack * RATE)
    for i in range(min(ramp, n)):
        out[i] *= i / ramp
    return out


def noise_burst(seconds, tau, seed, brightness=0.6):
    """A short struck-metal transient: noise through a one-pole high-pass
    (more of it with [brightness]), decaying with τ."""
    rng = random.Random(seed)
    n = int(seconds * RATE)
    out = []
    prev_in = prev_out = 0.0
    k = math.exp(-1 / (tau * RATE))
    env = 1.0
    for _ in range(n):
        x = rng.uniform(-1, 1)
        y = brightness * (prev_out + x - prev_in)
        prev_in, prev_out = x, y
        out.append(y * env)
        env *= k
    return out


def tone(seconds, f, harmonics=((1, 1.0),), ramp=0.006):
    """A steady tone with short ramps at both ends (no clicks)."""
    n = int(seconds * RATE)
    r = int(ramp * RATE)
    out = []
    for i in range(n):
        s = sum(a * math.sin(2 * math.pi * f * h * i / RATE) for h, a in harmonics)
        g = min(1.0, i / r, (n - 1 - i) / r) if r else 1.0
        out.append(s * g)
    return out


def bell():
    """One strike of a bright hand bell: a church bell's partial ratios (hum,
    prime, tierce, quint, nominal and above), the high ones dying first."""
    f0 = 660
    ratios = [(0.5, 0.35, 1.4), (1.0, 1.0, 1.1), (1.19, 0.45, 0.8), (1.5, 0.35, 0.7),
              (2.0, 0.55, 0.6), (2.51, 0.25, 0.4), (2.66, 0.18, 0.35), (3.01, 0.15, 0.3),
              (4.17, 0.08, 0.2)]
    out = partials(2.2, [(f0 * r, a, tau) for r, a, tau in ratios])
    mix(out, [s * 0.08 for s in noise_burst(0.03, 0.006, seed=1)], 0)
    return out


def round_bell():
    """A boxing ring's round bell: two quick strikes of a small, bright
    bell with a long ring."""
    f0 = 1180
    parts = [(f0, 1.0, 0.9), (f0 * 2.32, 0.5, 0.5), (f0 * 3.73, 0.3, 0.3), (f0 * 5.1, 0.15, 0.18),
             (f0 * 0.62, 0.2, 1.0)]
    out = silence(0)
    for i, at in enumerate((0.0, 0.32)):
        strike = partials(1.9 - at, parts)
        mix(strike, [s * 0.12 for s in noise_burst(0.02, 0.004, seed=10 + i)], 0)
        mix(out, strike, at)
    return out


def chime():
    """Two soft notes going up a fifth, like a doorbell: C6 then G6."""
    def note(f, seconds):
        return partials(seconds, [(f, 1.0, 0.55), (f * 2, 0.25, 0.3), (f * 3, 0.08, 0.2)], attack=0.004)
    out = silence(0)
    mix(out, note(1046.5, 1.0), 0)
    mix(out, note(1568.0, 1.4), 0.22)
    return out


def countdown():
    """An interval timer's three-two-one-go: two short beeps, then a
    longer, higher one."""
    beep = ((1, 1.0), (3, 0.12))
    out = silence(0)
    mix(out, tone(0.12, 880, beep), 0)
    mix(out, tone(0.12, 880, beep), 0.32)
    mix(out, tone(0.42, 1320, beep, ramp=0.02), 0.64)
    return out


def plates():
    """Two iron plates knocking together: an inharmonic clang with a hard
    attack, twice, the second softer."""
    parts = [(392, 0.7, 0.22), (941, 1.0, 0.18), (1663, 0.6, 0.12), (2388, 0.45, 0.09),
             (3615, 0.3, 0.06), (4870, 0.2, 0.04)]
    out = silence(0)
    for i, (at, gain) in enumerate(((0.0, 1.0), (0.14, 0.6))):
        clang = partials(1.1 - at, parts, attack=0.0005)
        mix(clang, [s * 0.5 for s in noise_burst(0.05, 0.01, seed=20 + i, brightness=0.9)], 0)
        mix(out, [s * gain for s in clang], at)
    return out


# id: (synthesiser, what it is, drive). The ids are RestSound's. A drive
# above 1 saturates the sound (tanh) before it is normalised, so a short,
# percussive one is heard over a gym as well as the steady ones.
SOUNDS = {
    'bell': (bell, 'a hand bell', 1.0),
    'round_bell': (round_bell, 'a boxing round bell, twice', 1.0),
    'chime': (chime, 'two rising notes', 1.0),
    'countdown': (countdown, 'beep, beep, beep', 1.0),
    'plates': (plates, 'two plates knocking', 3.0),
}


def saturated(samples, drive):
    if drive <= 1:
        return samples
    peak = max(abs(s) for s in samples) or 1.0
    return [math.tanh(drive * s / peak) for s in samples]


def normalised(samples):
    peak = max(abs(s) for s in samples) or 1.0
    # A 30 ms fade at the end, so nothing is cut off mid-wave.
    fade = int(0.03 * RATE)
    out = [s * PEAK / peak for s in samples]
    for i in range(1, min(fade, len(out)) + 1):
        out[-i] *= (i - 1) / fade
    return out


def write_wav(path, samples):
    with wave.open(path, 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(b''.join(struct.pack('<h', int(max(-1, min(1, s)) * 32767)) for s in samples))


def main():
    os.makedirs(ANDROID, exist_ok=True)
    os.makedirs(IOS, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        for sound_id, (make, what, drive) in SOUNDS.items():
            samples = normalised(saturated(make(), drive))
            assert len(samples) / RATE < 2.5, sound_id
            wav = os.path.join(tmp, f'rest_{sound_id}.wav')
            write_wav(wav, samples)
            ogg = os.path.join(ANDROID, f'rest_{sound_id}.ogg')
            caf = os.path.join(IOS, f'rest_{sound_id}.caf')
            subprocess.run(['ffmpeg', '-loglevel', 'error', '-y', '-i', wav, '-c:a', 'libvorbis',
                            '-q:a', '5', '-map_metadata', '-1', ogg], check=True)
            subprocess.run(['afconvert', '-f', 'caff', '-d', 'ima4', wav, caf], check=True)
            print(f'rest_{sound_id}: {what}, {len(samples) / RATE:.2f} s')


if __name__ == '__main__':
    main()
