#if canImport(UIKit) || canImport(AppKit)
import Foundation
import SyntaxEditorCore

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

@MainActor
package enum TextLayoutGeometry {
    package static func ranges(_ ranges: [NSRange], intersecting targetRange: NSRange) -> [NSRange] {
        guard !ranges.isEmpty, targetRange.length > 0 else { return [] }
        return ranges.compactMap { range in
            let intersection = NSIntersectionRange(range, targetRange)
            return intersection.length > 0 ? intersection : nil
        }
    }
}

extension EditorTextSystem {
    package func firstLineRect(for range: NSRange) -> (rect: CGRect, range: NSRange)? {
        guard let start = textLocation(forUTF16Offset: range.location) else { return nil }
        layoutManager.ensureLayout(for: NSTextRange(location: start))
        guard let fragment = layoutManager.textLayoutFragment(for: start),
              let line = fragment.textLineFragment(for: start, isUpstreamAffinity: false)
        else { return nil }

        let lineStart = utf16Offset(for: fragment.rangeInElement.location) + line.characterRange.location
        let lineRange = NSRange(location: lineStart, length: line.characterRange.length)
        let first = NSIntersectionRange(range, lineRange)
        guard first.length > 0, let textRange = textRange(forUTF16Range: first) else { return nil }

        // A single visual line can have several segments in bidirectional text.
        var rect = CGRect.null
        var actual = NSRange()
        layoutManager.enumerateTextSegments(in: textRange, type: .standard, options: []) { segment, frame, _, _ in
            guard let segment else { return true }
            let covered = self.utf16Range(for: segment)
            actual = rect.isNull ? covered : NSUnionRange(actual, covered)
            rect = rect.union(frame)
            return true
        }
        return rect.isNull ? nil : (rect, actual)
    }

    package func textSegmentRects(
        for ranges: [NSRange],
        type: NSTextLayoutManager.SegmentType = .standard,
        offsetBy origin: CGPoint = .zero
    ) -> [CGRect] {
        var rects: [CGRect] = []
        for range in ranges {
            guard let textRange = textRange(forUTF16Range: range) else { continue }
            layoutManager.ensureLayout(for: textRange)
            layoutManager.enumerateTextSegments(
                in: textRange,
                type: type,
                options: type == .selection ? [.upstreamAffinity] : [.rangeNotRequired]
            ) { _, rect, _, _ in
                rects.append(rect.offsetBy(dx: -origin.x, dy: -origin.y))
                return true
            }
        }
        return rects
    }
}

package struct TextRangeIntersectionIndex {
    private var ranges: [NSRange]
    private var prefixMaxUpperBounds: [Int]

    package init(ranges: [NSRange] = [], utf16Length: Int) {
        var normalized: [NSRange] = []
        normalized.reserveCapacity(ranges.count)
        for range in ranges {
            let clamped = SyntaxEditorRangeUtilities.clampedRange(range, utf16Length: utf16Length)
            guard clamped.length > 0 else { continue }
            normalized.append(clamped)
        }
        normalized.sort {
            if $0.location == $1.location {
                return $0.upperBound < $1.upperBound
            }
            return $0.location < $1.location
        }

        self.ranges = normalized

        var maxUpperBound = 0
        var prefixMaxUpperBounds: [Int] = []
        prefixMaxUpperBounds.reserveCapacity(normalized.count)
        for range in normalized {
            maxUpperBound = max(maxUpperBound, range.upperBound)
            prefixMaxUpperBounds.append(maxUpperBound)
        }
        self.prefixMaxUpperBounds = prefixMaxUpperBounds
    }

    package var isEmpty: Bool {
        ranges.isEmpty
    }

    package mutating func insert(_ range: NSRange) -> Bool {
        if let last = ranges.last, last.location >= range.location {
            let index = insertionIndex(for: range)
            guard index == ranges.count || ranges[index] != range else { return false }
            ranges.insert(range, at: index)
            prefixMaxUpperBounds.insert(0, at: index)
            updateUpperBounds(from: index)
        } else {
            ranges.append(range)
            prefixMaxUpperBounds.append(max(prefixMaxUpperBounds.last ?? 0, range.upperBound))
        }
        return true
    }

    package mutating func remove(_ range: NSRange) -> Bool {
        let index = insertionIndex(for: range)
        guard index < ranges.count, ranges[index] == range else { return false }
        ranges.remove(at: index)
        prefixMaxUpperBounds.remove(at: index)
        updateUpperBounds(from: index)
        return true
    }

    private func insertionIndex(for range: NSRange) -> Int {
        var index = firstRangeIndex(withLocationAtLeast: range.location)
        while index < ranges.count, ranges[index].location == range.location, ranges[index].length < range.length {
            index += 1
        }
        return index
    }

    private mutating func updateUpperBounds(from start: Int) {
        var upper = start > 0 ? prefixMaxUpperBounds[start - 1] : 0
        for index in start..<ranges.count {
            upper = max(upper, ranges[index].upperBound)
            if prefixMaxUpperBounds[index] == upper { break }
            prefixMaxUpperBounds[index] = upper
        }
    }

    package func ranges(intersecting targetRange: NSRange) -> [NSRange] {
        sourceRanges(intersecting: targetRange).compactMap { range in
            let intersection = NSIntersectionRange(range, targetRange)
            return intersection.length > 0 ? intersection : nil
        }
    }

    package func sourceRanges(intersecting targetRange: NSRange) -> [NSRange] {
        guard !ranges.isEmpty, targetRange.length > 0 else { return [] }

        let endIndex = firstRangeIndex(withLocationAtLeast: targetRange.upperBound)
        let startIndex = firstPrefixMaxUpperBoundIndex(greaterThan: targetRange.location)
        guard startIndex < endIndex else { return [] }

        var sourceRanges: [NSRange] = []
        for range in ranges[startIndex..<endIndex] {
            if NSIntersectionRange(range, targetRange).length > 0 {
                sourceRanges.append(range)
            }
        }
        return sourceRanges
    }

    private func firstRangeIndex(withLocationAtLeast location: Int) -> Int {
        var lower = ranges.startIndex
        var upper = ranges.endIndex
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if ranges[middle].location < location {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        return lower
    }

    private func firstPrefixMaxUpperBoundIndex(greaterThan location: Int) -> Int {
        var lower = prefixMaxUpperBounds.startIndex
        var upper = prefixMaxUpperBounds.endIndex
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if prefixMaxUpperBounds[middle] <= location {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        return lower
    }
}
#endif
