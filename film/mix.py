"""配乐、音效、混音。全部由 numpy 合成，没有采样。时间点读 events.json（画面导出的同一份）。"""
import json, os, sys
import numpy as np
from scipy.signal import butter, sosfilt, fftconvolve
import soundfile as sf

HERE = os.path.dirname(os.path.abspath(__file__))
SR, BEAT, S16 = 48000, .5, .125
ev = json.load(open(f'{HERE}/events.json')); DUR = ev['dur']; EV = ev['ev']
N = int((DUR + 1) * SR); rng = np.random.default_rng(12)
at = lambda k: [e['t'] for e in EV if e['type'] == k]
hz = lambda m: 440 * 2 ** ((m - 69) / 12)
T = lambda d: np.arange(int(d * SR)) / SR
flt = lambda x, f, kind, o=2: sosfilt(butter(o, f, kind, fs=SR, output='sos'), x)
lp, hp, bp = (lambda x, f, o=2: flt(x, f, 'low', o)), (lambda x, f, o=2: flt(x, f, 'high', o)), (lambda x, a, b, o=2: flt(x, [a, b], 'band', o))
noise = lambda d: rng.standard_normal(int(d * SR))
norm = lambda x: x / (np.abs(x).max() + 1e-9)
bus = {k: np.zeros((N, 2)) for k in ('drum', 'bass', 'pad', 'pluck', 'mal', 'lead', 'fx', 'dry')}

def put(name, x, t, gain=1., pan=0.):
    s = int(round(t * SR)); e = min(N, s + len(x))
    if s < 0 or e <= s: return
    if x.ndim == 1: x = np.stack([x * np.cos((pan + 1) * np.pi / 4), x * np.sin((pan + 1) * np.pi / 4)], 1) * 1.414
    bus[name][s:e] += x[:e - s] * gain

def fade(x, a=.002, r=.01):
    n, m = int(a * SR), int(r * SR); x = x.copy(); x[:n] *= np.linspace(0, 1, n); x[-m:] *= np.linspace(1, 0, m); return x

# —— 乐器 ——
def saw(f, d, ph=0.):                                      # polyBLEP，不混叠
    p = (np.arange(int(d * SR)) * f / SR + ph) % 1; dt = f / SR; y = 2 * p - 1
    a = p < dt; q = p[a] / dt; y[a] -= q + q - q * q - 1
    b = p > 1 - dt; q = (p[b] - 1) / dt; y[b] -= q * q + q + q + 1
    return y
def marimba(m, v=.8, d=1.1):                               # 三个模态：1、3.99、10.7 倍
    f = hz(m); t = T(d); tau = .42 * (440 / f) ** .55
    x = np.sin(2 * np.pi * f * t) * np.exp(-t / tau) + (.10 + .22 * v) * np.sin(2 * np.pi * f * 3.99 * t) * np.exp(-t / (tau * .22)) \
        + .10 * v * np.sin(2 * np.pi * min(f * 10.7, 16000) * t) * np.exp(-t / .012)
    x[:int(.012 * SR)] += .22 * v * bp(noise(.012), 900, 5000) * np.linspace(1, 0, int(.012 * SR))
    return fade(x, .0008, .05) * v
def bell(m, v=.7, d=2.2):
    f = hz(m); t = T(d)
    return fade(sum(a * np.sin(2 * np.pi * f * r * t) * np.exp(-t / k) for r, a, k in [(1, 1, .8), (2.0, .35, .5), (3.01, .22, .3), (5.4, .10, .12)]), .001, .1) * v * .7
def chord(notes, d, v=1., bright=3600, dark=500, tau=.12, det=.006, attack=.004):   # 失谐锯齿波，滤波器随时间合上
    out = np.zeros((int(d * SR), 2)); t = T(d)
    for i, m in enumerate(notes):
        for k, c in enumerate((-1, -.35, .4, 1)):
            y = saw(hz(m) * (1 + c * det), d, rng.random()); out[:, k % 2] += y; out[:, 1 - k % 2] += y * .35
    e = np.exp(-t / tau)[:, None]
    y = np.stack([lp(out[:, c], dark) for c in (0, 1)], 1) * (1 - e * .4) + np.stack([lp(out[:, c], bright) for c in (0, 1)], 1) * e
    env = np.minimum(1, t / attack) * np.minimum(1, (d - t) / min(.08, d / 3)); return y * env[:, None] / (len(notes) * 2.2) * v
def bass(m, d, v=.9):
    f = hz(m); t = T(d); x = saw(f, d) * .5 + .8 * np.sin(2 * np.pi * f * t) + .28 * np.sin(4 * np.pi * f * t); e = np.exp(-t / .14)
    return fade(np.tanh((lp(x, 260) * .9 + lp(x, 1300) * e * .8) * 1.2), .003, .03) * v
def kick(v=1.):
    d = .34; t = T(d); f = 47 + 150 * np.exp(-t / .022)
    return fade(np.tanh((np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t / .13) + .25 * hp(noise(d), 2500) * np.exp(-t / .002)) * 1.5), .0005, .03) * v
def clap(v=1.):
    d = .22; t = T(d); e = sum(np.exp(-np.maximum(0, t - k) / .006) * (t >= k) for k in (0, .011, .022)) * .5 + np.exp(-t / .055) * (t > .022)
    return (bp(noise(d), 900, 5200) + .5 * hp(noise(d), 5000)) * e * v * .85
def hat(v=1., op=False):
    d = .20 if op else .05; t = T(d); return fade(hp(noise(d), 6200, 3) * np.exp(-t / (.07 if op else .014)), .0005, .01) * v * .72
def snare(v=1.):
    d = .16; t = T(d); return (bp(noise(d), 1400, 9000) * np.exp(-t / .04) * .6 + np.sin(2 * np.pi * 196 * t) * np.exp(-t / .035) * .5) * v

# —— 动作声：短、干、贴近 ——
def thock(p=1., v=1.):                                     # 键帽到底
    d = .16; t = T(d)
    x = np.sin(2 * np.pi * 172 * p * t) * np.exp(-t / .026) + .5 * np.sin(2 * np.pi * 415 * p * t) * np.exp(-t / .013) + .5 * bp(noise(d), 1500, 6500) * np.exp(-t / .004)
    x[int(.052 * SR):] += .28 * (bp(noise(d), 2500, 8000) * np.exp(-t / .003))[:len(x) - int(.052 * SR)]; return norm(x) * v
def tick(p=1., v=1.):
    d = .04; t = T(d); return norm(np.sin(2 * np.pi * 1900 * p * t) * np.exp(-t / .005) + .6 * hp(noise(d), 3000) * np.exp(-t / .002)) * v
def swish(d=.3, up=True, v=1., lo=500, hi=5200):
    n = noise(d); k = np.linspace(0, 1, len(n)); k = k if up else 1 - k; bands = np.geomspace(lo, hi, 7); y = np.zeros(len(n))
    for i, f in enumerate(bands): y += bp(n, f * .75, f * 1.33) * np.exp(-((k * 6 - i) / .9) ** 2)
    return norm(y * np.sin(np.pi * np.linspace(0, 1, len(n))) ** 1.4) * v
def boom(v=1., f0=41, d=1.3):
    t = T(d); f = f0 + 80 * np.exp(-t / .05)
    return fade(np.tanh((np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t / .38) + .35 * lp(noise(d), 900) * np.exp(-t / .06)) * 1.6), .0005, .1) * v
def riser(d, v=1., a=300, b=7000):
    t = T(d); n = noise(d); k = t / d; y = sum(bp(n, f * .8, f * 1.25) * np.exp(-((k * 8 - i) / 1.3) ** 2) for i, f in enumerate(np.geomspace(a, b, 9)))
    return norm(y) * k ** 2 * v

# —— 和声：Bm9 · Gmaj9 · D6/9 · Asus，一小节一个 ——
CH = [([59, 62, 66, 69, 73], 35), ([59, 62, 66, 69, 74], 31), ([57, 62, 64, 66, 69], 38), ([57, 61, 64, 69, 71], 33)]
def ci(t): return {60: 1, 62: 3}.get(int(t // 2) * 2, int((t - 4) // 2) % 4)            # 60–64 走 G–A，停在属和弦上
def at_bar(t): return CH[ci(t)]
MOTIF = [(0, 78, .9), (3, 76, .7), (6, 74, .85), (8, 69, .6), (11, 71, .8), (14, 74, .7)]          # 3-3-2-3-3-2
def motif(bar, v=1., octave=0, skip=(), voice=None):
    for s, m, a in MOTIF:
        if s in skip: continue
        n = m + octave; n = {74: 73, 78: 76}.get(n, n) if ci(bar) == 3 else n
        name, make, gain = voice or ('mal', marimba, .5)
        put(name, make(n, a * v), bar + s * S16, gain, (-.35 if s % 4 else .25))
kicks = []
def k(t, v=1.): kicks.append(t); put('drum', kick(v), t, .92)

bars = lambda a, b: np.arange(a, b, 2.)
# 0–2：各忙各的
for i in range(16):
    if i % 3 != 1: put('mal', marimba([86, 81, 90, 78, 85, 88, 74][i * 5 % 7], .35), i * S16, .34, np.sin(i * 2.3) * .8)
    if i % 4 == 2: put('drum', hat(.5), i * S16, .5, -.4)
put('pad', chord([57, 62, 66], 2, .5, 900, 400, .8, attack=.5), 0, .5)
# 3.5：一声反吸，把鼓带进来
put('fx', riser(.5, .5), 3.5, .5)
# 4–10：框每跳一次，一个和弦音
for t, m in zip(at('hop'), (66, 69, 74, 78)): put('pluck', chord([m - 12, m], .3, 1., 4200, 700, .07), t, .75); put('mal', marimba(m, 1.), t, .75)
for t in np.arange(4, 6, 1.): k(t, .8)
put('pluck', chord([59, 62, 66, 69, 78], .9, 1., 4200, 600, .22), 6, .9)
for b in bars(6, 10): motif(b, .85); [k(b + q, .85) for q in (0, 1)]; put('drum', hat(.7), b + .75, .5, .3); put('drum', hat(.7), b + 1.75, .5, .3)
# 10–16：贝斯、踩镲；划字是一串上行
for b in bars(10, 16):
    if b != 10: motif(b, .7)
for i, t in enumerate(at('sweep')): put('mal', marimba([62, 64, 66, 69, 71, 74, 76, 78, 81, 83, 86, 88, 90][i], .75), t, .72, -.5 + i / 12)
for t in at('ding'): put('mal', bell(93, .8), t, .55); put('mal', bell(86, .7), t, .4)
# 主体鼓、贝斯、拨奏
def groove(a, b, hats=1, claps=True, plucks=True, busy=False):
    for bar in bars(a, b):
        c, root = at_bar(bar)
        for q in range(4): k(bar + q * BEAT)
        for s, d, o in [(0, .2, 0), (3, .16, 0), (6, .2, 12), (8, .16, 0), (11, .16, 0), (14, .2, 7 if busy else 12)]: put('bass', bass(root + o, d), bar + s * S16, .62)
        for i in range(16):
            v = (.95 if i % 4 == 2 else .42 if i % 2 == 0 else .3) * hats
            if i % 4 == 2 or hats > .8: put('drum', hat(v, i % 4 == 2 and hats > .8), bar + i * S16, .5, .25 if i % 2 else -.15)
        if claps: put('drum', clap(), bar + .5, .8); put('drum', clap(), bar + 1.5, .8)
        if plucks:
            for s in ((2, 5, 8, 10, 13) if busy else (2, 6, 10, 13)): put('pluck', chord(c, .22, .9, 3800, 500, .06), bar + s * S16, .62)
groove(10, 16, .6, False, False)
groove(16, 22, 1.)
for b in bars(16, 22): motif(b, .7)
for t, m in zip(at('mark'), (74, 78, 81, 85, 86)): put('mal', marimba(m, 1.), t, .7); put('pluck', chord([m - 12, m - 5, m], .35, 1., 4600, 700, .09), t, .5)
# 22–26：鼓停。低音长音，心跳两下一组
put('fx', boom(.8), 22, .7)
t = T(3.6); drone = (np.sin(2 * np.pi * hz(35) * t) + .5 * np.sin(2 * np.pi * hz(42) * t) + .5 * np.sin(2 * np.pi * hz(47.08) * t) + .25 * np.sin(2 * np.pi * hz(54) * t)) * np.minimum(1, t / .4) * np.minimum(1, (3.6 - t) / .6)
put('pad', drone, 22, .11)
for h in at('heart'): put('dry', lp(boom(.8, 48, .35), 240), h, .55); put('dry', lp(boom(.6, 44, .35), 240), h + .22, .45)
put('mal', marimba(73, .5), 24, .5, .4); put('mal', marimba(72, .5), 24.5, .5, -.4)
# 26–28：扫描上行，两块黑落下
t = T(1.0); put('fx', np.sin(2 * np.pi * np.cumsum(hz(59 + 24 * t ** 1.5)) / SR) * t ** 1.2 * .5 * np.minimum(1, (1 - t) / .01), 26, .3); put('fx', riser(1.0, .8), 26, .5)
for i, s in enumerate(at('slam')):
    put('fx', boom(1., 41 - 4 * i, 1.0), s, 1.05); put('dry', thock(.55, 1.), s, .8); put('pluck', chord([47, 54, 59, 62, 66] if i == 0 else [43, 50, 59, 62, 66], .42, 1., 5200, 700, .16), s, 1.)
groove(28, 30, .6, True, False); motif(28, .6)
# 30–36：全部乐器
groove(30, 36, 1., busy=True)
for b in bars(30, 36): motif(b, .8); put('pad', chord(at_bar(b)[0], 2, .8, 1700, 900, 1.2, .009, .12), b, .55)
for i, t in enumerate(at('typing')): put('dry', tick(.6 + i * .08, .5), t, .35, -.3)
for t in at('reply'): put('mal', bell(81, .7), t, .5); put('mal', bell(86, .7), t + S16, .5)
# 36–44：越爬越高
groove(36, 42, .7, plucks=False)
for i, t in enumerate(at('scroll')):
    c = at_bar(t)[0]; up = 12 * (i // 4)
    for j in range(4): put('mal', marimba(c[(i + j) % 5] + up + (12 if j == 3 else 0), .5 + i * .035), t + j * S16, .5, (-1) ** j * .5)
    put('fx', swish(.26, True, .8, 700 + i * 90, 4200 + i * 300), t, .30)
for b in bars(36, 44): put('pad', chord(at_bar(b)[0], 2, .7, 1200 + 260 * (b - 36), 700, 1.4, .009, .2), b, .42)
s = 42.
while s < 43.875: g = (s - 42) / 2; put('drum', snare(.25 + .6 * g), s, .55, .2 * np.sin(s * 9)); s += .25 if s < 43 else S16 if s < 43.5 else S16 / 2
k(42); k(42.5); k(43); put('fx', riser(1.9, 1.), 42.1, .62)
# 44–52：最满，主旋律
put('fx', boom(1., 38, 1.6), 44, 1.); put('fx', hp(noise(1.6), 5000) * np.exp(-T(1.6) / .5) * .3, 44, .55)
groove(44, 52, 1., busy=True)
LEAD = [(0, 81, 3), (3, 78, 3), (6, 76, 2), (8, 74, 4), (12, 76, 2), (14, 78, 2), (16, 78, 3), (19, 76, 3), (22, 74, 2), (24, 69, 4), (28, 71, 2), (30, 74, 2),
        (32, 76, 3), (35, 78, 3), (38, 81, 2), (40, 83, 4), (44, 81, 2), (46, 78, 2), (48, 81, 3), (51, 78, 3), (54, 76, 2), (56, 74, 7)]
for s, m, d in LEAD:
    x = chord([m, m + 12], d * S16 + .05, 1., 5200, 1500, .3, .004, .006); put('lead', x, 44 + s * S16, .55); put('mal', marimba(m, .9), 44 + s * S16, .55)
for b in bars(44, 52): put('pad', chord(at_bar(b)[0], 2, .9, 2600, 1200, 1.4, .010, .05), b, .6)
for t, c in zip(at('cell'), range(3)): put('fx', boom(.7, 46, .5), t, .55); put('pluck', chord([62 + 4 * c, 69 + 2 * c, 78 + c], .4, 1., 5600, 900, .1), t, .7)
# 52–60：同一段旋律，换一款主题就换一种音色
def glass(m, v=.7): return fade(bell(m, v, .9) * np.exp(-T(.9) / .45), .001, .1)
def muted(m, v=.7): x = marimba(m, v, .5); return fade(lp(x, 900) * np.exp(-T(.5) / .12), .001, .05) * 1.6
def reed(m, v=.7):                                         # 空心的方波，像木管
    d = .34; t = T(d); f = hz(m); x = sum(np.sin(2 * np.pi * f * n * t + .012 * n * np.sin(2 * np.pi * 5.2 * t)) / n ** 1.5 for n in (1, 3, 5, 7)); return fade(x * np.minimum(1, t / .012) * np.exp(-t / .2), .004, .06) * v * .7
def shaker(v=1.): d = .07; t = T(d); return bp(noise(d), 4500, 11000) * np.sin(np.pi * np.minimum(1, t / d)) ** 2 * v
groove(52, 54, .7, busy=False); motif(52, 1.); put('pad', chord(at_bar(52)[0], 2, .8, 1900, 900, 1.2, .009, .05), 52, .5)            # 玫瑰：木琴
groove(54, 56, 1., busy=True); motif(54, .9, 12, voice=('lead', glass, .46)); motif(54, .5); put('pad', chord(at_bar(54)[0], 2, .9, 4200, 1600, 1.6, .010, .03), 54, .6)    # 晴光：玻璃铃，高频全开
for q in range(4): k(56 + q * BEAT, .9)                                                                                               # 墨影：灯一关，只剩低处
for s, d, o in [(0, .3, 0), (3, .2, 0), (6, .3, 0), (8, .2, 0), (11, .2, 0), (14, .2, 7)]: put('bass', lp(bass(at_bar(56)[1] + o, d), 320), 56 + s * S16, .85)
motif(56, 1., 0, voice=('mal', muted, .8)); motif(56, .7, -12, voice=('mal', muted, .8)); put('pad', chord(at_bar(56)[0], 2, .9, 620, 380, 1.5, .007, .05), 56, .75)
for s in (4, 12): put('drum', tick(.35, .5), 56 + s * S16, .5, .5)
groove(58, 60, .5, busy=True); motif(58, 1., voice=('lead', reed, .6)); motif(58, .4); put('pad', chord(at_bar(58)[0], 2, .8, 2400, 1100, 1.4, .009, .06), 58, .5)          # 松林：木管和沙锤
for i in range(16): put('drum', shaker(.9 if i % 4 == 2 else .5), 58 + i * S16 - .02, .55, .4 if i % 2 else -.4)
# 60–64：一拍一种框色，一路往上，滚奏接急停
groove(60, 63, 1., busy=True)
for q in range(2): k(63 + q * BEAT)
for b in bars(60, 64): put('pad', chord(at_bar(b)[0], 2, .85, 2600 + 400 * (b - 60), 1200, 1.4, .010, .03), b, .6)
for i, (t, m) in enumerate(zip(at('tint'), (74, 76, 78, 81, 81, 85, 88))):
    put('lead', chord([m - 12, m], .3, 1., 5200, 1500, .12, .004), t, .6); put('mal', marimba(m, 1.), t, .7); put('mal', marimba(m + 12, .5), t + S16, .5, .5); put('mal', marimba(m + 7, .4), t + 2 * S16, .4, -.5)
s = 63.
while s < 63.97: put('drum', snare(.3 + .5 * (s - 63)), s, .55, .2 * np.sin(s * 9)); s += S16 if s < 63.5 else S16 / 2
put('fx', riser(1.4, .9), 62.5, .5)
for i, t in enumerate(at('skin')):
    if i: put('fx', swish(.55, i != 3, 1., 400, 6500), t - .02, .42); put('dry', tick(.55, 1.), t, .75); put('dry', tick(.9, .6), t + .07, .4)
    put('fx', boom(.7, 44, .6), t, .5 if i else .4); put('pluck', chord([m - 12 for m in at_bar(t)[0]] + [at_bar(t)[0][-1]], .5, 1., 1100 if i == 2 else 5200, 700, .16), t, .8)
for i, t in enumerate(at('tint')): put('dry', tick(.6 + .07 * i, .9), t, .6)
# 之后的急停和片尾照旧，整体顺延
LATE = at('stop')[0] - 52; _put = put
def put(name, x, t, gain=1., pan=0.): _put(name, x, t + LATE, gain, pan)
# 52：急停。只剩动机
for s, m, a in [(53, 78, .8), (53.375, 76, .6), (53.75, 74, .75), (54, 69, .55), (54.375, 71, .7), (54.75, 74, .8)]: put('mal', marimba(m, a, 1.8), s, .62, .2 * (-1) ** int(s * 8))
for i in range(18): put('mal', marimba([85, 81, 88, 76, 83, 90][i * 5 % 6], .28 + i * .01), 56 + i * S16, .34, np.sin(i * 2.1) * .7)
put('pad', chord([57, 61, 64, 71], 2.5, .6, 1300, 500, 1.6, .008, .8), 56, .5); put('fx', riser(1.2, .6), 57.3, .4)
# 58.5：落回主和弦
put('fx', boom(1., 36.7, 2.0), 58.5, 1.05); put('pad', chord([50, 57, 62, 66, 69, 76], 2.4, 1., 3400, 700, .7, .009, .004) * np.exp(-T(2.4) / 1.1)[:, None], 58.5, 1.1)
for i, m in enumerate((74, 78, 81, 86)): put('mal', bell(m, .7, 2.4), 58.5 + i * .03, .42, -.4 + i * .27)

put = _put

# —— 动作声 ——
for i, t in enumerate(at('type')): put('dry', tick(.7 + .3 * rng.random(), .4), t, .22, .35)
for i, t in enumerate(at('cap')): put('dry', thock(1.25 + .12 * (i % 3), .8), t, .5, -.4 + .4 * (i % 3))
for t in at('freeze'): put('dry', thock(.8, 1.), t, 1.15); put('dry', thock(1.0, 1.), t + .006, .6, .3); put('fx', boom(1., 44, 1.4), t, .95 if t < 5 else 0)
for t in at('hop'): put('dry', tick(.8, .8), t, .5)
for t in at('click'): put('dry', tick(.55, 1.), t, .75); put('dry', tick(.9, .6), t + .07, .4)
for t in at('toolbar'): put('fx', swish(.16, True, .7), t - .08, .32)
for t in at('drag'): put('fx', swish(.5, t < 8.5, .6, 300, 1800), t, .26)
for t in at('land'): put('dry', thock(1.6, .6), t, .4)
for t in at('push'): put('fx', swish(.4, True, .8), t - .3, .36)
for t in at('key'): put('dry', thock(1.15, 1.), t, .75, .45)
for t in at('stroke'): put('fx', bp(noise(.36), 1800, 5200) * np.sin(np.pi * T(.36) / .36) ** .7 * (.75 + .25 * np.sin(2 * np.pi * 31 * T(.36))), t + .12, .085, -.2)
for t in at('mkey'): put('dry', thock(.9, 1.), t, 1.1, .3)
for t in at('confirm') + at('copy') + at('paste'): put('dry', thock(.85, 1.), t, 1., .4)
for t in at('copy'): put('fx', swish(.45, True, 1.), t + .02, .5)
for t in at('paste'): put('dry', thock(.7, .8), t + .25, .6)
for t in at('unroll'): put('fx', swish(1.4, False, 1., 250, 3800), t, .45)
for t in at('measure'): put('dry', tick(1.1, .8), t, .5)
for t in at('stop'): put('dry', thock(.6, 1.), t, .8)
for t in at('corner'): [put('dry', thock(1.4 + .1 * i, .7), t + i * .02, .32, (-.6, .6)[i % 2]) for i in range(4)]

# —— 混音：低音和和弦给底鼓让路 ——
duck = np.ones(N); shape = 1 - .62 * np.exp(-T(.3) / .085) * np.minimum(1, T(.3) / .003 + .2)
for q in kicks: s = int(q * SR); e = min(N, s + len(shape)); duck[s:e] = np.minimum(duck[s:e], shape[:e - s])
for b, amount in (('bass', 1.), ('pad', 1.), ('pluck', .6), ('lead', .45)): bus[b] *= (1 - amount * (1 - duck))[:, None]
def room(x, rt, wet, pre=.012):
    n = int(rt * 1.3 * SR); ir = np.stack([bp(rng.standard_normal(n), 250, 6500) * np.exp(-6.9 * np.arange(n) / SR / rt) for _ in (0, 1)], 1); ir /= np.sqrt((ir ** 2).sum(0))
    p = int(pre * SR); w = np.stack([fftconvolve(x[:, c], ir[:, c])[:N] for c in (0, 1)], 1); return np.pad(w, ((p, 0), (0, 0)))[:N] * wet
G = dict(drum=.80, bass=.60, pad=.80, pluck=1.15, mal=.50, lead=.85, fx=.72, dry=.80)
# 一段比一段满：同样的音型，后面更响
level = np.interp(np.arange(N) / SR, [0, 3.9, 4, 9.9, 10, 15.9, 16, 21.9, 22, 29.9, 30, 35.9, 36, 41.9, 43.9, 44, 51.9, 52, 59.9, 60, 63.9, 64, 73], [.8, .8, .62, .66, .74, .78, .88, .9, .95, .9, 1, 1, .84, .9, .9, 1.16, 1.16, 1.02, 1.06, 1.12, 1.2, 1.16, 1.16])[:, None]
for b in ('drum', 'bass', 'pad', 'pluck', 'mal', 'lead'): bus[b] *= level
shelf = lambda x, f, g: x + (g - 1) * np.stack([hp(x[:, c], f, 1) for c in (0, 1)], 1)      # 提一点空气感
bus['pluck'], bus['lead'], bus['mal'] = shelf(bus['pluck'], 1800, 1.9), shelf(bus['lead'], 1800, 1.6), shelf(bus['mal'], 1600, 1.8)
mix = sum(bus[b] * G[b] for b in bus)
mix += room(bus['mal'] * G['mal'], 1.5, .22) + room(bus['pluck'] * G['pluck'] + bus['lead'] * G['lead'], 1.9, .22) + room(bus['fx'] * G['fx'] + bus['dry'] * G['dry'] * .6, 1.2, .14) + room(bus['drum'] * .5, .5, .10)
mix += np.stack([bp(rng.standard_normal(N), 200, 1800) for _ in (0, 1)], 1) * .0011                                 # 房间声
mix = np.stack([hp(mix[:, c], 28) for c in (0, 1)], 1)
# 64 秒一刀切断，留半秒真正的安静
cut = np.ones(N); a, b = int((52.02 + LATE) * SR), int((52.1 + LATE) * SR); cut[a:b] = np.linspace(1, .04, b - a); c = int((52.93 + LATE) * SR); cut[b:c] = .04; cut[c:c + 960] = np.linspace(.04, 1, 960); mix *= cut[:, None]
env = np.sqrt(lp(np.maximum((mix ** 2).mean(1), 0), 12, 1).clip(1e-9)); thr = .2; mix *= np.where(env > thr, (thr + (env - thr) / 1.8) / env, 1.)[:, None]    # 总线压缩
mix = np.tanh(mix * 1.1) / 1.1; mix = mix[:int(DUR * SR)]; mix[-int(.35 * SR):] *= np.linspace(1, 0, int(.35 * SR))[:, None] ** 1.5
mix *= .9 / np.abs(mix).max()
os.makedirs(f'{HERE}/out', exist_ok=True); sf.write(f'{HERE}/out/mix.wav', mix.astype('float32'), SR)
if '--stems' in sys.argv:
    for b in bus: sf.write(f'{HERE}/out/{b}.wav', (bus[b] * G[b])[:int(DUR * SR)].astype('float32'), SR)
print('mix', mix.shape, 'rms', round(float(np.sqrt((mix ** 2).mean())), 3))
