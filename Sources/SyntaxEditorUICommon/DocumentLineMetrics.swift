#if canImport(UIKit) || canImport(AppKit)
import CoreGraphics
import Foundation
import SyntaxEditorCore

extension LineMetricsIndex {
    package func estimatedDocumentSize(
        minimumSize: CGSize,
        lineWrappingEnabled: Bool,
        lineHeight: CGFloat,
        columnWidth: CGFloat,
        lineFragmentPadding: CGFloat,
        textContainerInset: CGFloat = 0,
        additionalHeight: CGFloat = 0,
        minimumTextWidth: CGFloat = 0
    ) -> CGSize {
        let estimatedWidth = horizontalDocumentWidth(
            columnWidth: columnWidth,
            textContainerInset: textContainerInset,
            lineFragmentPadding: lineFragmentPadding
        )
        let maxColumnsPerLine = Int(floor(max(1, minimumSize.width - lineFragmentPadding * 2) / columnWidth))
        let visualLineCount = lineWrappingEnabled
            ? estimatedWrappedLineCount(maxColumnsPerLine: maxColumnsPerLine)
            : lineCount
        let estimatedHeight = ceil(CGFloat(visualLineCount) * lineHeight)

        return CGSize(
            width: max(minimumSize.width, estimatedWidth, minimumTextWidth),
            height: max(minimumSize.height, estimatedHeight + additionalHeight)
        )
    }
}
#endif
