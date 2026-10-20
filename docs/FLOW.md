# MedScene 流程导演

| 项 | 内容 |
|---|---|
| 文档版本 | v1.0 |
| 日期 | 2026-10-20 |
| 对应模块 | M8 流程导演（T8.1–T8.5） |
| 权威实现 | `scripts/autoload/director.gd` |
| 广播契约 | `scripts/autoload/event_bus.gd`（`step_changed` / `round_reset`） |
| 自动验收 | `dev/tools/verify_m8.gd`（66 项断言） |
| 手工验收 | `dev/dev_m8.tscn`（F 推进 / R 复位 / P 截图） |

---

## 1. 一句话

8 步流程只有一处定义 —— `Director.FLOW` 迁移表。任何模块都不判断「现在该做什么」，
只把动作提交给 `Director.request()`，由它裁决、迁移、广播。

---

## 2. 三层概念

| 概念 | 含义 | 谁能改 |
|---|---|---|
| **步骤 Step** | 玩家此刻所在的位置（8 个枚举值） | 只有 `Director` |
| **动作 action** | 完成当前步骤所需的那一件事（`call` / `receive_rx` / `pick_done` …） | 谁都可以**提交**，裁决权在 Director |
| **迁移 transition** | 步骤之间的唯一通路，写在 `FLOW` 表里 | 只有 `FLOW` 表 |

分清这三层是后面所有调试的前提。「药盒按了没反应」是动作问题，
「按了却跳到下一步」是迁移表问题，「界面文案不对」是钩子问题 —— 三者互不重叠。

---

## 3. 迁移表（T8.1）

| # | 步骤 | 接受的动作 | 触发者 | 下一步 |
|---|---|---|---|---|
| 1 | `IDLE` 待机 | `call` | 玩家 F（叫号面板） | `CALL_PATIENT` |
| 2 | `CALL_PATIENT` 叫号 | `patient_arrived` | 患者滑入动画结束（M9） | `PATIENT_ARRIVE` |
| 3 | `PATIENT_ARRIVE` 患者就位 | `receive_rx` | 玩家 F（处方单） | `SCAN_RX` |
| 4 | `SCAN_RX` 接单扫描 | `scan_rx` | 玩家 F（扫描仪） | `PICK_DRUGS` |
| 5 | `PICK_DRUGS` 取药 | `pick_done` | 清单勾满（Director 自己盯 `checklist_toggled`） | `PLACE_ON_SCANNER` |
| 6 | `PLACE_ON_SCANNER` 放入扫描区 | `place_drugs` | 玩家 F（扫描区） | `CHECKOUT_SCAN` |
| 7 | `CHECKOUT_SCAN` 扫描出库 | `checkout` | 玩家 F（扫描仪） | `DELIVER` |
| 8 | `DELIVER` 交付 | `deliver` | 玩家 F（交付区） | `IDLE`（间隔 `loop_delay` 后） |

**8 步里只有两处不由玩家按 F 触发**：第 2 步等动画，第 5 步等清单勾满。
其余全部等玩家操作 —— 符合「不设自动计时推进，节奏靠讲解控制」。

### 3.1 为什么「接单」与「扫描」拆成两步

需求 5-3 写的是「接单并扫描 → 屏幕显示处方」，一个环节。但枚举里 `SCAN_RX` 是一个**驻留状态**：
如果它只是扫描动作的瞬间，步骤条会从 2/8 直接跳到 4/8，3/8 一闪而过。
拆成「接单」（处方到手）与「扫描」（处方读出）两个 F 动作之后，每一步都是真实的停留点，
而且演示时多了一个可讲的动作 —— 观众看得见因果。

处方在**扫描完成**（进入 `PICK_DRUGS`）时才广播，不是接单那一刻：清单与屏幕同时出现，
观众看到的才是「扫了才出清单」。

### 3.2 为什么不用 FSM 插件

8 步单线、无并行、无中断恢复。行为树与 FSM 插件带来的是插件本身，付出去的是调试时间。
`FLOW` 表 + `request()` 一共不到 100 行，改流程只改表。

---

## 4. 动作契约（T8.2）

| 接口 | 用途 |
|---|---|
| `request(action) -> bool` | **唯一推进入口**。返回 false 表示动作不被当前步骤接受（会广播 `step_blocked`） |
| `allowed_actions() -> Array` | 当前步骤接受的动作集合 |
| `is_action_allowed(action) -> bool` | 单点查询，M10 的物件可用性判断可用 |
| `next_step() -> int` | 迁移表里当前步骤的下一步 |
| `step_name(step = -1) -> String` | 展示名，UI 与日志共用 |
| `is_pending() -> bool` | 是否正卡在延迟迁移里 |
| `reset()` | 全状态复位，见 §6 |
| `jump_to(step, reason)` | **仅验收/调试**：跳过迁移表直接落位，仍走 enter 钩子与清理 |

`jump_to` 存在的原因：验收场景需要「直接看某一步的界面」。它会在日志里留痕
（`[Director] jump_to → 取药（dev_m6 · 显示处方）`），业务代码调用它属于违规。

### 4.1 与 `Interactable.required_step` 的分工

两个东西容易混：

- `required_step`（在物件上）：**这个物件在哪几步可交互**。同一步骤可以有很多物件（取药步 3 个药盒）。
- `FLOW.accept`（在 Director 里）：**哪件事做完了这一步才算结束**。一步只有一件事。

所以取药步的 3 个药盒 `required_step` 都是 `PICK_DRUGS`，但 `accept` 里只有一个 `pick_done`。
M10 的写法是：药盒的 `on_interact` 里发 `checklist_toggled`，**不要**直接调 `request(&"pick_done")`。

---

## 5. 步骤钩子（T8.3）

`_enter_hooks()`：

| 步骤 | 动作 |
|---|---|
| `IDLE` | 广播 `screen_content_changed("idle")` |
| `PATIENT_ARRIVE` | toast「患者已就位 · 请接单」（这一步不是玩家按出来的，需要提示） |
| `PICK_DRUGS` | 广播 `prescription_updated(rx)` + toast「请转身取药」 |
| `DELIVER` | 广播 `screen_content_changed("checkout")` |

`_exit_hooks()` 在 M8 阶段是**空的**，而且是有意的：退出某一步的后果已经由两处承担 ——
`required_step` 让上一步的物件自动失效（不需要谁去关），M9 订阅 `step_changed` 让患者滑出。
保留调用点是为了 M11 的节奏校准（比如退出取药时补 0.2 s 停顿）有地方落。

---

## 6. 复位（T8.4）

### 6.1 三条路径，一个终点

```
正常循环：DELIVER --deliver--> 等 loop_delay --> IDLE
应急复位：任意步骤 --reset()--> IDLE
验收跳转：任意步骤 --jump_to(IDLE)--> IDLE
```

三条路径都经过同一个函数 `_go_to(IDLE)`，而 `_go_to` 里有一句：

```gdscript
if current_step == Step.IDLE:
    _cleanup_round()   # 递增 _gen、清已勾选记录、广播 round_reset
```

**把清理绑在「进入待机」而不是「交付完成」上**，是为了让复位与正常循环走同一条代码路径。
两条路径迟早会走岔 —— 岔开的那一次一定发生在演示现场。

### 6.2 谁负责清什么

`Director` 不持有任何节点引用，所以 `round_reset` 只是一声广播，各家自己还原：

| 模块 | 收到 `round_reset` 后做什么 | 状态 |
|---|---|---|
| `ChecklistPanel` | 关面板（先放 UI 锁）、清条目、清勾选、计数归零 | M8 已实现 |
| `MonitorScreen` | 清 `_data`（上一轮患者号）、回 idle 内容 | M8 已实现 |
| `Hud` | 关药品信息面板 | M8 已实现 |
| `PatientActor` | 移除模型与碰撞 | M9 |
| 药盒暂存 | 药盒回柜、飞行 Tween 终止 | M10 |

### 6.3 幽灵推进（最容易翻车的一处）

交付后有 `loop_delay` 秒的延迟迁移。如果这期间玩家按了复位，
那个 `SceneTreeTimer` 还在跑 —— 到期后会把流程自己往前推一步，第二轮直接错位。

实现用**复位代数**而不是取消定时器（`SceneTreeTimer` 没有取消接口）：

```gdscript
var gen := _gen                      # 排迁移时记下当代
timer.timeout.connect(func():
    if gen != _gen: return           # 期间 reset() 过 → 作废
    _go_to(next))
```

`_cleanup_round()` 里 `_gen += 1`，所以任何一次复位都会让在途迁移失效。
验收里专门有一条：间隔中复位，等 2 倍间隔时长，断言仍是待机。

---

## 7. 循环（T8.5）

**回到第 1 步 = 回到 `IDLE`，不是 `CALL_PATIENT`。**

理由有两条：

1. 步骤条按 `STEP_NAMES.size()` 计数，`IDLE` 就是 `1 / 8`。8 步里 `IDLE` 是第一步。
2. 验收要求「第二轮与第一轮完全一致」。第一轮从 `IDLE` 起步（患者不在、清单空、屏幕待机），
   若第二轮从 `CALL_PATIENT` 起步，两者的起始状态不同，「完全一致」不成立。

间隔由 `loop_delay` 控制（默认 2.5 s，`const LOOP_DELAY` 可改，运行时也能改）。
留这段时间给患者滑出与讲解收尾；调成 0 就是立刻开始下一轮。

---

## 8. 实施中的三个坑

1. **`Interactor.refresh()` 在目标未变时不重播提示**。占位交互物在不同步骤显示不同动作，
   `_set_target` 遇到 `t == _target` 直接 return，HUD 于是停在旧文案上（截图里表现为
   「已经到取药步了，底部还写着按 F · 接单」）。已在 `refresh()` 里补一次 `prompt_show`。
2. **改碰撞层要等一个物理帧才对射线生效**。步骤切换时占位物会被移出交互层，
   验收脚本按 F 之前必须 `await physics_frame`，否则会出现「按了没反应」的假失败。
3. **`String(x)` 不是构造函数**。GDScript 里把任意值转字符串用 `str(x)`；
   `String(x)` 只在 x 是 String/StringName 时可用，其余会抛
   `Invalid call. Nonexistent 'String' constructor`，而且报错位置在断言函数里，
   容易误判成「这条断言没过」。

---

## 9. 验收结果（66 项断言全通过）

| 分组 | 项数 | 内容 |
|---|---|---|
| 迁移表 | 4 | 8 条、走 8 步回到 IDLE、8 步不重复、每步都有接受动作与中文名 |
| 初值 | 4 | 待机、清单空、患者不可见、3 盒在柜 |
| 门禁 | 4 | 待机时 `deliver` 被拒、`step_blocked` 有文案、步骤不变 |
| 第一轮 / 第二轮 | 各 26 | 8 步逐条推进、清单 0→3、勾满自动推进、屏幕三态、循环回待机、四项状态复位 |
| 两轮一致性 | 1 | 8 个字段的快照完全相等 |
| 中途复位 | 6 | 取药途中 reset → 待机 / 清单空 / 药盒回柜 / 患者移除 / 屏幕复位 |
| 幽灵推进 | 3 | 间隔中复位、复位立即生效、等 2 倍间隔后仍在待机 |
| 防重入 | 1 | 同一帧连按两次 F 只取走一盒 |

```bash
GODOT="E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64_console.exe"
"$GODOT" --headless --path . --script res://dev/tools/verify_m8.gd
"$GODOT" --path . res://dev/dev_m8.tscn              # 手工：F 推进 / R 复位
"$GODOT" --path . res://dev/dev_m8.tscn -- --shot    # 自动截 4 张到 dev/shots/
```

**怎么保证「按 F」是真的**：验收脚本构造 `InputEventKey(F)` 注入 `InputRouter._input`，
之后完全走真实链路（`interact_requested` → `Interactor` 中心射线 → `Interactable.execute`
→ `Director.request`）。不是绕过交互框架直接调 Director。

---

## 10. 交给后续模块

| 事项 | 归属 |
|---|---|
| 患者静态模型、滑入滑出、2–3 个变体、边缘引导 | M9（订阅 `step_changed`，发 `patient_arrived`） |
| 叫号面板 / 处方单 / 扫描仪 / 扫描区 / 交付区的真实 `Interactable` | M10 |
| 药盒按 `cabinet_slot` 摆放、弧线飞行、回柜 | M10（订阅 `round_reset`） |
| 清单门禁：未勾完不许放入扫描区 | M10（`required_step = PLACE_ON_SCANNER` 已经够用） |
| 清单是否在扫描后自动展开 | M10/M11 决策（当前需玩家按 Tab） |
| 每步停留时长、toast 文案与节奏 | M11 |
