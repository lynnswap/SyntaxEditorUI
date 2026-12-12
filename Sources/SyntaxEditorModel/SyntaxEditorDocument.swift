import Observation
import Foundation
import SyntaxEditorCoreTypes
import SyntaxEditorTheme

/// The observable text, selection, and configuration shared with an editor.
///
/// Create and retain a model in your app, then pass it to a SwiftUI, UIKit,
/// or AppKit editor. User edits update this same model. Read ``text`` when
/// saving a document; file loading and persistence remain the app's responsibility.
///
/// Access the model on the main actor. Text and selection ranges use UTF-16
/// coordinates, matching `NSRange` operations on `NSString`.
@MainActor
@Observable
public final class SyntaxEditorModel {
    private let display: DisplaySettings
    private struct Contents {
        let text: String
        let change: SyntaxEditorTextChange?
    }

    private var contents: Contents
    private var selectedRangeStorage: NSRange

    /// The current document contents.
    ///
    /// Assigning a different string records a whole-document replacement.
    /// The existing selection is preserved where it fits in the new text.
    /// Use ``replaceText(_:selectedRange:)`` to choose a new selection at the
    /// same time.
    public var text: String {
        get { contents.text }
        set {
            replaceText(newValue)
        }
    }

    /// The language used for highlighting and code-aware editing.
    ///
    /// Changing the language leaves ``text`` and ``textRevision`` unchanged.
    public var language: SyntaxLanguage {
        get { display.language }
        set { display.language = newValue }
    }
    /// The current selection, measured in UTF-16 code units.
    ///
    /// A zero-length range represents the insertion point. Assignments are
    /// clamped to the document's UTF-16 length and do not create a text change.
    public var selectedRange: NSRange {
        get {
            selectedRangeStorage
        }
        set {
            selectedRangeStorage = SyntaxEditorRangeUtilities.clampedRange(
                newValue,
                utf16Length: contents.text.utf16.count
            )
        }
    }

    /// Whether the editor accepts text changes from user interaction.
    ///
    /// Your app can still replace ``text`` programmatically when this is `false`.
    public var isEditable: Bool
    /// Whether lines wrap to the available editor width.
    public var lineWrappingEnabled: Bool {
        get { display.lineWrappingEnabled }
        set { display.lineWrappingEnabled = newValue }
    }
    /// The colors and base font used to render the editor.
    public var theme: SyntaxEditorTheme {
        get { display.theme }
        set { display.theme = newValue }
    }
    /// Whether the editor fills its background with the theme's background color.
    ///
    /// Set this to `false` when the surrounding view supplies the background.
    /// Syntax colors and editor decorations remain enabled.
    public var drawsBackground: Bool {
        get { display.drawsBackground }
        set { display.drawsBackground = newValue }
    }
    /// The point-size adjustment added to the theme's font sizes.
    ///
    /// Zero uses the theme's sizes. Rendering clamps the resulting sizes to
    /// 4 through 64 points; assigning this property does not clamp its stored value.
    public var fontSizeDelta: Int {
        get { display.fontSizeDelta }
        set { display.fontSizeDelta = newValue }
    }
    /// The revision number of the model's committed text changes.
    ///
    /// This starts at zero and advances once per committed change. Changing
    /// selection or editor configuration does not advance it.
    public var textRevision: Int { latestTextChange?.textRevision ?? 0 }
    /// The most recent committed text change, or `nil` before the first change.
    ///
    /// Selection-only and configuration changes leave this value unchanged.
    /// This property holds only the latest change; use ``text`` when you need
    /// the complete current contents.
    public var latestTextChange: SyntaxEditorTextChange? { contents.change }

    /// Creates a model with initial contents and editor configuration.
    ///
    /// Initial contents start at revision zero and do not produce a text-change
    /// record. The selection is clamped to the initial text.
    ///
    /// - Parameters:
    ///   - text: The initial document contents.
    ///   - language: The highlighting and editing mode. The default is JavaScript.
    ///   - selectedRange: The initial selection, in UTF-16 code units.
    ///   - isEditable: Whether user interaction may change the text.
    ///   - lineWrappingEnabled: Whether lines wrap to the available width.
    ///   - theme: The editor's colors and base font.
    ///   - drawsBackground: Whether the editor draws the theme background.
    ///   - fontSizeDelta: The point-size adjustment relative to the theme.
    public init(
        text: String = "",
        language: SyntaxLanguage = .javascript,
        selectedRange: NSRange = NSRange(location: 0, length: 0),
        isEditable: Bool = true,
        lineWrappingEnabled: Bool = false,
        theme: SyntaxEditorTheme = .default,
        drawsBackground: Bool = true,
        fontSizeDelta: Int = 0
    ) {
        self.contents = Contents(text: text, change: nil)
        self.display = DisplaySettings(
            language: language,
            lineWrappingEnabled: lineWrappingEnabled,
            theme: theme,
            drawsBackground: drawsBackground,
            fontSizeDelta: fontSizeDelta
        )
        self.selectedRangeStorage = SyntaxEditorRangeUtilities.clampedRange(
            selectedRange,
            utf16Length: text.utf16.count
        )
        self.isEditable = isEditable
    }

    init(referenceText: String, sharingDisplayWith modified: SyntaxEditorModel) {
        self.contents = Contents(text: referenceText, change: nil)
        self.selectedRangeStorage = NSRange(location: 0, length: 0)
        self.display = modified.display
        self.isEditable = false
    }

    /// Replaces the document text and optionally its selection.
    ///
    /// A different string advances ``textRevision`` and updates
    /// ``latestTextChange`` with a whole-document replacement. If the text is
    /// unchanged, only the selection is updated: the revision and latest change
    /// remain unchanged, and this method returns `nil`.
    ///
    /// - Parameters:
    ///   - text: The complete replacement contents.
    ///   - selectedRange: The selection in the new text, in UTF-16 code units.
    ///     Pass `nil` to preserve the current selection. Either selection is
    ///     clamped to the new text's length.
    /// - Returns: The committed text change, or `nil` when the text is unchanged.
    @discardableResult
    public func replaceText(
        _ text: String,
        selectedRange: NSRange? = nil
    ) -> SyntaxEditorTextChange? {
        let nextSelectedRange = selectedRange ?? selectedRangeStorage
        guard !contents.text.utf16.elementsEqual(text.utf16) else {
            self.selectedRange = nextSelectedRange
            return nil
        }

        let replacement = SyntaxEditorTextChange.Replacement(
            range: NSRange(location: 0, length: contents.text.utf16.count),
            replacement: text
        )
        return commit(
            SyntaxEditorEdit(replacement: replacement, selectedRange: nextSelectedRange),
            resultingText: text,
            kind: .wholeDocumentReplacement
        )
    }

    /// Sets the language and replaces the document contents.
    ///
    /// The language is updated even when the text is unchanged. Text revision,
    /// selection, and return-value behavior follow ``replaceText(_:selectedRange:)``.
    ///
    /// - Parameters:
    ///   - text: The complete replacement contents.
    ///   - language: The new highlighting and editing mode.
    ///   - selectedRange: The selection in the new text, in UTF-16 code units,
    ///     or `nil` to preserve the current selection within the new text's bounds.
    /// - Returns: The committed text change, or `nil` when only language or
    ///   selection changed, or all values were unchanged.
    @discardableResult
    public func replaceContents(
        text: String,
        language: SyntaxLanguage,
        selectedRange: NSRange? = nil
    ) -> SyntaxEditorTextChange? {
        self.language = language
        return replaceText(text, selectedRange: selectedRange)
    }

    /// Increases the font-size adjustment using a one-point step.
    ///
    /// The result is bounded by the current language's base font and the
    /// rendered size limits. A value below the allowed adjustment range is
    /// brought into range before stepping upward.
    public func increaseFontSize() {
        fontSizeDelta = SyntaxEditorTheme.FontSize.increasedDelta(
            fontSizeDelta,
            forBasePointSize: fontSizeCommandBasePointSize
        )
    }

    /// Decreases the font-size adjustment using a one-point step.
    ///
    /// The result is bounded by the current language's base font and the
    /// rendered size limits. A value above the allowed adjustment range is
    /// brought into range before stepping downward.
    public func decreaseFontSize() {
        fontSizeDelta = SyntaxEditorTheme.FontSize.decreasedDelta(
            fontSizeDelta,
            forBasePointSize: fontSizeCommandBasePointSize
        )
    }

    /// Restores the theme's font sizes by setting ``fontSizeDelta`` to zero.
    public func resetFontSize() {
        fontSizeDelta = 0
    }

    private var fontSizeCommandBasePointSize: CGFloat {
        theme.resolved(for: language).base.font.size
    }

    package func observeDocument(onChange: @escaping @MainActor () -> Void) -> EditorModelObservation {
        EditorModelObservation(read: {
            _ = self.contents
            _ = self.selectedRangeStorage
        }, onChange: onChange)
    }

    package func observeConfiguration(onChange: @escaping @MainActor () -> Void) -> EditorModelObservation {
        EditorModelObservation(read: {
            self.readDisplaySettings()
            _ = self.isEditable
        }, onChange: onChange)
    }

    func readDisplaySettings() {
        _ = display.language
        _ = display.theme
        _ = display.fontSizeDelta
        _ = display.lineWrappingEnabled
        _ = display.drawsBackground
    }

    package func incrementalChange(since revision: Int) -> SyntaxEditorTextChange? {
        guard let latestTextChange, latestTextChange.kind == .incremental,
              revision == latestTextChange.textRevision - 1 else { return nil }
        return latestTextChange
    }

    /// Records the text already produced by the native text storage.
    @discardableResult
    package func commit(
        _ edit: SyntaxEditorEdit,
        resultingText: String,
        kind: SyntaxEditorTextChange.Kind = .incremental
    ) -> SyntaxEditorTextChange {
        let selection = SyntaxEditorRangeUtilities.clampedRange(
            edit.selectedRange, utf16Length: resultingText.utf16.count
        )
        let change = SyntaxEditorTextChange(
            textRevision: textRevision + 1,
            replacements: edit.replacements,
            selectedRange: selection,
            kind: kind
        )
        contents = Contents(text: resultingText, change: change)
        selectedRangeStorage = selection
        return change
    }
}

@MainActor
@Observable
private final class DisplaySettings {
    var language: SyntaxLanguage
    var lineWrappingEnabled: Bool
    var theme: SyntaxEditorTheme
    var drawsBackground: Bool
    var fontSizeDelta: Int

    init(
        language: SyntaxLanguage,
        lineWrappingEnabled: Bool,
        theme: SyntaxEditorTheme,
        drawsBackground: Bool,
        fontSizeDelta: Int
    ) {
        self.language = language
        self.lineWrappingEnabled = lineWrappingEnabled
        self.theme = theme
        self.drawsBackground = drawsBackground
        self.fontSizeDelta = fontSizeDelta
    }
}

@MainActor
@Observable
package final class EditorModelObservation {
    private var read: (@MainActor () -> Void)?
    private let onChange: @MainActor () -> Void
    @ObservationIgnored package private(set) var pendingUpdate: Task<Void, Never>?

    init(read: @escaping @MainActor () -> Void, onChange: @escaping @MainActor () -> Void) {
        self.read = read
        self.onChange = onChange
        track()
    }

    isolated deinit {
        // The first change ends tracking for every input. Clearing the tracked
        // closure detaches from documents that outlive this observation.
        read = nil
        pendingUpdate?.cancel()
    }

    private func track() {
        withObservationTracking {
            read?()
        } onChange: { [weak self] in
            // Only main-actor model properties are tracked. Observation calls
            // back before the write, so read the committed state on the next turn.
            guard let self else { return }
            MainActor.assumeIsolated { scheduleUpdate() }
        }
    }

    private func scheduleUpdate() {
        pendingUpdate = Task { [weak self] in
            guard let self else { return }
            pendingUpdate = nil
            track()
            onChange()
        }
    }
}
