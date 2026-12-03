import Foundation

enum AdwareReview {
    // Report exact product names in launch labels or extension manifests for manual review.
    static func family(_ name: String) -> String? {
        let tokens = name.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
        return ["genieo", "vsearch", "installmac", "spigot"].first(where: tokens.contains)
    }

    static func scan(home: URL, exclusions: [String]) -> [String] {
        let fm = FileManager.default
        var matches: [String] = []
        let launch = [home.appendingPathComponent("Library/LaunchAgents"), URL(fileURLWithPath: "/Library/LaunchAgents"), URL(fileURLWithPath: "/Library/LaunchDaemons")]
        for root in launch {
            for file in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] where file.pathExtension == "plist" && !ScanContext.isExcluded(file.path, exclusions: exclusions) {
                guard let data = try? Data(contentsOf: file), let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                      let label = dict["Label"] as? String, let family = family(label) else { continue }
                matches.append(family + " · " + file.path)
            }
        }
        for browser in ["Google/Chrome","BraveSoftware/Brave-Browser","Microsoft Edge"] {
            let root = home.appendingPathComponent("Library/Application Support/" + browser)
            for profile in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
                let files = DirectoryWalker.files(root: profile.appendingPathComponent("Extensions"), minimumAge: nil, exclusions: exclusions, fileManager: fm)
                for file in files.urls where file.lastPathComponent == "manifest.json" {
                    guard let data = try? Data(contentsOf: file), let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          let name = dict["name"] as? String, let family = family(name) else { continue }
                    matches.append(family + " · " + file.path)
                }
            }
        }
        let profiles = home.appendingPathComponent("Library/Application Support/Firefox/Profiles")
        for profile in (try? fm.contentsOfDirectory(at: profiles, includingPropertiesForKeys: nil)) ?? [] {
            let file = profile.appendingPathComponent("extensions.json")
            guard !ScanContext.isExcluded(file.path, exclusions: exclusions), let data = try? Data(contentsOf: file),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String:Any] else { continue }
            for addon in obj["addons"] as? [[String:Any]] ?? [] {
                let name = (addon["defaultLocale"] as? [String:Any])?["name"] as? String ?? ""
                if let match = family(name + " " + (addon["id"] as? String ?? "")) { matches.append(match + " · Firefox · " + name) }
            }
        }
        for point in ["com.apple.Safari.web-extension", "com.apple.Safari.extension"] {
            let registered = CommandResult.run("/usr/bin/pluginkit", ["-m","-A","-D","-v","-p",point])
            for line in registered.text.components(separatedBy: .newlines) {
                if registered.status == 0, let match = family(line) { matches.append(match + " · Safari · " + line) }
            }
        }
        return matches.sorted()
    }
}
