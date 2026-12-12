#if canImport(UIKit) || canImport(AppKit)
import Foundation

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

extension EditorTextSystem {
    package func performEditingTransaction(_ body: (NSTextStorage) -> Void) {
        textContentStorage.performEditingTransaction {
            body(textStorage)
        }
    }
}
#endif
