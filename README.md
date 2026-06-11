# Receipt Splitter

个人 iPhone 记账分账应用：拍小票、本机 OCR、DeepSeek 结构化解析、按项目分账、双币种账本与结清记录。

## 功能

- SwiftUI iPhone 应用，数据全部保存在本机，无账号、无 iCloud。
- USD 与 RMB 两套账本独立计算，互不抵消。
- 本机 Vision OCR 识别后同行碎块自动拼合，DeepSeek 负责结构化解析。
- 校对页可修正商家、日期、项目、税费、小费、优惠与总额，未归类金额行可转为项目或忽略。
- 解析失败时保留 OCR 结果，可在录入页直接重试；错误提示区分 key 失效、额度、限流、超时等原因。
- 分账前先选参与人（默认仅自己），项目级分账矩阵支持均分、自定义金额与列级增删成员。
- 税费、小费、优惠按项目责任比例分摊，舍入差额有确定归属规则。
- 支持全额与部分结清，账单与结清历史按人按币种查看，账本可导出 Excel。
- 统计页：自然周/自然月的我的花费、环比、近 6 期趋势、商家与常买商品排行（按小票消费日期）。
- 设置页支持默认货币、默认付款人、成员管理与 DeepSeek 连通测试。

## DeepSeek 解析管线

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

# App 单元测试
xcodebuild -project ReceiptSplitterApp/ReceiptSplitterApp.xcodeproj \
  -scheme ReceiptSplitterApp \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro,OS=18.5' test
```

## 使用前提

1. 在设置页填写 DeepSeek API Key（仅存本机 Keychain）。
2. 拍照识别需要真机相机；模拟器可使用相册上传或手动录入。
