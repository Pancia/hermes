import Foundation

/// Executes shell commands — interactive ones in Ghostty, background ones via fish
enum ShellExecutor {
    static func execute(_ spec: CommandSpec) {
        switch spec.mode {
        case .background:
            executeBackground(spec.cmd)
        case .shell:
            executeShell(spec.cmd)
        case .interactive:
            executeInteractive(spec.cmd)
        case .panel:
            break // shown inside Hermes; HermesViewController runs it
        }
    }

    /// Run through fish and return stdout + stderr and the exit status.
    /// FORCE_COLOR asks scripts for ANSI color even though stdout is a pipe.
    static func capture(_ command: String) -> (output: String, status: Int32) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/fish")
        task.arguments = ["-c", command]
        var env = ProcessInfo.processInfo.environment
        env["FORCE_COLOR"] = "1"
        env["COLUMNS"] = "100"
        env.removeValue(forKey: "NO_COLOR")
        task.environment = env
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        do {
            try task.run()
        } catch {
            return ("could not start fish: \(error.localizedDescription)", -1)
        }
        // Read before waiting, so a large output cannot fill the pipe and stall.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return (String(decoding: data, as: UTF8.self), task.terminationStatus)
    }

    /// Run in background, discard output
    static func executeBackground(_ command: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/fish")
            task.arguments = ["-c", command]
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            try? task.run()
            task.waitUntilExit()
        }
    }

    /// Open terminal, exit when command finishes
    static func executeShell(_ command: String) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-na", "ghostty", "--args", "-e", "/opt/homebrew/bin/fish", "-c", command]
        try? task.run()
    }

    /// Open terminal, drop into interactive shell after command runs
    static func executeInteractive(_ command: String) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-na", "ghostty", "--args", "-e", "/opt/homebrew/bin/fish", "-C", command]
        try? task.run()
    }

    static func launchApp(_ name: String) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-a", name]
        try? task.run()
    }

    /// Run a command synchronously and return stdout
    static func runSync(_ executable: String, args: [String]) -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = args
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
            task.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }
}
