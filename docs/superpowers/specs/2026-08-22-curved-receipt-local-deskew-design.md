# Curved Receipt Local Deskew Design

Date: 2026-08-22

## Summary

Fix receipt price "串行" when OCR recognizes the right words and amounts but a curved receipt leaves different horizontal columns at different vertical positions. The fix belongs in `OCRRowComposer`: estimate the receipt's local row slope from nearby reliable OCR boxes, project every box in that vertical neighborhood to a common horizontal reference, and then run the existing overlap-based row grouping on the projected geometry.

This is a geometry-only correction. It does not change OCR text, persisted coordinates, the ML Kit model, multi-scale amount recognition, or DeepSeek parsing.

## Problem and Evidence

The Costco sample `/Users/xiuxiu/Desktop/ocr-COSTCO-EWHOESALE-1787465043.txt` contains all thirteen merchandise/CRV amounts in the correct visual order:

`5.49, 0.60, 5.49, 0.60, 17.99, 14.69, 6.99, 23.98, 19.99, 5.97, 15.69, 8.39, 7.99`

Those values sum to the printed subtotal, `133.86`. Character recognition therefore preserved the data needed for a correct parse.

The corrected image still contains region-varying shear from the bowed receipt. Its debug dump reports within-row drift with a 31% median and 78% maximum relative to row pitch. A single four-corner homography straightens the outer document boundary but cannot flatten non-planar paper curvature.

`OCRRowComposer` currently uses axis-aligned vertical overlap. Its slope-aware `tightHeight` removes the extra height introduced by a slanted bounding box, but it does not remove the x-dependent vertical displacement of the row itself. As a result, correct price boxes attach to adjacent text rows:

- `17.99` attaches to a redemption-code row while `CHEESE BREAD` is left without a price.
- `14.69` attaches to `E ORG.` while `HORIZON` is left without a price.
- The second `5.49` attaches to the preceding redemption row while the second water row is left without a price.

The parsed item sum becomes `94.49`. The missing `39.37` is exactly `5.49 + 17.99 + 14.69 + 0.60 + 0.60`, confirming that row ownership—not digit recognition—is the primary failure.

## Goals

- Reconstruct the Costco merchandise and CRV rows from the existing 153 OCR boxes without changing any recognized text.
- Support receipts whose row slope varies gradually by vertical region, including a sign change caused by paper curvature.
- Preserve the current grouping behavior for flat layouts, legacy layouts without `slope`, and sparse regions that do not provide enough slope evidence.
- Keep downstream parsing honest: give DeepSeek correctly composed rows instead of asking it to infer missing price ownership.
- Add deterministic, offline regression coverage based on the provided real-device OCR layout.

## Non-Goals

- Correct character-level mistakes such as `EWHOESALE`, `k3. 86`, or date glyph confusion.
- Recover text tokens that the OCR engine never emitted or already merged irreversibly.
- Add a mesh/image dewarping engine, OpenCV dependency, or multimodal receipt upload.
- Reassign prices using subtotal reconciliation or model guesses.
- Change CRV, phantom-tip, receipt normalization, review UI, or persistence behavior.

## Selected Approach

### Local slope profile

`OCRRowComposer.groupedRows` will derive a temporary local slope for each input box from nearby reliable slope samples:

- A reliable sample has normalized width at least `0.04`.
- Its absolute slope is at least `0.002` and less than `0.08`; near-zero values carry no useful direction, while larger values are treated as corner-point outliers.
- Candidates must have vertical centers within `0.03` normalized image units of the target box.
- Use at most the seven vertically closest candidates and take their median slope.
- If fewer than three candidates remain, return no local correction for that target.

The neighborhood is deliberately local. A single global slope would fix one part of a bowed receipt while making another part worse.

### Projected grouping geometry

For a box with center `(xCenter, yCenter)` and a usable local slope, calculate a grouping-only vertical center at the normalized image midpoint:

```text
projectedCenterY = yCenter - localSlope * (xCenter - 0.5)
```

All boxes in the same local row are therefore compared at the same reference x-coordinate even when their original y-coordinates differ across the receipt width.

The grouping interval remains centered on `projectedCenterY`. Its height is the existing slant-tightened height. When a box has no reliable individual slope, the local slope supplies the slant-inflation estimate; the existing 65% cap remains in force so an extreme estimate cannot collapse a box.

If no local slope is available, the projected center equals the original center and the current `tightLow`/`tightHigh` behavior is preserved.

### Existing grouping and stitching stay intact

After projection, grouping continues to:

- sort top-to-bottom and left-to-right;
- require at least 45% overlap of the smaller vertical interval;
- shrink a row's interval to the intersection of its members to prevent chain merging;
- sort members left-to-right;
- run the existing orphan-amount stitching afterward.

The correction changes only the geometry supplied to this established algorithm. It never edits `OCRLine`, changes token order by fiat, or special-cases Costco product names.

## Data Flow

1. `MLKitReceiptOCRService` emits recognized element text, normalized boxes, and element baseline slopes.
2. `MultiScaleAmountMerger` may repair malformed or missing amount glyphs; the resulting boxes remain unchanged by this design.
3. `OCRRowComposer` builds a local slope profile from the received layout.
4. Each box receives a temporary projected vertical interval for grouping.
5. Existing overlap grouping and orphan stitching produce composed text rows.
6. `DeepSeekReceiptParser` receives the corrected rows through its existing interface.
7. Existing receipt validation and review behavior remain the final safety net.

## Safety and Fallback Behavior

- Legacy decoded `OCRLine` values default `slope` to zero. With fewer than three reliable samples, the entire legacy path is unchanged.
- Flat or legacy receipts whose boxes report zero slopes receive no coordinate projection. A flat receipt with small measured slope noise may receive only the correspondingly small projection and is protected by the existing flat-layout regression tests.
- Tiny one-character boxes and implausibly steep corner estimates cannot influence the local slope profile.
- The transform changes only temporary y geometry. Text, x coordinates, source boxes, raw layout JSON, and persisted receipt data are untouched.
- Local estimation is deterministic and offline. For a typical receipt with fewer than a few hundred boxes, an O(n²) scan is small enough and avoids introducing a more complex spatial index.
- The existing geometry diagnostic continues to describe residual distortion in the raw OCR coordinates. Compensation in the composer must not relabel the image-space homography as successful.

## Testing Strategy

### Real Costco regression

Add a focused fixture to `OCRRowComposerTests.swift` using the merchandise-region boxes and slopes copied verbatim from the provided 153-box dump. The current implementation must first be observed producing cross-row assignments. After the fix, `composedRows` must contain these rows in order:

```text
E 931484 KS WATER GAL 5.49
E 9900000000 CA REDEMP VA 0.60
E 931484 KS WATER GAL 5.49
E 9900000000 CA REDEMP VA 0.60
E 1977708 CHEESE BREAD 17.99
E 639956 HORIZON ORG. 14.69
1696819 CAKE FLOSS 6.99
2 @ 11.99
E 1474179 VTY DANISH 23.98
E 1911105 PIKE'S PLACE 19.99
E 2074676 KOGI TERI 5.97
E 1195303 KS MAC NUTS 15.69
1068080 PASTURE EGGS 8.39
7113 LYCHEE 7.99
```

The test will also extract the thirteen final merchandise/CRV charges and assert a `13386`-cent sum. It must explicitly exclude the informational quantity subline `2 @ 11.99`, because the following `VTY DANISH 23.98` row already contains that line item's extended price. This proves that row ownership preserves the printed checksum without using the checksum to decide ownership.

### Focused geometry cases

- A synthetic row whose text boxes carry a positive slope while its isolated price box reports slope zero must still compose as one row.
- Two vertical bands with opposite slopes must each group correctly, proving the estimator is local rather than global.
- A sparse layout with fewer than three reliable samples must match the current legacy result exactly.
- Existing flat, dense, duplicate-item, slant-inflation, orphan-amount, and legacy JSON tests must remain green.

### Verification

- Run the focused `OCRRowComposerTests` during the red/green loop.
- Run the complete `ReceiptSplitterCore` test suite.
- Run the app test target to verify the unchanged integration boundary from OCR through review.
- Replay the provided OCR layout and inspect the composed rows as an end-to-end offline check; do not rerun the corrected JPEG through full preprocessing because it would apply document correction a second time.

## Acceptance Criteria

- The Costco layout produces all fourteen merchandise-area rows above in the correct order.
- Its thirteen merchandise/CRV amounts sum to `13386` cents.
- The two `0.60` CRV rows remain separate and adjacent to their corresponding water rows.
- `CHEESE BREAD`, `HORIZON ORG.`, and the second water no longer become zero-price items due to composition.
- Current flat and legacy layouts have unchanged composed output.
- The Core and app test suites pass without new warnings or failures.
- No production file outside the row-composition geometry path needs modification for this fix.

## Rejected Alternatives

### Piecewise image dewarping before OCR

A mesh warp could address more extreme cases where OCR tokenization itself is damaged, but it is substantially more complex, needs new image-geometry validation, and can blur thin thermal digits. This sample already contains every required amount token, so image-space dewarping is unnecessary for the demonstrated failure.

### Parser or subtotal-driven reassignment

Using DeepSeek or the printed subtotal to choose price ownership treats a downstream symptom and can hide a plausible but wrong allocation. Existing preprocessing experiments already showed that whole-receipt subtotal selection chose an incorrect OCR variant in two of five input sizes. The subtotal remains a validator, not an assignment oracle.

### One global post-OCR rotation

The receipt's slope changes by vertical region. A global slope would over-correct some rows and under-correct others, so it cannot reliably solve curved-paper shear.
