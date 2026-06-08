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

## MVP Notes

- Camera and photo upload are UI entry points; the next step is wiring the real image picker and camera capture.
- Vision OCR stays local. The DeepSeek request is prepared from OCR text and layout, but the live API execution and response decoding are not enabled yet.
- SwiftData models are in place; several app screens still use in-memory sample data while the save/load flow is being connected.

## Build

```bash
swift test --package-path ReceiptSplitterCore
xcodebuild -project ReceiptSplitterApp/ReceiptSplitterApp.xcodeproj -scheme ReceiptSplitterApp -destination 'generic/platform=iOS Simulator' build
```
