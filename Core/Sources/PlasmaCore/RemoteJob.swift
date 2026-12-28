#if os(macOS)
import Foundation

/// A job that was sent to Perlmutter. Saved with the simulation, so it can be picked up again after a restart.
public struct RemoteJob: Codable, Sendable, Equatable {
    public var id: String
    /// Folder on Perlmutter with the deck and the output. The app never deletes it.
    public var folder: String

    public enum State: Equatable, Sendable { case waiting, running, finished(seconds: Double), failed(String), unknown }
    public struct Status: Equatable, Sendable { public var state: State; public var time: Double? }
}

/// What to ask Slurm for. Limits are from docs.nersc.gov/jobs/policy.
public struct JobRequest: Codable, Sendable, Equatable {
    public var project: String
    public var processes: Int
    public var minutes: Int
    public init(project: String, processes: Int, minutes: Int) { self.project = project; self.processes = processes; self.minutes = minutes }

    static let coresPerNode = 128
    /// Up to half a node can share it with other jobs, and is charged only for its part.
    var shared: Bool { processes <= Self.coresPerNode / 2 }
    public var nodes: Int { max(1, (processes + Self.coresPerNode - 1) / Self.coresPerNode) }
    /// The most this can take from the allocation. Jobs that end early are charged less.
    public var nodeHours: Double { (shared ? Double(processes) / Double(Self.coresPerNode) : Double(nodes)) * Double(minutes) / 60 }

    func script(program: String) -> String {
        """
        #!/bin/bash
        #SBATCH -J plasma
        #SBATCH -A \(project)
        #SBATCH -C cpu
        #SBATCH -q \(shared ? "shared" : "regular")
        #SBATCH -t \(minutes)
        \(shared ? "" : "#SBATCH -N \(nodes)\n")#SBATCH -n \(processes)
        #SBATCH -c 2
        #SBATCH -L scratch
        #SBATCH -o osiris.log
        module load cpu cray-hdf5-parallel 2>/dev/null
        # Without this, messages are lost when OSIRIS stops early.
        export GFORTRAN_UNBUFFERED_ALL=y
        srun --cpu-bind=cores \(Remote.quote(program)) os-stdin

        """
    }
}

extension Remote {
    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    /// A login shell, so that $SCRATCH, Slurm and the modules are there.
    private static func login(_ script: String) -> String { "bash -lc " + quote(script) }

    /// OSIRIS programs in the user's own folders, by number of dimensions.
    public func osirisBuilds() async throws -> [Int: String] {
        let text = try await run(Self.login("find \"$HOME\" \"${SCRATCH:-$HOME}\" -maxdepth 5 -name \"osiris*D.e\" -perm -u+x ! -type d 2>/dev/null; true"), timeout: 90)
        return Self.builds(text)
    }

    static func builds(_ list: String) -> [Int: String] {
        var out: [Int: String] = [:]
        // The plain name comes before names with a version in them.
        let paths = list.components(separatedBy: "\n").filter { $0.hasPrefix("/") }.sorted { ($0 as NSString).lastPathComponent.count < ($1 as NSString).lastPathComponent.count }
        for d in 1...3 { out[d] = paths.first { $0.hasSuffix("-\(d)D.e") } }
        return out
    }

    /// Sends the deck and starts the job.
    public func submit(_ deck: OsirisDeck, program: String, request r: JobRequest, name: String) async throws -> RemoteJob {
        guard r.project.range(of: "^[A-Za-z0-9_]+$", options: .regularExpression) != nil, name.range(of: "^[A-Za-z0-9-]+$", options: .regularExpression) != nil else { throw Failure(message: "That project name has characters NERSC does not use.") }
        let fm = FileManager.default, dir = fm.temporaryDirectory.appending(path: "plasma-job-\(UUID().uuidString)"), files = dir.appending(path: "f")
        defer { try? fm.removeItem(at: dir) }
        try fm.createDirectory(at: files, withIntermediateDirectories: true)
        try deck.prepared(processes: r.processes).write(to: files.appending(path: "os-stdin"), atomically: true, encoding: .utf8)
        try r.script(program: program).write(to: files.appending(path: "job.sh"), atomically: true, encoding: .utf8)
        let tar = try await Self.pack(files, into: dir.appending(path: "f.tar"))
        let place = "\"${SCRATCH:-$HOME}/plasma/\(name)\""
        let go = "mkdir -p \(place) && cd \(place) && tar -xf - && sbatch --parsable job.sh > jobid && cat jobid && pwd"
        do { return try Self.job(try await run(Self.login(go), input: tar, timeout: 90)) }
        catch {
            // The answer can get lost after the job was accepted. Look before saying it failed, so nobody sends it twice.
            if let text = try? await run(Self.login("cd \(place) && [ -s jobid ] && cat jobid && pwd")), let j = try? Self.job(text) { return j }
            throw error
        }
    }

    static func job(_ text: String) throws -> RemoteJob {
        let l = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard l.count >= 2, let id = l[l.count - 2].split(separator: ";").first.map(String.init), Int(id) != nil, l.last!.hasPrefix("/") else { throw Failure(message: "Perlmutter did not give the job a number.") }
        return RemoteJob(id: id, folder: l.last!)
    }

    /// NERSC asks for no more than one of these a minute.
    public func check(_ jobs: [RemoteJob]) async throws -> [String: RemoteJob.Status] {
        guard !jobs.isEmpty else { return [:] }
        let ids = jobs.map(\.id).joined(separator: ",")
        let q = """
        squeue -h -j \(ids) -o "%i|%T|0" 2>/dev/null; sacct -n -X -P -j \(ids) -o JobID,State,ElapsedRaw
        \(jobs.map { "echo; echo \"=log=\($0.id)\"; tail -c 3000 \(Self.quote($0.folder + "/osiris.log")) 2>/dev/null" }.joined(separator: "\n"))
        true
        """
        return Self.statuses(try await run(Self.login(q)), ids: jobs.map(\.id))
    }

    static func statuses(_ text: String, ids: [String]) -> [String: RemoteJob.Status] {
        let parts = text.components(separatedBy: "\n=log="), rows = parts[0].components(separatedBy: "\n")
        var out: [String: RemoteJob.Status] = [:]
        for id in ids {
            // squeue comes first, and knows best about jobs that are still going.
            let row = rows.first { $0.hasPrefix(id + "|") }?.dropFirst(id.count + 1)
            out[id] = status(row.map(String.init) ?? "", log: parts.dropFirst().first { $0.hasPrefix(id + "\n") }.map { String($0.dropFirst(id.count + 1)) } ?? "")
        }
        return out
    }

    private static func status(_ row: String, log: String) -> RemoteJob.Status {
        let time = OsirisRun.position(in: log)?.time
        let f = row.split(separator: "|").map(String.init)
        let state: RemoteJob.State
        switch f.first?.split(separator: " ").first.map(String.init) {
        case "PENDING", "CONFIGURING", "REQUEUED", "SUSPENDED": state = .waiting
        case "RUNNING", "COMPLETING": state = .running
        case "COMPLETED": state = log.contains("run completed normally") ? .finished(seconds: f.count > 1 ? Double(f[1]) ?? 0 : 0) : .failed(OsirisRun.reason(log))
        case "TIMEOUT": state = .failed("The job reached its time limit. Run it again with a longer one.")
        case "CANCELLED": state = .failed("The job was cancelled on Perlmutter.")
        case "OUT_OF_MEMORY": state = .failed("The job ran out of memory. Run it again with more processes.")
        case "FAILED": state = .failed(OsirisRun.reason(log))
        case "NODE_FAIL", "BOOT_FAIL", "PREEMPTED": state = .failed("Perlmutter had a problem with the node. Run it again.")
        // Slurm can take a moment to list a job that has just started or ended.
        default: state = .unknown
        }
        return .init(state: state, time: time)
    }

    public func cancel(_ job: RemoteJob) async throws { _ = try await run(Self.login("scancel \(job.id)")) }

    /// Copies the output here. Raw particle dumps stay on Perlmutter, because the app does not plot them.
    public func fetch(_ job: RemoteJob, to folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let at = "cd \(Self.quote(job.folder)) && "
        let sized = try await run(Self.login(at + "find MS HIST osiris.log -type f ! -path \"*/RAW/*\" -exec ls -ln {} + | awk \"{s+=\\$5} END {print s}\""), timeout: 90)
        let size = sized.split(separator: "\n").last.flatMap { Double($0.trimmingCharacters(in: .whitespaces)) } ?? 0
        guard size < 4e9 else { throw Failure(message: String(format: "The output is %.0f GB, which is too much to copy here. It is in %@ on Perlmutter.", size / 1e9, job.folder)) }
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let tar = folder.appending(path: "output.tar")
        defer { try? fm.removeItem(at: tar) }
        // Not a login shell, so nothing else can end up in the archive.
        _ = try await run("sh -c " + Self.quote(at + "tar -cf - --exclude RAW $(ls -d MS HIST osiris.log os-stdin 2>/dev/null)"), output: tar, timeout: 3600) { progress(min(1, Double($0) / max(1, size))) }
        let r = await Self.launch("/usr/bin/tar", ["-xf", tar.path, "-C", folder.path], timeout: 600)
        guard r.status == 0 else { throw Failure(message: "The copy from Perlmutter is not complete. Try again.") }
    }

    // MARK: Building OSIRIS there

    private static let place = "$HOME/plasma-osiris"

    /// Copies the OSIRIS source from this Mac and starts building it. Nothing in the local folder is changed.
    public func startBuild(source: URL, dimensions d: Int) async throws {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appending(path: "plasma-src-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        guard fm.fileExists(atPath: source.appending(path: "configure").path) else { throw Failure(message: "The OSIRIS source was not found next to the program on this Mac.") }
        let tar = try await Self.pack(source, into: dir.appending(path: "s.tar"), names: ["configure", "Makefile", "config", "source"], without: ["source/build", ".git", "*.o", "*.mod"])
        let script = """
        #!/bin/bash -l
        module load PrgEnv-gnu cpu cray-hdf5-parallel 2>/dev/null
        cd "\(Self.place)" || exit
        # The OSIRIS makefiles call "python", and many systems only have "python3".
        if ! command -v python > /dev/null; then mkdir -p tools; printf '#!/bin/sh\\nexec python3 "$@"\\n' > tools/python; chmod +x tools/python; export PATH="$PWD/tools:$PATH"; fi
        ./configure -d \(d) -s perlmutter && mkdir -p source/build build bin && make
        if [ ! -x bin/osiris-\(d)D.e ]; then f=$(ls bin/osiris-*\(d)D*.e 2>/dev/null | head -1); [ -n "$f" ] && cp "$f" bin/osiris-\(d)D.e; fi
        [ -x bin/osiris-\(d)D.e ] && echo PLASMA-BUILT || echo PLASMA-FAILED
        """
        let go = """
        mkdir -p "\(Self.place)" && cd "\(Self.place)" && tar -xf - && cat > config/osiris_sys.perlmutter <<"X" && cat > plasma-build.sh <<"Y" && (nohup bash -l plasma-build.sh > plasma-build.log 2>&1 < /dev/null &)
        \(Self.settings)
        X
        \(script)
        Y
        """
        _ = try await run(Self.login(go), input: tar, timeout: 300)
    }

    public enum Build: Equatable, Sendable { case running, done, failed(String) }
    public func build() async throws -> Build {
        Self.buildState(try await run(Self.login("cd \"\(Self.place)\" && tail -n 40 plasma-build.log && { [ -n \"$(find plasma-build.log -mmin -20)\" ] || echo PLASMA-FAILED; }")))
    }
    static func buildState(_ log: String) -> Build {
        if log.contains("PLASMA-BUILT") { return .done }
        guard log.contains("PLASMA-FAILED") else { return .running }
        // "make: Error 2" only repeats that something failed.
        let l = log.components(separatedBy: "\n").filter { !$0.hasPrefix("make") }
        return .failed(l.last { $0.localizedCaseInsensitiveContains("error") || $0.contains("not found") }.map { "The build stopped: \($0)" } ?? "The build stopped. The log is in ~/plasma-osiris/plasma-build.log on Perlmutter.")
    }

    /// Compiler settings for the GNU environment. `ftn` and `cc` add MPI and HDF5 themselves.
    static let settings = """
    PRECISION = DOUBLE
    F90 = ftn -cpp
    F03 = $(F90)
    cc  = cc
    CC  = cc
    FPP = gcc -C -E -x assembler-with-cpp
    DISABLE_PARANOIA = YES
    UNDERSCORE = FORTRANSINGLEUNDERSCORE
    F90FLAGS_all = -pipe -ffree-line-length-none -fno-range-check -fallow-argument-mismatch
    F90FLAGS_production = $(F90FLAGS_all) -O3
    CFLAGS_production = -O3 -std=c99
    MPI_FCOMPILEFLAGS =
    MPI_FLINKFLAGS =
    H5_FCOMPILEFLAGS =
    H5_FLINKFLAGS = -lhdf5_fortran -lhdf5 -lm
    """

    static func pack(_ folder: URL, into tar: URL, names: [String] = ["."], without: [String] = []) async throws -> URL {
        let r = await launch("/usr/bin/tar", ["--no-mac-metadata", "--no-xattrs", "-cf", tar.path, "-C", folder.path] + without.flatMap { ["--exclude", $0] } + names, timeout: 60)
        guard r.status == 0 else { throw Failure(message: "The files could not be prepared: \(r.err)") }
        return tar
    }
}
#endif
