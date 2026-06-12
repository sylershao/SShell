import Darwin
import Foundation

final class PTYSSHSession {
    private let server: ServerProfile
    private let password: String?
    private var process: Process?
    private var masterHandle: FileHandle?
    private var masterFileDescriptor = Int32(-1)
    private var didSendPassword = false
    private let outputLock = NSLock()
    private var outputBuffer = ""

    var onOutputData: ((Data) -> Void)?
    var onOutput: ((String) -> Void)?
    var onExit: ((Int32, String) -> Void)?

    var isRunning: Bool {
        process?.isRunning == true
    }

    init(server: ServerProfile, password: String? = nil) {
        self.server = server
        self.password = password
    }

    func start() throws {
        var master = Int32(-1)
        var slave = Int32(-1)
        var windowSize = winsize(ws_row: 36, ws_col: 120, ws_xpixel: 0, ws_ypixel: 0)

        guard openpty(&master, &slave, nil, nil, &windowSize) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        let masterHandle = FileHandle(fileDescriptor: master, closeOnDealloc: true)
        let slaveHandle = FileHandle(fileDescriptor: slave, closeOnDealloc: true)
        let process = Process()

        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process.arguments = [
            "-tt",
            "-o", "LogLevel=ERROR",
            "-p", String(server.port),
            "\(server.username)@\(server.host)"
        ]
        process.standardInput = slaveHandle
        process.standardOutput = slaveHandle
        process.standardError = slaveHandle
        process.environment = Self.sshProcessEnvironment()

        masterHandle.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            guard let self else { return }
            let output = String(decoding: data, as: UTF8.self)
            let cleanedOutput = Self.cleanedTerminalOutput(output)
            self.recordOutput(cleanedOutput)
            if self.shouldSendPassword(for: cleanedOutput),
               let passwordData = (self.password ?? "").data(using: .utf8) {
                masterHandle.write(passwordData)
                masterHandle.write(Data([0x0A]))
            }
            self.onOutputData?(data)
            self.onOutput?(cleanedOutput)
        }

        process.terminationHandler = { [weak self] process in
            masterHandle.readabilityHandler = nil
            self?.onExit?(process.terminationStatus, self?.terminalOutputSnapshot() ?? "")
        }

        do {
            try process.run()
            slaveHandle.closeFile()
            self.masterHandle = masterHandle
            self.masterFileDescriptor = master
            self.process = process
        } catch {
            masterHandle.readabilityHandler = nil
            masterHandle.closeFile()
            slaveHandle.closeFile()
            throw error
        }
    }

    func send(_ text: String) {
        guard let data = text.data(using: .utf8) else { return }
        send(data)
    }

    func send(_ data: Data) {
        guard !data.isEmpty else { return }
        masterHandle?.write(data)
    }

    func send(_ bytes: ArraySlice<UInt8>) {
        send(Data(bytes))
    }

    func resize(columns: Int, rows: Int) {
        guard masterFileDescriptor >= 0 else { return }
        var windowSize = winsize(
            ws_row: UInt16(max(1, min(rows, Int(UInt16.max)))),
            ws_col: UInt16(max(1, min(columns, Int(UInt16.max)))),
            ws_xpixel: 0,
            ws_ypixel: 0
        )
        _ = ioctl(masterFileDescriptor, TIOCSWINSZ, &windowSize)
    }

    func stop() {
        onExit = nil
        masterHandle?.readabilityHandler = nil
        process?.terminate()
        masterHandle?.closeFile()
        masterHandle = nil
        masterFileDescriptor = -1
        process = nil
    }

    private static func cleanedTerminalOutput(_ output: String) -> String {
        output
    }

    private func shouldSendPassword(for output: String) -> Bool {
        guard let password,
              !password.isEmpty,
              !didSendPassword,
              output.lowercased().contains("password:")
        else { return false }

        didSendPassword = true
        return true
    }

    private func recordOutput(_ output: String) {
        outputLock.lock()
        defer { outputLock.unlock() }
        outputBuffer += output
        if outputBuffer.count > 8_000 {
            outputBuffer = String(outputBuffer.suffix(8_000))
        }
    }

    private func terminalOutputSnapshot() -> String {
        outputLock.lock()
        defer { outputLock.unlock() }
        return outputBuffer
    }

    private static func sshProcessEnvironment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = environment["COLORTERM"] ?? "truecolor"
        if environment["LANG"] == nil {
            environment["LANG"] = "en_US.UTF-8"
        }
        return environment
    }
}
