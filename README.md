# Receipt Splitter

个人 iPhone 记账分账应用：拍小票、本机 OCR、DeepSeek 结构化解析、按项目分账、双币种账本与结清记录。

## MVP 功能

- SwiftUI iPhone 应用，数据全部保存在本机（SwiftData），无账号、无 iCloud。
- USD 与 RMB 两套账本独立计算，互不抵消。
- 本机 Vision OCR 保留小票文本版式，DeepSeek 仅负责结构化解析。
- DeepSeek API Key 保存在 Keychain，在设置页填写。
- 校对页可修正商家、日期、项目、税费、小费、优惠与总额，未归类金额行可转为项目或忽略。
- 解析失败时保留 OCR 结果，可在录入页直接重试。
- 项目级分账矩阵：均分、自定义金额，可在矩阵中直接添加成员。
- 税费、小费、优惠按项目责任比例分摊，舍入差额有确定归属规则。
- 支持全额与部分结清，账单与结清历史按人按币种查看。
- 设置页支持默认货币、默认付款人与成员名字/主题色管理。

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
