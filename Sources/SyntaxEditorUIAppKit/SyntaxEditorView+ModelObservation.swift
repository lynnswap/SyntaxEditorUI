#if canImport(AppKit)
  import AppKit
  import SyntaxEditorCore
  import SyntaxEditorUICommon

  extension SyntaxEditorView {

    /// The text currently displayed in the editor.
    ///
    /// Assigning a value replaces the model's document text and updates the
    /// view. The current selection is clamped to the replacement text. This
    /// programmatic replacement is available even when ``isEditable`` is `false`.
    public var text: String {
      get { textView.string }
      set {
        model.text = newValue
        applyObservedModelChange()
        applyObservedSelection(model.selectedRange)
      }
    }

    /// The selection, expressed as a range of UTF-16 code units in ``text``.
    ///
    /// A zero-length range represents the insertion point. Assignments are
    /// clamped to the document bounds and update the model's selection.
    public var selectedRange: NSRange {
      get { textView.selectedRange() }
      set {
        textView.setSelectedRange(newValue)
        model.selectedRange = textView.selectedRange()
      }
    }

    /// Whether user input can modify the document.
    ///
    /// This property reads and writes the model's `isEditable` value. Disabling
    /// editing preserves selection, copying, and find, and prevents user edits
    /// and undo or redo from changing the text. Programmatic model updates remain
    /// available.
    public var isEditable: Bool {
      get { model.isEditable }
      set {
        guard model.isEditable != newValue else { return }
        model.isEditable = newValue
      }
    }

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
      let revision = model.textRevision
      guard forceTextUpdate || revision != lastAppliedDocumentRevision else { return }

      isApplyingModel = true
      defer {
        isApplyingModel = false
      }

      let text = model.text
      var highlightMutation: SyntaxEditorTextChange.Replacement?
      commandEngine.invalidateTransientState()
      // Undo ranges and composition belong to the text this view edited.
      guardedUndoManager.discardEdits(
        for: self, replacingDocument: forceTextUpdate || model.latestTextChange?.kind == .wholeDocumentReplacement
      )
      if textView.hasMarkedText() { textView.unmarkText() }
      if !forceTextUpdate,
        let edit = model.incrementalChange(since: lastAppliedDocumentRevision),
        applyStorageTextEdits(edit.replacements)
      {
        highlightMutation = edit.incrementalReplacement
      } else {
        replaceEntireStorageText(text)
      }
      textView.finishTextEdit(selectedRange: model.selectedRange)
      updateTypingAttributes()
      prepareSyntaxHighlightRenderingForPendingTextChange(
        mutation: highlightMutation,
        source: text
      )
      scheduleHighlight(
        source: text,
        language: model.language,
        revision: revision,
        mutation: highlightMutation
      )
      lastAppliedDocumentRevision = revision
    }

    func applyObservedSelection(_ range: NSRange) {
      let clamped = SyntaxEditorRangeUtilities.clampedRange(range, utf16Length: textStorage.length)
      guard textView.selectedRange() != clamped else { return }

      isApplyingModel = true
      defer {
        isApplyingModel = false
      }
      textView.setSelectedRange(clamped)
    }

    func applyObservedConfiguration(schedulesHighlight: Bool = true) {
      let language = model.language
      let theme = model.theme
      let fontSizeDelta = model.fontSizeDelta
      let lineWrappingEnabled = model.lineWrappingEnabled
      let drawsBackground = model.drawsBackground
      let isEditable = model.isEditable
      let previousTheme = lastAppliedTheme
      let themeChanged = previousTheme.map { $0 != theme } ?? true
      let fontSizeDeltaChanged = lastAppliedFontSizeDelta != fontSizeDelta
      let appearance = currentThemeAppearance
      let previousEffectiveTheme = previousTheme ?? theme
      let previousBaseFont = resolvedBaseFont(
        for: previousEffectiveTheme.resolved(for: language, appearance: appearance),
        fontSizeDelta: lastAppliedFontSizeDelta
      )
      let nextBaseFont = resolvedBaseFont(
        for: theme.resolved(for: language, appearance: appearance),
        fontSizeDelta: fontSizeDelta
      )
      let baseFontChanged = !previousBaseFont.isEqual(nextBaseFont)
      let hasCachedSyntaxFontRunChanges: Bool
      if themeChanged || fontSizeDeltaChanged {
        hasCachedSyntaxFontRunChanges = cachedSyntaxFontRunsChanged(
          from: previousEffectiveTheme,
          previousAppearance: appearance,
          previousFontSizeDelta: lastAppliedFontSizeDelta,
          to: theme,
          nextAppearance: appearance,
          nextFontSizeDelta: fontSizeDelta,
          language: language,
          revision: lastAppliedDocumentRevision
        )
      } else {
        hasCachedSyntaxFontRunChanges = false
      }
      if themeChanged {
        applyBaseForegroundColorChange(to: theme, language: language)
      }
      lastAppliedTheme = theme
      lastAppliedThemeAppearance = appearance
      lastAppliedFontSizeDelta = fontSizeDelta
      updateTextViewFontAndTypingAttributes()
      if baseFontChanged || hasCachedSyntaxFontRunChanges {
        applyResolvedFontsToExistingText(
          source: textView.string,
          language: language,
          revision: lastAppliedDocumentRevision
        )
      }
      updateEditorBackgroundColor(drawsBackground: drawsBackground)

      if textView.isEditable != isEditable {
        textView.isEditable = isEditable
      }

      applyLineWrappingConfiguration(lineWrappingEnabled: lineWrappingEnabled)

      let languageChanged = lastAppliedLanguage != language
      lastAppliedLanguage = language

      if languageChanged && schedulesHighlight {
        scheduleHighlight(
          source: textView.string,
          language: language,
          revision: lastAppliedDocumentRevision
        )
      } else if (themeChanged || fontSizeDeltaChanged) && schedulesHighlight {
        reapplyCachedHighlight(
          source: textView.string,
          language: language,
          revision: lastAppliedDocumentRevision
        )
      }
    }

    func applyBaseForegroundColorChange(
      to theme: SyntaxEditorTheme,
      language: SyntaxLanguage? = nil
    ) {
      let language = language ?? model.language
      let nextBaseForeground =
        theme
        .resolved(for: language, appearance: currentThemeAppearance)
        .baseForeground
      textSystem.styleStore.updateBaseForeground(nextBaseForeground, textLength: textStorage.length)
      let fullRange = NSRange(location: 0, length: textStorage.length)
      if fullRange.length > 0 {
        textSystem.performEditingTransaction { textStorage in
          textStorage.addAttribute(.foregroundColor, value: nextBaseForeground, range: fullRange)
        }
      }
      invalidateVisibleTextDisplay()
      if fullRange.length > 0 { didUpdateSyntaxRendering?([fullRange]) }
    }

  }
#endif
