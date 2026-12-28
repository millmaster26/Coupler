#if os(macOS)
import Foundation

/// Gets outside codes from their own sites and compiles them on this Mac.
/// Everything goes into ~/plasma-codes. Programs are found in its bin folder, and only after a test run.
public enum CodeSetup {
    public enum Stage: String, Sendable { case source = "SOURCE", compile = "COMPILE", test = "TEST" }
    public struct Failure: Error { public var message: String }

    /// Homebrew packages each code needs.
    public static let needs: [String: [String]] = [
        "OSIRIS": ["gcc", "open-mpi", "hdf5-mpi"], "EPOCH": ["gcc", "open-mpi"], "WarpX": ["cmake"], "Smilei": ["gcc", "open-mpi", "hdf5-mpi", "numpy"],
        "Athena++": [], "PLUTO": [], "Castro": ["make", "python3"],
    ]
    /// Codes whose owners approve each user first, so the app cannot download them.
    public static let approval: [String: URL] = ["FLASH": URL(string: "https://flash.rochester.edu/site/flashcode/coderequest/")!]

    public static let place = FileManager.default.homeDirectoryForCurrentUser.appending(path: "plasma-codes")
    public static func log(_ code: String) -> URL { place.appending(path: "\(code).log") }

    /// Homebrew's folder. Nil without Homebrew.
    public static var brew: String? { ["/opt/homebrew", "/usr/local"].first { FileManager.default.isExecutableFile(atPath: $0 + "/bin/brew") } }
    public static func missing(for code: String) -> [String] {
        (needs[code] ?? []).filter { p in brew.map { !FileManager.default.fileExists(atPath: "\($0)/opt/\(p)") } ?? true }
    }

    /// Runs Homebrew. Only called after the person has pressed Install.
    public static func install(_ packages: [String]) async throws {
        guard let brew else { throw Failure(message: "Homebrew is not on this Mac. Get it from brew.sh, then try again.") }
        let log = place.appending(path: "homebrew.log")
        guard try await run(brew + "/bin/brew", ["install"] + packages, ["PATH": "\(brew)/bin:/usr/bin:/bin:/usr/sbin:/sbin", "NONINTERACTIVE": "1"], log, { _ in }) == 0 else {
            let l = lines(log).last { $0.hasPrefix("Error:") }
            throw Failure(message: l ?? "Homebrew stopped. The log is in \(log.path).")
        }
    }

    public static func build(_ code: String, stage: @escaping @Sendable (Stage) -> Void) async throws {
        let env = ["CODE": code, "PLACE": place.path, "BREW": brew ?? "/opt/homebrew", "CORES": String(max(1, ProcessInfo.processInfo.activeProcessorCount)),
                   "DECK": OsirisDeck(.twoStream).setting("Time.tmax.0", 2).prepared()]
        let file = log(code)
        let status = try await run("/bin/bash", ["-c", script], env, file) { if let s = Stage(rawValue: $0) { stage(s) } }
        let all = lines(file)
        if status == 0, all.contains("PLASMA-READY") { return }
        throw Failure(message: reason(all) + " The log is in \(file.path).")
    }

    /// What the script says went wrong, and the first thing the compiler complained about.
    static func reason(_ all: [String]) -> String {
        let said = all.last { $0.hasPrefix("PLASMA-FAILED ") }.map { String($0.dropFirst(14)) } ?? "The setup stopped."
        let error = all.first { ($0.contains("error:") || $0.contains("Error:") || $0.contains("fatal:")) && !$0.hasPrefix("make") && !$0.hasPrefix("PLASMA-") }
        return said + (error.map { " " + String($0.trimmingCharacters(in: .whitespaces).prefix(200)) + "." } ?? "")
    }

    private static func lines(_ log: URL) -> [String] { String(decoding: (try? Data(contentsOf: log)) ?? Data(), as: UTF8.self).components(separatedBy: "\n") }

    private static let going = OsirisRun.Lock<[ObjectIdentifier: Process]>([:])
    /// Called when the app quits.
    public static func stopAll() { going.withLock { $0.values.forEach(end) } }
    /// Ends the compilers too, when the script leads its own process group.
    private static func end(_ p: Process) {
        guard p.isRunning else { return }
        let id = p.processIdentifier
        if getpgid(id) == id { kill(-id, SIGTERM) } else { p.terminate() }
    }

    private static func run(_ path: String, _ args: [String], _ env: [String: String], _ log: URL, _ said: @Sendable (String) -> Void) async throws -> Int32 {
        let fm = FileManager.default
        try fm.createDirectory(at: place, withIntermediateDirectories: true)
        fm.createFile(atPath: log.path, contents: nil)
        let sink = try FileHandle(forWritingTo: log)
        defer { try? sink.close() }
        let p = Process()
        p.executableURL = URL(filePath: path); p.arguments = args
        p.environment = ProcessInfo.processInfo.environment.merging(env) { $1 }
        p.standardInput = FileHandle.nullDevice; p.standardOutput = sink; p.standardError = sink
        try p.run()
        let key = ObjectIdentifier(p)
        going.withLock { $0[key] = p }
        defer { going.withLock { $0[key] = nil } }
        var last = ""
        while p.isRunning {
            try? await Task.sleep(for: .milliseconds(500))
            if Task.isCancelled { end(p); await p.stop(); throw CancellationError() }
            if let s = lines(log).last(where: { $0.hasPrefix("PLASMA-") }), s != last { last = s; said(String(s.dropFirst(7))) }
        }
        return p.terminationStatus
    }

    static let script = #"""
    # Gets the source of one code, compiles it and runs a small problem with it.
    # CODE, PLACE, BREW, CORES and DECK come from the app. Lines that start with PLASMA- are read by the app.
    set -u
    say() { echo "PLASMA-$1"; }
    stop() { echo "PLASMA-FAILED $1"; exit 1; }
    # Programs started from an app do not get the terminal's PATH.
    export PATH="$BREW/bin:/usr/bin:/bin:/usr/sbin:/sbin" LC_ALL=C GIT_TERMINAL_PROMPT=0
    H5="$BREW/opt/hdf5-mpi"
    # Homebrew's GNU compilers have a version in their names, because "gcc" is Apple's.
    GNU=$(ls "$BREW"/opt/gcc/bin/gcc-[0-9]* 2>/dev/null | head -1)
    WORK="$PLACE/$CODE"
    mkdir -p "$PLACE/bin" "$WORK/tools" && cd "$WORK" || stop "The folder $WORK could not be made."
    # Some makefiles call "python", and macOS only has "python3".
    printf '#!/bin/sh\nexec python3 "$@"\n' > tools/python; chmod +x tools/python
    export PATH="$WORK/tools:$PATH"

    # One exact version of each code, so that it builds the same on every Mac.
    get() {
      [ -f src/.complete ] && return
      say SOURCE
      rm -rf "$WORK/src"; mkdir src
      ( cd src && git init -q && git remote add origin "$1" && git fetch -q --depth 1 origin "$2" && git -c advice.detachedHead=false checkout -q FETCH_HEAD \
        && git submodule --quiet update --init --recursive --depth 1 && touch .complete ) || stop "The source could not be downloaded. Check the internet connection."
    }
    build() { make -j "$CORES" "$@" || make "$@" || stop "The compiler stopped."; }
    there() { [ -n "$1" ] && [ -x "$1" ] || stop "The build ended without a program."; }
    try() { say TEST; rm -rf "$WORK/test"; mkdir -p "$WORK/test"; cd "$WORK/test" || exit 1; }
    # The app finds the program only after its test has passed.
    offer() { ln -sfn "$1" "$PLACE/bin/$2"; }
    bad="It compiled, but its test run did not finish."

    case "$CODE" in
    OSIRIS)
      get https://github.com/osiris-code/osiris.git a858fe1da3d6dbf3652b16556af87f7dad7881eb
      say COMPILE
      cat > src/config/osiris_sys.coupler <<X
    PRECISION = DOUBLE
    F90 = mpif90 -cpp -I$H5/include
    F03 = \$(F90)
    cc  = mpicc
    CC  = mpicc
    FPP = $GNU -C -E -x assembler-with-cpp
    DISABLE_PARANOIA = YES
    UNDERSCORE = FORTRANSINGLEUNDERSCORE
    F90FLAGS_all = -pipe -ffree-line-length-none -fno-range-check -fallow-argument-mismatch
    F90FLAGS_production = \$(F90FLAGS_all) -O3
    CFLAGS_production = -O3 -std=c99
    MPI_FCOMPILEFLAGS =
    MPI_FLINKFLAGS =
    H5_FCOMPILEFLAGS =
    H5_FLINKFLAGS = -L$H5/lib -lhdf5_fortran -lhdf5 -lm
    X
      cd src && ./configure -d 1 -s coupler && mkdir -p source/build build bin || stop "Its configure step failed."
      build
      P="$WORK/src/bin/osiris-1D.e"; there "$P"
      try; printf '%s\n' "$DECK" > os-stdin
      GFORTRAN_UNBUFFERED_ALL=y "$P" os-stdin > log 2>&1; tail -n 5 log
      grep -q "run completed normally" log || stop "$bad"
      offer "$P" osiris-1D.e ;;
    EPOCH)
      get https://github.com/epochpic/epoch.git f294c484f76dff0777d5cc0d50b38506a2b049ff
      say COMPILE
      cd src/epoch1d || exit 1
      build COMPILER=gfortran
      P="$PWD/bin/epoch1d"; there "$P"
      # A few steps are enough to see that it runs.
      try; awk '{ print } /^ *t_end *=/ { print "  nsteps = 10" }' "$WORK/src/epoch1d/example_decks/twostream_deltaf.deck" > input.deck
      echo . | "$P" > log 2>&1 || { tail -n 5 log; stop "$bad"; }
      offer "$P" epoch1d ;;
    WarpX)
      get https://github.com/BLAST-WarpX/warpx.git c153a093bc93c7a31cf53b9d0885b8ee4f443a64
      say COMPILE
      cmake -S src -B build -DCMAKE_BUILD_TYPE=Release -DWarpX_DIMS=1 -DWarpX_COMPUTE=NOACC -DWarpX_MPI=OFF -DWarpX_OPENPMD=OFF -DWarpX_QED=OFF -DWarpX_EB=OFF || stop "Its configure step failed."
      cmake --build build --parallel "$CORES" || stop "The compiler stopped."
      P=$(ls "$WORK"/build/bin/warpx.1d* 2>/dev/null | head -1); there "$P"
      try; "$P" "$WORK/src/Examples/Tests/langmuir/inputs_test_1d_langmuir_multi" max_step=5 > log 2>&1 || { tail -n 5 log; stop "$bad"; }
      offer "$P" warpx.1d ;;
    Smilei)
      get https://github.com/SmileiPIC/Smilei.git 61aa917e851e89c64a0a2c17ca869fa71128422d
      say COMPILE
      cd src || exit 1
      export HDF5_ROOT_DIR="$H5" PYTHONEXE=python3 OMPI_CXX="$(ls "$BREW"/opt/gcc/bin/g++-[0-9]* 2>/dev/null | head -1)"
      build config="noopenmp no_mpi_tm"
      P="$PWD/smilei"; there "$P"
      try; cat > in.py <<X
    Main(geometry="1Dcartesian", interpolation_order=2, cell_length=[0.1], grid_length=[12.8], number_of_patches=[4], timestep=0.09, simulation_time=1.8, EM_boundary_conditions=[["periodic"]])
    Species(name="e", position_initialization="regular", momentum_initialization="cold", particles_per_cell=8, mass=1., charge=-1., number_density=1., boundary_conditions=[["periodic"]])
    Species(name="i", position_initialization="regular", momentum_initialization="cold", particles_per_cell=8, mass=1836., charge=1., number_density=1., boundary_conditions=[["periodic"]])
    DiagScalar(every=5)
    X
      "$P" in.py > log 2>&1 && [ -s scalars.txt ] || { tail -n 5 log; stop "$bad"; }
      offer "$P" smilei ;;
    Athena++)
      get https://github.com/PrincetonUniversity/athena.git 5756e631ad52016aa6b8a27995c7cd955963a145
      say COMPILE
      cd src && python3 configure.py --prob=shock_tube --cxx=clang++ || stop "Its configure step failed."
      build
      P="$PWD/bin/athena"; there "$P"
      try; "$P" -i "$WORK/src/inputs/hydro/athinput.sod" > log 2>&1 || { tail -n 5 log; stop "$bad"; }
      offer "$P" athena ;;
    PLUTO)
      if [ ! -f src/.complete ]; then
        say SOURCE; rm -rf "$WORK/src"; mkdir src
        { curl -fsSL --retry 2 --connect-timeout 20 https://plutocode.ph.unito.it/Downloads/pluto-4.4-patch4.tar.gz -o src.tar.gz && tar -xzf src.tar.gz -C src --strip-components 1 && touch src/.complete; } || stop "The source could not be downloaded. Check the internet connection."
      fi
      say COMPILE
      export PLUTO_DIR="$WORK/src"
      # PLUTO is compiled again for every problem. This one is the Sod shock tube.
      rm -rf "$WORK/sod"; cp -R src/Test_Problems/HD/Sod sod && cd sod && cp definitions_01.h definitions.h && cp pluto_01.ini pluto.ini || stop "Its Sod problem is missing from the source."
      rm -f pluto; echo 'ARCH         = Darwin.gcc.defs' > makefile
      python3 "$PLUTO_DIR/setup.py" --auto-update --no-curses < /dev/null || stop "Its configure step failed."
      build
      P="$PWD/pluto"; there "$P"
      try; cp "$WORK/sod/pluto.ini" .; "$P" > log 2>&1 || { tail -n 5 log; stop "$bad"; }
      offer "$P" pluto ;;
    Castro)
      get https://github.com/AMReX-Astro/Castro.git 2b611f280cffba33cac55bfd999c979414b9f5bd
      say COMPILE
      # Castro is compiled again for every problem too. macOS has a very old make, so this uses Homebrew's.
      cd src/Exec/hydro_tests/Sod || exit 1
      gmake -j "$CORES" DIM=1 COMP=llvm USE_MPI=FALSE || stop "The compiler stopped."
      P=$(ls "$PWD"/Castro1d*.ex 2>/dev/null | head -1); there "$P"
      try; "$P" "$WORK/src/Exec/hydro_tests/Sod/inputs-sod-x" max_step=10 amr.max_level=0 > log 2>&1 || { tail -n 5 log; stop "$bad"; }
      offer "$P" Castro1d.ex ;;
    *) stop "Coupler does not know how to build $CODE." ;;
    esac
    say READY
    """#
}
#endif
