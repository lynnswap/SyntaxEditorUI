#if canImport(UIKit)
import Foundation
import UIKit

@MainActor
final class SyntaxEditorFindCoordinator: NSObject, @MainActor UIFindInteractionDelegate, @MainActor UITextSearching {
    typealias DocumentIdentifier = Int

    private let documentIdentifier = 0
    weak var editorView: SyntaxEditorView?
    lazy var findInteraction = UIFindInteraction(sessionDelegate: self)
    private var activeResultAggregator: UITextSearchAggregator<Int>?
    private var activeSearchCancellation: SyntaxEditorFindCoordinator.SearchCancellation?
    private var activeSearchIdentifier: Int?
    private var nextSearchIdentifier = 0

    init(editorView: SyntaxEditorView) {
        self.editorView = editorView
        super.init()
    }

    var selectedTextRange: UITextRange? {
        editorView?.selectedTextRange
    }

    var selectedTextSearchDocument: Int? {
        documentIdentifier
    }

    var supportsTextReplacement: Bool {
        editorView?.model.isEditable ?? false
    }

    func findInteraction(_ interaction: UIFindInteraction, sessionFor view: UIView) -> UIFindSession? {
        guard editorView != nil else { return nil }
        return UITextSearchingFindSession(searchableObject: self)
    }

    func findInteraction(_ interaction: UIFindInteraction, didEnd session: UIFindSession) {
        invalidateActiveResultAggregator()
        editorView?.clearFindDecorations()
    }

    func compare(
        _ foundRange: UITextRange,
        toRange: UITextRange,
        document: Int?
    ) -> ComparisonResult {
        guard let lhs = nsRange(for: foundRange),
              let rhs = nsRange(for: toRange)
        else {
            return .orderedSame
        }

        if lhs.location < rhs.location { return .orderedAscending }
        if lhs.location > rhs.location { return .orderedDescending }
        if lhs.length < rhs.length { return .orderedAscending }
        if lhs.length > rhs.length { return .orderedDescending }
        return .orderedSame
    }

    func compare(document: Int, toDocument: Int) -> ComparisonResult {
        if document < toDocument { return .orderedAscending }
        if document > toDocument { return .orderedDescending }
        return .orderedSame
    }

    func performTextSearch(
        queryString: String,
        options: UITextSearchOptions,
        resultAggregator: UITextSearchAggregator<Int>
    ) {
        guard let editorView else {
            resultAggregator.finishedSearching()
            return
        }

        cancelActiveSearch()
        let cancellation = SyntaxEditorFindCoordinator.SearchCancellation()
        let searchIdentifier = nextSearchIdentifier
        nextSearchIdentifier += 1
        activeSearchCancellation = cancellation
        activeSearchIdentifier = searchIdentifier
        activeResultAggregator = resultAggregator
        let search = SyntaxEditorFindCoordinator.SearchRequest(
            identifier: searchIdentifier,
            source: editorView.text,
            queryString: queryString,
            compareOptions: sanitizedCompareOptions(options.stringCompareOptions),
            wordMatchMethod: options.wordMatchMethod,
            documentIdentifier: documentIdentifier,
            resultAggregator: resultAggregator,
            cancellation: cancellation
        )

        editorView.clearFindDecorations()
        editorView.beginFindDecorationBatch()
        cancellation.beginDecorationBatch()

        Task.detached(priority: .userInitiated) { [weak self, search] in
            let searchResultBatchSize = 128
            var pendingRanges: [NSRange] = []
            pendingRanges.reserveCapacity(searchResultBatchSize)

            func flushPendingRanges() async -> Bool {
                guard !pendingRanges.isEmpty else {
                    return !search.cancellation.isCancelled
                }

                let ranges = pendingRanges
                pendingRanges.removeAll(keepingCapacity: true)
                return await MainActor.run {
                    guard !search.cancellation.isCancelled else { return false }
                    for range in ranges {
                        guard !search.cancellation.isCancelled else { return false }
                        search.resultAggregator.foundRange(
                            SyntaxEditorView.TextRange(nsRange: range, findSearchIdentifier: search.identifier),
                            searchString: search.queryString,
                            document: search.documentIdentifier
                        )
                    }
                    return true
                }
            }

            let matches = Self.Matches(
                in: search.source,
                queryString: search.queryString,
                compareOptions: search.compareOptions,
                wordMatchMethod: search.wordMatchMethod
            )
            for range in matches {
                guard !search.cancellation.isCancelled else { break }
                pendingRanges.append(range)
                if pendingRanges.count >= searchResultBatchSize, !(await flushPendingRanges()) {
                    break
                }
            }

            if !search.cancellation.isCancelled, await flushPendingRanges() {
                await MainActor.run {
                    guard !search.cancellation.isCancelled else { return }
                    search.resultAggregator.finishedSearching()
                }
            }

            await self?.finishTextSearch(cancellation: search.cancellation)
        }
    }

    func decorate(
        foundTextRange: UITextRange,
        document: Int?,
        usingStyle: UITextSearchFoundTextStyle
    ) {
        guard isCurrentFindTextRange(foundTextRange) else { return }
        guard let range = nsRange(for: foundTextRange) else { return }
        editorView?.decorateFindTextRange(range, style: usingStyle)
    }

    func clearAllDecoratedFoundText() {
        editorView?.clearFindDecorations()
    }

    func invalidateResultsAfterTextChange() {
        invalidateActiveResultAggregator()
        findInteraction.updateResultCount()
    }

    func willHighlight(foundTextRange: UITextRange, document: Int?) {
        guard isCurrentFindTextRange(foundTextRange) else { return }
        scrollRangeToVisible(foundTextRange, inDocument: document)
    }

    func scrollRangeToVisible(_ range: UITextRange, inDocument: Int?) {
        guard let range = nsRange(for: range) else { return }
        editorView?.scrollRangeToVisible(range)
    }

    func shouldReplace(foundTextRange: UITextRange, document: Int?, withText: String) -> Bool {
        guard let editorView, editorView.lastAppliedDocumentRevision == editorView.model.textRevision,
              isCurrentFindTextRange(foundTextRange), editorView.model.isEditable,
              let range = nsRange(for: foundTextRange)
        else {
            return false
        }
        return range.length > 0
    }

    func replace(foundTextRange: UITextRange, document: Int?, withText text: String) {
        guard shouldReplace(foundTextRange: foundTextRange, document: document, withText: text),
              let range = nsRange(for: foundTextRange)
        else {
            return
        }
        editorView?.replaceFindText(in: range, with: text)
    }

    @objc(replaceAllOccurrencesOfQueryString:usingOptions:withText:)
    func replaceAll(queryString: String, options: UITextSearchOptions, withText text: String) {
        editorView?.replaceAllFindMatches(
            queryString: queryString,
            compareOptions: sanitizedCompareOptions(options.stringCompareOptions),
            wordMatchMethod: options.wordMatchMethod,
            with: text
        )
    }

    func nsRange(for textRange: UITextRange) -> NSRange? {
        guard let editorView,
              let start = editorView.offset(for: textRange.start),
              let end = editorView.offset(for: textRange.end)
        else {
            return nil
        }

        let lower = min(start, end)
        let upper = max(start, end)
        return editorView.clampedTextRange(NSRange(location: lower, length: upper - lower))
    }

    func sanitizedCompareOptions(_ options: NSString.CompareOptions) -> NSString.CompareOptions {
        var sanitized = options
        sanitized.remove(.backwards)
        sanitized.remove(.anchored)
        return sanitized
    }

    func invalidateActiveSearch() {
        invalidateActiveResultAggregator()
    }

    private func invalidateActiveResultAggregator() {
        cancelActiveSearch()
    }

    private func cancelActiveSearch() {
        if activeSearchCancellation?.cancelAndClaimDecorationBatch() == true {
            editorView?.endFindDecorationBatch()
        }
        activeSearchCancellation = nil
        activeSearchIdentifier = nil

        let resultAggregator = activeResultAggregator
        activeResultAggregator = nil
        resultAggregator?.invalidate()
    }

    private func finishTextSearch(cancellation: SyntaxEditorFindCoordinator.SearchCancellation) {
        if cancellation.finishAndClaimDecorationBatch() {
            editorView?.endFindDecorationBatch()
        }
        if activeSearchCancellation === cancellation {
            activeSearchCancellation = nil
        }
    }

    private func isCurrentFindTextRange(_ textRange: UITextRange) -> Bool {
        guard let findSearchIdentifier = (textRange as? SyntaxEditorView.TextRange)?.findSearchIdentifier else {
            return true
        }
        return findSearchIdentifier == activeSearchIdentifier
    }

    nonisolated static func searchRanges(
        in source: String,
        queryString: String,
        compareOptions: NSString.CompareOptions = [],
        wordMatchMethod: UITextSearchOptions.WordMatchMethod = .contains
    ) -> [NSRange] {
        Array(Matches(
            in: source,
            queryString: queryString,
            compareOptions: compareOptions,
            wordMatchMethod: wordMatchMethod
        ))
    }

    private struct Matches: Sequence, IteratorProtocol {
        let source: String
        let buffer: NSString
        let query: String
        let options: NSString.CompareOptions
        let method: UITextSearchOptions.WordMatchMethod
        var remaining: NSRange

        init(
            in source: String,
            queryString: String,
            compareOptions: NSString.CompareOptions,
            wordMatchMethod: UITextSearchOptions.WordMatchMethod
        ) {
            self.source = source
            buffer = source as NSString
            query = queryString
            options = compareOptions.subtracting([.backwards, .anchored])
            method = wordMatchMethod
            remaining = NSRange(location: 0, length: buffer.length)
        }

        mutating func next() -> NSRange? {
            while remaining.length > 0, !query.isEmpty {
                let match = buffer.range(of: query, options: options, range: remaining)
                guard match.location != NSNotFound, match.length > 0 else { break }
                remaining = NSRange(location: match.upperBound, length: buffer.length - match.upperBound)
                let range = SyntaxEditorFindCoordinator.composedCharacterAlignedRange(match, in: buffer)
                if SyntaxEditorFindCoordinator.accepts(range: range, in: source, wordMatchMethod: method) {
                    return range
                }
            }
            return nil
        }
    }

    private nonisolated static func composedCharacterAlignedRange(_ range: NSRange, in source: NSString) -> NSRange {
        guard range.length > 0, source.length > 0 else { return range }

        let startRange = source.rangeOfComposedCharacterSequence(at: range.location)
        let endRange = source.rangeOfComposedCharacterSequence(at: range.location + range.length - 1)
        let lower = min(startRange.location, range.location)
        let upper = max(endRange.location + endRange.length, range.location + range.length)
        return NSRange(location: lower, length: upper - lower)
    }

    private nonisolated static func accepts(
        range: NSRange,
        in source: String,
        wordMatchMethod: UITextSearchOptions.WordMatchMethod
    ) -> Bool {
        switch wordMatchMethod {
        case .contains:
            true
        case .startsWith:
            isIdentifierBoundary(at: range.location, in: source)
        case .fullWord:
            isIdentifierBoundary(at: range.location, in: source)
                && isIdentifierBoundary(at: range.location + range.length, in: source)
        @unknown default:
            true
        }
    }

    private nonisolated static func isIdentifierBoundary(at offset: Int, in source: String) -> Bool {
        guard let index = stringIndex(forUTF16Offset: offset, in: source) else {
            return false
        }

        guard index != source.startIndex, index != source.endIndex else { return true }
        let previousIndex = source.index(before: index)
        return !isIdentifierCharacter(source[previousIndex])
            || !isIdentifierCharacter(source[index])
    }

    private nonisolated static func stringIndex(forUTF16Offset offset: Int, in source: String) -> String.Index? {
        let utf16Index = source.utf16.index(source.utf16.startIndex, offsetBy: offset)
        return String.Index(utf16Index, within: source)
    }

    private nonisolated static func isIdentifierCharacter(_ character: Character) -> Bool {
        if character == "_" { return true }
        return character.unicodeScalars.contains { scalar in
            CharacterSet.alphanumerics.contains(scalar)
        }
    }
}

extension SyntaxEditorFindCoordinator {
private struct SearchRequest: @unchecked Sendable {
    let identifier: Int
    let source: String
    let queryString: String
    let compareOptions: NSString.CompareOptions
    let wordMatchMethod: UITextSearchOptions.WordMatchMethod
    let documentIdentifier: Int
    let resultAggregator: UITextSearchAggregator<Int>
    let cancellation: SyntaxEditorFindCoordinator.SearchCancellation
}

private final class SearchCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var decorationBatchActive = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func beginDecorationBatch() {
        lock.lock()
        decorationBatchActive = true
        lock.unlock()
    }

    func cancelAndClaimDecorationBatch() -> Bool {
        lock.lock()
        cancelled = true
        let shouldEndDecorationBatch = decorationBatchActive
        decorationBatchActive = false
        lock.unlock()
        return shouldEndDecorationBatch
    }

    func finishAndClaimDecorationBatch() -> Bool {
        lock.lock()
        let shouldEndDecorationBatch = decorationBatchActive
        decorationBatchActive = false
        lock.unlock()
        return shouldEndDecorationBatch
    }
}
}
#endif
