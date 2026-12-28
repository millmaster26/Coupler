#if os(macOS)
import Foundation
import Testing
@testable import PlasmaCore

@Test func jobScriptFollowsTheRules() {
    let small = JobRequest(project: "m1", processes: 16, minutes: 30), big = JobRequest(project: "m1", processes: 448, minutes: 600)
    #expect(small.nodeHours == 0.0625 && big.nodes == 4 && big.nodeHours == 40)
    let a = small.script(program: "/x y/o.e"), b = big.script(program: "/o.e")
    #expect(a.contains("-q shared\n") && !a.contains("-N ") && a.contains("srun --cpu-bind=cores '/x y/o.e' os-stdin"))
    #expect(b.contains("-q regular\n") && b.contains("#SBATCH -N 4\n#SBATCH -n 448\n"))
}

@Test func slurmStates() {
    func s(_ row: String, _ log: String = "") -> RemoteJob.State { Remote.statuses("7|\(row)\n\n=log=7\n\(log)", ids: ["7"])["7"]!.state }
    #expect(s("PENDING|0") == .waiting && s("COMPLETED|61", " Osiris run completed normally\n") == .finished(seconds: 61))
    for r in ["COMPLETED|61", "TIMEOUT|5", "CANCELLED by 5|5", "OUT_OF_MEMORY|1", "FAILED|1"] {
        if case .failed(let why) = s(r) { #expect(!why.isEmpty) } else { Issue.record("\(r)") }
    }
    // Two jobs, a greeting, and one job that Slurm does not list yet.
    let r = Remote.statuses("welcome\n12|RUNNING|0\n1|COMPLETED|3\n12|RUNNING|8\n\n=log=1\nrun completed normally\n\n=log=12\n n = 25, t = 0.5\n", ids: ["1", "12", "2"])
    #expect(r["1"]?.state == .finished(seconds: 3) && r["12"] == .init(state: .running, time: 0.5) && r["2"]?.state == .unknown)
    #expect(throws: Remote.Failure.self) { try Remote.job("Submitted\n") }
}

private func small() -> OsirisDeck { OsirisDeck(.waterJet).setting("Time.tmax.0", 60) }

@Test(.enabled(if: haveOsiris), .timeLimit(.minutes(1))) func jobRunsAndComesBack() async throws {
    try await FakeCluster.with { c in
        try await c.remote.connect(user: NSUserName(), secret: FakeCluster.secret)
        let builds = try await c.remote.osirisBuilds()
        #expect(builds.keys.sorted() == [1])
        var bad = JobRequest(project: "bad", processes: 1, minutes: 5)
        await #expect(throws: Remote.Failure.self) { _ = try await c.remote.submit(small(), program: builds[1]!, request: bad, name: "refused") }
        bad.project = "m1; rm"
        await #expect(throws: Remote.Failure.self) { _ = try await c.remote.submit(small(), program: builds[1]!, request: bad, name: "refused") }

        let job = try await c.remote.submit(small(), program: builds[1]!, request: .init(project: "m3503", processes: 1, minutes: 5), name: "run-1")
        #expect(job.folder.hasSuffix("/plasma/run-1"))
        var seen: [RemoteJob.State] = []
        for _ in 0..<120 {
            let s = try await c.remote.check([job])[job.id]?.state
            if let s, seen.last != s { seen.append(s) }
            if case .finished = s { break }; if case .failed = s { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        #expect(seen.contains(.running))
        guard case .finished? = seen.last else { Issue.record("\(seen)"); return }
        let here = c.dir.appending(path: "back it's")
        try await c.remote.fetch(job, to: here) { _ in }
        let r = await OsirisRun.load(here, deck: small())
        let first = r.frames.first?.profiles["Electron density"]?.y.max() ?? 0
        #expect(abs(first - 59.16) / 59.16 < 0.02 && r.frames.count > 4 && r.plots.first?.name == "Electron density")
        #expect(!FileManager.default.fileExists(atPath: here.appending(path: "output.tar").path))
    }
}

@Test(.enabled(if: haveOsiris), .timeLimit(.minutes(1))) func jobCanBeCancelled() async throws {
    try await FakeCluster.with { c in
        try await c.remote.connect(user: NSUserName(), secret: FakeCluster.secret)
        let job = try await c.remote.submit(OsirisDeck(.waterJet), program: osiris.path, request: .init(project: "m3503", processes: 1, minutes: 5), name: "run-2")
        try await Task.sleep(for: .seconds(2))
        try await c.remote.cancel(job)
        let s = try await c.remote.check([job])[job.id]?.state
        #expect(s == .failed("The job was cancelled on Perlmutter."))
    }
}
#endif

#if os(macOS)
/// Compiles the whole of OSIRIS, so it only runs when asked: PLASMA_BUILD=1 swift test --filter buildsOsiris
@Test(.enabled(if: ProcessInfo.processInfo.environment["PLASMA_BUILD"] != nil)) func buildsOsirisThere() async throws {
    try await FakeCluster.with { c in
        // Perlmutter's compiler commands, made from the ones on this Mac.
        let h5 = "/opt/homebrew/opt/hdf5-mpi", path = "PATH=/opt/homebrew/bin:$PATH"
        for (n, real) in [("ftn", "mpif90 -I\(h5)/include -L\(h5)/lib"), ("cc", "mpicc"), ("gcc", "/opt/homebrew/opt/gcc/bin/gcc-16")] {
            let f = c.dir.appending(path: "bin/\(n)").path
            try "#!/bin/bash\n\(path) exec \(real) \"$@\"\n".write(toFile: f, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: f)
        }
        // macOS login shells put its own compilers first.
        try "PATH=\(c.dir.path)/bin:$PATH\n".write(to: c.dir.appending(path: "home/.bash_profile"), atomically: true, encoding: .utf8)
        try FileManager.default.removeItem(at: c.dir.appending(path: "home/bin/osiris-1D.e"))
        try await c.remote.connect(user: NSUserName(), secret: FakeCluster.secret)
        #expect(try await c.remote.osirisBuilds().isEmpty)
        try await c.remote.startBuild(source: osiris.deletingLastPathComponent().deletingLastPathComponent(), dimensions: 1)
        var state = try await c.remote.build()
        #expect(state == .running)
        while state == .running { try await Task.sleep(for: .seconds(3)); state = try await c.remote.build() }
        print("build:", state, (try? String(contentsOf: c.dir.appending(path: "home/plasma-osiris/plasma-build.log"), encoding: .utf8).suffix(700)) ?? "")
        #expect(state == .done)
        let p = try await c.remote.osirisBuilds()[1]
        #expect(p?.hasSuffix("/plasma-osiris/bin/osiris-1D.e") == true)
    }
}
#endif
