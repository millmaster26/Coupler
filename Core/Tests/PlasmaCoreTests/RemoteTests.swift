#if os(macOS)
import Foundation
import Testing
@testable import PlasmaCore

/// A real sshd that only this Mac can reach, for as long as the test runs.
/// A locked key stands in for NERSC's prompt: ssh asks for both in the same way.
struct FakeCluster {
    let dir: URL
    var remote: Remote
    let server = Process()
    let port: UInt16
    static let secret = "it's a \\ \"test\" $PASS 123456"

    init(iris: String, badHost: Bool = false) async throws {
        dir = URL(filePath: "/tmp/pc-\(UUID().uuidString.prefix(8))")
        let fm = FileManager.default
        try fm.createDirectory(at: dir.appending(path: "bin"), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        port = try Self.freePort()
        let key = dir.appending(path: "Password + OTP").path, d = dir.path
        for a in [["-f", "\(d)/host", "-N", ""], ["-f", "\(d)/other", "-N", ""], ["-f", key, "-N", Self.secret]] {
            _ = await Remote.launch("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519"] + a)
        }
        try fm.copyItem(atPath: key + ".pub", toPath: "\(d)/authorized")
        try "#!/bin/sh\ncat <<'X'\n\(iris)\nX\n".write(toFile: "\(d)/bin/iris", atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: "\(d)/bin/iris")
        for n in ["sbatch", "srun", "squeue", "sacct", "scancel"] { try fm.copyItem(atPath: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "slurm.sh").path, toPath: "\(d)/bin/\(n)"); try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: "\(d)/bin/\(n)") }
        try fm.createDirectory(atPath: "\(d)/home/bin", withIntermediateDirectories: true); try fm.createDirectory(atPath: "\(d)/scratch", withIntermediateDirectories: true)
        try? fm.createSymbolicLink(atPath: "\(d)/home/bin/osiris-1D.e", withDestinationPath: osiris.path)
        try """
        ListenAddress 127.0.0.1:\(port)
        HostKey \(d)/host
        AuthorizedKeysFile \(d)/authorized
        StrictModes no
        UsePAM no
        PidFile none
        SetEnv PATH=\(d)/bin:/usr/bin:/bin HOME=\(d)/home SCRATCH=\(d)/scratch PLASMA_SLURM=\(d)/slurm
        """.write(toFile: "\(d)/sshd", atomically: true, encoding: .utf8)
        try """
        Host cluster.test
          HostName 127.0.0.1
          HostKeyAlias cluster.test
          Port \(port)
          User \(NSUserName())
          IdentityFile "\(key)"
          IdentitiesOnly yes
          IdentityAgent none
          ForwardAgent yes
        """.write(toFile: "\(d)/config", atomically: true, encoding: .utf8)
        let pub = try String(contentsOfFile: "\(d)/\(badHost ? "other" : "host").pub", encoding: .utf8).split(separator: " ").prefix(2).joined(separator: " ")
        remote = Remote(host: "cluster.test", hostKey: pub, folder: dir.appending(path: "c"), config: "\(d)/config")
        server.executableURL = URL(filePath: "/usr/sbin/sshd"); server.arguments = ["-D", "-f", "\(d)/sshd", "-E", "\(d)/log"]
        server.standardInput = FileHandle.nullDevice; server.standardOutput = FileHandle.nullDevice; server.standardError = FileHandle.nullDevice
        try server.run()
        try await Task.sleep(for: .milliseconds(300))
    }
    static func freePort() throws -> UInt16 {
        let fd = socket(AF_INET, SOCK_STREAM, 0); defer { close(fd) }
        var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_addr.s_addr = inet_addr("127.0.0.1")
        var n = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { q in _ = bind(fd, q, n); _ = getsockname(fd, q, &n) } }
        return UInt16(bigEndian: a.sin_port)
    }
    /// Runs the checks and always stops the server afterwards.
    static func with(iris: String = irisExample, badHost: Bool = false, _ body: (FakeCluster) async throws -> Void) async throws {
        let c = try await FakeCluster(iris: iris, badHost: badHost)
        do { try await body(c) } catch { await c.remove(); throw error }
        await c.remove()
    }
    func remove() async { await remote.disconnect(); await server.stop(); try? FileManager.default.removeItem(at: dir) }
}

let irisExample = """
Project      Used(user)    Allocated(user)        Used    Allocated
---------  ------------  -----------------  ----------  -----------
m3503               0.0          1000000.0     12726.1    1000000.0
nstaff          21690.5          4000000.0  26397725.1   80000000.0
"""

@Test(.timeLimit(.minutes(1))) func irisTable() throws {
    let a = try #require(Allocation.parse("Welcome to a login node\n\n" + irisExample))
    #expect(a.map(\.project) == ["m3503", "nstaff"])
    #expect(a[0].left == 987273.9 && a[0].myLeft == 1000000 && a[0].usable == 987273.9)
    let bad = try #require(Allocation.parse("""
    Project      Used(user)    Allocated(user)       Used    Allocated
    ---------  ------------  -----------------  ---------  -----------
    m0001***      750000.0          50000.0     750000.0    50000.0
    *   = user share of project Negative
    **  = project balance negative
    *** = user and project balance negative
    """))
    #expect(bad == [Allocation(project: "m0001", myUsed: 750000, myLimit: 50000, used: 750000, limit: 50000)])
    #expect(bad[0].usable == -700000)
    #expect(Allocation.parse("bash: iris: command not found") == nil)
    #expect(Allocation.parse(irisExample.components(separatedBy: "\n").prefix(2).joined(separator: "\n")) == [])
}

@Test(.timeLimit(.minutes(1))) func signInRunSignOut() async throws {
    try await FakeCluster.with { c in
        #expect(await c.remote.configuredUser() == NSUserName())
        #expect(await !c.remote.isConnected())
        try await c.remote.connect(user: NSUserName(), secret: FakeCluster.secret)
        #expect(await c.remote.isConnected())
        let remote = c.remote
        let all = try await withThrowingTaskGroup(of: String.self) { g in
            for _ in 0..<4 { g.addTask { try await remote.run(Allocation.command) } }
            return try await g.reduce(into: [String]()) { $0.append($1) }
        }
        #expect(all.count == 4 && all.allSatisfy { Allocation.parse($0)?.count == 2 })
        // The agent must not be forwarded, even though the SSH config asks for it.
        #expect(try await remote.run("echo \"agent=$SSH_AUTH_SOCK\"") == "agent=\n")
        // The secret must not be left in any file.
        let left = await Remote.launch("/usr/bin/grep", ["-rlF", "123456", remote.folder.path])
        #expect(left.out.isEmpty)
        await remote.disconnect()
        #expect(await !remote.isConnected())
        await #expect(throws: Remote.Failure(message: "The connection to Perlmutter closed. Sign in again.")) { try await remote.run("true") }
    }
}

@Test(.timeLimit(.minutes(1))) func wrongPassword() async throws {
    try await FakeCluster.with { c in
        let e = await #expect(throws: Remote.Failure.self) { try await c.remote.connect(user: NSUserName(), secret: "wrong") }
        #expect(e?.message.hasPrefix("NERSC did not accept") == true)
        #expect(await !c.remote.isConnected())
        // A second try with the right one works.
        try await c.remote.connect(user: NSUserName(), secret: FakeCluster.secret)
        #expect(await c.remote.isConnected())
    }
}

@Test(.timeLimit(.minutes(1))) func impostorGetsNothing() async throws {
    try await FakeCluster.with(badHost: true) { c in
        let e = await #expect(throws: Remote.Failure.self) { try await c.remote.connect(user: NSUserName(), secret: FakeCluster.secret) }
        #expect(e?.message.contains("identity does not match") == true)
    }
}

@Test(.timeLimit(.minutes(1))) func signInInputs() async {
    #expect(Remote.isUser("elvis") && Remote.isUser("a_b-9"))
    #expect(!Remote.isUser("-oProxyCommand=x") && !Remote.isUser("a b") && !Remote.isUser(""))
    let end = Remote.expiry("        Valid: from 2026-10-14T20:43:00 to 2026-10-15T20:44:42")
    #expect(end.map { Calendar.current.dateComponents([.day, .hour, .minute], from: $0) } == DateComponents(day: 15, hour: 20, minute: 44))
}
#endif
