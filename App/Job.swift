import SwiftUI
import PlasmaCore

/// This Mac or Perlmutter, next to the Run button.
struct MachineMenu: View {
    @Bindable var sim: Simulation
    @State private var hover = false
    var body: some View {
        Menu {
            ForEach([Record.thisMac, Record.perlmutter], id: \.self) { m in
                Toggle(m, isOn: Binding(get: { sim.rec.machine == m }, set: { if $0 { sim.rec.machine = m } }))
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: sim.onPerlmutter ? "server.rack" : "laptopcomputer")
                Text(sim.rec.machine)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.dim)
            }
            .lineLimit(1).frame(width: 126).modifier(FieldBox(hover: hover, color: sim.kind.color)).contentShape(.rect)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).onHover { hover = $0 }
        .disabled(sim.status == .running).opacity(sim.status == .running ? 0.5 : 1)
        .help("Where to run").accessibilityLabel("Where to run").accessibilityValue(sim.rec.machine)
    }
}

/// Signs in if needed, finds OSIRIS, and sends the job. Nothing is charged before Submit job is pressed.
struct JobSheet: View {
    @Bindable var sim: Simulation
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("jobProject") private var project = ""
    @AppStorage("jobMinutes") private var minutes = 30.0
    @State private var processes = 1.0

    private var perlmutter: Perlmutter { store.perlmutter }
    private var deck: OsirisDeck? { if case .osiris(let d) = sim.rec.input { d } else { nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            if perlmutter.phase != .signedIn { SignInForm(perlmutter: perlmutter) }
            else if let d = deck {
                Text("Run on Perlmutter").font(Theme.display)
                if let program = perlmutter.builds?[d.dimensions] { form(d, program) }
                else if perlmutter.builds != nil { missing(d) }
                else if let why = perlmutter.buildProblem {
                    Text(why).foregroundStyle(.red)
                    buttons { Button("Look again") { perlmutter.findOsiris() }.buttonStyle(PrimaryButton()) }
                } else {
                    HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Looking for OSIRIS") }
                    buttons { EmptyView() }
                }
            }
            if perlmutter.phase != .signedIn { buttons { EmptyView() } }
        }
        .padding(32).frame(width: 460)
        .onAppear {
            processes = Double(deck?.processes ?? 1)
            perlmutter.useKeyIfPossible(); prepare()
        }
        .onChange(of: perlmutter.phase) { prepare() }
        .onChange(of: perlmutter.projects) { pick() }
    }

    private func prepare() {
        guard perlmutter.phase == .signedIn else { return }
        if perlmutter.builds == nil { perlmutter.findOsiris() }
        if perlmutter.projects == nil { perlmutter.load() }
        pick()
    }

    /// GPU accounts end in _g and cannot be charged for this.
    private var projects: [Allocation] { (perlmutter.projects ?? []).filter { !$0.project.hasSuffix("_g") } }
    private func pick() { if !projects.isEmpty, !projects.contains(where: { $0.project == project }) { project = projects[0].project } }

    @ViewBuilder private func form(_ d: OsirisDeck, _ program: String) -> some View {
        let r = JobRequest(project: project, processes: Int(processes), minutes: Int(minutes)), left = projects.first { $0.project == project }.map { max(0, $0.usable) }
        let enough = left.map { r.nodeHours <= $0 } ?? true, ready = !project.isEmpty && enough && !sim.sending
        VStack(spacing: 8) {
            if perlmutter.projects != nil {
                Menu {
                    ForEach(projects) { a in Toggle(a.project, isOn: Binding(get: { a.project == project }, set: { if $0 { project = a.project } })) }
                } label: {
                    HStack {
                        label("Project"); Spacer(); Text(project.isEmpty ? "None" : project)
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.dim)
                    }
                    .modifier(FieldBox(color: sim.kind.color)).contentShape(.rect)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel("Project").accessibilityValue(project)
            } else {
                HStack { label("Project"); TextField("", text: $project).textFieldStyle(.plain).labelsHidden().multilineTextAlignment(.trailing).accessibilityLabel("Project") }.modifier(FieldBox(color: sim.kind.color))
            }
            // How a 2D or 3D box is divided is a choice for the deck.
            if d.dimensions == 1 {
                NumberField(param: .init(key: "np", block: "", label: "Processes", range: 1...4096, integer: true, help: "Up to 64 processes share a node and are charged for their part of it", defaults: [:]), value: processes, color: sim.kind.color) { processes = $0 }
            } else {
                HStack { label("Processes"); Spacer(); Text("\(d.processes)") }.modifier(FieldBox(color: sim.kind.color)).help("Set by node_number in the deck")
            }
            NumberField(param: .init(key: "t", block: "", label: "Time limit in minutes", range: 1...2880, integer: true, help: "Perlmutter stops the job at this limit", defaults: [:]), value: minutes, color: sim.kind.color) { minutes = $0 }
        }
        VStack(alignment: .leading, spacing: 6) {
            Text(left.map { "Uses at most \(hours(r.nodeHours)) of your \(hours($0)) node hours" } ?? "Uses at most \(hours(r.nodeHours)) node hours").foregroundStyle(enough ? Theme.dim : .red)
            Text(sim.jobProblem ?? " ").foregroundStyle(.red).lineLimit(3, reservesSpace: true).textSelection(.enabled)
        }
        buttons {
            Button { Task { if await sim.submit(d, program: program, request: r) { dismiss() } } } label: { Text(sim.sending ? "Submitting" : "Submit job").frame(width: 80) }
                .buttonStyle(PrimaryButton(color: sim.kind.color)).keyboardShortcut(.defaultAction).disabled(!ready).opacity(ready ? 1 : 0.4)
        }
    }

    @ViewBuilder private func missing(_ d: OsirisDeck) -> some View {
        if perlmutter.building {
            HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Building OSIRIS on Perlmutter. This takes several minutes, and you can close this window.") }
            buttons { EmptyView() }
        } else {
            let source = Computer.osirisSource()
            Text(source == nil ? "There is no \(d.dimensions)D OSIRIS in your Perlmutter folders, and no OSIRIS source on this Mac to build it from."
                 : "There is no \(d.dimensions)D OSIRIS in your Perlmutter folders. It can be built there from the source on this Mac.").fixedSize(horizontal: false, vertical: true)
            if let why = perlmutter.buildProblem { Text(why).foregroundStyle(.red).textSelection(.enabled) }
            buttons { if let source { Button("Build OSIRIS") { perlmutter.buildOsiris(source, dimensions: d.dimensions) }.buttonStyle(PrimaryButton(color: sim.kind.color)) } }
        }
    }

    private func buttons(@ViewBuilder _ main: () -> some View) -> some View {
        HStack { Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.glass).controlSize(.extraLarge); Spacer(); main() }
    }
    private func label(_ s: String) -> some View { Text(s).font(Theme.label).foregroundStyle(Theme.dim) }
    private func hours(_ v: Double) -> String { v.formatted(.number.precision(.significantDigits(1...(v >= 100 ? 6 : 2)))) }
}
