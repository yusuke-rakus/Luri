import Foundation

protocol CodexTransport: Sendable {
    var directory: URL { get }
    var lines: AsyncStream<Data> { get }
    func enqueue(_ data: Data)
    func stop()
}

/// A separate Codex home keeps user configuration, plugins and workspace files out of the session.
/// Only the existing login file is linked, read-only. No credential contents pass through LURI.
struct CodexProcess: CodexTransport {
    static let version = "0.180.0"
    let directory: URL
    let process: Process
    private let input: FileHandle
    private let writer = DispatchQueue(label: "LURI.Codex.stdin")
    private let ended = DispatchSemaphore(value: 0)
    let lines: AsyncStream<Data>

    static func restricted(_ executable: URL, directory: URL, login: URL, arguments: [String]) -> Process {
        let task = Process()
        let canonical = realpath(directory.path, nil)
        defer { free(canonical) }
        let workPath = canonical.map { String(cString: $0) } ?? directory.path
        task.currentDirectoryURL = directory
        task.environment = ["HOME": NSHomeDirectory(), "CODEX_HOME": directory.path,
                            "TMPDIR": directory.path, "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"]
        task.executableURL = URL(filePath: "/usr/bin/sandbox-exec")
        let policy = """
        (version 1)
        (allow default)
        (deny file-read* file-write* process-exec)
        (import "dyld-support.sb")
        (allow file-read-metadata)
        (allow file-read* (subpath "/System/Library") (literal "/") (subpath "/private/preboot/Cryptexes")
          (subpath "/private/var/db/dyld") (subpath "/usr/lib") (subpath "/usr/share")
          (subpath "/private/etc") (subpath "/Library/Apple") (literal "/dev/urandom")
          (literal "/dev/random") (literal (param "SERVER")) (literal (param "LOGIN")))
        (allow file-read* file-write* (subpath (param "WORK")) (literal "/dev/null"))
        (allow process-exec (literal (param "SERVER")))
        """
        task.arguments = ["-D", "SERVER=\(executable.path)", "-D", "WORK=\(workPath)",
                          "-D", "LOGIN=\(login.path)", "-p", policy, executable.path] + arguments
        task.standardError = FileHandle.nullDevice
        return task
    }

    init(bundleURL: URL = Bundle.main.bundleURL) throws {
        let fm = FileManager.default
        let executable = bundleURL.resolvingSymlinksInPath().appending(path: "Contents/MacOS/codex-app-server")
        guard executable.resolvingSymlinksInPath().path == executable.path,
              (try? executable.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              fm.isExecutableFile(atPath: executable.path) else { throw AssistantFailure.version }
        let login = fm.homeDirectoryForCurrentUser.appending(path: ".codex/auth.json")
        guard fm.isReadableFile(atPath: login.path),
              login.resolvingSymlinksInPath() == login else { throw AssistantFailure.login }
        let work = fm.temporaryDirectory.resolvingSymlinksInPath().appending(path: "LURI-\(UUID())")
        try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            try fm.createSymbolicLink(at: work.appending(path: "auth.json"), withDestinationURL: login)
            let child = Self.restricted(executable, directory: work, login: login,
                                        arguments: ["--listen", "stdio://", "--forced-login-method", "chatgpt"])
            let stdin = Pipe(), stdout = Pipe()
            child.standardInput = stdin
            child.standardOutput = stdout
            child.terminationHandler = { [ended] _ in ended.signal() }
            try child.run()
            directory = work
            process = child
            input = stdin.fileHandleForWriting
            // Never let a closed child pipe terminate the editor.
            _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
            let output = stdout.fileHandleForReading
            lines = AsyncStream { continuation in
                DispatchQueue.global(qos: .utility).async {
                    defer { continuation.finish() }
                    var buffer = Data()
                    var bytes = [UInt8](repeating: 0, count: 65536)
                    while true {
                        let count = Darwin.read(output.fileDescriptor, &bytes, 65536)
                        if count < 0 && errno == EINTR { continue }
                        guard count > 0 else { break }
                        buffer.append(contentsOf: bytes.prefix(count))
                        while let newline = buffer.firstIndex(of: 10) {
                            continuation.yield(Data(buffer[..<newline]))
                            buffer.removeSubrange(...newline)
                        }
                        if buffer.count > 8_388_608 { break }
                    }
                }
            }
        } catch {
            try? fm.removeItem(at: work)
            throw AssistantFailure.isolation
        }
    }

    // Keep large image writes off the client actor so the deadline can still stop a stalled child.
    func enqueue(_ data: Data) {
        writer.async { [input, process] in
            do { try input.write(contentsOf: data) }
            catch { if process.isRunning { process.terminate() } }
        }
    }

    func stop() {
        writer.async { [input] in try? input.close() }
        if ended.wait(timeout: .now() + 0.4) == .timedOut, process.isRunning {
            process.terminate()
            if ended.wait(timeout: .now() + 1) == .timedOut, process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
            }
        }
        try? FileManager.default.removeItem(at: directory)
    }
}
