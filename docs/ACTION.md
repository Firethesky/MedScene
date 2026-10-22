# MedScene 业务动作

| 项 | 内容 |
|---|---|
| 文档版本 | v1.0 |
| 日期 | 2026-10-20 |
| 对应模块 | M10 业务动作实现（T10.1–T10.8） |
| 权威实现 | `scripts/business/station.gd`（工位控制器）、`step_proxy.gd`、`drug_box.gd`、`drug_flight.gd` |
| 场景 | `scenes/station.tscn`（已挂入 `main.tscn`） |
| 自动验收 | `dev/tools/verify_m10.gd`（44 项断言） |
| 手工验收 | `dev/dev_m10.tscn`（F 执行 / G 自动演示 / R 复位 / P 截图） |

---

## 1. 一句话

`Station` 只做一件事：**按 F 之后世界里发生什么**。
「现在该做什么」仍然全部由 `Director` 判断 —— 这条边界一旦模糊，M8 的迁移表就形同虚设。

---

## 2. 分工

| 层 | 负责 | 不负责 |
|---|---|---|
| `Director`（M8） | 当前步骤、接受哪个动作、进入/离开钩子、复位 | 任何 3D 表现 |
| `Interactable`（M5） | 对准、提示、门禁、防重入、回调 | 业务含义 |
| `Station`（M10） | 交互代理、药盒、飞行、设备反馈、清单联动 | 判断流程、改 `current_step` |
| `PatientStage`（M9） | 患者生命周期 | 药品 |

`Station` 里没有任何一处写 `Director.current_step = ...`，也没有任何一处绕过
`Director.request()` 推进流程 —— 验收脚本同样是走 `InputRouter → Interactor →
Interactable → 业务动作 → Director` 这条链。

---

## 3. 八个动作

| # | 步骤 | 物件 | 动作名 | 业务表现 |
|---|---|---|---|---|
| 1 | `IDLE` 待机 | 叫号面板 | `call` | 面板亮度 1.5 → 0.25；进入 `CALL_PATIENT` 后患者滑入（M9） |
| 2 | `CALL_PATIENT` 叫号 | —— | `patient_arrived` | 由 M9 在滑入结束时发出 |
| 3 | `PATIENT_ARRIVE` 患者就位 | 处方单（窗台） | `receive_rx` | 处方单发光提示可接 |
| 4 | `SCAN_RX` 接单扫描 | 扫描仪 | `scan_rx` | 灯带闪一下；进入取药步时广播处方 |
| 5 | `PICK_DRUGS` 取药 | 3 个药盒 | 各自 `execute()` | 弧线飞向暂存区 + 清单打勾；勾满由 Director 自动推进 |
| 6 | `PLACE_ON_SCANNER` 放入扫描区 | 扫描区 | `place_drugs` | 3 盒从暂存区飞到扫描区并排开 |
| 7 | `CHECKOUT_SCAN` 扫描出库 | 扫描仪 | `checkout` | 灯带闪一下；屏幕切「已出库」 |
| 8 | `DELIVER` 交付 | 交付区 | `deliver` | 药品飞向窗口后销毁；患者同时滑出（M9） |

8 个动作里，5 个只是「提交一个动作名」，1 个是逐盒执行，2 个由其他模块触发。
所以它们全写在 `station.gd` 的一张表里，而不是 8 个脚本文件。

---

## 4. 交互代理（T10.1–10.7）

### 4.1 一个物件、两个步骤、两个动作

扫描仪在第 4 步「扫处方」、第 7 步「扫出库」。两种做法：

| 做法 | 问题 |
|---|---|
| 挂两个 Area3D，各自 `required_step` | 射线命中的可能是不可用的那个，按 F 只弹 toast |
| **一个代理 + `步骤 → 动作` 表** | 需要在步骤变化时刷新提示文案（已解决，见 §7） |

选后者。`StepProxy.actions` 是 `{step: action_id}`，`prompts` 是 `{step: 文案}`，
`_extra_available()` 只查表，`_on_interact()` 只查表 —— 没有 if-else 分支。

### 4.2 不可见碰撞体 + 让设备本身发光

代理体是只有 `CollisionShape3D` 的 Area3D，没有可见网格。高亮不作用在代理体上，
而是作用在**设备自己的材质**上：

```gdscript
func _apply_energy(e: float) -> void:
	glow_material.emission_energy_multiplier = base_energy + e
```

代理体不可见，让它自己发光等于没有反馈。观众该看到「扫描仪在亮」，
而不是「扫描仪上贴了张会亮的纸」。

`base_energy` 由 `Station` 按步骤设置（待机时叫号面板亮、叫过之后暗），
脉冲叠在它上面 —— 脉冲归零时设备回到基准亮度，而不是全黑。

**为什么用带 setter 的属性而不是直接暴露字段**：扫描闪光用 Tween 写 `base_energy`，
而「材质是否立刻跟着变」取决于此刻有没有被对准（没对准时没有 `_process` 在写材质），
setter 负责补上这一半。

### 4.3 不可用时只显示物件名

`StepProxy.get_prompt()` 在当前步骤用不到它时返回「扫描仪」，**不带「按 F」**。
让人以为能按、按下去却弹「现在不需要」，比直接不提示更糟。

---

## 5. 药盒（T10.3 / T10.5）

### 5.1 数据驱动

药盒由 `Director.prescription.drugs` 生成，位置由 `Drug.cabinet_slot` 查
`Anchors/CabinetSlot_N`。`Station` 里没有一处写死药名或坐标。

`Drug.model_scene` 目前全为 null（M2 的资产精细化没做），回退到程序化方块：
`0.13 × 0.07 × 0.06` 的白盒 + 色条 + `Label3D` 药名。三个色条对应三种药。

### 5.2 弧线飞行

`DrugFlight.fly()` 用 `Curve3D` 三点弧（起点 / 抬高中点 / 终点），`sample_baked` 按弧长采样。
直线看起来像「瞬移」，弧线才有「被递过去」的错觉。拱高：取药 0.30 m、归位 0.16 m、交付 0.24 m。

### 5.3 取走后必须退出交互

```gdscript
enabled = false
collision_layer = 0
```

只设 `enabled = false` 不够：射线仍会命中它，弹出「现在不需要取药」的提示。
取走的盒子不该还能被对准。

### 5.4 排列

三盒飞到同一点会完全重叠 —— 远看是一坨白方块，近看是 z-fighting。
所以三段路都按序号错开，间距 0.14 m（大于盒宽 0.13 m，不重叠）。

> **M25 改成了固定槽位**：3 列 × 3 行（槽距 0.20 m / 行距 0.18 m），
> 真药占第一行，形似药落到第二、三行。用「按已取数量居中」不行 ——
> 「取错 → 放回 → 再取」时剩下的盒子会整体挪一下，看起来像系统在替你整理。

### 5.5 取错与放回（M25）

形似药是 `DrugBox` 的子类，所以「取 / 放」只有一套代码：

| 状态 | `_on_interact()` 做什么 | 事实 |
|---|---|---|
| 柜上（未取） | `_take()`：标记、退出交互层、飞向暂存槽位 | 真药 → `checklist_toggled(i, true)`；形似药 → `Director.note_wrong_pick()` |
| 暂存区（`_staged`） | `_try_return()`：提交 `return_drug`，飞回 `cabinet_pos` | `Director.note_box_returned(is_decoy)`；真药再发 `checklist_toggled(i, false)` |

**放回后必须恢复成「可取」**：`_taken = false`、`enabled = true`、`collision_layer = LAYER_MASK`、
`prompt_text = "取药"`。少任何一条都会出现「放回去了但再也拿不起来」——
而这正好是演示里最容易被点到的路径。

**`picked_wrong` 是「当前手上的错药数」，不是累计值**：
需求 §4.2 把「取错 → 放回 → 再取」写成正常路径，累计值会让正确的纠错也变红。
「纠正过几次」单独记在 `returned`，M32 可以据此给一条非红条目。

**清单不勾形似药**：清单只有三行（真药），形似药没有对应行。
取错时不发 `checklist_toggled` —— 发了会让「已取 3 盒」变成 4 盒，
而复盘读的 `picked_correct` 会把形似药的下标当成真药。


---

## 6. 清单联动

进入 `PICK_DRUGS` 时自动展开清单，用的是**被动模式**（`panel_requested(checklist, true, true)`）。

原因很直接：清单面板打开会占 UI 锁，占锁就转不了身，而取药恰恰要转身面向药柜。
两个需求直接打架，被动模式是唯一能同时满足的做法 —— 面板可见、环顾仍可用。
离开取药步（进入 `PLACE_ON_SCANNER`）时收起。

---

## 7. 防重入（T10.8）

三层，缺一不可：

| 层 | 位置 | 挡住什么 |
|---|---|---|
| 输入窗口 0.3 s | `Interactor.reentry_guard` | 同一帧 / 连点两次 F |
| 步骤门禁 | `Director.FLOW[step].accept` | 上一步的动作在这一步提交 |
| 物件自锁 | `DrugBox._taken` + 移出交互层 | 同一盒药被取两次 |

M5 的窗口是 0.15 s，M10 按 DESIGN 提到 0.3 s。代价是连点药盒每次间隔 0.3 s，
而取药飞行本来就要 0.45 s，实际手感没有变化。

---

## 8. 实施中的四个坑

1. **两条 Tween 同时写 `global_position`**：取药动画还没走完就点「放入扫描区」，
   旧补间后结束、把药盒又拽回暂存区。`move_to()` 必须先 `kill_flight()`。
   验收里那条「3 盒归位到扫描区（2 / 3）」就是这么暴露出来的。
2. **交付后步骤不是立刻变**：`deliver` 只是排入 `loop_delay` 的延迟迁移，
   断言必须看 `is_pending()`，或者等 `_wait_step(IDLE)`。
3. **三盒飞到同一点**：重叠成一坨白块。间距必须大于盒宽。
4. **M2 的碰撞断言被 Area3D 打破**：原来是「`CollisionShape3D` 数量 = `StaticBody3D` 数量」，
   M10 的交互代理与药盒都是 Area3D + 形状，数量立刻对不上。
   断言的意图是「每个静态碰撞体都有形状」，不是「场景里没有别的形状」——
   改成只数挂在 `StaticBody3D` 下的形状。

---

## 9. 验收结果（44 项断言全通过）

| 分组 | 项数 | 内容 |
|---|---|---|
| 装配 | 9 | 5 个代理、药盒数 = 药品数、逐条对应、初始在柜、扫描仪两步动作 |
| 门禁 | 3 | 待机时扫描区不可用、非扫描步不显示「按 F」、待机时叫号提示正确 |
| 完整一轮 | 21 | 8 步逐条推进、清单 3 项、被动展开、静置不自动推进、弧线飞行、取第 2 盒勾第 2 行、归位排列、屏幕三态、循环回待机、清单清空、药盒回柜、患者移除 |
| 防重入 | 2 | 同帧两次 F 只取一盒 |
| 复位 | 4 | 取药途中 reset → 待机 / 清单空 / 药盒回柜 |

```bash
GODOT="E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64_console.exe"
"$GODOT" --headless --path . --script res://dev/tools/verify_m10.gd
"$GODOT" --path . res://dev/dev_m10.tscn              # 手工：F 执行，G 自动演示
"$GODOT" --path . res://dev/dev_m10.tscn -- --shot    # 自动截 6 张到 dev/shots/
```

**「顺序正确」怎么验**：故意先取第 2 盒，断言第 2 行打勾、第 1 行仍未勾。
只验「勾了 3 项」是验不出顺序的。

---

## 10. 交给后续模块

| 事项 | 归属 |
|---|---|
| 药盒真实模型（`Drug.model_scene` 填值后替换程序化方块） | M2 精细化 / M11 |
| 台面密度（键盘、笔、药篮）、药柜复制感 | M11 |
| 每步停留时长、toast 文案、滑入/飞行时长的节奏校准 | M11（`pick_time` / `place_time` / `deliver_time` / `flash_time` 都已导出） |
| 性能采样与降级预案、导出与彩排 | M12 |
| 多患者 / 多处方轮换 | 超出范围（需求 6.3） |
