# MedScene

基于 Godot 4 的医学主题「类 VR」演示场景：第一人称视角的门诊药房发药流程，
用于课程设计成果展示。开发者本人操作 + 同步讲解，单轮约 5 分钟。

| 项 | 内容 |
|---|---|
| 引擎 | Godot 4.7.2.stable（锁定，见 `docs/ENGINE.md`） |
| 平台 | Windows x64 |
| 需求文档 | `REQUIREMENTS.md` v1.0 |
| 技术方案 | `DESIGN.md` v1.1（四层十二模块） |
| 当前阶段 | **第三轮 M22–M33 全部完成**（M33 集成验收与交付，2026-10-22）；方案见 `DESIGN_V3.md`，验收见 `docs/ACCEPTANCE.md` |

---

## 目录规范

```
MedScene/
├── project.godot              工程配置（输入映射由 dev/tools 脚本生成）
├── export_presets.cfg         Windows 导出预设（嵌入 PCK，单 exe）
├── scenes/                    正式场景，入口 main.tscn
│   └── main.tscn
├── scripts/
│   ├── autoload/              EventBus（信号总线）、Director（流程导演）、InputRouter（输入路由）、Quality（画质降级档）
│   ├── interaction/           M5 交互框架（Interactable / Interactor）
│   ├── actor/                 M9 患者（PatientActor 演员 / PatientStage 调度）
│   ├── business/              M10 业务动作（Station 控制器 / StepProxy / DrugBox / DrugFlight）
│   ├── fx/                    M11 一次性反馈（PulseRing 扩散环）
│   └── camera/                M4 视角与输入
├── ui/                        M6 HUD、处方清单、药品信息、显示器屏幕
├── assets/
│   ├── models/                3D 资产（CC0 优先，见 assets/ASSETS.md）
│   ├── textures/
│   ├── materials/
│   └── hdr/                   Poly Haven HDRI
├── resources/
│   ├── data/                  M7 Drug / Prescription 脚本类与 .tres 实例
│   └── theme/                 UI Theme
├── dev/                       每个模块的独立验收场景 dev_<module>.tscn
│   └── tools/                 一次性脚本（如工程基线写入）
├── docs/                      工程文档
└── build/                     导出产物（已 gitignore）
```

**命名约定**

| 类型 | 约定 | 示例 |
|---|---|---|
| 场景 | 大驼峰 `.tscn` | `main.tscn`、`dev_m1.tscn` |
| 脚本 | 蛇形 `.gd` | `event_bus.gd`、`camera_rig.gd` |
| 资源 | 蛇形 `.tres` | `drug_amoxicillin.tres` |
| 验收场景 | `dev_<模块>.tscn` | `dev_m5.tscn` |
| 信号 | 过去式/被动式 | `step_changed`、`prompt_show` |
| 私有成员 | 下划线前缀 | `_current_step` |

---

## 开发约定（摘要，完整版见 `DESIGN.md` §1.3）

1. **1 unit = 1 m**，视点高度 1.20 m（坐姿）。
2. **节点之间不直接持有引用**，一律走 `EventBus` 信号 + `Director` 状态中枢。
3. **数据驱动**：药品与处方用 `.tres` Resource，改文案不改代码。
4. **交互统一**：所有 3D 物件继承 `Interactable`，「对准 + 提示 + 按 F」，无例外。
5. **鼠标模式**：默认光标可见；按住右键环顾，松开即恢复（决策 A）。
6. **全程等待玩家操作**，不设自动计时推进；5 分钟靠讲解撑起来。
7. **流程只走 `Director.request()`**：任何模块都不写 `current_step`，也不自己判断「现在该做什么」。
8. **GDScript 全程静态类型注解**（未声明类型按 Error 处理）。
9. **范围以 `REQUIREMENTS.md` §6 为准**——想「顺手加一点」时先回去读那一节。

---

## 快速开始

```bash
cd E:/Code/GoDot/Projects/MedScene
GODOT="E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64_console.exe"

"$GODOT" --headless --path . --import      # 首次 clone 后必跑
"$GODOT" --path . res://dev/dev_m1.tscn    # M1 自检（版本/分辨率/FPS/Autoload）
"$GODOT" --path . res://dev/dev_m2.tscn    # M2 灰盒自检（1–6 切视角，P 截图）
"$GODOT" --path . res://dev/dev_m3.tscn    # M3 光照自检（1–4 视角，G/D/S 后处理 A/B，P 截图）
"$GODOT" --path . res://dev/dev_m5.tscn    # M5 交互自检（1–5 对准物件，F 执行，6 转身）
"$GODOT" --path . res://dev/dev_m6.tscn    # M6 UI 自检（1 处方，2 勾选，Tab 清单，I 药品信息）
"$GODOT" --path . res://dev/dev_m8.tscn    # M8 流程自检（F 推进 8 步，R 复位，走完自动循环）
"$GODOT" --path . res://dev/dev_m9.tscn    # M9 患者自检（1/2/3 变体，4 离场，A/D 转视角看边缘提示）
"$GODOT" --path . res://dev/dev_m10.tscn   # M10 业务自检（F 执行，G 自动演示一整轮）
```

详见 `docs/ENGINE.md`。

---

## M1 验收结果

| 验收项 | 结果 |
|---|---|
| 空场景 1080p ≥ 100 fps | ✅ **1537 fps 平均 / 108 fps 最低**（RTX 3050 Ti Laptop，vsync off，5 s 采样） |
| exe 在无 Godot 环境可启动 | ✅ `MedScene.exe --headless --quit` 退出码 0，Autoload 正常，无缺资源报错 |
| `git clone` 后可直接打开 | ✅ 仓库已初始化；157 个文件入库、无二进制资产（`.git` 976 KB） |
| 输入映射 | ✅ `interact`(F) / `look_hold`(右键) / `ui_click`(左键) / `debug_reset`(R)，**已持久化到 `project.godot` 且实测可命中** |
| Autoload | ✅ `EventBus`、`Director` 均可访问 |

> 复核命令：`"$GODOT" --headless --path . --script res://dev/tools/verify_m1.gd`
>
> **✅ 2026-10-21 已处置：LFS 规则收敛。**
> `.gitattributes` 只保留「单个几十 MB 起」的资产（`blend fbx obj glb gltf` +
> `exr hdr psd ktx basis`），删掉了 `png jpg jpeg tga wav mp3 ogg ttf otf zip`。
> 删前确认过两件事，所以零迁移成本：历史里**没有任何 LFS 指针**、
> 已跟踪文件里**没有**匹配旧规则的文件。删后实测 `png` / `wav` 正常入库、`glb` 仍被拦。
>
> **遗留（不阻塞 M20）**：本机 git-lfs 3.7.1 已安装，但 filter 与子命令都断在
> `C:/Program Files/Git/cmd/git-lfs` 这个 shell 包装上 —— `git add` 一个 `glb` / `hdr`
> 会报 `fatal: clean filter 'lfs' failed`（显式失败，不会静默入库）。
> 引入这类资产前先 `winget install GitHub.GitLFS`，或按 `docs/ENGINE.md` §6.3 前置 PATH。
> 完整实测记录见 `docs/ENGINE.md` §6（其中「普通 git add 不受影响」的旧结论已被推翻）。
>
> 首版 M1 有两个静默缺陷，已修：① `InputMap.add_action()` 不写回 `ProjectSettings`，
> 输入动作退出进程即丢失；② `InputEventKey.new()` 默认 `device = 16`（非 -1），
> 导致按键匹配失败。详见 `docs/ENGINE.md` §4–5。

---

## M2 验收结果（灰盒阶段）

| 验收项 | 结果 |
|---|---|
| 三区空间成立、无穿墙 | ✅ 窗口 / 台面 / 药柜在 0°、90°、120°、175°、-90° 五个视角均可见 |
| 尺度比例合理 | ✅ 视点 1.20 / 台面 0.78 / 窗口台面 1.00 / 药柜 2.00，以 1 m 立方体与 1.70 m 占位体比对 |
| 12 个坐标锚点 | ✅ 12/12 存在且与 `docs/SPACE.md` §5 一致（容差 5 mm） |
| 锚点视线无遮挡 | ✅ 逐锚点射线检测，0 处被其他设备遮挡 |
| 静态碰撞 | ✅ 34 个 StaticBody3D 与 34 个 CollisionShape3D 一一对应 |
| 灰盒帧率 | ✅ 501 fps 平均 / 472 fps 最低（1080p，vsync off） |
| 药柜 3 个精细格位 | ⚠️ 体块与格位关系成立；材质在 M3 补上（灯带 + 磨砂门），复制感消除属 M11 |

> 复核命令：`"$GODOT" --headless --path . --script res://dev/tools/verify_m2.gd`
> 重新截图：`"$GODOT" --path . res://dev/dev_m2.tscn -- --shot`（输出 `dev/shots/`，已 gitignore）
>
> **未决项**：M4 的偏航限位 ±120° 与药柜位置冲突 —— 正后方格位在限位内看不到，
> 「转身取药」做不出来。需在 M4 开工前决策，详见 `docs/SPACE.md` §6。

**M2 交付物**

| 文件 | 说明 |
|---|---|
| `scenes/main.tscn` | 灰盒场景，177 节点（程序化生成） |
| `dev/tools/build_scene.gd` | 尺寸表 + 几何生成器（M3 起兼管材质与光照），**改动后重跑会覆盖 main.tscn 的人工修改** |
| `dev/dev_m2.tscn` / `.gd` | 验收场景：6 个预设视角、尺度参照物、自动截图、帧率实测 |
| `dev/tools/verify_m2.gd` | 锚点坐标 + 视线遮挡 + 碰撞完整性自动检查 |
| `docs/SPACE.md` | 尺度表、坐标约定、锚点清单、偏航冲突分析 |

---

## M3 验收结果（光照与视觉基调）

| 验收项 | 结果 |
|---|---|
| 场景无死黑区域 | ✅ 环境光 0.30 兜底；格位内部为刻意的深色凹槽（非未照明） |
| 静态几何阴影方向一致 | ✅ 全部来自天花筒灯，方向统一朝下扩散 |
| 患者在窗口前不浮 | ✅ `PatientFill` 补光 + 实时投影；假接触阴影经实测否决（患者脚下不在视野内） |
| 1080p 帧率下降 ≤ 15% | ⚠️ 字面不成立（501→246 fps），但绝对帧时间 4.06 ms 仅占 60 fps 预算的 24%，按意图通过 |

| 配置 | 平均 fps | 帧时间 |
|---|---|---|
| 全开（光照 + Glow + SSAO + DOF） | 246 | 4.06 ms |
| 关 Glow / 关 SSAO / 关 DOF | 282 / 283 / 304 | 3.55 / 3.53 / 3.29 ms |
| 仅光照 | 420 | 2.38 ms |

> 复核命令：`"$GODOT" --headless --path . --script res://dev/tools/verify_m3.gd`（76 项断言）
>
> 该脚本把四条**观感判据**拆成「判据成立的机制」来断言，而不是靠截图目视：
> 无死黑 → 环境光能量区间；阴影方向一致 → 无平行光且全部投影灯朝下；
> 患者不浮 → 胸口落在 `PatientFill` 光锥内 + 环境兜底覆盖；灯带发光 → 自发光峰值超过 Glow 阈值。
> 另含材质明度关系（台面必须比墙面暗）、玻璃无碰撞、113 个静态 BoxMesh 的 UV2 完整性、相机 DOF 参数。
> 帧率不在脚本内测（headless 不渲染），用 `dev_m3.tscn --bench` 或 `verify_m12.gd`。
>
> **偏离设计的一处**：DESIGN 原定 LightmapGI 烘焙，实测 Godot 4.7.2 未把
> `LightmapGI.bake()` 暴露给脚本（只能编辑器手动烘焙），改为全实时灯光 + SSAO。
> 几何已开 UV2，切回烘焙不需要重建。详见 `docs/ART.md` §4.2。

**M3 交付物**

| 文件 | 说明 |
|---|---|
| `docs/ART.md` | 美术路线、色板、材质规范、灯位表、后处理参数、成本拆解 |
| `resources/camera/camera_attributes.tres` | 相机后处理（远景 DOF），M4 直接引用 |
| `dev/dev_m3.tscn` / `.gd` | 光照验收场景：4 视角 + G/D/S 三项后处理 A/B + `--bench` 成本拆解 |
| `dev/tools/verify_m3.gd` | 76 项确定性断言：环境光 / 灯位与朝向 / 患者补光覆盖 / 材质明度 / UV2 / DOF 参数 |
| `dev/tools/build_scene.gd` | 由 `build_m2_graybox.gd` 更名，现在同时负责几何、材质与光照 |

---

## M4 验收结果（第一人称视角与输入层）

| 验收项 | 结果 |
|---|---|
| 相机无法位移 | ✅ 连续 40 次极限转视角后位移 **0.000000 m**；初始位置与 `CameraAnchor` 一致 |
| 俯仰限位 ±60° | ✅ 灌入 10 万像素增量，裁剪到 +60.0° / −60.0° |
| 偏航限位 ±180° | ✅ 裁剪到 +180.0° / −180.0°，可完整转身对正药柜（**⚠️ M15 已取消限位**，见下） |
| 无抖动、无回弹 | ✅ 指数平滑（`1-e^(-12·dt)`），逐帧采样无反向、无越限 |
| 右键环顾 / 松开恢复 | ✅ 模式 光标(0) ↔ 环顾(1)，切换前后视角差 **0.0000°** |
| UI 锁优先于环顾 | ✅ 面板打开时按右键仍保持光标模式 |
| ESC 应急复位 | ✅ 清空 UI 锁并强制回到光标模式（**不退出程序**） |

> 复核命令：`"$GODOT" --headless --path . --script res://dev/tools/verify_m4.gd`
>
> **偏航限位已由 ±120° 改为 ±180°**（M2 实测：药柜三格需 145°/180°/145°，
> ±120° 下正后方格位不可见，M10「转身取药」做不出来）。详见 `docs/SPACE.md` §6。
>
> **⚠️ 2026-10-21 更正：±180° 的限位在 M15 已被取消。** 第二轮需求 §6 要求
> 「360° 连续旋转、任意方向可达，无需反向绕行」，±180° 恰好卡在「差一点就能直接转过去」
> 的边界上，观众会看到画面在正后方停住。现在偏航**不裁剪**，
> `get_view_state()` 同时给 `yaw_raw_deg`（不取模，可到 720°）与 `yaw_deg`（折回 ±180，HUD 用）。
> 本表 M4 一行的「±180°」是当时的验收记录，保留原文；当前行为以 `verify_m21` ② 为准。

**M4 交付物**

| 文件 | 说明 |
|---|---|
| `scripts/camera/camera_rig.gd` | Yaw→Pitch→Camera 两层节点，**偏航无限制（M15 起）/ 俯仰 ±60°**，指数平滑 |
| `scenes/camera_rig.tscn` | 相机子场景，已由 `main.tscn` 实例化（位置对齐 `CameraAnchor`） |
| `scripts/autoload/input_router.gd` | 鼠标模式状态机 + UI 锁计数；M5 的 F 键分发将接在这里 |
| `dev/dev_m4.tscn` / `.gd` | 6 个预设视角（含两个俯仰极限），用真实 CameraRig |
| `dev/tools/verify_m4.gd` | 位置锁定 / 限位裁剪 / 平滑无回弹 / 模式切换无跳变 的确定性断言 |

---

## M5 验收结果（通用交互框架）

| 验收项 | 结果 |
|---|---|
| 对准物件 → 出现提示；移开 → 提示消失 | ✅ 文案「按 F · 取药 A」，转身 180° 后 `prompt_hide` |
| 按 F → 执行回调、状态切换 | ✅ 回调执行 1 次（0 → 1） |
| 不在当前步骤的物件按 F 只出 toast | ✅ 仍可对准、`is_available()=false`、状态不变 |
| 2 m 外的小物件仍能稳定对准 | ✅ 模型 3 cm / 代理 24 cm / 2.55 m，**偏 2° 仍命中** |
| 超出距离上限无响应 | ✅ 4.55 m > 3.0 m 上限 |
| 连按 F 不重复触发 | ✅ 同一帧两次按 F 只执行一次 |

> 复核命令：`"$GODOT" --headless --path . --script res://dev/tools/verify_m5.gd`（16 项断言）
>
> 契约与实现细节见 `docs/INTERACTION.md`。三处实施修正已记录：**射线只查第 3 层**（避免台面/玻璃挡住代理体）、
> **只有执行成功才占用防重入窗口**（否则按错一次会吞掉紧接着的正确操作）、
> **验收脚本改用鸭子类型**（`--script` 下 autoload 全局标识符不可用，类型注解会级联拉入依赖脚本一起编译）。

**M5 交付物**

| 文件 | 说明 |
|---|---|
| `scripts/interaction/interactable.gd` | 交互契约基类（Area3D）：id / 提示 / 步骤门禁 / 回调 / 自发光脉冲 |
| `scripts/interaction/interactor.gd` | 中心射线（只查第 3 层）+ 距离上限 + 防重入 + F 分发消费 |
| `scripts/autoload/input_router.gd` | 新增 F 键分发：UI 锁定时不转发，其余情况发 `interact_requested` |
| `ui/interaction_prompt.tscn` / `.gd` | 准星 + 操作提示 + toast，只订阅 EventBus（M6 可整体替换视觉） |
| `scenes/interactor.tscn` | Interactor 子场景，已由 `main.tscn` 实例化 |
| `dev/dev_m5.tscn` / `.gd` | 5 个测试物件（含 3 cm 小物件与 4.55 m 超距物件） |
| `dev/tools/verify_m5.gd` | 16 项确定性断言 |
| `docs/INTERACTION.md` | 交互契约、门禁规则、高亮取舍、验收数据、三个坑 |

---

## M6 验收结果（UI 与信息展示系统）

| 验收项 | 结果 |
|---|---|
| 用 mock 数据完整演示：清单从 0 勾到 3 | ✅ 3 条真实药名 + 规格 |
| 勾选有过渡动画 | ✅ scale 0.55 → 1.0（`TRANS_BACK`，0.22 s），行切换为已勾选样式 |
| 药品信息面板可开可关 | ✅ 名称 + 规格 + 「仅显示名称与规格」 |
| 面板打开时鼠标可点击、关闭后恢复环顾 | ✅ 打开持 UI 锁、关闭释放，计数归零 |
| 文案仅含名称与规格 | ✅ 47 项断言含一条文案红线（适应症/用法用量/禁忌/不良反应/剂量） |
| 显示器内容随流程刷新 | ✅ SubViewport 768×416 → 3D 面片，8 态由 `step_changed` 驱动（M28） |

> 复核命令：`"$GODOT" --headless --path . --script res://dev/tools/verify_m6.gd`（47 项断言）
>
> 方案与取舍见 `docs/UI.md`。三处实施要点：**显示器材质必须 UNSHADED**（否则被房间灯光压暗成灰板）、
> **`render_target_update_mode = 4` 才是 `UPDATE_ALWAYS`**（写 3 不报错但不刷新）、
> **点击清单行不改勾选态**（打勾是 M10 的业务结果，否则门禁形同虚设）。

**M6 交付物**

| 文件 | 说明 |
|---|---|
| `dev/tools/build_theme.gd` | 主题生成器（色板 / 字号层级 / 面板与按钮样式） |
| `resources/theme/medscene_theme.tres` | 生成产物，已挂为工程默认主题 |
| `ui/hud.tscn` / `.gd` | 准星、步骤条、提示、toast、工具栏；取代 M5 的 `interaction_prompt` |
| `ui/checklist_panel.tscn` / `.gd` | 处方清单：条目渲染、勾选动画、UI 锁 |
| `ui/drug_info_panel.tscn` / `.gd` | 药品信息（仅名称与规格） |
| `ui/monitor_screen.tscn` / `.gd` | 显示器 SubViewport 内容，三态切换 |
| `scenes/monitor_display.tscn` / `.gd` | QuadMesh + SubViewport，UNSHADED 材质 |
| `dev/dev_m6.tscn` / `.gd` | 验收场景：mock 处方 + 5 张截图 |
| `dev/tools/verify_m6.gd` | 47 项确定性断言 |
| `docs/UI.md` | 主题映射、HUD 结构、数据契约、显示器方案、验收数据 |

---

## M7 验收结果（数据与内容定义）

| 验收项 | 结果 |
|---|---|
| 在检查器里改药名，场景内文案随之变化，无需改代码 | ✅ 复制资源改 `name` 字段后，清单出现新名称、旧名称消失、条目数不变 |
| 药品数量与药柜精细格位数量一致 | ✅ 3 种药品 ↔ 3 个 `CabinetSlot` 锚点，逐条对应 |
| 只录入名称与规格 | ✅ 名称/规格无禁用词，且资源里**不存在**适应症类字段 |

> 复核命令：`"$GODOT" --headless --path . --script res://dev/tools/verify_m7.gd`（31 项断言）
>
> 设计说明见 `docs/DATA.md`。两个关键决定：**数据层不设适应症字段**（数据里没有，界面不可能漏）、
> **`cabinet_slot` 默认取 0 而非 1**（`ResourceSaver` 会省略等于默认值的字段，默认 1 会让槽位 1 静默丢失）。

**M7 交付物**

| 文件 | 说明 |
|---|---|
| `resources/data/drug.gd` | `Drug`：name / spec / cabinet_slot / model_scene + `to_item()` |
| `resources/data/prescription.gd` | `Prescription`：patient_id / drugs + `to_items()` / `cabinet_slots()` |
| `resources/data/drug_*.tres` | 阿莫西林胶囊、布洛芬缓释胶囊、奥美拉唑肠溶胶囊 |
| `resources/data/rx_demo.tres` | 演示处方 P-20261020-01，引用上述 3 种药品 |
| `dev/tools/build_data.gd` | 数据生成器（`Array[Drug]` 序列化格式手写易错） |
| `dev/tools/verify_m7.gd` | 31 项断言 |
| `docs/DATA.md` | 数据契约、数据流、录入内容、生成器注意事项 |

---

## M8 验收结果（流程导演）

| 验收项 | 结果 |
|---|---|
| 用占位逻辑按 F 顺序推进 8 步并回到第 1 步 | ✅ 两轮各 8 步逐条断言，第 8 步后经 `loop_delay` 回到 1/8 待机 |
| 任意时刻 `reset()` 后四项状态还原 | ✅ 药盒 3/3 回柜、清单 0/0、患者移除、屏幕回「等待患者」 |
| 第二轮与第一轮完全一致 | ✅ 8 字段快照逐项相等（步骤/清单/勾选/患者可见性/患者坐标/在柜药盒/屏幕/待机标志） |
| 循环间隔中复位不产生「幽灵推进」 | ✅ 复位后等 2 倍间隔时长，仍停在待机 |
| 连按 F 不重复推进 | ✅ 同一帧两次 F 只取走一盒 |

> 复核命令：`"$GODOT" --headless --path . --script res://dev/tools/verify_m8.gd`（66 项断言）
>
> 设计说明见 `docs/FLOW.md`。两个关键决定：**「回到第 1 步」= 回到 `IDLE`**
> （步骤条 1/8 就是待机；只有回到待机，第二轮起点才和第一轮一致）、
> **清理绑在「进入待机」上而不是「交付完成」上**（让复位与正常循环共用一条代码路径）。
> 另有一处框架修正：`Interactor.refresh()` 在目标未变时会跳过提示重播，占位物件换了动作文案后 HUD 不更新，已补。

**M8 交付物**

| 文件 | 说明 |
|---|---|
| `scripts/autoload/director.gd` | 8 步 `FLOW` 迁移表、`request()` 裁决、enter/exit 钩子、`reset()`、延迟循环、幽灵推进防护 |
| `scripts/autoload/event_bus.gd` | 新增 `round_reset` 信号（本轮状态清理的唯一广播点） |
| `ui/hud.gd` | 改为订阅 `prescription_updated` 渲染清单，处方只留一条数据通道 |
| `ui/checklist_panel.gd` / `ui/monitor_screen.gd` | 订阅 `round_reset` 清空本轮状态 |
| `scripts/interaction/interactor.gd` | `refresh()` 补提示重播 |
| `dev/dev_m8.tscn` / `.gd` | 验收场景：跟随相机的占位交互物 + 占位患者 + 3 个占位药盒 |
| `dev/tools/verify_m8.gd` | 66 项确定性断言，走真实 F 链路 |
| `docs/FLOW.md` | 迁移表、动作契约、复位语义、循环决策、三个坑 |

> `dev_m6.gd` 里「直接写 `current_step`」的临时实现已按计划删除，改用 `Director.jump_to()`。

---

## M9 验收结果（角色演出与循环）

| 验收项 | 结果 |
|---|---|
| 沿固定世界路径滑入至窗口前，无骨骼动画、无姿势变化 | ✅ 起点/终点/中途点均在 `PatientEntry→PatientStop` 线段上（容差 1 mm）；子树内无 `Skeleton3D` / `AnimationPlayer` |
| 停留期间完全静止 | ✅ 停留 0.3 s 后位置与朝向均未变 |
| 滑出后模型与碰撞被正确移除 | ✅ 演员节点释放、场景内实例数 0、stage 引用清空 |
| 连续 3 轮不出现模型叠加 | ✅ 逐帧记录峰值实例数 ≤ 1（不是「每轮结束看一眼」） |
| 边缘引导 | ✅ 正对窗口不出提示；转身后提示亮起且指向左侧，HUD 文案 `◀ 患者在此`；复位即熄灭 |

> 复核命令：`"$GODOT" --headless --path . --script res://dev/tools/verify_m9.gd`（43 项断言）
>
> 方案与取舍见 `docs/PATIENT.md`。三个关键决定：**不建面部**（1 m 距离下一张粗糙的脸比一张没有的脸更容易被审视）、
> **路径是世界空间**（相机可自由环顾，屏幕边缘在那一刻没有意义）、
> **滑出从 `step_leaving` 开始**（交付到待机之间的 `loop_delay` 正是留给患者走出去的）。
> 另有兜底：`round_reset` 无条件清场，保证「不叠加」不依赖 `loop_delay` 与 `slide_out_time` 的大小关系。

**M9 交付物**

| 文件 | 说明 |
|---|---|
| `scripts/actor/patient_actor.gd` | 程序化低多边形人形（无面部）、3 个变体、滑入/滑出 Tween、碰撞体 |
| `scripts/actor/patient_stage.gd` | 生命周期（步骤信号驱动）、变体轮换、生成守卫、投影式边缘引导 |
| `scenes/patient_actor.tscn` / `patient_stage.tscn` | 已由 `main.tscn` 实例化（`PatientStage` 节点） |
| `scripts/autoload/event_bus.gd` | 新增 `step_leaving`、`patient_offscreen_changed` |
| `scripts/autoload/director.gd` | `_advance_to` 广播 `step_leaving`（早于 `loop_delay`） |
| `ui/hud.tscn` / `hud.gd` | 左/右边缘引导标签，随信号淡入淡出 |
| `dev/dev_m9.tscn` / `.gd` | 验收场景：变体、离场、转视角看引导、5 张截图 |
| `dev/tools/verify_m9.gd` | 43 项确定性断言 |
| `docs/PATIENT.md` | 选型理由、路径与朝向、生命周期、引导判定、四个坑 |

> `dev_m8.gd` 里的占位患者已删除 —— 两个患者实现会立刻开始漂移，M8 的「患者到位推进流程」改为在真实 `PatientStage` 上验。

---

## M10 验收结果（业务动作）

| 验收项 | 结果 |
|---|---|
| 从叫号开始完整走完 8 步并自动循环 | ✅ 逐条断言 8 步，交付后经 `loop_delay` 回待机；清单清空、药盒回柜、患者移除 |
| 清单随取药逐项打勾且顺序正确 | ✅ 故意先取第 2 盒 → 第 2 行打勾、第 1 行未勾；勾满 3 项由 Director 自动推进 |
| 连按 F 不重复触发同一步骤 | ✅ 同帧两次 F 只取走一盒（三层守卫：0.3 s 输入窗口 / 步骤门禁 / 药盒自锁） |
| 每一步都等待玩家操作，无自动超时推进 | ✅ 取药步静置 0.5 s，步骤与勾选数均不变 |

> 复核命令：`"$GODOT" --headless --path . --script res://dev/tools/verify_m10.gd`（44 项断言）
>
> 方案与取舍见 `docs/ACTION.md`。三个关键决定：**一个代理持「步骤 → 动作」表**（扫描仪一物两步，挂两个碰撞体会让射线命中不可用的那个）、
> **高亮作用在设备材质上**（代理体不可见，让它自己发光等于没有反馈）、
> **清单被动展开**（占 UI 锁就转不了身，而取药要转身面向药柜）。
> 另有两处修正：`move_to()` 必须先杀掉在飞的补间（否则药盒飞到扫描区又被拽回暂存区）；
> `verify_m2` 的碰撞断言收窄到「挂在 StaticBody3D 下的形状」（Area3D 交互体不算静态碰撞）。

**M10 交付物**

| 文件 | 说明 |
|---|---|
| `scripts/business/station.gd` | 工位控制器：5 个交互代理、药盒生成、设备反馈、药品飞行、清单联动 |
| `scripts/business/step_proxy.gd` | 步骤代理：`{步骤 → 动作}` 表 + 设备材质高亮 |
| `scripts/business/drug_box.gd` | 药盒（Interactable 子类）：程序化方块、色条、药名、弧线飞行、取走后退出交互 |
| `scripts/business/drug_flight.gd` | `Curve3D` 弧线飞行 |
| `scenes/station.tscn` | 已由 `main.tscn` 实例化（`Station` 节点），`build_scene.gd` 同步 |
| `scripts/autoload/event_bus.gd` | 新增 `panel_requested`（流程驱动面板开关） |
| `scripts/interaction/interactor.gd` | 提示文案实时跟随（步骤变了、目标没变也要重播）；防重入窗口 0.15 → 0.3 s |
| `ui/checklist_panel.gd` / `hud.gd` | 被动展开（不占 UI 锁）、`is_checked()` 读接口 |
| `dev/dev_m10.tscn` / `.gd` | 验收场景：F 执行、G 自动演示、6 张截图 |
| `dev/tools/verify_m10.gd` | 44 项确定性断言，全程走真实 F 链路 |
| `docs/ACTION.md` | 动作表、代理设计、药盒与飞行、防重入三层、四个坑 |

> `dev_m8.gd` 里的占位药盒已删除，改调真实药盒的 `execute()`；M8 只保留「跟随相机的 FlowProxy」这一个替身。

---

## M11 验收结果（视觉打磨与节奏）

| 验收项 | 结果 |
|---|---|
| 患者面部在 1 m 距离下不被审视出问题 | ✅ 三层保障：2.84 m 站位 + 无面部几何（机器判据）+ 景深 0.09（患者落在过渡带 51%）；交互物 1.10–1.48 m 零虚化 |
| 药柜近看不露复制痕迹 | ✅ 12 块门板（9 格含 3 组对开）、玻璃三档明度、每块都有把手、3 个标签牌、无半开门 |
| 交互反馈强化（无音效） | ✅ 取药/落位/交付三处扩散环 + 药盒弹跳 1.11 + 清单行提亮 1.22（**音效已由 M20 补上**） |
| 单轮流程时长落在 4.5–5.5 min | ✅ 自动动画 7.55 s + 讲解停留表 → 4 min 50 s（表在 `docs/POLISH.md` §5.3） |

> 复核命令：`"$GODOT" --headless --path . --script res://dev/tools/verify_m11.gd`（59 项断言）
>
> 方案与数值推导见 `docs/POLISH.md`。三个关键决定：**景深 amount 从 0.14 降到 0.09**
> （拉大只会用背景可读性换面部不可读性）、**放弃半开门**（无柜内细节时读作「门掉了」）、
> **走廊先压暗再补光**（第一版只补光，窗口变成一块发光灯箱）。
> 另有两处结构性修正：台面密度与窗口外纵深原本挂在 `docs/ART.md` §7 的遗留项，
> 因与景深方案是同一件事，一并放进 M11。

**M11 交付物**

| 文件 | 说明 |
|---|---|
| `dev/tools/build_scene.gd` | 新增 `_build_backdrop`（走廊纵深 10 件）、`_build_cabinet_doors`（12 块差异门）、`_build_desk_props`（16 件道具）、`_build_corridor_light` |
| `resources/camera/camera_attributes.tres` | 景深 3.20 / 1.10 / 0.09（M29 修订，含距离推导与改值理由） |
| `scripts/fx/pulse_ring.gd` | 一次性扩散环：UNSHADED 自发光、可指定朝向、生命周期自管 |
| `scripts/business/station.gd` | 三处打环 + `pulse_count()`；时长 0.55/0.40/0.70/0.50 |
| `scripts/business/drug_box.gd` | 离柜放大回弹 |
| `scripts/actor/patient_actor.gd` | 衣着件（领/襟/翻领/口袋/袖口）、头发补全、围巾、肤色压暗 |
| `scripts/actor/patient_stage.gd` | 滑入 1.8 s / 滑出 1.5 s |
| `scripts/autoload/director.gd` | `loop_delay` 3.0（硬约束：必须 > 滑出时长） |
| `ui/checklist_panel.gd` | 勾选时整行提亮 |
| `dev/dev_m11.tscn` / `.gd` | 验收场景：V 景深对比、1/2/3 变体、A/D 转向、7 张截图 |
| `dev/tools/verify_m11.gd` | 59 项断言（观感项全部换成可量化替代判据） |
| `docs/POLISH.md` | 景深推导、门的三层结构、反馈设计、节奏表、五个坑 |

---

## M12 验收结果（性能、导出与彩排）

| 验收项 | 结果 |
|---|---|
| 目标机器 1080p 稳定 60 fps | ✅ 全开 202–240 fps；最重状态 4.94 ms（60 fps 预算的 30%）；draw call 峰值 133（预算 300） |
| exe 在无开发环境的机器上首次运行无缺资源 | ✅ 104 MB 单文件（PCK 已嵌入），headless 冷启动无报错；关键运行资源全部在包内，dev/ 未混入 |
| 连续完整演示 3 遍无卡死、无状态错乱 | ✅ 三轮 8 步全达，结束快照逐字段一致（步骤/药盒/清单/患者/扩散环） |
| 三档降级可切换且可还原 | ✅ F1/F2/F3；关景深 −0.74 ms（17%）、低配 −1.91 ms（45%）；切回全开与初始状态完全一致 |

> 复核命令：
> ```bash
> GODOT="E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64_console.exe"
> RENDER="E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64.exe"
> "$RENDER" --path . res://dev/dev_m12.tscn -- --bench    # 四状态帧时间
> "$RENDER" --path . res://dev/dev_m12.tscn -- --tiers    # 三档收益
> "$GODOT"  --headless --path . --script res://dev/tools/verify_m12.gd   # 42 项断言
> ```
>
> 数据与决策树见 `docs/PERF.md`，讲稿见 `docs/DEMO_SCRIPT.md`。
> 三个关键发现：**降级降的是像素成本不是几何成本**（draw call 103→105）、
> **R 键从 M1 起就没有消费方**（M12 补上，演示现场必需）、
> **导出的 exe 跑不了 dev 场景**（官方模板关了 path override，包完整性改用搜 PCK 路径表）。

**M12 交付物**

| 文件 | 说明 |
|---|---|
| `scripts/autoload/quality.gd` | 三档画质（全开 / 关景深 / 低配），F1–F3 切换，只改开关不改数值，可原样还原 |
| `dev/dev_m12.tscn` / `.gd` | `--bench` 四状态采样、`--tiers` 档位收益、`--rehearse` 三轮彩排、`--shot` 档位对比 |
| `dev/tools/verify_m12.gd` | 42 项断言：资源预算、降级可还原、包完整性（PCK 路径表）、三轮快照一致、R 键复位 |
| `scripts/autoload/event_bus.gd` | 新增 `reset_requested`（R 键 → Director.reset） |
| `scripts/autoload/input_router.gd` / `director.gd` | R 键接线（此前只有输入映射、没有消费方） |
| `export_presets.cfg` | `exclude_filter="dev/*"`：验收场景与截图不进交付包 |
| `docs/PERF.md` | 四状态帧时间、三档收益、预算对照、现场决策树、局限 |
| `docs/DEMO_SCRIPT.md` | 一页纸讲稿：时间轴、台词、三句预案、按键备忘、翻车处理 |
| `build/windows/MedScene.exe` | 104 MB 单文件交付物（已 gitignore） |

---

## 第二轮（M13–M19）

第二轮在 8 步主流程不动的前提下，补「科普层」与「手感层」。
逐模块的设计与坑写在各自文档里，这里只留索引与断言数。

| 模块 | 内容 | 断言 | 文档 |
|---|---|---|---|
| M13 | 科普内容与规则数据（`MedicationCounsel` / `ReviewRuleSet` / 6 条交代 / 3 条规则） | 58 | `docs/CONTENT.md` |
| M14 | 流程扩展：交付步的「告知用药」原地动作 + 复盘阶段门控 | 60 | `docs/FLOW.md` §11 |
| M15 | 视角与交互手感：360° 无裁剪、环形吸附、`Label3D` 名称标签 | 31 | `docs/INTERACTION.md` §11 |
| M16 | 步骤指引：3D 悬浮标记 + HUD 边缘箭头 + 优先级裁决 | 107 | `docs/GUIDE.md` |
| M17 | 患者身份可见：叫号面板 SubViewport 两态 | 40 | `docs/IDENTITY.md` |
| M18 | 形似药与静态标识（背景证据，不制造错误分支） | 25 | `docs/EVIDENCE.md` |
| M19 | 科普 UI：用药交代面板 + 本轮复盘页 | 84 | `docs/REVIEW.md` |
| M20 | 音效：4 个步骤级提示音 + `AudioCue` + F4 静音 | 69 | `docs/AUDIO.md` |
| M21 | 集成验收：需求 §11 十条 + 三轮彩排 + 讲稿 v2 | 59 | `docs/ACCEPTANCE.md` |

> 回归命令（**M1–M32 共 32 个脚本、1558 项断言**；用并行运行器约 76 s，串行约 5.5 min）：
> ```bash
> python dev/tools/verify_all.py          # 全部，8 并发，逐条出进度，单脚本 120 s 超时
> python dev/tools/verify_all.py 8 10 22  # 只跑指定模块
> ```
> 旧的串行写法（保留作参照）：
> ```bash
> GODOT="E:/Code/GoDot/Engine/Godot_v4.7.2-stable_win64_console.exe"
> for m in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21; do
>   "$GODOT" --headless --path . --script res://dev/tools/verify_m$m.gd
> done
> ```

---

## M19 验收结果（科普 UI）

| 验收项 | 结果 |
|---|---|
| 交代面板条数与数据一致、按药分组 | ✅ 3 组 / 6 条；逐组比对药名、规格、每条交代点与 `.tres` **逐字一致** |
| 打开持 UI 锁、环顾被禁、关闭恢复 | ✅ 锁计数 1 → 0，`mode` 全程 `CURSOR`；F / ESC / 按钮三路都能关 |
| 复盘页漏项 + 2 条灰色 + 合规时「本轮全部合规」 | ✅ 跳过告知 → 1 条漏项（`counsel_missing`）+ 2 条灰色；完成告知 → 合规横幅 |
| 灰色条目不进入失误计数 | ✅ `evaluate()` 只遍历 `ASSESSABLE`，漏项数恒为 1（结构保证，非 UI 自觉） |
| 复盘页静置 5 s 不自动关闭 | ✅ 静置 5 s 后仍在 `REVIEW`，`phase` 未变 |
| 文案与 `docs/CONTENT.md` 逐条一致 | ✅ 6 个交代编号全部可查；无剂量频次；无评分类措辞 |

> 复核命令：`"$GODOT" --headless --path . --script res://dev/tools/verify_m19.gd`（84 项断言）
> 截图：`"$RENDER" --path . res://dev/dev_m19.tscn -- --shot`（输出 `dev/shots/m19_*.png`）
>
> 三处落地时的判断：**停留门控（1.5 s）放在面板里而不是 Director**
> （Director 只记事实，不认识 UI；反过来会让 M14 的 60 项断言全要重写）、
> **复盘页做成全屏背板**（顺手盖住 M15 遗留的名称标签，省掉一条跨模块清高亮的调用）、
> **`verify_m6` 的红线改为全树扫描 + 排除两棵子树**（按 `docs/CONTENT.md` §10，
> 而不是方案原话「收窄到清单与药品信息」—— 收窄会放过步骤条/toast/显示器）。
>
> **挖出一个 M14 遗留缺陷**：`reset()` 不重建 `RoundRecord`，于是「复位后跳过告知」
> 仍被判合规。已修（`_cleanup_round()` 里换新记录），`verify_m19` 有断言盯着。

**M19 交付物**

| 文件 | 说明 |
|---|---|
| `ui/counsel_panel.tscn` / `.gd` | 交代面板：按药分组、出处小字、1.5 s 停留门控、三路关闭 |
| `ui/review_panel.tscn` / `.gd` | 复盘页：全屏背板 + 居中卡片，漏项 / 合规 / 灰色三态 |
| `ui/hud.tscn` / `hud.gd` | 挂载两个面板；`_on_review_requested()` 做互斥兜底；新增 `get_counsel()` / `get_review()` |
| `scripts/autoload/director.gd` | 新增 `REVIEW_RULES_PATH` / `review_rules`；`_cleanup_round()` 换新本轮记录 |
| `dev/dev_m19.tscn` / `.gd` | 验收场景：1–8 切步、K 交代、L 跳过告知、M 完成告知、`--shot` 4 张 |
| `dev/tools/verify_m19.gd` | 84 项断言，全程走真实 `request()` 链路 |
| `dev/tools/verify_m6.gd` | 红线改为全树扫描 + `REDLINE_EXEMPT` 排除两棵子树（+2 项断言） |
| `docs/REVIEW.md` | 面板设计、门控归属、互斥、红线豁免理由、四个坑 |

---

## M20 验收结果（音效）

| 验收项 | 结果 |
|---|---|
| 4 个音效在对应步骤各触发一次 | ✅ call / beep×2 / place / deliver 逐条走真实信号链路验证；`idle` 切换不响 |
| 复盘阶段零触发 | ✅ 直接 emit 四条信号（绕过 Phase 闸）仍全不响；`play()` 也返回 false |
| 无 BGM、无人声 | ✅ 全场景 4 个 `AudioStreamPlayer`、0 个 3D、无循环、音源全在 `audio/sfx/` 白名单内 |
| 静音开关生效且不影响流程 | ✅ F4 切换总线 mute + 标志位；静音时 `request(call)` 仍被接受 |
| 导出包内含音频资源 | ✅ 四个 wav + `audio_cue.gd` + `default_bus_layout.tres` 均在 PCK 路径表内 |

> 复核命令：`"$GODOT" --headless --path . --script res://dev/tools/verify_m20.gd`（69 项断言）
> 重新生成素材：`python dev/tools/build_sfx.py`
> 人工试听：`"$RENDER" --path . res://dev/dev_m20.tscn`（K/L/M/N 逐个触发，F4 静音）
>
> 三处落地判断：**音效改为程序化合成**（方案原写 CC0 筛选；合成能精确满足时长/峰值/低频三条硬指标，
> 且零许可证负担、零网络依赖）、**音量只由素材峰值决定**（总线与播放器都是 0 dB，
> 避免「调音量有两个地方可改」）、**复盘阶段在 `AudioCue.play()` 里挡**
> （Phase 闸拦不住直接 emit 信号）。
>
> 一个真坑：**Godot 4.7 默认把 WAV 压成 QOA**（`format == 3`，有损），
> 验收想解析 PCM 峰值会读到无意义字节。四个文件合计 70 KB，压缩毫无收益，
> 已把 `.import` 的 `compress/mode` 改回 `0`（PCM）。

**M20 交付物**

| 文件 | 说明 |
|---|---|
| `dev/tools/build_sfx.py` | 音效生成器：合成 + 高通 + 归一化 + 参数校验表 |
| `audio/sfx/{call,beep,place,deliver}.wav` | 4 个 16-bit PCM 单声道素材（合计 70 KB） |
| `audio/sfx/*.wav.import` | 导入设置（`compress/mode=0`，关掉 QOA 压缩） |
| `scripts/autoload/audio_cue.gd` | 信号 → 音效映射表、F4 静音、复盘静音、计数接口 |
| `default_bus_layout.tres` | Master + SFX 两条总线 |
| `scripts/autoload/event_bus.gd` | 新增 `drug_placed` / `drug_delivered` |
| `scripts/business/station.gd` | 在落位/交付完成的时刻发上述信号 |
| `dev/tools/setup_project_baseline.gd` | 新增 `toggle_mute`(F4) 输入映射 |
| `dev/dev_m20.tscn` / `.gd` | 人工试听场景：K/L/M/N 触发、F4 静音 |
| `dev/tools/verify_m20.gd` | 69 项断言（含素材 PCM 参数回读） |
| `docs/AUDIO.md` | 四个音效的设计理由、接线、总线、三个坑 |
| `assets/ASSETS.md` | 资产登记表（当前无第三方资产） |

---

## M21 验收结果（集成验收与交付）

需求 §11 十条逐条对照见 `docs/ACCEPTANCE.md`，这里只记结论与三处关键发现。

| 验收项 | 结果 |
|---|---|
| 一轮含复盘 ≤ 10 min | ✅ 自动推进仅 7.4 s（占预算 1.2%），其余由讲解人控；讲稿规划 7:20 |
| 360° 连续旋转 | ✅ 540° / 720° / −540° 均不裁剪；`yaw_raw` 与 `yaw_deg` 双值可区分「转满一圈」与「原地不动」 |
| 每步箭头 + 文字指向 | ✅ 8 步逐一检查（含待机步指向叫号面板） |
| 跳过告知 → 漏项 + 正确做法 | ✅ 彩排第 2 轮：1 条漏项，正确做法含三味药名 |
| 完成告知 → 本轮全部合规 | ✅ 彩排第 1/3 轮 |
| 灰色两条始终显示、不计入失误 | ✅ 三轮均 `covered == 2` |
| 复盘页不自动关闭 | ✅ 静置 5 s 仍在 REVIEW |
| 无走动 / 无手部 / 无人声与 BGM | ✅ 转一圈位移 0.000000 m；全场景 4 个 2D 播放器、无循环 |
| 目标药与形似药同屏、身份可见 | ✅ 每对间距 ≤ 0.30 m；叫号面板显示姓名与年龄 |
| 2 个静态标识、非交互 | ✅ 标识子树内无 `Area3D` |
| 性能 ≥ 120 fps（第一轮的 60%） | ✅ 最重状态 **204 fps**（4.90 ms，60 fps 预算的 29%） |

> 复核命令：`"$GODOT" --headless --path . --script res://dev/tools/verify_m21.gd`（59 项断言）
> 彩排场景：`"$RENDER" --path . res://dev/dev_m21.tscn`（G 告知轮 / J 跳过轮 / T 计时）
>
> **三处关键发现**：
> 1. **`screen_content_changed(&"prescription")` 从未被发射** —— M8 接流程时漏了这一行。
>    显示器靠 `prescription_updated` 也能切态，所以画面看起来完全正常；
>    但「态」通道少了一条，M20 的扫描音效就漏了接单那一声。M6 没发现是因为它直接
>    `emit_signal` 验显示器响应，测的是「显示器认得这个 id」，不是「流程真的发了这个 id」。
>    **部件级断言与系统级断言的差别，就在这一行上。**
> 2. **draw call 从 133 涨到 352**，超 M12 自定的 300 预算 17%。涨在「取药步」这一个状态
>    （其余三个 96–101 与第一轮持平）：清单展开 + 6 个药盒标签（M18 改成两行）+ 步骤指引
>    3D 标记 + 两个 SubViewport。帧时间 4.90 ms 仍达标，预算上调至 400，理由见 `docs/PERF.md` §4.2。
> 3. **待机步的指引指向叫号面板**，我最初断言「待机步无目标」是错的 ——
>    屏幕上没有「现在该做什么」时，观众就不知道从哪儿开始。

**M21 交付物**

| 文件 | 说明 |
|---|---|
| `dev/tools/verify_m21.gd` | 59 项系统级断言（需求十条 + 三轮彩排 + 交付包） |
| `dev/dev_m21.tscn` / `.gd` | 彩排场景：G/J 自动走一轮、T 计时、P 截图 |
| `docs/ACCEPTANCE.md` | 验收矩阵：十条逐条对照 + 证据等级 + 已知局限 |
| `docs/DEMO_SCRIPT_V2.md` | 讲稿 v2：9 环节 7:20、跳过告知分支、复盘上限 90 s、F4 静音 |
| `docs/PERF.md` | 新增 §4.2 第二轮复测与预算修订 |
| `scripts/autoload/director.gd` | 补发 `screen_content_changed(&"prescription")` |
| `build/windows/MedScene.exe` | 109 MB 单文件交付物（已 gitignore） |

---

## 交付状态（第二轮，历史）

> 第三轮的验收口径见下一节；本节引用已改指 `docs/ACCEPTANCE_V2.md`（十条矩阵原件）。

第二轮 9 个模块全部完成，需求 §11 十条全部成立。

| 项 | 结论 |
|---|---|
| 交付物 | `build/windows/MedScene.exe`（单文件，无需安装、无需 Godot） |
| 讲稿 | `docs/DEMO_SCRIPT_V2.md`（9 环节 7:20，含跳过告知分支） |
| 验收证据 | 21 个脚本 1057 项断言，见 `docs/ACCEPTANCE_V2.md` §3 |
| 已知局限 | 7 条，逐条给了「被追问时怎么答」，见 `docs/ACCEPTANCE_V2.md` §6 |

**上线前仍需人工确认的三件事**（headless 验不了）：

1. 音效在真实音箱上的响度与音色（dBFS 标定正确 ≠ 不刺耳）；
2. 复盘页 90 字「扫一眼能不能读完」（1080p 投影）；
3. 交付音 360 ms 与「交付完成」那句台词是否重叠。


---

## 第三轮（M22–M33，已完成）

第三轮把「核对」从一句话变成真的流程：10 步改 8 步、身份不符可拦截、纸质清单、六格药柜、
形似药可取、复盘三色。方案 `DESIGN_V3.md` v1.0（含 §7 模块划分复核）。

| 模块 | 内容 | 断言 | 状态 | 文档 |
|---|---|---|---|---|
| M29 | 3D 文字清晰度：字号/折行/距离场/度量工具 | 35 | ✅ 完成 | `docs/TEXT.md` |
| M22 | 流程内核 v3（`accept` 改映射、并发格、守卫） | 58 | ✅ 完成 | `docs/FLOW.md` §12 |
| M23 | 轮次身份与错误判定（姓名池 / 掷点 / 年龄带 / 种子） | 37 | ✅ 完成 | `docs/IDENTITY.md` §M23 |
| M24 | 纸质清单（三态 + SubViewport + 举起占锁） | 75 | ✅ 完成 | `docs/UI.md` §4A |
| M25 | 九盒药柜 + 形似药可取 + 错药放回（双面标签） | 74 | ✅ 完成 | `docs/EVIDENCE.md` §2 |
| M26 | 喇叭：一次点击拦截 + 交付前告知（字幕 + 两条电子音） | 51 | ✅ 完成 | `docs/AUDIO.md` §2 |
| M27 | 扫描打包：三段动画 + 纸袋 + 缺药也能完成 | 35 | ✅ 完成 | `docs/ACTION.md` §5.6 |
| M28 | 显示器 8 态（`step_changed` 驱动）+ 面片贴合 + 右侧墙警示牌 | 58 | ✅ 完成 | `docs/UI.md` §6 |
| M30 | 7 个 gltf 角色接入（偏移/朝向补偿表 + 站立循环 + 身高胶囊） | 83 | ✅ 完成 | `docs/PATIENT.md` §2 |
| M31 | 音效扩展（13 条：脚步 / 纸 / 按键 / 药盒 / 纸袋） | 43 | ✅ 完成 | `docs/AUDIO.md` §2 |
| M32 | 复盘三色化（6 项逐条求值 + 拦截轮降级 + 无灰条目） | 36 | ✅ 完成 | `docs/REVIEW.md` §3 |
| M33 | 集成验收与交付（六轮彩排 + 十五条矩阵 + 性能复测 + 讲稿） | 126 | ✅ 完成 | `docs/ACCEPTANCE.md` |

**M33 改变了四件事**：

1. **新增 `dev/tools/verify_m33.gd`（126 项）**：六轮连续彩排，覆盖正常 ×2、拦截、取错药、
   缺药、收尾。每轮逐项比对复盘三色向量（不是只数红黄绿），并验跨轮结构一致与
   **输入锁累计归零**。`verify_m21` 保留为 V2 十条口径（旋转、标识、时长预算），
   两者并存，全量回归 103 s。
2. **修了一处「两个真相」**：`Director.debug_set_name_mismatch()` 原来只改
   `RoundIdentity.name_match`，不改 `RoundRecord.name_match` —— 强制「相符」的轮次
   守卫放行、复盘却仍报红。M26 只断言了守卫，所以潜伏了 10 个模块才被六轮彩排撞出来。
   现在两个读者一起写。
3. **`dev_m12.gd --bench` 的两个采样状态按 V3 换了**：原来的「取药步 · 清单展开」
   是 V2 的 Tab 面板（M24 起 dev-only），现在测「核对 · 清单举起」；
   「扫描区」原来靠 `jump_to(6)` 摆三盒，而 V3 的 6 号步是并发格（告知），
   继续用旧编号会测到一帧空桌面。另外每次准备后打一行「步 / 纸 / 药盒」，
   摆错画面时数字再好看也是白测。
4. **文档**：`docs/ACCEPTANCE.md` 重写为十五条（V2 十条移入 `ACCEPTANCE_V2.md`）；
   新增 `docs/DEMO_SCRIPT_V3.md`（8 步、三次按 F、四条分支话术）；
   `docs/PERF.md` 补 §4.3 第三轮复测（200–237 fps）。


**M29 改变了三件事，后续模块必须知道**：

1. 药盒从 `0.13×0.07×0.06` 变成 **`0.18×0.13×0.06`**，药名折成两行、规格独立成行；
   **每味药三盒**（真药 + 同名不同规格 + 不同剂型），同格位 0.19 m 等距、真药位置按药错开；
   暂存区间距 0.20 m。
2. 所有 3D 文字走**距离场字形**（`MedFont.system_font(weight, msdf)`，带缓存）。
3. 判据是「正中药名 ≥ 18 px、最外一盒 ≥ 13 px」——**不是「九盒全部 ≥ 18 px」**，
   后者在 0.45 m 格距下几何上不可能（见 `docs/TEXT.md` §5）。

**M24 改变了三件事，后续模块必须知道**：

1. 清单是 **3D 纸**（`Station/RxPaper`），四态：窗台 → 桌面 → 举起 → 收起。
   第 4、5 步要**按三次 F**（取清单 → 举起 → 放下），不是两次。
   旧脚本里直接调 `InputRouter._input()` 的按键对纸无效 —— 举起态的 F 由纸在
   `_input()` 里消费，必须走 `Input.parse_input_event()`（见 `docs/UI.md` §4A.4）。
2. 暂存盘与 `DrugStaging` 锚点右移到 **`x = +0.30`**，桌面正中让给纸；
   新增 `PaperDesk` 锚点（`docs/SPACE.md` §5）。M25 做六格药柜时不要把它们再挪回去。
3. `ChecklistPanel` 只在 `OS.is_debug_build()` 下显示，正式演示版没有右侧清单面板
   （`docs/UI.md` §4）。

**M25 改变了四件事**：

1. **形似药可取**（`DrugDecoy extends DrugBox`）：同一格位三盒都能拿，
   取错不推进、不勾清单、不阻断；暂存区里按 F 是「放回柜台」（`return_drug`，in_place）。
   M18 的「形似药不可交互 / 无碰撞」两条断言已在 `verify_m18` 里逐条反转。
2. **药盒双面印标签**：`DrugBoxVisual` 每盒造两套（`Name/Spec` + `NameBack/SpecBack`）
   与两条同色条。取药后落在暂存区，玩家看到的是背面 —— 单面印就是一块白砖。
3. **事实口径**：`picked_wrong` = 当前手上的错药数（放回减一），`returned` = 累计放回次数；
   复盘红条「取错药」读前者 —— 「取错 → 放回 → 取对」是正确路径，不该变红。
   `drug_name_checked` 由「对准」写入（`set_highlight`），形似药不记。
4. **暂存区固定槽位**（3 列 × 3 行）：取药/放回/再取不会让盒子左右跳。

**M26 改变了四件事**：

1. **窗台多了喇叭**（`Station/SpeakerHit` + 实体几何）：`VERIFY_ID` 点它是 `intercept`，
   `DELIVER` 点它是 `counsel`。`intercept` 的守卫在 Director 里，
   代理通过 `StepProxy._extra_available()` 问同一个接口 —— **相符轮次它不亮、不显示「按 F」、按下被拒**。
2. **拦截也会弹复盘**：原来 `_review_pending` 只在「交付 → 待机」设置，
   拦截路径回待机后不会开复盘。现在两条结束路径都开，且拦截的回待机间隔是
   `INTERCEPT_DELAY = 1.8 s`（患者滑出 1.5 s + 余量），不是 3.0 s。
3. **字幕接口**：`EventBus.subtitle(text, seconds)` + `HUD/Root/Subtitle`（底部居中、带引号）。
   喇叭只出非语义电子音，说了什么由字幕表达；字幕与 toast 是两条通道。
4. **两条新音效**：`counsel`（下行两音，广播）/ `intercept`（高频三连，劝离）。
   判据是过零率比值 ≥ 1.25（实测约 2×）+ 时长差；两条都 ≤ 600 ms。

**M32 改变了三件事**：

1. **复盘从「漏项列表」变成六项三色**：`ReviewRule` 删掉 `kind` / `fact_key`，
   改为 `Verdict` + `evaluate(record)`；规则表 3 条 → 6 条；灰色条目整体取消。
2. **拦截轮只列 2 项**（身份是否相符 / 是否核对姓名）+ 一行「本轮因身份不符提前结束」。
   第 2 项读新增的 `RoundRecord.paper_lifted`（举起过），不是「放下过」。
3. **没有「本轮全部合规」横幅**：全绿时也是六行绿 —— 需求要求逐条列全。

**M31 改变了三件事**：

1. **音效 6 → 13 条**：新增 `step` / `paper_place` / `paper_fly` / `paper_lift` /
   `speaker_click` / `pick` / `pack`。物件音比提示音低一档（−20…−22 dBFS）。
2. **脚步按速度出拍**：`interval = 步幅 0.62 / 速度`，移动中发 `patient_step`，
   一停下立刻清零（不是淡出）。移入、移出都响。
3. **拿对拿错同音是结构保证**：`drug_picked` 信号无参数、回调也无参数，
   想区分也做不到；cue 表里没有任何「取错」专属音效。

**M30 改变了四件事**：

1. **患者不再是程序化人形**：换成 `low_poly_people/scene.gltf` 的 7 个角色，
   整套实例化后只显示选中的 1 个（其余 7 副骨架 + 配件全部隐藏），站立循环 `Take 001`。
2. **新增 `resources/data/patient_models.tres`**：每条 `{id, node_path, offset_x, offset_z,
   yaw_offset, height}`，由 `dev/tools/measure_patient.gd -- --write` 从骨骼量出。
   **第 0 条必须是老年**（下标与 `NamePool.model_bands` 一一对应）。
3. **`facing_deg` 196° → 8°**：gltf 角色正面朝 +Z。角色自带偏航由 `yaw_offset` 抵消。
4. **`PatientStage` 不再自己轮换角色**：模型下标读 `Director.identity.model_index`
   （与姓名独立掷出）；`debug_spawn(i)` 仍可强制指定。

**M28 改变了四件事**：

1. **显示器内容由 `step_changed` 驱动**，不再由 `screen_content_changed` 驱动 ——
   后者只剩「扫描成功」的音效语义（`audio_cue` 消费），只有 3 个值，覆盖不了 8 步。
   `ui/monitor_screen.gd` 是一张 8 行表 + 一个渲染入口，视口 640×360 → **768×416**、正文 36 px。
2. **显示器转正对玩家**：整体绕 Y +34°、右移 0.80 → **0.65**、俯角 −8° → **−3°**。
   面片位置改为运行时按 `MonitorScreen` 的 `BoxMesh` 半深求（+1.5 mm），不再写死 z 偏移。
   「面片歪着 / 浮在外面」的成因是整块屏偏航 40°，不是面片没对齐。
3. **第 7、8 步在屏幕上合并**：交付态正文取第 7 步的三条交代标题、页脚取第 8 步「请取药」——
   第 7 步从来不是 `current`（并发格），严格按 current 渲染会让它的内容没有落点。
4. **右侧墙多一块静态警示牌**（`safety_notice`，1.20×0.54 m，纯装饰、无碰撞）：
   标识数 2 → 3，`verify_m18` 已同步。

**M27 改变了三件事**：

1. **`checkout` 不再「按下即迁移」**：它变成 `PICK` 的 `in_place`，出口是新动作
   `pack_done`（由 Station 在三段动画结束后提交）。`PICK` 的 accept 现在是
   `{pack_done: DELIVER}`，`verify_m10/m11/m12/m21` 的时序断言已相应改。
2. **扫描出库是一个 1.5 s 的三段动作**（飞行 0.40 / 扫描 0.50 / 打包 0.60），
   参数是 `Station.place_time / scan_time / pack_time`，验收压到几十毫秒。
   打包产出纸袋（`Station.bag()`），交付时递出去的是纸袋。
3. **只搬「已取」的盒子**：只取两盒也能扫描交付（系统不数数），
   柜上没拿的那盒留在柜上 —— 它是复盘红条「缺药」的唯一依据。

---

## 第三轮交付状态

第三轮 12 个模块全部完成，需求 `REQUIREMENTS_V3.md` §11 十五条全部成立。

| 项 | 结论 |
|---|---|
| 交付物 | `build/windows/MedScene.exe`（105.6 MiB 单文件，无需安装、无需 Godot） |
| 讲稿 | `docs/DEMO_SCRIPT_V3.md`（8 步、三次按 F、四条分支话术） |
| 验收证据 | **33 个脚本 1684 项断言**，六轮彩排见 `docs/ACCEPTANCE.md` §2 |
| 性能 | 1080p 全开 **200–237 fps**（判据 ≥ 120），见 `docs/PERF.md` §4.3 |
| 已知局限 | 9 条，逐条给了「被追问时怎么答」，见 `docs/ACCEPTANCE.md` §6 |

**上线前仍需人工确认的四件事**（headless 验不了）：

1. 音效在真实音箱上的响度与音色（重点是 `intercept` 高频三连会不会扎耳）；
2. 复盘页六行能不能「扫一眼读完」（1080p 投影，讲解上限 90 s）；
3. 3D 药名在投影上的可读性（18 px 是 1080p 计算值，投影亮度会影响）；
4. 步骤条第 7、8 格「同时亮」的视觉区分度（数据对 ≠ 看得出来）。

**全量回归**：`python dev/tools/verify_all.py` —— 33 脚本、6 并发、**103 s**、逐脚本 120 s 超时。
