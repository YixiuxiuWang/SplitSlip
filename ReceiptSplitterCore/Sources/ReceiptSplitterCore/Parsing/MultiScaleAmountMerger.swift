import Foundation

public enum MultiScaleAmountMerger {
    private static let amountColumnMinX = 0.5
    private static let rowTolerance = 0.008
    private static let insertionQuorum = 2
    private static let distanceTieTolerance = 0.000_000_001

    private struct RowRecord {
        let y: Double
        var values: Set<String>
        var sample: OCRLine
        var sampleEncounterOrder: Int
        var votingScaleIndices: Set<Int>
    }

    private struct Observation {
        let y: Double
        let value: String
        var sample: OCRLine
        let scaleIndex: Int
        var encounterOrder: Int
    }

    private struct ObservationKey: Hashable {
        let scaleIndex: Int
        let value: String
    }

    public static func repairingAmountTokens(base: [OCRLine], alternates: [[OCRLine]]) -> [OCRLine] {
        guard !alternates.isEmpty else { return base }

        var rawObservations: [Observation] = []
        var encounterOrder = 0
        for (scaleIndex, alternate) in alternates.enumerated() {
            for line in alternate where isInAmountColumn(line) {
                guard let value = canonicalAmount(line.text) else { continue }
                rawObservations.append(
                    Observation(
                        y: line.y,
                        value: value,
                        sample: line,
                        scaleIndex: scaleIndex,
                        encounterOrder: encounterOrder
                    )
                )
                encounterOrder += 1
            }
        }

        let groupedObservations = Dictionary(grouping: rawObservations) {
            ObservationKey(scaleIndex: $0.scaleIndex, value: $0.value)
        }
        var observations: [Observation] = []
        for group in groupedObservations.values {
            let sortedGroup = group.sorted {
                if $0.y != $1.y { return $0.y < $1.y }
                return $0.encounterOrder < $1.encounterOrder
            }
            var accepted: [Observation] = []
            for observation in sortedGroup {
                if let representativeIndex = accepted.firstIndex(where: {
                    abs($0.y - observation.y) < rowTolerance
                }) {
                    if observation.encounterOrder < accepted[representativeIndex].encounterOrder {
                        accepted[representativeIndex].sample = observation.sample
                        accepted[representativeIndex].encounterOrder = observation.encounterOrder
                    }
                } else {
                    accepted.append(observation)
                }
            }
            observations.append(contentsOf: accepted)
        }
        observations.sort {
            if $0.y != $1.y { return $0.y < $1.y }
            return $0.encounterOrder < $1.encounterOrder
        }

        var rows: [RowRecord] = []
        for observation in observations {
            if let rowIndex = nearestRowIndex(for: observation, in: rows) {
                rows[rowIndex].values.insert(observation.value)
                rows[rowIndex].votingScaleIndices.insert(observation.scaleIndex)
                if observation.encounterOrder < rows[rowIndex].sampleEncounterOrder {
                    rows[rowIndex].sample = observation.sample
                    rows[rowIndex].sampleEncounterOrder = observation.encounterOrder
                }
            } else {
                rows.append(
                    RowRecord(
                        y: observation.y,
                        values: [observation.value],
                        sample: observation.sample,
                        sampleEncounterOrder: observation.encounterOrder,
                        votingScaleIndices: [observation.scaleIndex]
                    )
                )
            }
        }

        var repaired = base
        var consumedRows = Set<Int>()
        var candidateBaseIndicesByRow: [Int: [Int]] = [:]
        for index in repaired.indices {
            let line = repaired[index]
            guard isInAmountColumn(line),
                  looksLikeAmountAttempt(line.text),
                  canonicalAmount(line.text) == nil,
                  let rowIndex = uniqueNearestRowIndex(for: line.y, in: rows) else {
                continue
            }

            candidateBaseIndicesByRow[rowIndex, default: []].append(index)
        }

        for rowIndex in rows.indices {
            guard let candidates = candidateBaseIndicesByRow[rowIndex],
                  candidates.count == 1,
                  rows[rowIndex].values.count == 1,
                  let semanticValue = rows[rowIndex].values.first else {
                continue
            }

            let index = candidates[0]
            let line = repaired[index]
            let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let text = trimmed.hasPrefix("$") ? "$" + semanticValue : semanticValue
            repaired[index] = OCRLine(
                text: text,
                x: line.x,
                y: line.y,
                width: line.width,
                height: line.height,
                slope: line.slope
            )
            consumedRows.insert(rowIndex)
        }

        var occupiedRows = occupiedRowIndices(for: repaired, rows: rows)
        occupiedRows.formUnion(consumedRows)
        for (rowIndex, row) in rows.enumerated() {
            guard !consumedRows.contains(rowIndex),
                  row.values.count == 1,
                  row.votingScaleIndices.count >= insertionQuorum,
                  !occupiedRows.contains(rowIndex) else {
                continue
            }
            repaired.append(row.sample)
        }

        return repaired
    }

    private static func nearestRowIndex(for observation: Observation, in rows: [RowRecord]) -> Int? {
        let candidates = rows.indices.filter {
            abs(rows[$0].y - observation.y) < rowTolerance
        }
        return candidates.min { lhs, rhs in
            let lhsDistance = abs(rows[lhs].y - observation.y)
            let rhsDistance = abs(rows[rhs].y - observation.y)
            if abs(lhsDistance - rhsDistance) > distanceTieTolerance {
                return lhsDistance < rhsDistance
            }

            let lhsMatchesValue = rows[lhs].values.contains(observation.value)
            let rhsMatchesValue = rows[rhs].values.contains(observation.value)
            if lhsMatchesValue != rhsMatchesValue {
                return lhsMatchesValue
            }
            if rows[lhs].y != rows[rhs].y {
                return rows[lhs].y < rows[rhs].y
            }
            return lhs < rhs
        }
    }

    private static func uniqueNearestRowIndex(for y: Double, in rows: [RowRecord]) -> Int? {
        let nearestCandidates = nearestRowIndices(for: y, in: rows)
        return nearestCandidates.count == 1 ? nearestCandidates[0] : nil
    }

    private static func nearestRowIndices(for y: Double, in rows: [RowRecord]) -> [Int] {
        let candidates = rows.indices.compactMap { index -> (index: Int, distance: Double)? in
            let distance = abs(rows[index].y - y)
            return distance < rowTolerance ? (index, distance) : nil
        }
        guard let nearestDistance = candidates.map(\.distance).min() else { return [] }
        return candidates.filter {
            abs($0.distance - nearestDistance) <= distanceTieTolerance
        }.map(\.index)
    }

    private static func occupiedRowIndices(for lines: [OCRLine], rows: [RowRecord]) -> Set<Int> {
        var occupiedRows = Set<Int>()
        for line in lines {
            guard isInAmountColumn(line),
                  canonicalAmount(line.text) != nil || looksLikeAmountAttempt(line.text) else {
                continue
            }

            if let rowIndex = uniqueNearestRowIndex(for: line.y, in: rows) {
                occupiedRows.insert(rowIndex)
            } else {
                occupiedRows.formUnion(nearestRowIndices(for: line.y, in: rows))
            }
        }
        return occupiedRows
    }

    static func canonicalAmount(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: "^\\$?\\d{1,3}[.,]\\d{2}$", options: .regularExpression) != nil else {
            return nil
        }
        let unsigned = trimmed.hasPrefix("$") ? String(trimmed.dropFirst()) : trimmed
        return unsigned.replacingOccurrences(of: ",", with: ".")
    }

    private static func looksLikeAmountAttempt(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count <= 7 && trimmed.contains(where: \.isNumber)
    }

    private static func isInAmountColumn(_ line: OCRLine) -> Bool {
        line.x > amountColumnMinX
    }
}
