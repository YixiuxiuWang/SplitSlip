# UI 增量打磨记录

工具：`ReceiptSplitterAppTests/UISnapshotHarnessTests.swift`（dev-only，未设 `UI_SNAPSHOT_OUT` 时自动 skip）。
跑法：
```
TEST_RUNNER_UI_SNAPSHOT_OUT=<dir> TEST_RUNNER_UI_SNAPSHOT_CASES=dark \
xcodebuild -workspace ReceiptSplitterApp.xcworkspace -scheme ReceiptSplitterApp \
  -destination 'platform=iOS Simulator,id=AC33DD4C-7C96-4BB8-B397-838219AE1997' \
  -parallel-testing-enabled NO -only-testing:ReceiptSplitterAppTests/UISnapshotHarnessTests test
```
用例名：`light` / `dark` / `se`(320宽) / `xxl`(超大动态字体)。

**建工具时踩的两个坑**（下次别重走）：
- `ImageRenderer` 遇到 `NavigationStack` 直接崩：`Fatal error: No interface idiom was found`。这些界面都包在 NavigationStack 里，所以 ImageRenderer 这条路走不通。
- 改用 `UIWindow` + `drawHierarchy` 后**截出来全是空白**，因为窗口没挂到真实 scene 上。解法：从 `UIApplication.shared.connectedScenes` 取宿主 App 的 `UIWindowScene` 来建窗口。另外保留了图层渲染兜底（检测到整张同色就退回 `layer.render`）。

---

## R1 — 统一分段控件样式 ✅

**问题**：统计页顶部两个分段控件并排，却是两套视觉语言——「USD/RMB」是自定义绿色胶囊，「周/月」是系统 `.pickerStyle(.segmented)` 的灰色方块。灰色块在这套深色主题里像一块异物，高度和圆角也和旁边对不上。

**改动**：
- 把胶囊分段控件从 `CurrencySegmentedControl` 里抽出来，做成通用的 `PillSegmentedControl<Value: Hashable>`（`Views/Shared/AppTheme.swift`）。支持固定段宽（货币这种等宽缩写）和按文字自适应（中文标签）两种。
- `CurrencySegmentedControl` 变成它的薄封装，**所有既有调用点零改动**。
- `SpendStatsView` 的「周/月」`Picker` 换成 `PillSegmentedControl`，并补了 `.accessibilityLabel("周期")`（原来 Picker 的标题文案被 segmented 样式吞掉了，VoiceOver 读不到）。

**前后对比**：`ui/seg-compare.png`（上=改前灰色系统控件，下=改后绿色胶囊）

**验证**：Core 118 + App 162 全绿。

---

## R2 — 无障碍字号下页头崩坏 ✅

**问题**（AX3 字号实测）：
- **录入页**：右侧的货币切换把标题挤爆，副标题「拍照、上传或手动录入」被压成**一列竖排单字**，标题「记账」和控件重叠。
- **统计页**：整行横向溢出，标题「统计」左侧被切掉，两个分段控件跑出屏幕，「周/月」文字完全看不见。

**改动**：新增 `AdaptiveHStack`（`AppTheme.swift`）——常规字号是 HStack，无障碍字号自动换成 VStack。用 `AnyLayout` 切换而不是 if/else 两套子树，子视图身份不变，动画和焦点不会跳。录入页页头、统计页控件行都换用它。

**注意**：容器内不要用 `Spacer()`（竖排时会把内容顶开），改成让需要撑开的子视图自己加 `.frame(maxWidth: .infinity, alignment: .leading)`。

**前后对比**：`ui/stress/record-xxl.png`、`ui/stress/stats-xxl.png`（改前） vs `ui/stress2/`（改后）

## R3 — 英雄卡金额从数字中间断行 ✅

**问题**：账本页英雄卡的「共收/共付」在 AX3 下断成 `$26.` / `30` 和 `$12.4` / `0`。**钱从数字中间断行是硬伤**，读者会误读金额。

**改动**（`LedgerView.swift`）：
- 金额 `Text` 加 `.lineLimit(1)` + `.minimumScaleFactor(0.6)`——宁可缩字号也要保持一行完整。
- 「共收/共付」这对统计也换成 `AdaptiveHStack`，超大字号下上下堆叠，各自有完整宽度。
- 顺手把容器里的 `Spacer(minLength: 0)` 换成 `.frame(maxWidth:.infinity, alignment:.leading)`（同 R2 的原因）。

**前后对比**：`ui/hero-compare2.png`（上=断行，下=完整）。常规字号无变化：`ui/hero-normal-compare.png`。

**验证**：Core 118 + App 162 全绿。

## R4 — 已结清的 $0.00 显示成正数绿 ✅

**问题**：`AppTheme.amountColor(minorUnits:)` 写的是 `minorUnits < 0 ? negative : primary`，**零跟着正数走绿色**。于是账本里「已结清」的人余额 `$0.00` 是绿的，而绿色在这套语言里代表「别人欠我」——看起来像还有人欠钱。

**改动**：零改为中性灰（`AppTheme.muted`）。绿=别人欠我 / 红=我欠别人 / 灰=已结清。`AmountFormatter.signed` 对零本来就不带符号，两边现在一致了。影响 4 个调用点（账本列表、人员卡、人员明细的余额与流水），语义全都是「有符号余额」，零在哪儿都该是中性的。

**前后对比**：`ui/zero-compare.png`（上=绿色，下=灰色）

## R5 — 补齐剩余的系统灰色分段控件 ✅

R1 只换了统计页，`grep` 发现还漏了两处：
- `SettingsView` 的「默认货币」→ 换成 `CurrencySegmentedControl`（顺手删掉因此不再使用的 `currencyPickerWidth`）
- `LedgerView` 账单列表的「币种」筛选（全部/USD/RMB）→ 换成 `PillSegmentedControl`

现在**全 App 没有任何 `.pickerStyle(.segmented)`**，分段选择只有一套视觉语言。

**前后对比**：`ui/settings-compare.png`

**验证**：Core 118 + App 162 全绿。

---

# 收尾状态

改动文件：
- `Views/Shared/AppTheme.swift`（新增 `PillSegmentedControl`、`AdaptiveHStack`；`amountColor` 零值语义）
- `Views/Ledger/SpendStatsView.swift`、`Views/Record/RecordView.swift`、`Views/Ledger/LedgerView.swift`、`Views/Settings/SettingsView.swift`
- `ReceiptSplitterAppTests/UISnapshotHarnessTests.swift`（新增快照工具）+ pbxproj 注册

**没动** OCR 那部分（`MLKitReceiptOCRService` / `MultiScaleAmountMerger` / `SuspectAmountDetector` 等），未提交 git。

## R6 — 英雄卡配色跟全局语义色矛盾 ✅

**问题**：账本页英雄卡「净额为正」用暖珊瑚橙、「为负」用冷青蓝，原注释写的理由是
「两个色温拉开、且都不是那身鼠尾草绿」。但这样**同一个含义在同一屏上有两套颜色**：
净额为正时英雄卡是橙的，下面 Alex 那行的 `+$26.30` 却是绿的；净额为负是蓝的，
Mia 那行却是红的。「别人欠我」一会儿橙一会儿绿，颜色语言自相矛盾。
而且那块橙色是整屏唯一跟主题脱节的东西——标签栏、胶囊、金额全是绿的。

**改动**（`LedgerView.heroGradientColors`）：正数走绿系
（`#41705F` → `#4FBF9B`），负数走玫红系（`#B34E68` → `#E4707F`），
跟 `AppTheme.amountColor` 同源。正负两个色相差得够远，一眼还是分得清。

## R7 — 头像的角向渐变外环 + 彩色外发光 ✅

**问题**：`PersonAvatar` 是三层：角向渐变外环（亮暗交替）、内圈线性渐变、
再加一圈同色外发光。这是 2015 年前后的拟物味道，摆在这套扁平卡片里显得脏。

**改动**：只留一层柔和线性渐变（保住立体感），加一道内白描边把边缘咬干净，
阴影换成很轻的中性色。

## R8 — 卡片阴影一层大而糊 → 两层 ✅

**问题**：`AppCardModifier` 只有一层 `radius: 22, y: 12` 的大阴影，
边缘化得没有形，一堆卡片叠在一起就是一片灰蒙蒙。

**改动**：改成两层——近的 `radius: 3, y: 1` 负责把卡片边缘从背景里咬出来，
远的 `radius: 16, y: 8` 柔和托底。圆形按钮的阴影同样处理。

## R9 — 录入页圆钮没有质感 ✅

**问题**：主钮是一整块死平的实色圆盘，直径 152pt，平铺开来很没体积；
次钮是白底 + 一圈发丝描边，而它背后也是浅色，几乎看不出是个按钮。

**改动**（`CircularIconButton`）：主钮换同色系斜向渐变（仍是一个色相，只是有了体积），
次钮换淡青填充。两者都加内侧浅白描边 + 两层阴影。

## R10 — 录入页首屏头重脚轻 ✅

**问题**（原「还看到但没动的」第 2 条）：内容全堆在顶上，下面空掉快一半。

**改动**：`GeometryReader` + `minHeight: proxy.size.height`，
再用两个 `Spacer` 把三个圆钮吊在剩余空间中间、草稿卡沉到底部。
用 minHeight 而不是固定高度，内容变长时照常滚动。

**顺带修的**：统计页切到「冰箱」时，若账本还没有小票，显示的仍是花费那半的空态文案
（「还没有花费数据…会显示花费、趋势和排行」）。改成先判断在哪一半再谈空不空，
冰箱那半有自己的空态。

## R11 — 账本页改成深色英雄卡 ✅

**问题**：整个 app 每一页都是同一个结构（大标题 → 胶囊 → 一摞白圆角卡），
通篇浅薄荷配浅白，对比度天生就低，**没有任何一个记得住的视觉锚点**。
不难看，但换个图标就是另一个 app。

**改动**（`LedgerView.heroPanel`）：把标题、操作、货币、净额收进一块深林绿卡，
整页只有这一块深色。金额 44pt、等宽数字。原来的 `header` + `heroCard` 两段合并。

**几次来回定下来的东西**：

1. **先做的满幅出血到状态栏，退回了。** 状态栏文字跟随系统是深色，压在深绿上看不清，
   而单独反转某一页的状态栏得下沉 UIKit，不值当。改成四角全圆 + 左右内缩的
   悬浮深色卡——读起来是「刻意做成一块卡」，不是「出血没做到位」。
2. **第一版用力过猛。** 霓虹薄荷（`#5FE0B0`）+ 52pt + 重投影 + 近乎发黑的底，
   叠在一起就在喊。收成 44pt、投影减半、底色提一档。
   还有一条容易忽略的：**强调色在同一块卡里出现了两次**（金额 + 进度条），
   等于两个焦点谁也不突出——进度条改回白色。
3. **绿字压在绿底上是串色。** 在饱和度上来回调都不对，因为方向错了：
   同一个色相挨在一起，亮度差再大也糊，边缘发虚。最终两档都走**浅色系**
   （正 `#EDF7F1` 带一丝绿的白 / 负 `#F4BCC6` 浅玫瑰），靠明度拉开而不是色相。
   正负本来也不只靠颜色扛——有标签、有 `+/−` 号、下面每行还是绿/红。

**测试**：补了 `ledger-negative` 快照用例。负数是另一条配色分支，
之前只渲正数等于只测了一半。

## R12 — 账单行：分类图标 + 日期/金额做成标签 ✅

**问题**：最近账单每一行都是同一个 `doc.text` 图标——**一列长得一模一样的图标
等于没有图标**，白占一个位置。日期当副标题、金额飘在右边，两个都是「这一笔的元数据」
却分在两处。

**改动**：
- 图标改用 `ReceiptCategory.symbolName`（本来就有，只是账单行没用上），
  再补一层 `AppTheme.categoryColor` 的分类色——图标只给形状区分，加颜色扫得更快。
  取值全部来自既有调色板，不引入新色相。
- 日期和金额排成一行胶囊：日期用中性灰，金额用分类色的浅底 + 等宽数字。

**关于 emoji**：用户问过要不要用 emoji 或自绘 SVG。`symbolName` 的注释里
早就写了理由，仍然成立——SF Symbol 能跟着 tint、深色模式、动态字号走，
emoji 是固定多彩的，压在这套克制的灰绿里会很跳，而且不同 iOS 版本长得还不一样。

## R13 — 深色英雄面板铺到四个 tab ✅

**问题**：R11 只改了账本页，另外三个 tab 还是老页头。一个页面特殊 = 那个页面显得突兀，
不是「有设计」。

**改动**：把账本页那套抽成共用组件放进 `AppTheme.swift`——
`HeroPanel`（渐变、圆角、内外边距、投影都在这里定）、`HeroPanelTitle`、
`HeroCircleButton`、`DarkSegmentedControl`（`DarkCurrencyPicker` 变成它的薄封装）。
四个 tab 全部改用：

| 页 | 面板里装什么 |
|---|---|
| 账本 | 标题 + 导出/加人 + 货币 + 净额 + 共收共付 + 进度条 |
| 记账 | 标题 + 货币 |
| 统计 | 标题 + 花费/冰箱 + 货币 + 周/月 |
| 设置 | 标题 |

**一个布局细节**：四个页面的内容 `VStack` 都带 `.padding(.horizontal, 24)`，
而 `HeroPanel` 自己带 16pt 内缩。所以页头要 `.padding(.horizontal, -24)` 抵掉外层，
否则会内缩两次、比别的页窄一截。

**为什么抽组件而不是各页抄一遍**：这轮光强度就来回调了三次
（出血退回、用力过猛、绿压绿串色）。四份拷贝意味着每次调四遍，必然调漏。

## R14 — 建立排版/间距尺度，组件不再各自现编 ✅

**问题**：组件看着「不成熟」的根因不是哪一处丑，是**没有尺度**。
光统计页「本周花费」那一张小卡里就有五种字体处理
（`.caption.semibold` / 40pt rounded / `.subheadline.semibold` / `.caption` / …），
间距是 14 / 18 / 3 / 22 这些随手数。单看都不算错，凑一起就散。

**改动**（`AppTheme.swift`）：
- 语义字体档位：`metricDisplay` / `metricLarge` / `metricSmall` / `cardTitle` /
  `rowTitle` / `fieldLabel` / `supporting`。金额一律 rounded + 等宽数字。
- 间距尺度 `Space.xs/sm/md/lg/xl/xxl` = 4/8/12/16/20/28。
- 新组件 `MetricStrip`：发丝分隔线均分的指标带。

**样板**：统计页「本周花费」卡重排成「标题块 → 分隔线 → 均分指标带」。
原来底部三个附属数字是「左一个 + Spacer + 右边竖排两个」，各自为政、
没有对齐关系。顺带把 `comparisonLabel` 拆成只算文本+颜色的 `percentDelta`
（原来那个自带排版，塞不进均分格子），旧函数删掉。

## R15 — 把调色板真正用起来，而不是通篇一个绿 ✅

**问题**：调色板里有六个色，全 app 基本只用了主题绿。

**先修的重复**：分类配色写了两遍（统计页一份、账单行一份，映射一模一样）。
并成 `AppTheme.categoryColor` 一处——这类重复正是「组件各写各的」的症状。

**改动**：
- **设置页六个 section 六个色**。这是最该上色的地方：section 彼此无关、
  需要快速定位，颜色在这儿是**导航线索**不是装饰。
- **冰箱页四张卡各给身份色**（新组件 `CardHeader`：色块图标 + 标题 + 右侧附注）。
  青绿=冰箱、主题绿=时间轴、暖橙=蛋白质、紫=营养数据。
- **身份色贯穿到图里**：蛋白质卡原来卡头是橙的、主数字是橙的，图却是薄荷绿，
  三者对不上。`ProteinTrendChart` 加 `tint` 参数，一张卡才是一个整体。

**分寸**：这些色都是**搭在主题绿上，不是取代它**——页面底色、控件、
标签栏、按钮仍然是那身绿，各卡的色只落在头部图标和主数字上。
取值全部来自既有调色板，不新增色相。

**已经在用调色板的**（这轮才发现，不用改）：分类排行圆环、账单行图标、
冰箱时间轴（每商品一个稳定色）、人员头像、商家排行（每名次一个色）。

## R16 — 调色板落地到剩余主流程 ✅

延续 R15，把「颜色要编码信息」这条铺完：

- **空态**（`EmptyStateView` 加 `tint`，改一处提升所有调用点）：
  统计空态=蓝、没有待结清=青绿、账单已删除=中性灰。
  原来通篇一个绿，跟它所在的那张卡毫无关系。
- **录入页三个方式三个色**：拍照=主题绿（默认路径，保持主色）、
  上传=蓝、手动=紫。靠颜色形成肌肉记忆，跟设置页六个 section 一个道理。
  `CircularIconLabel`/`CircularIconButton` 加 `tint` 参数。
- **结算总览 CTA 换蓝**：下面每一行的绿/红都是「一笔钱」的语义，
  而这里是个**导航动作**。同色会让它读起来像又一条余额。

**分寸没变**：底色、标签栏、主按钮、深色英雄面板仍然是主题绿。
换色的都是「彼此无关、需要快速区分」的东西——section、录入方式、
不同性质的动作。语义色（绿=别人欠我 / 红=我欠别人）一处没动。

## R17 — 校对页分节加卡头 + 修好字段缩进 ✅

**卡头**：「项目」「汇总」「小费」「未归类金额行」四个分节标题原来是光秃秃的
`Text`，换成 `CardHeader`（色块图标 + 标题）。颜色按「这一节在讲什么」分：
项目=主题绿（主体）、汇总=蓝（算出来的）、小费=暖橙（钱的补充）、
未归类=玫红（要处理的）。

**字段缩进**（原「还看到但没动的」第 1 条，现已解决）：
「商家/日期」用 `TextField`、「付款人/分类」用 `Picker(.menu)`，
后者自带左内边距，四行标签对齐、值却差一截。

当时列为待定，是因为设想的修法是**换掉 Picker**（改自定义 `Menu` + 自绘标签），
那会动到付款人选择这个核心交互，而快照点不了菜单、验证不了行为。

**换了个思路**：不动 Picker，只用 `MenuPickerAlignment` 把它自带的左内边距
用负边距抵掉。纯视觉偏移、零交互改动、一行代码、随时可撤。
无障碍 XXL 字号下也对齐——负边距是固定值，而 Picker 的内边距同样不随字号缩放。

**残留**：`分类` 那行的值前面还有个 Label 图标，起始位置比另外三行仍偏右几 pt。
再往下抠就要给每种控件配不同的补偿值了，收益不抵复杂度，停在这。

## R18 — 新写的几个界面补上尺度 ✅

冰箱页、商品档案页是赶出来的，当时还没有 `Space`/字体尺度，间距全是随手数。
把命中档位的 12 处换成尺度常量。

**没硬凑**：时间轴里的 `dayWidth` / `rowHeight` / `barHeight` 是几何尺寸不是间距，
按语义就该独立取值，没动。

## R19 — 分账页刻意不动 ✅（记录一个「不做」的判断）

分账页没有分节标题，它那几处 `AppTheme.primary` 用在保存按钮和选中格子上——
**那是操作色和状态色，不是随手上的绿**。给它套卡头或者换色都是为统一而统一，
反而会削弱「这里能点」的信号。

## R20 — 人员卡合并成一张带分隔线的卡 ✅

**问题**：每人一张浮动白卡，卡与卡的间距和卡内留白差不多，读起来是
「三个不相干的东西」，而它们其实是一份名单。

**改动**：`PersonBalanceCard` 加 `showsCard` 开关（合并时不再自带外壳，
否则卡里套卡、圆角阴影叠两层），外面统一套一张 `.appCard`，行间加分隔线。
分隔线从文字起始处开始、避开头像——通栏分隔线会把头像那一列切断，看起来像表格。

**点击区没有变**：每行仍然是各自的 `NavigationLink`。
按下态从整卡缩放（`CardButtonStyle`）换成行底色高亮（新增 `RowButtonStyle`）——
整卡缩放用在合并卡的某一行上，会看起来像那一行要飞出去。

## R21 — 录入页首屏补上「刚记的」 ✅

（原「还看到但没动的」第 2 条，当时判断为产品决策。）

**没有直接搬「最近账单」过来**——那是账本页的活，照搬只会让录入页变成一个
更差的账本页。这里放的是**「刚扫完那笔落地了没」**：扫完一张票，
第一个念头是确认它记对了，发现错了要能立刻点进去改。

所以只列 3 条、可点进详情，没有搜索、没有「全部」入口——想翻账去账本页。
账本为空时整节不出现，首屏仍然是 R10 那个居中构图。

**复用而不是重画**：`ReceiptRowLabel` 和 `ReceiptDetailView` 从 private 放开，
两处共用同一种账单行（分类色图标 + 日期/金额胶囊）。各画一遍迟早走样。

**快照**：加了 `record-recent` 用例。原来的 `record` 用的是空账本，
新版块在那个状态下根本不出现——两个状态都得渲。

## 还看到但没动的（需要你拍板，都偏审美不偏客观）

1. ~~**账本英雄卡的橙色渐变**~~ —— R6 已处理：那不只是审美问题，是颜色语言自相矛盾。
