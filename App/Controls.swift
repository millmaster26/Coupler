import SwiftUI
import PlasmaCore

struct HomeButton: View {
    @Environment(Store.self) private var store
    var body: some View { Button("Home", systemImage: "house") { store.showHome() }.help("Home (Command-0)") }
}

/// Two or three choices on one track, with the chosen one raised.
struct Segments<Value: Hashable>: View {
    var items: [(value: Value, name: String)]
    @Binding var selection: Value
    @Namespace private var chip

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.value) { item in
                let on = item.value == selection
                Button { withAnimation(.snappy(duration: 0.18)) { selection = item.value } } label: {
                    Text(item.name).foregroundStyle(on ? Theme.ink : Theme.dim)
                        .padding(.horizontal, 12).frame(height: 24)
                        .background { if on { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(white: 0.24)).matchedGeometryEffect(id: "chip", in: chip) } }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Theme.raised, in: .rect(cornerRadius: 8, style: .continuous))
        .fixedSize()
    }
}

/// The filled box that every setting sits in.
struct FieldBox: ViewModifier {
    var active = false
    var hover = false
    var color: Color
    func body(content: Content) -> some View {
        content.padding(.horizontal, 8).frame(height: 32)
            .background(.white.opacity(hover && !active ? 0.105 : 0.06), in: .rect(cornerRadius: 7, style: .continuous))
            .overlay { if active { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(color, lineWidth: 1.5) } }
    }
}

/// A number that can be dragged sideways, stepped with the arrows, or typed after a double-click.
struct NumberField: View {
    var param: Param
    var value: Double
    var color: Color
    var set: (Double) -> Void
    @State private var editing = false
    @State private var typed = ""
    @State private var hover = false
    @State private var start: Double?
    @FocusState private var focused: Bool
    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: 3) {
            Text(param.label).font(Theme.label).foregroundStyle(Theme.dim).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            if editing {
                TextField("", text: $typed).textFieldStyle(.plain).labelsHidden().multilineTextAlignment(.trailing).frame(maxWidth: 90).focused($typing)
                    .onSubmit { commit(); focused = true }
                    .onExitCommand { editing = false; focused = true }
                    .onChange(of: typing) { if !typing, editing { commit() } }
            } else {
                arrow("chevron.left", -1)
                Text(Deck.format(value, integer: param.integer)).monospacedDigit().lineLimit(1).layoutPriority(1)
                arrow("chevron.right", 1)
            }
        }
        .modifier(FieldBox(active: focused || editing, hover: hover, color: color))
        .contentShape(.rect)
        .onHover { hover = $0 }
        .pointerStyle(editing ? .horizontalText : .columnResize)
        .focusable(!editing, interactions: .edit).focused($focused).focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow], phases: [.down, .repeat]) { k in
            guard !editing else { return .ignored }
            step(k.key == .upArrow || k.key == .rightArrow ? 1 : -1, coarse: k.modifiers.contains(.shift))
            return .handled
        }
        .onKeyPress(.return) { if editing { return .ignored }; edit(); return .handled }
        .gesture(TapGesture(count: 2).onEnded { edit() })
        .simultaneousGesture(TapGesture().onEnded { if !editing { focused = true } })
        .gesture(DragGesture(minimumDistance: 3).onChanged { d in
            guard !editing else { return }
            if start == nil { start = value; focused = true }
            let n = param.nudged(start!, by: Int(d.translation.width / 6), coarse: NSEvent.modifierFlags.contains(.shift))
            if n != value { set(n) }
        }.onEnded { _ in start = nil })
        .help(param.help)
        .accessibilityElement(children: editing ? .contain : .ignore)
        .accessibilityLabel(param.label).accessibilityValue(Deck.format(value, integer: param.integer))
        .accessibilityAdjustableAction { step($0 == .increment ? 1 : -1, coarse: false) }
        .accessibilityAction { edit() }
    }

    private func arrow(_ symbol: String, _ n: Int) -> some View {
        Button { focused = true; step(n, coarse: NSEvent.modifierFlags.contains(.shift)) } label: {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.dim).frame(width: 10, height: 28).contentShape(.rect)
        }
        .buttonStyle(.plain).buttonRepeatBehavior(.enabled).pointerStyle(.default)
        .opacity(hover || focused ? 1 : 0)
    }

    private func step(_ n: Int, coarse: Bool) { set(param.nudged(value, by: n, coarse: coarse)) }
    private func edit() {
        typed = Deck.format(value, integer: param.integer); editing = true
        Task { typing = true; try? await Task.sleep(for: .milliseconds(30)); NSApp.keyWindow?.firstResponder?.tryToPerform(#selector(NSText.selectAll(_:)), with: nil) }
    }
    private func commit() {
        editing = false
        if let v = Double(typed.trimmingCharacters(in: .whitespaces)), v.isFinite { set(param.clamped(v)) }
    }
}
