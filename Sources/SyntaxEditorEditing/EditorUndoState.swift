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
    }

    package override func redo() {
        guard allowsMutation() else { return }
        super.redo()
    }

    package override func undoNestedGroup() {
        guard allowsMutation() else { return }
        super.undoNestedGroup()
    }

    package func discardEdits(for editor: AnyObject) {
        // Removing every group during undo or redo closes the group Foundation
        // still needs to finish. Remove just the editor's actions in that case.
        if isUndoing || isRedoing {
            removeAllActions(withTarget: editor)
        } else {
            removeAllActions()
        }
    }

    private var counterpart: SyntaxEditorEdit?
    package var isApplyingEdit: Bool { counterpart != nil }

    package func register<Target: AnyObject>(
        _ edit: SyntaxEditorEdit,
        in source: String,
        previousSelection: NSRange,
        target: Target,
        apply: @escaping @MainActor (Target, SyntaxEditorEdit) -> Void
    ) {
        // Register the reverse action at commit time, before the editor notifies
        // clients that may switch documents. A rejected edit never gets here.
        let inverse = counterpart ?? edit.inverse(in: source, selectedRange: previousSelection)
        counterpart = nil
        guard inverse != edit else { return }
        registerUndo(withTarget: target) { [weak self] target in
            guard let self, self.allowsMutation() else { return }
            self.counterpart = edit
            defer { self.counterpart = nil }
            apply(target, inverse)
        }
        if !isUndoing, !isRedoing {
            setActionName("Edit")
        }
    }
}
