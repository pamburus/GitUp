import Foundation

/// Selects stable palette entries from reference names, independent of tip SHA.
@objc(GICompactBranchColors)
public final class GICompactBranchColors: NSObject {
    @objc public static func colorIndex(referenceNames: [String], fallbackSHA: String, paletteSize: UInt) -> UInt {
        precondition(paletteSize > 0)
        let name = referenceNames.sorted { ($0 as NSString).compare($1) == .orderedAscending }.first ?? fallbackSHA
        var hash: UInt = 0
        // NSString's original loop hashes UTF-16 code units with unsigned wraparound.
        for unit in name.utf16 {
            hash = hash &* 33 &+ UInt(unit)
        }
        return hash % paletteSize
    }
}
