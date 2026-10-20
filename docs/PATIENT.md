# MedScene 患者演出

| 项 | 内容 |
|---|---|
| 文档版本 | v1.0 |
| 日期 | 2026-10-20 |
| 对应模块 | M9 角色演出与循环（T9.1–T9.4） |
| 权威实现 | `scripts/actor/patient_actor.gd`（演员）、`scripts/actor/patient_stage.gd`（调度） |
| 场景 | `scenes/patient_actor.tscn`、`scenes/patient_stage.tscn`（已挂入 `main.tscn`） |
| 自动验收 | `dev/tools/verify_m9.gd`（43 项断言） |
| 手工验收 | `dev/dev_m9.tscn`（1/2/3 变体、4 离场、A/D 转视角、P 截图） |

---

## 1. 一句话

患者是一个**只会平移的静态模型**：没有骨骼、没有动画、没有面部。
所有「演出」都由 `PatientStage` 按 Director 的步骤信号驱动，演员本身不知道流程存在。

---

## 2. 模型选型（T9.1）

### 2.1 为什么是程序化人形

需求 2.2 的硬约束是「不具备原创建模能力，仅可使用公开资产库或粗糙的 AI 生成模型」。
M9 开工时 `assets/models/` 是空的，且没有可用网络拉 CC0 资产。
于是模型由 `PatientActor._rebuild()` 用胶囊 / 盒 / 球拼出来 —— 与 `build_scene.gd`
生成房间是同一套思路：**几何即代码，改尺寸不用重开编辑器**。

代价是它看起来就是个低多边形人偶。收益是：零资产依赖、零授权风险、三套变体共 40 行。

### 2.2 为什么**不建**面部

需求 §9 风险表第 1 条写的是「患者模型近距离暴露，免费资产的面部细节经不起审视」。
应对不是「做一张脸再修」，而是**不做脸**：1 m 距离下，一张粗糙的脸比一张没有的脸
更容易被追着看。头发只盖顶与后脑，正面留出皮肤区 —— 观众读到的是「一个人背对着光」，
而不是「一个没有脸的人」。

验收里有一条机器判据：演员子树中不得出现名字含 `face` / `eye` / `mouth` / `nose` 的节点。
M11 若拿到正式模型，替换 `_rebuild()` 的几何即可，滑入滑出与变体契约都不动。

### 2.3 三个变体（T9.3）

| # | 外套 | 裤装 | 身高系数 | 发型 |
|---|---|---|---|---|
| 1 | 藏青 `(0.34, 0.42, 0.55)` | 深灰 | 1.00 | 短发 |
| 2 | 米色 `(0.72, 0.67, 0.57)` | 炭灰 | 0.97 | 长发（后脑加一块） |
| 3 | 墨绿 `(0.36, 0.48, 0.40)` | 卡其 | 0.94 | 短发 |

只换配色、发型与身高，**不换拓扑** —— 观众看到的是「不同的人」，不是「同一个方块换了个颜色」。

**配色比现实里亮一档是刻意的**：首版外套用 `(0.24, 0.31, 0.42)`，在深蓝色背景墙前
2.8 m 外几乎融成一片，只剩一个头和一块深色块。那不是「低调」，那是看不清。
手臂另取 `coat.darkened(0.18)`，有了明度差，剪影才读得出「人」而不是「纸板」。

---

## 3. 路径与朝向

| 项 | 值 | 说明 |
|---|---|---|
| 起点 | `Anchors/PatientEntry` = (2.30, 0, −2.55) | 世界空间，画面右侧 |
| 终点 | `Anchors/PatientStop` = (0.25, 0, −2.55) | 窗口前站位 |
| 路径 | 直线 | 同 Z 值，只有 X 变化；验收断言「中途点落在线段上」 |
| 滑入时长 | 1.4 s | `slide_in_time`，M11 调节奏 |
| 滑出时长 | 1.2 s | `slide_out_time` |
| 滑出终点 | 起点 + `exit_offset` (1.6, 0, 0) | 越过入口再消失，避免「滑回起点凭空消失」 |
| 朝向 | 196°（= 180° + 16°） | 正对药师再侧开 16°，相机看到 3/4 侧面 |

**为什么「画面边缘」是世界空间而不是屏幕空间**：相机可以自由环顾，
玩家此刻可能正看着药柜 —— 那一刻的「屏幕边缘」没有意义。
路径固定为「从窗口右侧的世界坐标滑入」，屏幕侧的引导只是兜底提示（§5）。

**为什么侧开 16°**：正对时观众会本能地去看脸，而这张脸不存在。
侧 16° 之后视线落在肩线与侧脸轮廓上，配合不建面部，这是成本最低的规避方式。
验收断言侧开角度落在 8°–45° 之间 —— 太小会「正对」，太大会变成「背对药师」。

---

## 4. 生命周期（T9.2）

```
Director 进入 CALL_PATIENT
        │  step_changed
        ▼
PatientStage._spawn()  ── 变体轮换、挂到场景、起点就位、开始 Tween
        │
        │  Tween 结束 → PatientActor.arrived
        ▼
PatientStage  ── 若 current_step 仍是 CALL_PATIENT → Director.request(&"patient_arrived")
        │
        ▼  （流程走完接单 / 扫描 / 取药 / 放入 / 出库）
Director 接受 deliver，广播 step_leaving(DELIVER)
        │
        ▼
PatientStage._begin_leave()  ── 滑向 exit_offset，结束自 queue_free → departed
        │
        ▼  loop_delay 到点
Director 进入 IDLE → round_reset
        │
        ▼
PatientStage._despawn()  ── 兜底：还在场就立刻 abort + queue_free
```

### 4.1 为什么滑出从 `step_leaving` 开始，而不是 `step_changed(IDLE)`

交付 → 待机之间有 `loop_delay`（默认 2.5 s）的间隔，这 2.5 s 就是留给患者走出去的。
`step_changed(IDLE)` 要等间隔结束才发 —— 那时患者应该已经不在画面里了。
所以 M8 补了 `EventBus.step_leaving`：**按下 F 的那一帧就发**，比 `step_changed` 早一个间隔。

### 4.2 为什么还要 `round_reset` 兜底

「连续 N 轮不叠加」如果只靠「滑出动画自己走完」，就依赖 `loop_delay > slide_out_time`。
只要有人把 `loop_delay` 调到 0.2 s，第二轮就会在第一位还在走的时候生成第二位。
`_despawn()` 是硬保证：**进入待机就意味着场上没有患者**，与两个时长的大小关系无关。

### 4.3 生成守卫

`_spawn()` 发现场上已有演员时只打一条 `push_warning` 并跳过，不叠加、不排队。
叠加是演示里最刺眼的错误（两个人站在同一个位置），宁可少一位也不能多一位。

---

## 5. 边缘引导（T9.4）

患者到位后，若玩家没有看向窗口，屏幕左/右边缘出现一条静态提示（`◀ 患者在此` / `患者在此 ▶`），
**无音效**（需求 6.4），只有一个淡入（0.22 s），不做箭头动效 —— 讲解正在说话，
屏幕上不该再出现一个抢注意力的东西。

### 5.1 判定用投影，不用角度阈值

```gdscript
cam.is_position_behind(head)                      # 在身后 → 直接算不在画面内
inner.has_point(cam.unproject_position(head))     # 头部投影落在内缩后的视口内 → 在画面内
```

用横向角度阈值的问题是：玩家可能低头看台面、也可能抬头看灯，
**横向角度算不出「患者此刻到底在不在画面里」**。投影判定才是这个问题的原话。

内缩余量取视口短边的 6%（`guidance_margin_ratio`），不是固定 60 px ——
headless 下视口只有 100×100，固定像素内缩会变成负尺寸并报错（见 §7.3）。

### 5.2 左右侧用叉积，不用 `signed_angle_to`

```gdscript
var c := fwd.cross(to)     # fwd × to 的 y 分量 < 0 → 目标在右
```

`signed_angle_to` 的「正方向是顺时针还是逆时针」在不同版本文档里表述绕，
叉积的符号是确定的，而且验算只要两行。

### 5.3 只在变化时发信号

`_emit_guidance()` 记住上一次的 `(active, side)`，相同就不发。
每帧发一次会让 HUD 每帧重启淡入 Tween，提示会一直闪。

---

## 6. 碰撞

| 项 | 值 | 理由 |
|---|---|---|
| 类型 | `StaticBody3D` + `CapsuleShape3D`(r 0.24, h 1.60) | 静态人物，不参与刚体物理 |
| 层 | **第 1 层** | 第 3 层是 interactable，放上去会被中心射线命中，变成「按 F 对患者说话」这种不存在的交互 |

验收专门断言 `collision_layer & (1 << 2) == 0`。
滑出后 `queue_free()` 一并带走模型与碰撞体 —— 验收断言「演员节点已释放 + 场景内实例数为 0」。

---

## 7. 实施中的四个坑

1. **`debug_spawn` 顺手把 `cycle_variants` 设成 false**，而 `_spawn` 里写的是
   `configure(_variant if cycle_variants else 0)` —— 结果三张变体截图全是同一个变体。
   修法：`_spawn` 直接用 `_variant`，轮换只在生成之后推进，调试入口不碰配置项。
2. **截图脚本用固定帧数等离场**，撞上「上一位还在场」的生成守卫，截出一张空场景。
   改成等 `actor_count() == 0`。这条也是「守卫生效」的反面证据：它确实挡住了叠加。
3. **headless 视口只有 100×100**（dummy display server）。固定 60 px 的判定余量内缩后
   变成负尺寸，Godot 每帧刷一条 `Rect2 size is negative`。改成按短边比例内缩。
4. **lambda 捕获了已被 free 的节点**：`func(): return not is_instance_valid(actor)` 里的
   `actor` 被 `queue_free()` 之后，引擎报 `Lambda capture at index 0 was freed`。
   改成捕获「稳定对象 + 查询方法」（`_stage.call("actor_count")`）。

---

## 8. 验收结果（43 项断言全通过）

| 分组 | 项数 | 内容 |
|---|---|---|
| 装配 | 4 | PatientStage 挂载、两个锚点、初始无患者 |
| 变体 | 6 | 3 条变体、都能构建、配色/身高互不相同、无骨骼、无面部节点 |
| 滑入 | 7 | 起点 = Entry、中途在线段上、确实在移动、侧开 16°、终点 = Stop、is_arrived |
| 静止 | 2 | 停留 0.3 s 后位置与朝向不变 |
| 碰撞 | 3 | StaticBody3D、CollisionShape3D、不在交互层 |
| 滑出 | 4 | 节点释放、无残留、引用清空、方向越过入口 |
| 引导 | 10 | 左右侧判定、正对在画面内、转身亮起且指左、HUD 文案、转回熄灭、复位熄灭 |
| 循环 | 7 | 3 轮各「就位时 1 个 / 结束时 0 个」 |
| 叠加 | 1 | 全过程峰值实例数 ≤ 1 |

```bash
GODOT="E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64_console.exe"
"$GODOT" --headless --path . --script res://dev/tools/verify_m9.gd
"$GODOT" --path . res://dev/dev_m9.tscn              # 手工：1/2/3 变体，4 离场，A/D 转视角
"$GODOT" --path . res://dev/dev_m9.tscn -- --shot    # 自动截 5 张到 dev/shots/
```

**「连续 3 轮不叠加」怎么保证不是巧合**：验收脚本在 `_process` 里逐帧记录
`actor_count()` 的峰值，最后断言峰值 ≤ 1。不是「每轮结束看一眼」——那会漏掉轮内的瞬时叠加。

---

## 9. 交给后续模块

| 事项 | 归属 |
|---|---|
| 窗口台面上的处方单（接单交互的落点） | M10 |
| 交付时药品飞向窗口、患者滑出的衔接 | M10（`deliver` 动作里按 F 后由 `step_leaving` 触发） |
| 患者面部弱化（DOF 压到 2.4 附近）、背景走廊纵深 | M11（`docs/ART.md` §7） |
| 滑入/滑出时长与讲解节奏的对齐 | M11（`slide_in_time` / `slide_out_time`） |
| 多患者轮换（按处方编号换变体） | 超出范围（需求 6.3）；当前按 1→2→3 循环 |
