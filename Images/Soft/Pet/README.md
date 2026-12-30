# 桌宠动画资源清单

若梦兔 V10 沿用原设定比例，外设使用 V7 撑坐。默认分发 11 张 WebP 动画图。居合、射门和睡眠共用 5 张扩展动画图。其他主题包按动作各用一张透明 WebP 图集。

- 主桌宠默认使用 300 × 300 的高清 Idle。在「扩展与下载 → 其他 → 桌宠动画」按需下载，无需重启。中键依次切换待机、趴着看书、居合斩、足球射门、瞌睡及已安装的主题动作，再回到待机。打瞌睡满 30 秒自动进入呼呼睡觉。随时按 Shift + 中键可直接回到待机。
- 外设直接读取 [Mini/Idle](Mini/Idle/)、[Mini/WalkLeft](Mini/WalkLeft/) 和 [Sit](Mini/Sit/)，单帧 80 × 80，共 85 帧。

| 目录 | 动作 | 本体 | 附加素材 | 一次播放 |
| --- | --- | --- | --- | --- |
| [Idle](Idle/) | 待机呼吸 | 18 帧 | 3 帧眨眼替换 | 每轮 1.5 秒，每三轮眨眼一次 |
| [Idle](Idle/) | 晕头转向 | 32 帧播放两轮 | 起止复用待机眨眼 | 3 秒 |
| [Read](Read/) | 趴着看书 | 72 帧 | 已包含眨眼，无过渡 | 3 秒循环 |
| [Iaido](Iaido/) | 居合斩 | 96 帧 | 含怪物攻防，无过渡 | 4 秒循环 |
| [Soccer](Soccer/) | 足球射门 | 带球奔跑 16 帧 | 射门 48 帧 | 跑 4 轮后射门，约 4.67 秒 |
| [Doze](Doze/) | 抱膝打瞌睡 | 60 帧 | 无过渡 | 5 秒循环 |
| [Sleep](Sleep/) | 呼呼睡觉 | 36 帧 | 无过渡 | 3 秒循环 |
| [Sit](Mini/Sit/) | 坐姿休息 | 24 帧 | 坐下 10 帧、起身倒放、3 帧眨眼替换 | 每轮 2 秒，每三轮眨眼一次 |
| [WalkLeft](Mini/WalkLeft/) | 左右走动 | 24 帧 | 右走镜像、3 帧眨眼替换 | 每轮 2 秒 |

「其他 → 桌宠动画」同时列出内置动作与可选扩展。内置动作只显示用途，不提供卸载。瞌睡和熟睡共用一个下载包。内置动作在 Main/Util/ExtensionCatalog.ahk 的 BuiltInPetAnimations 中登记。

## 主题动作

共 200 个动作，每包 10 个。55 个长身动作以运动、竞技和战斗为主，其余 145 个为 Q 版。每个动作使用 33～42 张不同的角色原画，画格为 300 × 300 像素，按 24 FPS 播放。停顿会让同一张原画占用多个画格。

| 主题包 | 动作示例 | 主题包 | 动作示例 |
| --- | --- | --- | --- |
| 01 · 活力运动 | [开合跳](index.html#StarJump/all)、[侧腰拉伸](index.html#SideStretch/all) | 11 · 主角登场 | [三步上篮](index.html#Layup/all)、[凌空倒钩](index.html#BicycleGoal/all) |
| 02 · 日常问候 | [提裙屈膝礼](index.html#Curtsy/all)、[挥帕告别](index.html#Farewell/all) | 12 · 兵器对决 | [重锤破阵](index.html#MagmaBreaker/all)、[悬空臂炮](index.html#JetCannon/all) |
| 03 · 桌边生活 | [专注打字](index.html#Laptop/all)、[盖星章](index.html#Approve/all) | 13 · 极限挑战 | [滑板翻板](index.html#Kickflip/all)、[翼装竞速](index.html#WingRace/all) |
| 04 · 竞技赛场 | [排球正面垫球](index.html#VolleyPass/all)、[棒球极速挑战](index.html#Fastball/all) | 14 · 迷宫寻宝 | [提灯寻踪](index.html#GemBat/all)、[龙蛋破壳](index.html#DragonHatch/all) |
| 05 · 乐器演奏 | [鼓点跳跳鸡](index.html#MarchDrum/all)、[指挥青蛙合唱](index.html#Conduct/all) | 15 · 星际远征 | [月面漫步](index.html#MoonHop/all)、[返回舱溅落](index.html#Splashdown/all) |
| 06 · 魔法练习 | [凝冰反弹火球](index.html#FrostWard/all)、[掌心许愿星](index.html#WishStar/all) | 16 · 奇幻职业 | [鹿角开花](index.html#BloomFawn/all)、[水晶球预言](index.html#SleepOracle/all) |
| 07 · 四季物语 | [速滑冲刺](index.html#SpeedSkate/all)、[冬日呵手](index.html#WarmMittens/all) | 17 · 游乐街机 | [抓娃娃](index.html#ClawVictory/all)、[扭蛋藏小鸡](index.html#ChickCapsule/all) |
| 08 · 甜点时光 | [擀饼干面团](index.html#RollingPin/all)、[生日吹蜡烛](index.html#CandleWish/all) | 18 · 童话舞台 | [草莓与小狼](index.html#BerryWolf/all)、[玫瑰谢幕](index.html#RoseCurtain/all) |
| 09 · 动物伙伴 | [和柯基握手](index.html#PuppyPaw/all)、[猫头鹰试飞](index.html#OwlFlight/all) | 19 · 海岛奇遇 | [漂流瓶来信](index.html#BottleLetter/all)、[船长破浪](index.html#PirateHelm/all) |
| 10 · 冒险剧场 | [弓步戳棍](index.html#StaffThrust/all)、[开启宝箱](index.html#TreasureChest/all) | 20 · 机关工坊 | [发条小伙伴](index.html#TinFriend/all)、[星徽机甲救援](index.html#StarRescue/all) |

第 11 包还可直接预览[见切开刃](index.html#BladeCounter/all)、[遗迹日盾](index.html#SunBuckler/all)、[掩体换能](index.html#CoverReload/all)、[街机三连击](index.html#ArcadeCombo/all)、[太极云手](index.html#CloudHands/all)、[忍影飞星](index.html#ShadowStars/all)、[裂隙穿梭](index.html#RiftDive/all)、[日轮装甲变身](index.html#SolarKnight/all)。

从[开合跳](index.html#StarJump/all)开始，可在预览页按主题选动作，再选完整播放、进入、循环或收尾。主题动作预览默认进入一次、循环三次、收尾一次后停下。纯循环只播放本体。打开「全帧」可按图集顺序查看带编号的每一帧，点缩略图定位。宿主会重复播放整个动作，按包号和清单行序切换，只加载当前图集，跳过缺失或无法解码的动作。卸载当前包后回到待机。

每个 `ActionsNN` 目录对应一个 `PetActionsNN.zip`。下载时优先使用当前版本和架构的附件，两个来源均返回 404 时再读取资源清单指定的共享包。缓存按版本、架构及素材修订分开存放。安装时把包内文件直接放在 `Images/Soft/Pet/Extensions/ActionsNN/`。动画使用整幅逐帧原画，播放器只选取画格，不需要骨骼、蒙皮或运行时补间。

每包的 `actions.tsv` 用 UTF-8 无 BOM、LF 换行，按制表符分九列。依次填写英文标识、列数、帧率、进入帧数、循环帧数、循环次数、收尾帧数、按屏幕位置镜像（0 或 1）和中文名。标识在各包间唯一，文件名为 `RMT_英文标识.webp`。各段顺序排列，末行空位透明，停顿由原画占用多个播放帧表示。原画和清单修改后在仓库根目录执行下列命令。

```powershell
python -B Scripts/SyncPetActions.py --update
python -B Scripts/SyncPetActions.py --check --output Test/output/PetActions
```

第一条命令同步离线预览索引 `actions.js`、下载清单 `Main/Util/PetActionPacks.ahk` 和分发资源表。第二条检查图集规格与登记内容并在本地生成 ZIP。发布脚本使用相同的打包方式。

## 本地播放

双击 [index.html](index.html) 即可在浏览器中预览，无需联网或启动 RMT。请保留网页和各动作目录的相对位置。

- 默认使用纯色背景。「清晰预览」最多放大到原图的 1.5 倍。「原始像素」按各图的实际帧尺寸绘制，方便检查细节。
- 选择完整动作或单独片段。原速最低 12 FPS，手动慢放可低于此值。整段倍速会同时影响本体和过渡。
- 「本体循环」可为每个动作单独设置 1～10 次。坐姿开启过渡时，坐下和起身各播放一次。关闭播放器的整段循环按钮可在最后一帧停止。勾选「模拟走动位移」可查看左右移动。
- 选择「双动作衔接」，分别设置 A 和 B。点「预览衔接」从切换前 0.5 秒开始播放，点「逐帧检查」暂停在 A 的最后一帧，按 → 查看 B 的第一帧。
- 空格播放或暂停，← 和 → 逐帧查看。点击缩略图或拖动时间轴可定位到指定帧。
- 网页仅预览雪碧图，模拟位移为可选项。鼠标视线和气泡由宿主绘制。网页调速不修改素材和桌宠配置。

## 读图和编号

- 所有帧均为透明背景，锚点统一用 300 × 300 逻辑坐标表示。网格按「列 × 行」表示，从左上角开始，先从左到右，再从上到下。
- 本体和附加帧分别从 1 编号。附加帧先排进入，再排退出，最后排替换。每张图内的帧号也从 1 开始。
- 帧时长以毫秒为准。主桌宠以帧内坐标 (150, 284) 为脚底锚点，外设坐姿使用下文的坐面锚点。
- 原有动作的路径、网格和时间参数由 [Pet.cpp](../../../Plugins/PetHost/Pet.cpp) 定义。主题动作由宿主读取各包的 `actions.tsv`，修改本说明不影响播放。

## 动画缓存

除看书外，PetHost 在加载时把每帧分成 10 × 10 的图块。相同图块在每张图集中只保存一次，各帧按索引引用，随后释放原图。图块按行压缩，跳过全零像素，整行不透明时省略透明度通道，半透明边缘保留预乘颜色和透明度。播放时，主桌宠和外设各自复用一张工作位图，仅更新变化的图块。切换图集时整帧重建，透明像素也会覆盖。帧序、时长、视线跟随和外设镜像沿用原有规则。

打瞌睡和熟睡一起加载，进入熟睡后释放打瞌睡的图块。回到待机时释放扩展动作。居合、射门或睡眠的 WebP 重新编码后，用打包脚本生成 ZIP，核对 `Main/Util/ExtensionCatalog.ahk` 中的下载字节数和每个文件的 SHA-256。主题包的大小和文件摘要由 `Scripts/SyncPetActions.py` 同步。

## Idle · 待机呼吸

| 资源 | 网格 | 帧号 | 每帧 | 片段时长 |
| --- | --- | --- | --- | --- |
| [RMT_idle_Pink.webp](Idle/RMT_idle_Pink.webp) | 6 × 3 | 本体 1～18 | 83、84、83 ms 循环（12 FPS） | 1.5 秒 |
| [RMT_Idle_V2_Blink_12-14.webp](Idle/RMT_Idle_V2_Blink_12-14.webp) | 3 × 1 | 替换本体 12～14 | 83、83、84 ms | 0.25 秒 |

主桌宠和外设迷你桌宠共用待机节奏。原始帧为 384 × 448，按脚底锚点等比缩放后放入 300 × 300 的透明帧。主桌宠在鼠标靠近约 0.5 秒后持续注视光标，移远后视线回正。

**视线跟随**由主桌宠在运行时从当前睁眼帧提取左右虹膜和高光，按鼠标方向平移，在眼眶内合成。眼白和被眼睑遮住的虹膜上缘由程序补色。更换原画时同步校准 Pet.cpp 的 eyeCenters 和 IrisLayer 遮罩。

**眨眼**每 4.5 秒一次。前两轮全程睁眼，第三轮仅替换第 12～14 帧，时长不变。替换期间继续计算注视方向，第 15 帧恢复绘制视线偏移。网页默认展示完整的三轮。

## Idle · 晕头转向

主桌宠待机时，不用按键，沿同一方向围绕脸部连续转约两圈即可触发。顺逆时针均可，星星和眼中的螺旋随方向旋转。拖动、按住桌宠、显示对话气泡、执行宏和播放其他动作时不累计圈数。中键可随时切换到下一个动作，外设不触发。

[RMT_Dizzy.webp](Idle/RMT_Dizzy.webp) 使用 4 × 8 网格，单帧 300 × 300，按需加载。每秒播放 24 帧，开头和结尾各用 4 帧眨眼，中间播放两轮。自动回到待机后释放图集，间隔 1.2 秒再重新计圈。

## Read · 趴着看书

主桌宠按需加载 [RMT_Read_Loop.webp](Read/RMT_Read_Loop.webp)，V15 趴姿中双腿放平，只轻轻低头和眨眼。每秒 24 帧，退出时释放图集和工作帧，回到待机时恢复鼠标跟随。外设不加载此动作。网页可选择「趴着看书」或用双动作衔接检查待机切换。

看书图集为 320 × 3824。左上角是 300 × 300 底图，从第 304 像素行（从 0 计）起按两列排放 40 张 160 × 176 的局部图。播放时按顺序覆盖工作帧的 (48, 32) 区域，透明像素也要覆盖。替换素材时同时更新 Pet.cpp 的 `Reading::timeline` 和 index.html 的 `readTimeline`。

## Iaido · 居合斩

[居合斩](Iaido/RMT_Iaido_Loop.webp) 使用 8 × 12 网格，单帧 300 × 300，24 FPS。小恶魔扑击时，若梦兔拔刀反击，击退怪物后快速收刀。每轮开始时按桌宠中心所在显示器的工作区判断方向。左半屏和正中向右出刀，右半屏水平镜像，拖动后下一轮重新判断。关键姿势保持数帧，出刀和命中时快速切帧。PetIaido.zip 安装到 Images/Soft/Pet/Extensions/Iaido。卸载当前动画时回到待机，卸载其他动画不打断播放。

## Soccer · 足球射门

PetSoccer.zip 包含[带球奔跑](Soccer/RMT_Run_Loop.webp)和[射门](Soccer/RMT_Shoot.webp)，安装到 Images/Soft/Pet/Extensions/Soccer。两张图均为 300 × 300 单帧，24 FPS，分别为 4 × 4 和 8 × 6 网格。每次带球跑 4 轮再射门 1 次，全程共 112 帧，按整轮选择方向。缺少任一片段时跳过此动作。网页预览可组合带球奔跑 4 轮和射门 1 轮。

## Doze · 抱膝打瞌睡

扩展原画 [RMT_Doze_Loop.webp](Doze/RMT_Doze_Loop.webp)，网格 6 × 10，单帧 300 × 300，12 FPS。抱膝坐姿保持不动，眼皮缓缓合上，又勉强睁开。连续 6 轮后直接播放熟睡。外设不加载此动作。

## Sleep · 呼呼睡觉

[RMT_Sleep_Loop.webp](Sleep/RMT_Sleep_Loop.webp) 为 6 × 6 网格，单帧 300 × 300，12 FPS。全程闭眼，头部和肩膀随呼吸轻微起伏。两张图由 Common 的 PetSleep.zip 安装到 Images/Soft/Pet/Extensions/Sleep。宿主仅从安装目录加载，任一张缺失或解码失败时跳过整组。卸载时退出睡觉动作。网页可分别预览两段，或用双动作衔接将 A 设为打瞌睡 6 轮、B 设为呼呼睡觉。

## WalkLeft · 左右走动

仅键盘类外设使用行走动画。按 12 FPS 播放，帧时长依次为 83、84、83 ms。

| 资源 | 网格 | 用途 | 时长 |
| --- | --- | --- | --- |
| [RMT_WalkLeft_24_Loop_Pink_V15.webp](Mini/WalkLeft/RMT_WalkLeft_24_Loop_Pink_V15.webp) | 6 × 4 | 本体 1～24 | 每轮 2 秒 |
| [RMT_WalkLeft_Blink_8-10_Pink_V15.webp](Mini/WalkLeft/RMT_WalkLeft_Blink_8-10_Pink_V15.webp) | 3 × 1 | 第三轮用第 1～3 帧依次替换本体第 8～10 帧 | 250 ms，计入本体 |

网页默认每三轮眨眼一次，可选每轮眨眼或不眨眼。素材按帧缩小为 80 × 80 的透明 WebP，共 27 帧。

右走只在绘制时水平翻转当前帧，左右方向共用同一套缓存。星环发饰随画面换边，回到待机后恢复原朝向。

**键盘外设**显示迷你桌宠时，键盘空闲 30 秒后，小兔沿键盘上沿往返两轮，走动时不显示脚下阴影，约 80 秒后回到中央休息。按键可打断，下一段空闲再触发。键盘、键鼠和游戏键鼠共用本体和眨眼帧，外设仅缓存 80 × 80 的缩小版。

## Sit · 外设坐姿

键盘和手柄连续 12 秒没有按键时，小兔在外设上沿中央坐下。手柄模式在第 10 秒回到中央。键盘模式坐满八轮后起身散步，走完回到中央，停留 0.75 秒再坐下。按键会立即打断休息，起跳时用最多 0.1 秒倒放已完成的坐下动作。鼠标沿用自身反馈。

- 坐面锚点为 (150, 260)，靴子可垂在上沿下方。以下素材均为 12 FPS。
- 坐下用 `RMT_IdleToSit_10_V4.webp`（5 × 2），自然起身时倒放。
- 坐姿用 `RMT_SitLoop_24_V4.webp`（6 × 4），每第三轮用 `RMT_SitBlink_12-14_V4.webp`（3 × 1）替换第 12～14 帧。

## 更新素材时

1. 保留文件名、网格、脚底锚点和透明背景。看书使用上文的局部图集，其余整图宽高分别为列数和行数乘以单帧边长。
2. 改动帧数或顺序时，同步核对本体时长、进入和退出时长、眨眼索引及呼吸时每帧的眼睛位置。
3. 原有动作的路径或时长变化时，同步更新 `index.html` 和宿主参数。修改宿主后运行 `Plugins/PetHost/build.bat` 重新生成 `PetHost.exe`。首次构建下载并校验 libwebp 1.6.0，使用 VS CMake 和 Ninja 静态编译解码器。
4. 主题动作按[主题动作](#主题动作)一节更新帧表和生成清单。主程序包只带 11 张动画图片，扩展动画单独打包。设定集、预览网页和本清单留在源码目录。
