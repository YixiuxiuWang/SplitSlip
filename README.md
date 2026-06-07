# Receipt Splitter

Personal iPhone receipt splitting app.

## MVP

- SwiftUI iPhone app.
- Local SwiftData storage foundation.
- USD and RMB ledgers are separate.
- Local Vision OCR.
- DeepSeek API key stored in Keychain.
- Item-level split matrix.
- Full and partial settlements.

## Build

```bash
swift test --package-path ReceiptSplitterCore
xcodebuild -project ReceiptSplitterApp/ReceiptSplitterApp.xcodeproj -scheme ReceiptSplitterApp -destination 'generic/platform=iOS Simulator' build
```
