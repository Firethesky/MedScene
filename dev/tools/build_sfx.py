#!/usr/bin/env python3
"""M20 音效生成器（T20.1）

四个步骤级提示音全部**程序化合成**，不引入外部素材。理由：

1. **参数可控**。方案对音效有硬约束（时长 ≤0.6 s、峰值 ≤−16 dBFS、无低频成分），
   合成能把这三条精确做到并**被验收脚本回读验证**；从素材库里挑一条再调参，
   峰值和时长都只能靠耳朵判断。
2. **零许可证负担**。不用登记 CC0 出处、不用担心「这条到底是不是 CC0」。
3. **零网络依赖**。本机 git fetch 因代理不通失败过（见 memory），
   下载素材包是又一个可能卡住的环节。

代价是音色不如真实录音「有质感」。但这四个都是**界面提示音**，不是环境音 ——
干净的正弦叠加反而比录来的「嗒」更清楚，也不会带进房间噪声。
将来若要换更真实的音色，直接替换 `audio/sfx/*.wav` 即可，代码与验收都不用改
（验收读的是 PCM 参数，不认生成方式）。

用法：
    python dev/tools/build_sfx.py

输出：
    audio/sfx/call.wav     叫号（两声短促电子提示）
    audio/sfx/beep.wav     扫描成功（单声「嘀」）
    audio/sfx/place.wav    药品落位（轻「嗒」）
    audio/sfx/deliver.wav  交付完成（柔和上行三音）

统一参数：44100 Hz / 16-bit / 单声道。单声道足够 —— 2D 播放器，房间只有 6×5.7 m，
立体声像位没有任何信息量。
"""

import math
import os
import random
import struct
import wave

SR = 44100
OUT_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(
    os.path.abspath(__file__)))), "audio", "sfx")

# 方案 §M20 的约束：峰值不高于 −16 dBFS、时长不超过 0.6 s、无低频成分。
# 「无低频」在这里落成一个 150 Hz 一阶高通 —— 说话声的基频在 85–255 Hz，
# 提示音一旦压在这个区间就会跟讲解抢频段。
HPF_CUTOFF = 150.0

# 各音效的目标峰值（dBFS）。方案给的是「不高于」的上下界，这里取表里的值。
SPECS = {
    "call":    {"peak_dbfs": -18.0, "max_ms": 500},
    "beep":    {"peak_dbfs": -16.0, "max_ms": 250},
    "place":   {"peak_dbfs": -20.0, "max_ms": 200},
    "deliver": {"peak_dbfs": -18.0, "max_ms": 600},
    # M26：喇叭的两种非语义电子音。劝离必须与普通广播可区分（需求 §6.2 / §8.3）
    "counsel":   {"peak_dbfs": -18.0, "max_ms": 500},
    "intercept": {"peak_dbfs": -17.0, "max_ms": 400},
    # M31：物件音（脚步 / 纸 / 按键 / 药盒 / 纸袋）。
    # 这五条是「拟物」而不是「提示」，所以峰值再低一档（−20…−24 dBFS）：
    # 它们每轮出现多次，比提示音更容易烦人（需求 §8.3「不得掩盖讲解」）。
    "step":          {"peak_dbfs": -22.0, "max_ms": 200},
    "paper_place":   {"peak_dbfs": -22.0, "max_ms": 200},
    "paper_fly":     {"peak_dbfs": -20.0, "max_ms": 600},
    "paper_lift":    {"peak_dbfs": -22.0, "max_ms": 300},
    "speaker_click": {"peak_dbfs": -20.0, "max_ms": 120},
    "pick":          {"peak_dbfs": -20.0, "max_ms": 200},
    "pack":          {"peak_dbfs": -21.0, "max_ms": 600},
}


# --------------------------------------------------------------------- 基础

def ms(v):
    return int(round(SR * v / 1000.0))


def envelope(n, attack_ms, decay_power):
    """attack 线性上升 + 幂次衰减。

    用幂次而不是指数衰减：指数尾巴会拖很长，听感上像「没关干净」；
    幂次到 0 更干脆，也不会在末尾留下低频调制。
    """
    a = max(1, ms(attack_ms))
    out = [0.0] * n
    for i in range(n):
        if i < a:
            g = i / a
        else:
            t = (i - a) / max(1, n - a)
            g = (1.0 - t) ** decay_power
        out[i] = g
    return out


def tone(freq, dur_ms, attack_ms=4.0, decay_power=3.0, partials=((1, 1.0),)):
    """单个音。`partials` 是 (倍频, 权重) 列表 —— 加一点二次谐波才有「电子」味，
    纯正弦听起来像测试音。
    """
    n = ms(dur_ms)
    env = envelope(n, attack_ms, decay_power)
    buf = [0.0] * n
    two_pi = 2.0 * math.pi
    for i in range(n):
        t = i / SR
        s = 0.0
        for k, w in partials:
            s += w * math.sin(two_pi * freq * k * t)
        buf[i] = s * env[i]
    return buf


def mix_into(dst, src, offset):
    for i, v in enumerate(src):
        j = offset + i
        if 0 <= j < len(dst):
            dst[j] += v


def lowpass(buf, cutoff):
    """一阶 RC 低通。与 highpass 配对使用就是粗糙的带通 ——
    脚步、纸张、纸袋这几条要的是「噪声的质感」，不需要陡峭的分频。"""
    dt = 1.0 / SR
    rc = 1.0 / (2.0 * math.pi * cutoff)
    alpha = dt / (rc + dt)
    out = [0.0] * len(buf)
    prev = 0.0
    for i, x in enumerate(buf):
        prev = prev + alpha * (x - prev)
        out[i] = prev
    return out


def bandpass(buf, lo, hi):
    return lowpass(highpass(buf, lo), hi)


def noise(n, seed):
    """确定性白噪声。**必须带种子**：每次生成的 wav 要逐字节一致，
    否则「重新生成素材」会让验收里的峰值/时长断言随机漂移。"""
    rnd = random.Random(seed)
    return [rnd.uniform(-1.0, 1.0) for _ in range(n)]


def bumps(n, centers_ms, width_ms):
    """多个高斯鼓包叠成的包络。纸袋窸窣、纸张翻动都是「几下不规则的沙沙」，
    单一指数衰减听起来像「一声」，不是「一串」。"""
    out = [0.0] * n
    for c in centers_ms:
        w = max(1.0, ms(width_ms))
        for i in range(n):
            d = (1000.0 * i / SR - c) / w
            out[i] += math.exp(-d * d)
    peak = max(out) if out else 0.0
    if peak > 0:
        out = [v / peak for v in out]
    return out


def highpass(buf, cutoff):
    """一阶 RC 高通。够用：目标是压掉 100 Hz 以下，不是做陡峭的分频。"""
    dt = 1.0 / SR
    rc = 1.0 / (2.0 * math.pi * cutoff)
    alpha = rc / (rc + dt)
    out = [0.0] * len(buf)
    prev_in = 0.0
    prev_out = 0.0
    for i, x in enumerate(buf):
        y = alpha * (prev_out + x - prev_in)
        out[i] = y
        prev_in = x
        prev_out = y
    return out


def normalize(buf, peak_dbfs):
    peak = max((abs(v) for v in buf), default=0.0)
    if peak <= 0.0:
        return buf
    target = 10.0 ** (peak_dbfs / 20.0)
    g = target / peak
    return [v * g for v in buf]


def write_wav(path, buf):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        frames = bytearray()
        for v in buf:
            s = max(-32768, min(32767, int(round(v * 32767.0))))
            frames += struct.pack("<h", s)
        w.writeframes(bytes(frames))


# --------------------------------------------------------------------- 音效

def build_call():
    """叫号：两声短促电子提示，880 Hz 重复一次。

    同音高重复而不是「叮-咚」上行：提示音的任务是**抓住注意力**，
    上行两音听起来像「完成」，会让观众误以为流程结束了。
    """
    total = ms(250)
    buf = [0.0] * total
    one = tone(880.0, 90.0, attack_ms=3.0, decay_power=3.0,
               partials=((1, 1.0), (2, 0.22)))
    mix_into(buf, one, 0)
    mix_into(buf, one, ms(160))
    return buf


def build_beep():
    """扫描成功：单声「嘀」，1320 Hz。比叫号高一个五度，两者不会混淆。"""
    return tone(1320.0, 140.0, attack_ms=2.0, decay_power=2.5,
                partials=((1, 1.0), (2, 0.15)))


def build_place():
    """落位：轻「嗒」。三个分音快速衰减，模拟硬物轻触台面。

    不做到 200 Hz 以下：方案要求无低频成分，而「嗒」的辨识度主要靠
    400–1200 Hz 的瞬态，不需要低频撑体积。
    """
    n = ms(45)
    buf = [0.0] * n
    for freq, weight in ((400.0, 1.0), (800.0, 0.5), (1200.0, 0.25)):
        part = tone(freq, 45.0, attack_ms=1.0, decay_power=5.0)
        for i in range(n):
            buf[i] += part[i] * weight
    return buf


def build_deliver():
    """交付完成：柔和上行三音（C5–E5–G5）。

    「柔和」靠两点：长 attack（8 ms，不是敲击感）+ 弱二次谐波（0.18）。
    三音各 180 ms、重叠 90 ms，总长 360 ms —— 重叠让三音连成一句，
    不重叠会听成三个独立的「嘀」。
    """
    total = ms(360)
    buf = [0.0] * total
    for freq, offset_ms in ((523.25, 0), (659.25, 90), (783.99, 180)):
        part = tone(freq, 180.0, attack_ms=8.0, decay_power=2.0,
                    partials=((1, 1.0), (2, 0.18)))
        mix_into(buf, part, ms(offset_ms))
    return buf


def build_counsel():
    """广播告知：两声下行「叮—咚」（A5 → E5），像候药窗口的广播提示。

    下行而不是上行：上行三音已经是「交付完成」（deliver），两者必须一听就分开。
    两音各 200 ms、重叠 80 ms，总长 380 ms —— 重叠让两音连成一句。
    """
    total = ms(380)
    buf = [0.0] * total
    for freq, offset_ms in ((880.0, 0), (659.25, 120)):
        part = tone(freq, 200.0, attack_ms=6.0, decay_power=2.2,
                    partials=((1, 1.0), (2, 0.20)))
        mix_into(buf, part, ms(offset_ms))
    return buf


def build_intercept():
    """劝离：三声急促的高频脉冲（1560 Hz），间隔 110 ms。

    比广播音高一个八度、节奏更密 —— 「叫住一个人」和「通知一件事」的差别
    就在这里。频谱重心约为广播音的两倍，`verify_m26` 按这个参数判两者可区分，
    不靠听感（验收无法听）。
    """
    total = ms(330)
    buf = [0.0] * total
    one = tone(1560.0, 70.0, attack_ms=2.0, decay_power=3.5,
               partials=((1, 1.0), (2, 0.25)))
    for offset_ms in (0, 110, 220):
        mix_into(buf, one, ms(offset_ms))
    return buf


def build_step():
    """脚步：一声闷响 + 一小段鞋底摩擦噪声。

    刻意不做 200 Hz 以下的「体积」：一是方案要求无低频，二是**脚步每轮要响十几次**，
    低频会积成一片嗡嗡声，把讲解盖掉。辨识度靠 220 Hz 的短促衰减 + 中频噪声。
    """
    n = ms(140)
    buf = [0.0] * n
    body = tone(220.0, 120.0, attack_ms=2.0, decay_power=4.0,
                partials=((1, 1.0), (2, 0.35)))
    mix_into(buf, body, 0)
    scuff = [v * e for v, e in zip(noise(n, 3101), envelope(n, 2.0, 3.2))]
    scuff = bandpass(scuff, 600.0, 2600.0)
    for i in range(n):
        buf[i] += scuff[i] * 0.55
    return buf


def build_paper_place():
    """纸张落台：一小段高频噪声的硬衰减。

    比 `place`（药盒落位，400/800/1200 Hz 三个分音）更「干」——
    纸没有体积，只有边缘的高频摩擦。两者靠频谱重心区分，不靠音量。
    """
    n = ms(110)
    buf = [0.0] * n
    crack = [v * e for v, e in zip(noise(n, 3202), envelope(n, 1.5, 5.0))]
    crack = bandpass(crack, 1400.0, 5200.0)
    for i in range(n):
        buf[i] += crack[i]
    # 一点点 900 Hz 的「碰到底」的实感
    mix_into(buf, tone(900.0, 60.0, attack_ms=1.0, decay_power=6.0), 0)
    return buf


def build_paper_fly():
    """清单飞向桌面：0.30 s 的「唰」+ 0.36 s 的「嗒」。

    两段合在一个文件里，因为**它们属于同一次位移**（`RxPaper.move_time` 0.42 s）。
    拆成两条 cue 会多一次事件与一次调度，而这里没有「只响唰不响嗒」的场合。
    """
    total = ms(500)
    buf = [0.0] * total
    # 唰：噪声的「鼓起」包络（attack 长、衰减慢），带通 700–3200
    whoosh_n = ms(300)
    env = [0.0] * whoosh_n
    for i in range(whoosh_n):
        t = i / max(1, whoosh_n - 1)
        env[i] = (t ** 0.6) * ((1.0 - t) ** 1.6)
    w = [v * e for v, e in zip(noise(whoosh_n, 3303), env)]
    w = bandpass(w, 700.0, 3200.0)
    mix_into(buf, w, 0)
    # 嗒：落桌
    tap_n = ms(90)
    tap = [v * e for v, e in zip(noise(tap_n, 3304), envelope(tap_n, 1.5, 5.0))]
    tap = bandpass(tap, 1200.0, 4800.0)
    # 嗒落在 0.415 s：`RxPaper.move_time` 是 0.42 s，纸碰到桌面与声音必须同时
    mix_into(buf, tap, ms(415))
    mix_into(buf, tone(820.0, 70.0, attack_ms=1.0, decay_power=6.0), ms(415))
    return buf


def build_paper_lift():
    """拿起清单：两下纸张翻动（0 ms / 70 ms），带通 1.5–5 kHz。"""
    n = ms(200)
    buf = [0.0] * n
    for offset_ms in (0, 70):
        part_n = ms(90)
        part = [v * e for v, e in zip(noise(part_n, 3405 + offset_ms),
                                     envelope(part_n, 3.0, 3.5))]
        part = bandpass(part, 1500.0, 5000.0)
        mix_into(buf, part, ms(offset_ms))
    return buf


def build_speaker_click():
    """喇叭按键：一声「咔哒」= 两个极短的脉冲（3 ms 噪声 + 5 ms 高频音）。

    与广播音（`counsel`，880/659 Hz 长音）在时长上就差两个数量级 ——
    「按下去」与「广播开始」必须一听就分开。
    """
    n = ms(60)
    buf = [0.0] * n
    for offset_ms, freq in ((0, 2400.0), (12, 1800.0)):
        click_n = ms(6)
        c = [v * e for v, e in zip(noise(click_n, 3506 + offset_ms),
                                   envelope(click_n, 0.5, 4.0))]
        c = bandpass(c, 1800.0, 7000.0)
        mix_into(buf, c, ms(offset_ms))
        mix_into(buf, tone(freq, 6.0, attack_ms=0.5, decay_power=5.0), ms(offset_ms))
    return buf


def build_pick():
    """拿起药盒：纸盒离柜的短促「嗒 + 摩擦」。

    与 `place`（落位）同源但更短、更闷 —— 取是「抬起」，落是「放下」，
    两者在同一轮里会先后出现，靠音高区分（620 Hz vs 400/800/1200）。
    """
    n = ms(150)
    buf = [0.0] * n
    mix_into(buf, tone(620.0, 90.0, attack_ms=2.0, decay_power=4.5,
                       partials=((1, 1.0), (2, 0.3))), 0)
    rub_n = ms(120)
    rub = [v * e for v, e in zip(noise(rub_n, 3607), envelope(rub_n, 6.0, 2.8))]
    rub = bandpass(rub, 900.0, 3000.0)
    mix_into(buf, rub, ms(20))
    return buf


def build_pack():
    """打包：纸袋窸窣。0.42 s 的不规则噪声串（5 个鼓包），带通 1.5–6 kHz。

    用鼓包而不是单一包络：纸袋是「揉几下」，单包络听起来像「一声长嘶」。
    """
    n = ms(430)
    env = bumps(n, (10, 90, 175, 265, 350), 55.0)
    buf = [v * e for v, e in zip(noise(n, 3708), env)]
    buf = bandpass(buf, 1500.0, 6000.0)
    return buf


BUILDERS = {
    "call": build_call,
    "beep": build_beep,
    "place": build_place,
    "deliver": build_deliver,
    "counsel": build_counsel,
    "intercept": build_intercept,
    "step": build_step,
    "paper_place": build_paper_place,
    "paper_fly": build_paper_fly,
    "paper_lift": build_paper_lift,
    "speaker_click": build_speaker_click,
    "pick": build_pick,
    "pack": build_pack,
}

## 生成顺序。用列表而不是 `BUILDERS.keys()` 的隐式顺序：
## 输出表格要稳定，且「先四个旧的、后两个新的」能让人一眼看出本轮加了什么
ORDER = ("call", "beep", "place", "deliver", "counsel", "intercept",
         "step", "paper_place", "paper_fly", "paper_lift", "speaker_click",
         "pick", "pack")


# --------------------------------------------------------------------- 校验

def goertzel(buf, freq):
    """单频点幅度。不做整段 FFT —— 只需要知道 100 Hz 附近有没有能量，
    Goertzel 比 O(N²) 的朴素 DFT 快两个数量级。
    """
    n = len(buf)
    if n == 0:
        return 0.0
    k = int(0.5 + n * freq / SR)
    w = 2.0 * math.pi * k / n
    coeff = 2.0 * math.cos(w)
    s1 = s2 = 0.0
    for x in buf:
        s0 = x + coeff * s1 - s2
        s2 = s1
        s1 = s0
    return math.sqrt(max(0.0, s1 * s1 + s2 * s2 - coeff * s1 * s2)) / n


def dbfs(v):
    return 20.0 * math.log10(max(v, 1e-12))


def check(name, buf):
    spec = SPECS[name]
    dur_ms = 1000.0 * len(buf) / SR
    peak = max(abs(v) for v in buf)
    peak_db = dbfs(peak)
    # 低频：50/80/100 Hz 三个点里取最大值，与峰值比
    low = max(goertzel(buf, f) for f in (50.0, 80.0, 100.0))
    low_rel = dbfs(low) - peak_db
    ok = (dur_ms <= spec["max_ms"] + 1e-6
          and peak_db <= -16.0 + 1e-6
          and low_rel <= -30.0)
    return {
        "dur_ms": dur_ms,
        "peak_db": peak_db,
        "low_rel_db": low_rel,
        "ok": ok,
    }


def main():
    print("=== M20 音效生成 ===")
    print("采样率 %d Hz / 16-bit / 单声道" % SR)
    print()
    print("%-9s %8s %8s %8s %10s  %s" % (
        "音效", "时长ms", "峰值dBFS", "低频dB", "上限ms", "结论"))
    print("-" * 68)

    all_ok = True
    for name in ORDER:
        buf = BUILDERS[name]()
        buf = highpass(buf, HPF_CUTOFF)
        buf = normalize(buf, SPECS[name]["peak_dbfs"])
        r = check(name, buf)
        all_ok = all_ok and r["ok"]
        print("%-9s %8.1f %8.1f %8.1f %10d  %s" % (
            name, r["dur_ms"], r["peak_db"], r["low_rel_db"],
            SPECS[name]["max_ms"], "✓" if r["ok"] else "✗"))
        write_wav(os.path.join(OUT_DIR, name + ".wav"), buf)

    print()
    print("输出目录：%s" % OUT_DIR)
    for name in ORDER:
        p = os.path.join(OUT_DIR, name + ".wav")
        print("  %-14s %6d 字节" % (os.path.basename(p), os.path.getsize(p)))
    print()
    print("=== 结论：%s ===" % ("通过" if all_ok else "未通过"))
    return 0 if all_ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
