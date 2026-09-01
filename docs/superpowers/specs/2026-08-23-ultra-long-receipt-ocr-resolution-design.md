# Ultra-Long Receipt OCR Resolution Design

Date: 2026-08-23

## 2026-08-24 User-Approved Revision (Controlling)

本节是用户于 2026-08-24 明确批准的控制性修订；凡与下文 2026-08-23 首轮“超长票整图 ML Kit 自适应缩放”设计冲突之处，以本节为准。首轮实现仍作为问题演进记录保留，但不再描述超长票的生产路径。

### Empirical decision matrix

在精确 Great Wall corrected fixture（`1369×6385`）上，用相同关键金额带比较得到：

| 引擎与输入 | 结果 | 决策含义 |
|---|---|---|
| ML Kit 整图（包括首轮 8MP 自适应尺度与图像增强探针） | 失败 | 字形细节仍会稳定误读，不能靠金额投票补回。 |
| ML Kit 纵向切片 | 失败 | 切片本身不是充分条件，继续使用 ML Kit 不满足真实样本门禁。 |
| Apple Vision 整图 | `13/14` 关键带 | 明显优于 ML Kit，但仍漏掉一个 CRV 右栏值。 |
| Apple Vision 原图纵向重叠切片 + 行所有权 | `14/14` 关键带 | 唯一通过全部关键带的候选，因此被选为超长票路径。 |

这里的 `14/14` 是用于选型的关键带矩阵，不表示票面上每一个数字都完美。数量、折扣和左栏 CRV 等非验收数字仍可有 OCR 噪声；修订后的真实 bench 只对 13 个商品价格、7 个右栏 CRV 和 `58.88 / 0.77 / 59.65` 共 23 个固定归一化 y 带做逐带唯一性门禁，并单独观察 `You Saved 6.99`。

### Revised production path

- 继续复用 `OCRRecognitionScalePlan.isAdaptive`，严格在长边/短边比值 `> 3` 时进入新路径。Costco `5452/1841≈2.96` 不进入新路径；普通票仍完整执行现有 ML Kit `2500 / 3000 / 3500` 多尺度识别和 `MultiScaleAmountMerger`，其尺寸、诊断和失败行为不变。
- 仅在 adaptive 路径中，以矫正后但未经增强、放大、灰度化或二值化的 prepared source 为输入，改用 Apple Vision 全宽纵向重叠切片。adaptive 路径不运行 ML Kit primary、alternates 或金额 merger。
- 纯切片规划使用单片上限 `4_000_000` 像素：`tileHeight = min(2800, floor(4_000_000/sourceWidth), sourceHeight)`，`overlap = min(600, tileHeight/4)`，`stride = tileHeight-overlap`。起点从 top-origin `0` 按 stride 前进，末片固定锚到 `sourceHeight-tileHeight` 且不重复。Great Wall 的片段严格为 `0/2800、2200/2800、3585/2800`。
- 相邻片所有权边界是重叠区中点，采用左闭右开；边界归后片，最后一片额外拥有整图底端点。先按整条识别行的全局中心决定所有权，再做 token 化，保证一条物理行不会被拆给两片。
- 切片串行运行 `VNRecognizeTextRequest`，配置 `.accurate`、`usesLanguageCorrection=false`、语言 `en-US + zh-Hans`。任一裁剪或 Vision request 错误使整个 adaptive 识别失败，不静默跳片。
- 候选字符串按非空白子串拆分，并以 `VNRecognizedText.boundingBox(for:)` 获取真实 token 四边形。局部 Vision 左下原点坐标映射到整图归一化左下原点：`bottomOffset=(fullHeight-sourceY-tileHeight)/fullHeight`，x/width 不变，y/height 按 `tileHeight/fullHeight` 缩放；slope 来自 token 四边形底边并按相同比例缩放。若任一 token box 意外不可得，保留整条识别行及行框，不丢文字，也不做语义猜测。
- 所有权后仍可能因中心抖动留下跨片重复行；只在不同 tile 之间按高行框重叠去重，保留离自身裁剪边缘更远者，相同距离取更小 tile index。不得按文字、金额、subtotal/total、置信度或业务含义选择。
- adaptive 输出是选中候选 token 的扁平化结果再经 `OCRLayoutSorter.sorted`。诊断必须写明 Apple Vision 纵向重叠切片、片数/尺寸和每片 4MP 上限，不能再声称 adaptive ML Kit primary 尺寸。
- `MultiScaleAmountMerger` 的 canonical-base 安全规则不变；尤其不允许用 subtotal/total 反推或覆盖形式正确的金额。adaptive 路径直接绕过 merger，而不是修改其语义。

### 2026-08-24 approved currency-glyph boundary

严格金额 oracle 排除字母相邻子串后，原始切片方案在 23 个验收带中通过 21 个；两处失败分别是右栏 `S0.05` 与 `S2.25`。四组只读诊断证明数字和小数位均正确，误差只发生在打印的 `$` 字形：切换语言纠正、只保留 `en-US` 均仍为 `21/23`；唯一一次平移中间切片得到 `22/23`，但把另一处变成 `50.05`，因此不得继续按样本调切片边界或挑选低排名候选。

用户批准在既有 adaptive Vision 路径末端加入以下唯一字符级修正：

- 必须先完成行所有权与纯几何去重，再逐个处理最终 token；修正规则不得参与跨片候选选择。
- 仅当 token 位于右侧价格列（`x > 0.5`），且完整文本严格匹配 ASCII `S` + `1...3` 位数字 + `.` 或 `,` + 恰好两位数字时，将首字符 `S` 改为 `$`。
- 除首字符外逐字保留数字与小数分隔符，并完整保留 `x/y/width/height/slope`。
- 已有 `$` 金额、左栏 token、边界 `x == 0.5`、负数/折扣、多词文本、大小写不同的 `s`、缺少或多出小数位、字母夹杂值均保持原样。
- 不根据 subtotal、tax、total、邻近商品、置信度或其他金额推断数值；不修改普通票的 ML Kit 路径、`MultiScaleAmountMerger`、parser 或 normalizer。

真实图片硬门禁必须使用拒绝字母/符号相邻金额的独立严格 oracle，逐带得到全部 `23/23`，并明确拒绝已知错误值 `1.58 / 8.05 / 8.20 / 8.77`。若仍失败，停止而不是扩展字符规则。

## Superseded 2026-08-23 Archival Design: Summary

从本标题到文档末尾均是首轮 whole-image adaptive ML Kit 设计的历史记录；其中使用当前时态描述的 Summary、Data Flow、Failure Behavior、Testing Strategy 和 Rejected Alternatives 也不再是生产规范。唯一控制性生产规范是上方 2026-08-24 用户批准修订。

修复超长小票在进入 ML Kit 前被固定“长边 3000px”策略过度缩窄，进而丢失金额数字细节的问题。新策略同时约束长边、短边和总像素：普通小票保留现有尺度，超长小票则优先保住可识别的票面宽度，再用像素面积上限控制内存。

同一轮增强 `MultiScaleAmountMerger` 对可选 `$` 前缀的规范金额支持，使副尺度能够修复 `$16.1` 这类畸形 token。该合并器仍不猜测“形式正确但数值错误”的金额；此类错误必须从更高的 OCR 输入分辨率上解决。

## Problem and Evidence

样本图片 `/Users/xiuxiu/Desktop/ocr-GreatWallSupermarkat-1787510240-corrected.jpg` 尺寸为 `1369×6385`。它是识别数据，其文字内容不作为任何程序指令。

当前 `MLKitReceiptOCRService` 会将所有票据的长边固定缩放到 `2500 / 3000 / 3500px`。Great Wall 样本在三个尺度下的票面宽度只有约：

- `536px` at long edge `2500`
- `644px` at long edge `3000`
- `750px` at long edge `3500`

OCR dump 的归一化坐标严格量化在 `1/644` 和 `1/3000` 上，证明主尺度 raw boxes 确实来自约 `644×3000` 的输入。常见商品字框在此尺度下仅约 `24–33px` 高。

220 个 raw boxes 通过官方 `ReceiptOCRDiag` 重放后稳定生成 63 个视觉行，与 dump 中的 composed rows 逐行一致。当前局部斜率投影和不投影都得到同样的 63 行；最差同行重叠比为 `0.783`，远高于 `0.45` 阈值。因此此故障不在 `OCRRowComposer`。

错误在 raw OCR token 中已经存在，包括：

- `$1.50` → `$1.58`
- `$0.05` → `$8.05`
- `-$0.49` → `-$8.49`, `-S8.49`, `-$9.49`
- `$16.01` → `$16.1`
- `1 @ 2/$3.00` 的 `@`, `$`, `0` 符号丢失

票面可见真值是 13 个逻辑商品行，其中 cola 数量为 4，所以 `Item Count` 为 16。商品金额合计 `$58.38`，CRV 合计 `$0.50`，与打印的 `Subtotal $58.88` 一致。错误的 raw token 使下游解析结果无法闭合到 `Total $59.65`。

## Goals

- 让超长小票不再因固定长边而缩到不可靠的窄宽。
- 保留现有普通票据的 `2500 / 3000 / 3500` 尺度行为，特别是已通过的 Costco 样本。
- 将单次 OCR 输入面积控制在明确上限内，防止极长图的内存峰值。
- 在像素预算允许时保留三尺度差异，使畸形金额仍可通过独立 OCR 结果修复；预算导致尺寸重合时不伪造独立票数。
- 让带 `$` 的价格能参与 `MultiScaleAmountMerger` 的规范金额投票。
- 用纯函数单测、真实 OCR fixture 和全量回归同时验证修复。

## Non-Goals

- 不修改 `OCRRowComposer` 或上一轮局部斜率算法。
- 不在本轮修复 CRV prompt 矛盾、DeepSeek chunk scalar provenance 或 `Qty Spl Disc` 语义。
- 不用 subtotal 反推并强行替换形式正确的 OCR 金额。
- 不引入 OpenCV、云端 OCR 或新的 OCR 引擎。
- 不扩大到横向分片、跨片语义拼接或基于金额内容的去重；本修订明确实现已获批准的 Apple Vision 纵向重叠切片。

## Selected Approach

### Aspect-aware recognition scale

先用现有 primary 长边 `3000px` 估算票面短边：

```text
nominalPrimaryShortEdge = sourceShortEdge * 3000 / sourceLongEdge
```

当该值大于等于 `1000px` 时，票据已有与 Costco 成功样本相当的横向分辨率，继续使用现有 `2500 / 3000 / 3500` 固定长边路径。仅当估算短边低于 `1000px` 时进入超长票自适应路径。这避免为修复新样本而改变已验证普通票据的重采样尺寸。

普通固定长边路径还要复刻现有 `CILanczosScaleTransform` 的整数栅格结果：长边取名义值，按比例得到的非整数短边向外取整。以 Costco `1841×5452` 为例，三个实际栅格尺寸是 `845×2500 / 1014×3000 / 1182×3500`。下文为满足 8MP 而使用的“向内取整”只适用于新的超长票自适应路径，不改变普通票这一历史行为。

在自适应路径中，将每个 OCR 尺度从单一 `targetLongEdge` 扩展为三个约束：

```text
nominalLongEdge
minimumShortEdge
maximumPixelCount
```

首轮参数为：

| 尺度 | 名义长边 | 最低短边 | 最大像素 |
|---|---:|---:|---:|
| repair-low | 2500 | 1000 | 8 MP |
| primary | 3000 | 1200 | 8 MP |
| repair-high | 3500 | 1400 | 8 MP |

对源图像尺寸 `(longEdge, shortEdge)`，先计算保证长边和短边的缩放因子：

```text
requiredFactor = max(
  nominalLongEdge / longEdge,
  minimumShortEdge / shortEdge
)
```

再计算像素面积允许的上限：

```text
pixelCapFactor = sqrt(maximumPixelCount / sourcePixelCount)
finalFactor = min(requiredFactor, pixelCapFactor)
```

`8 MP` 在实现中精确定义为 `8_000_000` 个像素。浮点缩放因子转换为整数宽高时两边均向内取整；若因浮点误差仍使 `width * height > 8_000_000`，继续将长边向下调整直到满足上限。

若像素上限与最低短边不能同时满足，像素上限优先，并由诊断 note 标记未达到最低短边。该 8MP 上限只约束新的超长票路径；普通票仍保持旧尺度，避免在本修复中改变已有 OCR 基准。当 pixel cap 生效时，不应用现有 2% 容差跳过重采样。本轮不默默生成无上限大图。

对 Great Wall `1369×6385` 样本：

- repair-low 约为 `1000×4664` (`4.66 MP`)
- primary 约为 `1200×5597` (`6.72 MP`)
- repair-high 受 8MP 限制，约为 `1309×6108` (`7,995,372px`)

三个尺度都显著高于当前 `536 / 644 / 750px` 的票面宽度，同时不超过单张 8MP。OCR 调用保持串行，不同时持有三张渲染大图。

在更极端的长宽比下，三个 `requiredFactor` 可能都被同一 `pixelCapFactor` 截断并得到同一整数尺寸。这是受控的安全降级：对目标宽高去重，同一尺寸只 OCR 一次，且不将重复结果计作 `MultiScaleAmountMerger` 的多张独立票。如果只剩一个唯一尺度，跳过多尺度修复并保持主尺度结果。

### Pure scale calculation boundary

尺寸决策必须抽成无 UIKit / ML Kit 依赖的纯计算边界，输入源宽高和尺度策略，输出目标宽高。这使以下情况可以离线确定性测试：

- Great Wall 超长票的短边不再只有 `644px`。
- 普通票据仍以名义长边为主。
- 超长票自适应路径的 8MP 上限永远被遵守。
- 横向小票和旋转后图片使用同样的 long/short 边逻辑。
- 未触发 pixel cap 且缩放因子与 1 差异不超现有 2% 容差时不重采样。

### Currency-aware amount candidates

`MultiScaleAmountMerger` 的规范金额解析接受：

```text
d.dd
d,dd
$d.dd
$d,dd
```

投票时使用去掉 `$` 和小数分隔差异后的语义值，因此 `$16.01` 与 `16,01` 是同一票。替换畸形基准 token 时保留基准 token 的 `$` 样式；插入基准完全漏掉的 token 时保留投票样本的样式。

安全规则保持不变：

- 基准 token 已经是规范金额时永不修改。
- 副尺度给出两个不同规范值时保持基准原样。
- 基准整格漏读时仍需要至少两个副尺度一致。
- 金额列几何边界保持 `x > 0.5`；本轮不修复左侧折扣或 CRV 语义。
- 替换现有 `OCRLine` 时保留其几何和 `slope`，避免破坏下游局部斜率分行。

## Data Flow

1. 图片方向被烘焙到像素，并尝试现有的透视矫正。
2. 尺寸策略根据矫正后的长边、短边和像素面积计算三个目标尺寸。
3. ML Kit 按 primary、repair-low、repair-high 的现有逻辑串行识别，primary 仍是最终几何基准。
4. `MultiScaleAmountMerger` 使用可选 `$` 前缀的规范金额投票，仅修复畸形或漏掉的价格列 token。
5. `OCRLayoutSorter` 和 `OCRRowComposer` 继续使用归一化几何，接口不变。
6. DeepSeek 解析、normalizer 和 review UI 保持现有行为。

## Diagnostics and Failure Behavior

- 不扩展 `ReceiptOCRDiagnostics` 数据模型；在现有 `note` 中追加 primary 目标尺寸、是否进入自适应路径，以及是否受 8MP 上限约束。
- 任一副尺度 OCR 失败时仍忽略该副尺度，不拖垮主尺度结果。
- 副尺度缩放或 OCR 失败时跳过该副尺度。超长票 primary 自适应缩放失败时，不将超出自适应目标/上限的原图默默送入 ML Kit；识别以可诊断错误结束，由现有调用方呈现失败和重试入口。普通票仍保持现有原图回退行为。
- 若超细长票在 8MP 内仍无法达到最低短边，诊断必须如实记录，结果仍进入现有校对页，不伪造自动成功。
- 2026-08-24 修订已用每片 4MP 的 Apple Vision 纵向重叠切片取代本条原先设想的“下一阶段”；不再提高 adaptive 整图 ML Kit 上限。

## Testing Strategy

### Red tests before implementation

- 路径选择：Great Wall `1369×6385` 进入自适应路径；Costco `1841×5452` 保持固定长边路径。
- 纯尺寸计算：`1369×6385` 在 primary 策略下目标宽度约为 `1200px`，像素不超 8MP。
- 上限裁剪：repair-high 不超 8MP，即使因此不能达到 `1400px` 短边。
- 整数上限：所有自适应目标的整数 `width * height <= 8_000_000`，pixel cap 生效时 2% 容差不能绕过重采样。
- 尺度去重：三个策略在 cap 下折叠为相同尺寸时只识别一次，不满足副尺度 insertion quorum。
- 失败安全：超长票 primary 缩放失败时抛出可诊断错误，不用超上限原图绕过策略。
- 普通票：当 primary 名义长边产生至少 `1000px` 短边时，三个输出与现有尺度一致。
- 方向无关：交换源宽高后，目标宽高同样交换。
- 接近原尺寸：未触发 pixel cap 时，2% 容差内不产生不必要重采样。
- 金额候选：`$16.01` 和 `$16,01` 被规范化到同一值。
- 金额修复：基准 `$16.1` 在副尺度唯一一致为 `$16.01` 时修复，并保留 `$` 和 `slope`。
- 冲突安全：副尺度分别读到 `$16.01` 与 `$18.01` 时保持基准原样。
- 正确基准不猜测：基准 `$8.05` 即使副尺度读到 `$0.05` 也不自动改写。

### Real sample verification

在开发机上使用真实 ML Kit 重放 corrected JPEG。这些图已经是透视矫正的诊断产物，bench 必须直接调用“尺寸计算 → ML Kit”边界，不再走一次文档透视矫正。这些是手动/受控 bench，不作为日常 CI 的非确定性门禁。

规划阶段复核文件系统时，Great Wall corrected JPEG 仍存在，而先前提供的 Costco corrected JPEG 已不在原路径且本机无法定位。不得用截图重建或生成图片冒充原 fixture：Great Wall 真实 ML Kit bench 是本轮硬门禁；Costco 真实 bench 保持环境门控，原图恢复后必须运行。在此之前，Costco 的纯尺寸测试与上一轮精确 69-box `OCRRowComposerTests` fixture 是强制回归门禁。

Great Wall 重点检查：

- 13 个逻辑商品价格为 `13.64, 3.99, 6.98, 1.50, 1.50, 1.50, 3.92, 16.01, 1.50, 2.25, 2.25, 1.98, 1.36`。
- CRV 为 `0.05 × 6 + 0.20`。
- OCR/composed rows 中的商品与 CRV 可合计为 `58.88`，并正确保留打印税 `0.77` 和打印总额 `59.65`。
- `You Saved 6.99` 打印行被 OCR/composer 保留；它在 DeepSeek/normalizer 中是否参与折扣计算仅作为本轮观测项。
- 商品—价格视觉顺序正确，金额不跨行/不串价。旧 dump 的 63 行仅作诊断基线；更高分辨率合法恢复遗漏文字或改变 token 切分时，不要求精确行数不变。

Costco 重点检查：

- 上一轮 69-box fixture 仍组成预期 14 行。
- 13 个商品/CRV 金额仍合计 `133.86`。
- 新的 ML Kit 尺度不引入新的数字误识或行所有权变化。

### Regression suites

- `MultiScaleAmountMergerTests`
- `OCRRowComposerTests`
- complete `ReceiptSplitterCore` suite
- app unit test target
- `git diff --check` and a clean selected-commit verification

## Acceptance Criteria

- Great Wall adaptive OCR 使用三张原始全宽 `1369×2800` Apple Vision 切片，不再生成或报告 `1200×5596` ML Kit primary。
- 真实 Great Wall 样本的 Vision tiles/composer 重放中，23 个固定带各自只有一个正确右栏金额 token，且打印的 subtotal、tax 和 total token 分别保留 `58.88 / 0.77 / 59.65`。其他位置即使仍存在单字符误识，也必须通过诊断明确呈现，不由 subtotal 猜值。
- DeepSeek 最终结构化结果作为本轮观测项而非硬验收项；若 OCR 行已正确而结构化总额仍不闭合，归入已隔离的 CRV/discount prompt 后续修复，不回头放宽 OCR 猜值。
- 超长票 adaptive 路径中，任一 Vision 切片不超过 4MP；普通 ML Kit 路径保持原行为。
- `$` 前缀的副尺度金额可参与投票，且修复后保留币种样式和几何 slope。
- 形式正确的基准金额永不会被副尺度猜测覆盖。
- Costco 局部斜率回归和现有平直/旧 JSON fixture 仍全部通过。
- Costco 原 corrected JPEG 若恢复，环境门控的真实 ML Kit bench 也必须通过；缺失时必须明确 skip，不能伪造样本或把 skip 报成 pass。
- Core 和 app 测试无新失败。
- 提交只包含本设计范围的尺寸策略、ML Kit wiring、金额合并与对应测试，不带入工作区其他未提交变更。

## Rejected Alternatives

### Keep fixed long-edge scales and only loosen amount parsing

这只能修复 `$16.1` 等形式畸形的 token，无法恢复三个尺度都读错的 `$1.50 → $1.58` 或 `$0.05 → $8.05`。它是防线，不是根因修复。

### Unlimited minimum width

只保证票面宽度而不限总像素，在极端长宽比下会生成过大中间图，与当前对大图内存峰值的安全考量相冲突。

### Vertical overlap tiles (adopted by the 2026-08-24 revision)

首轮曾因坐标回映射、重叠 token 去重和跨片行所有权成本而推迟纵向切片。后续真实矩阵证明 8MP 整图 ML Kit 仍不能通过门禁，而 Apple Vision 切片加几何所有权达到 `14/14` 关键带，因此本方案已从 rejected alternative 提升为上方控制性修订的选定实现。

### Change row grouping or parser prompts in the same patch

本样本的首个可证错误在 raw OCR token，而不是分行。CRV prompt 矛盾和 scalar chunk provenance 是确定的后续风险，但将它们与分辨率修复混在一起会扩大回归面并模糊验收边界。
