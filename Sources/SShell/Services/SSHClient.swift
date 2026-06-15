import Darwin
import Foundation

struct SSHExecutionResult: Hashable {
    var command: String
    var output: String
    var errorOutput: String
    var exitCode: Int32
    var latencyMilliseconds: Int

    var succeeded: Bool {
        exitCode == 0
    }

    var combinedOutput: String {
        [output, errorOutput]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}

struct LocalCommandResult: Hashable {
    var command: String
    var output: String
    var errorOutput: String
    var exitCode: Int32
    var latencyMilliseconds: Int

    var combinedOutput: String {
        [output, errorOutput]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}

enum SSHClientError: LocalizedError {
    case launchFailed(String)
    case commandFailed(SSHExecutionResult)

    var errorDescription: String? {
        switch self {
        case .launchFailed(let message):
            return "Unable to launch OpenSSH: \(message)"
        case .commandFailed(let result):
            return result.combinedOutput.isEmpty ? "SSH exited with code \(result.exitCode)." : result.combinedOutput
        }
    }
}

private final class PTYSSHCommandState: @unchecked Sendable {
    private let lock = NSLock()
    private var output = ""
    private var didSendPassword = false
    private var didResume = false

    func append(_ text: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        output += text
        guard !didSendPassword,
              text.lowercased().contains("password:")
        else { return false }
        didSendPassword = true
        return true
    }

    func finish() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard !didResume else { return nil }
        didResume = true
        return output
    }
}

struct SystemSSHClient {
    func commandString(for server: ServerProfile) -> String {
        "ssh -p \(server.port) \(server.username)@\(server.host)"
    }

    func networkDiagnostics(for server: ServerProfile) async -> [LocalCommandResult] {
        var results: [LocalCommandResult] = []
        if let route = try? await runLocalCommand(
            executablePath: "/sbin/route",
            arguments: ["-n", "get", server.host]
        ) {
            results.append(route)
            if let interfaceName = Self.interfaceName(fromRouteOutput: route.combinedOutput),
               let interface = try? await runLocalCommand(
                executablePath: "/sbin/ifconfig",
                arguments: [interfaceName]
               ) {
                results.append(interface)
            }
        }
        if let arp = try? await runLocalCommand(
            executablePath: "/usr/sbin/arp",
            arguments: ["-n", server.host]
        ) {
            results.append(arp)
        }
        if let ping = try? await runLocalCommand(
            executablePath: "/sbin/ping",
            arguments: ["-c", "2", "-W", "1000", server.host]
        ) {
            results.append(ping)
        }
        if let port = try? await runLocalCommand(
            executablePath: "/usr/bin/nc",
            arguments: ["-vz", "-G", "3", server.host, String(server.port)]
        ) {
            results.append(port)
        }
        return results
    }

    func testConnection(to server: ServerProfile) async throws -> SSHExecutionResult {
        let remoteCommand = """
        printf 'SShell connected to %s\\n' "$(hostname)"; uname -a; uptime
        """
        let result = try await runSSH(server: server, remoteCommand: remoteCommand)
        guard result.succeeded else {
            throw SSHClientError.commandFailed(result)
        }
        return result
    }

    func runCommand(_ command: String, on server: ServerProfile) async throws -> SSHExecutionResult {
        try await runSSH(server: server, remoteCommand: command)
    }

    func runCommand(_ command: String, on server: ServerProfile, password: String?) async throws -> SSHExecutionResult {
        guard server.authMethod == .password,
              let password,
              !password.isEmpty
        else {
            return try await runCommand(command, on: server)
        }
        return try await runSSH(server: server, remoteCommand: command, password: password)
    }

    func runTerminalCommand(_ command: String, on server: ServerProfile, password: String?) async throws -> SSHExecutionResult {
        try await runPTYSSH(
            server: server,
            remoteCommand: Self.interactiveShellRemoteCommand(command),
            password: password
        )
    }

    private func runSSH(server: ServerProfile, remoteCommand: String, password: String? = nil) async throws -> SSHExecutionResult {
        var arguments = [
            "-o", "ConnectTimeout=6",
            "-o", "LogLevel=ERROR",
        ]

        if let password, !password.isEmpty, server.authMethod == .password {
            arguments.append(contentsOf: [
                "-o", "NumberOfPasswordPrompts=1",
                "-o", "PreferredAuthentications=password,keyboard-interactive",
            ])
        } else {
            arguments.append(contentsOf: [
                "-o", "BatchMode=yes",
                "-o", "NumberOfPasswordPrompts=0",
            ])
        }

        arguments.append(contentsOf: [
            "-p", String(server.port),
            "\(server.username)@\(server.host)",
            remoteCommand
        ])
        let command = "/usr/bin/ssh " + arguments.map(Self.shellEscaped).joined(separator: " ")
        let startedAt = Date()
        let askPassScriptURL: URL?

        do {
            askPassScriptURL = try Self.createAskPassScriptIfNeeded(password: password, server: server)
        } catch {
            throw SSHClientError.launchFailed(error.localizedDescription)
        }

        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            let standardOutput = Pipe()
            let standardError = Pipe()
            let standardInput = Pipe()

            process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
            process.arguments = arguments
            process.standardInput = standardInput
            process.standardOutput = standardOutput
            process.standardError = standardError
            process.environment = Self.sshProcessEnvironment(askPassScriptURL: askPassScriptURL)

            process.terminationHandler = { process in
                let outputData = standardOutput.fileHandleForReading.readDataToEndOfFile()
                let errorData = standardError.fileHandleForReading.readDataToEndOfFile()
                let rawOutput = String(data: outputData, encoding: .utf8) ?? ""
                let rawErrorOutput = String(data: errorData, encoding: .utf8) ?? ""
                let output = Self.removingBenignConnectionClosedLines(rawOutput)
                let errorOutput = Self.removingBenignConnectionClosedLines(rawErrorOutput)
                let latency = max(1, Int(Date().timeIntervalSince(startedAt) * 1000))

                Self.removeAskPassScript(askPassScriptURL)
                continuation.resume(returning: SSHExecutionResult(
                    command: command,
                    output: output,
                    errorOutput: errorOutput,
                    exitCode: process.terminationStatus,
                    latencyMilliseconds: latency
                ))
            }

            do {
                try process.run()
                standardInput.fileHandleForWriting.closeFile()
            } catch {
                Self.removeAskPassScript(askPassScriptURL)
                continuation.resume(throwing: SSHClientError.launchFailed(error.localizedDescription))
            }
        }
    }

    private func runLocalCommand(executablePath: String, arguments: [String]) async throws -> LocalCommandResult {
        let command = ([executablePath] + arguments).map(Self.shellEscaped).joined(separator: " ")
        let startedAt = Date()

        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            let standardOutput = Pipe()
            let standardError = Pipe()

            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = arguments
            process.standardOutput = standardOutput
            process.standardError = standardError

            process.terminationHandler = { process in
                let outputData = standardOutput.fileHandleForReading.readDataToEndOfFile()
                let errorData = standardError.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: outputData, encoding: .utf8) ?? ""
                let errorOutput = String(data: errorData, encoding: .utf8) ?? ""
                let latency = max(1, Int(Date().timeIntervalSince(startedAt) * 1000))

                continuation.resume(returning: LocalCommandResult(
                    command: command,
                    output: output,
                    errorOutput: errorOutput,
                    exitCode: process.terminationStatus,
                    latencyMilliseconds: latency
                ))
            }

            do {
                try process.run()
            } catch {
                continuation.resume(throwing: SSHClientError.launchFailed(error.localizedDescription))
            }
        }
    }

    private func runPTYSSH(server: ServerProfile, remoteCommand: String, password: String?) async throws -> SSHExecutionResult {
        var master = Int32(-1)
        var slave = Int32(-1)
        var windowSize = winsize(ws_row: 36, ws_col: 140, ws_xpixel: 0, ws_ypixel: 0)

        guard openpty(&master, &slave, nil, nil, &windowSize) == 0 else {
            throw SSHClientError.launchFailed(String(cString: strerror(errno)))
        }

        let masterHandle = FileHandle(fileDescriptor: master, closeOnDealloc: true)
        let slaveHandle = FileHandle(fileDescriptor: slave, closeOnDealloc: true)
        let process = Process()
        var arguments = [
            "-tt",
            "-o", "ConnectTimeout=6",
            "-o", "LogLevel=ERROR",
        ]
        if let password, !password.isEmpty {
            arguments.append(contentsOf: ["-o", "NumberOfPasswordPrompts=1"])
        } else {
            arguments.append(contentsOf: [
                "-o", "BatchMode=yes",
                "-o", "NumberOfPasswordPrompts=0",
            ])
        }
        arguments.append(contentsOf: [
            "-p", String(server.port),
            "\(server.username)@\(server.host)",
            remoteCommand
        ])
        let command = "/usr/bin/ssh " + arguments.map(Self.shellEscaped).joined(separator: " ")
        let startedAt = Date()

        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process.arguments = arguments
        process.standardInput = slaveHandle
        process.standardOutput = slaveHandle
        process.standardError = slaveHandle
        process.environment = Self.sshProcessEnvironment(askPassScriptURL: nil)

        return try await withCheckedThrowingContinuation { continuation in
            let state = PTYSSHCommandState()

            @Sendable func appendOutput(_ text: String) {
                if let password,
                   !password.isEmpty,
                   state.append(text),
                   let data = (password + "\n").data(using: .utf8) {
                    masterHandle.write(data)
                }
            }

            masterHandle.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty,
                      let text = String(data: data, encoding: .utf8)
                else { return }
                appendOutput(Self.cleanedTerminalOutput(text))
            }

            process.terminationHandler = { process in
                masterHandle.readabilityHandler = nil
                let remainingData = masterHandle.availableData
                if !remainingData.isEmpty,
                   let remainingText = String(data: remainingData, encoding: .utf8) {
                    appendOutput(Self.cleanedTerminalOutput(remainingText))
                }
                guard let finalOutput = state.finish() else { return }
                let cleanedOutput = Self.removingBenignConnectionClosedLines(finalOutput)

                masterHandle.closeFile()
                continuation.resume(returning: SSHExecutionResult(
                    command: command,
                    output: cleanedOutput,
                    errorOutput: "",
                    exitCode: process.terminationStatus,
                    latencyMilliseconds: max(1, Int(Date().timeIntervalSince(startedAt) * 1000))
                ))
            }

            do {
                try process.run()
                slaveHandle.closeFile()
            } catch {
                masterHandle.readabilityHandler = nil
                masterHandle.closeFile()
                slaveHandle.closeFile()
                continuation.resume(throwing: SSHClientError.launchFailed(error.localizedDescription))
            }
        }
    }

    private static func shellEscaped(_ value: String) -> String {
        if value.range(of: #"^[A-Za-z0-9_./:@=%+-]+$"#, options: .regularExpression) != nil {
            return value
        }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func interactiveShellRemoteCommand(_ command: String) -> String {
        let escapedCommand = shellEscaped(command)
        return """
        SSHELL_COMMAND=\(escapedCommand)
        if [ -z "${TERM:-}" ] || [ "${TERM:-}" = "unknown" ] || [ "${TERM:-}" = "dumb" ]; then
          export TERM=xterm-256color
        fi
        if [ -z "${COLORTERM:-}" ]; then
          export COLORTERM=truecolor
        fi
        if [ -n "${SHELL:-}" ] && [ -x "${SHELL:-}" ]; then
          exec "$SHELL" -ic "$SSHELL_COMMAND"
        fi
        if command -v bash >/dev/null 2>&1; then
          exec bash -ic "$SSHELL_COMMAND"
        fi
        if command -v zsh >/dev/null 2>&1; then
          exec zsh -ic "$SSHELL_COMMAND"
        fi
        exec sh -c "$SSHELL_COMMAND"
        """
    }

    private static func sshProcessEnvironment(askPassScriptURL: URL?) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = environment["COLORTERM"] ?? "truecolor"
        if environment["LANG"] == nil {
            environment["LANG"] = "en_US.UTF-8"
        }
        if let askPassScriptURL {
            environment["SSH_ASKPASS"] = askPassScriptURL.path
            environment["SSH_ASKPASS_REQUIRE"] = "force"
            environment["DISPLAY"] = environment["DISPLAY"] ?? "SShell"
        }
        return environment
    }

    private static func createAskPassScriptIfNeeded(password: String?, server: ServerProfile) throws -> URL? {
        guard server.authMethod == .password,
              let password,
              !password.isEmpty
        else { return nil }

        let directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let url = directory.appendingPathComponent("sshell-ssh-askpass-\(UUID().uuidString).sh")
        let script = """
        #!/bin/sh
        printf '%s\\n' \(shellEscaped(password))
        """
        try script.write(to: url, atomically: true, encoding: .utf8)
        chmod(url.path, S_IRUSR | S_IWUSR | S_IXUSR)
        return url
    }

    private static func removeAskPassScript(_ url: URL?) {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private static func cleanedTerminalOutput(_ output: String) -> String {
        output
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(
                of: #"\u{001B}\[[0-9;?]*[ -/]*[@-~]"#,
                with: "",
                options: .regularExpression
            )
    }

    private static func removingBenignConnectionClosedLines(_ output: String) -> String {
        output
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
            .filter { line in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if trimmed.range(of: #"^connection to .+ closed\.$"#, options: .regularExpression) != nil {
                    return false
                }
                if trimmed.range(of: #"^connection closed by .+$"#, options: .regularExpression) != nil {
                    return false
                }
                return true
            }
            .joined(separator: "\n")
    }

    private static func interfaceName(fromRouteOutput output: String) -> String? {
        output
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { $0.hasPrefix("interface:") }
            .flatMap { line in
                line.split(separator: ":", maxSplits: 1).last?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
    }
}
