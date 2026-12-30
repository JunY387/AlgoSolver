import SwiftUI

struct Action: ButtonStyle {
    enum Variant { case primary, outline, soft, danger, clear }
    var kind: Variant = .outline
    var compact = false
    @Environment(\.colorScheme) var scheme
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size:compact ? 12 : 13,weight:.medium))
            .foregroundStyle(fg)
            .padding(.horizontal,compact ? 10 : 14)
            .frame(height:compact ? 30 : 37)
            .background(bg,in:RoundedRectangle(cornerRadius:7,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:7,style:.continuous).strokeBorder(edge,lineWidth:1))
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.48 : configuration.isPressed ? 0.67 : 1)
    }
    private var edge: Color {
        if kind == .outline { return .line }
        if kind == .soft && scheme == .dark { return Color.ice.opacity(0.25) }
        return .clear
    }
    private var bg: Color {
        switch kind {
        case .primary: .accent
        case .outline: .white
        case .clear: .clear
        case .soft: scheme == .dark ? .ice.opacity(0.13) : .accentWash
        case .danger: scheme == .dark ? .signal.opacity(0.12) : Color(hex:0xFAECEA)
        }
    }
    private var fg: Color {
        switch kind {
        case .primary: .white
        case .outline: .ink
        case .clear: .sub
        case .soft: scheme == .dark ? .ice : .accent
        case .danger: scheme == .dark ? .signal : .signalInk
        }
    }
}
struct Mini: View {
    let icon: String
    let tip: String
    let action: () -> Void
    var body: some View {
        Button(action:action) {
            Image(systemName:icon).font(.system(size:14,weight:.medium))
                .frame(width:26,height:26).contentShape(Rectangle())
        }.buttonStyle(.plain).help(tip).accessibilityLabel(tip)
    }
}
struct Tag: View {
    var text: String
    var icon: String? = nil
    var color: Color = .accent
    var body: some View {
        HStack(spacing:5) {
            if let icon { Image(systemName:icon) }
            Text(text)
        }.font(.system(size:11,weight:.medium))
            .foregroundStyle(color).padding(.horizontal,9).padding(.vertical,5)
            .background(color.opacity(0.09),in:Capsule())
    }
}
extension View {
    func card(_ radius: CGFloat = 12) -> some View {
        background(.white,in:RoundedRectangle(cornerRadius:radius))
            .overlay(RoundedRectangle(cornerRadius:radius).stroke(Color.line,lineWidth:1))
    }
    func field() -> some View {
        textFieldStyle(.plain).padding(11).card(9)
    }
}
struct JoinButton: View {
    @ObservedObject var w: Workspace
    var floating = false
    var body: some View {
        Button { w.joinDiscussion(useInput:!floating) } label: {
            HStack(spacing:5) {
                Image(systemName:"bubble.left.and.text.bubble.right.fill")
                Text("接一句")
                if !floating { Text("⌘J").opacity(0.8).font(.caption) }
            }.fixedSize()
        }.buttonStyle(Action(kind:floating ? .soft : .primary,compact:floating))
            .disabled(floating ? w.latestLine.isEmpty && w.myLiveText.isEmpty : !w.canJoin)
            .help(floating || w.input.trimmed.isEmpty ? "结合本次对话，提供一句英文建议、小结和追问" : "把输入框里的陈述加入上下文，再给出接话建议")
    }
}
