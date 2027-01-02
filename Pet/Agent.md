# 若梦兔逐帧动画制作手册

从一张透明原稿做到可以验收的桌宠动作。第一次制作建议先读第 1～5 节，再看[摸头护耳成片](index.html#Touch1/all)和[小池垂钓联播](index.html#scene/Fish/all)。发行包和已有图集的规格见[动画资源清单](README.md)。

## 1. 先分清绘图、切帧和播放

100 个 Q 版互动、陪伴和休闲动画及后续 9 个情景提示使用 **OpenAI 图像生成工具**绘制完整原画，再用 Node.js 脚本切帧、定位、定时和检查。**没有使用 ComfyUI**，复用这套流程无需安装 ComfyUI、下载本地模型或导入节点工作流。相同提示词重画仍可能得到不同结果，复现已验收的图集要保留原稿和定时参数。

| 环节 | 工具 | 交付内容 |
| --- | --- | --- |
| 角色与分镜 | [角色设定集](桌宠-若梦兔角色设定集.png)、[动作库](index.html)、[场景表](scenes.tsv) | 参考图、六行分镜、循环范围和接续姿势 |
| 绘制 | `image_gen.imagegen`，使用有权使用的角色参考图 | 一张透明 6 × 6 PNG，每格是一幅完整原画 |
| 整理与审片 | [PetFrames.cjs](../Scripts/PetFrames.cjs) 和 sharp | 无损 WebP、帧表、三轮 GIF、全帧审片页及验收记录 |
| 登记与运行 | [SyncPetActions.py](../Scripts/SyncPetActions.py)、[PetHost](../Plugins/PetHost/Pet.cpp) | 预览索引、扩展清单、宿主表和分卷 |

`PetFrames.cjs` 是把实作流程整理后的单稿工具。它不会调用生成服务、修复画错的手脚、判断表演是否自然，也不会自动改正式目录。趴读局部图、外设内置动作和双图集动作有独立格式，更新时先查对应的[专用规则](README.md#读图和编号)。

制作[外设动画](README.md#外设动画)时可用 `node Scripts/PetFrames.cjs init MiniDraftA MiniDemo 连按示例 --mini`。仍以 300 像素的 Q 版原画为角色参考。`timing.json` 中的 `mini` 为 `true` 时，输出 80 × 80 画格，按脚底 (40, 76) 对齐，宿主另画跳跃阴影。`scale` 的 `"fit"` 为整稿计算同一个等比缩放值。`dx` 和 `rise` 使用输出画格的像素。仅在左右翻转不会改变动作含义时启用 `mirror`。逐帧验收后，登记到 `Mini/Keys`、`Mini/Mouse` 或 `Mini/Pad` 的帧表及 `Mini/tags.tsv`。每个标签对应一种输入情景。打包时三个源码目录合并为一个外设动画扩展。

## 2. 写一份能画出来的动作单

每个场景先规划 3～4 个不同的完整动作。事件组可以是同一事件的不同回应，剧情组则要有前因后果。**一次只做一个动作，验收合格后再开始下一稿。** 新增前先检索同题材动作，合适的前作可以直接接入。

```text
动作 ID / 中文名 / 场景 ID / 画风
触发时机、用户能看懂的动作意图、被打断时如何退出
首帧姿势、视线、镜头方向、支撑脚、左右手分工
进入时发生什么 → 哪个动作允许反复 → 哪个结果只发生一次
前后遮挡关系、道具接触点、重心路径、发丝与耳朵的跟随
末帧状态、下一段如何接手、要重点放大的画格
```

- **Q 版**沿用若梦兔的大头短身、白粉渐变发尾、红瞳、兔耳、画面右侧的金环与两枚星坠、红蝴蝶结、白披肩和红靴。提前标明画面左右和角色自身左右。转身时标记随角色移动，避免饰品换耳。
- **长身角色**适合奔跑、球类、竞技和战斗。先选同画风参考，单独设计肩胯反向、膝踝弯曲、重心转移和落点。动作拿不准时可看真人运动、影视或游戏中的动作原理，提炼预备、发力、接触、缓冲和恢复。保留原创角色和编排。下方工具的自动取帧与默认提示词面向 Q 版，不能直接拿来确定长身比例。
- **逐帧绘制**要求每张原画都能独立成立。禁止用骨骼、拆件旋转、局部拉伸或插帧代替动作。目标 36 个独立姿势，至少 32 个。停顿、同画重复和往复播放只改变节奏，不能算作新增原画。

### 狩猎和冒险的完整表演

- 一段完整演出应超过 5 秒。24 FPS 下至少 121 个播放帧。新分镜按单稿逐张验收，只有新画的姿势才计入原画数。首尾各只播一遍，不用放慢整段、重复命中或串入无关动作补时。
- 狩猎前后半段交换主动方。先画怪物预备、进攻、落空或受阻，再画猎人利用空隙反击。也可以猎人先试探，怪物闪躲后反扑。两段保持相同猎装、武器、怪物、左右站位和配色。续画用前段末帧，补前奏用后段首帧。检查接触、脚底和耳朵回摆。
- 对战双主体分镜使用 `paired`。行距不均时可用 `rowCuts` 指定五个透明行隙的纵坐标。验收整段后同步 [狩猎分组](hunt-groups.tsv)，同武器招式按适合接播的顺序排列。

### 小池垂钓的四段衔接

| 片段 | 这一段要让人看懂什么 | 下一段的接点 |
| --- | --- | --- |
| [Fish1](index.html#Fish1/all) 抛竿入水 | 竿尖带线抛出，浮漂落水，水波缩小 | 坐好，靴子朝前，浮漂在画面右侧 |
| [Fish2](index.html#Fish2/all) 看漂等鱼 | 等得打哈欠，空手捂嘴，另一手保持握竿。只有打盹、轻点头可以循环 | 浮漂下沉，耳朵竖起，双手握紧，竿身受力变弯 |
| [Fish3](index.html#Fish3/all) 鱼儿上钩 | 先后仰拉紧线，再把鱼提出水面，双脚抵住重心 | 鱼离开水面，手和鱼的距离稳定 |
| [Fish4](index.html#Fish4/all) 放回水里 | 托稳鱼再松手，视线跟着鱼入水 | 动作收住，自然返回待机 |

每段只提供本段分镜。以第二段为例，六行依次画「盯漂 → 哈欠 → 低头 → 轻点头 → 被鱼线拉醒 → 双手抵住」。相邻画格要交代竿柄从单手到双手的过程。漂沉、提竿、放鱼不要放进循环。

## 3. 准备一稿

以下命令均在仓库根目录执行。已验证 Node.js 24 和 sharp 0.35.6。安装命令只需运行一次。后续登记清单需要 Python 3。

```powershell
npm install --prefix ./Test/tools/PetFrames --cache ./Cache/npm --no-audit --no-fund --no-save --package-lock=false sharp@0.35.6
node Scripts/PetFrames.cjs init Tap01a TapDemo 轻拍耳朵
```

`init` 参数依次是稿号、动作 ID、中文名和可选的前作 ID。稿号标识一次尝试，例如同一动作重画改成 `Tap01b`，保留 `TapDemo`。动作 ID 用 1～64 个英文字母、数字、下划线或连字符，在所有主题中唯一，大小写不区分。示例 ID 仅供试做。

| 稿件文件 | 操作 |
| --- | --- |
| `Test/reference/PetFrames/Tap01a/reference.png` | 默认取 `Touch1` 首帧。传入前作则取已登记 Q 版动作最后一个有效画格，跳过图集尾部补白 |
| `prompt.txt` | 替换动作意图、镜头、道具和六行分镜。保留实际发给绘图工具的版本 |
| `timing.json` | 存放动作 ID、名字、参考帧、尺寸、位置及三段时序。首稿是摸头示例，先看新原画再调整 |
| `sheet.png` | 将绘图工具返回的透明原稿保存在相同目录。不要使用带棋盘格的预览截图 |

续篇可用 `node Scripts/PetFrames.cjs init Pond02a PondWait 等鱼上钩 Fish1`。如果前作还未登记，先从已验收图集提取最后一个有效画格作为参考，再核对朝向和接触点。手工换图时在稿件中写清来源。

## 4. 画出 36 个连续姿势

先查看 `reference.png`。调用图像生成工具时把完整提示词作为 `prompt`，`referenced_image_paths` 指向已核对的角色参考图，`transparent_background` 设为 `true`。每行按时间顺序画六格，镜头、角色比例和光源保持一致。带道具时写清道具数量、哪只手接触哪一面、线绳两端和前后关系，同步删掉冲突的限制。

下方是实际使用的「摸头护耳」分镜。`init` 从这里读取模板，请保留标记和紧随其后的文本块。

<!-- pet-prompt -->
```text
Use case: identity-preserve. Art for the supplied original RMT rabbit desktop companion Ruomengtu. Image 1 is the exact character model. Produce ONE SQUARE frame animation atlas, 6 COLUMNS x 6 ROWS equal evenly spaced square cells, 36 consecutive unique drawings of ONE action. True transparent RGBA background. Keep every character whole from both ear tips to both boots, generous clear gutter between all sprites, one isolated full body centered per cell, all the same scale and camera. NO grid lines, dividers, labels, text, scenery, shadow, effects or loose elements. Fine warm rose outline, high quality luminous cel shaded pastel anime chibi art. Precisely follow reference, very short two-head chibi, broad head, tiny torso, large expressive red gem eyes with burgundy lashes, white wavy flowing long hair with blush ends and curled ahoge, two upright long white rabbit ears pink inner, one gold hoop with two yellow star charms on the ear at viewer RIGHT. Fluffy scalloped white cape with tiny gold stars, cherry-red ribbon bow at chest, double pleated white and pink skirt, russet red ankle boots with fluffy white cuffs and gold bows. Two peach hands, tiny rounded thumbs with softly grouped fingers; hands clearly in FRONT of hair. Keep two arms and two boots, clean negative space. Animate weight, expression, ears and hair follow-through. Render 6x6 as large as possible. Poses read left to right then top to bottom, 6 sequential subtly distinct full body cels per row. Action: a gentle mouse tap between her ears surprises her; she touches her own crown, then relaxes into a warm smile. NO cursor, NO other hand. Both feet stay planted side by side and her body faces the camera throughout.
Row 1 hands down, she glances up, round surprised eyes. Her knees start to bend, ears tilt outward.
Row 2 squishes down with both knees bent, eyes squeeze closed, both hands sweep from waist to sides of face; hair splays wide.
Row 3 both hands up against her head at temples near base of bunny ears, both ears flop sideways. Then she slowly peeks up with one eye.
Row 4 both hands still holding ear roots, ears lift back towards vertical, she opens both eyes and tilts her head to viewer right with shy smile.
Row 5 she straightens, hands slide down to cheeks, eyes close with relief, cute blush.
Row 6 hands pass the bow and open at her sides, eyes reopen, ears upright and gentle neutral smile exactly like first frame.
```

## 5. 切帧和定时

先打开 PNG 检查行列。每格一个完整身体，耳尖到鞋底都可见，相邻人物之间有透明间隔。脚下不画预制阴影。背景和人物之间的空隙必须有真实透明通道。工具最多读取 16,777,216 个像素，按连通轮廓寻找 36 个主体，离体小物按其中心所在的格子归属。检查细绳、星坠、蒸汽、球等有没有串到邻格。

### 原画编号和播放帧号

`timing.json` 中 `order` 的三个数组依次是进入、循环、收尾。原画编号从 **0** 开始，左上角是 0，第一行最后一张是 5，第二行第一张是 6。审片页中的播放帧号从 **1** 开始。不要把两种编号混用。

```json
[11, [12, 2], 13, [14, 3], [15, 3], 14, 13, 12]
```

这是「摸头护耳」的循环段，直接写数字表示占用一帧，`[14, 3]` 表示姿势 14 连续保持三帧。上例是 13 个播放帧，最后的 12 直接回到 11。往复节奏适合轻揉、呼吸和摆腿。球出手、物品破裂、盖章等单向事件需要单独的收势。

| 参数 | 调整方法 |
| --- | --- |
| `scale` | 整张原稿共用一个正数。先看耳朵最高、双臂最开、道具伸出最远的姿势，再决定全稿比例 |
| `dx`、`rise` | 分别向右、向上偏移的像素值。可用一个数或按原画编号给出 36 项数组。围绕 (150, 284) 对齐支撑点，起跳要保留离地高度，蹲下不能把人重新放大 |
| `order` | 三段均非空，每次停顿填正整数，展开后的图集总帧数不超过 256。透明补白不计入 |
| `repeats` | 帧表默认播放次数，范围 1～100。持续状态由宿主决定退出时机。可循环动作审片时中段播三轮 |
| `paired` | 双主体同格交锋时设为 `true`。按连通区域重心归格，双方共用整帧定位，检查分离、接触、交错与落地时是否串格。单人稿省略 |
| `oneShot` | 单次动作设为 `true` 并设 `repeats: 1`，审片只播一遍。省略时仍按三轮检查接缝 |

**算一遍再播放。** 24 FPS 下每帧约 41.7 毫秒。进入和收尾各一次，可循环动作审片帧数为「进入 + 3 × 循环 + 收尾」。`Touch1` 图集有 16 + 13 + 38 = 67 帧，三轮预览有 93 帧，时长 3.875 秒。它的帧表默认循环 6 次，完整播放 132 帧，时长 5.5 秒。`Fish2` 为 24 + 32 + 24 = 80 帧，三轮预览是 144 帧，时长 6 秒。

```powershell
node Scripts/PetFrames.cjs build Tap01a
Start-Process ./Test/output/PetFrames/Tap01a/review.html
```

在 `Test/output/PetFrames/Tap01a/` 中检查 `review.html` 的每一帧。点任一缩略图放大，切换深浅底。`preview.gif` 播放一次完整预览，结束停在末帧。GIF 有调色板和时间精度限制，判断边缘与色彩时以无损 WebP 原帧为准。

## 6. 验收与重画

**先判断能不能循环。** 并排看中段最后两帧和最前两帧，再按原速连看三轮。耳尖高度与朝向、头身重心、支撑脚、握点和道具状态应相近，速度和方向要接得上。垂耳突然竖起、落脚跳位、已解开的机关复原都不通过。整段动画的首尾相似也不能替代中段检查。

优先把进入末尾或收尾开头已有的回摆帧纳入中段，或缩到一个完整周期。复查进出接点，不能用停帧掩盖跳变。缺少必要姿势时按整稿重画规则处理，或保留完整动作只播一次。单次动作不登记 `@loop`，不作持续互动的等待段，联播也只播一次。

每次按下表逐项检查。自动校验用于找出问题位置，角色、动作意图、遮挡和节奏由审片者判断。

| 检查 | 如何判断 |
| --- | --- |
| 角色 | 比较首帧、受力最大帧、循环首尾和末帧。发型、瞳色、耳饰、裙摆层数和靴口不能突然改变 |
| 手脚 | 放大检查换手、迈步和落地前后各两帧。拇指方向、指尖握点、膝踝朝向正确。支撑脚不滑，离地后有落脚和缓冲 |
| 层级 | 先看远侧肢体，再看躯干、道具、近侧手掌和发丝。握柄要有指节遮挡，手指不能穿过竿柄，道具不能从发丝中突然穿出 |
| 动势 | 原速确认意图一眼可读，慢放看预备、发力、停顿、回弹。耳朵、发尾和衣摆应有自然的延迟。缩小到实际桌宠尺寸再看一遍 |
| 透明边缘 | 在深色和浅色背景下逐格检查无白边、光晕、裁切、粘格、串格。核对脚底和阴影是否对应 |
| 接缝 | 检查进入末帧到循环首帧、循环末帧回首帧、循环末帧到收尾首帧、收尾末帧到下一动作首帧。三次循环中不得重复入场或结算 |

`build.json` 中 `unique` 是不同的输出画格数，停顿会去重。它无法识别只相差一两个像素的近似图，原画姿势数量还要人工确认。`margin` 是明显可见像素的最小边距。`seam` 是循环接缝，`largest` 是相邻画格差异最大的一对，两者的 `a`、`b` 都是原画编号。`px` 为像素重心距离，`percent` 为按主体面积归一化的颜色和透明度差异。平稳接缝优先控制在 5 像素和 14% 以内，快速运动还要看速度、方向和受力，偏离时写明复核结论。

- **可重排**　原画正确，仅整体位置、统一尺寸、停顿拍数或循环边界不对。调整 `timing.json`，再次构建并完整复审。
- **须整稿重绘**　角色走样、肢体数量错误、握点断开、遮挡错误、粘格、构图截断、动作缺少必要的中间姿势或表演效果不理想。记录失败原因，换稿号、修订分镜，重新生成整张 6 × 6 图。不局部修补、不删掉画坏的帧凑数。
- **通过后锁稿**　按实际观察填写结论。命令会比对输入和输出摘要，在同目录生成 `accepted.json`。已验收稿不得覆盖。如要修改，创建新稿号重新验收。

```powershell
node Scripts/PetFrames.cjs accept Tap01a "双脚落点稳定，掌心挡住鬓发，护耳三轮无跳帧，松手回到待机。"
```

## 7. 登记、打包和复测

1. Q 版新作放到 `Pet/Q版/主题/<主题名>/`，仅复制通过验收的 `RMT_<ID>.webp`。将单稿输出的 `actions.tsv` **追加一行**到主题帧表。重绘已登记动作时替换同 ID 行，不要整表覆盖。保持 UTF-8 无 BOM、LF、制表符分列。新图集是透明静态无损 WebP，每格 300 × 300，8 列，24 FPS，不超过 16 MiB。
2. [主题帧表](Q版/主题/桌面互动/actions.tsv)九列依次为动作 ID、列数、帧率、进入帧数、循环帧数、默认循环次数、收尾帧数、镜像标志、中文名。新工具默认镜像 0。方向性动作启用镜像前核对左右手和道具。
3. 主题 31～33 在 [scenes.tsv](scenes.tsv) 登记主题、场景 ID、中文名和以逗号分隔的有序动作 ID。可以接一个旧前作放在第一位，每组最多五段。同一动作不能重复归组。同一组按场景归入同一个扩展包。
4. 需要宿主自动播放时核对 [tags.tsv](tags.tsv) 和触发入口。日常场景用场景 ID，点击等单次事件用对应的动作 ID。持续互动按步骤进入，末段按状态循环，正常收尾与取消分开验证。不能把互斥的点击回应当成一条剧情顺序触发。
   - 日常剧情只把适合长时间重复的片段加入 `@loop`。检查实机约 35～55 秒的节奏，再确认拿起道具和庆祝等单次动作没有重复。可循环的中段审片时播三轮。
   - 情景提示按帧表轮数实播。以 [手帕喷嚏](index.html#Sick/all) 为例，45 帧进入中完成一次喷嚏，36 帧擦鼻子中段默认五轮，47 帧收尾。新提示需要在 `CONTEXT_TAGS`、宿主 `contexts` 和 `tags.tsv` 使用一致的动作 ID，并验证信号、冷却和过期丢弃。
5. 运行下列命令同步索引和下载清单。宿主表或宿主实现有变时重建宿主。分包以生成器为准，禁止手改生成表。构建使用项目既有的 Windows C++ 工具链，首次编译的依赖见[更新素材](README.md#更新素材时)。

```powershell
python -B Scripts/SyncPetActions.py --update
python -B Scripts/SyncPetActions.py --check --output Test/output/PetFrames/Packs
.\Plugins\PetHost\build.bat
```

6. 打开 [Pet/index.html](index.html)，用 `#动作ID/all` 和 `#scene/场景ID/all` 复核单段与整组。打开「全帧」，按 ← / → 检查边界。在「双动作衔接」把 A 停在末帧，前进一步核对 B 的首帧。实机检查触发、连续操作、取消、缺包回退和独立卸载。
7. `Pet/Extensions/` 是本地下载目录。主包只带 [ResourceLayout.json](../Scripts/ResourceLayout.json) 的 `pet_builtins` 所列图集。提示词、原稿、定时参数、审片材料和测试 ZIP 留在 `Test/`，不要把它们或本地安装的扩展提交到源码。
