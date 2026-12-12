#if canImport(UIKit) || canImport(AppKit)
import Foundation

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

@MainActor
package final class EditorTextSystem {
    package let textContentStorage: NSTextContentStorage
    package let layoutManager: NSTextLayoutManager
    package let container: NSTextContainer
    package let styleStore: HighlightRenderSnapshotStore

    package init(
        textContentStorage: NSTextContentStorage = NSTextContentStorage(),
        layoutManager: NSTextLayoutManager = NSTextLayoutManager(),
        container: NSTextContainer = NSTextContainer(),
        styleStore: HighlightRenderSnapshotStore = HighlightRenderSnapshotStore()
    ) {
        self.textContentStorage = textContentStorage
        self.layoutManager = layoutManager
        self.container = container
        self.styleStore = styleStore

        layoutManager.textContainer = container
        textContentStorage.addTextLayoutManager(layoutManager)
        textContentStorage.primaryTextLayoutManager = layoutManager
    }

    package var textStorage: NSTextStorage {
        guard let textStorage = textContentStorage.textStorage else {
            fatalError("EditorTextSystem requires NSTextContentStorage-backed NSTextStorage")
        }
        return textStorage
    }
}
#endif
