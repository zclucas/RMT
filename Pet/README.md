# 桌宠动画资源清单

[制作手册](Agent.md) · [角色设定集](桌宠-若梦兔角色设定集.png) · [动作预览](index.html) · [场景表](scenes.tsv) · [播放标签](tags.tsv)

「设置 → 桌宠 → 显示桌宠」可选不显示、Q 版、怪猎或显示全部，默认 Q 版。暂时隐藏动漫选项，原先选择动漫的配置保留编号 2，运行时使用 Q 版。主桌宠使用 300 × 300 画格，外设独立使用 80 × 80 的 Q 版。怪猎模式内置[赤巾巡林](index.html#GuildIdle/all)，无需安装扩展。显示全部时在普通和猎装待机之间轮换。加上外设用的[待机](Mini/Idle/)、[坐姿休息](Mini/Sit/)和[左右走动](Mini/WalkLeft/)，共 10 张 WebP。

## 扩展与播放

主桌宠和外设动画共用 RMTAssets 的 `Common` 清单，不区分版本或架构。每个 ZIP 限 200,000,000 字节，超出后按完整图集拆卷。下载器逐卷校验，再合并安装。
单独发布时，在默认分支运行「Github资源管理」的 `pet-common` 操作。它会校验并打包动画，先更新 GitHub 的附件和清单，再同步到 GitCode。无需发布主程序。

「扩展与下载 → 桌宠」提供六个主桌宠扩展和一个外设动画扩展。各包可以独立安装、卸载。内置动画随程序提供，不占下载列表。两个动漫扩展暂时从「桌宠」和「已下载」隐藏，保留已安装的文件。下表列出全部资源包。

| 扩展 | 安装目录 | 主题动作 | 专用动作 | 合计 | 发布卷数 |
| --- | --- | ---: | --- | ---: | ---: |
| Q版 · 桌面互动 | `ChibiTouch` | 140 | 晕头转向、趴着看书 | 142 | 3 |
| Q版 · 休闲生活 | `ChibiLife` | 84 | 抱膝打瞌睡、呼呼睡觉 | 86 | 2 |
| Q版 · 运动竞技 | `ChibiSport` | 63 | — | 63 | 1 |
| Q版 · 奇幻冒险 | `ChibiQuest` | 79 | — | 79 | 2 |
| 怪猎 · 交互 | `ChibiHuntTouch` | 48 | — | 48 | 1 |
| 怪猎 · 动作 | `ChibiHunt` | 100 | — | 100 | 3 |
| [外设动画](#外设动画) | `Mini` | 20 | — | 20 | 1 |
| 动漫 · 扩展 1 | `Anime1` | 18 | 足球射门 | 19 | 1 |
| 动漫 · 扩展 2 | `Anime2` | 30 | 居合斩 | 31 | 1 |

- 「设置 → 桌宠 → 桌宠大小」下方的「动画频率」控制主桌宠。0 只保留待机，仍可拖动和对话。默认 1 连续空闲 30～60 秒后选一次，2～9 逐档缩短，10 连续播放。缺少可用扩展时保持待机。外设小兔不受影响。
- 日常剧情通常持续 35～55 秒，只延长适合循环的中段。例如玩游戏时只延长「紧张连按」，拿起手柄和通关庆祝各播一次。可循环的独立动作目标 10～16 秒，趴读 18 秒，瞌睡 30 秒后熟睡两轮。点击、拖动和语音跟随操作。
- 用中键按顺序切换同风格的主桌宠动作。狩猎和奇幻冒险播完后优先接同武器或同主题的动作，连续接播概率依次为 80%、50%、30%，之后每次 10%。点击、拖动、语音和对话可打断接播。其他持续播放的主题动作只重复中段。切到末尾后再按一次回待机，也可用 Shift + 中键直接返回。未安装扩展时，主桌宠只播放待机。
- 「Q版 · 桌面互动」的晕头转向由鼠标绕圈触发，不参与主桌宠的随机或中键切换。
- 外设小兔无需安装扩展即可跳动、休息。键盘或手柄空闲 12 秒后，小兔坐下休息。键盘空闲 30 秒后，小兔起身散步。安装[外设动画](#外设动画)后，按键、移动鼠标或推动摇杆会触发对应的表演。

| 目录 | 动作 | 本体 | 附加素材 | 一次播放 |
| --- | --- | --- | --- | --- |
| [Idle](Idle/) | 赤巾巡林 | 36 帧 | 无 | 3 秒循环 |
| [Idle](Idle/) | 待机呼吸（普通） | 18 帧 | 3 帧眨眼替换 | 每轮 1.5 秒，每三轮眨眼一次 |
| [Idle](Idle/) | 晕头转向 | 32 帧播放四轮 | 起止复用待机眨眼 | 约 5.67 秒 |
| [Read](Read/) | 趴着看书 | 72 帧 | 已包含眨眼，无过渡 | 3 秒循环 |
| [Iaido](Iaido/) | 居合斩 | 96 帧 | 含怪物攻防，无过渡 | 两轮共 8 秒 |
| [Soccer](Soccer/) | 足球射门 | 带球奔跑 16 帧 | 射门 48 帧 | 跑 5 轮后射门，约 5.33 秒 |
| [Doze](Doze/) | 抱膝打瞌睡 | 60 帧 | 无过渡 | 5 秒循环 |
| [Sleep](Sleep/) | 呼呼睡觉 | 36 帧 | 无过渡 | 3 秒循环 |
| [Sit](Mini/Sit/) | 坐姿休息 | 24 帧 | 坐下 10 帧、起身倒放、3 帧眨眼替换 | 每轮 2 秒，每三轮眨眼一次 |
| [WalkLeft](Mini/WalkLeft/) | 左右走动 | 24 帧 | 右走镜像、3 帧眨眼替换 | 每轮 2 秒 |

## 外设动画

在「扩展与下载 → 桌宠 → 外设动画」一次安装全部 20 个动作，并在外设设置中开启迷你小兔。键盘动作适用于键盘、键鼠和键鼠游戏布局，鼠标动作适用于两种带鼠标的布局，手柄动作适用于两种手柄外观。外设隐藏或关闭小兔时不播放。主桌宠不会抽到外设动画。

| 输入设备 | 对应动作 |
| --- | --- |
| [键盘](Mini/Keys/) | [键帽轻跃](index.html#KeyHop/all)、[连打快步](index.html#KeyRush/all)、[跳累喘气](index.html#KeyTired/all)、[蓄力压键](index.html#KeyHold/all)、[双手合拍](index.html#KeyChord/all)、[空格腾跃](index.html#KeySpace/all)、[确认敬礼](index.html#KeyEnter/all)、[退格擦擦](index.html#KeyErase/all) |
| [鼠标](Mini/Mouse/) | [追逐光标](index.html#MouseChase/all)、[轻拍左键](index.html#MouseTap/all)、[右键举旗](index.html#MouseMenu/all)、[滚轮飞转](index.html#MouseWheel/all)、[拖拽拔河](index.html#MouseDrag/all)、[双击比心](index.html#MouseDouble/all) |
| [手柄](Mini/Pad/) | [摇杆掌舵](index.html#PadLeft/all)、[摇杆瞄准](index.html#PadRight/all)、[十字踏步](index.html#PadDpad/all)、[面键连拳](index.html#PadFace/all)、[肩键格挡](index.html#PadShoulder/all)、[扳机发射](index.html#PadTrigger/all) |

在[外设动画预览](index.html#mini/all)中可用「外设小图」检查约 40 个逻辑像素的显示效果。审片模式按 24 FPS 播放进入、中段三轮和收尾，便于逐格查看。实际使用时短反馈按阶段快速采样，切键时立刻改落点，连续操作不排队。长按和摇杆偏转只在输入持续期间循环中段，松开后快速收尾。缺包、缺图或无法解码时保留内置表现。

[外设标签表](Mini/tags.tsv) 按动作 ID 登记触发标签，与主桌宠的日常播放池独立。每个输入情景只查一个标签。同一设备下可为一个动作登记多个标签，也可以给同一标签增加多个动作。源码按设备维护帧表和无损 WebP，打包时合并为 `PetMini.zip`，安装到 `Pet/Extensions/Mini/`，所有动作共用一张 `actions.tsv`。画格为 80 × 80 像素，脚底锚点为 (40, 76)，跳跃阴影由宿主绘制。

## 主题动作

源码按 33 个主题组织 562 个动作，其中 514 个为 Q 版，48 个为动漫。画格为 300 × 300 像素，按 24 FPS 播放，停顿画面可占多个播放帧。

打开对应分类下的主题目录即可找到 `actions.tsv` 和同组图集。主题编号用于固定预览顺序、分包和旧版升级。预览链接使用英文动作标识，例如 [赤拳连击](index.html#PawDrive/all) 对应 [Q版/主题/近战对决](Q版/主题/近战对决/) 中的 `RMT_PawDrive.webp`。

[主题](主题/)包含 01～20，[Q版/主题](Q版/主题/)包含 26～38。先按画风筛出动漫动作，再按下表分配 Q 版动作。场景成员随所属场景分包，优先于原主题。

| Q 版分类 | 默认主题编号 | 跟随场景的例外 |
| --- | --- | --- |
| 桌面互动 | 02、03、31、32 | 「奶泡小胡子」接到「一起喝茶」 |
| 休闲生活 | 05、07～09、33、35 | 「侧腰拉伸」「回旋纸飞机」「发条小伙伴」「疾跑滑铲」随各自场景分发 |
| 运动竞技 | 01、17、26～30、36 | 「疾跑滑铲」随「桌边跑酷」移至休闲生活 |
| 奇幻冒险 | 06、10、14～16、18～20、37 | 「发条小伙伴」随「修理工坊」移至休闲生活 |
| 怪猎 · 动作 | 34 | — |
| 怪猎 · 交互 | 38 | — |

| 主题 | 动作示例 | 主题 | 动作示例 |
| --- | --- | --- | --- |
| 01 · 活力运动 | [开合跳](index.html#StarJump/all)、[侧腰拉伸](index.html#SideStretch/all) | 11 · 主角登场 | [三步上篮](index.html#Layup/all)、[凌空倒钩](index.html#BicycleGoal/all) |
| 02 · 日常问候 | [提裙屈膝礼](index.html#Curtsy/all)、[挥帕告别](index.html#Farewell/all) | 12 · 兵器对决 | [重锤破阵](index.html#MagmaBreaker/all)、[悬空臂炮](index.html#JetCannon/all) |
| 03 · 桌边生活 | [专注打字](index.html#Laptop/all)、[盖星章](index.html#Approve/all) | 13 · 极限挑战 | [滑板翻板](index.html#Kickflip/all)、[翼装竞速](index.html#WingRace/all) |
| 04 · 竞技赛场 | [网球正手抽击](index.html#Forehand/all)、[棒球极速挑战](index.html#Fastball/all) | 14 · 迷宫寻宝 | [提灯寻踪](index.html#GemBat/all)、[龙蛋破壳](index.html#DragonHatch/all) |
| 05 · 乐器演奏 | [鼓点跳跳鸡](index.html#MarchDrum/all)、[指挥青蛙合唱](index.html#Conduct/all) | 15 · 星际远征 | [月面漫步](index.html#MoonHop/all)、[返回舱溅落](index.html#Splashdown/all) |
| 06 · 魔法练习 | [凝冰反弹火球](index.html#FrostWard/all)、[掌心许愿星](index.html#WishStar/all) | 16 · 奇幻职业 | [鹿角开花](index.html#BloomFawn/all)、[水晶球预言](index.html#SleepOracle/all) |
| 07 · 四季物语 | [速滑冲刺](index.html#SpeedSkate/all)、[冬日呵手](index.html#WarmMittens/all) | 17 · 游乐街机 | [抓娃娃](index.html#ClawVictory/all)、[扭蛋藏小鸡](index.html#ChickCapsule/all) |
| 08 · 甜点时光 | [擀饼干面团](index.html#RollingPin/all)、[生日吹蜡烛](index.html#CandleWish/all) | 18 · 童话舞台 | [草莓与小狼](index.html#BerryWolf/all)、[玫瑰谢幕](index.html#RoseCurtain/all) |
| 09 · 动物伙伴 | [和柯基握手](index.html#PuppyPaw/all)、[猫头鹰试飞](index.html#OwlFlight/all) | 19 · 海岛奇遇 | [漂流瓶来信](index.html#BottleLetter/all)、[船长破浪](index.html#PirateHelm/all) |
| 10 · 冒险剧场 | [星盾反冲](index.html#StarShield/all)、[开启宝箱](index.html#TreasureChest/all) | 20 · 机关工坊 | [发条小伙伴](index.html#TinFriend/all)、[星徽机甲救援](index.html#StarRescue/all) |

| Q 版动作主题 | 动作示例 | 所属扩展 |
| --- | --- | --- |
| 26 · 近战对决 | [赤拳连击](index.html#PawDrive/all)、[狮锤震地](index.html#LionMaul/all) | Q版 · 运动竞技 |
| 27 · 异能战技 | [冰晶突围](index.html#CrystalRise/all)、[陨星坠击](index.html#StarfallDive/all) | Q版 · 运动竞技 |
| 28 · 疾速挑战 | [卡丁车漂移](index.html#KartSlide/all)、[皮艇竞速](index.html#PaddleSprint/all) | Q版 · 运动竞技 |
| 29 · 赛场绝技 | [排球拦网](index.html#NetBlock/all)、[战绳双甩](index.html#RopeSlam/all) | Q版 · 运动竞技 |
| 30 · 街机闯关 | [跃取金币](index.html#CoinReach/all)、[蹬墙反跳](index.html#WallRebound/all) | Q版 · 运动竞技 |
| 34 · 怪猎 | [居合升刃·岩冠飞龙](index.html#HuntDraw/all)、[登龙兜割·赤鬃牙兽](index.html#HuntHelm/all) | 怪猎 · 动作 |

第 11 个主题还可直接预览[见切开刃](index.html#BladeCounter/all)、[遗迹日盾](index.html#SunBuckler/all)、[掩体换能](index.html#CoverReload/all)、[街机三连击](index.html#ArcadeCombo/all)、[太极云手](index.html#CloudHands/all)、[忍影飞星](index.html#ShadowStars/all)、[裂隙穿梭](index.html#RiftDive/all)、[日轮装甲变身](index.html#SolarKnight/all)。

从[开合跳](index.html#StarJump/all)开始，可在预览页按主题选动作，再选完整播放、进入、循环或收尾。原有主题按帧表播放进入、指定次数的循环和收尾。场景新作按帧表区分单次与循环。单次动作完整播放一遍，可循环的中段默认预览三轮。怪猎动作按帧表完整播放一遍。纯循环只播放本体。打开「全帧」可按图集顺序查看带编号的每一帧，点缩略图定位。手动切换按分包和清单行序播放，只加载当前图集，跳过缺失或无法解码的动作。卸载当前包后回到待机。

构建时合并各包的图集和帧表。上表中的安装目录均位于 `Pet/Extensions/`。每卷不超过 200 MB。下载器按版本清单逐卷校验并合并，在所有图集通过 SHA-256 核对后写入帧表。

当前开发版的桌宠扩展在启动宿主或打开扩展列表时迁入 `Pet/Extensions/`。已存在的同名文件不会被覆盖。遇到文件占用或帧表版本冲突，原文件留在原处。主程序安装和更新只携带 10 张内置图集。

已安装的 `Chibi1`、`Chibi2`、混装主题 `Actions01`～`Actions20` 和旧专用目录保留兼容，无需手工改名。宿主优先读取已安装的新包，过滤重复与已下架的动作。按类别升级或卸载只清理归属该类的旧图集，其他类仍要使用的图集和帧表会保留。导出时优先使用已完整安装的新包。

循环须按[接缝验收规则](Agent.md#6-验收与重画)检查中段首尾的耳位、重心和道具。无法自然接回时，次数填 1，并移出 `@loop` 和持续等待段。

各主题与扩展包的 `actions.tsv` 用 UTF-8 无 BOM、LF 换行，按制表符分九列。依次填写英文标识、列数、帧率、进入帧数、循环帧数、循环次数、收尾帧数、按屏幕位置镜像（0 或 1）和中文名。标识在各包间唯一，文件名为 `RMT_英文标识.webp`。各段顺序排列，末行空位透明，停顿由原画占用多个播放帧表示。原画和清单修改后在仓库根目录执行下列命令。

```powershell
python -B Scripts/SyncPetActions.py --update
python -B Scripts/SyncPetActions.py --check --output Test/output/PetActions
```

场景清单 [scenes.tsv](scenes.tsv) 每行四列，分别为主题名、场景标识、场景名及用逗号分隔的动作标识。第一条命令同步离线预览索引 `actions.js`、下载清单 `Main/Util/PetActionPacks.ahk`、宿主动作及场景表 `Plugins/PetHost/LegacyActions.h` 和分发资源表。变更动作标识或场景顺序后运行 `Plugins/PetHost/build.bat` 重建宿主。第二条检查图集规格与登记内容并在本地生成 ZIP。只打包外设动画时，在第二条命令末尾加 `--packs Mini`。发布脚本使用相同的打包方式。

## 怪猎

[怪猎·交互](Q版/主题/猎装互动/actions.tsv)和怪猎·动作可独立安装。交互包包含 24 组场景，每组 2 个动作。语音、拖动等持续操作按开始和结束衔接，问候等对话从两个动作中选择。Q 版模式只读取普通扩展，怪猎模式只读取猎装互动和狩猎动作，显示全部时两个系列均可参与。

[怪猎动作表](Q版/主题/怪猎/actions.tsv)收录 100 个独立短片。每段时长超过 5 秒，接播不计入单段时长。每条都让若梦兔与一只原创怪物同场，起手、接触和双方反应在同一图集内完成。比如[居合升刃](index.html#HuntDraw/all)先纳刀等岩冠飞龙冲来，迎击穿身后才亮红刃。桌面保持透明，环境通过怪物、道具和地形局部表现。

| 武器 | 招式预览 |
| --- | --- |
| 太刀 | [居合升刃](index.html#HuntDraw/all)、[登龙兜割](index.html#HuntHelm/all)、[樱花铁虫气刃斩](index.html#HuntSakura/all)、[神威居合](index.html#HuntSacred/all)、[见切回斩](index.html#HuntForesight/all)、[水月架势](index.html#HuntMoon/all) |
| 大剑 | [真蓄力斩](index.html#HuntTrue/all)、[大剑肩撞](index.html#HuntTackle/all)、[大剑防御](index.html#HuntGuard/all)、[角力推返](index.html#HuntClash/all)、[相杀上捞](index.html#HuntOffset/all) |
| 片手剑 | [下坠盾击](index.html#HuntBash/all)、[灭·昇龙击](index.html#HuntUpper/all)、[滑行斩](index.html#HuntSlide/all)、[盾击三连](index.html#HuntKnock/all) |
| 双刀 | [双刀乱舞](index.html#HuntTwin/all)、[铁虫斩丝](index.html#HuntSpin/all)、[鬼人空舞](index.html#HuntVault/all)、[螺旋斩](index.html#HuntSpiral/all)、[胧翔避爪](index.html#HuntShroud/all) |
| 大锤 | [蓄力上捞](index.html#HuntLift/all)、[天地大冲撞](index.html#HuntCrater/all)、[水面击](index.html#HuntParry/all)、[铁虫回旋攻击](index.html#HuntMill/all) |
| 狩猎笛 | [震打回响](index.html#HuntEcho/all)、[旋律拍击](index.html#HuntSlap/all)、[共鸣音珠](index.html#HuntBead/all)、[笛身敲打](index.html#HuntSmash/all) |
| 长枪 | [防反突刺](index.html#HuntLance/all)、[锚泊蓄能](index.html#HuntAnchor/all)、[盾牌冲锋](index.html#HuntCharge/all)、[精准防御十字扫](index.html#HuntSweep/all)、[流转突刺](index.html#HuntZig/all) |
| 铳枪 | [全弹发射](index.html#HuntShell/all)、[爆风突进](index.html#HuntJet/all)、[地裂斩](index.html#HuntHeat/all)、[冷却斩](index.html#HuntHail/all)、[防御装填](index.html#HuntReload/all) |
| 斩斧 | [零距离解放](index.html#HuntZero/all)、[飞翔龙剑](index.html#HuntSoar/all)、[金刚连斧](index.html#HuntGambit/all)、[突进纵斩](index.html#HuntOverhead/all) |
| 盾斧 | [盾斧超解](index.html#HuntBurst/all)、[完全充能反击](index.html#HuntPhial/all)、[高压属性斩](index.html#HuntSwordBoost/all)、[高压回填斩](index.html#HuntSaw/all)、[击斧跳跃](index.html#HuntHopper/all) |
| 操虫棍 | [降龙俯冲](index.html#HuntDive/all)、[猎虫采红](index.html#HuntExtract/all)、[突进回旋斩](index.html#HuntRound/all)、[飞圆斩](index.html#HuntTwister/all) |
| 弓 | [龙之箭](index.html#HuntBow/all)、[闪身箭斩](index.html#HuntDodgebolt/all)、[飞翔瞪射](index.html#HuntAerial/all)、[刚射绝](index.html#HuntStunShot/all) |
| 轻弩 | [起爆龙弹](index.html#HuntMine/all)、[扇旋跳跃](index.html#HuntFan/all)、[垫步速射](index.html#HuntSidestep/all)、[扇旋移动](index.html#HuntFlank/all) |
| 重弩 | [机关龙弹](index.html#HuntHeart/all)、[反制射击](index.html#HuntCounterShot/all)、[狙击龙弹](index.html#HuntSnipe/all)、[重弩近身攻击](index.html#HuntHilt/all) |

| 参考作品 | 场景与预览 |
| --- | --- |
| 世界 | [林地采蜜](index.html#HuntHoney/all)、[泥沼洗甲](index.html#HuntWater/all)、[洞穴光苔](index.html#HuntLight/all) |
| 荒野 | [红砂角蜥弱点](index.html#HuntFocus/all)、[钩索摘果](index.html#HuntFruit/all)、[营地遇袭](index.html#HuntTent/all) |
| 崛起 | [翔虫受身](index.html#HuntFall/all)、[操龙急转](index.html#HuntRein/all)、[团子试吃](index.html#HuntDango/all) |
| 曙光 | [神威居合](index.html#HuntSacred/all)、[沙地螺旋斩](index.html#HuntSpiral/all)、[铁虫斩丝](index.html#HuntSpin/all) |
| 冰原 | [飞翔爪上身](index.html#HuntClaw/all)、[全弹撞冰壁](index.html#HuntWall/all)、[暖炉解冻](index.html#HuntThaw/all) |

狩猎按 [武器和情景分组](hunt-groups.tsv) 排列，每个动作只登记一次。奇幻冒险按主题内的帧表顺序衔接。自动播放优先播完本场景，缺少后续图集时只从已安装的同包入口中选择。

## Q 版播放标签

每个情景只查一个标签。动画可以有多个标签，在每次抽选中只占一个名额。通用标签只在普通空闲时触发，未标注的动作不会自动加入。各时段按本地时间计算，左端包含、右端不含。每个时段只在第一次达到空闲门槛时使用专属标签，即使缺包也不补播。

| 空闲情景 | 标签 | 可选入口 |
| --- | --- | --- |
| 11:00～13:00、18:00～20:00 | `Meal` | 开饭啦、一起喝茶 |
| 13:00～14:00 | `Lunch` | 趴着看书、读书时光、午后小憩 |
| 22:00～次日 06:00 | `Night` | 趴着看书、一起观星、打瞌睡 |
| 其余空闲机会 | `General` | 明确标注通用的独立动作与完整场景 |

[tags.tsv](tags.tsv) 使用 UTF-8 无 BOM、LF 换行，按制表符分列。第一列为入口 ID，第二列为逗号分隔的标签。例如 `Read` 标有 `General,Lunch,Night`，`Mood1` 标有 `Double1,Double3`。日常连播填写 [scenes.tsv](scenes.tsv) 的场景 ID，内部片段不单独抽选。持续互动另填第三列片段顺序、第四列正常收尾，等待时只循环最后一段的中段。`@loop` 列出允许中键持续点播、自动播放可延长的片段。天气、体感和负载标签通常与动作 ID 相同，雨靴踩水和雨滴落掌共用 Rain，按帧表轮数播放，只在对应情景触发。

变更标签后运行 `python -B Scripts/SyncPetActions.py --update` 和 `Plugins/PetHost/build.bat`。标签随宿主编译，现有扩展不必重新下载。触发条件、优先级和恢复规则见[桌宠动画播放设计](../Docs/桌宠动画播放设计.md)。

## 天气、身体状态与电脑负载

更新「Q版 · 桌面互动」即可使用下列动作。预览和实机使用相同图集，可循环的中段审片时播放三轮。

| 情景 | 触发条件 | 动画 |
| --- | --- | --- |
| 下雨、下雪、天晴 | 在桌宠对话中说「外面下雨了」「下雪了」「天晴了」，或在开启在线功能并允许定位时自动查询 | [雨靴踩水](index.html#RainBoot/all)、[雨滴落掌](index.html#Rain/all)、[捧雪轻吹](index.html#Snow/all)、[迎光舒展](index.html#Sunny/all) |
| 天冷、天热 | 说「今天好冷」「好热啊」，或查询到气温 ≤ 5 °C、≥ 30 °C | [搓手哈气](index.html#WarmHands/all)、[抱肩打颤](index.html#Cold/all)、[西瓜扇消暑](index.html#Hot/all) |
| 感冒、饥饿 | 说「我感冒了」「肚子好饿」。饭点的饥饿提示还可接开饭或喝茶 | [手帕喷嚏](index.html#Sick/all)、[空碗讨饭](index.html#EmptyBowl/all)、[肚子咕咕](index.html#Hungry/all) |
| CPU、GPU 忙碌 | 系统 CPU 或最忙的 GPU 引擎连续三个 5 秒采样区间占用 ≥ 95%，降到 80% 以下后才可再次触发 | [芯片烫手](index.html#CpuBusy/all)、[显卡大风](index.html#GpuBusy/all) |

开启在线功能且 Windows 允许定位时，桌宠会向 Open-Meteo 发送保留一位小数的经纬度查询天气。关闭定位后仍可通过对话触发天气动作。雨雪优先，其次判断冷热，晴天只在白天触发。每 45 分钟更新，同样的天气至少间隔 3 小时。隐藏桌宠或将频率设为 0 时，暂停查询和负载采样。

## Q 版互动与连播

[场景新作](index.html#scene-actions/all)收录 231 个动作。点下表中的场景名可从第一段开始联播，单次片段播一遍，可循环片段进入一次、中段三轮、收尾一次，最后停在末帧。「全帧」按图集顺序列出画格，点击可定位。旧动作作为前作接入时不重复计数。

| 主题 | 场景 | 扩展 |
| --- | --- | --- |
| 31 · 桌面互动 | [点击回应](index.html#scene/Touch/all)、[小情绪](index.html#scene/Mood/all)、[处理任务](index.html#scene/Task/all)、[执行指令](index.html#scene/Cmd/all)、[拖拽移动](index.html#scene/Drag/all)、[语音唤醒](index.html#scene/Wake/all)、[语音输入](index.html#scene/Hear/all)、[语音回答](index.html#scene/Speak/all)、[对话回答](index.html#scene/Chat/all)、[思考任务](index.html#scene/Think/all)、[消息通知](index.html#scene/Alert/all)、[晴雨飘雪](index.html#scene/Weather/all)、[冷暖关怀](index.html#scene/Comfort/all)、[能量告急](index.html#scene/Energy/all)、[早安问候](index.html#scene/SaluteHi/all)、[欢迎回来](index.html#scene/HomeAgain/all)、[出门道别](index.html#scene/Farewell/all)、[收到感谢](index.html#scene/Grateful/all)、[听到夸奖](index.html#scene/Compliment/all)、[鼓劲加油](index.html#scene/RootFor/all)、[低落安慰](index.html#scene/BlueMood/all)、[生日祝福](index.html#scene/BirthdayWish/all)、[口渴补水](index.html#scene/Thirsty/all)、[晚安道别](index.html#scene/SleepWell/all) | Q版 · 桌面互动 |
| 32 · 相伴时光 | [一起学习](index.html#scene/Study/all)、[一起听音乐](index.html#scene/Listen/all)、[一起看电影](index.html#scene/Cinema/all)、[一起工作](index.html#scene/Work/all)、[一起画画](index.html#scene/Draw/all)、[一起唱歌](index.html#scene/Sing/all)、[一起跳舞](index.html#scene/Dance/all)、[一起喝茶](index.html#scene/Tea/all)、[一起园艺](index.html#scene/Garden/all)、[一起观星](index.html#scene/Stars/all) | Q版 · 桌面互动 |
| 33 · 悠闲日常 | [读书时光](index.html#scene/ReadTime/all)、[玩游戏](index.html#scene/Game/all)、[桌边跑酷](index.html#scene/Parkour/all)、[开饭啦](index.html#scene/Meal/all)、[日常锻炼](index.html#scene/Fit/all)、[小池垂钓](index.html#scene/Fish/all)、[修理工坊](index.html#scene/Fix/all)、[午后小憩](index.html#scene/Nap/all)、[照顾小狗](index.html#scene/Pup/all)、[折纸冒险](index.html#scene/Origami/all) | Q版 · 休闲生活 |
| 35 · 手作生活 | [陶艺小铺](index.html#scene/Pottery/all)、[阳光洗衣](index.html#scene/Laundry/all)、[爆米花摊](index.html#scene/PopCorn/all) | Q版 · 休闲生活 |
| 36 · 体能挑战 | [彩带体操](index.html#scene/RibbonGym/all)、[踏板训练](index.html#scene/BoxStep/all)、[哑铃挑战](index.html#scene/ClubBell/all) | Q版 · 运动竞技 |
| 37 · 秘境探索 | [雷云祭坛](index.html#scene/RuneDrum/all)、[冰晶花园](index.html#scene/IceSeed/all)、[浮空宝匣](index.html#scene/SkyKey/all) | Q版 · 奇幻冒险 |
| 38 · 猎装互动 | [点击回应](index.html#scene/RangerTouch/all)、[小情绪](index.html#scene/RangerMood/all)、[处理任务](index.html#scene/RangerTask/all)、[执行指令](index.html#scene/RangerCmd/all)、[拖拽移动](index.html#scene/RangerDrag/all)、[语音唤醒](index.html#scene/RangerWake/all)、[语音输入](index.html#scene/RangerHear/all)、[语音回答](index.html#scene/RangerSpeak/all)、[对话回答](index.html#scene/RangerChat/all)、[思考任务](index.html#scene/RangerThink/all)、[消息通知](index.html#scene/RangerAlert/all)、[晴雨飘雪](index.html#scene/RangerWeather/all)、[冷暖关怀](index.html#scene/RangerComfort/all)、[能量告急](index.html#scene/RangerEnergy/all)、[早安问候](index.html#scene/RangerSaluteHi/all)、[欢迎回来](index.html#scene/RangerHomeAgain/all)、[出门道别](index.html#scene/RangerFarewell/all)、[收到感谢](index.html#scene/RangerGrateful/all)、[听到夸奖](index.html#scene/RangerCompliment/all)、[鼓劲加油](index.html#scene/RangerRootFor/all)、[低落安慰](index.html#scene/RangerBlueMood/all)、[生日祝福](index.html#scene/RangerBirthdayWish/all)、[口渴补水](index.html#scene/RangerThirsty/all)、[晚安道别](index.html#scene/RangerSleepWell/all) | 怪猎 · 交互 |

- 在桌宠对话中说「早安」「我回来了」「我出门了」「谢谢」「你真棒」「加油」「我好难过」「生日快乐」「我渴了」「晚安」，每类随机回应一个动作，每类有三个候选。
- 安装「Q版 · 桌面互动」后，点击头顶、面颊、手边或脚边会得到不同回应。在回应结束前再点同一处，重复摸头或击掌会开心起跳，重复戳脸会叉腰赌气，重复点脚会眼泪打转。拖动时从提起接到摆腿，松手落地。中键可单独点播各段。
- 宏连续运行 300 毫秒后接令。任务、对话和语音动画跟随操作阶段，提醒来自警告、倒计时和新活动。进行中的业务每 20 秒同步一次。60 秒未收到更新时退出动画，不影响业务。只有正在前台的动作正常完成时才播对应收尾。
- 日常动作共用最近 8 个入口的记录，每次连播上限为 75 秒。缺必要片段时排除整组，旧包只有可独播的前作时仍可播放。打断后放弃日常连播，仍在进行的业务恢复最新阶段的中段，持续点播按原进度恢复。

## 本地播放

双击 [index.html](index.html) 即可在浏览器中预览，无需联网或启动 RMT。请保留网页和各动作目录的相对位置。

预览页共 594 项。九个扩展合计 588 个动作，其中足球射门分为带球奔跑和射门两项预览。另有待机呼吸、坐姿休息、向左走动、向右走动、赤巾巡林 5 项内置动作。外设动画附加在原有列表末尾，原编号保持不变。

- 「动画筛选」默认只显示未选项目。左右走动分方向查看，带球和射门也可分开查看。Q 版待机可切换外设尺寸，两个尺寸共用一个标记。
- 在风格下拉框中选「新增 Q 版」，可筛选主题 26～38 的 371 个动作。直接打开[新增 Q 版](index.html#new-chibi)时，优先显示未选项。整批标记完后再打开链接，优先显示待调整项，没有待调整项时显示整批动作。
- 选「重绘动作」可复审[耳机摇摆](index.html#BeatSway/all)和[芭蕾展翅](index.html#Arabesque/all)。
- 可按风格、扩展包、主题或名称缩小范围。按 ↑ 或 ↓ 切换，按 1、2、3 分别标记 OK、PASS、待调整。标记后自动移出未选列表。可按 Ctrl + Z 撤销，或进入对应分类修改、取消标记。
- 标记保存在当前浏览器本机，换浏览器或移动网页前可导出 JSON。重绘动作按版本保存标记，旧版标记保留在本机，导入旧 JSON 不会覆盖重绘版评分。标记只用于筛选，不会删图或改变安装包、随机播放范围。
- 「播放编排」可检查单个片段、双动作衔接或场景联播。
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
- 原有动作的路径、网格和时间参数由 [Pet.cpp](../Plugins/PetHost/Pet.cpp) 定义。主题动作由宿主读取各包的 `actions.tsv`，修改本说明不影响播放。

## 动画缓存

预览页保留全部帧号和定位入口，只为可视区域及其附近的缩略图分配完整画布。滚动离开时回收缩略图像素，切换动作时释放不用的图集。

PetHost 只读映射 WebP 文件，解码完即解除映射。除趴读的局部图集外，宿主按已解码的整行画格分块，及时归还用完的内存页。每块为 10 × 10 像素，同一图集内内容完全相同的图块只存一份。重复帧共享图块索引，独立图块不超过 65,536 个时采用 16 位索引。图块按行压缩，跳过全零像素，整行不透明时省略透明度通道，半透明边缘保留预乘颜色和透明度。播放时，主桌宠和外设各自复用一张工作位图，仅更新变化的图块。切换图集时整帧重建，透明像素也会覆盖。帧序、时长、视线跟随和外设镜像沿用原有规则。

打瞌睡和熟睡一起加载，进入熟睡后释放打瞌睡的图块。回到待机时释放扩展动作。图集变动后，使用 `Scripts/SyncPetActions.py` 同步扩展包大小和文件摘要。

## Idle · 待机呼吸

| 资源 | 网格 | 帧号 | 每帧 | 片段时长 |
| --- | --- | --- | --- | --- |
| [RMT_idle_Pink.webp](Idle/RMT_idle_Pink.webp) | 6 × 3 | 本体 1～18 | 83、84、83 ms 循环（12 FPS） | 1.5 秒 |
| [RMT_Idle_V2_Blink_12-14.webp](Idle/RMT_Idle_V2_Blink_12-14.webp) | 3 × 1 | 替换本体 12～14 | 83、83、84 ms | 0.25 秒 |

主桌宠使用上表的待机和眨眼图集，外设迷你桌宠沿用相同的待机节奏。Q 版原始帧为 384 × 448，按脚底锚点等比缩放后放入 300 × 300 的透明帧。主桌宠待机时，鼠标靠近约 0.5 秒后，小兔持续注视光标，移远后视线回正。

**视线跟随**由主桌宠在运行时从当前睁眼帧提取左右虹膜和高光，按鼠标方向平移，在眼眶内合成。眼白和被眼睑遮住的虹膜上缘由程序补色。更换原画时同步校准 Pet.cpp 的 eyeCenters 和 IrisLayer 遮罩。

**眨眼**每 4.5 秒一次。前两轮全程睁眼，第三轮仅替换第 12～14 帧，时长不变。替换期间继续计算注视方向，第 15 帧恢复绘制视线偏移。网页默认展示完整的三轮。

## Idle · 晕头转向

安装「Q版 · 桌面互动」后，Q 版主桌宠待机时不用按键，沿同一方向围绕脸部连续转约两圈即可触发。顺逆时针均可，星星和眼中的螺旋随方向旋转。拖动、按住桌宠、显示对话气泡、执行宏和播放其他动作时不累计圈数。中键可随时切换到下一个动作，外设不触发。

[RMT_Dizzy.webp](Idle/RMT_Dizzy.webp) 使用 4 × 8 网格，单帧 300 × 300，按需加载。每秒播放 24 帧，开头和结尾各用 4 帧眨眼，中间播放四轮。自动回到待机后释放图集，间隔 1.2 秒再重新计圈。

## Read · 趴着看书

主桌宠按需加载 [RMT_Read_Loop.webp](Read/RMT_Read_Loop.webp)，V15 趴姿中双腿放平，只轻轻低头和眨眼。每秒 24 帧，退出时释放图集和工作帧，回到待机时恢复鼠标跟随。外设不加载此动作。网页可选择「趴着看书」或用双动作衔接检查待机切换。

看书图集为 320 × 3824。左上角是 300 × 300 底图，从第 304 像素行（从 0 计）起按两列排放 40 张 160 × 176 的局部图。播放时按顺序覆盖工作帧的 (48, 32) 区域，透明像素也要覆盖。替换素材时同时更新 Pet.cpp 的 `Reading::timeline` 和 index.html 的 `readTimeline`。

## Iaido · 居合斩

[居合斩](Iaido/RMT_Iaido_Loop.webp) 使用 8 × 12 网格，单帧 300 × 300，24 FPS。小恶魔扑击时，若梦兔拔刀反击，击退怪物后快速收刀。每轮开始时按桌宠中心所在显示器的工作区判断方向。左半屏和正中向右出刀，右半屏水平镜像，拖动后下一轮重新判断。关键姿势保持数帧，出刀和命中时快速切帧。随动漫扩展 2 安装。卸载当前动画时回到待机，卸载其他动画不打断播放。

## Soccer · 足球射门

动漫扩展 1 包含[带球奔跑](Soccer/RMT_Run_Loop.webp)和[射门](Soccer/RMT_Shoot.webp)。两张图均为 300 × 300 单帧，24 FPS，分别为 4 × 4 和 8 × 6 网格。每次带球跑 5 轮再射门 1 次，全程共 128 帧，按整轮选择方向。缺少任一片段时跳过此动作。网页预览可组合带球奔跑 5 轮和射门 1 轮。

## Doze · 抱膝打瞌睡

扩展原画 [RMT_Doze_Loop.webp](Doze/RMT_Doze_Loop.webp)，网格 6 × 10，单帧 300 × 300，12 FPS。抱膝坐姿保持不动，眼皮缓缓合上，又勉强睁开。连续 6 轮后直接播放熟睡。外设不加载此动作。

## Sleep · 呼呼睡觉

[RMT_Sleep_Loop.webp](Sleep/RMT_Sleep_Loop.webp) 为 6 × 6 网格，单帧 300 × 300，12 FPS。全程闭眼，头部和肩膀随呼吸轻微起伏。两张图随「Q版 · 休闲生活」安装。宿主仅从安装目录加载，任一张缺失或解码失败时跳过整组。卸载时退出睡觉动作。网页可分别预览两段，或用双动作衔接将 A 设为打瞌睡 6 轮、B 设为呼呼睡觉。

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

原画提示词、六行分镜、切帧工具、三轮预览及验收流程见 [逐帧动画制作手册](Agent.md)。

1. 保留文件名、网格、脚底锚点和透明背景。看书使用上文的局部图集，其余整图宽高分别为列数和行数乘以单帧边长。
2. 改动帧数或顺序时，同步核对本体时长、进入和退出时长、眨眼索引及呼吸时每帧的眼睛位置。
3. 原有动作的路径或时长变化时，同步更新 `index.html` 和宿主参数。修改宿主后运行 `Plugins/PetHost/build.bat` 重新生成 `PetHost.exe`。首次构建下载并校验 libwebp 1.6.0，使用 VS CMake 和 Ninja 静态编译解码器。
4. 主题动作按[主题动作](#主题动作)一节更新帧表和生成清单。主程序按 `Scripts/PackRMT.ps1` 中的清单打包内置图集，扩展动画单独打包。设定集、预览网页和本清单留在源码目录。
