#if canImport(UIKit) || canImport(AppKit)
import Foundation
import SyntaxEditorCore

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

extension EditorTextSystem {
    package func textLocation(forUTF16Offset offset: Int) -> NSTextLocation? {
        let clampedOffset = min(max(0, offset), textStorage.length)
        return textContentStorage.location(
            textContentStorage.documentRange.location,
            offsetBy: clampedOffset
        )
    }

    package func utf16Offset(for textLocation: NSTextLocation) -> Int {
        textContentStorage.offset(
            from: textContentStorage.documentRange.location,
            to: textLocation
        )
    }

    package func textRange(forUTF16Range range: NSRange) -> NSTextRange? {
        let clampedRange = SyntaxEditorRangeUtilities.clampedRange(range, utf16Length: textStorage.length)
        let start = textContentStorage.documentRange.location
        guard let startLocation = textContentStorage.location(start, offsetBy: clampedRange.location),
              let endLocation = textContentStorage.location(startLocation, offsetBy: clampedRange.length)
        else {
            return nil
        }
        return NSTextRange(location: startLocation, end: endLocation)
    }

    package func utf16Range(for textRange: NSTextRange) -> NSRange {
        let location = utf16Offset(for: textRange.location)
        let length = textContentStorage.offset(
            from: textRange.location,
            to: textRange.endLocation
        )
        return NSRange(location: location, length: max(0, length))
    }

    package func utf16Range(for layoutFragment: NSTextLayoutFragment) -> NSRange {
        utf16Range(for: layoutFragment.rangeInElement)
    }
}
#endif
