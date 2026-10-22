# MedScene 患者演出

| 项 | 内容 |
|---|---|
| 文档版本 | v2.0（M30 换成 gltf 角色） |
| 日期 | 2026-10-22 |
| 对应模块 | M9 角色演出与循环（T9.1–T9.4）、**M30 患者模型接入** |
| 权威实现 | `scripts/actor/patient_actor.gd`（演员）、`scripts/actor/patient_stage.gd`（调度）、`resources/data/patient_models.tres`（角色表） |
| 场景 | `scenes/patient_actor.tscn`、`scenes/patient_stage.tscn`（已挂入 `main.tscn`） |
| 自动验收 | `dev/tools/verify_m9.gd`（模型结构 + 滑入滑出）、`dev/tools/verify_m30.gd`（83 项断言） |
| 手工验收 | `dev/dev_m9.tscn`、`dev/dev_m30.tscn`（1–7 切角色、R 清场、P 截图） |

---

## 1. 一句话

患者是 `low_poly_people/scene.gltf` 里的 7 个成品角色之一：**站立时循环播 `Take 001`，
移动仍只平移整棵子树**。所有「演出」都由 `PatientStage` 按 Director 的步骤信号驱动，
演员本身不知道流程存在。

> **M30 推翻了 V2 的两条约束**：「静态模型、无骨骼动画」与「不建面部」。
> 需求 §7.3 明确要求采用成品模型自带面部、站立循环动画。

---

## 2. 模型接入（T9.1 · M30 重写）

### 2.1 为什么是「整套实例化 + 隐藏其余 7 个」

| 方案 | 结论 |
|---|---|
| A 离线拆成 7 个 glb（Blender） | 否决：需要 Blender；重导入后贴图/骨骼路径全变，7 个文件要逐个验收 |
| **B 整套实例化 + 隐藏其余 7 个 + 偏移表补偿** | **采用**：零外部工具、一次导入、动画天然可用 |
| C 运行时删轨道（只留目标角色的 track） | 暂不做，记为优化项：要 `duplicate()` 动画并重映射路径，出错时表现是「人物不动」 |

资产是「8 个人并排站」的布局：8 个 `rig_CharRoot*` 节点横跨 −2.24 … +2.07 m，
动画有 **444 条轨道同时驱动 8 副骨架**。不隔离的话，观众会看到 8 个人一起呼吸。

**配件也要一并隐藏**：`acc_hair_punkin_`、`acc_intelect_glasses`、`stetho`、
`hair_oldLady` 这些是 `RootNode` 的**平级节点**，没有挂在任何骨架下 ——
角色移动时它们会留在原地，所以按「只显示选中的 rig」处理。
代价是医生没有听诊器、老年女性没有额外的灰发配件（发色本身在蒙皮网格里，不影响辨识）。

### 2.2 补偿表：`patient_models.tres`

7 条记录，字段 `{id, node_path, offset_x, offset_z, yaw_offset, height}`。
数字全部由 `dev/tools/measure_patient.gd` 量出并写出，**不手抄**：

```bash
godot --headless --path . --script res://dev/tools/measure_patient.gd -- --write
```

| 角色 | rig | 脚中心偏移（补偿量） | 朝向补偿 | 身高 |
|---|---|---|---|---|
| `elder_Female_A` | `rig_CharRoot005` | (+2.072, +0.334) | +22.8° | 1.607 |
| `casual_Female_G` | `rig_CharRoot` | (−2.235, +0.275) | −32.8° | 1.731 |
| `casual_Female_K` | `rig_CharRoot001` | (−0.811, −0.260) | −12.1° | 1.715 |
| `casual_Male_G` | `rig_CharRoot002` | (+1.026, −0.281) | +1.1° | 1.837 |
| `casual_Male_K` | `rig_CharRoot003` | (−1.835, −0.312) | −16.0° | 1.697 |
| `Doctor_Male_B` | `rig_CharRoot004` | (−1.250, +0.967) | −90.1° | 1.691 |
| `police_Female_A` | `rig_CharRoot007` | (+1.310, +1.031) | +88.5° | 1.726 |

**表顺序 = `NamePool.model_bands` 的顺序**：第 0 条必须是老年（60–80 岁档）。
这张表不是 rig 节点顺序，改顺序要同时改 `name_pool.tres`，否则年龄会串到别的角色身上。

**补偿的层级顺序不能反**：`Model → Spin（朝向）→ Shift（水平）→ gltf`。
先平移再旋转，旋转中心才是「脚中心」；反过来会绕资产原点甩出去。

### 2.3 两个测量坑（M30 实测，都写成注释了）

1. **蒙皮网格的 AABB 不能用节点变换换算**。Godot 的蒙皮顶点在 `Skeleton3D` 空间里算，
   网格节点自己的变换不参与。用 `mi.global_transform * mi.get_aabb()` 会得到
   「躺在地上」的盒子（高 0.253 m、宽 2.197 m），而且不报错。
   正确做法是取**骨骼**位置：`sk.global_transform * sk.get_bone_global_pose(i).origin`。
2. **朝向不能用骨架 `basis.get_euler().z`**。骨架的局部 Z 轴映射到世界 Y，
   父节点的 Y 旋转对它没有影响 —— 量出来的永远是角色自带偏航，补偿看起来「没生效」。
   改用**绑定姿态的左右肩连线**：`right = L − R`，`forward = right × UP`。
   医生这个角色的两者差 13°，按 euler.z 补偿会让他一直歪着站。

### 2.4 身高与碰撞

身高 = 头骨 y + 3 cm（`HeadNub` 在颅骨中心偏上，头发还高出 2–3 cm），
7 个角色落在 **1.607–1.837 m**。胶囊体按身高重建：

```
cap.height = height − 0.06      # 头顶留 6 cm，射线不会在头发上提前命中
cs.position.y = cap.height / 2
```

V2 的固定 `1.60 m` 会让高个子被射线穿过头顶、矮个子挡住空气。

---

## 3. 路径与朝向

| 项 | 值 | 说明 |
|---|---|---|
| 起点 | `Anchors/PatientEntry` = (2.30, 0, −2.55) | 世界空间，画面右侧 |
| 终点 | `Anchors/PatientStop` = (0.25, 0, −2.55) | 窗口前站位 |
| 路径 | 直线 | 同 Z 值，只有 X 变化；验收断言「中途点落在线段上」 |
| 滑入时长 | 1.8 s | `slide_in_time`，M11 调节奏 |
| 滑出时长 | 1.5 s | `slide_out_time` |
| 滑出终点 | 起点 + `exit_offset` (1.6, 0, 0) | 越过入口再消失，避免「滑回起点凭空消失」 |
| 基础朝向 | **8°** | `facing_deg`：0 = 正对药师（+Z），再侧开 8° |

**为什么 `facing_deg` 从 196° 变成 8°**：V2 的程序化人形正面朝 −Z，所以 196° 才转回窗口；
gltf 角色的正面是 +Z，写 196° 会让所有人**背对**玩家。角色的自带偏航已由
`patient_models.tres` 的 `yaw_offset` 逐角色抵消，`facing_deg` 只表达「整体站姿偏一点」。

**为什么还侧开 8°**：正对时观众会本能盯着脸，而这张低模脸经不起近看。
8° 足够让视线落在 3/4 侧面上，又不至于变成「背对药师」。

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
| 类型 | `StaticBody3D` + `CapsuleShape3D`(r 0.24, h = 身高 − 0.06) | 静态人物，不参与刚体物理；M30 起高度随角色变 |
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

## 8. 验收结果

**`verify_m9`**（滑入滑出与循环；M30 起模型段改为 7 个 gltf 角色的结构断言）：

| 分组 | 内容 |
|---|---|
| 装配 | PatientStage 挂载、两个锚点、初始无患者 |
| 模型 | 7 个角色都能构建、互不相同、各只显示 1 副骨架、动画在播、有头骨 |
| 滑入 | 起点 = Entry、中途在线段上、确实在移动、朝向在正面 ±30° 内、终点 = Stop、is_arrived |
| 静止 | 停留 0.3 s 后位置与朝向不变（骨骼在动，节点不动） |
| 碰撞 | StaticBody3D、CollisionShape3D、不在交互层 |
| 滑出 | 节点释放、无残留、引用清空、方向越过入口 |

**`verify_m30`（83 项）**：

| 分组 | 项数 | 内容 |
|---|---|---|
| 表 | 9 | 7 条、id 唯一、无 `little_boy_B`、第 0 条是老年、身高区间、与 `NamePool` 顺序对齐 |
| 生成 | 29 | 7 个角色逐个上场：id / 只显示 1 副骨架 / 身高 / 未显示 `little_boy_B` |
| 站位 | 36 | 停在 PatientStop、脚中心横向偏差 < 2 cm、脚底贴地、正对窗口、胶囊随身高、碰撞层 |
| 动画 | 9 | `Take 001`、长度 6.667 s、444 轨道、线性循环、10 个循环漂移 < 1 cm、姿态确实在变 |
| 随机 | 6 | 40 轮覆盖 7 个角色、年龄带、姓名与模型独立、复位清场 |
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
