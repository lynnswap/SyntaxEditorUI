import Foundation
import ObservationBridge
import Testing
@testable import SyntaxEditorUI

#if canImport(UIKit)
import UIKit
@testable import SyntaxEditorUIUIKit
#elseif canImport(AppKit)
import AppKit
@testable import SyntaxEditorUIAppKit
#endif

extension SyntaxEditorUITests {
    @Test("Input before observation delivery preserves the latest document", arguments: ["xyz", "x"])
    @MainActor
    func inputBeforeDocumentDelivery(replacement: String) {
        let model = SyntaxEditorModel(text: "abc", language: .plainText)
        let editor = SyntaxEditorView(model: model)
        editor.selectedRange = NSRange(location: 3, length: 0)
        model.text = replacement
        #if canImport(UIKit)
        editor.insertText("!")
        #elseif canImport(AppKit)
        editor.textView.insertText("!", replacementRange: editor.selectedRange)
        #endif
        #expect(model.text == replacement + "!")
        #expect(editor.text == model.text)
    }

    @Test("Outdent uses the latest document before observation delivery")
    @MainActor
    func outdentBeforeDocumentDelivery() {
        let model = SyntaxEditorModel(text: "    abc", language: .swift)
        let editor = SyntaxEditorView(model: model)
        model.text = "xyz1234"
        #if canImport(UIKit)
        editor.syntaxEditorShiftLeft(nil)
        #elseif canImport(AppKit)
        editor.textView.syntaxEditorShiftLeft(nil)
        #endif
        #expect(model.text == "xyz1234")
        #expect(editor.text == model.text)
    }

    @Test("Replacing a document ends composition before the next input")
    @MainActor
    func replaceDuringComposition() {
        let model = SyntaxEditorModel(text: "abc", language: .plainText)
        let editor = SyntaxEditorView(model: model)
        editor.selectedRange = NSRange(location: 1, length: 0)
        let caret = NSRange(location: 1, length: 0)
        #if canImport(UIKit)
        editor.setMarkedText("か", selectedRange: caret)
        #elseif canImport(AppKit)
        editor.textView.setMarkedText("か", selectedRange: caret, replacementRange: editor.selectedRange)
        #endif
        model.replaceText("xyz", selectedRange: NSRange(location: 3, length: 0))
        #if canImport(UIKit)
        editor.insertText("!")
        #elseif canImport(AppKit)
        editor.textView.insertText("!", replacementRange: NSRange(location: NSNotFound, length: 0))
        #endif
        #expect(model.text == "xyz!")
    }

    @Test("Undo cannot replay an edit from another document revision")
    @MainActor
    func undoBeforePeerDelivery() throws {
        let model = SyntaxEditorModel(text: "", language: .plainText)
        let editor = SyntaxEditorView(model: model)
        let peer = SyntaxEditorView(model: model)
        #if canImport(UIKit)
        editor.insertText("a")
        let undoManager = try #require(editor.undoManager)
        peer.insertText("b")
        #elseif canImport(AppKit)
        editor.textView.insertText("a", replacementRange: editor.selectedRange)
        let undoManager = try #require(editor.textView.undoManager)
        peer.textView.insertText("b", replacementRange: NSRange(location: NSNotFound, length: 0))
        #endif
        let text = model.text
        try #require(text == "ab")
        undoManager.undo()
        #expect(!undoManager.canRedo)
        #expect(model.text == text)
    }

    @Test("Synchronizing a document preserves explicit undo groups")
    @MainActor
    func documentChangeDuringUndoGroup() throws {
        let model = SyntaxEditorModel(text: "abc")
        let editor = SyntaxEditorView(model: model)
        #if canImport(UIKit)
        let manager = try #require(editor.undoManager)
        #elseif canImport(AppKit)
        let manager = try #require(editor.textView.undoManager)
        #endif
        manager.groupsByEvent = false
        manager.beginUndoGrouping()
        model.text = "xyz"
        editor.synchronizeDocumentForTesting()
        try #require(manager.groupingLevel == 1)
        manager.endUndoGrouping()
    }

    @Test("Editor model and text storage preserve normalization-only replacements")
    @MainActor
    func exactUnicodeTextReplacements() async throws {
        let context = SyntaxEditorTestContext(text: "é\n", language: .plainText)
        let editor = SyntaxEditorView(testContext: context, highlighter: SyntaxEditorUITestHighlighter())
        let delivery = try #require(editor.modelDeliveryForTesting)
        let rendered = await delivery.values { Array(editor.text.utf16) }

        context.model.text = "e\u{301}\n"
        #expect(await rendered.waitUntilValue(Array("e\u{301}\n".utf16)))
        #expect(context.model.textRevision == 1)

        editor.text = "é\n"
        #expect(editor.text.utf16.elementsEqual("é\n".utf16))
        #expect(context.model.text.utf16.elementsEqual("é\n".utf16))
        #expect(context.model.textRevision == 2)
    }

    #if canImport(AppKit)
    @Test("AppKit infers supplementary normalization changes without corrupting the model")
    @MainActor
    func exactSupplementaryUnicodeStorageChange() {
        let context = SyntaxEditorTestContext(text: "\u{1D15E}", language: .plainText)
        let editor = SyntaxEditorView(testContext: context, highlighter: SyntaxEditorUITestHighlighter())
        let updated = "\u{1D157}\u{1D165}"
        editor.textStorage.replaceCharacters(in: NSRange(location: 0, length: 2), with: updated)
        editor.textDidChange()
        #expect(editor.text.utf16.elementsEqual(updated.utf16))
        #expect(context.model.text.utf16.elementsEqual(updated.utf16))
        #expect(context.model.textRevision == 1)
    }
    #endif

    @Test("User input preserves normalization-only replacements")
    @MainActor
    func exactUnicodeInputReplacement() async {
        let context = SyntaxEditorTestContext(text: "é", language: .plainText)
        let editor = SyntaxEditorView(testContext: context, highlighter: SyntaxEditorUITestHighlighter())
        #if canImport(UIKit)
        editor.selectedRange = NSRange(location: 0, length: 1)
        editor.insertText("e\u{301}")
        #elseif canImport(AppKit)
        editor.textView.insertText("e\u{301}", replacementRange: NSRange(location: 0, length: 1))
        #endif
        #expect(editor.text.utf16.elementsEqual("e\u{301}".utf16))
        #expect(context.model.text.utf16.elementsEqual("e\u{301}".utf16))
        #expect(context.model.textRevision == 1)
    }
}
