import SwiftUI

struct PhoneRoot: View {
    @ObservedObject var link: PhoneClient
    @AppStorage("promptSize") private var size = 19.0
    @Environment(\.verticalSizeClass) private var height
    var body: some View {
        ZStack {
            Color.glass.ignoresSafeArea()
            if link.stage == .unpaired { Pairing(link:link) }
            else {
                // One tree for both directions, so turning the phone keeps the place.
                let wide = height == .compact
                let layout = wide ? AnyLayout(HStackLayout(spacing:0)) : AnyLayout(VStackLayout(spacing:0))
                layout {
                    VStack(spacing:0) { header; content }
                    if let answer = current {
                        LengthKeys(link:link,answer:answer,live:link.stage == .connected,tall:wide)
                            .padding(.horizontal,wide ? 12 : 16).padding(.top,wide ? 12 : 10).padding(.bottom,wide ? 12 : 6)
                    }
                }
            }
        }.foregroundStyle(Color.script).environment(\.colorScheme,.dark).tint(Color.ice)
    }
    private var current: PhoneRow.Answer? {
        link.rows.last { $0.answer != nil && $0.id == link.state.reading }?.answer.flatMap { $0.adjustable ? $0 : nil }
    }
    private var connected: Bool { link.stage == .connected }
    /// The prompt is on the Mac, and nothing about it is known here.
    private var parked: Bool { connected && !link.state.here }
    @ViewBuilder private var content: some View {
        if parked { Parked(link:link) }
        else if link.rows.isEmpty { Waiting(link:link) }
        else {
            PhoneFeed(link:link,size:size)
            if link.unsaved { unsavedNote.padding(.horizontal,20).padding(.top,8) }
            if !connected || !link.state.caption.isEmpty {
                Text(connected ? link.state.caption : Waiting.advice(link.trouble) ?? "和电脑断开了，正在重新连接。")
                    .font(.system(size:14)).foregroundStyle(connected ? Color.dusk : Color.signal)
                    .fixedSize(horizontal:false,vertical:true)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,20).padding(.top,8)
            }
        }
    }
    private var header: some View {
        HStack(spacing:8) {
            if !parked {
                Circle().fill(!connected ? Color.signal : link.state.listening ? Color.live : Color.ice).frame(width:8,height:8)
                Text(!connected ? "正在连接电脑" : link.state.listening ? "电脑正在收音" : "电脑没在收音")
                    .font(.system(size:14,weight:.medium)).foregroundStyle(Color.dusk).lineLimit(1)
            }
            Spacer(minLength:0)
            if !parked {
                if connected { key("laptopcomputer","切到电脑") { link.give() } }
                key("textformat.size.smaller","缩小文字") { size = max(15,size-1) }
                key("textformat.size.larger","放大文字") { size = min(34,size+1) }
            }
            Menu {
                Button("和这台电脑取消配对",role:.destructive) { link.forget() }
            } label: { Image(systemName:"ellipsis").font(.system(size:17,weight:.medium)).frame(width:44,height:44).contentShape(Rectangle()) }
                .accessibilityLabel("更多")
        }.foregroundStyle(Color.script).padding(.leading,20).padding(.trailing,8).frame(height:48)
    }
    private func key(_ icon: String,_ label: String,action: @escaping () -> Void) -> some View {
        Button(action:action) { Image(systemName:icon).font(.system(size:17,weight:.medium)).frame(width:44,height:44).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel(label)
    }
}

/// 加长 for the answer being read, within reach of a thumb.
private struct LengthKeys: View {
    let link: PhoneClient
    let answer: PhoneRow.Answer
    let live: Bool
    let tall: Bool
    @State private var presses = 0
    var body: some View {
        let layout = tall ? AnyLayout(VStackLayout(spacing:10)) : AnyLayout(HStackLayout(spacing:10))
        layout {
            key("加长",on:!answer.more.isEmpty || answer.queuedLong,urgent:answer.invited,
                hint:answer.invited ? "对方请你展开，接着补一段" : "接着补一段，最多两次") { link.longer(answer.id) }
                .disabled(answer.full == true).opacity(answer.full == true ? 0.4 : 1)
        }.frame(width:tall ? 76 : nil)
            .disabled(!live).opacity(live ? 1 : 0.4)
            .sensoryFeedback(.impact(weight:.light),trigger:presses)
    }
    private func key(_ title: String,on: Bool,urgent: Bool = false,hint: String,action: @escaping () -> Void) -> some View {
        Button { presses += 1; action() } label: {
            Text(title).font(.system(size:18,weight:on || urgent ? .semibold : .medium))
                .foregroundStyle(urgent ? Color(hex:0x201A19) : on ? Color.ice : Color.script)
                .frame(maxWidth:.infinity,minHeight:50,maxHeight:tall ? .infinity : 50)
                .background(urgent ? Color.signal : on ? Color.railSelection : Color.rail,in:RoundedRectangle(cornerRadius:14,style:.continuous))
        }.buttonStyle(.plain).accessibilityHint(hint)
    }
}

private var unsavedNote: some View {
    Text("配对没能存到这台 iPhone。这次能用，下次打开要重新扫码。").font(.system(size:14)).foregroundStyle(Color.signal)
        .fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading)
}

/// The other end of the switch. One button brings the prompt here.
private struct Parked: View {
    let link: PhoneClient
    @State private var presses = 0
    var body: some View {
        VStack(spacing:26) {
            Brand(dimension:54)
            Text("提词在电脑上").font(.system(size:22,weight:.semibold))
            Button { presses += 1; link.take() } label: {
                Label("切到手机",systemImage:"iphone").font(.system(size:19,weight:.semibold)).foregroundStyle(Color.glass)
                    .frame(maxWidth:280,minHeight:58).background(Color.ice,in:RoundedRectangle(cornerRadius:16,style:.continuous))
            }.buttonStyle(.plain).sensoryFeedback(.impact(weight:.light),trigger:presses)
        }.padding(.horizontal,28).frame(maxWidth:.infinity,maxHeight:.infinity)
    }
}

private struct Waiting: View {
    @ObservedObject var link: PhoneClient
    static func advice(_ trouble: PhoneClient.Trouble?) -> String? {
        switch trouble {
        case .localNetwork: "Relay 还不能使用本地网络。打开「设置」，点「隐私与安全性」，再点「本地网络」，打开 Relay 的开关。"
        case .notFound: "还没找到你的电脑。先看电脑上的 Relay 开着没有，再点里面的「手机」，确认开关是打开的。两台设备要用同一个 Wi-Fi。没有的话，在开会前把手机放到电脑旁边。电脑上换过配对码的话，要重新扫一次。"
        case .version: "手机和电脑上的 Relay 版本不一样，请把两边都更新到最新。"
        case nil: nil
        }
    }
    var body: some View {
        let connected = link.stage == .connected
        VStack(alignment:.leading,spacing:14) {
            Brand(dimension:54)
            Text(connected ? "已连上电脑" : "正在找你的电脑").font(.system(size:26,weight:.semibold))
            Text(connected ? (link.state.caption.isEmpty ? "在电脑上点「开始收音」，对方说的话和回答会出现在这里。" : link.state.caption)
                 : Self.advice(link.trouble) ?? "电脑上的 Relay 要开着。找到后会自己连上。")
                .font(.system(size:17)).lineSpacing(5).foregroundStyle(Color.dusk).fixedSize(horizontal:false,vertical:true)
            if link.unsaved {
                unsavedNote
            }
            Text(practiceOnly).font(.system(size:14)).foregroundStyle(Color.dusk)
        }.frame(maxWidth:440,maxHeight:.infinity,alignment:.leading).padding(.horizontal,28)
            .frame(maxWidth:.infinity,alignment:.leading)
    }
}

private struct Pairing: View {
    @ObservedObject var link: PhoneClient
    @State private var typing = false
    @State private var code = ""
    @State private var wrong = false
    @FocusState private var focused: Bool
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:24) {
                Brand(dimension:54)
                VStack(alignment:.leading,spacing:8) {
                    Text("和电脑配对").font(.system(size:30,weight:.semibold))
                    Text(practiceOnly).font(.system(size:15)).foregroundStyle(Color.dusk)
                }
                VStack(alignment:.leading,spacing:18) {
                    step(1,"在电脑上打开 Relay，点上方的「手机」，打开开关，再点「显示配对码」。")
                    step(2,"打开 iPhone 的「相机」，对准二维码。")
                    step(3,"点屏幕上出现的 Relay，核对最后五位，再点「连接」。只要配对一次。")
                }
                if typing {
                    VStack(alignment:.leading,spacing:10) {
                        TextField("",text:$code,prompt:Text("二维码旁边的 20 个字符").foregroundStyle(Color.dusk))
                            .font(.system(size:18,design:.monospaced)).textFieldStyle(.plain)
                            #if os(iOS)
                            .textInputAutocapitalization(.characters)
                            #endif
                            .autocorrectionDisabled().focused($focused).submitLabel(.done).onSubmit(connect)
                            .padding(.horizontal,14).frame(height:52).background(Color.rail,in:RoundedRectangle(cornerRadius:12,style:.continuous))
                            .onChange(of:code) { wrong = false }
                        if wrong { Text("这个码不对。应该是 20 个字母和数字，中间的横线可以不输。").font(.system(size:14)).foregroundStyle(Color.signal) }
                        Button(action:connect) {
                            Text("连接").font(.system(size:18,weight:.semibold)).foregroundStyle(Color.glass)
                                .frame(maxWidth:.infinity,minHeight:52).background(Color.ice,in:RoundedRectangle(cornerRadius:12,style:.continuous))
                        }.buttonStyle(.plain)
                    }
                } else {
                    Button("扫不了？手动输入配对码") { typing = true; focused = true }.buttonStyle(.plain).foregroundStyle(Color.ice).font(.system(size:16,weight:.medium)).frame(minHeight:44)
                }
            }.frame(maxWidth:440,alignment:.leading).padding(.horizontal,28).padding(.vertical,40)
                .frame(maxWidth:.infinity,alignment:.leading)
        }.scrollDismissesKeyboard(.interactively)
    }
    private func connect() { wrong = !link.pair(code) }
    private func step(_ number: Int,_ text: String) -> some View {
        HStack(alignment:.firstTextBaseline,spacing:14) {
            Text("\(number)").font(.system(size:17,weight:.semibold)).monospacedDigit().foregroundStyle(Color.ice)
            Text(text).font(.system(size:17)).lineSpacing(5).foregroundStyle(Color.script.opacity(0.9)).fixedSize(horizontal:false,vertical:true)
        }
    }
}
