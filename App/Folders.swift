import SwiftUI
import PlasmaCore

/// Folders are paths such as "SLAC/Water jet". A simulation remembers the one it is in.
extension Store {
    private static let foldersFile = data.appending(path: "Folders.json")
    static func readFolders() -> [String] { (try? JSONDecoder().decode([String].self, from: Data(contentsOf: foldersFile))) ?? [] }
    private func keepFolders() { folders = Array(Set(folders)).sorted(); try? JSONEncoder().encode(folders).write(to: Self.foldersFile, options: .atomic) }

    static func parent(_ path: String) -> String { path.split(separator: "/").dropLast().joined(separator: "/") }
    static func name(_ path: String) -> String { path.split(separator: "/").last.map(String.init) ?? "Simulations" }

    func subfolders(of path: String) -> [String] { folders.filter { Self.parent($0) == path } }
    /// Simulations in this folder and in everything below it.
    func inside(_ path: String) -> [Simulation] { sims.filter { $0.rec.folder == path || $0.rec.folder?.hasPrefix(path + "/") == true } }

    /// Makes the name usable and unused.
    private func free(_ name: String, in parent: String) -> String? {
        let clean = name.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let base = parent.isEmpty ? clean : parent + "/" + clean
        var path = base, n = 2
        while folders.contains(path) { path = "\(base) \(n)"; n += 1 }
        return path
    }

    func addFolder(_ name: String, in parent: String) { if let p = free(name, in: parent) { folders.append(p); keepFolders() } }

    func move(_ s: Simulation, to path: String) { s.rec.folder = path.isEmpty ? nil : path; if s.rec.done || s.rec.job != nil { save(s) } }

    func renameFolder(_ old: String, _ name: String) {
        guard name != Self.name(old), let new = free(name, in: Self.parent(old)) else { return }
        replaceFolder(old, new)
    }
    /// Only the folder goes. What was in it moves up one level.
    func deleteFolder(_ path: String) {
        folders.removeAll { $0 == path }
        for f in subfolders(of: path) { if let to = free(Self.name(f), in: Self.parent(path)) { replaceFolder(f, to) } }
        for s in sims where s.rec.folder == path { move(s, to: Self.parent(path)) }
        keepFolders()
    }
    private func replaceFolder(_ old: String, _ new: String) {
        func moved(_ p: String) -> String { p == old ? new : p.hasPrefix(old + "/") ? new + p.dropFirst(old.count) : p }
        folders = folders.map(moved)
        for s in inside(old) { move(s, to: moved(s.rec.folder ?? "")) }
        keepFolders()
    }
}

/// Where you are, with every folder above it.
struct FolderPath: View {
    @Environment(Store.self) private var store
    var body: some View {
        let parts = store.place.split(separator: "/").map(String.init)
        HStack(spacing: 8) {
            Button("Simulations") { store.place = "" }.foregroundStyle(parts.isEmpty ? Theme.ink : Theme.dim)
            ForEach(parts.indices, id: \.self) { i in
                Image(systemName: "chevron.right").font(Theme.label).foregroundStyle(Theme.dim)
                Button(parts[i]) { store.place = parts[...i].joined(separator: "/") }.foregroundStyle(i == parts.count - 1 ? Theme.ink : Theme.dim)
            }
            Spacer()
        }
        .font(Theme.title).buttonStyle(.plain)
    }
}

struct FolderCard: View {
    var path: String
    var rename: () -> Void
    @Environment(Store.self) private var store
    @State private var hover = false
    var body: some View {
        let n = store.inside(path).count
        Button { store.place = path } label: {
            VStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(hover ? Theme.raised : Theme.panel).stroke(Theme.edge).aspectRatio(1.5, contentMode: .fit)
                    .overlay { Image(systemName: "folder").font(.system(size: 34, weight: .light)).foregroundStyle(hover ? Theme.ink : Theme.dim) }
                CardLabel(title: Store.name(path), detail: n == 1 ? "1 simulation" : "\(n) simulations")
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .contextMenu {
            Button("Rename Folder", action: rename)
            Button("Delete Folder", role: .destructive) { store.deleteFolder(path) }.help("Its simulations move up one level")
        }
    }
}

/// Every folder, as a menu to move a simulation.
struct MoveMenu: View {
    var sim: Simulation
    @Environment(Store.self) private var store
    var body: some View {
        Menu("Move to Folder") {
            Button("Simulations") { store.move(sim, to: "") }.disabled(sim.rec.folder == nil)
            ForEach(store.folders, id: \.self) { f in Button(f.replacingOccurrences(of: "/", with: " › ")) { store.move(sim, to: f) }.disabled(sim.rec.folder == f) }
        }
    }
}
