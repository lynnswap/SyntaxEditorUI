import Foundation
import SyntaxEditorCoreTypes

@MainActor
package final class EditorUndoManager: UndoManager {
    package var allowsMutation: () -> Bool = { true }

    package override var canUndo: Bool {
        guard allowsMutation() else { return false }
        return super.canUndo
    }

    package override var canRedo: Bool {
        guard allowsMutation() else { return false }
        return super.canRedo
    }

    package override func undo() {
        guard allowsMutation() else { return }
        super.undo()
        registerPendingEdits()
    }

    package override func redo() {
        guard allowsMutation() else { return }
        super.redo()
        registerPendingEdits()
    }

    package override func undoNestedGroup() {
        guard allowsMutation() else { return }
        super.undoNestedGroup()
        registerPendingEdits()
    }

    // Foundation treats registrations during undo as redo actions. A callback
    // can switch documents and start an independent edit before undo returns.
    private var isReplayingEditorAction = false
    private var pendingEdits: [() -> Void]?

    private func registerPendingEdits() {
        guard !isApplyingEdit, let edits = pendingEdits else { return }
        pendingEdits = nil
        guard !edits.isEmpty else { return }
        let opensGroup = !groupsByEvent && groupingLevel == 0
        if opensGroup { beginUndoGrouping() }
        for register in edits { register() }
        if opensGroup { endUndoGrouping() }
    }

    package func discardEdits(for editor: AnyObject, replacingDocument: Bool) {
        pendingEdits = isApplyingEdit ? [] : nil
        // removeAllActions() also closes groups and enables registration.
        if !replacingDocument || isApplyingEdit || groupingLevel > (groupsByEvent ? 1 : 0) || !isUndoRegistrationEnabled {
            removeAllActions(withTarget: editor)
        } else {
            removeAllActions()
        }
    }

    package var isApplyingEdit: Bool { isUndoing || isRedoing }

    package func register<Target: AnyObject>(
        _ edit: SyntaxEditorEdit,
        in source: String,
        previousSelection: NSRange,
        reversing counterpart: SyntaxEditorEdit? = nil,
        target: Target,
        apply: @escaping @MainActor (Target, SyntaxEditorEdit, SyntaxEditorEdit) -> Void
    ) {
        // Register the reverse action at commit time, before the editor notifies
        // clients that may switch documents. A rejected edit never gets here.
        let inverse = counterpart ?? edit.inverse(in: source, selectedRange: previousSelection)
        guard inverse != edit, isUndoRegistrationEnabled else { return }
        let register = { [weak self, weak target] in
            guard let self, let target else { return }
            self.registerUndo(withTarget: target) { [weak self] target in
                guard let self, self.pendingEdits == nil else { return }
                self.isReplayingEditorAction = true
                defer { self.isReplayingEditorAction = false }
                apply(target, inverse, edit)
            }
            if !self.isApplyingEdit { self.setActionName("Edit") }
        }
        if isReplayingEditorAction, counterpart == nil {
            // The remaining group describes the document before this new edit.
            // Its ranges cannot be applied to the new contents.
            if pendingEdits == nil {
                discardEdits(for: target, replacingDocument: false)
            }
            pendingEdits?.append(register)
        } else {
            register()
        }
    }
}
