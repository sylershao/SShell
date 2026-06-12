import Darwin
import Foundation

struct SCPTransferRequest {
    var direction: FileTransferDirection
    var server: ServerProfile
    var sourcePath: String
    var destinationPath: String
    var isDirectory: Bool
}

struct SCPTransferUpdate {
    var progress: Double?
    var speedText: String?
    var etaText: String?
}

private enum SCPTransferMode {
    case sftp
    case legacySCP
}

enum SCPTransferError: LocalizedError {
    case launchFailed(String)
    case commandFailed(command: String, output: String, exitCode: Int32)

    var errorDescription: String? {
        switch self {
        case .launchFailed(let message):
            return "Unable to launch file transfer: \(message)"
        case .commandFailed(_, let output, let exitCode):
            let trimmedOutput = output.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmedOutput.isEmpty ? "file transfer exited with code \(exitCode)." : trimmedOutput
        }
    }
}

private final class SCPTransferOutputState: @unchecked Sendable {
    private let lock = NSLock()
    private var output = ""
    private var didSendPassword = false
    private var didSendCommand = false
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

    func shouldSendSFTPCommand() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !didSendCommand,
              output.contains("sftp>")
        else { return false }
        didSendCommand = true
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

struct SystemSCPTransferClient {
    func transfer(
        _ request: SCPTransferRequest,
        password: String?,
        onProcessStarted: @escaping (Process) -> Void,
        onProgress: @escaping (SCPTransferUpdate) -> Void
    ) async throws {
        do {
            try await runSFTPTransfer(
                request,
                password: password,
                onProcessStarted: onProcessStarted,
                onProgress: onProgress
            )
        } catch let error as SCPTransferError {
            guard Self.shouldRetryWithLegacySCP(error) else { throw error }
            onProgress(SCPTransferUpdate(progress: nil, speedText: "--", etaText: "Retrying scp"))
            try await runTransfer(
                request,
                password: password,
                mode: .legacySCP,
                onProcessStarted: onProcessStarted,
                onProgress: onProgress
            )
        }
    }

    private func runSFTPTransfer(
        _ request: SCPTransferRequest,
        password: String?,
        onProcessStarted: @escaping (Process) -> Void,
        onProgress: @escaping (SCPTransferUpdate) -> Void
    ) async throws {
        var master = Int32(-1)
        var slave = Int32(-1)
        var windowSize = winsize(ws_row: 24, ws_col: 160, ws_xpixel: 0, ws_ypixel: 0)

        guard openpty(&master, &slave, nil, nil, &windowSize) == 0 else {
            throw SCPTransferError.launchFailed(String(cString: strerror(errno)))
        }

        let masterHandle = FileHandle(fileDescriptor: master, closeOnDealloc: true)
        let slaveHandle = FileHandle(fileDescriptor: slave, closeOnDealloc: true)
        let process = Process()
        let arguments = Self.sftpArguments(for: request, password: password)
        let command = "/usr/bin/sftp " + arguments.map(Self.shellEscaped).joined(separator: " ")
        let sftpCommand = Self.sftpCommand(for: request)

        process.executableURL = URL(fileURLWithPath: "/usr/bin/sftp")
        process.arguments = arguments
        process.standardInput = slaveHandle
        process.standardOutput = slaveHandle
        process.standardError = slaveHandle
        process.environment = Self.transferEnvironment(askPassScriptURL: nil)

        return try await withCheckedThrowingContinuation { continuation in
            let state = SCPTransferOutputState()

            @Sendable func appendOutput(_ text: String) {
                let shouldSendPassword = state.append(text)
                if let password,
                   !password.isEmpty,
                   shouldSendPassword,
                   let data = (password + "\n").data(using: .utf8) {
                    masterHandle.write(data)
                    return
                }

                if state.shouldSendSFTPCommand(),
                   let data = (sftpCommand + "\nbye\n").data(using: .utf8) {
                    masterHandle.write(data)
                }

                if let update = Self.progressUpdate(from: text) {
                    onProgress(update)
                }
            }

            masterHandle.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                appendOutput(String(decoding: data, as: UTF8.self))
            }

            process.terminationHandler = { process in
                masterHandle.readabilityHandler = nil
                let remainingData = masterHandle.availableData
                if !remainingData.isEmpty {
                    appendOutput(String(decoding: remainingData, as: UTF8.self))
                }
                guard let output = state.finish() else { return }
                masterHandle.closeFile()

                if process.terminationStatus == 0 {
                    continuation.resume(returning: ())
                } else {
                    continuation.resume(throwing: SCPTransferError.commandFailed(
                        command: command + "\nSFTP command: " + sftpCommand,
                        output: Self.cleanedTransferOutput(output),
                        exitCode: process.terminationStatus
                    ))
                }
            }

            do {
                onProcessStarted(process)
                try process.run()
                slaveHandle.closeFile()
            } catch {
                masterHandle.readabilityHandler = nil
                masterHandle.closeFile()
                slaveHandle.closeFile()
                continuation.resume(throwing: SCPTransferError.launchFailed(error.localizedDescription))
            }
        }
    }

    private func runTransfer(
        _ request: SCPTransferRequest,
        password: String?,
        mode: SCPTransferMode,
        onProcessStarted: @escaping (Process) -> Void,
        onProgress: @escaping (SCPTransferUpdate) -> Void
    ) async throws {
        let process = Process()
        let arguments = Self.arguments(for: request, password: password, mode: mode)
        let command = "/usr/bin/scp " + arguments.map(Self.shellEscaped).joined(separator: " ")
        let standardOutput = Pipe()
        let standardError = Pipe()
        let standardInput = Pipe()
        let askPassScriptURL: URL?

        process.executableURL = URL(fileURLWithPath: "/usr/bin/scp")
        process.arguments = arguments
        process.standardInput = standardInput
        process.standardOutput = standardOutput
        process.standardError = standardError

        do {
            askPassScriptURL = try Self.createAskPassScriptIfNeeded(password: password, server: request.server)
        } catch {
            throw SCPTransferError.launchFailed(error.localizedDescription)
        }
        process.environment = Self.transferEnvironment(askPassScriptURL: askPassScriptURL)

        return try await withCheckedThrowingContinuation { continuation in
            let state = SCPTransferOutputState()

            @Sendable func appendOutput(_ text: String) {
                _ = state.append(text)
                if let update = Self.progressUpdate(from: text) {
                    onProgress(update)
                }
            }

            standardOutput.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                appendOutput(String(decoding: data, as: UTF8.self))
            }

            standardError.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                appendOutput(String(decoding: data, as: UTF8.self))
            }

            process.terminationHandler = { process in
                standardOutput.fileHandleForReading.readabilityHandler = nil
                standardError.fileHandleForReading.readabilityHandler = nil
                let remainingOutput = standardOutput.fileHandleForReading.readDataToEndOfFile()
                let remainingError = standardError.fileHandleForReading.readDataToEndOfFile()
                if !remainingOutput.isEmpty {
                    appendOutput(String(decoding: remainingOutput, as: UTF8.self))
                }
                if !remainingError.isEmpty {
                    appendOutput(String(decoding: remainingError, as: UTF8.self))
                }
                guard let output = state.finish() else { return }
                Self.removeAskPassScript(askPassScriptURL)

                if process.terminationStatus == 0 {
                    continuation.resume(returning: ())
                } else {
                    continuation.resume(throwing: SCPTransferError.commandFailed(
                        command: command,
                        output: Self.cleanedTransferOutput(output),
                        exitCode: process.terminationStatus
                    ))
                }
            }

            do {
                onProcessStarted(process)
                try process.run()
                standardInput.fileHandleForWriting.closeFile()
            } catch {
                standardOutput.fileHandleForReading.readabilityHandler = nil
                standardError.fileHandleForReading.readabilityHandler = nil
                Self.removeAskPassScript(askPassScriptURL)
                continuation.resume(throwing: SCPTransferError.launchFailed(error.localizedDescription))
            }
        }
    }

    private static func sftpArguments(for request: SCPTransferRequest, password: String?) -> [String] {
        var arguments = [
            "-P", String(request.server.port),
            "-o", "ConnectTimeout=10",
            "-o", "LogLevel=ERROR"
        ]

        if password == nil || password?.isEmpty == true || request.server.authMethod != .password {
            arguments.append(contentsOf: [
                "-o", "BatchMode=yes",
                "-o", "NumberOfPasswordPrompts=0"
            ])
        } else {
            arguments.append(contentsOf: ["-o", "NumberOfPasswordPrompts=1"])
        }

        arguments.append("\(request.server.username)@\(request.server.host)")
        return arguments
    }

    private static func sftpCommand(for request: SCPTransferRequest) -> String {
        let options: String
        if request.isDirectory {
            options = "-pr"
        } else {
            options = "-p"
        }

        switch request.direction {
        case .upload:
            return "put \(options) \(doubleQuotedSFTPPath(request.sourcePath)) \(doubleQuotedSFTPPath(request.destinationPath))"
        case .download:
            return "get \(options) \(doubleQuotedSFTPPath(request.sourcePath)) \(doubleQuotedSFTPPath(request.destinationPath))"
        }
    }

    private static func doubleQuotedSFTPPath(_ path: String) -> String {
        "\"" + path
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n") + "\""
    }

    private static func arguments(for request: SCPTransferRequest, password: String?, mode: SCPTransferMode) -> [String] {
        var arguments = [
            "-p",
            "-P", String(request.server.port),
            "-o", "ConnectTimeout=10",
            "-o", "LogLevel=ERROR"
        ]

        if mode == .legacySCP {
            arguments.append("-O")
        }

        if let password, !password.isEmpty, request.server.authMethod == .password {
            arguments.append(contentsOf: ["-o", "NumberOfPasswordPrompts=1"])
        } else {
            arguments.append(contentsOf: [
                "-o", "BatchMode=yes",
                "-o", "NumberOfPasswordPrompts=0"
            ])
        }

        if request.isDirectory {
            arguments.append("-r")
        }

        switch request.direction {
        case .upload:
            arguments.append(request.sourcePath)
            arguments.append(remoteTarget(server: request.server, path: request.destinationPath, mode: mode))
        case .download:
            arguments.append(remoteTarget(server: request.server, path: request.sourcePath, mode: mode))
            arguments.append(request.destinationPath)
        }

        return arguments
    }

    private static func remoteTarget(server: ServerProfile, path: String, mode: SCPTransferMode) -> String {
        let host = server.host.contains(":") ? "[\(server.host)]" : server.host
        switch mode {
        case .sftp:
            return "\(server.username)@\(host):\(path)"
        case .legacySCP:
            return "\(server.username)@\(host):\(singleQuotedRemotePath(path))"
        }
    }

    private static func singleQuotedRemotePath(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func transferEnvironment(askPassScriptURL: URL?) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = "xterm-256color"
        environment["LANG"] = environment["LANG"] ?? "en_US.UTF-8"
        environment["LC_ALL"] = environment["LC_ALL"] ?? "en_US.UTF-8"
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
        let url = directory.appendingPathComponent("sshell-askpass-\(UUID().uuidString).sh")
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

    private static func shouldRetryWithLegacySCP(_ error: SCPTransferError) -> Bool {
        guard case .commandFailed(_, let output, let exitCode) = error else { return false }
        let trimmedOutput = output.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowercasedOutput = output.lowercased()
        return (exitCode == 1 && trimmedOutput.isEmpty) ||
            lowercasedOutput.contains("connection closed") ||
            lowercasedOutput.contains("subsystem request failed") ||
            lowercasedOutput.contains("sftp") ||
            lowercasedOutput.contains("couldn't initialise connection")
    }

    private static func progressUpdate(from output: String) -> SCPTransferUpdate? {
        let normalizedOutput = output.replacingOccurrences(of: "\r", with: "\n")
        let pattern = #"(\d{1,3})%\s+\S+\s+(\S+/s)\s+(\S+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(normalizedOutput.startIndex..<normalizedOutput.endIndex, in: normalizedOutput)
        guard let match = regex.matches(in: normalizedOutput, range: range).last,
              match.numberOfRanges >= 4,
              let percentRange = Range(match.range(at: 1), in: normalizedOutput),
              let speedRange = Range(match.range(at: 2), in: normalizedOutput),
              let etaRange = Range(match.range(at: 3), in: normalizedOutput),
              let percent = Double(normalizedOutput[percentRange])
        else {
            return nil
        }

        return SCPTransferUpdate(
            progress: min(max(percent / 100, 0), 1),
            speedText: String(normalizedOutput[speedRange]),
            etaText: String(normalizedOutput[etaRange])
        )
    }

    private static func cleanedTransferOutput(_ output: String) -> String {
        output
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
            .map { line in
                line.replacingOccurrences(
                    of: #"\u{001B}\[[0-9;?]*[ -/]*[@-~]"#,
                    with: "",
                    options: .regularExpression
                )
            }
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n")
    }

    private static func shellEscaped(_ value: String) -> String {
        if value.range(of: #"^[A-Za-z0-9_./:@=%+-]+$"#, options: .regularExpression) != nil {
            return value
        }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
