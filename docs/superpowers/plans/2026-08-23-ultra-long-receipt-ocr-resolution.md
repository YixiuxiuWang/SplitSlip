# Ultra-Long Receipt OCR Resolution Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Recognize ultra-long receipts with raw Apple Vision vertical overlapping tiles while leaving the ordinary-receipt ML Kit multi-scale path and amount-merger safety unchanged.

**Architecture:** Keep `OCRRecognitionScalePlan.isAdaptive` as the strict aspect-ratio router. Ordinary receipts continue through the existing `2500 / 3000 / 3500` ML Kit calls and unchanged `MultiScaleAmountMerger`; adaptive receipts return early through a pure-planned, serial Apple Vision tile pipeline with line ownership, true range bounding boxes, global coordinate mapping, geometry-only residual deduplication, and one approved post-selection `Sdd.dd -> $dd.dd` right-column glyph correction.

**Tech Stack:** Swift 6, XCTest, UIKit/Core Image, Vision document segmentation, Google ML Kit Text Recognition, Swift Package Manager, CocoaPods, Xcode iOS Simulator.

---

## 2026-08-24 User-Approved Controlling Revision

This section supersedes every conflicting adaptive whole-image ML Kit step in the original Tasks 0–5 below. Those tasks remain only as the archival first-implementation record and must not be executed where they disagree with Tasks R1–R2.

The empirical decision matrix on the exact `1369×6385` Great Wall corrected fixture was:

| Candidate | Key-band result |
|---|---|
| ML Kit whole image | failed |
| ML Kit vertical tiles | failed |
| Apple Vision whole image | `13/14` |
| Apple Vision tiles plus geometric ownership | `14/14` |

`14/14` describes the engine-selection key-band probe, not every printed number. The production gate is 23 fixed normalized-y bands: 13 product prices, six `0.05` CRV values, one `0.20` CRV value, and `58.88 / 0.77 / 59.65`. Quantity, discount, and damaged left-column text can still be noisy. No implementation or test may infer a missing value from subtotal/total or choose a duplicate by text, amount, confidence, or business meaning.

### Controlling file map

- Modify `ReceiptSplitterApp/ReceiptSplitterApp/Services/VisionReceiptOCRService.swift`
  - Add the pure 4MP tile planner, midpoint ownership, bottom-left coordinate/slope mapping, non-whitespace range tokenization, whole-line token-box fallback, geometry-only cross-tile deduplication, serial raw Vision recognition, and the approved post-selection currency-glyph normalizer.
- Modify `ReceiptSplitterApp/ReceiptSplitterApp/Services/MLKitReceiptOCRService.swift`
  - Route only `plan.isAdaptive` receipts to the tiled Vision implementation and return before ML Kit alternates or merger; leave the ordinary branch byte-for-byte equivalent.
- Modify the already-mounted `ReceiptSplitterApp/ReceiptSplitterAppTests/OCRLayoutSortingTests.swift`
  - Add deterministic tile/geometry/token/dedup tests and replace the Great Wall keyword oracle with the fixed 23-band real-image gate. Do not edit the project file just to add a test file.
- Modify this plan and `docs/superpowers/specs/2026-08-23-ultra-long-receipt-ocr-resolution-design.md`
  - Record the user-approved revision and empirical evidence.
- Do not modify `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Parsing/MultiScaleAmountMerger.swift` or its tests. Its canonical-base protection remains unchanged, and the adaptive path bypasses it.

### Task R1: Replace adaptive whole-image ML Kit with Vision tiles

- [x] **Step 1: Write the failing deterministic and real-bench tests**

Add tests for exact Great Wall starts/heights `0/2800, 2200/2800, 3585/2800`, every-tile `<=4_000_000` pixels, midpoint ownership with boundary assigned to the following tile, single/small/invalid/impossible plans, bottom-left mapping and slope, non-whitespace token ranges, whole-line fallback, and geometry-only cross-tile winner selection. Keep the Great Wall and Costco fixtures environment-gated.

- [x] **Step 2: Capture RED before production edits**

Run the focused tile planner/geometry/dedup/bench classes with `xcodebuild`. Expected: nonzero exit with a missing new tile implementation type; a skip or zero-test run is not RED. Recorded result: exit `65`, `cannot find type 'VisionReceiptLineCandidate' in scope`.

- [x] **Step 3: Implement the minimal adaptive pipeline**

Use `maxTilePixels=4_000_000`, `tileHeight=min(2800, floor(4_000_000/sourceWidth), sourceHeight)`, `overlap=min(600,tileHeight/4)`, and `stride=tileHeight-overlap`. Crop the full raw prepared-source width serially. Configure `VNRecognizeTextRequest` as accurate, no language correction, `en-US + zh-Hans`. Decide ownership on the whole observation center before tokenization. Use `VNRecognizedText.boundingBox(for:)` and the approved bottom-offset/height/slope mapping. Fail the whole adaptive run on crop/request errors; preserve a whole recognized line if token ranges unexpectedly lack boxes.

- [x] **Step 4: Run focused GREEN and ordinary-path regression tests**

Expected: all deterministic tests pass; ordinary planner dimensions remain Costco `845×2500 / 1014×3000 / 1182×3500`; the no-environment bench run explicitly skips exactly the two external fixtures. Recorded focused result: exit `0`, 26 executed, 24 passed plus 2 explicit skips, 0 failures.

- [x] **Step 5: Run the exact Great Wall hard gate and strengthen its oracle**

Build for testing, copy the exact Desktop fixture into the generated simulator test-host app as a test artifact, re-sign that generated app, and set `BENCH_GREATWALL_IMAGE=__TESTHOST__/GreatWall.jpg` in a copied `.xctestrun`. This stable path is required with Xcode versions that recreate the simulator data container on every test launch. Run only the Great Wall bench and require all 23 bands, forbidden-value absence, tiled diagnostics, and the exact `You Saved: $6.99` row.

The first permissive oracle appeared to pass 23/23 but was invalid because it extracted `0.05` from `S0.05`. After review, the independent oracle was tightened to reject letter/sign-adjacent substrings. The unchanged real fixture then correctly failed at `21/23`: `crv-0.05-2` was `S0.05` and `product-2.25-1` was `S2.25`. This RED is the input to Task R2; the earlier 1/1 result is not acceptance evidence.

- [x] **Step 6: Complete fresh repository verification after Task R2**

Run full `swift test --package-path ReceiptSplitterCore`, the complete app test suite, a second no-environment bench confirmation, `git diff --check`, and status/diff inspection. If source or tests change, rerun the dedicated Great Wall xctestrun before committing.

Pre-R2 baseline results were Core exit `0` with 85 tests, full app exit `0` with 182 tests and 2 explicit fixture skips, and a clean `git diff --check`. These results must be rerun after the glyph fix and cannot be reused as final evidence.

Post-R2 recorded result (2026-08-24): Core exit `0` with 85/85 tests; the complete serial `.xcworkspace` app suite exited `0` with 185 total tests (183 passed plus 2 explicit fixture skips); the second no-environment bench exited `0` with its oracle test passed and both real fixtures explicitly skipped; the dedicated Great Wall rerun exited `0` with 1/1; `git diff --check` was clean; and the index remained empty with status limited to the four intentional R1/R2/plan tracked paths.

Final root rerun after every review fix (2026-08-24): Core again passed 85/85; a fresh-derived-data serial `.xcworkspace` run passed 185 tests and explicitly skipped the two unavailable external fixtures out of 187 total; a separate no-environment bench passed its strict-oracle unit test and explicitly skipped exactly those two fixtures; and the freshly built exact Great Wall fixture run passed 1/1 in 6.255 seconds with all 23 bands, forbidden-value absence, exact `You Saved: $6.99`, and the required three `1369×2800`/4MP diagnostics. The source fixture SHA-256 was `6759483efec66e7caa190dd83b96eb9ef583b8049507fe22230e5d8e22462921`.

- [x] **Step 7: Review and commit without integration**

Review spec compliance first and code quality second, resolve findings with a failing test, rerun all affected and final gates, then commit only the isolated-worktree paths with message `fix: recognize ultra-long receipts with Vision tiles`. Do not merge or update the original workspace branch.

### Task R2: Normalize only the proven adaptive Vision dollar-glyph confusion

**Files:**

- Modify: `ReceiptSplitterApp/ReceiptSplitterApp/Services/VisionReceiptOCRService.swift`
- Test: `ReceiptSplitterApp/ReceiptSplitterAppTests/OCRLayoutSortingTests.swift`
- Verify: `ReceiptSplitterApp/ReceiptSplitterApp/Services/MLKitReceiptOCRService.swift` ordinary branch remains unchanged by R2.

- [x] **Step 1: Add pure normalizer RED tests**

Add `VisionReceiptCurrencyGlyphNormalizerTests` around a wished-for `VisionReceiptCurrencyGlyphNormalizer.normalizing(_:)` API. The positive table must cover `S0.05 -> $0.05` and `S2,25 -> $2,25` at `x > 0.5`, asserting equality of every geometry field and `slope`. The negative table must preserve `$0.05`, `SAVED`, `S2.2`, `S12.345`, `SABC`, `s2.25`, `-S0.05`, `S-0.05`, `S0.05 F`, a left-column token, and an `x == 0.5` token byte-for-byte.

~~~swift
final class VisionReceiptCurrencyGlyphNormalizerTests: XCTestCase {
    func testRightColumnExactGlyphConfusionsChangeOnlyLeadingCharacter() {
        for (input, expected) in [("S0.05", "$0.05"), ("S2,25", "$2,25")] {
            let line = OCRLine(
                text: input,
                x: 0.612,
                y: 0.417,
                width: 0.0496,
                height: 0.018,
                slope: -0.031
            )

            XCTAssertEqual(
                VisionReceiptCurrencyGlyphNormalizer.normalizing(line),
                OCRLine(
                    text: expected,
                    x: line.x,
                    y: line.y,
                    width: line.width,
                    height: line.height,
                    slope: line.slope
                )
            )
        }
    }

    func testUnapprovedShapesAndColumnsRemainByteForByteUnchanged() {
        for text in [
            "$0.05", "SAVED", "S2.2", "S12.345", "SABC", "s2.25",
            "-S0.05", "S-0.05", "S0.05 F"
        ] {
            let line = OCRLine(text: text, x: 0.61, y: 0.4, width: 0.08, height: 0.02, slope: 0.01)
            XCTAssertEqual(VisionReceiptCurrencyGlyphNormalizer.normalizing(line), line, text)
        }

        for x in [0.49, 0.5] {
            let line = OCRLine(text: "S2.25", x: x, y: 0.4, width: 0.08, height: 0.02, slope: 0.01)
            XCTAssertEqual(VisionReceiptCurrencyGlyphNormalizer.normalizing(line), line, "x=\(x)")
        }
    }
}
~~~

Recorded result: the mounted test file covers both approved positive replacements with exact geometry/slope equality, every required unchanged shape and column boundary, and the additional four-digit rejection `S1234.56`.

- [x] **Step 2: Run focused tests and capture the expected RED**

Run the mounted app test target with only `VisionReceiptCurrencyGlyphNormalizerTests`. Expected: nonzero exit because `VisionReceiptCurrencyGlyphNormalizer` does not exist. A zero-test run, skip, or unrelated compiler error is not the required RED.

~~~bash
xcodebuild \
  -workspace ReceiptSplitterApp/ReceiptSplitterApp.xcworkspace \
  -scheme ReceiptSplitterApp \
  -destination 'platform=iOS Simulator,id=FFBFF5FF-9F85-4A70-843F-DC40F73C7559' \
  -parallel-testing-enabled NO \
  -only-testing:ReceiptSplitterAppTests/VisionReceiptCurrencyGlyphNormalizerTests \
  test
~~~

Recorded RED: exit `65` with three `cannot find 'VisionReceiptCurrencyGlyphNormalizer' in scope` diagnostics and no unrelated error; result bundle `/private/tmp/receipt-glyph-r2-red.xcresult`.

- [x] **Step 3: Implement the minimal pure rule after geometric selection**

Add one internal pure normalizer in `VisionReceiptOCRService.swift`. It must require `line.x > 0.5` and the full-string regular expression `^S[0-9]{1,3}[\.,][0-9]{2}$`, replace only the first character with `$`, and reconstruct `OCRLine` with the original `x/y/width/height/slope`. Apply it only after `VisionReceiptLineDeduplicator.selected(from:)` has completed and flattened its chosen tokens. Do not alter request candidates, ownership, dedupe, ML Kit, merger, or any numeric character.

~~~swift
enum VisionReceiptCurrencyGlyphNormalizer {
    static func normalizing(_ line: OCRLine) -> OCRLine {
        guard line.x > 0.5,
              line.text.range(
                of: #"^S[0-9]{1,3}[.,][0-9]{2}$"#,
                options: .regularExpression
              ) != nil else {
            return line
        }

        return OCRLine(
            text: "$\(line.text.dropFirst())",
            x: line.x,
            y: line.y,
            width: line.width,
            height: line.height,
            slope: line.slope
        )
    }
}

return VisionReceiptLineDeduplicator
    .selected(from: candidates)
    .flatMap(\.tokens)
    .map(VisionReceiptCurrencyGlyphNormalizer.normalizing)
~~~

Recorded result: one internal pure helper was added and invoked only after `selected(from:)` and token flattening. R2 made no edit to the ML Kit service, merger, parser/normalizer, thresholds, request settings, ownership, dedupe, or candidates.

- [x] **Step 4: Run focused GREEN and prove the strict real-image gate**

Rerun `VisionReceiptCurrencyGlyphNormalizerTests` plus all tile planner/geometry/token/dedupe tests. Then rebuild the exact Great Wall xctestrun and run the unchanged strict bench. Required result: all 23 fixed bands each contain exactly one accepted right-column amount; `S0.05` and `S2.25` no longer satisfy or bypass the oracle; forbidden values stay absent; the exact `You Saved: $6.99` row and Vision tile diagnostics remain present. Any failure is a hard stop.

~~~bash
RECEIPT_SIM_ID=FFBFF5FF-9F85-4A70-843F-DC40F73C7559
RECEIPT_REAL_DERIVED=/private/tmp/receipt-ultra-long-real-derived

xcodebuild \
  -workspace ReceiptSplitterApp/ReceiptSplitterApp.xcworkspace \
  -scheme ReceiptSplitterApp \
  -destination "platform=iOS Simulator,id=$RECEIPT_SIM_ID" \
  -derivedDataPath "$RECEIPT_REAL_DERIVED" \
  -parallel-testing-enabled NO \
  -only-testing:ReceiptSplitterAppTests/VisionReceiptCurrencyGlyphNormalizerTests \
  -only-testing:ReceiptSplitterAppTests/VisionReceiptTilePlannerTests \
  -only-testing:ReceiptSplitterAppTests/VisionReceiptTileGeometryTests \
  -only-testing:ReceiptSplitterAppTests/VisionReceiptLineDeduplicatorTests \
  test

xcodebuild \
  -workspace ReceiptSplitterApp/ReceiptSplitterApp.xcworkspace \
  -scheme ReceiptSplitterApp \
  -destination "platform=iOS Simulator,id=$RECEIPT_SIM_ID" \
  -derivedDataPath "$RECEIPT_REAL_DERIVED" \
  build-for-testing

RECEIPT_HOST_APP="$RECEIPT_REAL_DERIVED/Build/Products/Debug-iphonesimulator/ReceiptSplitterApp.app"
cp \
  /Users/xiuxiu/Desktop/ocr-GreatWallSupermarkat-1787510240-corrected.jpg \
  "$RECEIPT_HOST_APP/GreatWall.jpg"
/usr/bin/codesign --force --sign - "$RECEIPT_HOST_APP"

RECEIPT_SOURCE_XCTESTRUN=$(find "$RECEIPT_REAL_DERIVED/Build/Products" -maxdepth 1 -name '*.xctestrun' ! -name '*-GreatWall.xctestrun' -print -quit)
RECEIPT_GREATWALL_XCTESTRUN="$RECEIPT_REAL_DERIVED/Build/Products/ReceiptSplitterApp-GreatWall.xctestrun"
cp "$RECEIPT_SOURCE_XCTESTRUN" "$RECEIPT_GREATWALL_XCTESTRUN"
/usr/libexec/PlistBuddy \
  -c 'Add :TestConfigurations:0:TestTargets:0:EnvironmentVariables:BENCH_GREATWALL_IMAGE string __TESTHOST__/GreatWall.jpg' \
  "$RECEIPT_GREATWALL_XCTESTRUN"

xcodebuild \
  test-without-building \
  -xctestrun "$RECEIPT_GREATWALL_XCTESTRUN" \
  -destination "platform=iOS Simulator,id=$RECEIPT_SIM_ID" \
  -only-testing:ReceiptSplitterAppTests/UltraLongReceiptOCRBenchTests/testGreatWallPreparedImageRecoversPrintedAmounts
~~~

Recorded result: focused Vision tests exited `0` with 12/12 and no skips (`/private/tmp/receipt-glyph-r2-focused-green.xcresult`); fresh build-for-testing exited `0`; the staged fixture SHA-256 was `6759483efec66e7caa190dd83b96eb9ef583b8049507fe22230e5d8e22462921`; and the unchanged strict Great Wall gate exited `0` with 1/1, all 23 bands, forbidden-value absence, exact `You Saved: $6.99`, and the required 3-tile/1369×2800/4MP diagnostics (`/private/tmp/receipt-glyph-r2-greatwall-serial.xcresult`). An initial launch exited `65` before XCTest because the copied `.xctestrun` requested a simulator clone that remained in creation; an explicit serial override retried the identical test/oracle on the verified base simulator.

- [x] **Step 5: Rerun full verification and two-stage review**

Run full Core, the complete app suite, the no-environment fixture-skip bench, `git diff --check`, and path/status inspection. Then perform spec-compliance review followed by code-quality review. Resolve every Critical/Important finding through a new RED/GREEN cycle and repeat all affected gates before committing.

Recorded verification result before review fixes: Core passed 85/85; the full serial app suite passed 183 with 2 explicit skips out of 185 total (`/private/tmp/receipt-glyph-r2-full-app.xcresult`); the explicit no-environment bench passed its oracle and skipped both missing fixtures (`/private/tmp/receipt-glyph-r2-no-env-bench.xcresult`); diff hygiene and scope inspection were clean; and the local scope/safety/test-quality self-review found no blocking issue.

Spec-review fix (2026-08-24): the strict bench oracle previously rejected leading letter/number/`$`/sign adjacency but allowed the same malformed trailing adjacency. Four test-first cases (`0.05-`, `0.05+`, `$0.05-`, and `0.05$`) produced the expected assertion RED: exit `65`, one test failed with four `actual ["0.05"]` assertions (`/private/tmp/receipt-glyph-r2-oracle-review-red.xcresult`). Only the trailing negative-lookahead character class was made symmetric with the leading side. The oracle plus normalizer and deterministic Vision set then exited `0` with 13/13 (`/private/tmp/receipt-glyph-r2-oracle-review-green.xcresult`); fresh build-for-testing exited `0`; and the exact-fixture strict Great Wall gate exited `0` with 1/1 and unchanged 23-band, forbidden-value, exact-saved-row, and diagnostic assertions (`/private/tmp/receipt-glyph-r2-oracle-review-greatwall.xcresult`). Production normalization was not changed. The spec reviewer rechecked the fix and approved with no remaining Critical/Important finding.

Code-quality review fix B (2026-08-24): dedupe priority had measured a recognized line's center clearance from its crop edges, which could favor a taller seam-clipped box over a fully contained duplicate. Test-first mapper cases for global top-origin intervals `[2200,2360]` and `[2245,2295]`, plus a highly overlapping cross-tile dedupe case, produced the expected compile RED: exit `65` with four `VisionReceiptTileCoordinateMapper has no member 'distanceFromCropEdge'` diagnostics and one cascading key-path inference diagnostic (`/private/tmp/receipt-glyph-r2-clearance-red.xcresult`). A pure mapper helper now computes the minimum full-box clearance, clamped at zero, and only the dedupe-priority distance at the adaptive Vision call site uses it; center-based tile ownership and the dedupe algorithm, thresholds, ties, candidates, glyph normalizer, Vision configuration, and ordinary path remain unchanged. The normalizer/planner/geometry/dedupe/oracle focus exited `0` with 15/15 (`/private/tmp/receipt-glyph-r2-clearance-green.xcresult`); fresh build-for-testing exited `0` (`/private/tmp/receipt-glyph-r2-clearance-build.xcresult`); the exact source and staged fixture SHA-256 remained `6759483efec66e7caa190dd83b96eb9ef583b8049507fe22230e5d8e22462921`; and the unchanged strict Great Wall gate exited `0` with 1/1 and all 23 bands, forbidden-value absence, exact `You Saved: $6.99`, and required 3-tile/1369×2800/4MP diagnostics (`/private/tmp/receipt-glyph-r2-clearance-greatwall.xcresult`). The reviewer withdrew the transitive-dedupe concern after checking the actual non-overlapping tile-0/tile-2 topology, approved the full-box fix, and reported no remaining Critical/Important issue.

Final root verification and review result: Core passed 85/85; the fresh full app suite passed 185 and skipped 2 external fixtures out of 187; the no-environment bench passed 1 and skipped 2; and the exact Great Wall gate passed 1/1 with the unchanged strict oracle. The final independent whole-diff reviewer reported no Critical, Important, or Minor finding and marked the implementation ready to commit. The only known coverage limitation is that the exact Costco image is no longer present at its supplied Desktop path, so its optional real-image bench remains an explicit skip rather than a fabricated substitute.

## Execution context and file map

The remaining Tasks 0–5 document the superseded 2026-08-23 whole-image ML Kit iteration. They are retained for traceability only; Tasks R1–R2 above are the executable plan.

The design specification is:

- `docs/superpowers/specs/2026-08-23-ultra-long-receipt-ocr-resolution-design.md`

The primary workspace is intentionally dirty with unrelated user work. Execute this plan in an isolated worktree created from the then-current `feature/person-owed-detail` tip, which must contain both this plan and the design specification. The current working copies of the OCR service and diagnostics are reference material only; never stage the whole dirty tree.

Files changed by this plan:

- Modify `ReceiptSplitterApp/ReceiptSplitterApp/Services/MLKitReceiptOCRService.swift`
  - Own the pure scale planner, exact resampling, ML Kit multi-scale wiring, and the intentionally ported perspective-correction baseline.
- Modify `ReceiptSplitterApp/ReceiptSplitterApp/Services/ReceiptOCRService.swift`
  - Define the diagnostic payload and expose it through the OCR service protocol without changing persistence or UI.
- Modify `ReceiptSplitterApp/ReceiptSplitterAppTests/OCRLayoutSortingTests.swift`
  - Add deterministic planner, cap, deduplication, renderer, and failure-policy tests; reuse the existing test target to avoid touching the dirty project file.
- Create `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Parsing/MultiScaleAmountMerger.swift`
  - Add the multi-scale amount repair boundary with currency-aware semantic voting.
- Create `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/MultiScaleAmountMergerTests.swift`
  - Cover malformed repair, quorum, conflict, currency style, and slope preservation.

No parser prompt, CRV normalization, OCR row-composition threshold, persistence model, UI, Pod dependency, or Xcode project-file change belongs in this implementation.

The clean base has single-scale, full-resolution ML Kit recognition plus
`baselineSlope` and orientation baking. The dirty working copy contains the
already-proven perspective correction and fixed `2500/3000/3500` multi-scale
experiment that exposed this bug. Task 3 deliberately ports only those scoped
preprocessing functions before replacing their size selection with the approved
adaptive planner; it does not import the dirty diagnostic/parser/UI additions.

### Task 0: Create a clean execution worktree

**Files:**

- Verify only: repository status and the five implementation paths above.

- [ ] **Step 1: Record the original workspace state**

Run:

~~~bash
cd /Users/xiuxiu/Desktop/记账
git status --short --branch
git rev-parse HEAD
git diff --cached --name-only
git diff --name-only -z | xargs -0 shasum -a 256
git ls-files --others --exclude-standard -z | xargs -0 shasum -a 256
~~~

Expected:

- The branch is `feature/person-owed-detail`.
- HEAD contains both `docs/superpowers/specs/2026-08-23-ultra-long-receipt-ocr-resolution-design.md` and this plan.
- The index is empty.
- Existing tracked and untracked changes remain visible and must not be staged.
- Preserve the two ordered hash-manifest outputs in the execution log as the
  pre-work baseline; they cover the bytes of every tracked and untracked dirty
  file, not just the path names.

- [ ] **Step 2: Create an isolated branch and worktree**

Run through the required `using-git-worktrees` workflow, using these concrete names:

~~~bash
git worktree add -b codex/ultra-long-receipt-ocr /private/tmp/receipt-ultra-long-ocr-20260823 feature/person-owed-detail
~~~

Expected: a clean worktree at `/private/tmp/receipt-ultra-long-ocr-20260823` on branch `codex/ultra-long-receipt-ocr`.

- [ ] **Step 3: Install the locked app dependencies in the worktree**

Run:

~~~bash
pod install --deployment --project-directory=/private/tmp/receipt-ultra-long-ocr-20260823/ReceiptSplitterApp
~~~

Expected: CocoaPods reports installation success without changing `Podfile` or `Podfile.lock`.

- [ ] **Step 4: Verify isolation**

Run:

~~~bash
git -C /private/tmp/receipt-ultra-long-ocr-20260823 status --short --branch
cd /Users/xiuxiu/Desktop/记账
git status --short --branch
git diff --name-only -z | xargs -0 shasum -a 256
git ls-files --others --exclude-standard -z | xargs -0 shasum -a 256
~~~

Expected:

- The new worktree is clean.
- The original workspace has exactly the same dirty paths as Step 1.
- Both original-workspace hash manifests exactly match Step 1.

### Task 1: Add the deterministic ultra-long scale planner

**Files:**

- Modify: `ReceiptSplitterApp/ReceiptSplitterApp/Services/MLKitReceiptOCRService.swift`
- Modify: `ReceiptSplitterApp/ReceiptSplitterAppTests/OCRLayoutSortingTests.swift`

- [ ] **Step 1: Write the failing planner tests**

Append this independent test class to `OCRLayoutSortingTests.swift`:

~~~swift
final class OCRRecognitionScalePlannerTests: XCTestCase {
    func testAdaptiveActivationBoundaryIsStrictlyBelowOneThousandPixels() throws {
        let boundary = try OCRRecognitionScalePlanner.plan(
            sourceWidth: 1_000,
            sourceHeight: 3_000
        )
        XCTAssertFalse(boundary.isAdaptive)
        XCTAssertEqual(
            boundary.primary.targetSize,
            OCRPixelSize(width: 1_000, height: 3_000)
        )

        let belowBoundary = try OCRRecognitionScalePlanner.plan(
            sourceWidth: 999,
            sourceHeight: 3_000
        )
        XCTAssertTrue(belowBoundary.isAdaptive)
        XCTAssertEqual(belowBoundary.primary.targetSize.shortEdge, 1_200)
    }

    func testGreatWallUsesAdaptiveShortEdgesAndInwardRounding() throws {
        let plan = try OCRRecognitionScalePlanner.plan(
            sourceWidth: 1_369,
            sourceHeight: 6_385
        )

        XCTAssertTrue(plan.isAdaptive)
        XCTAssertEqual(
            plan.decisions.map(\.minimumShortEdge),
            [1_200, 1_000, 1_400]
        )
        XCTAssertEqual(
            try decision(.primary, in: plan).targetSize,
            OCRPixelSize(width: 1_200, height: 5_596)
        )
        XCTAssertEqual(
            try decision(.repairLow, in: plan).targetSize,
            OCRPixelSize(width: 1_000, height: 4_663)
        )
        XCTAssertEqual(
            try decision(.repairHigh, in: plan).targetSize,
            OCRPixelSize(width: 1_309, height: 6_108)
        )
    }

    func testEveryAdaptiveTargetStaysAtOrBelowEightMillionPixels() throws {
        let plan = try OCRRecognitionScalePlanner.plan(
            sourceWidth: 1_369,
            sourceHeight: 6_385
        )

        for decision in plan.decisions {
            XCTAssertLessThanOrEqual(
                decision.targetSize.pixelCount,
                8_000_000,
                "\(decision.role) exceeded the hard cap"
            )
        }

        let high = try decision(.repairHigh, in: plan)
        XCTAssertTrue(high.wasPixelCapped)
        XCTAssertEqual(high.targetSize.pixelCount, 7_995_372)
        XCTAssertFalse(high.meetsMinimumShortEdge)
    }

    func testCostcoKeepsLegacyFixedLongEdgeRasterDimensions() throws {
        let plan = try OCRRecognitionScalePlanner.plan(
            sourceWidth: 1_841,
            sourceHeight: 5_452
        )

        XCTAssertFalse(plan.isAdaptive)
        XCTAssertEqual(
            try decision(.primary, in: plan).targetSize,
            OCRPixelSize(width: 1_014, height: 3_000)
        )
        XCTAssertEqual(
            try decision(.repairLow, in: plan).targetSize,
            OCRPixelSize(width: 845, height: 2_500)
        )
        XCTAssertEqual(
            try decision(.repairHigh, in: plan).targetSize,
            OCRPixelSize(width: 1_182, height: 3_500)
        )
        XCTAssertFalse(plan.decisions.contains { $0.wasPixelCapped })
    }

    func testRotatedSourceProducesRotatedTargets() throws {
        let portrait = try OCRRecognitionScalePlanner.plan(
            sourceWidth: 1_369,
            sourceHeight: 6_385
        )
        let landscape = try OCRRecognitionScalePlanner.plan(
            sourceWidth: 6_385,
            sourceHeight: 1_369
        )

        for role in [
            OCRRecognitionScaleRole.primary,
            .repairLow,
            .repairHigh,
        ] {
            let portraitSize = try decision(role, in: portrait).targetSize
            let landscapeSize = try decision(role, in: landscape).targetSize
            XCTAssertEqual(landscapeSize.width, portraitSize.height)
            XCTAssertEqual(landscapeSize.height, portraitSize.width)
        }
    }

    func testPixelCapCannotBeBypassedByTwoPercentTolerance() throws {
        let plan = try OCRRecognitionScalePlanner.plan(
            sourceWidth: 999,
            sourceHeight: 8_100
        )
        let primary = plan.primary

        XCTAssertTrue(plan.isAdaptive)
        XCTAssertTrue(primary.wasPixelCapped)
        XCTAssertTrue(primary.shouldResample)
        XCTAssertNotEqual(primary.targetSize, plan.sourceSize)
        XCTAssertLessThanOrEqual(primary.targetSize.pixelCount, 8_000_000)
    }

    func testUncappedScaleWithinTwoPercentKeepsOriginalPixels() throws {
        let plan = try OCRRecognitionScalePlanner.plan(
            sourceWidth: 990,
            sourceHeight: 3_000
        )
        let low = try decision(.repairLow, in: plan)

        XCTAssertTrue(plan.isAdaptive)
        XCTAssertFalse(low.wasPixelCapped)
        XCTAssertFalse(low.shouldResample)
        XCTAssertEqual(low.targetSize, plan.sourceSize)
    }

    func testDuplicateCappedDimensionsAreRecognizedOnlyOnce() throws {
        let plan = try OCRRecognitionScalePlanner.plan(
            sourceWidth: 1_000,
            sourceHeight: 20_000
        )
        let repeated = OCRPixelSize(width: 632, height: 12_649)

        XCTAssertEqual(
            plan.decisions.map(\.targetSize),
            [repeated, repeated, repeated]
        )
        XCTAssertEqual(plan.uniqueTargets.count, 1)
        XCTAssertEqual(plan.uniqueTargets.map(\.role), [.primary])
        XCTAssertTrue(plan.alternates.isEmpty)
    }

    func testDiagnosticNoteReportsTargetAdaptiveCapAndShortfall() throws {
        let plan = try OCRRecognitionScalePlanner.plan(
            sourceWidth: 1_369,
            sourceHeight: 6_385
        )
        let note = plan.diagnosticNote

        XCTAssertTrue(note.contains("primary=1200×5596"), note)
        XCTAssertTrue(note.contains("自适应=是"), note)
        XCTAssertTrue(note.contains("8MP上限=repair-high"), note)
        XCTAssertTrue(note.contains("唯一尺度=3/3"), note)
        XCTAssertTrue(note.contains("未达最低短边=repair-high"), note)
    }

    func testInvalidSourceDimensionsFailDeterministically() {
        XCTAssertThrowsError(
            try OCRRecognitionScalePlanner.plan(
                sourceWidth: 0,
                sourceHeight: 6_385
            )
        ) { error in
            XCTAssertEqual(
                error as? OCRRecognitionScalePlanningError,
                .invalidSourceSize(width: 0, height: 6_385)
            )
        }
    }

    fileprivate func decision(
        _ role: OCRRecognitionScaleRole,
        in plan: OCRRecognitionScalePlan
    ) throws -> OCRRecognitionScaleDecision {
        try XCTUnwrap(plan.decisions.first { $0.role == role })
    }
}
~~~

- [ ] **Step 2: Run the focused test to verify RED**

Run from the isolated worktree:

~~~bash
xcodebuild \
  -workspace ReceiptSplitterApp/ReceiptSplitterApp.xcworkspace \
  -scheme ReceiptSplitterApp \
  -destination 'platform=iOS Simulator,id=FFBFF5FF-9F85-4A70-843F-DC40F73C7559' \
  -parallel-testing-enabled NO \
  -only-testing:ReceiptSplitterAppTests/OCRRecognitionScalePlannerTests \
  test
~~~

Expected: compilation fails because `OCRRecognitionScalePlanner` and its value types do not exist. A skip or zero-test run is not an acceptable RED result.

- [ ] **Step 3: Add the minimal pure planner**

Insert the following internal types before `MLKitReceiptOCRService` in `MLKitReceiptOCRService.swift`:

~~~swift
struct OCRPixelSize: Hashable, Sendable {
    let width: Int
    let height: Int

    var longEdge: Int { max(width, height) }
    var shortEdge: Int { min(width, height) }
    var pixelCount: Int64 { Int64(width) * Int64(height) }

    func oriented(longEdge: Int, shortEdge: Int) -> OCRPixelSize {
        width >= height
            ? OCRPixelSize(width: longEdge, height: shortEdge)
            : OCRPixelSize(width: shortEdge, height: longEdge)
    }
}

enum OCRRecognitionScaleRole: String, Equatable, Sendable {
    case primary
    case repairLow = "repair-low"
    case repairHigh = "repair-high"
}

struct OCRRecognitionScaleDecision: Equatable, Sendable {
    let role: OCRRecognitionScaleRole
    let nominalLongEdge: Int
    let minimumShortEdge: Int
    let targetSize: OCRPixelSize
    let wasPixelCapped: Bool
    let meetsMinimumShortEdge: Bool
    let shouldResample: Bool
    let allowsOriginalFallback: Bool
}

struct OCRRecognitionScalePlan: Equatable, Sendable {
    let sourceSize: OCRPixelSize
    let isAdaptive: Bool
    let decisions: [OCRRecognitionScaleDecision]
    let uniqueTargets: [OCRRecognitionScaleDecision]

    var primary: OCRRecognitionScaleDecision {
        uniqueTargets[0]
    }

    var alternates: [OCRRecognitionScaleDecision] {
        Array(uniqueTargets.dropFirst())
    }

    var diagnosticNote: String {
        let capped = decisions
            .filter { $0.wasPixelCapped }
            .map { $0.role.rawValue }
        let unmet = decisions
            .filter { isAdaptive && !$0.meetsMinimumShortEdge }
            .map { $0.role.rawValue }

        var result =
            "OCR尺度 primary=\(primary.targetSize.width)×\(primary.targetSize.height)" +
            "，自适应=\(isAdaptive ? "是" : "否")" +
            "，8MP上限=\(capped.isEmpty ? "未触发" : capped.joined(separator: ","))" +
            "，唯一尺度=\(uniqueTargets.count)/\(decisions.count)"

        if !unmet.isEmpty {
            result += "，未达最低短边=\(unmet.joined(separator: ","))"
        }
        return result
    }
}

enum OCRRecognitionScalePlanningError: Error, Equatable, Sendable {
    case invalidSourceSize(width: Int, height: Int)
}

enum OCRRecognitionScalePlanner {
    static let adaptiveActivationShortEdge = 1_000
    static let maximumPixelCount: Int64 = 8_000_000
    static let resamplingTolerance = 0.02

    private struct Policy: Sendable {
        let role: OCRRecognitionScaleRole
        let nominalLongEdge: Int
        let minimumShortEdge: Int
    }

    private static let policies: [Policy] = [
        Policy(role: .primary, nominalLongEdge: 3_000, minimumShortEdge: 1_200),
        Policy(role: .repairLow, nominalLongEdge: 2_500, minimumShortEdge: 1_000),
        Policy(role: .repairHigh, nominalLongEdge: 3_500, minimumShortEdge: 1_400),
    ]

    static func plan(
        sourceWidth: Int,
        sourceHeight: Int
    ) throws -> OCRRecognitionScalePlan {
        guard sourceWidth > 0, sourceHeight > 0 else {
            throw OCRRecognitionScalePlanningError.invalidSourceSize(
                width: sourceWidth,
                height: sourceHeight
            )
        }

        let source = OCRPixelSize(width: sourceWidth, height: sourceHeight)
        let isAdaptive =
            Int64(source.shortEdge) * 3_000
            < Int64(source.longEdge) * Int64(adaptiveActivationShortEdge)

        let decisions = policies.map {
            decision(source: source, policy: $0, isAdaptive: isAdaptive)
        }

        var seen = Set<OCRPixelSize>()
        let uniqueTargets = decisions.filter {
            seen.insert($0.targetSize).inserted
        }

        return OCRRecognitionScalePlan(
            sourceSize: source,
            isAdaptive: isAdaptive,
            decisions: decisions,
            uniqueTargets: uniqueTargets
        )
    }

    private static func decision(
        source: OCRPixelSize,
        policy: Policy,
        isAdaptive: Bool
    ) -> OCRRecognitionScaleDecision {
        let nominalFactor =
            Double(policy.nominalLongEdge) / Double(source.longEdge)

        var factor = nominalFactor
        var wasPixelCapped = false

        if isAdaptive {
            let minimumShortFactor =
                Double(policy.minimumShortEdge) / Double(source.shortEdge)
            let requiredFactor = max(nominalFactor, minimumShortFactor)
            let pixelCapFactor = sqrt(
                Double(maximumPixelCount) / Double(source.pixelCount)
            )
            wasPixelCapped = pixelCapFactor < requiredFactor
            factor = min(requiredFactor, pixelCapFactor)
        }

        let shouldResample =
            wasPixelCapped || abs(factor - 1) > resamplingTolerance

        let target: OCRPixelSize
        if !shouldResample {
            target = source
        } else {
            var targetLong: Int
            var targetShort: Int

            if wasPixelCapped {
                targetLong = max(
                    1,
                    Int((Double(source.longEdge) * factor).rounded(.down))
                )
                targetShort = max(
                    1,
                    Int((Double(source.shortEdge) * factor).rounded(.down))
                )
            } else if isAdaptive {
                let minimumShortFactor =
                    Double(policy.minimumShortEdge) / Double(source.shortEdge)

                if minimumShortFactor >= nominalFactor {
                    targetShort = policy.minimumShortEdge
                    targetLong = max(
                        1,
                        Int(
                            (Double(source.longEdge) * minimumShortFactor)
                                .rounded(.down)
                        )
                    )
                } else {
                    targetLong = policy.nominalLongEdge
                    targetShort = max(
                        1,
                        Int(
                            (Double(source.shortEdge) * nominalFactor)
                                .rounded(.down)
                        )
                    )
                }
            } else {
                targetLong = policy.nominalLongEdge
                targetShort = max(
                    1,
                    Int(
                        (Double(source.shortEdge) * nominalFactor)
                            .rounded(.up)
                    )
                )
            }

            if isAdaptive {
                while Int64(targetLong) * Int64(targetShort)
                        > maximumPixelCount,
                      targetLong > 1 {
                    targetLong -= 1
                }
            }

            target = source.oriented(
                longEdge: targetLong,
                shortEdge: targetShort
            )
        }

        return OCRRecognitionScaleDecision(
            role: policy.role,
            nominalLongEdge: policy.nominalLongEdge,
            minimumShortEdge: policy.minimumShortEdge,
            targetSize: target,
            wasPixelCapped: wasPixelCapped,
            meetsMinimumShortEdge:
                !isAdaptive || target.shortEdge >= policy.minimumShortEdge,
            shouldResample: shouldResample,
            allowsOriginalFallback:
                !isAdaptive && policy.role == .primary
        )
    }
}
~~~

- [ ] **Step 4: Run the focused planner tests to verify GREEN**

Run:

~~~bash
xcodebuild \
  -workspace ReceiptSplitterApp/ReceiptSplitterApp.xcworkspace \
  -scheme ReceiptSplitterApp \
  -destination 'platform=iOS Simulator,id=FFBFF5FF-9F85-4A70-843F-DC40F73C7559' \
  -parallel-testing-enabled NO \
  -only-testing:ReceiptSplitterAppTests/OCRRecognitionScalePlannerTests \
  test
~~~

Expected: `OCRRecognitionScalePlannerTests` executes 10 tests with 0 failures and 0 skips.

- [ ] **Step 5: Commit the planner**

Run:

~~~bash
git add \
  ReceiptSplitterApp/ReceiptSplitterApp/Services/MLKitReceiptOCRService.swift \
  ReceiptSplitterApp/ReceiptSplitterAppTests/OCRLayoutSortingTests.swift
git diff --cached --check
git commit -m "feat: plan adaptive OCR scales for long receipts"
~~~

Expected: one commit containing only the planner and its deterministic tests.

### Task 2: Make multi-scale amount repair currency-aware

**Files:**

- Create: `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Parsing/MultiScaleAmountMerger.swift`
- Create: `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/MultiScaleAmountMergerTests.swift`

- [ ] **Step 1: Create the failing Core test file**

Create `MultiScaleAmountMergerTests.swift` with:

~~~swift
import XCTest
@testable import ReceiptSplitterCore

final class MultiScaleAmountMergerTests: XCTestCase {
    private func amount(
        _ text: String,
        y: Double,
        x: Double = 0.604,
        slope: Double = 0
    ) -> OCRLine {
        OCRLine(
            text: text,
            x: x,
            y: y,
            width: 0.0496,
            height: 0.018,
            slope: slope
        )
    }

    func testRepairsMalformedAmountFromAnotherScale() {
        let repaired = MultiScaleAmountMerger.repairingAmountTokens(
            base: [amount("59", y: 0.576)],
            alternates: [[amount("3.59", y: 0.576)]]
        )
        XCTAssertEqual(repaired.map(\.text), ["3.59"])
    }

    func testRepairsGlyphConfusionFromAnotherScale() {
        let repaired = MultiScaleAmountMerger.repairingAmountTokens(
            base: [amount("E,99", y: 0.592)],
            alternates: [[amount("6.99", y: 0.592)]]
        )
        XCTAssertEqual(repaired.map(\.text), ["6.99"])
    }

    func testWellFormedBaseAmountIsNeverOverwritten() {
        let repaired = MultiScaleAmountMerger.repairingAmountTokens(
            base: [amount("3.99", y: 0.630)],
            alternates: [[amount("8.99", y: 0.630)]]
        )
        XCTAssertEqual(repaired.map(\.text), ["3.99"])
    }

    func testConflictingScalesLeaveBaseUntouched() {
        let repaired = MultiScaleAmountMerger.repairingAmountTokens(
            base: [amount("59", y: 0.576)],
            alternates: [
                [amount("3.59", y: 0.576)],
                [amount("8.59", y: 0.576)],
            ]
        )
        XCTAssertEqual(repaired.map(\.text), ["59"])
    }

    func testInsertsMissingAmountOnlyWithQuorum() {
        let base = [
            OCRLine(
                text: "SPINACH",
                x: 0.20,
                y: 0.483,
                width: 0.084,
                height: 0.020
            )
        ]

        let singleVote = MultiScaleAmountMerger.repairingAmountTokens(
            base: base,
            alternates: [[amount("1.29", y: 0.483)]]
        )
        XCTAssertEqual(singleVote.count, 1)

        let twoVotes = MultiScaleAmountMerger.repairingAmountTokens(
            base: base,
            alternates: [
                [amount("1.29", y: 0.483)],
                [amount("1.29", y: 0.483)],
            ]
        )
        XCTAssertEqual(twoVotes.count, 2)
        XCTAssertEqual(twoVotes.last?.text, "1.29")
    }

    func testDuplicateTokensFromOneAlternateScaleDoNotCreateQuorum() {
        let base = [
            OCRLine(
                text: "BEEF BANANA SHANK",
                x: 0.20,
                y: 0.483,
                width: 0.30,
                height: 0.020
            )
        ]
        let repaired = MultiScaleAmountMerger.repairingAmountTokens(
            base: base,
            alternates: [[
                amount("$16.01", y: 0.483),
                amount("16,01", y: 0.484),
            ]]
        )

        XCTAssertEqual(repaired, base)
    }

    func testTokensOutsideAmountColumnAreIgnored() {
        let base = [
            OCRLine(
                text: "0.64",
                x: 0.26,
                y: 0.504,
                width: 0.049,
                height: 0.016
            )
        ]
        let alternates = [[
            OCRLine(
                text: "9.99",
                x: 0.26,
                y: 0.504,
                width: 0.049,
                height: 0.016
            )
        ]]
        let repaired = MultiScaleAmountMerger.repairingAmountTokens(
            base: base,
            alternates: alternates
        )
        XCTAssertEqual(repaired, base)
    }

    func testNoAlternatesIsANoOp() {
        let base = [amount("59", y: 0.576)]
        XCTAssertEqual(
            MultiScaleAmountMerger.repairingAmountTokens(
                base: base,
                alternates: []
            ),
            base
        )
    }

    func testCurrencyAndDecimalSeparatorVariantsShareSemanticValue() {
        for text in ["16.01", "16,01", "$16.01", "$16,01"] {
            XCTAssertEqual(
                MultiScaleAmountMerger.canonicalAmount(text),
                "16.01",
                text
            )
        }
        XCTAssertNil(MultiScaleAmountMerger.canonicalAmount("16.1"))
        XCTAssertNil(MultiScaleAmountMerger.canonicalAmount("E,99"))
    }

    func testCurrencyRepairPreservesBaseStyleGeometryAndSlope() {
        let base = [
            amount("$16.1", y: 0.417, x: 0.612, slope: -0.031)
        ]
        let alternates = [
            [amount("$16.01", y: 0.417)],
            [amount("16,01", y: 0.417)],
        ]

        let repaired = MultiScaleAmountMerger.repairingAmountTokens(
            base: base,
            alternates: alternates
        )

        XCTAssertEqual(
            repaired,
            [
                OCRLine(
                    text: "$16.01",
                    x: 0.612,
                    y: 0.417,
                    width: 0.0496,
                    height: 0.018,
                    slope: -0.031
                )
            ]
        )
    }

    func testMixedStyleQuorumInsertionPreservesFirstSampleVerbatim() {
        let base = [
            OCRLine(
                text: "BEEF BANANA SHANK",
                x: 0.20,
                y: 0.483,
                width: 0.30,
                height: 0.020
            )
        ]
        let firstSample = amount(
            "$16,01",
            y: 0.483,
            x: 0.611,
            slope: 0.024
        )

        let repaired = MultiScaleAmountMerger.repairingAmountTokens(
            base: base,
            alternates: [
                [firstSample],
                [amount("16.01", y: 0.483)],
            ]
        )

        XCTAssertEqual(repaired.count, 2)
        XCTAssertEqual(repaired.last, firstSample)
    }

    func testWellFormedCurrencyBaseAmountIsNeverOverwritten() {
        let base = [amount("$8.05", y: 0.630, slope: -0.018)]
        let repaired = MultiScaleAmountMerger.repairingAmountTokens(
            base: base,
            alternates: [[amount("$0.05", y: 0.630)]]
        )
        XCTAssertEqual(repaired, base)
    }

    func testConflictingCurrencyStylesLeaveMalformedBaseUntouched() {
        let base = [amount("$16.1", y: 0.417, slope: -0.031)]
        let repaired = MultiScaleAmountMerger.repairingAmountTokens(
            base: base,
            alternates: [
                [amount("$16.01", y: 0.417)],
                [amount("18,01", y: 0.417)],
            ]
        )
        XCTAssertEqual(repaired, base)
    }

    func testHawaiiReceiptRepairedEndToEnd() {
        let base = [
            amount("3.99", y: 0.630),
            amount("2.99", y: 0.611),
            amount("E,99", y: 0.592),
            amount("59", y: 0.576),
            amount("2.99", y: 0.555),
            amount("3.59", y: 0.536),
            amount("0.38", y: 0.518),
            amount("1.29", y: 0.480),
            amount("0,49", y: 0.461),
        ]
        let good = [
            amount("3.99", y: 0.630),
            amount("2.99", y: 0.611),
            amount("6.99", y: 0.592),
            amount("3.59", y: 0.576),
            amount("2.99", y: 0.555),
            amount("3.59", y: 0.536),
            amount("0.38", y: 0.518),
            amount("1.29", y: 0.480),
            amount("0.49", y: 0.461),
        ]

        let repaired = MultiScaleAmountMerger.repairingAmountTokens(
            base: base,
            alternates: [good]
        )

        XCTAssertEqual(
            repaired.map(\.text),
            [
                "3.99", "2.99", "6.99", "3.59", "2.99",
                "3.59", "0.38", "1.29", "0,49",
            ]
        )
        let sum = repaired
            .compactMap { MultiScaleAmountMerger.canonicalAmount($0.text) }
            .compactMap(Double.init)
            .reduce(0, +)
        XCTAssertEqual(sum, 26.30, accuracy: 0.001)
    }
}
~~~

- [ ] **Step 2: Run the Core test to verify RED**

Run:

~~~bash
swift test \
  --package-path ReceiptSplitterCore \
  --filter MultiScaleAmountMergerTests
~~~

Expected: compilation fails because `MultiScaleAmountMerger` does not exist.

- [ ] **Step 3: Add the minimal currency-aware merger**

Create `MultiScaleAmountMerger.swift` with:

~~~swift
import Foundation

public enum MultiScaleAmountMerger {
    private static let amountColumnMinX = 0.5
    private static let rowTolerance = 0.008
    private static let insertionQuorum = 2

    public static func repairingAmountTokens(
        base: [OCRLine],
        alternates: [[OCRLine]]
    ) -> [OCRLine] {
        guard !alternates.isEmpty else { return base }

        var canonicalByRow: [
            (
                y: Double,
                values: Set<String>,
                sample: OCRLine,
                votingScaleIndices: Set<Int>
            )
        ] = []

        for (scaleIndex, lines) in alternates.enumerated() {
            for line in lines where isInAmountColumn(line) {
                guard let canonical = canonicalAmount(line.text) else {
                    continue
                }
                if let index = canonicalByRow.firstIndex(
                    where: { abs($0.y - line.y) < rowTolerance }
                ) {
                    canonicalByRow[index].values.insert(canonical)
                    canonicalByRow[index].votingScaleIndices.insert(
                        scaleIndex
                    )
                } else {
                    canonicalByRow.append(
                        (line.y, [canonical], line, [scaleIndex])
                    )
                }
            }
        }

        var repaired = base
        var consumedRows = Set<Int>()

        for index in repaired.indices {
            let line = repaired[index]
            guard isInAmountColumn(line),
                  looksLikeAmountAttempt(line.text),
                  canonicalAmount(line.text) == nil else {
                continue
            }
            guard let rowIndex = canonicalByRow.firstIndex(
                where: { abs($0.y - line.y) < rowTolerance }
            ) else {
                continue
            }
            let row = canonicalByRow[rowIndex]
            guard row.values.count == 1,
                  let value = row.values.first else {
                continue
            }

            repaired[index] = OCRLine(
                text: styledAmount(
                    value,
                    preservingCurrencyStyleOf: line.text
                ),
                x: line.x,
                y: line.y,
                width: line.width,
                height: line.height,
                slope: line.slope
            )
            consumedRows.insert(rowIndex)
        }

        for (rowIndex, row) in canonicalByRow.enumerated()
        where !consumedRows.contains(rowIndex) {
            guard row.values.count == 1,
                  row.votingScaleIndices.count >= insertionQuorum else {
                continue
            }
            let alreadyHasAmount = repaired.contains {
                isInAmountColumn($0)
                    && abs($0.y - row.y) < rowTolerance
            }
            guard !alreadyHasAmount else { continue }
            repaired.append(row.sample)
        }

        return repaired
    }

    private static func isInAmountColumn(_ line: OCRLine) -> Bool {
        line.x > amountColumnMinX
    }

    private static func styledAmount(
        _ canonicalValue: String,
        preservingCurrencyStyleOf text: String
    ) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("$")
            ? "$\(canonicalValue)"
            : canonicalValue
    }

    static func canonicalAmount(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.range(
            of: #"^\$?\d{1,3}[.,]\d{2}$"#,
            options: .regularExpression
        ) != nil else {
            return nil
        }
        let numericText = trimmed.hasPrefix("$")
            ? String(trimmed.dropFirst())
            : trimmed
        return numericText.replacingOccurrences(of: ",", with: ".")
    }

    static func looksLikeAmountAttempt(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains(where: \.isNumber) else { return false }
        return trimmed.count <= 6
    }
}
~~~

- [ ] **Step 4: Run focused and full Core tests**

Run:

~~~bash
swift test \
  --package-path ReceiptSplitterCore \
  --filter MultiScaleAmountMergerTests
swift test --package-path ReceiptSplitterCore
~~~

Expected:

- `MultiScaleAmountMergerTests` executes 14 tests with 0 failures.
- The complete Core suite has 0 failures.

- [ ] **Step 5: Commit the amount-repair boundary**

Run:

~~~bash
git add \
  ReceiptSplitterCore/Sources/ReceiptSplitterCore/Parsing/MultiScaleAmountMerger.swift \
  ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/MultiScaleAmountMergerTests.swift
git diff --cached --check
git commit -m "fix: repair currency-prefixed OCR amounts"
~~~

Expected: the commit contains exactly the two new Core files.

### Task 3: Wire adaptive targets into ML Kit with safe failure behavior

**Files:**

- Modify: `ReceiptSplitterApp/ReceiptSplitterApp/Services/MLKitReceiptOCRService.swift`
- Modify: `ReceiptSplitterApp/ReceiptSplitterApp/Services/ReceiptOCRService.swift`
- Modify: `ReceiptSplitterApp/ReceiptSplitterAppTests/OCRLayoutSortingTests.swift`

- [ ] **Step 1: Add failing resampling and fallback tests**

Append this extension after `OCRRecognitionScalePlannerTests`:

~~~swift
extension OCRRecognitionScalePlannerTests {
    func testAdaptivePrimaryResizeFailureDoesNotUseOriginalImage() throws {
        let plan = try OCRRecognitionScalePlanner.plan(
            sourceWidth: 1_369,
            sourceHeight: 6_385
        )
        let source = UIImage()

        XCTAssertFalse(plan.primary.allowsOriginalFallback)
        XCTAssertThrowsError(
            try MLKitReceiptOCRService.recognitionImage(
                from: source,
                decision: plan.primary,
                resampler: { _, _ in nil }
            )
        ) { error in
            XCTAssertEqual(
                error as? MLKitReceiptOCRError,
                .imageResamplingFailed(
                    role: .primary,
                    target: OCRPixelSize(width: 1_200, height: 5_596)
                )
            )
        }
    }

    func testOrdinaryPrimaryResizeFailurePreservesLegacyFallback() throws {
        let plan = try OCRRecognitionScalePlanner.plan(
            sourceWidth: 1_841,
            sourceHeight: 5_452
        )
        let source = UIImage()

        XCTAssertTrue(plan.primary.allowsOriginalFallback)
        let result = try MLKitReceiptOCRService.recognitionImage(
            from: source,
            decision: plan.primary,
            resampler: { _, _ in nil }
        )
        XCTAssertTrue(result === source)
    }

    func testAlternateResizeFailureIsSkippedInsteadOfUsingOriginal() throws {
        let plan = try OCRRecognitionScalePlanner.plan(
            sourceWidth: 1_841,
            sourceHeight: 5_452
        )
        let low = try decision(.repairLow, in: plan)

        XCTAssertFalse(low.allowsOriginalFallback)
        let result = try? MLKitReceiptOCRService.recognitionImage(
            from: UIImage(),
            decision: low,
            resampler: { _, _ in nil }
        )
        XCTAssertNil(result)
    }

    func testDefaultRendererProducesExactIntegerTargetDimensions() throws {
        let source = UIGraphicsImageRenderer(
            size: CGSize(width: 100, height: 400)
        ).image { context in
            UIColor.white.setFill()
            context.fill(
                CGRect(x: 0, y: 0, width: 100, height: 400)
            )
        }
        let decision = OCRRecognitionScaleDecision(
            role: .primary,
            nominalLongEdge: 480,
            minimumShortEdge: 120,
            targetSize: OCRPixelSize(width: 120, height: 480),
            wasPixelCapped: false,
            meetsMinimumShortEdge: true,
            shouldResample: true,
            allowsOriginalFallback: false
        )

        let result = try MLKitReceiptOCRService.recognitionImage(
            from: source,
            decision: decision
        )

        XCTAssertEqual(result.cgImage?.width, 120)
        XCTAssertEqual(result.cgImage?.height, 480)
    }
}
~~~

- [ ] **Step 2: Run the focused tests to verify RED**

Run:

~~~bash
xcodebuild \
  -workspace ReceiptSplitterApp/ReceiptSplitterApp.xcworkspace \
  -scheme ReceiptSplitterApp \
  -destination 'platform=iOS Simulator,id=FFBFF5FF-9F85-4A70-843F-DC40F73C7559' \
  -parallel-testing-enabled NO \
  -only-testing:ReceiptSplitterAppTests/OCRRecognitionScalePlannerTests \
  test
~~~

Expected: compilation fails because `MLKitReceiptOCRError` and `recognitionImage` do not exist.

- [ ] **Step 3: Add the diagnostic protocol boundary**

Replace the file prefix from the first import through the existing protocol declaration with:

~~~swift
import UIKit
import ReceiptSplitterCore

/// Debug-only data from the most recent OCR run.
/// correctedImage is the perspective-corrected, pre-scale image; actual
/// recognition sizes are recorded in note.
struct ReceiptOCRDiagnostics: Sendable {
    let didCorrectPerspective: Bool
    let correctedImage: UIImage?
    let note: String
}

protocol ReceiptOCRServicing: Sendable {
    func recognizeReceipt(in image: UIImage) async throws -> OCRLayout
    var lastDiagnostics: ReceiptOCRDiagnostics? { get }
}

extension ReceiptOCRServicing {
    var lastDiagnostics: ReceiptOCRDiagnostics? { nil }
}
~~~

- [ ] **Step 4: Add exact resampling and error behavior**

Add the typed Core Image filter import immediately after `import CoreImage` so
the renderer compiles before its GREEN test:

~~~swift
import CoreImage.CIFilterBuiltins
~~~

Add these types after the planner in `MLKitReceiptOCRService.swift`:

~~~swift
enum MLKitReceiptOCRError: LocalizedError, Equatable, Sendable {
    case imageResamplingFailed(
        role: OCRRecognitionScaleRole,
        target: OCRPixelSize
    )

    var errorDescription: String? {
        switch self {
        case let .imageResamplingFailed(role, target):
            return
                "OCR \(role.rawValue) 缩放到 " +
                "\(target.width)×\(target.height) 失败"
        }
    }
}
~~~

Inside `MLKitReceiptOCRService` add:

~~~swift
typealias OCRImageResampler = (UIImage, OCRPixelSize) -> UIImage?

static func recognitionImage(
    from source: UIImage,
    decision: OCRRecognitionScaleDecision,
    resampler: OCRImageResampler? = nil
) throws -> UIImage {
    guard decision.shouldResample else { return source }

    let resize = resampler ?? { image, target in
        Self.scaled(image, to: target)
    }
    if let resized = resize(source, decision.targetSize) {
        return resized
    }
    if decision.allowsOriginalFallback {
        return source
    }
    throw MLKitReceiptOCRError.imageResamplingFailed(
        role: decision.role,
        target: decision.targetSize
    )
}

private static func scaled(
    _ image: UIImage,
    to target: OCRPixelSize
) -> UIImage? {
    guard let cgImage = image.cgImage,
          target.width > 0,
          target.height > 0 else {
        return nil
    }

    let input = CIImage(cgImage: cgImage)
    let xScale = CGFloat(target.width) / CGFloat(cgImage.width)
    let yScale = CGFloat(target.height) / CGFloat(cgImage.height)

    let filter = CIFilter.lanczosScaleTransform()
    filter.inputImage = input
    filter.scale = Float(yScale)
    filter.aspectRatio = Float(xScale / yScale)

    guard let output = filter.outputImage else { return nil }
    let renderRect = CGRect(
        x: output.extent.minX,
        y: output.extent.minY,
        width: CGFloat(target.width),
        height: CGFloat(target.height)
    )
    guard let rendered = ciContext.createCGImage(
        output,
        from: renderRect
    ),
    rendered.width == target.width,
    rendered.height == target.height else {
        return nil
    }
    return UIImage(cgImage: rendered)
}
~~~

- [ ] **Step 5: Run the focused tests to verify the failure seam and renderer**

Run:

~~~bash
xcodebuild \
  -workspace ReceiptSplitterApp/ReceiptSplitterApp.xcworkspace \
  -scheme ReceiptSplitterApp \
  -destination 'platform=iOS Simulator,id=FFBFF5FF-9F85-4A70-843F-DC40F73C7559' \
  -parallel-testing-enabled NO \
  -only-testing:ReceiptSplitterAppTests/OCRRecognitionScalePlannerTests \
  test
~~~

Expected: 14 planner/renderer tests pass with 0 failures and 0 skips.

- [ ] **Step 6: Wire the planner into prepared-image recognition**

Add Vision for the scoped perspective-correction methods. The other imports,
including `CoreImage.CIFilterBuiltins` from Step 4, are already present:

~~~swift
import Vision
~~~

Change the class declaration and main entry point to:

~~~swift
final class MLKitReceiptOCRService:
    ReceiptOCRServicing,
    @unchecked Sendable
{
    private static let ciContext = CIContext()
    private(set) var lastDiagnostics: ReceiptOCRDiagnostics?

    func recognizeReceipt(in image: UIImage) async throws -> OCRLayout {
        guard let cgImage = image.cgImage else {
            return OCRLayout(lines: [])
        }

        let upright = Self.uprightCGImage(
            cgImage,
            orientation: image.imageOrientation
        )
        let corrected = Self.perspectiveCorrected(upright)
        let prepared = UIImage(cgImage: corrected ?? upright)
        let geometryNote = corrected != nil
            ? "已做透视矫正（文档分割命中）"
            : "未矫正：文档分割没命中或四边形不合理，用的是原图"

        return try await recognizePreparedReceipt(
            in: prepared,
            didCorrectPerspective: corrected != nil,
            geometryNote: geometryNote
        )
    }

    /// Internal bench seam for an image already exported after perspective
    /// correction. This avoids correcting a corrected fixture a second time.
    func recognizePreparedReceipt(
        in image: UIImage,
        didCorrectPerspective: Bool,
        geometryNote: String
    ) async throws -> OCRLayout {
        guard let cgImage = image.cgImage else {
            return OCRLayout(lines: [])
        }

        let plan = try OCRRecognitionScalePlanner.plan(
            sourceWidth: cgImage.width,
            sourceHeight: cgImage.height
        )
        lastDiagnostics = ReceiptOCRDiagnostics(
            didCorrectPerspective: didCorrectPerspective,
            correctedImage: image,
            note: "\(geometryNote)；\(plan.diagnosticNote)"
        )

        let base = try await Self.recognizeLines(
            in: image,
            decision: plan.primary
        )

        var alternates: [[OCRLine]] = []
        for decision in plan.alternates {
            if let lines = try? await Self.recognizeLines(
                in: image,
                decision: decision
            ) {
                alternates.append(lines)
            }
        }

        let merged = MultiScaleAmountMerger.repairingAmountTokens(
            base: base,
            alternates: alternates
        )
        return OCRLayout(lines: OCRLayoutSorter.sorted(merged))
    }
~~~

Add this method after `recognizePreparedReceipt`. The new main entry point above
has already removed the old inline recognizer loop, so do not leave a duplicate:

~~~swift
private static func recognizeLines(
    in image: UIImage,
    decision: OCRRecognitionScaleDecision
) async throws -> [OCRLine] {
    let recognitionImage = try Self.recognitionImage(
        from: image,
        decision: decision
    )
    guard let cgImage = recognitionImage.cgImage else { return [] }

    let visionImage = VisionImage(image: recognitionImage)
    visionImage.orientation = .up
    let width = CGFloat(cgImage.width)
    let height = CGFloat(cgImage.height)
    let recognizer = TextRecognizer.textRecognizer(
        options: TextRecognizerOptions()
    )

    return try await withCheckedThrowingContinuation { continuation in
        recognizer.process(visionImage) { result, error in
            if let error {
                continuation.resume(throwing: error)
                return
            }
            guard let result, width > 0, height > 0 else {
                continuation.resume(returning: [])
                return
            }

            var output: [OCRLine] = []
            for block in result.blocks {
                for line in block.lines {
                    for element in line.elements {
                        let text = element.text.trimmingCharacters(
                            in: .whitespacesAndNewlines
                        )
                        guard !text.isEmpty else { continue }
                        let frame = element.frame
                        output.append(
                            OCRLine(
                                text: text,
                                x: Double(frame.minX / width),
                                y: Double(
                                    (height - frame.maxY) / height
                                ),
                                width: Double(frame.width / width),
                                height: Double(frame.height / height),
                                slope: Self.baselineSlope(
                                    of: element,
                                    imageWidth: width,
                                    imageHeight: height
                                )
                            )
                        )
                    }
                }
            }
            continuation.resume(returning: output)
        }
    }
}
~~~

The base commit already contains `baselineSlope` and `uprightCGImage`; they are not modified by this step. Insert the perspective-correction methods below immediately before `uprightCGImage`:

~~~swift
private static func perspectiveCorrected(
    _ cgImage: CGImage
) -> CGImage? {
    guard let quad = documentQuad(in: cgImage) else { return nil }

    let input = CIImage(cgImage: cgImage)
    let extent = input.extent
    func pixel(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: extent.minX + point.x * extent.width,
            y: extent.minY + point.y * extent.height
        )
    }

    let filter = CIFilter.perspectiveCorrection()
    filter.inputImage = input
    filter.topLeft = pixel(quad.topLeft)
    filter.topRight = pixel(quad.topRight)
    filter.bottomLeft = pixel(quad.bottomLeft)
    filter.bottomRight = pixel(quad.bottomRight)
    filter.crop = true

    guard let output = filter.outputImage,
          !output.extent.isEmpty,
          output.extent.width.isFinite,
          output.extent.height.isFinite,
          output.extent.width > 0,
          output.extent.height > 0 else {
        return nil
    }
    return ciContext.createCGImage(output, from: output.extent)
}

private static func documentQuad(
    in cgImage: CGImage
) -> VNRectangleObservation? {
    let request = VNDetectDocumentSegmentationRequest()
    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
    guard (try? handler.perform([request])) != nil,
          let observation = request.results?.first else {
        return nil
    }
    return isPlausibleReceiptQuad(observation) ? observation : nil
}

private static func isPlausibleReceiptQuad(
    _ observation: VNRectangleObservation
) -> Bool {
    guard observation.confidence >= 0.5 else { return false }

    let corners = [
        observation.topLeft,
        observation.topRight,
        observation.bottomRight,
        observation.bottomLeft,
    ]
    var area = 0.0
    for index in corners.indices {
        let current = corners[index]
        let next = corners[(index + 1) % corners.count]
        area += current.x * next.y - next.x * current.y
    }
    guard abs(area) / 2 >= 0.12 else { return false }

    let width = max(
        hypot(
            observation.topRight.x - observation.topLeft.x,
            observation.topRight.y - observation.topLeft.y
        ),
        hypot(
            observation.bottomRight.x - observation.bottomLeft.x,
            observation.bottomRight.y - observation.bottomLeft.y
        )
    )
    let height = max(
        hypot(
            observation.topLeft.x - observation.bottomLeft.x,
            observation.topLeft.y - observation.bottomLeft.y
        ),
        hypot(
            observation.topRight.x - observation.bottomRight.x,
            observation.topRight.y - observation.bottomRight.y
        )
    )
    guard width > 0.05, height > 0.05 else { return false }
    return max(width, height) / min(width, height) <= 12
}
~~~

- [ ] **Step 7: Run focused tests and build the full app test bundle**

Run:

~~~bash
xcodebuild \
  -workspace ReceiptSplitterApp/ReceiptSplitterApp.xcworkspace \
  -scheme ReceiptSplitterApp \
  -destination 'platform=iOS Simulator,id=FFBFF5FF-9F85-4A70-843F-DC40F73C7559' \
  -parallel-testing-enabled NO \
  -only-testing:ReceiptSplitterAppTests/OCRRecognitionScalePlannerTests \
  test

xcodebuild \
  -workspace ReceiptSplitterApp/ReceiptSplitterApp.xcworkspace \
  -scheme ReceiptSplitterApp \
  -destination 'platform=iOS Simulator,id=FFBFF5FF-9F85-4A70-843F-DC40F73C7559' \
  build-for-testing
~~~

Expected: both commands exit 0; the focused class has 14 passing tests.

- [ ] **Step 8: Commit the ML Kit wiring**

Run:

~~~bash
git add \
  ReceiptSplitterApp/ReceiptSplitterApp/Services/MLKitReceiptOCRService.swift \
  ReceiptSplitterApp/ReceiptSplitterApp/Services/ReceiptOCRService.swift \
  ReceiptSplitterApp/ReceiptSplitterAppTests/OCRLayoutSortingTests.swift
git diff --cached --check
git commit -m "fix: preserve resolution on ultra-long receipts"
~~~

Expected: one commit containing only service wiring, minimal diagnostics, and the four failure/renderer tests.

### Task 4: Add and run prepared-image Great Wall and optional Costco benches

**Files:**

- Modify: `ReceiptSplitterApp/ReceiptSplitterAppTests/OCRLayoutSortingTests.swift`
- Required external test data:
  - `/Users/xiuxiu/Desktop/ocr-GreatWallSupermarkat-1787510240-corrected.jpg`
- Optional external test data, currently absent and never synthesized:
  - `/Users/xiuxiu/Desktop/ocr-COSTCO-EWHOESALE-1787465043-corrected.jpg`

The committed Costco benchmark remains environment-gated so the original image
can be rerun if it is restored. Until then, the deterministic Costco planner
test and committed 69-box `OCRRowComposerTests` fixture are the mandatory Costco
regression gates.

- [ ] **Step 1: Add environment-gated real-image benches**

Append:

~~~swift
final class UltraLongReceiptOCRBenchTests: XCTestCase {
    func testGreatWallPreparedImageRecoversPrintedAmounts() async throws {
        let image = try imageFromEnvironment("BENCH_GREATWALL_IMAGE")
        let service = MLKitReceiptOCRService()
        let layout = try await service.recognizePreparedReceipt(
            in: image,
            didCorrectPerspective: true,
            geometryNote: "bench使用已矫正图，跳过二次透视"
        )
        let values = layout.lines
            .filter { $0.x > 0.5 }
            .compactMap(canonicalAmount)
        let expected = [
            "13.64", "3.99", "6.98",
            "1.50", "1.50", "1.50",
            "3.92", "16.01", "1.50",
            "2.25", "2.25", "1.98", "1.36",
            "0.05", "0.05", "0.05",
            "0.05", "0.05", "0.05", "0.20",
            "58.88", "0.77", "59.65",
        ]
        assertContainsMultiset(expected, in: values)
        XCTAssertEqual(values.filter { $0 == "0.05" }.count, 6)
        XCTAssertEqual(values.filter { $0 == "0.20" }.count, 1)
        let rawTexts = Set(
            layout.lines.map {
                $0.text.trimmingCharacters(in: .whitespaces)
            }
        )
        for knownBadToken in ["$1.58", "$8.05", "$16.1"] {
            XCTAssertFalse(
                rawTexts.contains(knownBadToken),
                "仍存在旧分辨率误读：\(knownBadToken)"
            )
        }

        let groupedRows = OCRRowComposer.groupedRows(from: layout.lines)
        let rows = OCRRowComposer.composedRows(from: layout.lines)
        assertOCRRowCount(
            groupedRows,
            keywords: ["BONELESS"],
            amount: "13.64"
        )
        assertOCRRowCount(
            groupedRows,
            keywords: ["POWDER", "WHITE"],
            amount: "3.99"
        )
        assertOCRRowCount(
            groupedRows,
            keywords: ["WONTON"],
            amount: "6.98"
        )
        assertOCRRowCount(
            groupedRows,
            keywords: ["ASSAM", "JASMINE", "MILK"],
            amount: "1.50",
            expected: 4
        )
        assertOCRRowCount(
            groupedRows,
            keywords: ["COLA"],
            amount: "3.92"
        )
        assertOCRRowCount(
            groupedRows,
            keywords: ["BEEF", "SHANK"],
            amount: "16.01"
        )
        assertOCRRowCount(
            groupedRows,
            keywords: ["APPLE", "JASMINE"],
            amount: "2.25"
        )
        assertOCRRowCount(
            groupedRows,
            keywords: ["MATCHA"],
            amount: "2.25"
        )
        assertOCRRowCount(
            groupedRows,
            keywords: ["SPINACH"],
            amount: "1.98"
        )
        assertOCRRowCount(
            groupedRows,
            keywords: ["CUCUMBER"],
            amount: "1.36"
        )
        XCTAssertTrue(
            rows.contains {
                $0.uppercased().contains("YOU SAVED")
                    && $0.contains("6.99")
            },
            rows.joined(separator: "\n")
        )

        let note = try XCTUnwrap(service.lastDiagnostics?.note)
        XCTAssertTrue(note.contains("primary=1200×5596"), note)
        XCTAssertTrue(note.contains("自适应=是"), note)
        XCTAssertTrue(note.contains("8MP上限=repair-high"), note)

        print(
            "# Great Wall adaptive OCR\n\(note)\n" +
            rows.joined(separator: "\n")
        )
    }

    func testCostcoPreparedImageKeepsLegacyScaleAndRows() async throws {
        let image = try imageFromEnvironment("BENCH_COSTCO_IMAGE")
        let service = MLKitReceiptOCRService()
        let layout = try await service.recognizePreparedReceipt(
            in: image,
            didCorrectPerspective: true,
            geometryNote: "bench使用已矫正图，跳过二次透视"
        )
        let values = layout.lines
            .filter { $0.x > 0.5 }
            .compactMap(canonicalAmount)
        let expected = [
            "5.49", "0.60", "5.49", "0.60",
            "17.99", "14.69", "6.99", "23.98",
            "19.99", "5.97", "15.69", "8.39", "7.99",
            "133.86",
        ]
        assertContainsMultiset(expected, in: values)

        let groupedRows = OCRRowComposer.groupedRows(from: layout.lines)
        let rows = OCRRowComposer.composedRows(from: layout.lines)
        assertOCRRowCount(
            groupedRows,
            keywords: ["KS", "WATER", "GAL"],
            amount: "5.49",
            expected: 2
        )
        assertOCRRowCount(
            groupedRows,
            keywords: ["REDEMP"],
            amount: "0.60",
            expected: 2
        )
        assertOCRRowCount(
            groupedRows,
            keywords: ["CHEESE", "BREAD"],
            amount: "17.99"
        )
        assertOCRRowCount(
            groupedRows,
            keywords: ["HORIZON"],
            amount: "14.69"
        )
        assertOCRRowCount(
            groupedRows,
            keywords: ["CAKE", "FLOSS"],
            amount: "6.99"
        )
        assertOCRRowCount(
            groupedRows,
            keywords: ["VTY", "DANISH"],
            amount: "23.98"
        )
        assertOCRRowCount(
            groupedRows,
            keywords: ["PIKE", "PLACE"],
            amount: "19.99"
        )
        assertOCRRowCount(
            groupedRows,
            keywords: ["KOGI", "TERI"],
            amount: "5.97"
        )
        assertOCRRowCount(
            groupedRows,
            keywords: ["KS", "MAC", "NUTS"],
            amount: "15.69"
        )
        assertOCRRowCount(
            groupedRows,
            keywords: ["PASTURE", "EGGS"],
            amount: "8.39"
        )
        assertOCRRowCount(
            groupedRows,
            keywords: ["LYCHEE"],
            amount: "7.99"
        )

        let note = try XCTUnwrap(service.lastDiagnostics?.note)
        XCTAssertTrue(note.contains("自适应=否"), note)
        XCTAssertTrue(note.contains("primary=1014×3000"), note)

        print(
            "# Costco legacy OCR\n\(note)\n" +
            rows.joined(separator: "\n")
        )
    }

    private func imageFromEnvironment(_ key: String) throws -> UIImage {
        guard let path = ProcessInfo.processInfo.environment[key] else {
            throw XCTSkip("未设置 \(key)，跳过真机型 ML Kit bench")
        }
        let data = try XCTUnwrap(FileManager.default.contents(atPath: path))
        return try XCTUnwrap(UIImage(data: data))
    }

    private func canonicalAmount(_ line: OCRLine) -> String? {
        // Deliberately independent test oracle; do not expose the Core
        // merger's internal parser solely for this environment-gated bench.
        let text = line.text.trimmingCharacters(in: .whitespaces)
        guard text.range(
            of: #"^\$?\d{1,3}[.,]\d{2}$"#,
            options: .regularExpression
        ) != nil else {
            return nil
        }
        let numeric = text.hasPrefix("$")
            ? String(text.dropFirst())
            : text
        return numeric.replacingOccurrences(of: ",", with: ".")
    }

    private func assertContainsMultiset(
        _ expected: [String],
        in actual: [String],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        var remaining = actual
        for value in expected {
            guard let index = remaining.firstIndex(of: value) else {
                XCTFail(
                    "缺少金额 \(value)。实际：\(actual)",
                    file: file,
                    line: line
                )
                return
            }
            remaining.remove(at: index)
        }
    }

    private func assertOCRRowCount(
        _ rows: [[OCRLine]],
        keywords: [String],
        amount: String,
        expected: Int = 1,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let matches = rows.filter { row in
            let upper = row.map(\.text).joined(separator: " ").uppercased()
            return keywords.allSatisfy(upper.contains)
        }
        XCTAssertEqual(
            matches.count,
            expected,
            "\(keywords.joined(separator: "+")) → \(amount) rows:\n" +
                matches.map { $0.map(\.text).joined(separator: " ") }
                    .joined(separator: "\n"),
            file: file,
            line: line
        )
        for row in matches {
            let rightAmounts = row
                .filter { $0.x > 0.5 }
                .compactMap(canonicalAmount)
            XCTAssertEqual(
                rightAmounts,
                [amount],
                "商品行右栏金额必须唯一：\(row.map(\.text))",
                file: file,
                line: line
            )
        }
    }
}
~~~

- [ ] **Step 2: Verify normal test runs skip external images**

Run:

~~~bash
xcodebuild \
  -workspace ReceiptSplitterApp/ReceiptSplitterApp.xcworkspace \
  -scheme ReceiptSplitterApp \
  -destination 'platform=iOS Simulator,id=FFBFF5FF-9F85-4A70-843F-DC40F73C7559' \
  -parallel-testing-enabled NO \
  -only-testing:ReceiptSplitterAppTests/UltraLongReceiptOCRBenchTests \
  test
~~~

Expected: 2 tests skip with explicit missing-environment messages and 0 failures.

- [ ] **Step 3: Build an xctestrun and stage the available real fixtures**

Run from the isolated worktree:

The preceding `xcodebuild` normally boots the selected destination. If
`xcrun simctl list devices` reports this simulator as `Shutdown`, run
`xcrun simctl boot "$RECEIPT_SIM_ID"` once before `bootstatus`.

~~~bash
RECEIPT_OCR_DERIVED=/private/tmp/receipt-ultra-long-bench-derived
RECEIPT_SIM_ID=FFBFF5FF-9F85-4A70-843F-DC40F73C7559

test -f /Users/xiuxiu/Desktop/ocr-GreatWallSupermarkat-1787510240-corrected.jpg
sips -g pixelWidth -g pixelHeight \
  /Users/xiuxiu/Desktop/ocr-GreatWallSupermarkat-1787510240-corrected.jpg

xcodebuild \
  -workspace ReceiptSplitterApp/ReceiptSplitterApp.xcworkspace \
  -scheme ReceiptSplitterApp \
  -destination "platform=iOS Simulator,id=$RECEIPT_SIM_ID" \
  -derivedDataPath "$RECEIPT_OCR_DERIVED" \
  build-for-testing

xcrun simctl bootstatus "$RECEIPT_SIM_ID" -b
xcrun simctl install \
  "$RECEIPT_SIM_ID" \
  "$RECEIPT_OCR_DERIVED/Build/Products/Debug-iphonesimulator/ReceiptSplitterApp.app"

RECEIPT_SIM_DATA=$(
  xcrun simctl get_app_container \
    "$RECEIPT_SIM_ID" \
    com.receiptsplitter.ReceiptSplitterApp \
    data
)

cp \
  /Users/xiuxiu/Desktop/ocr-GreatWallSupermarkat-1787510240-corrected.jpg \
  "$RECEIPT_SIM_DATA/Documents/GreatWall.jpg"

RECEIPT_XCTESTRUN=$(
  find "$RECEIPT_OCR_DERIVED/Build/Products" \
    -maxdepth 1 \
    -name '*.xctestrun' \
    ! -name '*-Bench.xctestrun' \
    -print \
    -quit
)
RECEIPT_BENCH_XCTESTRUN="$RECEIPT_OCR_DERIVED/Build/Products/ReceiptSplitterApp-Bench.xctestrun"
cp "$RECEIPT_XCTESTRUN" "$RECEIPT_BENCH_XCTESTRUN"

/usr/libexec/PlistBuddy \
  -c "Add :TestConfigurations:0:TestTargets:0:EnvironmentVariables:BENCH_GREATWALL_IMAGE string $RECEIPT_SIM_DATA/Documents/GreatWall.jpg" \
  "$RECEIPT_BENCH_XCTESTRUN"
~~~

Expected preflight dimensions: `1369×6385`.

If the exact Costco file exists at execution time, first verify it is
`1841×5452`, then add it to this already-created bench xctestrun:

~~~bash
RECEIPT_OCR_DERIVED=/private/tmp/receipt-ultra-long-bench-derived
RECEIPT_SIM_ID=FFBFF5FF-9F85-4A70-843F-DC40F73C7559
RECEIPT_SIM_DATA=$(
  xcrun simctl get_app_container \
    "$RECEIPT_SIM_ID" \
    com.receiptsplitter.ReceiptSplitterApp \
    data
)
RECEIPT_BENCH_XCTESTRUN="$RECEIPT_OCR_DERIVED/Build/Products/ReceiptSplitterApp-Bench.xctestrun"

sips -g pixelWidth -g pixelHeight \
  /Users/xiuxiu/Desktop/ocr-COSTCO-EWHOESALE-1787465043-corrected.jpg
cp \
  /Users/xiuxiu/Desktop/ocr-COSTCO-EWHOESALE-1787465043-corrected.jpg \
  "$RECEIPT_SIM_DATA/Documents/Costco.jpg"
/usr/libexec/PlistBuddy \
  -c "Add :TestConfigurations:0:TestTargets:0:EnvironmentVariables:BENCH_COSTCO_IMAGE string $RECEIPT_SIM_DATA/Documents/Costco.jpg" \
  "$RECEIPT_BENCH_XCTESTRUN"
~~~

Expected:

- `build-for-testing` succeeds.
- Great Wall exists in the app data container; Costco is copied only if the
  exact original fixture is available.
- The bench copy remains beside the generated xctestrun, so its
  `__TESTROOT__`-relative host and test-bundle paths remain valid.
- PlistBuddy adds the Great Wall key without an “entry exists” error; it adds
  the Costco key too only when the exact optional fixture is restored.

- [ ] **Step 4: Run the two real ML Kit benches**

Run:

~~~bash
RECEIPT_SIM_ID=FFBFF5FF-9F85-4A70-843F-DC40F73C7559

xcodebuild \
  test-without-building \
  -xctestrun /private/tmp/receipt-ultra-long-bench-derived/Build/Products/ReceiptSplitterApp-Bench.xctestrun \
  -destination "platform=iOS Simulator,id=$RECEIPT_SIM_ID" \
  -only-testing:ReceiptSplitterAppTests/UltraLongReceiptOCRBenchTests
~~~

Expected with the files currently present:

- Great Wall passes, Costco explicitly skips, and no test fails.
- Great Wall reports `primary=1200×5596` and adaptive mode.
- Great Wall contains the 13 product amounts, six `0.05` CRV charges, one `0.20` CRV charge, and `58.88 / 0.77 / 59.65`.
- Product prices remain on their own visual product rows.

If the exact Costco fixture was restored and injected, both tests must pass and
Costco must report `primary=1014×3000` in legacy mode.

If a printed amount remains wrong, stop and preserve the failing output from all
three target scales. Do not tune a locked threshold in place and do not add
subtotal-driven guessing. Amend the design with the new evidence, obtain
approval, add or update a failing deterministic/fixture test, then resume TDD.

- [ ] **Step 5: Commit the environment-gated benches**

Run:

~~~bash
git add ReceiptSplitterApp/ReceiptSplitterAppTests/OCRLayoutSortingTests.swift
git diff --cached --check
git commit -m "test: cover ultra-long receipt OCR samples"
~~~

Expected: only the test file changes.

### Task 5: Full verification, review, and safe integration

**Files:**

- Verify: all files changed in Tasks 1–4.
- Preserve: every unrelated dirty file in `/Users/xiuxiu/Desktop/记账`.

- [ ] **Step 1: Run fresh Core verification**

Run:

~~~bash
swift test \
  --package-path ReceiptSplitterCore \
  --filter MultiScaleAmountMergerTests
swift test \
  --package-path ReceiptSplitterCore \
  --filter OCRRowComposerTests
swift test --package-path ReceiptSplitterCore
~~~

Expected: all commands exit 0; the Costco 69-box fixture remains green.

- [ ] **Step 2: Run fresh App verification**

Run:

~~~bash
xcodebuild \
  -workspace ReceiptSplitterApp/ReceiptSplitterApp.xcworkspace \
  -scheme ReceiptSplitterApp \
  -destination 'platform=iOS Simulator,id=FFBFF5FF-9F85-4A70-843F-DC40F73C7559' \
  -parallel-testing-enabled NO \
  test
~~~

Expected: the app test target exits 0. The two environment-gated image benches may skip in this ordinary run; no unexpected skip is allowed in deterministic planner or Core tests.

- [ ] **Step 3: Repeat the real-image benchmark after the full suite**

No source should have changed during full verification. Run the same built
xctestrun again with an explicit destination:

~~~bash
RECEIPT_SIM_ID=FFBFF5FF-9F85-4A70-843F-DC40F73C7559

xcodebuild \
  test-without-building \
  -xctestrun /private/tmp/receipt-ultra-long-bench-derived/Build/Products/ReceiptSplitterApp-Bench.xctestrun \
  -destination "platform=iOS Simulator,id=$RECEIPT_SIM_ID" \
  -only-testing:ReceiptSplitterAppTests/UltraLongReceiptOCRBenchTests
~~~

If any source changed while resolving a test or review finding, regenerate the
xctestrun and its available fixture environment entries with Task 4 Step 3
before this command.

Expected: Great Wall passes with the same target-size diagnostics and Costco
either passes (if its exact image was restored) or explicitly skips. No test
fails.

- [ ] **Step 4: Run repository integrity checks**

Run:

~~~bash
git diff --check
git status --short --branch
git log --oneline --decorate -6
git diff feature/person-owed-detail..HEAD --stat
git diff feature/person-owed-detail..HEAD --name-only
~~~

Expected changed paths:

- `ReceiptSplitterApp/ReceiptSplitterApp/Services/MLKitReceiptOCRService.swift`
- `ReceiptSplitterApp/ReceiptSplitterApp/Services/ReceiptOCRService.swift`
- `ReceiptSplitterApp/ReceiptSplitterAppTests/OCRLayoutSortingTests.swift`
- `ReceiptSplitterCore/Sources/ReceiptSplitterCore/Parsing/MultiScaleAmountMerger.swift`
- `ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/MultiScaleAmountMergerTests.swift`

The worktree must be clean. No parser, UI, persistence, pantry, nutrition, Pod, or project file may appear.

- [ ] **Step 5: Request two-stage code review**

Use the required `requesting-code-review` workflow:

1. Spec-compliance review against the design and this plan.
2. Code-quality review focused on integer bounds, duplicate target voting, ML Kit memory behavior, currency style, and dirty-worktree isolation.

Expected: no unresolved Critical or Important finding. Fix findings with a red test first, rerun the affected suite, and commit the correction separately.

Any source or test change made for review resets the verification evidence:
return to Task 5 Step 1 and rerun Steps 1–4 in full before continuing to Step 6.
An affected-suite-only rerun is not sufficient for final acceptance.

- [ ] **Step 6: Verify the original workspace is still untouched**

Run:

~~~bash
cd /Users/xiuxiu/Desktop/记账
git status --short --branch
git diff --cached --name-only
git diff --name-only -z | xargs -0 shasum -a 256
git ls-files --others --exclude-standard -z | xargs -0 shasum -a 256
~~~

Expected: the original index remains empty, every original dirty/untracked path
is still present, and both hash manifests exactly match Task 0.

- [ ] **Step 7: Integrate only after an explicit final safety check**

The original working copies of the five OCR paths predate this fix. Merely
advancing the branch pointer while preserving those bytes would leave the app
running the old fixed-scale code. Synchronize the approved fix into those
working files first, then advance the committed baseline without writing the
working tree.

Create recoverable references and byte copies:

~~~bash
git -C /Users/xiuxiu/Desktop/记账 merge-base --is-ancestor \
  feature/person-owed-detail codex/ultra-long-receipt-ocr
git -C /Users/xiuxiu/Desktop/记账 diff --cached --quiet
git -C /Users/xiuxiu/Desktop/记账 branch \
  backup/person-owed-detail-before-ultra-long-ocr-20260823 \
  feature/person-owed-detail

mkdir -p /private/tmp/receipt-ultra-long-original-targets
cp /Users/xiuxiu/Desktop/记账/ReceiptSplitterApp/ReceiptSplitterApp/Services/MLKitReceiptOCRService.swift \
  /private/tmp/receipt-ultra-long-original-targets/MLKitReceiptOCRService.swift
cp /Users/xiuxiu/Desktop/记账/ReceiptSplitterApp/ReceiptSplitterApp/Services/ReceiptOCRService.swift \
  /private/tmp/receipt-ultra-long-original-targets/ReceiptOCRService.swift
cp /Users/xiuxiu/Desktop/记账/ReceiptSplitterApp/ReceiptSplitterAppTests/OCRLayoutSortingTests.swift \
  /private/tmp/receipt-ultra-long-original-targets/OCRLayoutSortingTests.swift
cp /Users/xiuxiu/Desktop/记账/ReceiptSplitterCore/Sources/ReceiptSplitterCore/Parsing/MultiScaleAmountMerger.swift \
  /private/tmp/receipt-ultra-long-original-targets/MultiScaleAmountMerger.swift
cp /Users/xiuxiu/Desktop/记账/ReceiptSplitterCore/Tests/ReceiptSplitterCoreTests/MultiScaleAmountMergerTests.swift \
  /private/tmp/receipt-ultra-long-original-targets/MultiScaleAmountMergerTests.swift
shasum -a 256 /private/tmp/receipt-ultra-long-original-targets/*.swift
~~~

Use `apply_patch` in `/Users/xiuxiu/Desktop/记账` to synchronize only the five
approved OCR paths with the reviewed implementation:

- Apply the Task 1/3 planner, exact renderer, adaptive recognition wiring, and
  failure policy to the working `MLKitReceiptOCRService.swift`.
- Preserve the working `ReceiptOCRService.swift` diagnostics/export additions;
  it already has the protocol payload required by Task 3.
- Add the uniquely named planner and real-bench test classes from Tasks 1/3/4
  to the working `OCRLayoutSortingTests.swift` without replacing its other tests.
- Apply the Task 2 currency/per-scale-vote changes to the working merger and
  add its 14 tests without removing any extra user tests.

Before changing the branch pointer, verify the actual working files—not the
isolated worktree—contain the new behavior and run the focused suites there:

~~~bash
rg -n "OCRRecognitionScalePlanner|maximumPixelCount|recognizePreparedReceipt" \
  /Users/xiuxiu/Desktop/记账/ReceiptSplitterApp/ReceiptSplitterApp/Services/MLKitReceiptOCRService.swift
rg -n "votingScaleIndices|canonicalAmount" \
  /Users/xiuxiu/Desktop/记账/ReceiptSplitterCore/Sources/ReceiptSplitterCore/Parsing/MultiScaleAmountMerger.swift

swift test \
  --package-path /Users/xiuxiu/Desktop/记账/ReceiptSplitterCore \
  --filter MultiScaleAmountMergerTests
xcodebuild \
  -workspace /Users/xiuxiu/Desktop/记账/ReceiptSplitterApp/ReceiptSplitterApp.xcworkspace \
  -scheme ReceiptSplitterApp \
  -destination 'platform=iOS Simulator,id=FFBFF5FF-9F85-4A70-843F-DC40F73C7559' \
  -parallel-testing-enabled NO \
  -only-testing:ReceiptSplitterAppTests/OCRRecognitionScalePlannerTests \
  test
~~~

Run the complete Core and App suites against this same working copy:

~~~bash
swift test \
  --package-path /Users/xiuxiu/Desktop/记账/ReceiptSplitterCore
xcodebuild \
  -workspace /Users/xiuxiu/Desktop/记账/ReceiptSplitterApp/ReceiptSplitterApp.xcworkspace \
  -scheme ReceiptSplitterApp \
  -destination 'platform=iOS Simulator,id=FFBFF5FF-9F85-4A70-843F-DC40F73C7559' \
  -parallel-testing-enabled NO \
  test
~~~

Finally rebuild and run the Great Wall ML Kit bench from the actual working
copy, not from the isolated implementation worktree:

~~~bash
RECEIPT_ACTUAL_DERIVED=/private/tmp/receipt-ultra-long-actual-bench-derived
RECEIPT_SIM_ID=FFBFF5FF-9F85-4A70-843F-DC40F73C7559

xcodebuild \
  -workspace /Users/xiuxiu/Desktop/记账/ReceiptSplitterApp/ReceiptSplitterApp.xcworkspace \
  -scheme ReceiptSplitterApp \
  -destination "platform=iOS Simulator,id=$RECEIPT_SIM_ID" \
  -derivedDataPath "$RECEIPT_ACTUAL_DERIVED" \
  build-for-testing

xcrun simctl bootstatus "$RECEIPT_SIM_ID" -b
xcrun simctl install \
  "$RECEIPT_SIM_ID" \
  "$RECEIPT_ACTUAL_DERIVED/Build/Products/Debug-iphonesimulator/ReceiptSplitterApp.app"

RECEIPT_ACTUAL_DATA=$(
  xcrun simctl get_app_container \
    "$RECEIPT_SIM_ID" \
    com.receiptsplitter.ReceiptSplitterApp \
    data
)
cp \
  /Users/xiuxiu/Desktop/ocr-GreatWallSupermarkat-1787510240-corrected.jpg \
  "$RECEIPT_ACTUAL_DATA/Documents/GreatWall.jpg"

RECEIPT_ACTUAL_XCTESTRUN=$(
  find "$RECEIPT_ACTUAL_DERIVED/Build/Products" \
    -maxdepth 1 \
    -name '*.xctestrun' \
    ! -name '*-Bench.xctestrun' \
    -print \
    -quit
)
RECEIPT_ACTUAL_BENCH="$RECEIPT_ACTUAL_DERIVED/Build/Products/ReceiptSplitterApp-Bench.xctestrun"
cp "$RECEIPT_ACTUAL_XCTESTRUN" "$RECEIPT_ACTUAL_BENCH"
/usr/libexec/PlistBuddy \
  -c "Add :TestConfigurations:0:TestTargets:0:EnvironmentVariables:BENCH_GREATWALL_IMAGE string $RECEIPT_ACTUAL_DATA/Documents/GreatWall.jpg" \
  "$RECEIPT_ACTUAL_BENCH"

xcodebuild \
  test-without-building \
  -xctestrun "$RECEIPT_ACTUAL_BENCH" \
  -destination "platform=iOS Simulator,id=$RECEIPT_SIM_ID" \
  -only-testing:ReceiptSplitterAppTests/UltraLongReceiptOCRBenchTests
~~~

Expected: Great Wall passes with `primary=1200×5596`; the absent Costco fixture
explicitly skips. If Costco has been restored, inject it with Task 4 Step 3 and
require both benches to pass.

Stop if any focused suite, full suite, actual-working-copy bench, or diff-scope
check fails. Once all working-copy verification passes, obtain approval for the
branch-pointer update, then run the single `--mixed` advance. It moves the index
and branch to the reviewed descendant but does not rewrite working files:

~~~bash
git -C /Users/xiuxiu/Desktop/记账 reset --mixed codex/ultra-long-receipt-ocr
~~~

Finally rerun the original-workspace hash/status commands from Step 6. Compare
the Task 0 manifest line by line: every path outside the five approved OCR paths
must have the identical hash; the five target paths may differ only by the
reviewed implementation above. The index must be empty. Retain the backup ref,
the `/private/tmp/receipt-ultra-long-original-targets` copies, the implementation
branch, and its worktree until the user finishes device testing.

Expected after integration:

- `feature/person-owed-detail` contains the four planned implementation commits
  plus any separate review-fix commits that were required.
- The original index is empty.
- The actual working `MLKitReceiptOCRService` contains the adaptive planner and
  the actual working merger counts quorum by independent scale.
- Every unrelated dirty path has the same pre/post byte hash; the five OCR paths
  contain both the new fix and their previously present user additions.
- The integration branch and temporary worktree are retained until the user finishes device testing.

## Out-of-scope follow-up

Do not fold these findings into this implementation:

- Generic DeepSeek prompts currently give contradictory CRV instructions.
- Chunk scalar values lack source-line provenance and may be duplicated across context windows.
- `Qty Spl Disc` must be classified separately from receipt-level discounts.
- Left-column damaged discount/CRV tokens are outside the amount-column merger.

If the higher-resolution OCR rows become correct but the structured receipt still does not reconcile, start a separate fixture-driven parser design using captured chunk request/response JSON.
