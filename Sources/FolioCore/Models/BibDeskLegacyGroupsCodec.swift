import Foundation

/// Parses BibDesk's legacy `@comment{BibDesk Static Groups{...}}` and
/// `@comment{BibDesk Smart Groups{...}}` XML plist blocks embedded in `.bib` files.
/// Original `@comment` strings remain preserved in `trailingComments` for lossless roundtrip.
public enum BibDeskLegacyGroupsCodec {
    public static func parseLegacyGroups(from comments: [String]) -> (staticGroups: [SidecarManifest.StaticGroupRecord], smartGroups: [SmartGroup]) {
        var staticGroups: [SidecarManifest.StaticGroupRecord] = []
        var smartGroups: [SmartGroup] = []

        for comment in comments {
            if let plistData = extractXMLPlist(from: comment, marker: "BibDesk Static Groups"),
               let array = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [[String: Any]] {
                for entry in array {
                    guard let name = entry["group name"] as? String, !name.isEmpty else { continue }
                    let keysRaw = (entry["keys"] as? String) ?? ""
                    let keys = keysRaw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    staticGroups.append(SidecarManifest.StaticGroupRecord(name: name, citeKeys: keys))
                }
            }
            if let plistData = extractXMLPlist(from: comment, marker: "BibDesk Smart Groups"),
               let array = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [[String: Any]] {
                for entry in array {
                    guard let name = entry["group name"] as? String, !name.isEmpty else { continue }
                    let conjunction = (entry["conjunction"] as? Int) ?? 0
                    let mode: SmartGroup.MatchMode = conjunction == 1 ? .any : .all
                    let rawConds = (entry["conditions"] as? [[String: Any]]) ?? []
                    let conds: [SmartGroupCondition] = rawConds.compactMap { c in
                        guard let key = c["key"] as? String else { return nil }
                        let val = (c["value"] as? String) ?? ""
                        let cmp = (c["comparison"] as? Int) ?? 2
                        let op: SmartGroupCondition.Operator
                        switch cmp {
                        case 0: op = .equals
                        case 1: op = .doesNotContain
                        case 2: op = .contains
                        case 3: op = .doesNotContain
                        case 4: op = .greaterThanOrEqual
                        case 5: op = .lessThanOrEqual
                        default: op = .contains
                        }
                        return SmartGroupCondition(field: key, op: op, value: val)
                    }
                    if !conds.isEmpty {
                        smartGroups.append(SmartGroup(name: name, matchMode: mode, conditions: conds))
                    }
                }
            }
        }
        return (staticGroups, smartGroups)
    }

    private static func extractXMLPlist(from comment: String, marker: String) -> Data? {
        guard comment.localizedCaseInsensitiveContains(marker) else { return nil }
        guard let xmlStart = comment.range(of: "<?xml"),
              let xmlEnd = comment.range(of: "</plist>") else { return nil }
        let slice = comment[xmlStart.lowerBound..<xmlEnd.upperBound]
        return Data(slice.utf8)
    }
}
