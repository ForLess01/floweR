import Common
import Foundation
import TOMLDecoder

enum ConfigOptionValue: Equatable {
    case bool(Bool)
    case string(String)
    case stringArray([String])

    fileprivate var toml: String {
        switch self {
            case .bool(let value): String(value)
            case .string(let value): "'\(value)'"
            case .stringArray(let values): "[" + values.map(tomlQuoted).joined(separator: ", ") + "]"
        }
    }

    fileprivate var raw: NSObject {
        switch self {
            case .bool(let value): value as NSNumber
            case .string(let value): value as NSString
            case .stringArray(let values): values as NSArray
        }
    }
}

private func tomlQuoted(_ value: String) -> String {
    if !value.contains("'") && !value.contains("\n") { return "'\(value)'" }
    let escaped = value
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
        .replacingOccurrences(of: "\n", with: "\\n")
    return "\"\(escaped)\""
}

/// Changes one top-level option in the text of a config, and leaves comments, order and everything else as they are.
/// The result is parsed and compared with the original, so an unusual config is refused instead of damaged.
func setConfigOption(_ key: String, to value: ConfigOptionValue, in toml: String) -> ResOrStr<String> {
    let newline = toml.contains("\r\n") ? "\r\n" : "\n"
    var lines = toml.components(separatedBy: newline)
    let topLevelEnd = lines.firstIndex { $0.drop(while: \.isWhitespace).hasPrefix("[") } ?? lines.endIndex
    let topLevel = lines[..<topLevelEnd]

    if let index = topLevel.firstIndex(where: { isOption(key, $0) }) {
        guard let line = replacingScalar(in: lines[index], with: value.toml) else {
            return .failure("Can't change '\(key)' on line \(index + 1). Please edit the config by hand")
        }
        lines[index] = line
    } else {
        // The beginning of the file is always outside of tables
        let index = topLevel.firstIndex { isOption("config-version", $0) }.map { $0 + 1 } ?? 0
        lines.insert("\(key) = \(value.toml)", at: index)
    }
    let result = lines.joined(separator: newline)

    guard var before = parseToml(toml) else { return .failure("The config has errors. Please fix them first") }
    before[key] = value.raw
    guard let after = parseToml(result), after as NSDictionary == before as NSDictionary else {
        return .failure("Can't change '\(key)' safely. Please edit the config by hand")
    }
    return .success(result)
}

func saveConfigOption(_ key: String, to value: ConfigOptionValue, file: URL) -> ResOrStr<()> {
    // Writing atomically to a link would replace the link, and configs are often links to a dotfiles repo
    let file = file.resolvingSymlinksInPath()
    do {
        switch setConfigOption(key, to: value, in: try String(contentsOf: file, encoding: .utf8)) {
            case .success(let toml): return .success(try toml.write(to: file, atomically: true, encoding: .utf8))
            case .failure(let message): return .failure(message)
        }
    } catch {
        return .failure("Can't save the config: \(error.localizedDescription)")
    }
}

private func parseToml(_ toml: String) -> [String: Any]? {
    try? [String: Any](try TOMLTable(source: toml))
}

private func isOption(_ key: String, _ line: String) -> Bool {
    let line = line.drop(while: \.isWhitespace)
    return line.hasPrefix(key) && line.dropFirst(key.count).drop(while: \.isWhitespace).hasPrefix("=")
}

/// `line` is `key = value # comment`, where value is a boolean, string, or single-line array
private func replacingScalar(in line: String, with value: String) -> String? {
    guard let equals = line.firstIndex(of: "=") else { return nil }
    let start = line[line.index(after: equals)...].firstIndex { !$0.isWhitespace }
    guard let start else { return nil }
    let end: String.Index
    if line[start] == "'" || line[start] == "\"" {
        guard let closing = line[line.index(after: start)...].firstIndex(of: line[start]) else { return nil }
        end = line.index(after: closing)
    } else if line[start] == "[" {
        var cursor = line.index(after: start)
        var quote: Character? = nil
        var escaped = false
        var closingBracket: String.Index? = nil
        while cursor < line.endIndex {
            let ch = line[cursor]
            if let activeQuote = quote {
                if activeQuote == "\"" && escaped {
                    escaped = false
                } else if activeQuote == "\"" && ch == "\\" {
                    escaped = true
                } else if ch == activeQuote {
                    quote = nil
                }
            } else if ch == "'" || ch == "\"" {
                quote = ch
            } else if ch == "]" {
                closingBracket = cursor
                break
            }
            cursor = line.index(after: cursor)
        }
        guard let closingBracket else { return nil }
        end = line.index(after: closingBracket)
    } else {
        end = line[start...].firstIndex { !$0.isLetter } ?? line.endIndex
    }
    return line.replacingCharacters(in: start ..< end, with: value)
}

@MainActor
func editableConfigUrl() -> ResOrStr<URL> {
    switch findCustomConfigUrl() {
        case .file(let url): return .success(url)
        case .ambiguousConfigError: return .failure("There are several config files. Keep only one to change settings here")
        case .noCustomConfigExists:
            let url = FileManager.default.homeDirectoryForCurrentUser.appending(path: configDotfileName)
            do {
                try FileManager.default.copyItem(at: defaultConfigUrl, to: url)
                return .success(url)
            } catch {
                return .failure("Can't create the config: \(error.localizedDescription)")
            }
    }
}
