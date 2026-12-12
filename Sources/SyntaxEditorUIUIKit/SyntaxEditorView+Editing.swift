#if canImport(UIKit)
import SyntaxEditorCore
import SyntaxEditorUICommon
import UIKit

@MainActor
extension SyntaxEditorView {
    func applyUserReplacement(
        in range: NSRange,
        replacement: String,
        deletionIntent: EditorCommandEngine.DeletionIntent,
        allowsCommandTransform: Bool = true
    ) {
        guard model.isEditable else {
            return
        }

        synchronizeBeforeEditing()
        let source = text
        let clampedRange = clampedTextRange(range, in: source)

        if allowsCommandTransform,
           !isApplyingModel,
           let result = commandEngine.transformInput(
               source: source,
               range: clampedRange,
               replacementText: replacement,
               language: model.language,
               deletionIntent: deletionIntent
           ) {
            applyCommandResult(result)
            return
        }

        let nextSelection = NSRange(
            location: clampedRange.location + replacement.utf16.count,
            length: 0
        )

        commit(SyntaxEditorEdit(
            replacement: .init(range: clampedRange, replacement: replacement),
            selectedRange: nextSelection
        ))
    }

    func replaceFindText(in range: NSRange, with replacement: String) {
        applyUserReplacement(
            in: range,
            replacement: replacement,
            deletionIntent: .unspecified,
            allowsCommandTransform: false
        )
    }

    @discardableResult
    func replaceAllFindMatches(
        queryString: String,
        compareOptions: NSString.CompareOptions,
        wordMatchMethod: UITextSearchOptions.WordMatchMethod,
        with replacement: String
    ) -> Bool {
        guard model.isEditable else { return false }

        synchronizeBeforeEditing()
        let source = text
        let ranges = SyntaxEditorFindCoordinator.searchRanges(
            in: source,
            queryString: queryString,
            compareOptions: compareOptions,
            wordMatchMethod: wordMatchMethod
        )
        guard let firstRange = ranges.first else { return false }

        let edits = ranges.map {
            SyntaxEditorTextChange.Replacement(range: $0, replacement: replacement)
        }
        let nextTextLength = source.utf16.count + ranges.reduce(0) { total, range in
            total + replacement.utf16.count - range.length
        }

        let selectionLocation = min(
            firstRange.location + replacement.utf16.count,
            nextTextLength
        )
        commit(SyntaxEditorEdit(
            replacements: edits,
            selectedRange: NSRange(location: selectionLocation, length: 0)
        ))
        return true
    }

    func replaceDocumentText(_ nextText: String) {
        let previousText = text
        guard !previousText.utf16.elementsEqual(nextText.utf16) else {
            updateTypingAttributes()
            return
        }

        isApplyingModel = true
        defer {
            isApplyingModel = false
        }

        commandEngine.invalidateTransientState()
        let nextSelection = clampedTextRange(selectedRange, in: nextText)
        let change = model.replaceText(
            nextText,
            selectedRange: nextSelection
        )
        guard let change else {
            updateTypingAttributes()
            return
        }
        lastAppliedDocumentRevision = change.textRevision
        currentSelectedRange = change.selectedRange
        replaceEntireStorageText(nextText)
        updateTypingAttributes()
        updateTextContainerForCurrentWrappingMode()
        invalidateTextLayout()
        scheduleHighlight(
            source: nextText,
            language: model.language,
            revision: change.textRevision
        )
        refreshKeyboardAccessoryState()
    }

    enum Input {
        case typing
        case command
        case undo(SyntaxEditorEdit)
        case marked(NSRange?)
        case commitComposition
    }

    @discardableResult
    func commit(_ edit: SyntaxEditorEdit, input: Input = .typing) -> Bool {
        guard model.isEditable else {
            refreshKeyboardAccessoryState()
            return false
        }
        guard lastAppliedDocumentRevision == model.textRevision else {
            synchronizeBeforeEditing()
            return false
        }
        let preservesCommandState = switch input {
        case .command, .undo: true
        case .typing, .marked, .commitComposition: false
        }
        let edits = edit.replacements
        guard !edits.isEmpty else {
            setSelectedRange(
                edit.selectedRange,
                preservesCommandState: preservesCommandState,
                schedulesSelectionScroll: true
            )
            return true
        }

        let previousText = text
        let previousSelection = selectedRange
        let document = model
        let revision = model.textRevision
        let isComposition: Bool = switch input {
        case .typing, .command, .undo: false
        case .marked, .commitComposition: true
        }
        isApplyingModel = true
        inputDelegate?.textWillChange(self)
        inputDelegate?.selectionWillChange(self)
        defer {
            inputDelegate?.selectionDidChange(self)
            inputDelegate?.textDidChange(self)
            refreshKeyboardAccessoryState()
        }

        guard model === document, model.textRevision == revision else {
            isApplyingModel = false
            synchronizeBeforeEditing()
            return false
        }
        performRawEdits(
            edits,
            previousText: previousText,
            preservesMarkedTextUndoAnchor: isComposition
        )
        guard model === document, model.textRevision == revision else {
            isApplyingModel = false
            applyObservedModelChange(forceTextUpdate: true)
            applyObservedSelection(model.selectedRange)
            return false
        }
        let nextText = text
        let change = model.commit(edit, resultingText: nextText)
        lastAppliedDocumentRevision = change.textRevision
        currentSelectedRange = change.selectedRange
        if !isComposition {
            let counterpart: SyntaxEditorEdit? = if case .undo(let original) = input { original } else { nil }
            registerUndo(for: edit, in: previousText, previousSelection: previousSelection, reversing: counterpart)
        }
        syncTextLayoutSelection()
        updateTypingAttributes()
        updateTextContainerForCurrentWrappingMode()
        if shouldDeferSelectionGeometryForTextInputEdits(edits) {
            scheduleScrollSelectionToVisibleIfNeeded()
        } else {
            layoutAndScrollSelectionForTextInputGeometry()
        }
        isApplyingModel = false

        scheduleHighlight(
            source: nextText,
            language: model.language,
            revision: change.textRevision,
            mutation: change.incrementalReplacement
        )
        handleSelectionDidChange(preservesCommandState: preservesCommandState)
        if case .marked(let range) = input {
            markedRange = range
            applyMarkedTextAttributes()
        }
        return true
    }

    private func shouldDeferSelectionGeometryForTextInputEdits(_ edits: [SyntaxEditorTextChange.Replacement]) -> Bool {
        edits.contains { edit in
            edit.range.length > 4_096 || edit.replacement.utf16.count > 4_096
        }
    }

    func performRawEdits(
        _ edits: [SyntaxEditorTextChange.Replacement],
        previousText: String,
        preservesMarkedTextUndoAnchor: Bool = false
    ) {
        textContentStorage.performEditingTransaction {
            for edit in edits.sorted(by: { $0.range.location > $1.range.location }) {
                if edit.replacement.isEmpty {
                    storage.replaceCharacters(in: edit.range, with: "")
                } else {
                    storage.replaceCharacters(
                        in: edit.range,
                        with: NSAttributedString(string: edit.replacement, attributes: typingAttributes)
                    )
                }
            }
        }
        lineMetrics.apply(edits: edits, previousSource: previousText)
        updateTextContainerForCurrentWrappingMode()
        updateContentSizeIfNeeded()
        invalidateFindResultsAfterTextChange()
        if !preservesMarkedTextUndoAnchor {
            markedTextUndoAnchor = nil
        }
        markedRange = nil
        invalidateTextLayout()
    }

    func applyCommandResult(_ edit: SyntaxEditorEdit) {
        commit(edit, input: .command)
    }

    func registerUndo(
        for edit: SyntaxEditorEdit,
        in source: String,
        previousSelection: NSRange,
        reversing counterpart: SyntaxEditorEdit? = nil
    ) {
        guardedUndoManager.register(
            edit, in: source, previousSelection: previousSelection, reversing: counterpart, target: self
        ) {
            $0.commit($1, input: .undo($2))
        }
    }

    func setSelectedRange(
        _ range: NSRange,
        preservesCommandState: Bool,
        schedulesSelectionScroll: Bool
    ) {
        let clamped = clampedTextRange(range)
        let changed = currentSelectedRange != clamped

        if changed {
            inputDelegate?.selectionWillChange(self)
            currentSelectedRange = clamped
            if !isApplyingModel {
                model.selectedRange = clamped
            }
            syncTextLayoutSelection()
            inputDelegate?.selectionDidChange(self)
        }

        handleSelectionDidChange(preservesCommandState: preservesCommandState || isApplyingCommandSelection)

        if schedulesSelectionScroll {
            scheduleScrollSelectionToVisibleIfNeeded()
        }
    }

    func syncTextLayoutSelection() {
        if let textRange = textRange(forUTF16Range: currentSelectedRange) {
            let affinity: NSTextSelection.Affinity = currentSelectedRange.length == 0
                && isHardLineBreakCaretLocation(currentSelectedRange.location)
                ? .upstream
                : .downstream
            layoutManager.textSelections = [
                NSTextSelection(range: textRange, affinity: affinity, granularity: .character),
            ]
        } else {
            layoutManager.textSelections = []
        }
    }

    func handleSelectionDidChange(preservesCommandState: Bool) {
        if !preservesCommandState {
            commandEngine.invalidateTransientState()
        }
        applyMatchingBracketHighlight()
        refreshKeyboardAccessoryState()
    }
}
#endif
