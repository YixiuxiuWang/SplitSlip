# iPhone Receipt Splitter Design

Date: 2026-06-07

## Summary

Build a personal-use iPhone bookkeeping and receipt-splitting app in SwiftUI. The app helps the user quickly create a bill from a receipt photo or manual entry, split receipt items across people, track per-person unsettled balances in USD and RMB separately, and record full or partial settlements.

The app is local-first. It has no user accounts, no collaboration, no iCloud sync, no backend database, and no automatic currency conversion.

## Goals

- Open the app and immediately create a bill from a receipt photo, uploaded image, or manual entry.
- Use local OCR to preserve the receipt text layout, then use DeepSeek to turn that layout into structured receipt data.
- Let the user verify and correct extracted items before splitting.
- Split each item across people using a horizontally scrollable matrix.
- Track each person's unsettled USD and RMB balances separately.
- Support full and partial settlement while preserving bill history.

## Non-Goals

- Multi-user login or collaboration.
- iCloud sync.
- Server-side data storage.
- Automatic exchange-rate conversion between USD and RMB.
- Uploading receipt images to a vision model in the MVP.
- Budgeting, category analytics, or complex reporting.
- Learning user preferences from correction history in the MVP.

## Platform and Storage

- Platform: native iPhone app built with SwiftUI.
- Persistence: local device storage using SwiftData.
- API key storage: DeepSeek API key is entered in Settings and stored in Keychain.
- Money storage: store amounts as integer minor units:
  - USD: cents.
  - RMB: fen.

## Visual Design Direction

The visual direction should feel native to iOS and close to Apple's system design language: clean hierarchy, restrained color, native motion, native controls where appropriate, SF Symbols, Dynamic Type support, and system colors/materials that work in light and dark mode.

The main visual motif is circular geometry:

- Primary record action uses a camera/shutter-like circular control.
- Add actions use circular icon buttons with SF Symbols, especially the plus entry for new people.
- People use circular avatars based on initials and theme colors.
- Person theme colors appear as circular avatars, small status dots, and light selected states, not as large decorative backgrounds.
- Settlement and action affordances should prefer icon-led circular controls when the action is familiar.
- The split matrix remains grid-based for readability, but selected cells can use circular/pill-like amount badges and the person's theme tint.

The app should stay simple and utility-focused:

- Prefer native `NavigationStack`, `TabView`, `List`, sheets, segmented controls, and toolbars.
- Avoid heavy decorative cards, large gradients, ornamental backgrounds, and marketing-style hero layouts.
- Keep spacing generous enough for touch, with 44 pt minimum tap targets.
- Keep text compact and readable; do not let rounded shapes force labels to truncate.

## Information Architecture

The app has three main areas:

### 1. Record

This is the first screen. The primary actions are:

- Take receipt photo.
- Upload from photo library.
- Manually enter bill.

The screen also shows bill currency selection, defaulting to the user's configured default currency. The default payer is "me" but can be changed later per bill.

### 2. Ledger

The Ledger screen combines people and unsettled balances. It is not a generic summary-first dashboard.

Each person is shown as a card with:

- Name.
- Theme color/avatar.
- USD unsettled amount.
- RMB unsettled amount.
- Recent activity summary.
- Settlement entry point.

The Ledger supports filters for all currencies, USD, and RMB. There is a plus entry for creating a new person. Tapping a person opens that person's detail page with bill shares and settlement history.

### 3. Settings

Settings contains:

- DeepSeek API key entry.
- Default payer.
- Default currency.
- Person theme color management.

## Person Design

People are global across the app. There are no separate books or groups in the MVP.

Each person has:

- Name.
- Theme color.
- Whether this person is "me".
- Created date.

Theme color is used as an identification aid, not decoration. It appears in avatars, column headers, and selected split cells with a light tint.

## Receipt Creation Flow

### Photo or Upload Flow

1. User selects "take receipt photo" or "upload from photo library".
2. App runs iOS Vision OCR locally.
3. OCR output is preserved as a receipt text layout, not flattened into a plain paragraph.
4. The text layout is sent to DeepSeek with the selected currency and available person names.
5. DeepSeek returns structured JSON for merchant, date, items, tax, tip, discount, total, and parsing notes.
6. App validates the JSON locally.
7. User reviews and corrects the structured result.
8. User enters the split matrix.

### Manual Flow

1. User selects "manually enter bill".
2. User enters merchant/date/currency/payer and item rows.
3. User enters tax, tip, discount, and total if needed.
4. User enters the same split matrix used by OCR-created bills.

## OCR and DeepSeek Processing

The MVP uses local OCR first. Receipt images are not uploaded to DeepSeek by default.

The OCR layer should preserve the receipt as close to the original text structure as possible:

- Text line order.
- Relative left/right positions.
- Amount column positions.
- Recognized block/group regions from Vision output; if none are returned, preserve a line-by-line layout.

The user-facing concept is not confidence. The user should see exactness checks:

- Does the parsed structure match the receipt?
- Do item totals, tax, tip, discount, and receipt total align?
- Are there lines with amounts that were not assigned to items or fees?

DeepSeek's role is structured parsing only. It should not perform final bookkeeping calculations.

The expected DeepSeek output is JSON with a fixed schema. The app validates schema and amounts before accepting it.

## Data Model

### Person

- id
- name
- themeColor
- isSelf
- createdAt

### Receipt

- id
- merchantName
- date
- currency: USD or RMB
- payerPersonId
- source: photo, upload, manual
- rawTotalMinor
- taxMinor
- tipMinor
- discountMinor
- rawOCRLayout
- createdAt
- updatedAt

### ReceiptItem

- id
- receiptId
- name
- quantity
- amountMinor
- sourceLineReference
- createdAt
- updatedAt

### ItemShare

- id
- receiptItemId
- personId
- amountMinor
- isManualOverride
- createdAt
- updatedAt

### Settlement

- id
- fromPersonId
- toPersonId
- currency
- amountMinor
- date
- note
- createdAt

## Split Matrix

The split matrix is the core bill assignment UI.

- The left column is fixed and shows item name plus item total.
- The right side is horizontally scrollable and contains people columns.
- Person headers show avatar/theme color/name.
- The last person column header contains a circular plus button to add a person to the bill.
- Empty cells show a plus.
- Tapping an empty cell includes that person in the item's split.
- Selected cells show the person's allocated amount and use the person's light theme color.
- Default behavior is equal split among selected people.
- Tapping a selected amount opens an edit action for custom amount or share.
- Tax, tip, and discount are automatically allocated based on item ownership proportions.
- Saving requires amount validation against the receipt total, allowing only minor rounding differences.

## Balance Calculation

Balances are calculated from source records rather than directly stored as editable totals.

For each receipt:

1. Calculate each person's item responsibility from ItemShare records.
2. Allocate tax, tip, and discount proportionally to item responsibility.
3. Compare each person's responsibility with the payer.
4. Create implied debt between the payer and each participant.

For each person and currency:

- Sum implied debts from receipts.
- Subtract settlement records.
- Display the net result.

USD and RMB are separate ledgers. They do not offset each other.

Examples:

- If I paid a USD receipt and Alice's final share is $20, Alice owes me $20.
- If Alice paid a USD receipt and my final share is $12, I owe Alice $12.
- If both exist, the app shows the net USD balance between me and Alice.
- RMB balances are calculated independently.

Rounding differences from proportional fee allocation are assigned to the largest responsible share. If there is a tie, assign the difference to the payer's share when the payer is among the tied participants; otherwise assign it to the earliest tied participant by person creation date. This ensures receipt totals reconcile exactly.

## Settlement Flow

From a person card or detail page, the user can create a settlement.

- Choose currency.
- Default amount is the person's full unsettled amount for that currency.
- User may enter a smaller amount for partial settlement.
- App prevents settling more than the unsettled amount in that currency.
- Saving creates a Settlement record.
- Bill and item history remain unchanged.

The person detail page shows bill share history and settlement history together, filterable by USD/RMB.

## Error Handling

- No DeepSeek API key: OCR and manual entry still work; DeepSeek parsing prompts the user to configure the key.
- DeepSeek failure: preserve OCR layout and allow retry or manual editing.
- Invalid DeepSeek JSON: reject it and keep the user in review/manual mode.
- Receipt total mismatch: show the exact difference and require correction before saving.
- Unassigned amount lines: show them in review so the user can assign or ignore intentionally.
- Missing tax/tip/discount: treat as zero.
- No people exist: allow adding people from the split matrix.
- Settlement too large: block save and show the maximum available unsettled amount.
- Editing/deleting a receipt: recalculate balances from records.

## Testing Strategy

Core tests should cover:

- USD and RMB remain separate.
- Default payer is self, but receipt payer can be changed.
- Equal item splitting.
- Custom share amount splitting.
- Tax/tip/discount proportional allocation.
- Rounding reconciliation.
- Netting debts when both sides have paid receipts.
- Full and partial settlements.
- Person card balance updates after receipt edits.
- Invalid parser JSON does not mutate stored data.
- Manual entry and OCR entry produce compatible receipt records.

## MVP Acceptance Criteria

The MVP is successful when the user can:

1. Create people with names and theme colors.
2. Enter a DeepSeek API key in Settings.
3. Create a bill by photo/upload using local OCR plus DeepSeek JSON parsing.
4. Create a bill manually.
5. Review and correct parsed receipt items.
6. Split item rows in the horizontal matrix.
7. Save a bill with USD or RMB currency.
8. See each person's unsettled USD and RMB balances in the Ledger.
9. Open a person's detail page and inspect bill/settlement history.
10. Fully or partially settle a person's balance by currency.
11. Use a clean, Apple-like interface where circular controls, circular avatars, and restrained person theme colors form the main visual language.
