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

    /// Run a command synchronously and return stdout. Blocks the calling
    /// thread, so call it off the main thread when the command may be slow.
    /// With a `timeout`, a command still running after that many seconds is
    /// stopped (with its child processes) and the result is "".
    static func runSync(_ executable: String, args: [String], timeout: TimeInterval? = nil) -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = args
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
        } catch {
            return ""
        }
        let reader = pipe.fileHandleForReading

        guard let timeout = timeout else {
            // Read before waiting, so a large output cannot fill the pipe and stall.
            let data = reader.readDataToEndOfFile()
            task.waitUntilExit()
            return String(data: data, encoding: .utf8) ?? ""
        }

        // Read on another thread, so this one can give up at the deadline.
        let box = DataBox()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            box.data = reader.readDataToEndOfFile()
            done.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            // A shell runs the command as its child, and the child holds the
            // pipe open, so stop the children as well as the shell.
            let pid = task.processIdentifier
            let pkill = Process()
            pkill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            pkill.arguments = ["-TERM", "-P", String(pid)]
            try? pkill.run()
            pkill.waitUntilExit()
            task.terminate()
            return ""
        }
        task.waitUntilExit()
        return String(data: box.data, encoding: .utf8) ?? ""
    }

    /// Hands the reader thread's result back to runSync. The semaphore orders
    /// the write before the read.
    private final class DataBox {
        var data = Data()
    }
}
