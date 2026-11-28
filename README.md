# Receipt Splitter

个人 iPhone 记账分账应用：拍小票、本机 OCR、DeepSeek 结构化解析、按项目分账、双币种账本与结清记录。

## 动手之前先读

这几份记的是**试过什么、量到什么、什么已经被证伪**——代码看得出「现在怎么做」，
看不出「为什么不那么做」。跳过它们的代价是把已经走死的路再走一遍。

| 要动什么 | 先读 |
|---|---|
| OCR / 解析 / 识别质量 | [`docs/OCR-pipeline-log.md`](docs/OCR-pipeline-log.md) — 管线形状、决策日志、**已证伪清单** |
| 图像预处理 | [`docs/A-preprocessing-experiments.md`](docs/A-preprocessing-experiments.md) — 逐轮实验数据 |
| UI / 视觉 | [`docs/UI-polish-log.md`](docs/UI-polish-log.md) — R1–R27，含「刻意不做」的判断 |

改完请回去追加一节：**问题是什么、为什么这么改、量到了什么、踩了什么坑**。
「没效果」和「有效果」一样值得写下来——被证伪的方向才是最省后人时间的东西。

## 功能

- SwiftUI iPhone 应用，数据全部保存在本机，无账号、无 iCloud。
- USD 与 RMB 两套账本独立计算，互不抵消。
- 本机 Vision OCR 识别后同行碎块自动拼合，DeepSeek 负责结构化解析。
- 校对页可修正商家、日期、分类、项目、税费、小费、优惠与总额，未归类金额行可转为项目或忽略。
- 解析失败时保留 OCR 结果，可在录入页直接重试；错误提示区分 key 失效、额度、限流、超时等原因。
- 分账前先选参与人（默认仅自己），项目级分账矩阵支持均分、自定义金额与列级增删成员。
- 税费、小费、优惠按项目责任比例分摊，舍入差额有确定归属规则。
- 支持全额与部分结清，可删除结清以撤销误操作；账单与结清历史按人按币种查看，账本可导出 Excel。
- 全部账单有独立列表，可按商家搜索、按币种筛选，点进可编辑内容/分账或删除。
- 统计页：自然周/自然月的我的花费、环比、近 6 期趋势，商家 / 常买商品 / 分类排行（按小票消费日期），月视图显示月度预算进度。
- 设置页支持默认货币、默认付款人、月度预算、成员管理（增改删）、完整账本 JSON 导出/导入备份与 DeepSeek 连通测试。

## DeepSeek 解析管线

### 使用局域网里的鱼处理小票

在绑定的微信私聊对鱼说「配对手机」，然后在同一 Wi-Fi 打开 SplitSlip。首次允许 iOS 访问本地网络。把 App 提示的短码回复给鱼，再回到 SplitSlip，手机会自动完成配对并把凭据存入钥匙串。

在微信发小票或在 App 拍照，鱼在电脑做 OCR、解析、翻译和核对，把明细发回微信。可以直接回复「第1项改成燕麦奶」「确认小票」或「我的小票」。重新打开 App 的记账页会自动收取已校对的草稿，选择付款人和分摊后保存。每次拍摄有独立编号，重复取回沿用同一个账单编号。

电脑不可达时 App 自动走原有手机 OCR 与解析。电脑已收图、暂时等不到结果时，可以选择「这张改用手机识别」。没有网络或 DeepSeek Key 时，仍可从手机 OCR 文字手动校对，或直接手动录入。

- 模型分级：首轮 `deepseek-v4-flash`（快），校验不过时用 `deepseek-v4-pro` 修复重试；商品名翻译用 flash + 本机缓存。
- SSE 流式接收（兼容非流式回退），总生成时长不受请求超时限制。
- 小票行带编号发送，模型按行号引用（不复读原文），输出 token 约减半。
- 超过 24 行的长票按 12 行分片并行解析，按行号合并，单片失败自动重试。
- 代码侧兜底：`ParsedReceiptNormalizer` 自动找回被丢弃的瓶罐押金（CA REDEMP VA/CRV）、识别尾随减号即时折扣（Costco `8.00-`），并以"项目+税+费−优惠=总额"全局校验。
- API Key 保存在 Keychain；`./diagnose_deepseek.sh sk-xxx` 可在 Mac 上自测 API 延迟。

## 工程结构

- `ReceiptSplitterCore/`：纯 Swift 包，包含货币、金额、分账、账本与解析契约逻辑，可独立测试。
- `ReceiptSplitterApp/`：iOS 应用（SwiftUI + SwiftData + Vision + Keychain + DeepSeek HTTP 客户端）。
- `docs/`：设计文档与实施计划。

## 构建与测试

```bash
# Core 包测试
swift test --package-path ReceiptSplitterCore

# App 构建
xcodebuild -project ReceiptSplitterApp/ReceiptSplitterApp.xcodeproj \
  -scheme ReceiptSplitterApp \
  -destination 'generic/platform=iOS Simulator' build

# App 单元测试（设备名需带 OS 以消歧义，否则可能空跑；也可用 'id=<模拟器 UDID>'）
xcodebuild -project ReceiptSplitterApp/ReceiptSplitterApp.xcodeproj \
  -scheme ReceiptSplitterApp \
  -destination 'platform=iOS Simulator,name=iPhone 15 Pro,OS=17.5' test
```

## 使用前提

1. 在设置页填写 DeepSeek API Key（仅存本机 Keychain）。
2. 拍照识别需要真机相机；模拟器可使用相册上传或手动录入。
