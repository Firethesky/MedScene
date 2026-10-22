# MedScene 音效

| 项 | 内容 |
|---|---|
| 文档版本 | v1.0 |
| 日期 | 2026-10-21 |
| 对应模块 | M20 音效（T20.1–T20.4） |
| 对应需求 | `REQUIREMENTS_V2.md` §7（音效不得掩盖讲解）、§9-3（无 BGM、无人声） |
| 权威实现 | `scripts/autoload/audio_cue.gd`、`audio/sfx/*.wav`、`default_bus_layout.tres` |
| 生成器 | `dev/tools/build_sfx.py`（程序化合成，非外部素材） |
| 自动验收 | `dev/tools/verify_m20.gd`（69 项断言） |

---

## 1. 一句话

**13 条**音效（4 条步骤提示 + 2 条喇叭 + 7 条物件音），一张「信号 → 音效」映射表，
一个 F4 静音开关。音色全部程序化合成，参数（时长 / 峰值 / 低频）由脚本生成时保证、
由验收脚本回读复核。

> M31 的计数与方案不同：方案写「4 → 12 条」，但 §8.2 的 10 行里
> 「返还清单」复用落窗台音、「取错药」不出声，实际新增文件是 7 个；
> 再加上 M26 已落地的 `counsel` / `intercept`，总数是 **13**。

---

## 2. 十三个音效

**步骤提示（4 条，M20）**

| cue | 触发点 | 音色 | 时长 | 峰值 |
|---|---|---|---|---|
| `call` | 进入 `CALL` | 880 Hz 两声短促电子提示 | 250 ms | −18 dBFS |
| `beep` | 显示器切到 `prescription` / `checkout` | 1320 Hz 单声「嘀」 | 140 ms | −16 dBFS |
| `place` | `drug_placed`（`place_time` 结束） | 400/800/1200 Hz 轻「嗒」 | 45 ms | −20 dBFS |
| `deliver` | `drug_delivered`（`deliver_time` 结束） | C5–E5–G5 柔和上行三音 | 360 ms | −18 dBFS |

**喇叭（2 条，M26）**

| cue | 触发点 | 音色 | 时长 | 峰值 |
|---|---|---|---|---|
| `counsel` | `counsel_requested`（交付步点喇叭） | A5 → E5 下行两音（广播） | 380 ms | −18 dBFS |
| `intercept` | `step_branched(intercept)`（核对不符点喇叭） | 1560 Hz 高频三连（劝离） | 330 ms | −17 dBFS |

**物件音（7 条，M31）**

| cue | 触发点 | 音色 | 时长 | 峰值 |
|---|---|---|---|---|
| `step` | `patient_step`（按步幅/速度出拍） | 220 Hz 闷响 + 中频摩擦噪声 | 140 ms | −22 dBFS |
| `paper_place` | `paper_placed`（落窗台 / 落桌 / 返还） | 1.4–5.2 kHz 高频噪声硬衰减 | 110 ms | −22 dBFS |
| `paper_fly` | `paper_flying`（纸飞向桌面） | 0–0.30 s「唰」+ 0.415 s「嗒」 | 500 ms | −20 dBFS |
| `paper_lift` | `paper_lifted`（举起细看） | 两下纸张翻动（0 / 70 ms） | 200 ms | −22 dBFS |
| `speaker_click` | `speaker_pressed`（按下喇叭） | 两个极短脉冲（2400/1800 Hz） | 60 ms | −20 dBFS |
| `pick` | `drug_picked`（拿起药盒） | 620 Hz 短音 + 纸盒摩擦 | 150 ms | −20 dBFS |
| `pack` | `pack_started`（袋口张开） | 5 个鼓包的噪声串（纸袋窸窣） | 430 ms | −21 dBFS |

需求 §8.3 的三条约束落成硬指标：**峰值 ≤ −16 dBFS、时长 ≤ 0.6 s、无低频成分**。
物件音比提示音再低一档（−20…−22 dBFS）：它们每轮出现十几次，比提示音更容易烦人。

### 2.0 M31 的三条设计约束

1. **拿对拿错同音**（需求 §8.2）。`EventBus.drug_picked` **没有参数**、
   `AudioCue._on_drug_picked()` 也没有参数 —— 接收端拿不到「对不对」，
   想区分也做不到。`verify_m31` 断言信号参数个数为 0，并让真药与形似药各取一盒，
   确认播的是同一个 `AudioStream` 实例。
2. **取错药不出声**。cue 表里没有 `wrong` / `decoy` / `error` 之类的 id，
   `verify_m31` 按名字扫一遍表 —— 加一条「取错提示音」会当场红。
3. **脚步是唯一有状态的一条**。它不是「事件 → 播一次」，而是「速度 → 节拍」：
   `interval = 步幅 / 速度`，步幅 0.62 m、滑入 1.14 m/s → 0.54 s 一步。
   移动中按 `_step_accum` 累计发 `patient_step`，一停下就清零（需求「停下即停」）——
   不是淡出，是立刻停。

### 2.1 为什么叫号是「同音重复」而不是上行两音

上行两音（叮—咚）听起来像「完成」，会让观众误以为流程结束了。
提示音的任务是**抓住注意力**，不是宣布结果。交付那一步才用上行三音。

### 2.2 为什么「无低频」是硬约束

说话声的基频在 85–255 Hz。提示音一旦压在这个区间，就会跟讲解抢频段 ——
现场表现不是「听不见」，而是「讲解变得费劲」，很难归因。
合成时统一过 150 Hz 一阶高通，验收时用 Goertzel 测 50/80/100 Hz 三个点，
要求比峰值低 30 dB 以上（实测 −54 ~ −94 dB）。

---

## 3. 为什么程序化合成，而不是找 CC0 素材

DESIGN_V2 §M20 的 T20.1 写的是「CC0 音效筛选（4 条）+ 许可证登记」。实际改成合成，三个理由：

| 理由 | 说明 |
|---|---|
| **参数可控** | 方案对音效有硬指标（时长/峰值/低频）。合成能精确做到并被**回读验证**；从素材库挑一条再调参，这三条只能靠耳朵判断 |
| **零许可证负担** | 不用登记出处，也不用担心「这条到底是不是真 CC0」。答辩被问到音效来源时，答案是「程序化合成，生成脚本在仓库里」 |
| **零网络依赖** | 本机 `git fetch` 因代理不通失败过；下载素材包是又一个可能卡住的环节 |

代价是音色不如真实录音「有质感」。但这四个都是**界面提示音**，不是环境音 ——
干净的正弦叠加反而比录来的「嗒」更清楚，也不会带进房间噪声。

**替换成本为零**：将来若要更真实的音色，直接替换 `audio/sfx/*.wav` 即可。
验收读的是 PCM 参数（时长/峰值/低频），不认生成方式 ——
唯一会拦下你的是「峰值必须等于设计值 ±0.5 dB」，那是刻意的（防止换素材时音量失控）。

---

## 4. 接线

```
Director.step_changed ─────────────→ call     （step == CALL）
Director 发 screen_content_changed → beep     （prescription / checkout）
Station  _arrange_on_scan_area ────→ drug_placed    → place
Station  _deliver ─────────────────→ drug_delivered → deliver
Director step_branched(intercept) ─→ intercept
Director counsel_requested ────────→ counsel
PatientStage 步幅/速度节拍 ────────→ patient_step   → step
DrugBox._take() ───────────────────→ drug_picked    → pick   （真药/形似药同一份）
RxPaper 落台 / 飞桌 / 举起 ────────→ paper_placed / paper_flying / paper_lifted
Station 喇叭代理 pressed ──────────→ speaker_pressed → speaker_click
Station pack_started ──────────────→ pack
```

M31 的六个新信号同样遵守「谁拥有这个物件，谁发信号」：
`StepProxy` 只发「有人按了」（`pressed`），把「这是喇叭」留在 `Station` 里；
`DrugBox` 只发「拿起了一盒」，不告诉任何人这盒对不对。

两个新信号（`drug_placed` / `drug_delivered`）由 M20 加进 `EventBus`，
由 `Station` 在**动作真正完成的那一刻**发射：

| 信号 | 时机 | 为什么是这里 |
|---|---|---|
| `drug_placed` | `place_time + 0.05` 之后，与扩散环同一帧 | 飞行途中响会像「盒子在空中有声音」 |
| `drug_delivered` | `deliver_time + 0.1` 之后，**药盒销毁之前** | 销毁之后再发就是「场景里什么都没有时响一声」 |

`idle` 内容切换**不响**：复位时响一声会被当成「刚才那步成功了」。

---

## 5. 总线与音量

```
Master
└── SFX   （volume 0 dB，AudioCue 的 4 个播放器都挂这里）
```

`default_bus_layout.tres` 只有两条总线。播放器与总线都是 0 dB ——
**音量只由素材峰值决定**，不在代码里再乘系数。

理由：调音量有两个地方可改，最后没人知道哪个在生效。
要整体调小，改 `build_sfx.py` 的 `peak_dbfs` 重新生成，而不是在总线或播放器上补一个偏移。

### 5.1 用 2D 播放器

视点固定、房间只有 6×5.7 m，3D 衰减调参的收益为零，
反而引入「距离变了音量变了」的额外变量。音效的作用是提示，不是空间感。

验收有一条断言盯着「全场景只有 4 个 `AudioStreamPlayer`、0 个 `AudioStreamPlayer3D`」。

---

## 6. F4 静音

| 项 | 说明 |
|---|---|
| 键位 | F4（`toggle_mute`，写在 `project.godot` 的输入映射里） |
| 唯一消费者 | `AudioCue._unhandled_input` |
| 生效方式 | 标志位（`play()` 直接返回 false）+ `AudioServer.set_bus_mute`（已在响的立刻断掉） |
| 反馈 | toast「音效已关闭 / 已开启」 |
| 不影响流程 | 验收有一条断言：静音状态下 `request(call)` 仍被接受 |

为什么要标志位而不是只设总线静音：只设总线的话 `play()` 仍然会执行、计数仍然会涨，
验收与调试面板看到的「响了几次」就是假的。

**为什么不进 UI 按钮**：演示现场如果投影仪音频输出有啸叫或延迟，需要在不中断流程的前提下关掉音效 ——
那是一个手忙脚乱的时刻，不该再去点鼠标找一个按钮。

---

## 7. 复盘阶段零触发

`AudioCue.play()` 的第一道判断就是 `Director.is_review_open()`。

这条不是「顺手加的」：`Director.request()` 的 Phase 闸挡得住**流程动作**，
挡不住**直接 emit 信号**。复盘页开着时，如果某个模块（或调试脚本）发了
`step_changed` / `drug_placed`，Phase 闸不会拦，只有 AudioCue 自己能拦。

验收里专门用「直接 emit 四条信号」来测这一条，而不是用 `request()`。

---

## 8. 验收（M20 70 项 + M26 51 项 + M31 43 项）

```bash
GODOT="E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64_console.exe"
"$GODOT" --headless --path . --script res://dev/tools/verify_m20.gd
```

| 分组 | 项数 | 内容 |
|---|---|---|
| 素材 | 38 | 4 × （可加载 / 采样率 / 声道 / 位深 / 循环 / 时长 / 峰值上限 / 峰值等于设计值 / 无低频） |
| 总线 | 4 | SFX 存在、送到 Master、4 个播放器、都在 SFX 上 |
| 范围 | 4 | 全场景 4 个播放器、0 个 3D、无循环、音源白名单 |
| 触发 | 7 | call / beep×2 / idle 不响 / place / deliver / 四个都触发过 |
| 复盘 | 4 | 进入 REVIEW、四条信号全不响、`play()` 返回 false、可关闭 |
| 静音 | 9 | 初始 / 切换 / 总线 mute / play 返回 false / 计数不涨 / 不影响流程 / 恢复 / 总线解除 / 可播放 |
| 导出包 | 3 | 四个 wav、`audio_cue.gd`、`default_bus_layout.tres` 都在 PCK 里 |

> 断言数远超方案预估的 12 项。膨胀主要在素材参数：方案只要求「各触发一次」，
> 但那验不出「音量标定错了」或「素材被换成 5 秒的循环 BGM」——
> 而这两件事在演示现场都是灾难，在 headless 里却完全无声。

---

## 9. 七个坑

### 9.1 Godot 4.7 默认把 WAV 压成 QOA

首次导入后 `AudioStreamWAV.format == 3`（`FORMAT_QOA`，有损），
`data` 里是压缩数据 —— 验收想解析 PCM 峰值会读到一堆无意义字节
（`decode_s16` 出来甚至能到 32768，超出 int16 范围）。

修法：把 `audio/sfx/*.wav.import` 的 `compress/mode` 从 `2` 改成 `0`（PCM）。
四个文件合计 70 KB，压缩换不来体积收益，却引入失真。

> 判断「导入是否无损」的可靠办法：看 `format`。`1` = 16-bit PCM，`3` = QOA。

### 9.2 `PackedByteArray` 没有子序列查找

`find()` 只接受单个字节。查 PCK 路径表要自己扫：先 `find` 首字节，再逐字节比对候选位置。
`verify_m12` 里有一份同样的实现，这次直接照抄 —— 两处重复可以接受，
抽成公共工具反而会让「验收脚本自包含」这条约定破掉。

### 9.3 输入映射必须写回 `ProjectSettings`

`toggle_mute` 加在 `dev/tools/setup_project_baseline.gd` 里，不是手改 `project.godot`。
M1 踩过这个坑：`InputMap.add_action()` 只改内存，进程退出就丢。
手写 `Object(InputEventKey,...)` 的序列化也极易出错（尤其 `device` 默认值不是 -1）。

改完重跑那个脚本，`project.godot` 的 diff 只有 5 行。

### 9.4 验收脚本自己会「假装通过」

`_check_mute()` 里为了等一帧用了 `await process_frame`，但 `_run()` 里写的是
`_check_mute()`（没有 `await`）。后果：

- 函数在第一个 `await` 处挂起，返回一个协程状态，调用方拿到就走；
- 后面 `_check_package()` 立刻执行，然后 `quit()` —— 协程再也不会恢复；
- **静音段的 8 条断言一句都没跑，脚本照样报「通过」**。

发现方式：按段落统计 ✓ 的条数（`awk` 分组计数），静音段只有 1 条，
与源码里的断言数对不上。如果只看最后的「失败 0 项」，这个洞永远不会被发现。

教训：**验收脚本的断言条数要能对账**。方案预估 12 项、实际 69 项这种差距是正常的；
但「源码里写了 N 条、输出里只有 M 条」是 bug。以后写带 `await` 的检查函数，
调用处一律 `await`，并在收尾时核对总数。

---

### 9.5 `is_moving()` 一直是 false（M31 发现）

`PatientActor.slide_in()` 里写的是 `var tw := create_tween()`，而 `is_moving()` 读的是
字段 `_tween` —— 于是它从 M9 起就一直返回 false。这个缺陷两年（两轮）没暴露，
因为**没有人问过「他在不在走」**；M31 的脚步节拍是第一个消费者。
修法是把 tween 存进 `_tween`，并在 `finished` 里置 null。

教训：状态字段与方法读的必须是同一个变量。写成局部变量时，方法不会报错，
只会一直返回「没在动」—— 而「没在动」在多数场景下是个合法的答案。

### 9.6 验收里直接 `execute()` 会被 `required_step` 挡掉

药盒只在取药步可用。`verify_m31` 第一版在待机步直接 `execute()`，取药音一次都没响，
断言写的是「两次取药都响（0）」。修法是先 `jump_to(PICK)` 再按 ——
**门禁是设计，不是障碍**，验收要按真实时序来。

### 9.7 `enter_review()` 静默失败

它要求 `_last_record != null`，而记录是在「回到待机」那一刻定格的。
`loop_delay` 还是默认 3.0 时，交付后 0.2 s 就调 `enter_review()`，
复盘页不会开、也不报错，接着「复盘阶段零触发」的断言反而会红。
修法：把 `loop_delay` 压到 0.05 再等 0.35 s。

---

## 10. 已知遗留（交给 M21）

| 项 | 说明 |
|---|---|
| 现场音量 | 素材按 dBFS 标定，但投影仪/音箱的实际响度没测过。M21 彩排要在真实设备上听一遍 |
| 音效与讲解的重叠 | `deliver` 360 ms 落在「交付完成」这句台词附近，彩排时要确认不盖住最后一个字 |
| 没有 UI 音效 | 交代面板打开/关闭、复盘开页都没有音效。方案只列了 4 个步骤级音效，这是刻意的范围控制 |
