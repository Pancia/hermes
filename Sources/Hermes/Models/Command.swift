import Foundation

/// How to execute a command
enum ExecutionMode {
    case background    // run silently, discard output
    case shell         // open terminal, exit when done
    case interactive   // open terminal, drop into shell after
    case panel         // run, and show the output inside Hermes
    case pick          // choose rows from a list, then run with them on stdin
    case form          // edit fields, then run with the changes on stdin
}

struct CommandSpec {
    let cmd: String
    let mode: ExecutionMode
    let loadCmd: String?  // .pick: prints the rows, "value" or "value<tab>detail"
                          // .form: prints a FormSpec as JSON

    init(_ cmd: String, mode: ExecutionMode = .background, loadCmd: String? = nil) {
        self.cmd = cmd
        self.mode = mode
        self.loadCmd = loadCmd
    }
}

/// A command whose output a submenu shows under its buttons:
/// "_panel": "cmd", and "_refresh": seconds to rerun it while it is on screen.
struct LivePanel {
    let cmd: String
    let refresh: TimeInterval?  // nil: only on entry and after a button's command
}

/// How to resolve a dynamic title
struct DynamicTitle {
    let shell: String  // "fish", "bash", etc.
    let cmd: String
}

/// Represents a command entry in the menu tree.
/// JSON format: key -> [title, command] for actions, key -> {_desc, ...} for submenus
///
/// Title can be a string or object:  "calendar"  or  {"shell:fish": "some-cmd"}
/// Command can be a string or object:
///   "echo hi"                    — background (default)
///   {"shell": "vim foo"}         — terminal, exits when done
///   {"interactive": "agenda 24"} — terminal, drops into interactive shell after
///   {"panel": "mem-by-app"}      — output shown inside Hermes (R reruns it)
///   {"pick": "list", "run": "x"} — choose from list's lines; x gets them on stdin
///   {"form": "load", "run": "x"} — edit the fields load prints; x gets the changes
enum CommandEntry {
    case action(title: String, command: CommandSpec, dynamicTitle: DynamicTitle? = nil)
    case submenu(desc: String, items: [String: CommandEntry], stayOpen: Bool = false, live: LivePanel? = nil)

    var isSubmenu: Bool {
        if case .submenu = self { return true }
        return false
    }

    var title: String {
        switch self {
        case .action(let title, _, _): return title
        case .submenu(let desc, _, _, _): return desc
        }
    }
}

/// Flattened command for search
struct FlatCommand {
    let key: String
    let label: String
    let command: CommandSpec
    let path: [String]
    let keyPath: [String]
}
