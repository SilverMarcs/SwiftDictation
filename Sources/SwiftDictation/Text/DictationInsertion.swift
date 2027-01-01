import Foundation

/// Puts a transcript into a draft at a selection, adding a space on either
/// side only where the words would otherwise run together.
public struct DictationInsertion: Sendable, Equatable {
    /// The transcript with any spaces it needs.
    public let text: String
    /// The part of the draft it replaces.
    public let range: NSRange

    /// - Parameter selection: Where to insert; the end of the draft when nil.
    public init(transcript: String, draft: String, selection: NSRange?) {
        let selected = selection.flatMap { Range($0, in: draft) } ?? draft.endIndex..<draft.endIndex
        guard !transcript.isEmpty else {
            text = ""
            range = NSRange(location: selected.lowerBound.utf16Offset(in: draft), length: 0)
            return
        }
        let before = draft[..<selected.lowerBound].last
        let after = draft[selected.upperBound...].first
        let leading = before.map { !$0.isWhitespace } == true
            && transcript.first.map { !$0.isWhitespace && !$0.isPunctuation } == true
        let trailing = after.map { !$0.isWhitespace && !$0.isPunctuation } == true
            && transcript.last.map { !$0.isWhitespace } == true
        text = (leading ? " " : "") + transcript + (trailing ? " " : "")
        range = NSRange(selected, in: draft)
    }

    public func applying(to draft: String) -> String {
        guard let range = Range(range, in: draft) else { return draft }
        return draft.replacingCharacters(in: range, with: text)
    }

    /// `transcript` inserted at the end of `draft`, or at `selection`.
    public static func insert(_ transcript: String, into draft: String, at selection: NSRange? = nil) -> String {
        DictationInsertion(transcript: transcript, draft: draft, selection: selection).applying(to: draft)
    }
}

/// Types a live transcript into a field as it grows, for an editor that can
/// only insert at the caret, such as a keyboard's text proxy. Feed it every
/// live update and the final transcript; it returns only the text not yet typed.
public struct LiveTyping: Sendable {
    private var typed = ""
    private let needsLeadingSpace: Bool

    /// - Parameter textBefore: What's before the caret, to decide whether
    ///   the first word needs a space.
    public init(textBefore: String?) {
        needsLeadingSpace = textBefore?.last.map { !$0.isWhitespace } ?? false
    }

    /// The text to insert for `transcript`, or nil when there's nothing new.
    /// A transcript revised behind what's typed is left as typed.
    public mutating func newText(for transcript: String) -> String? {
        let words = transcript.drop(while: \.isWhitespace)
        guard let first = words.first else { return nil }
        let text = needsLeadingSpace && !first.isPunctuation ? " " + words : String(words)
        guard text.hasPrefix(typed), text.count > typed.count else { return nil }
        defer { typed = text }
        return String(text.dropFirst(typed.count))
    }
}
