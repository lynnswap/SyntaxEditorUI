#if canImport(UIKit)
import SyntaxEditorUICommon
import UIKit

@MainActor
extension SyntaxEditorView {
    func updateFindHighlightFragmentViews() {
        findHighlightUpdatePassCount += 1
        for case let fragmentView as SyntaxEditorView.TextLayoutFragmentView in textContentView.subviews {
            configureFindHighlights(for: fragmentView, layoutFragmentFrame: fragmentView.layoutFragment.layoutFragmentFrame)
        }
    }

    func configureFindHighlights(
        for fragmentView: SyntaxEditorView.TextLayoutFragmentView,
        layoutFragmentFrame: CGRect
    ) {
        let matches: (found: [NSRange], highlighted: [NSRange]) = findMatches.isEmpty
            ? (found: [], highlighted: [])
            : findDecorationRanges(in: textSystem.utf16Range(for: fragmentView.layoutFragment))
        let foundRects = textHighlightRects(in: layoutFragmentFrame, ranges: matches.found)
        let highlightedRects = textHighlightRects(in: layoutFragmentFrame, ranges: matches.highlighted)
        let foundColor = foundRects.isEmpty
            ? nil
            : UIColor
                .syntaxEditorAlpha(.systemYellow, alpha: 0.28)
                .resolvedColor(with: traitCollection)
                .cgColor
        let highlightedColor = highlightedRects.isEmpty
            ? nil
            : UIColor
                .syntaxEditorAlpha(.systemOrange, alpha: 0.42)
                .resolvedColor(with: traitCollection)
                .cgColor

        let foundChanged = fragmentView.findHighlightRects != foundRects
            || !Self.optionalColorsEqual(fragmentView.findHighlightColor, foundColor)
        let highlightedChanged = fragmentView.currentFindHighlightRects != highlightedRects
            || !Self.optionalColorsEqual(fragmentView.currentFindHighlightColor, highlightedColor)

        fragmentView.findHighlightRects = foundRects
        fragmentView.findHighlightColor = foundColor
        fragmentView.currentFindHighlightRects = highlightedRects
        fragmentView.currentFindHighlightColor = highlightedColor
        if foundChanged || highlightedChanged {
            fragmentView.setNeedsDisplay()
        }
    }

    func findDecorationRanges(in fragmentRange: NSRange) -> (found: [NSRange], highlighted: [NSRange]) {
        var found: [NSRange] = []
        var highlighted: [NSRange] = []
        for match in findMatches.sourceRanges(intersecting: fragmentRange) {
            let clipped = NSIntersectionRange(match, fragmentRange)
            if findHighlightedRanges.contains(match) {
                highlighted.append(clipped)
            } else {
                found.append(clipped)
            }
        }
        return (found, highlighted)
    }

    func decorateFindTextRange(_ range: NSRange, style: UITextSearchFoundTextStyle) {
        let range = clampedTextRange(range)
        guard range.length > 0 else { return }

        if style == .normal {
            guard findMatches.remove(range) else { return }
            findHighlightedRanges.remove(range)
        } else {
            let inserted = findMatches.insert(range)
            let changed = style == .highlighted
                ? findHighlightedRanges.insert(range).inserted
                : findHighlightedRanges.remove(range) != nil
            guard inserted || changed else { return }
        }
        invalidateFindDecorations()
    }

    func clearFindDecorations() {
        guard !findMatches.isEmpty else { return }
        findMatches = TextRangeIntersectionIndex(utf16Length: 0)
        findHighlightedRanges.removeAll()
        invalidateFindDecorations()
    }

    func beginFindDecorationBatch() {
        findDecorationBatchDepth += 1
    }

    func endFindDecorationBatch() {
        guard findDecorationBatchDepth > 0 else { return }
        findDecorationBatchDepth -= 1
        guard findDecorationBatchDepth == 0, needsFindDecorationUpdate else { return }
        needsFindDecorationUpdate = false
        updateFindHighlightFragmentViews()
    }

    private func invalidateFindDecorations() {
        if findDecorationBatchDepth > 0 {
            needsFindDecorationUpdate = true
        } else {
            updateFindHighlightFragmentViews()
        }
    }

    func invalidateFindResultsAfterTextChange() {
        clearFindDecorations()
        findCoordinator?.invalidateResultsAfterTextChange()
    }
}
#endif
