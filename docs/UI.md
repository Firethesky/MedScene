# MedScene UI 与信息展示

| 项 | 内容 |
|---|---|
| 文档版本 | v1.0 |
| 日期 | 2026-10-20 |
| 对应模块 | M6 UI 与信息展示系统（T6.1–T6.6） |
| 权威实现 | `resources/theme/medscene_theme.tres`、`ui/` 下各场景 |
| 验收场景 | `dev/dev_m6.tscn` |
| 自动验收 | `dev/tools/verify_m6.gd`（47 项断言） |

---

## 1. 一句话

一个 `CanvasLayer` 承载全部 2D 界面（准星 / 步骤条 / 提示 / toast / 两个面板），
显示器用 `SubViewport` 渲染到 3D 面片。所有 UI 只订阅 `EventBus`，不持有 3D 节点引用。

---

## 2. 主题（T6.1）

### 2.1 为什么用脚本生成

`dev/tools/build_theme.gd` 生成 `resources/theme/medscene_theme.tres`，不手写 .tres：

- 字号层级与色板是一组需要整体协调的常量，写在代码里改一次全改；
- 手写 .tres 容易漏掉 `type_variation` 的继承关系，而这类错误不会报错、只会「样式不生效」；
- 与 `build_scene.gd` 同样的取舍：几何 / 光照 / 主题由脚本描述，只有资产是手工产物。

**主题挂成工程默认**（`gui/theme/custom`），所有 `Control` 自动继承。
不这么做就得在每个场景里逐个 assign，漏一个就是「这块 UI 没样式」。

### 2.2 色板映射

UI 不另立一套颜色，直接沿用 `docs/ART.md` §2 的逻辑：冷灰环境 + 唯一暖色 + 一个高饱和点。

| UI 用途 | Color | 来源 |
|---|---|---|
| 正文 | `(0.90, 0.93, 0.96)` | 比纯白低一档，暗底上不刺眼 |
| 次要信息 | `(0.62, 0.68, 0.75)` | 与墙面 `#B3BDC7` 同族 |
| 强调 / 进行中 | `(0.31, 0.70, 0.77)` | 3D 交互标记 `#1F7585` 提亮到可读明度 |
| 警示 / 门禁 toast | `(0.90, 0.72, 0.42)` | 与药柜灯带 `#FFE0AD` 同族，但不抢眼 |
| 完成态 | `(0.46, 0.80, 0.58)` | 全项目唯一的绿色，只用于「已勾选 / 已出库」 |
| 面板底 | `(0.055, 0.072, 0.090)` α0.94 | 近黑冷灰，透出一点 3D 场景，避免贴纸感 |

### 2.3 字号层级

| 变体 | 字号 | 用途 |
|---|---|---|
| `H1` | 30（粗体） | 药品名称 |
| `H2` | 22 | 面板标题、操作提示 |
| `Body` | 18 | 正文、清单药名 |
| `Caption` | 14 | 规格、计数、提示 |
| `Accent` / `Warn` / `Ok` | 18 | 同字号，只换色 |
| `Tick` | 26 | 清单勾选标记 |

节点上写 `theme_type_variation = "H2"` 即可套用，**不要**逐节点 `add_theme_font_size_override`
—— 那样改一次层级要改几十处。

### 2.4 字体

用 `SystemFont` 而不是打包 TTF：演示机固定是 Windows，微软雅黑必装；
打包一份 CJK 字体会让 exe 多约 10 MB，换不来任何观感提升。
字体列表按优先级回退，并开启 `allow_system_fallback` 兜底。

同时开了 `gui/theme/default_font_multichannel_signed_distance_field = true`：
显示器 SubViewport 与 DPI 变化会让字号被缩放，MSDF 下不会糊。

---

## 3. HUD 骨架（T6.2）

`ui/hud.tscn`：

| 节点 | 位置 | 说明 |
|---|---|---|
| `Root/Crosshair` | 屏幕中心 | 十字 + 中心点，青色点标记真正的射线原点 |
| `Root/StepBar` | 左上 | `4 / 8 · 接单扫描`，订阅 `step_changed` |
| `Root/Toolbar/ChecklistBtn` | 右上 | 开关处方清单（与 Tab 等效） |
| `Root/Prompt` | 中下 | 「按 F · 动作名」，订阅 `prompt_show/hide` |
| `Root/Toast` | 中上 | 门禁提示，订阅 `toast` / `step_blocked` |
| `ChecklistPanel` | 右侧 | `ui/checklist_panel.tscn` |
| `DrugInfoPanel` | 居中 | `ui/drug_info_panel.tscn` |

**M5 的 `ui/interaction_prompt.tscn` 已被 HUD 取代并删除。** 四个信号语义未变，
所以 M5 的 `Interactor` 一行没改 —— 这是当初把提示 UI 做成「只订阅信号」的直接收益。

---

## 4. 处方清单面板（T6.3）

> **M24 起本面板退居调试用途**：第三轮的清单是一张 3D 纸（见 §4A），
> 面板只在 `OS.is_debug_build()` 下显示 —— 两套清单必然不同步，
> 而且 V3 明确「清单不打勾」，面板的勾选语义已经失效。
> 导出的正式演示版里，右上角没有「处方清单 [Tab]」这个按钮。

### 4.1 数据契约

```gdscript
items: Array[Dictionary]   # 每项 { "name": String, "spec": String }
```

> **M7 已落地**：正式数据源是 `resources/data/rx_demo.tres`（`Prescription` Resource），
> 经 `Hud.set_prescription_resource(rx)` 进入本面板；`rx.to_items()` 负责转成上面的契约。
> 面板本身不认识 `Drug` / `Prescription`，所以数据层换实现时不用改 UI。详见 `docs/DATA.md`。

**注意**：必须传 `Array[Dictionary]` 而不是字面量 `Array` —— 参数是类型化数组，
传错会在运行时被拒（`does not have the same element type`），且报错发生在 `call()` 里，
不看日志很难定位。

### 4.2 交互职责划分

| 动作 | 由谁触发 |
|---|---|
| 打勾 | M10 的业务动作发 `EventBus.checklist_toggled(index, checked)` |
| 查看药品信息 | 点击清单行 → `row_clicked(index)` → HUD 打开信息面板 |

**点击行不改勾选态。** 打勾是业务结果，不是用户操作 —— 混在一起会导致
「玩家点一下就能把清单勾完」，流程门禁（T10.4）就形同虚设。

### 4.3 勾选动画

`_animate_tick()`：`scale` 0.55 → 1.0（`TRANS_BACK` / `EASE_OUT`，0.22 s）+ 亮度回落。

只动 `scale` 与 `modulate`，**不动字号**：改字号会触发字体重新排版，
在 1080p 下能看出卡顿，而且会让同一行的基线跳动。

---

## 4A. 纸质清单（M24）

清单在第三轮是**一张有位置的纸**：窗台 → 桌面 → 举起。三段都是真实的空间变换，
观众看到的是「他把纸拿过来、举起来看、放下」。

### 4A.1 四态

| 状态 | 位置 / 姿态 | 进入时机 | 按 F |
|---|---|---|---|
| `sill` | 交付区左 0.60 m，**后仰 55°** | 患者就位（`ARRIVE`） | 接单（`receive_rx`） |
| `desk` | 桌面正前方中央（`PaperDesk` 锚点），平放 | `receive_rx` → 进入 `VERIFY_ID` | 举起 |
| `lifted` | 相机前 **0.35 m**，纸面正对相机 | 桌面态按 F | 放下（= `paper_down`） |
| `collapsed` | 桌面下 4 cm 后隐藏 | 进入 `PICK` | 不可交互 |

**窗台态必须后仰，不能平放**：窗台比视点低 19 cm、远 1.45 m，平放的纸在这个视角下
纵深被压缩成 `sin 7.5° ≈ 0.13` —— 0.22 m 的纸只剩 3 cm 高，观众根本看不出窗台上有一张纸。
后仰 55° 之后它朝向药师，也像「随手靠在窗上」。

### 4A.2 为什么是 SubViewport 而不是 Label3D

| 方案 | 结论 |
|---|---|
| 2D 覆盖层 | 否决：做不到「纸从窗台飞到桌面」，空间关系消失 |
| `QuadMesh` + `SubViewport` | **采用**：纸有实体位置，文字分辨率与距离解耦 |
| `Label3D` 贴纸面 | 否决：正是 M29 修掉的缺陷，0.16 m 宽的纸上六行中文必然糊 |

### 4A.3 分辨率是算出来的

纸面 `0.16 × 0.22 m`，视口 `320 × 440`，举起距离 `0.35 m`，垂直 FOV 75°、1080p：

| 项 | 数值 |
|---|---|
| 屏幕中心像素密度 | `1080 / (2 × 0.35 × tan 37.5°) = 2011 px/m` |
| 纸面在屏上的高度 | `0.22 × 2011 ≈ 442 px` |
| 视口 440 px 对应 | **1:1**（视口里的字号 ≈ 屏幕上的像素数） |
| 姓名 / 药名 / 规格 | 28 / 26 / 20 px → 屏上 **28.1 / 26.1 / 20.1 px** |

判据是「每行 ≥ 18 px」，实测最差 **20.1 px**（规格行）。纸面共 **7 行**：
姓名 + 三味药各两行（药名、规格）。设计文档写「6 行」，是漏算了规格与药名分行的结果 ——
需求 §6.1 要求「姓名 + 三味药的名称与规格」，三项内容不可能挤进 6 行。

### 4A.4 举起为什么能按 ESC

`InputRouter` 的 ESC 是「应急清锁」，会无条件把 UI 锁计数清零。若让它先收到事件，
纸还举着、锁却已经没了 —— 表现为「按 ESC 之后还能一边举着纸一边环顾」。

处置：`RxPaper._input()` 在举起态消费 F / ESC / 左键，然后 `set_input_as_handled()`。
Godot 的 `_input` 按场景树**逆序**分发（后加入的先收到），Main 子树晚于 Autoload 注册，
所以纸先拿到事件。验收 ③ 同时钉了两条：ESC 只产生一次步骤迁移、锁必须已经释放。

### 4A.5 收起时机在 `PICK`，不是交付前

需求 §6.1 写「交付前自动收起，让出位置给药盒」，但药盒是在**第 6 步取药时**
落到暂存区的。纸若留到交付前，三盒药会直接叠在纸上。所以收起时机提前到 `PICK` 的 enter。
同时暂存盘右移到 `x = +0.30`，把「桌面正前方中央」让给纸（见 `docs/SPACE.md` §5）。

---

## 5. 药品信息面板（T6.4）

只显示名称与规格。这不是「暂时没写」——需求 3.4 明确不显示适应症、用法用量、禁忌：
这三类信息一旦出现在画面里，答辩时一定被追问，而本项目不做药理学讲解。

验收里有一条**文案红线**断言：遍历 HUD 全部 `Label.text`，出现
「适应症 / 用法用量 / 禁忌 / 不良反应 / 剂量」任一词即失败。

---

## 6. 显示器（T6.5）

`scenes/monitor_display.tscn` = `QuadMesh`（0.50×0.27）+ `ui/monitor_screen.tscn`（`SubViewport` 640×360）。

**为什么用 SubViewport 而不是静态贴图**：流程要求屏幕随步骤刷新
（等待患者 → 处方已读取 → 已出库），静态贴图做不到，换贴图等于重做美术资源。

三个实现要点：

1. **材质必须 UNSHADED。** 屏幕是自发光设备，用 PBR 材质会被房间灯光压暗，
   在暗处变成一块灰板 —— 恰好毁掉它作为视觉焦点的作用。
2. **`render_target_update_mode = UPDATE_ALWAYS`（枚举值 4）。** 默认是「父节点可见才更新」，
   而这块屏在大多数视角下都在画面里，逐帧更新更省心；640×360 的开销可以忽略。
   > 踩坑：`3` 是 `UPDATE_WHEN_PARENT_VISIBLE`，不是 `ALWAYS`，写错不会报错，只是不刷新。
3. **面片贴在 MonitorScreen 前 1.5 mm**，角度同为 −8°。太近 z-fighting，太远看出悬浮。

内容契约（`EventBus.screen_content_changed`）：

| content_id | 显示 |
|---|---|
| `idle` | 等待患者 · 对准叫号面板按 F |
| `prescription` | 患者编号 + 药品列表 + 「处方已读取 · 请取药」 |
| `checkout` | 保留药品列表 + 「已出库 · 请交付患者」 |

出库时刻意**不清空**列表：清空会让人以为处方丢了。

---

## 7. 面板与鼠标模式联动（T6.6）

面板自己管锁，HUD 只管「谁来触发」：

```
open()  → InputRouter.push_ui_lock()   # 光标可见、环顾禁用
close() → InputRouter.pop_ui_lock()
```

用计数而非布尔，所以「清单开着再开药品信息」= 2 层锁，关掉内层不会把外层一起解掉。
`pop_ui_lock()` 内部有 `maxi(0)`，所以 ESC（InputRouter 会先清空锁）不会把计数压成负数。

**默认光标可见（决策 A）在这里体现价值**：面板打开时不需要切换任何模式，
鼠标天然可点；关掉面板，右键环顾立刻恢复。

---

## 8. 验收结果（47 项断言全通过）

| 分组 | 项数 | 内容 |
|---|---|---|
| 主题 | 7 | 工程默认主题指向、资源可加载、字体、字号 18、`H2` 变体存在且 22px、卡片样式 |
| HUD 骨架 | 6 | 准星 / 步骤条 / 提示 / toast / 按钮存在，步骤条初值 `1 / 8` |
| 清单渲染 | 6 | 3 条药品、初始 0 勾选、3 行、行内有药名与规格 |
| 勾选与动画 | 6 | 计数、`✓` 文本、`RowChecked` 样式、起手 scale 0.55、勾满 3 项、`is_complete()` |
| 面板联动 | 5 | 打开持有 UI 锁、关闭释放、计数归零 |
| 药品信息 | 6 | 打开 / 锁 / 名称 / 规格 / 关闭 / 释放锁 |
| 文案红线 | 1 | 无适应症类文案 |
| 显示器 | 10 | 节点存在、纹理已挂、640×360、`UPDATE_ALWAYS`、三种内容切换 |

```bash
GODOT="E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64_console.exe"
"$GODOT" --headless --path . --script res://dev/tools/verify_m6.gd
```

截图（5 张，`dev/shots/m6_*.png`）：

```bash
"E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64.exe" --path . res://dev/dev_m6.tscn -- --shot
```

---

## 9. 已知限制 / 交给后续模块

| 事项 | 归属 |
|---|---|
| 步骤推进仍是 `dev_m6.gd` 里直接写 `Director.current_step` 的临时实现 | M8（迁移表落地后删掉） |
| 清单数据是 mock Dictionary，尚未接 `Prescription` Resource | M7 |
| 打勾时机、清单门禁（未勾完不许放扫描区） | M10（T10.4） |
| 面板进出场动画、行 hover 细节、真实资产下的对比度复核 | M11 |
| 90° 视角的大面积空墙（M2 遗留的 P3 问题）仍未处理 | M11 或提前改空间 |
