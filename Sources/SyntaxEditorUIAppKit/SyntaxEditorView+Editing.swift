#if canImport(AppKit)
  import AppKit
  import SyntaxEditorCore
  import SyntaxEditorUICommon

  extension SyntaxEditorView {

    /// Synchronizes native text edits and the current selection into the model.
    ///
    /// Normal user editing performs this synchronization automatically. Use the
    /// model or ``text`` for app-driven document changes.
    ///
    /// - Parameter notification: The change notification. Its payload is unused;
    ///   this method reads the editor's current text and selection.
    public func textDidChange(_ notification: Notification) {
      textDidChange()
    }

    func textDidChange() {
      guard !isApplyingModel else {
        clearPendingTextChangeState()
        return
      }

      guard lastAppliedDocumentRevision == model.textRevision else {
        clearPendingTextChangeState()
        applyObservedModelChange(forceTextUpdate: true)
        applyObservedSelection(model.selectedRange)
        return
      }

      let previousText = model.text
      let nextText = textView.string
      if isApplyingHighlight, nextText.utf16.elementsEqual(previousText.utf16) {
        clearPendingTextChangeState()
        return
      }

      let mutation: SyntaxEditorTextChange.Replacement?
      switch pendingHighlightEdit {
      case .incremental(let replacement):
        mutation = replacement
      case .fullReset:
        mutation = nil
      case .none:
        mutation = .singleReplacement(from: previousText, to: nextText)
      }
      let selection = textView.selectedRange()
      let previousSelection = pendingUndoSelection ?? NSRange(location: 0, length: 0)
      clearPendingTextChangeState()

      let edit: SyntaxEditorEdit
      let change: SyntaxEditorTextChange
      if let mutation {
        edit = SyntaxEditorEdit(replacement: mutation, selectedRange: selection)
        change = model.commit(edit, resultingText: nextText)
      } else {
        guard let replacement = model.replaceText(nextText, selectedRange: selection) else { return }
        change = replacement
        edit = SyntaxEditorEdit(replacements: change.replacements, selectedRange: selection)
      }
      lastAppliedDocumentRevision = change.textRevision
      registerUndo(for: edit, in: previousText, previousSelection: previousSelection)
      prepareSyntaxHighlightRenderingForPendingTextChange(
        mutation: mutation,
        source: nextText
      )
      scheduleHighlight(
        source: nextText,
        language: model.language,
        revision: change.textRevision,
        mutation: mutation
      )
    }

    private func clearPendingTextChangeState() {
      pendingUndoSelection = nil
      pendingHighlightEdit = nil
    }

    /// Synchronizes the native selection and refreshes selection decorations.
    ///
    /// Normal user selection performs this synchronization automatically. Use
    /// ``selectedRange`` or the model to change the selection from the app.
    ///
    /// - Parameter notification: The change notification. Its payload is unused;
    ///   this method reads the editor's current selection.
    public func textViewDidChangeSelection(_ notification: Notification) {
      textSelectionDidChange()
    }

    func textSelectionDidChange() {
      if !isApplyingModel {
        model.selectedRange = textView.selectedRange()
      }
      if !isApplyingCommandSelection {
        commandEngine.invalidateTransientState()
      }
      applyMatchingBracketHighlight()
      applyPendingHighlightIfSelectionAllows()
    }

    func textShouldChange(inRanges affectedRanges: [NSRange], replacementStrings: [String]) -> Bool
    {
      guard let affectedCharRange = affectedRanges.first else { return true }
      let usesSingleReplacement = affectedRanges.count == 1 && replacementStrings.count == 1
      guard !isApplyingModel else {
        clearPendingTextChangeState()
        return true
      }

      guard model.isEditable else {
        clearPendingTextChangeState()
        return false
      }

      pendingUndoSelection = affectedCharRange
      guard usesSingleReplacement, let replacementString = replacementStrings.first else {
        pendingHighlightEdit = .fullReset
        return true
      }

      pendingHighlightEdit = .incremental(
        SyntaxEditorTextChange.Replacement(range: affectedCharRange, replacement: replacementString)
      )

      let source = textView.string
      if let result = commandEngine.transformInput(
        source: source,
        range: affectedCharRange,
        replacementText: replacementString,
        language: model.language
      ) {
        applyCommandResult(result)
        return false
      }

      return true
    }

    func textView(
      _ textView: SyntaxEditorTextInputView,
      shouldChangeTextIn affectedCharRange: NSRange,
      replacementString: String?
    ) -> Bool {
      textShouldChange(
        inRanges: [affectedCharRange],
        replacementStrings: replacementString.map { [$0] } ?? []
      )
    }

    func textView(_ textView: SyntaxEditorTextInputView, doCommandBy commandSelector: Selector)
      -> Bool
    {
      guard model.isEditable else {
        return false
      }

      synchronizeBeforeEditing()
      switch commandSelector {
      case #selector(NSResponder.insertTab(_:)):
        return runInsertTabCommand()
      case #selector(NSResponder.insertBacktab(_:)):
        return runOutdentCommand()
      case #selector(NSResponder.insertNewline(_:)),
        #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
        let selectedRange = textView.selectedRange()
        if let result = commandEngine.transformInput(
          source: textView.string,
          range: selectedRange,
          replacementText: "\n",
          language: model.language
        ) {
          applyCommandResult(result)
          return true
        }
        return false
      case #selector(NSResponder.deleteBackward(_:)):
        let selectedRange = textView.selectedRange()
        let deleteRange: NSRange
        let deletionIntent: EditorCommandEngine.DeletionIntent
        if selectedRange.length > 0 {
          deleteRange = selectedRange
          deletionIntent = .unspecified
        } else {
          guard selectedRange.location > 0 else { return false }
          deleteRange = NSRange(location: selectedRange.location - 1, length: 1)
          deletionIntent = .backward
        }

        if let result = commandEngine.transformInput(
          source: textView.string,
          range: deleteRange,
          replacementText: "",
          language: model.language,
          deletionIntent: deletionIntent
        ) {
          applyCommandResult(result)
          return true
        }
        return false
      default:
        return false
      }
    }

    private func applyCommandResult(_ edit: SyntaxEditorEdit, reversing counterpart: SyntaxEditorEdit? = nil) {
      guard model.isEditable else { return }

      guard lastAppliedDocumentRevision == model.textRevision else {
        synchronizeBeforeEditing()
        return
      }
      let document = model
      let revision = document.textRevision
      let previousText = textView.string
      let previousSelection = textView.selectedRange()
      let textChanged = !edit.replacements.isEmpty
      if textView.hasMarkedText() { textView.unmarkText() }

      isApplyingModel = true
      if textChanged, !applyTextEdits(edit.replacements) {
        isApplyingModel = false
        return
      }
      isApplyingCommandSelection = true
      if textChanged {
        textView.finishTextEdit(selectedRange: edit.selectedRange)
      } else {
        textView.setSelectedRange(edit.selectedRange)
      }
      isApplyingCommandSelection = false
      textView.typingAttributes = baseAttributes()
      isApplyingModel = false
      clearPendingTextChangeState()

      guard model === document, document.textRevision == revision else {
        applyObservedModelChange(forceTextUpdate: true)
        applyObservedSelection(model.selectedRange)
        return
      }
      guard textChanged else {
        model.selectedRange = textView.selectedRange()
        applyMatchingBracketHighlight()
        return
      }

      let nextText = textView.string
      let change = model.commit(edit, resultingText: nextText)
      lastAppliedDocumentRevision = change.textRevision
      registerUndo(for: edit, in: previousText, previousSelection: previousSelection, reversing: counterpart)
      prepareSyntaxHighlightRenderingForPendingTextChange(
        mutation: change.incrementalReplacement,
        source: nextText
      )
      scheduleHighlight(
        source: nextText,
        language: model.language,
        revision: change.textRevision,
        mutation: change.incrementalReplacement
      )
      textView.didChangeTextNotification()
    }

    private func registerUndo(
      for edit: SyntaxEditorEdit,
      in source: String,
      previousSelection: NSRange,
      reversing counterpart: SyntaxEditorEdit? = nil
    ) {
      guardedUndoManager.register(
        edit, in: source, previousSelection: previousSelection, reversing: counterpart, target: self
      ) {
        $0.applyCommandResult($1, reversing: $2)
      }
    }

    private func applyTextEdits(_ edits: [SyntaxEditorTextChange.Replacement]) -> Bool {
      let validationEdits = edits.sorted { $0.range.location < $1.range.location }
      guard editsAreValid(validationEdits) else {
        return false
      }

      guard textView.shouldChangeText(
        inRanges: validationEdits.map(\.range),
        replacementStrings: validationEdits.map(\.replacement)
      ) else { return false }
      return applyStorageTextEdits(edits)
    }

    func canHandleShortcut(_ command: SyntaxEditorMenu.Command) -> Bool {
      !command.isEditingCommand || (model.isEditable && model.language.supportsCodeEditingCommands)
    }

    func handleShortcut(_ action: SyntaxEditorMenu.Command) -> Bool {
      if action.isEditingCommand { synchronizeBeforeEditing() }
      switch action {
      case .shiftRight:
        return runIndentCommand()
      case .shiftLeft:
        return runOutdentCommand()
      case .commentSelection:
        return runToggleCommentCommand()
      case .wrapLines:
        return runToggleLineWrappingCommand()
      case .increaseFontSize:
        model.increaseFontSize()
        return true
      case .decreaseFontSize:
        model.decreaseFontSize()
        return true
      case .resetFontSize:
        model.resetFontSize()
        return true
      }
    }

    private func runInsertTabCommand() -> Bool {
      guard model.isEditable else {
        return false
      }

      guard model.language.supportsCodeEditingCommands else {
        textView.insertText("\t", replacementRange: NSRange(location: NSNotFound, length: 0))
        return true
      }

      let source = textView.string
      guard
        let result = commandEngine.insertTab(
          source: source,
          selection: textView.selectedRange(),
          language: model.language
        )
      else {
        return false
      }
      applyCommandResult(result)
      return true
    }

    private func runIndentCommand() -> Bool {
      guard model.isEditable, model.language.supportsCodeEditingCommands else {
        return false
      }

      let source = textView.string
      guard
        let result = commandEngine.indentSelection(
          source: source,
          selection: textView.selectedRange(),
          language: model.language
        )
      else {
        return false
      }
      applyCommandResult(result)
      return true
    }

    private func runOutdentCommand() -> Bool {
      guard model.isEditable, model.language.supportsCodeEditingCommands else {
        return false
      }

      let source = textView.string
      guard
        let result = commandEngine.outdentSelection(
          source: source,
          selection: textView.selectedRange(),
          language: model.language
        )
      else {
        return false
      }
      applyCommandResult(result)
      return true
    }

    private func runToggleCommentCommand() -> Bool {
      guard model.isEditable, model.language.supportsCodeEditingCommands else {
        return false
      }

      let source = textView.string
      guard
        let result = commandEngine.toggleComment(
          source: source,
          selection: textView.selectedRange(),
          language: model.language
        )
      else {
        return false
      }
      applyCommandResult(result)
      return true
    }

    private func runToggleLineWrappingCommand() -> Bool {
      model.lineWrappingEnabled.toggle()
      return true
    }

  }
#endif
