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

    package func discardingEdits(for editor: AnyObject, replacingDocument: Bool) -> EditorUndoManager {
        // Foundation must finish its current undo group. Any edits made before
        // it returns would otherwise become redo actions for the old document.
        if isApplyingEdit && replacingDocument {
            removeAllActions(withTarget: editor)
            let next = EditorUndoManager()
            next.allowsMutation = allowsMutation
            next.groupsByEvent = groupsByEvent
            next.levelsOfUndo = levelsOfUndo
            next.runLoopModes = runLoopModes
            return next
        }
        if !replacingDocument || groupingLevel > (groupsByEvent ? 1 : 0) || !isUndoRegistrationEnabled {
            removeAllActions(withTarget: editor)
        } else {
            removeAllActions()
        }
        return self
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
        guard inverse != edit else { return }
        registerUndo(withTarget: target) { target in
            apply(target, inverse, edit)
        }
        if !isUndoing, !isRedoing {
            setActionName("Edit")
        }
    }
}
