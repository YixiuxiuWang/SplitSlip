# Curved Receipt Local Deskew Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Keep correctly recognized receipt prices attached to their printed item rows by compensating for locally varying paper curvature before OCR row grouping.

**Architecture:** `OCRRowComposer` will build a robust local slope profile from nearby wide OCR boxes, project each box's temporary grouping center to normalized x = 0.5, and feed those projected vertical intervals into the existing overlap/intersection algorithm. OCR text, persisted `OCRLine` coordinates, multi-scale recognition, parsing, and review remain unchanged; zero-slope and evidence-poor layouts fall back to the current geometry.

**Tech Stack:** Swift 6, Foundation, Swift Package Manager, XCTest, Xcode/iOS Simulator.

---

## Workspace safety constraint

`ReceiptSplitterCore/Sources/ReceiptSplitterCore/Parsing/OCRRowComposer.swift` and `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/OCRRowComposerTests.swift` already contain user-owned uncommitted changes. The slope field and ML Kit slope plumbing that this fix consumes are also uncommitted prerequisites in the current workspace.

Therefore:

- Work in the current workspace; a clean worktree would omit the prerequisite slope data.
- Patch only the exact regions described below and preserve every pre-existing hunk.
- Never run reset, checkout, restore, or whole-file replacement.
- Do not automatically stage or commit the implementation files: adding either complete Swift path would also stage pre-existing user changes. After verification, show the focused diff and ask before any staging decision.
- The plan document itself is safe to commit separately because it is a new isolated file.

## File structure

- Modify `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/OCRRowComposerTests.swift`: add the real Costco regression fixture, local-slope behavior tests, checksum assertion, and test-only geometry helpers.
- Modify `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Parsing/OCRRowComposer.swift`: add temporary grouping ranges, local slope sampling, median estimation, and x-normalized projection.
- Do not modify `OCRLine`, the OCR services, DeepSeek parser, normalizers, review UI, or persistence for this fix.

### Task 1: Record the clean behavioral baseline

**Files:**
- Inspect: `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Parsing/OCRRowComposer.swift`
- Inspect: `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/OCRRowComposerTests.swift`

- [ ] **Step 1: Capture the pre-task dirty state without changing it**

Run:

```bash
git status --short
git diff -- ReceiptSplitterCore/Sources/ReceiptSplitterCore/Parsing/OCRRowComposer.swift ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/OCRRowComposerTests.swift
```

Expected: both target files are already modified; the diff contains slope-tightening and size-unit stitching work that must remain intact.

- [ ] **Step 2: Run the existing focused suite**

Run:

```bash
swift test --package-path ReceiptSplitterCore --filter OCRRowComposerTests
```

Expected: 14 tests execute with 0 failures. This is the observed 2026-08-22 baseline.

### Task 2: Add failing local-deskew regressions

**Files:**
- Modify: `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/OCRRowComposerTests.swift:125`
- Test: `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/OCRRowComposerTests.swift`

- [ ] **Step 1: Add the four behavior tests**

Insert these methods inside `OCRRowComposerTests`, before the existing `// MARK: - 倾斜带来的虚高` section:

```swift
    // MARK: - 曲面票据的局部去倾斜

    func testLocalSlopeProjectionMergesAZeroSlopePrice() {
        let boxes = Self.curvedRow(prefix: "POS", centerY: 0.70, actualSlope: 0.025)

        let grouped = OCRRowComposer.groupedRows(from: boxes).map { $0.map(\.text) }

        XCTAssertEqual(grouped, [["POS CODE", "POS ITEM", "POS NAME", "9.99"]])
    }

    func testUsesIndependentLocalSlopesAboveAndBelowReceipt() {
        let boxes = Self.curvedRow(prefix: "UP", centerY: 0.70, actualSlope: 0.025)
            + Self.curvedRow(prefix: "DOWN", centerY: 0.30, actualSlope: -0.025)

        let grouped = OCRRowComposer.groupedRows(from: boxes).map { $0.map(\.text) }

        XCTAssertEqual(grouped, [
            ["UP CODE", "UP ITEM", "UP NAME", "9.99"],
            ["DOWN CODE", "DOWN ITEM", "DOWN NAME", "9.99"]
        ])
    }

    func testSparseSlopeEvidenceKeepsLegacyGrouping() {
        let grouped = OCRRowComposer.groupedRows(from: [
            OCRLine(text: "LEFT", x: 0.10, y: 0.50, width: 0.20, height: 0.02, slope: 0.02),
            OCRLine(text: "RIGHT", x: 0.60, y: 0.50, width: 0.20, height: 0.02, slope: 0.02)
        ]).map { $0.map(\.text) }

        XCTAssertEqual(grouped, [["LEFT", "RIGHT"]], "不足三个可靠样本时必须走旧几何")
    }

    func testCurvedCostcoRowsKeepEachPriceWithItsPrintedLine() {
        let rows = OCRRowComposer.composedRows(from: Self.costcoCurvedMerchandiseLines)
        let expected = [
            "E 931484 KS WATER GAL 5.49",
            "E 9900000000 CA REDEMP VA 0.60",
            "E 931484 KS WATER GAL 5.49",
            "E 9900000000 CA REDEMP VA 0.60",
            "E 1977708 CHEESE BREAD 17.99",
            "E 639956 HORIZON ORG. 14.69",
            "1696819 CAKE FLOSS 6.99",
            "2 @ 11.99",
            "E 1474179 VTY DANISH 23.98",
            "E 1911105 PIKE'S PLACE 19.99",
            "E 2074676 KOGI TERI 5.97",
            "E 1195303 KS MAC NUTS 15.69",
            "1068080 PASTURE EGGS 8.39",
            "7113 LYCHEE 7.99"
        ]

        XCTAssertEqual(rows, expected, "实际拼行：\n\(rows.joined(separator: "\n"))")

        let finalChargeTotal = rows
            .filter { $0 != "2 @ 11.99" }
            .compactMap(Self.trailingAmountMinor)
            .reduce(0, +)
        XCTAssertEqual(finalChargeTotal, 13_386, "数量副行 11.99 不能与扩展价 23.98 重复累计")
    }
```

- [ ] **Step 2: Add the synthetic geometry and amount helpers**

Insert these private helpers near the end of `OCRRowComposerTests`, before the class's final closing brace:

```swift
    private static func curvedRow(prefix: String, centerY: Double, actualSlope: Double) -> [OCRLine] {
        [
            curvedBox(text: "\(prefix) CODE", x: 0.12, width: 0.16, centerY: centerY, actualSlope: actualSlope),
            curvedBox(text: "\(prefix) ITEM", x: 0.34, width: 0.18, centerY: centerY, actualSlope: actualSlope),
            curvedBox(text: "\(prefix) NAME", x: 0.56, width: 0.12, centerY: centerY, actualSlope: actualSlope),
            curvedBox(text: "9.99", x: 0.82, width: 0.10, centerY: centerY, actualSlope: actualSlope, reportedSlope: 0)
        ]
    }

    private static func curvedBox(
        text: String,
        x: Double,
        width: Double,
        centerY: Double,
        actualSlope: Double,
        reportedSlope: Double? = nil
    ) -> OCRLine {
        let glyphHeight = 0.010
        let xCenter = x + width / 2
        let observedCenterY = centerY + actualSlope * (xCenter - 0.5)
        let frameHeight = glyphHeight + abs(actualSlope) * width
        return OCRLine(
            text: text,
            x: x,
            y: observedCenterY - frameHeight / 2,
            width: width,
            height: frameHeight,
            slope: reportedSlope ?? actualSlope
        )
    }

    private static func trailingAmountMinor(_ row: String) -> Int? {
        guard let token = row.split(separator: " ").last else { return nil }
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2,
              parts[1].count == 2,
              let whole = Int(parts[0]),
              let fraction = Int(parts[1]) else { return nil }
        return whole * 100 + fraction
    }
```

- [ ] **Step 3: Add the real Costco merchandise fixture**

Insert this test-only fixture beside the helpers. Every coordinate and slope comes from raw boxes 23...91 in `/Users/xiuxiu/Desktop/ocr-COSTCO-EWHOESALE-1787465043.txt`; do not retype or normalize the OCR text:

```swift
    private static let costcoCurvedMerchandiseLines: [OCRLine] = [
        OCRLine(text: "931484", x: 0.20611440, y: 0.74433333, width: 0.14398422, height: 0.01733333, slope: 0.02277978),
        OCRLine(text: "KS", x: 0.37573964, y: 0.74800000, width: 0.04930966, height: 0.01533333, slope: 0.02277999),
        OCRLine(text: "WATER", x: 0.45069034, y: 0.74966667, width: 0.12524655, height: 0.01700000, slope: 0.02277986),
        OCRLine(text: "GAL", x: 0.60059172, y: 0.75300000, width: 0.07297830, height: 0.01600000, slope: 0.02277988),
        OCRLine(text: "5.49", x: 0.83136095, y: 0.75766667, width: 0.09664694, height: 0.01266667, slope: 0.00000000),
        OCRLine(text: "E", x: 0.06410256, y: 0.74133333, width: 0.02071006, height: 0.01366667, slope: 0.00397668),
        OCRLine(text: "CA", x: 0.37573964, y: 0.72866667, width: 0.05029586, height: 0.01566667, slope: 0.02183877),
        OCRLine(text: "REDEMP", x: 0.45069034, y: 0.73033333, width: 0.14792899, height: 0.01766667, slope: 0.02183874),
        OCRLine(text: "VA", x: 0.62623274, y: 0.73400000, width: 0.05128205, height: 0.01600000, slope: 0.02183861),
        OCRLine(text: "0.60", x: 0.83136095, y: 0.73800000, width: 0.09270217, height: 0.01500000, slope: 0.00530275),
        OCRLine(text: "E", x: 0.06410256, y: 0.72300000, width: 0.02465483, height: 0.01300000, slope: 0.02183904),
        OCRLine(text: "9900000000", x: 0.10946746, y: 0.72300000, width: 0.24161736, height: 0.01966667, slope: 0.02183878),
        OCRLine(text: "5.49", x: 0.83136095, y: 0.71866667, width: 0.09763314, height: 0.01400000, slope: 0.00000000),
        OCRLine(text: "931484", x: 0.20710059, y: 0.70500000, width: 0.14398422, height: 0.01766667, slope: 0.01790469),
        OCRLine(text: "KS", x: 0.37771203, y: 0.70933333, width: 0.04832347, height: 0.01433333, slope: 0.01790489),
        OCRLine(text: "WATER", x: 0.44970414, y: 0.71033333, width: 0.12623274, height: 0.01700000, slope: 0.01790474),
        OCRLine(text: "GAL", x: 0.60059172, y: 0.71400000, width: 0.06213018, height: 0.01500000, slope: 0.01790464),
        OCRLine(text: "E", x: 0.06706114, y: 0.70233333, width: 0.02268245, height: 0.01400000, slope: -0.00397715),
        OCRLine(text: "REDEMP", x: 0.45266272, y: 0.69033333, width: 0.14792899, height: 0.01666667, slope: 0.01991649),
        OCRLine(text: "VA", x: 0.62721893, y: 0.69400000, width: 0.04733728, height: 0.01533333, slope: 0.01991666),
        OCRLine(text: "0.60", x: 0.83136095, y: 0.69866667, width: 0.09763314, height: 0.01433333, slope: 0.00000000),
        OCRLine(text: "E", x: 0.07001972, y: 0.68333333, width: 0.02268245, height: 0.01366667, slope: 0.01991653),
        OCRLine(text: "9900000000", x: 0.11735700, y: 0.68400000, width: 0.23668639, height: 0.01800000, slope: 0.01991649),
        OCRLine(text: "CA", x: 0.37968442, y: 0.68900000, width: 0.04832347, height: 0.01466667, slope: 0.01991631),
        OCRLine(text: "17.99", x: 0.80867850, y: 0.67833333, width: 0.11932939, height: 0.01500000, slope: 0.00454810),
        OCRLine(text: "1977708", x: 0.19329389, y: 0.66700000, width: 0.16272189, height: 0.01666667, slope: 0.01864422),
        OCRLine(text: "CHEESE", x: 0.37771203, y: 0.67033333, width: 0.14891519, height: 0.01666667, slope: 0.01864413),
        OCRLine(text: "BREAD", x: 0.55128205, y: 0.67366667, width: 0.12327416, height: 0.01600000, slope: 0.01864423),
        OCRLine(text: "E", x: 0.07199211, y: 0.66433333, width: 0.02169625, height: 0.01333333, slope: -0.00397693),
        OCRLine(text: "ORG.", x: 0.57692308, y: 0.65333333, width: 0.08678501, height: 0.01566667, slope: 0.01775352),
        OCRLine(text: "14.69", x: 0.80769231, y: 0.65800000, width: 0.12031558, height: 0.01533333, slope: 0.01090168),
        OCRLine(text: "E", x: 0.07396450, y: 0.64533333, width: 0.01972387, height: 0.01266667, slope: -0.00397641),
        OCRLine(text: "639956", x: 0.21499014, y: 0.64700000, width: 0.14102564, height: 0.01600000, slope: 0.01775385),
        OCRLine(text: "HORIZON", x: 0.38165680, y: 0.65000000, width: 0.16962525, height: 0.01666667, slope: 0.01775376),
        OCRLine(text: "1696819", x: 0.19625247, y: 0.62833333, width: 0.16173570, height: 0.01566667, slope: 0.01482471),
        OCRLine(text: "CAKE", x: 0.38264300, y: 0.63100000, width: 0.09566075, height: 0.01500000, slope: 0.01482476),
        OCRLine(text: "FLOSS", x: 0.50295858, y: 0.63266667, width: 0.12228797, height: 0.01600000, slope: 0.01482481),
        OCRLine(text: "6.99", x: 0.82642998, y: 0.63800000, width: 0.09861933, height: 0.01566667, slope: 0.01388382),
        OCRLine(text: "2", x: 0.10157791, y: 0.60900000, width: 0.02071006, height: 0.01266667, slope: 0.00989573),
        OCRLine(text: "@", x: 0.14792899, y: 0.60900000, width: 0.02169625, height: 0.01333333, slope: 0.00989626),
        OCRLine(text: "11.99", x: 0.19822485, y: 0.60966667, width: 0.11242604, height: 0.01466667, slope: 0.00989664),
        OCRLine(text: "E", x: 0.08086785, y: 0.59100000, width: 0.01577909, height: 0.01133333, slope: 0.00000000),
        OCRLine(text: "1474179", x: 0.20019724, y: 0.59100000, width: 0.15877712, height: 0.01466667, slope: 0.01258490),
        OCRLine(text: "VTY", x: 0.38560158, y: 0.59366667, width: 0.06903353, height: 0.01366667, slope: 0.01258506),
        OCRLine(text: "DANISH", x: 0.48126233, y: 0.59466667, width: 0.14398422, height: 0.01500000, slope: 0.01258492),
        OCRLine(text: "23.98", x: 0.80078895, y: 0.59933333, width: 0.12031558, height: 0.01400000, slope: 0.00327775),
        OCRLine(text: "E", x: 0.08086785, y: 0.57300000, width: 0.01873767, height: 0.01166667, slope: -0.00397726),
        OCRLine(text: "1911105", x: 0.20118343, y: 0.57300000, width: 0.15779093, height: 0.01466667, slope: 0.01108446),
        OCRLine(text: "PIKE'S", x: 0.38560158, y: 0.57466667, width: 0.14201183, height: 0.01466667, slope: 0.01108450),
        OCRLine(text: "PLACE", x: 0.55325444, y: 0.57666667, width: 0.12130178, height: 0.01466667, slope: 0.01108437),
        OCRLine(text: "19.99", x: 0.80177515, y: 0.57833333, width: 0.11834320, height: 0.01766667, slope: -0.01783276),
        OCRLine(text: "E", x: 0.08185404, y: 0.55433333, width: 0.02071006, height: 0.01233333, slope: -0.00928282),
        OCRLine(text: "2074676", x: 0.19822485, y: 0.55466667, width: 0.16173570, height: 0.01500000, slope: 0.01050543),
        OCRLine(text: "KOGI", x: 0.38560158, y: 0.55633333, width: 0.09270217, height: 0.01400000, slope: 0.01050568),
        OCRLine(text: "TERI", x: 0.50591716, y: 0.55766667, width: 0.09270217, height: 0.01400000, slope: 0.01050568),
        OCRLine(text: "5.97", x: 0.82248521, y: 0.56233333, width: 0.09467456, height: 0.01400000, slope: 0.00397685),
        OCRLine(text: "E", x: 0.08284024, y: 0.53633333, width: 0.02071006, height: 0.01266667, slope: -0.00795502),
        OCRLine(text: "1195303", x: 0.20315582, y: 0.53700000, width: 0.15680473, height: 0.01366667, slope: 0.00809498),
        OCRLine(text: "KS", x: 0.38658777, y: 0.53833333, width: 0.04437870, height: 0.01300000, slope: 0.00809486),
        OCRLine(text: "MAC", x: 0.45759369, y: 0.53866667, width: 0.06903353, height: 0.01366667, slope: 0.00809461),
        OCRLine(text: "NUTS", x: 0.55325444, y: 0.53966667, width: 0.09368836, height: 0.01366667, slope: 0.00809494),
        OCRLine(text: "15.69", x: 0.80177515, y: 0.54233333, width: 0.11538462, height: 0.01433333, slope: 0.00661421),
        OCRLine(text: "1068080", x: 0.20315582, y: 0.51900000, width: 0.15779093, height: 0.01400000, slope: 0.00844584),
        OCRLine(text: "PASTURE", x: 0.38757396, y: 0.52033333, width: 0.16272189, height: 0.01433333, slope: 0.00844579),
        OCRLine(text: "EGGS", x: 0.57790927, y: 0.52166667, width: 0.09270217, height: 0.01366667, slope: 0.00844580),
        OCRLine(text: "8.39", x: 0.82248521, y: 0.52400000, width: 0.09368836, height: 0.01333333, slope: 0.00380668),
        OCRLine(text: "7113", x: 0.27120316, y: 0.50166667, width: 0.08974359, height: 0.01300000, slope: 0.00707944),
        OCRLine(text: "LYCHEE", x: 0.38757396, y: 0.50166667, width: 0.13905325, height: 0.01400000, slope: 0.00707937),
        OCRLine(text: "7.99", x: 0.82248521, y: 0.50500000, width: 0.09368836, height: 0.01366667, slope: 0.00460572)
    ]
```

- [ ] **Step 4: Run the focused suite and verify RED**

Run:

```bash
swift test --package-path ReceiptSplitterCore --filter OCRRowComposerTests
```

Expected: the test target compiles, 18 tests execute, and the suite fails because the current composer returns multiple groups for the synthetic curved row and cross-attaches prices in the Costco fixture. `testSparseSlopeEvidenceKeepsLegacyGrouping` and the original 14 tests should still pass. A compile error is not an acceptable RED state.

### Task 3: Implement local projected grouping geometry

**Files:**
- Modify: `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Parsing/OCRRowComposer.swift:3-58`
- Test: `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/OCRRowComposerTests.swift`

- [ ] **Step 1: Replace only the grouping section at the top of `OCRRowComposer`**

Replace the enum's constants and `groupedRows` implementation through the closing brace of `groupedRows` at current line 58—not the enum's closing brace—with the following code. Leave `composedRows`, orphan stitching, and every method after it unchanged:

```swift
public enum OCRRowComposer {
    /// 同行判定：两个文本框竖直区间的重叠 ≥ 较矮者高度的 45%。
    private static let rowOverlapRatio = 0.45

    /// 只让足够宽、方向明确且不离谱的词框参与局部斜率投票。
    private static let minimumSlopeSampleWidth = 0.04
    private static let minimumSlopeMagnitude = 0.002
    private static let maximumSlopeMagnitude = 0.08
    private static let localSlopeRadius = 0.03
    private static let localSlopeSampleLimit = 7
    private static let minimumLocalSlopeSamples = 3
    private static let projectionReferenceX = 0.5
    private static let maximumSlantInflationRatio = 0.65

    private struct VerticalRange {
        let low: Double
        let high: Double
    }

    private struct SlopeSample {
        let centerY: Double
        let slope: Double
        let index: Int
    }

    private struct IndexedLine {
        let line: OCRLine
        let index: Int
        let range: VerticalRange
    }

    /// 把 OCR 碎块按视觉行分组（行内按 x 从左到右）。曲面票据先按所在
    /// 纵向区域的局部斜率，把所有盒子的中心投影到同一个 x，再做原有重叠判定。
    public static func groupedRows(from lines: [OCRLine]) -> [[OCRLine]] {
        let slopeSamples = lines.enumerated().compactMap { entry -> SlopeSample? in
            let (index, line) = entry
            guard line.width >= minimumSlopeSampleWidth,
                  isReliableSlope(line.slope) else { return nil }
            return SlopeSample(
                centerY: line.y + line.height / 2,
                slope: line.slope,
                index: index
            )
        }
        let ranges = lines.map { groupingRange(for: $0, slopeSamples: slopeSamples) }

        let ordered = lines.enumerated()
            .map { entry -> IndexedLine in
                let (index, line) = entry
                return IndexedLine(line: line, index: index, range: ranges[index])
            }
            .sorted { lhs, rhs in
                if lhs.range.high != rhs.range.high { return lhs.range.high > rhs.range.high }
                if lhs.line.x != rhs.line.x { return lhs.line.x < rhs.line.x }
                return lhs.index < rhs.index
            }

        var rows: [[IndexedLine]] = []
        var rowRanges: [VerticalRange] = []
        for entry in ordered {
            let lineLow = entry.range.low
            let lineHigh = entry.range.high
            if let rowIndex = rowRanges.indices.last {
                let range = rowRanges[rowIndex]
                let overlap = min(range.high, lineHigh) - max(range.low, lineLow)
                let minHeight = min(range.high - range.low, lineHigh - lineLow)
                let sameRow = minHeight > 0
                    ? overlap >= minHeight * rowOverlapRatio
                    : overlap >= 0 && lineLow == range.low
                if sameRow {
                    rows[rowIndex].append(entry)
                    rowRanges[rowIndex] = VerticalRange(
                        low: max(range.low, lineLow),
                        high: min(range.high, lineHigh)
                    )
                    continue
                }
            }
            rows.append([entry])
            rowRanges.append(entry.range)
        }

        return rows.map { row in
            row.sorted { lhs, rhs in
                if lhs.line.x != rhs.line.x { return lhs.line.x < rhs.line.x }
                return lhs.index < rhs.index
            }
            .map(\.line)
        }
    }

    private static func groupingRange(for line: OCRLine, slopeSamples: [SlopeSample]) -> VerticalRange {
        guard let localSlope = localSlope(for: line, samples: slopeSamples) else {
            return VerticalRange(low: line.tightLow, high: line.tightHigh)
        }

        let xCenter = line.x + line.width / 2
        let yCenter = line.y + line.height / 2
        let projectedCenterY = yCenter - localSlope * (xCenter - projectionReferenceX)
        let effectiveSlope = isReliableSlope(line.slope) ? line.slope : localSlope
        let slantInflation = min(
            abs(effectiveSlope) * line.width,
            line.height * maximumSlantInflationRatio
        )
        let tightHeight = line.height - slantInflation
        return VerticalRange(
            low: projectedCenterY - tightHeight / 2,
            high: projectedCenterY + tightHeight / 2
        )
    }

    private static func localSlope(for line: OCRLine, samples: [SlopeSample]) -> Double? {
        let targetCenterY = line.y + line.height / 2
        let nearest = samples
            .map { sample in
                (sample: sample, distance: abs(sample.centerY - targetCenterY))
            }
            .filter { $0.distance <= localSlopeRadius }
            .sorted { lhs, rhs in
                if lhs.distance != rhs.distance { return lhs.distance < rhs.distance }
                return lhs.sample.index < rhs.sample.index
            }
            .prefix(localSlopeSampleLimit)
            .map { $0.sample.slope }

        guard nearest.count >= minimumLocalSlopeSamples else { return nil }
        let sorted = nearest.sorted()
        let middle = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[middle - 1] + sorted[middle]) / 2
        }
        return sorted[middle]
    }

    private static func isReliableSlope(_ slope: Double) -> Bool {
        let magnitude = abs(slope)
        return magnitude >= minimumSlopeMagnitude && magnitude < maximumSlopeMagnitude
    }
```

- [ ] **Step 2: Run the focused suite and verify GREEN**

Run:

```bash
swift test --package-path ReceiptSplitterCore --filter OCRRowComposerTests
```

Expected: 18 tests execute with 0 failures. In particular, the real Costco fixture produces the fourteen expected merchandise-area rows and `finalChargeTotal == 13_386`.

- [ ] **Step 3: Inspect the focused production diff**

Run:

```bash
git diff --check -- ReceiptSplitterCore/Sources/ReceiptSplitterCore/Parsing/OCRRowComposer.swift ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/OCRRowComposerTests.swift
git diff -- ReceiptSplitterCore/Sources/ReceiptSplitterCore/Parsing/OCRRowComposer.swift ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/OCRRowComposerTests.swift
```

Expected: no whitespace errors; the pre-existing slope-tightening and size-unit changes remain, and the only new behavior is local projected grouping plus its tests.

### Task 4: Verify the complete integration

**Files:**
- Verify: `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Parsing/OCRRowComposer.swift`
- Verify: `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/OCRRowComposerTests.swift`
- Verify unchanged integration through `ReceiptSplitterApp/ReceiptSplitterApp.xcworkspace`

- [ ] **Step 1: Run all Core tests**

Run:

```bash
swift test --package-path ReceiptSplitterCore
```

Expected: the complete Core test suite passes with 0 failures and no new warnings.

- [ ] **Step 2: Clear optional OCR bench variables from the booted simulator**

Run:

```bash
xcrun simctl spawn AC33DD4C-7C96-4BB8-B397-838219AE1997 launchctl unsetenv BENCH_IMAGE
xcrun simctl spawn AC33DD4C-7C96-4BB8-B397-838219AE1997 launchctl unsetenv BENCH_VARIANTS
```

Expected: both commands exit successfully without output, so optional real-image benches skip instead of reading stale input.

- [ ] **Step 3: Run the App test target**

Run:

```bash
xcodebuild \
  -workspace ReceiptSplitterApp/ReceiptSplitterApp.xcworkspace \
  -scheme ReceiptSplitterApp \
  -destination 'platform=iOS Simulator,id=AC33DD4C-7C96-4BB8-B397-838219AE1997' \
  -derivedDataPath /private/tmp/receipt-local-deskew-derived \
  -parallel-testing-enabled NO \
  test
```

Expected: `** TEST SUCCEEDED **`; environment-gated OCR preprocessing benches may report as skipped, but there are no failures.

- [ ] **Step 4: Run the real-layout test as the offline replay check**

Run:

```bash
swift test \
  --package-path ReceiptSplitterCore \
  --filter OCRRowComposerTests/testCurvedCostcoRowsKeepEachPriceWithItsPrintedLine
```

Expected: 1 test executes and passes. This fixture is the exact affected merchandise region from the device dump, so it verifies the Swift implementation without re-running the already-corrected JPEG through a second perspective transform.

- [ ] **Step 5: Confirm only scoped paths changed during this implementation**

Run:

```bash
git status --short
git diff --stat -- ReceiptSplitterCore/Sources/ReceiptSplitterCore/Parsing/OCRRowComposer.swift ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/OCRRowComposerTests.swift
```

Expected: the repository still contains the user's pre-existing dirty work; this implementation adds changes only to the two scoped OCR row-composition paths. Do not stage them automatically.

### Task 5: Handoff without absorbing pre-existing changes

**Files:**
- Review: `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Parsing/OCRRowComposer.swift`
- Review: `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/OCRRowComposerTests.swift`

- [ ] **Step 1: Summarize verification evidence**

Report the targeted test count, complete Core result, App result, Costco row sequence, and `13386`-cent checksum. State explicitly if an environment limitation prevents any command from running.

- [ ] **Step 2: Present the implementation diff without staging it**

Run:

```bash
git diff -- ReceiptSplitterCore/Sources/ReceiptSplitterCore/Parsing/OCRRowComposer.swift ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/OCRRowComposerTests.swift
```

Expected: a reviewable diff containing both pre-existing and newly added hunks. In the handoff, identify the newly added local-slope constants/helpers, projected ranges, four tests, and Costco fixture so the user can distinguish them.

- [ ] **Step 3: Ask before any implementation commit**

Do not run `git add` or `git commit` for the two dirty Swift files unless the user explicitly authorizes how the pre-existing hunks should be handled. This safety gate overrides the normal frequent-commit cadence because staging either whole file would absorb unrelated user work.
