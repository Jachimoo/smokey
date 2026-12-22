// Fails when an interface text lacks a translation, or a translation is unused or has different placeholders.
// usage: check-strings.swift <folder with .stringsdata from the build> <folder with .lproj>
import Foundation

struct StringsData: Decodable {
    struct Entry: Decodable { let key: String }
    let tables: [String: [Entry]]
}

let files = FileManager.default
let (build, support) = (URL(filePath: CommandLine.arguments[1]), URL(filePath: CommandLine.arguments[2]))
var keys = Set<String>()
for case let file as URL in files.enumerator(at: build, includingPropertiesForKeys: nil)! where file.pathExtension == "stringsdata" {
    guard file.path.contains("/smokey.build/") else { continue }
    let data = try JSONDecoder().decode(StringsData.self, from: Data(contentsOf: file))
    keys.formUnion(data.tables.values.joined().map(\.key))
}

func placeholders(_ text: String) -> [String] {
    text.matches(of: #/%(?:\d+\$)?(@|lld|lf)/#).map { String($0.1) }.sorted()
}

var problems: [String] = keys.isEmpty ? ["no interface texts found in \(build.path)"] : []
let folders = try files.contentsOfDirectory(at: support, includingPropertiesForKeys: nil)
    .filter { $0.pathExtension == "lproj" && $0.lastPathComponent != "en.lproj" }
for folder in folders {
    let language = folder.deletingPathExtension().lastPathComponent
    let file = folder.appending(path: "Localizable.strings")
    guard let strings = NSDictionary(contentsOf: file) as? [String: String] else {
        problems.append("\(language): cannot read \(file.path)")
        continue
    }
    problems += keys.subtracting(strings.keys).sorted().map { "\(language): missing “\($0)”" }
    problems += Set(strings.keys).subtracting(keys).sorted().map { "\(language): unused “\($0)”" }
    for (key, value) in strings where placeholders(key) != placeholders(value) {
        problems.append("\(language): different placeholders in “\(key)”")
    }
}
problems.forEach { print($0) }
print("\(keys.count) interface texts, \(folders.count) translations: \(problems.isEmpty ? "complete" : "\(problems.count) problems")")
exit(problems.isEmpty ? 0 : 1)
