import SwiftUI

extension ClaudeUsage {
    /// Claude Opus 5.6 per million tokens, from the price list on 2026-12-25. Everything Relay stores is stored for an hour.
    var dollars: Double { (Double(input) * 4 + Double(output) * 20 + Double(cached) * 0.2 + Double(written) * 8) / 1_000_000 }
}

/// What the answers cost, added up from the numbers that come back with each of them.
/// An ordinary key cannot ask how much credit is left, so I copy that once and it counts down from there.
@MainActor final class Spending: ObservableObject {
    static let shared = Spending()
    static let billing = URL(string:"https://platform.claude.com/spending/billing")!
    /// Sending the whole library once costs about this much.
    static let low = 3.0

    @Published private(set) var credit: Double?
    @Published private var spent: Double
    private var day: String
    private let defaults: UserDefaults
    private let now: () -> Date

    init(defaults:UserDefaults = .standard,now:@escaping () -> Date = { Date() }) {
        self.defaults = defaults
        self.now = now
        credit = defaults.object(forKey:"creditLeft") as? Double
        spent = defaults.double(forKey:"spentOnDay")
        day = defaults.string(forKey:"spentDay") ?? ""
    }
    private var calendarDay: String {
        let parts = Calendar.current.dateComponents([.year,.month,.day],from:now())
        return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    }
    var today: Double { day == calendarDay ? spent : 0 }
    var isLow: Bool { credit.map { $0 < Self.low } ?? false }

    func add(_ usage:ClaudeUsage) {
        let cost = usage.dollars
        guard cost > 0 else { return }
        spent = today + cost
        day = calendarDay
        defaults.set(spent,forKey:"spentOnDay")
        defaults.set(day,forKey:"spentDay")
        if let credit { set(max(0,credit - cost)) }
    }
    func set(_ value:Double?) {
        credit = value
        if let value { defaults.set(value,forKey:"creditLeft") } else { defaults.removeObject(forKey:"creditLeft") }
    }
    /// Reads "$37.20", "37.2" or "1,250".
    static func amount(_ text:String) -> Double? {
        let plain = text.filter { !$0.isWhitespace && !"$＄".contains($0) }
        // A comma only separates thousands. "37,20" is not three thousand dollars.
        guard plain.range(of:#"^(\d+|\d{1,3}(,\d{3})+)(\.\d*)?$"#,options:.regularExpression) != nil,
              let value = Double(plain.replacingOccurrences(of:",",with:"")), value <= 100_000 else { return nil }
        return value
    }
    static func text(_ value:Double) -> String { String(format:"$%.2f",value) }
    var title: String {
        if let credit { return "剩约 " + Self.text(credit) }
        return today > 0 ? "今天约 " + Self.text(today) : "额度"
    }
    nonisolated static func record(_ usage:ClaudeUsage) { Task { @MainActor in shared.add(usage) } }
}

struct SpendingButton: View {
    @ObservedObject var spending: Spending
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: {
            Text(spending.title).monospacedDigit().foregroundStyle(spending.isLow ? Color.signalInk : Color.ink)
        }.buttonStyle(Action()).help("Claude API 额度，按用量估算")
            .popover(isPresented:$open,arrowEdge:.bottom) { SpendingSheet(spending:spending) { open = false } }
    }
}

struct SpendingSheet: View {
    @ObservedObject var spending: Spending
    var done: () -> Void = {}
    @State private var entry = ""
    /// What the field showed first. Saving that again would bring back what has been spent since.
    @State private var shown = ""
    private var typed: Double? { entry == shown ? nil : Spending.amount(entry) }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("今天用了")
                Spacer()
                Text("约 " + Spending.text(spending.today)).monospacedDigit()
            }
            HStack(spacing:8) {
                Text("还剩")
                Spacer()
                TextField("$0.00",text:$entry).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width:96)
                    .onSubmit(save).accessibilityLabel("还剩多少额度，美元")
                Button("保存",action:save).buttonStyle(Action(kind:.primary,compact:true)).disabled(typed == nil)
            }
            Text("从官网账单页抄一次余额，之后 Relay 自己往下减。和官网对不上时，再抄一次。")
                .font(.system(size:12)).foregroundStyle(Color.sub).fixedSize(horizontal:false,vertical:true)
            Button { NSWorkspace.shared.open(Spending.billing) } label: { Label("打开账单页",systemImage:"arrow.up.right.square") }
                .buttonStyle(Action(kind:.soft,compact:true))
        }.font(.system(size:14)).padding(18).frame(width:300).background(Color.paper).foregroundStyle(Color.ink).environment(\.colorScheme,.light)
            .onAppear { shown = spending.credit.map { String(format:"%.2f",$0) } ?? ""; entry = shown }
    }
    private func save() {
        guard let value = typed else { return }
        spending.set(value)
        done()
    }
}
