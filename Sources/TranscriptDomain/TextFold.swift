import Foundation

public enum TextFold {
    public static func fold(_ text: String, dropPunctuation: Bool = false) -> String {
        let folded = text.precomposedStringWithCompatibilityMapping.lowercased()
        let dropped = dropPunctuation
            ? CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols)
            : CharacterSet.whitespacesAndNewlines
        return String(String.UnicodeScalarView(folded.unicodeScalars.filter { !dropped.contains($0) }))
    }
}
