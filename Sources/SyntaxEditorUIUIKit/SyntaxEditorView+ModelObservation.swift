#if canImport(UIKit)
import SyntaxEditorCore
import SyntaxEditorUICommon
import UIKit

@MainActor
extension SyntaxEditorView {
    func startModelObservation() {
        let document = model
        configurationObservation = document.observeConfiguration { [weak self] in
            self?.applyObservedConfiguration()
        }
        documentObservation = document.observeDocument { [weak self] in
            guard let self else { return }
            applyObservedModelChange()
            guard model === document else { return }
            applyObservedSelection(document.selectedRange)
        }
        applyObservedConfiguration(schedulesHighlight: false)
        guard model === document else { return }
        applyObservedModelChange(forceTextUpdate: true)
        // Native selection callbacks can rebind the view during the initial update.
        guard model === document else { return }
        applyObservedSelection(document.selectedRange)
    }

    // Observation can deliver a programmatic change after the next input event.
    func synchronizeBeforeEditing() {
        guard lastAppliedDocumentRevision != model.textRevision else { return }
        applyObservedModelChange()
        applyObservedSelection(model.selectedRange)
    }

    func applyObservedModelChange(forceTextUpdate: Bool = false) {
        let document = model
        let revision = document.textRevision
        guard forceTextUpdate || revision != lastAppliedDocumentRevision else { return }

        isApplyingModel = true
        defer {
            isApplyingModel = false
        }

        let previousText = text
        let nextText = model.text
        commandEngine.invalidateTransientState()
        // Undo ranges and composition belong to the text this view edited.
        guardedUndoManager.discardEdits(
            for: self, replacingDocument: forceTextUpdate || model.latestTextChange?.kind == .wholeDocumentReplacement
        )
        let previousSelection = selectedRange
        // The highlighter may only patch its previous result when the
        // storage went through the same single edit.
        var highlightMutation: SyntaxEditorTextChange.Replacement?
        if !forceTextUpdate, let change = model.incrementalChange(since: lastAppliedDocumentRevision) {
            performRawEdits(change.replacements, previousText: previousText)
            highlightMutation = change.incrementalReplacement
        } else {
            replaceEntireStorageText(nextText)
        }
        lastAppliedDocumentRevision = revision
        let appliedSelection = model.selectedRange
        setSelectedRange(
            appliedSelection,
            preservesCommandState: true,
            schedulesSelectionScroll: appliedSelection != previousSelection
        )
        guard model === document, lastAppliedDocumentRevision == revision else { return }
        updateTypingAttributes()
        updateTextContainerForCurrentWrappingMode()
        scheduleHighlight(
            source: nextText,
            language: model.language,
            revision: revision,
            mutation: highlightMutation
        )

        refreshKeyboardAccessoryState()
    }

    func applyObservedSelection(_ range: NSRange) {
        let clamped = clampedTextRange(range)
        guard currentSelectedRange != clamped else { return }

        isApplyingModel = true
        defer {
            isApplyingModel = false
        }
        setSelectedRange(
            clamped,
            preservesCommandState: true,
            schedulesSelectionScroll: true
        )
    }

    func applyObservedConfiguration(schedulesHighlight: Bool = true) {
        let language = model.language
        let theme = model.theme
        let fontSizeDelta = model.fontSizeDelta
        let lineWrappingEnabled = model.lineWrappingEnabled
        let drawsBackground = model.drawsBackground
        let lineWrappingChanged = lastAppliedLineWrappingEnabled != lineWrappingEnabled
        lastAppliedLineWrappingEnabled = lineWrappingEnabled

        let previousTheme = lastAppliedTheme
        let themeChanged = previousTheme != theme
        let fontSizeDeltaChanged = lastAppliedFontSizeDelta != fontSizeDelta
        let appearance = currentThemeAppearance
        let previousBaseFont = resolvedBaseFont(
            for: previousTheme.resolved(for: language, appearance: appearance),
            fontSizeDelta: lastAppliedFontSizeDelta
        )
        let nextBaseFont = resolvedBaseFont(
            for: theme.resolved(for: language, appearance: appearance),
            fontSizeDelta: fontSizeDelta
        )
        let baseFontChanged = !previousBaseFont.isEqual(nextBaseFont)
        if themeChanged || fontSizeDeltaChanged {
            invalidateHorizontalMeasurement()
        }
        if themeChanged {
            applyBaseForegroundColorChange(to: theme, language: language)
        }
        lastAppliedTheme = theme
        lastAppliedThemeAppearance = appearance
        lastAppliedFontSizeDelta = fontSizeDelta
        updateEditorBackgroundColor(drawsBackground: drawsBackground)

        updateTextInteractions()
        applyLineWrappingConfiguration(lineWrappingEnabled: lineWrappingEnabled)
        applyParagraphStyleToExistingText()
        updateTextContainerForCurrentWrappingMode()
        if lineWrappingChanged && lineWrappingEnabled {
            resetHorizontalContentOffset()
        }

        let languageChanged = lastAppliedLanguage != language
        lastAppliedLanguage = language

        updateTypingAttributes()
        if baseFontChanged {
            applyResolvedFontsToExistingText(
                source: storage.string,
                language: language,
                revision: lastAppliedDocumentRevision
            )
        }
        if languageChanged && schedulesHighlight {
            scheduleHighlight(
                source: storage.string,
                language: language,
                revision: lastAppliedDocumentRevision
            )
        } else if (themeChanged || fontSizeDeltaChanged) && schedulesHighlight {
            reapplyCachedHighlight(
                source: storage.string,
                language: language,
                revision: lastAppliedDocumentRevision
            )
        }
        refreshKeyboardAccessoryState()
        invalidateTextLayout()
    }

    func replaceEntireStorageText(_ nextText: String) {
        lineMetrics.reset(source: nextText)
        textSystem.performEditingTransaction { storage in
            storage.setAttributedString(NSAttributedString(string: nextText, attributes: baseAttributes()))
        }
        resetSyntaxHighlightRenderingState(textLength: nextText.utf16.count)
        invalidateFindResultsAfterTextChange()
        markedRange = nil
        markedTextUndoAnchor = nil
        invalidateTextLayout()
        syncTextLayoutSelection()
    }

}
#endif
