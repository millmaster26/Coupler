#if os(macOS)
import Foundation

/// A supercomputer reached with the Mac's own ssh. One sign-in opens one connection, and every command shares it.
public struct Remote: Sendable {
    public var host: String
    /// Where the connection's socket lives. Socket paths are limited to about 100 characters, so this is short.
    public var folder: URL
    /// The server's published identity. The password is never sent to a server that does not match it.
    var hostKey: String?
    /// Replaces ~/.ssh/config. Only for tests.
    public var config: String?

    public init(host: String, hostKey: String?, folder: URL, config: String? = nil) {
        self.host = host; self.hostKey = hostKey; self.folder = folder; self.config = config
    }

    /// The key matches SHA256:Db9s2Fa4J3qx7An5oIMgUqUAdK7UWJGTPGoIKD44+Gs, published at docs.nersc.gov/connect.
    public static let perlmutter = Remote(host: "perlmutter.nersc.gov", hostKey: "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAACAQDRDn86LRaU3Hl9E+OTwHtyLhLRvjNCF3e/LAuRu/Ms06FNsXTK1iIb3QMnWjzzFd4CwQwrKYZy9umHIJOyCW/SbEI4GRPrr7NJpVOvkGKVBqSo5aYY3LhqCqKgsX7lbnhwAyvYvHoy9qd/XyzjUMwvUYf1G0dmkIN4AGauEUysn2ixgfhi6+sODsLI9fNrZftnTpYecw2NPP7cn8Dwknh0Fw3450FaXZpUryghdsZp7VvtGwVjQYy5C2PFj8GKqoPh5pIrq4R63hx0OmQOQlRp8cSLtElx1vNzbTRMh43Te3/SJQ66h3sG8AgsPejJgPYEVKJhLpC8CQFj3mQFygcBcp5jOfNnEH2PWZ2Xmzi1p3qrtj01ZML6tIZX9GSdIPif0N2/Zi7+h2wsC+/d4gWdHwX0wQ+o3gYVCKl1Ipf3HJbQ+ZkJ+SecV81nWmu0sGP5nrKALYrQjSwsoO1yFxNhzFk0+XztFoSrMVsfLGG0n4ahTc/yJdB9/VL2/TcujiH+u64cDE9HhOw/JrHtUr13KC/0giaSc9qbjjdhKaXTDcdz4v9NCCqa6jb9R9+MDuufCJy/hOvvYqg99iCGAS+fKPvxJQ3byXOmzZ/dNVw0iz9jQdyTMISmn5BW23YQBtu9RbA8uvzhlV5vsTjtjadbVrWx4VEFgDLtBy8E0kACWw==",
                                          folder: FileManager.default.temporaryDirectory.appending(path: "plasma-ssh"))

    public struct Failure: Error, Equatable { public var message: String }

    // MARK: Before signing in. None of this uses the network.

    /// The user name ssh would use, from the SSH config.
    public func configuredUser() async -> String? {
        await setting("user").first
    }

    /// Whether a key certificate from sshproxy is still valid. NERSC's last 24 hours.
    public func hasValidKey(now: Date = .now) async -> Bool {
        for path in await setting("identityfile") {
            let cert = (path as NSString).expandingTildeInPath + "-cert.pub"
            guard FileManager.default.fileExists(atPath: cert) else { continue }
            let r = await Self.launch("/usr/bin/ssh-keygen", ["-L", "-f", cert])
            if let end = Self.expiry(r.out), end > now { return true }
        }
        return false
    }

    /// Reads "Valid: from 2026-10-14T20:43:00 to 2026-10-15T20:44:42", in local time.
    static func expiry(_ text: String) -> Date? {
        guard let line = text.components(separatedBy: "\n").first(where: { $0.contains("Valid:") }) else { return nil }
        if line.contains("forever") { return .distantFuture }
        guard let end = line.components(separatedBy: " to ").last?.trimmingCharacters(in: .whitespaces) else { return nil }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f.date(from: end)
    }

    private func setting(_ key: String) async -> [String] {
        let r = await Self.launch("/usr/bin/ssh", base + ["-G", host])
        return r.out.components(separatedBy: "\n").filter { $0.hasPrefix(key + " ") }.map { String($0.dropFirst(key.count + 1)) }
    }

    // MARK: The connection

    public func isConnected() async -> Bool {
        guard FileManager.default.fileExists(atPath: socket) else { return false }
        return await Self.launch("/usr/bin/ssh", base + ["-S", socket, "-O", "check", host], timeout: 5).status == 0
    }

    /// Opens the shared connection. With no secret, only a key is tried.
    /// The secret goes from memory to ssh through a pipe. It is never in a file, an argument or the environment.
    public func connect(user: String, secret: String?) async throws {
        guard Self.isUser(user) else { throw Failure(message: "That user name has characters NERSC does not use.") }
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        if await isConnected() { await disconnect() }
        try? fm.removeItem(atPath: socket)

        var args = base + ["-f", "-N", "-M", "-S", socket, "-l", user,
                           "-o", "ControlPersist=8h", "-o", "ServerAliveInterval=60", "-o", "ConnectTimeout=20", "-o", "ConnectionAttempts=1",
                           "-o", "StrictHostKeyChecking=yes", "-o", "NumberOfPasswordPrompts=1",
                           // The app needs none of these, whatever the SSH config says.
                           "-o", "ForwardAgent=no", "-o", "ForwardX11=no", "-o", "ClearAllForwardings=yes", "-o", "PermitLocalCommand=no"]
        if let hostKey {
            let known = folder.appending(path: "known_hosts")
            try "\(host) \(hostKey)\n".write(to: known, atomically: true, encoding: .utf8)
            args += ["-o", "UserKnownHostsFile=~/.ssh/known_hosts \"\(known.path)\""]
        }
        var env = ["SSH_ASKPASS_REQUIRE": "never"]
        if secret == nil {
            args += ["-o", "BatchMode=yes"]
        } else {
            args += ["-o", "PreferredAuthentications=publickey,keyboard-interactive"]
            let helper = folder.appending(path: "askpass")
            try Self.askpass.write(to: helper, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
            env = ["SSH_ASKPASS": helper.path, "SSH_ASKPASS_REQUIRE": "force"]
        }
        let r = await Self.launch("/usr/bin/ssh", args + [host], input: secret.map { $0 + "\n" }, environment: env, timeout: 60)
        if Task.isCancelled { await disconnect(); throw CancellationError() }
        guard r.status == 0 else { throw Failure(message: Self.reason(r.err, timedOut: r.timedOut, usedKey: secret == nil)) }
    }

    public func disconnect() async {
        _ = await Self.launch("/usr/bin/ssh", base + ["-S", socket, "-O", "exit", host], timeout: 5)
    }

    /// Runs a command over the open connection. It never opens a new one.
    public func run(_ command: String, input: URL? = nil, output: URL? = nil, timeout: Double = 45, received: (@Sendable (UInt64) -> Void)? = nil) async throws -> String {
        let r = await Self.launch("/usr/bin/ssh", base + ["-S", socket, "-o", "ControlMaster=no", "-o", "BatchMode=yes", "-o", "ProxyCommand=/usr/bin/false", host, command], inputFile: input, outputFile: output, timeout: timeout, received: received)
        if Task.isCancelled { throw CancellationError() }
        if r.status == 0 { return r.out }
        if r.timedOut { throw Failure(message: "Perlmutter took too long to answer.") }
        if r.status == 255 { throw Failure(message: "The connection to Perlmutter closed. Sign in again.") }
        let last = r.err.components(separatedBy: "\n").last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        throw Failure(message: last ?? "The command failed on Perlmutter.")
    }

    var socket: String { folder.appending(path: "s").path }
    private var base: [String] { config.map { ["-F", $0] } ?? [] }

    static func isUser(_ s: String) -> Bool {
        s.range(of: "^[A-Za-z_][A-Za-z0-9_.-]{0,31}$", options: .regularExpression) != nil
    }

    /// Answers only NERSC's own prompt, once, with the line waiting on standard input.
    static let askpass = """
    #!/bin/sh
    case "$1" in
      *"Password + OTP"*|*"Password+OTP"*) IFS= read -r line && printf '%s\\n' "$line" ;;
      *) echo "unexpected prompt: $1" >&2; exit 1 ;;
    esac

    """

    static func reason(_ err: String, timedOut: Bool, usedKey: Bool) -> String {
        if err.contains("Host key verification failed") || err.contains("IDENTIFICATION HAS CHANGED") {
            return "This server's identity does not match the one saved for Perlmutter. Your password was not sent."
        }
        if timedOut || ["Could not resolve", "timed out", "unreachable", "Connection refused", "No route to host", "Network is down"].contains(where: err.contains) {
            return "Perlmutter could not be reached. Check your internet connection, or whether NERSC is down for maintenance."
        }
        let lines = err.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if let p = lines.first(where: { $0.hasPrefix("unexpected prompt:") }) { return "NERSC asked something this app cannot answer: \(p.dropFirst(18).trimmingCharacters(in: .whitespaces))" }
        if err.contains("Permission denied") || err.contains("Too many authentication failures") {
            return usedKey ? "Your NERSC key was not accepted." : "NERSC did not accept that password and code. Wait for a new code before you try again."
        }
        return lines.last ?? "ssh could not connect."
    }

    // MARK: Running programs

    struct Result: Sendable { var status: Int32 = -1; var out = ""; var err = ""; var timedOut = false }

    /// Output goes to files, because the connection keeps running in the background and would hold a pipe open.
    static func launch(_ path: String, _ args: [String], input: String? = nil, inputFile: URL? = nil, outputFile: URL? = nil, environment: [String: String] = [:], timeout: Double = 15, received: (@Sendable (UInt64) -> Void)? = nil) async -> Result {
        var r = Result()
        let fm = FileManager.default, dir = fm.temporaryDirectory.appending(path: "plasma-cmd-\(UUID().uuidString)")
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil else { return r }
        defer { try? fm.removeItem(at: dir) }
        let o = outputFile ?? dir.appending(path: "out"), e = dir.appending(path: "err")
        fm.createFile(atPath: o.path, contents: nil); fm.createFile(atPath: e.path, contents: nil)
        guard let fo = try? FileHandle(forWritingTo: o), let fe = try? FileHandle(forWritingTo: e) else { return r }
        let p = Process()
        p.executableURL = URL(filePath: path); p.arguments = args
        p.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        p.standardOutput = fo; p.standardError = fe
        if let input {
            // Written before the program starts, so it cannot fail if the program exits early.
            let pipe = Pipe()
            try? pipe.fileHandleForWriting.write(contentsOf: Data(input.utf8))
            try? pipe.fileHandleForWriting.close()
            p.standardInput = pipe
        } else if let inputFile, let f = try? FileHandle(forReadingFrom: inputFile) { p.standardInput = f
        } else { p.standardInput = FileHandle.nullDevice }
        do { try p.run() } catch { r.err = error.localizedDescription; return r }
        let end = Date.now.addingTimeInterval(timeout)
        var told = Date.now
        while p.isRunning {
            if let received, Date.now.timeIntervalSince(told) > 0.2 { told = .now; received(((try? fm.attributesOfItem(atPath: o.path)[.size]) as? UInt64) ?? 0) }
            if Date.now > end || Task.isCancelled { r.timedOut = !Task.isCancelled; await p.stop(); break }
            try? await Task.sleep(for: .milliseconds(20))
        }
        try? fo.close(); try? fe.close()
        r.status = p.terminationStatus
        if outputFile == nil { r.out = (try? String(contentsOf: o, encoding: .utf8)) ?? "" }; r.err = (try? String(contentsOf: e, encoding: .utf8)) ?? ""
        return r
    }
}

extension Process {
    /// Ends the program and waits for it. `waitUntilExit` can wait forever when the program ends at the same moment.
    func stop() async {
        terminate()
        let limit = Date.now.addingTimeInterval(2)
        while isRunning {
            if Date.now > limit { kill(processIdentifier, SIGKILL) }
            // Not Task.sleep, which returns at once in a cancelled task.
            await withCheckedContinuation { c in DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) { c.resume() } }
        }
    }
}
#endif
