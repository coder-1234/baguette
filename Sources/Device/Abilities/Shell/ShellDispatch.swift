import Foundation

/// Intercepts `shell` wire lines on the stream socket and `POST …/shell`,
/// the way `PasteDispatch` takes `paste`:
/// `{"type":"shell","id":"…","cmd":["am","start",…]}` — or `cmd` as one
/// line — runs on the device's `Shell` and answers one `shell_result`
/// frame echoing `id`, so a caller can match answers to commands.
public enum ShellDispatch {
    public enum Outcome: Equatable {
        case notShell
        case ran(ShellOutput, id: String?)
        case refused(String, id: String?)
        case failed(String, id: String?)

        public var resultFrame: String? {
            switch self {
            case .notShell: return nil
            case let .ran(output, id):
                return #"{"type":"shell_result",\#(Self.idField(id))"ok":true,"status":\#(output.status),"output":"\#(ShellOutput.escape(output.output))","truncated":\#(output.truncated)}"#
            case let .refused(error, id), let .failed(error, id):
                return #"{"type":"shell_result",\#(Self.idField(id))"ok":false,"error":"\#(ShellOutput.escape(error))"}"#
            }
        }

        private static func idField(_ id: String?) -> String {
            id.map { #""id":"\#(ShellOutput.escape($0))","# } ?? ""
        }
    }

    public static func isShell(_ line: String) -> Bool {
        guard let data = line.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return false }
        return (dict["type"] as? String) == "shell"
    }

    public static func dispatch(line: String, shell: any Shell) async -> Outcome {
        guard let data = line.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (dict["type"] as? String) == "shell"
        else { return .notShell }
        let id = (dict["id"] as? String) ?? (dict["id"] as? NSNumber).map { $0.stringValue }
        let rules = shell.rules
        let words: [String]
        if let list = dict["cmd"] as? [String] {
            words = list
        } else if let text = dict["cmd"] as? String {
            words = rules == .android ? [text] : text.split(whereSeparator: \.isWhitespace).map(String.init)
        } else {
            words = []
        }
        var command: ShellCommand
        do {
            command = try ShellCommand(words, on: rules)
            // adb joins its words with spaces for the device's shell, so a
            // list's words are quoted to reach the device whole.
            if rules == .android, dict["cmd"] is [String] {
                command = try ShellCommand([words.map(Self.quoted).joined(separator: " ")], on: rules)
            }
        } catch {
            return .refused(String(describing: error), id: id)
        }
        do { return .ran(try await shell.run(command), id: id) } catch {
            return .failed(String(describing: error), id: id)
        }
    }

    private static func quoted(_ word: String) -> String {
        "'" + word.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }
}
