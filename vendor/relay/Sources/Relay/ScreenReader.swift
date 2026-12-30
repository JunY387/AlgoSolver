import AppKit
import ScreenCaptureKit
import Vision
import SwiftUI

enum ScreenText {
    static func extract(_ image: CGImage, selection: CGRect? = nil, languages:[String] = ["en-US"]) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = languages
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.004
        request.customWords = ["RAG", "LLM", "NumPy", "LeetCode", "PostgreSQL", "idempotency"]
        if let selection {
            // SwiftUI drag coordinates start at the top left, Vision at the bottom left.
            request.regionOfInterest = CGRect(x:selection.minX,y:1-selection.maxY,
                                              width:selection.width,height:selection.height)
        }
        try VNImageRequestHandler(cgImage:image,options:[:]).perform([request])
        let rows = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return rows.joined(separator:"\n").trimmed
    }
    static func crop(_ image:CGImage, selection:CGRect?) -> CGImage? {
        guard let selection else { return image }
        let pixels = selection.applying(CGAffineTransform(scaleX:CGFloat(image.width),y:CGFloat(image.height))).integral
        return image.cropping(to:pixels)
    }
    static func frame(of window: SCWindow) async throws -> CGImage {
        let options = SCScreenshotConfiguration()
        options.showsCursor = false
        options.ignoreShadows = true
        options.includeChildWindows = false
        options.dynamicRange = .sdr
        let filter = SCContentFilter(desktopIndependentWindow:window)
        let capture = try await SCScreenshotManager.captureScreenshot(contentFilter:filter,configuration:options)
        guard let frame = capture.sdrImage else { throw AudioProblem("未取得画面，请确认该窗口可见后重试。") }
        return frame
    }
    static func drag(_ a: CGPoint, _ b: CGPoint, in size: CGSize) -> CGRect? {
        guard size.width > 0 && size.height > 0 else { return nil }
        let area = CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(a.x-b.x),height:abs(a.y-b.y))
            .intersection(CGRect(origin:.zero,size:size))
        guard area.width > 8, area.height > 8 else { return nil }
        return CGRect(x:area.minX/size.width,y:area.minY/size.height,
                      width:area.width/size.width,height:area.height/size.height)
    }
}

@MainActor final class ReaderState: ObservableObject {
    @Published var windows: [SCWindow] = []
    @Published var selected: CGWindowID?
    @Published var frame: CGImage?
    @Published var selection: CGRect?
    @Published var text = ""
    @Published var status = ""
    @Published var problem = ""
    private var job: Task<Void,Never>?
    private var revision = 0
    var busy: Bool { !status.isEmpty }

    func cancel() {
        revision += 1
        job?.cancel()
        job = nil
        status = ""
    }
    func list(preferred: String?, last: CGWindowID?) async {
        cancel()
        status = "查找窗口…"
        problem = ""
        frame = nil; text = ""; selection = nil
        defer { status = "" }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true)
            let names = content.windows.filter { w in
                guard let app = w.owningApplication else { return false }
                return app.processID != ProcessInfo.processInfo.processIdentifier &&
                    app.bundleIdentifier != Bundle.main.bundleIdentifier && w.windowLayer == 0 &&
                    w.frame.width >= 150 && w.frame.height >= 80 && !app.applicationName.isEmpty
            }
            windows = names.sorted { label($0).localizedStandardCompare(label($1)) == .orderedAscending }
            selected = windows.first(where: { $0.windowID == last })?.windowID ??
                windows.first(where: { $0.owningApplication?.bundleIdentifier == preferred })?.windowID ??
                windows.first?.windowID
            if selected == nil { problem = "没有可读窗口。请在当前桌面打开题目，取消最小化后刷新。" }
        } catch {
            problem = "未能列出窗口。请在「录屏与系统录音」中允许 Relay 读取屏幕，然后重启应用。"
        }
    }
    func label(_ w: SCWindow) -> String {
        let app = w.owningApplication?.applicationName ?? "窗口"
        return app + "  ·  " + ((w.title?.trimmed.isEmpty == false ? w.title : nil) ?? "窗口 \(w.windowID)").clipped(65)
    }
    func change(_ id: CGWindowID?) {
        cancel()
        selected = id
        frame = nil; text = ""; selection = nil; problem = ""
    }
    func capture() {
        guard let window = windows.first(where:{ $0.windowID == selected }) else { return }
        cancel()
        let key = revision
        status = "正在读取窗口…"
        frame = nil; text = ""; selection = nil; problem = ""
        job = Task {
            do {
                let snapshot = try await ScreenText.frame(of:window)
                guard revision == key, !Task.isCancelled else { return }
                frame = snapshot
                recognize(nil)
            } catch {
                guard revision == key else { return }
                status = ""
                problem = "无法读取该窗口。请检查权限、窗口状态或内容保护，再刷新窗口列表。"
            }
        }
    }
    func recognize(_ crop: CGRect?) {
        guard let frame else { return }
        cancel()
        let key = revision
        selection = crop; problem = ""; text = ""; status = "正在识别文字…"
        job = Task {
            defer { if revision == key { status = "" } }
            do {
                let result = try await Task.detached(priority:.userInitiated) {
                    try ScreenText.extract(frame,selection:crop,languages:Listening.stored != .english ? ["zh-Hans","en-US"] : ["en-US"])
                }.value
                guard revision == key, !Task.isCancelled else { return }
                text = result
                if result.isEmpty { problem = "未识别到文字。可以放大原题再读，或在左图框选文字。" }
            } catch {
                if revision == key { problem = "识别失败。\(error.localizedDescription)" }
            }
        }
    }
}

struct ReaderPreview: View {
    @ObservedObject var reader: ReaderState
    @State private var drag: CGRect?
    var body: some View {
        ZStack {
            if let image = reader.frame {
                Image(decorative:image,scale:1).resizable().scaledToFit().overlay {
                    GeometryReader { geometry in
                        let size = geometry.size
                        ZStack(alignment:.topLeading) {
                            Color.clear
                            if let r = drag ?? reader.selection {
                                Rectangle().fill(Color.accent.opacity(0.14))
                                    .overlay(Rectangle().stroke(Color.accent,lineWidth:2))
                                    .frame(width:r.width*size.width,height:r.height*size.height)
                                    .offset(x:r.minX*size.width,y:r.minY*size.height)
                            }
                        }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:3).onChanged { event in
                            drag = ScreenText.drag(event.startLocation,event.location,in:size)
                        }.onEnded { event in
                            drag = nil
                            if let rect = ScreenText.drag(event.startLocation,event.location,in:size) {
                                reader.recognize(rect)
                            }
                        })
                    }
                }
            } else {
                VStack(spacing:12) {
                    Image(systemName:"viewfinder").font(.system(size:32))
                    Text("选好窗口后点「读取画面」").font(.system(size:14))
                }.foregroundStyle(Color.sub)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(Color.well,in:RoundedRectangle(cornerRadius:10)).clipped()
    }
}

struct ScreenReaderView: View {
    @ObservedObject var w: Workspace
    @StateObject private var reader = ReaderState()
    @State private var forceCode = false
    @State private var reload = 0
    @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack(alignment:.leading,spacing:15) {
            HStack {
                Text("读屏答题").font(.title2.weight(.semibold))
                Spacer()
                if reader.busy { ProgressView().controlSize(.small); Text(reader.status).foregroundStyle(Color.sub) }
                Mini(icon:"xmark",tip:"关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("只读取选中窗口的当前画面。框选题干可减少干扰，提交前请核对数字、符号和缩进。")
                .foregroundStyle(Color.sub)
            HStack {
                Picker("题目窗口",selection:Binding(get:{reader.selected},set:reader.change)) {
                    if reader.windows.isEmpty { Text("暂无窗口").tag(nil as CGWindowID?) }
                    ForEach(reader.windows,id:\.windowID) { window in
                        Text(reader.label(window)).lineLimit(1).tag(window.windowID as CGWindowID?)
                    }
                }.disabled(reader.busy)
                Mini(icon:"arrow.clockwise",tip:"刷新可见窗口") { reload += 1 }.disabled(reader.busy)
                Button("读取画面") {
                    w.lastScreenWindow = reader.selected
                    reader.capture()
                }.buttonStyle(Action(kind:.primary)).disabled(reader.busy || reader.selected == nil)
            }
            HStack(spacing:16) {
                VStack(alignment:.leading,spacing:8) {
                    HStack {
                        Text("窗口预览 · 拖动框选").fontWeight(.medium)
                        Spacer()
                        Button("识别全窗") { reader.recognize(nil) }.buttonStyle(.plain).foregroundStyle(Color.accent)
                            .disabled(reader.frame == nil || reader.busy)
                    }
                    ReaderPreview(reader:reader)
                }
                VStack(alignment:.leading,spacing:8) {
                    Text("题目 · 可编辑").fontWeight(.medium)
                    TextEditor(text:$reader.text).font(.system(size:14,design:.monospaced))
                        .scrollContentBackground(.hidden).padding(9).card(10)
                        .disabled(reader.busy)
                }.frame(width:323)
            }
            if !reader.problem.isEmpty { Text(reader.problem).foregroundStyle(Color.red).font(.system(size:12)) }
            HStack {
                Toggle("按代码题回答",isOn:$forceCode)
                Spacer()
                Button("附图到问答") {
                    guard let frame = reader.frame else { return }
                    if let image = ScreenText.crop(frame,selection:reader.selection) {
                        w.questionSurface = w.floating ? .floating : .room
                        w.page = .room
                        w.questionDraft.attach(.frame(image))
                        dismiss()
                    } else { reader.problem = "请重新框选图片范围" }
                }.buttonStyle(Action()).disabled(reader.frame == nil || reader.busy)
                    .help("只附上框选区域，未框选时附上整个窗口。确认后再发送")
                Button("放入输入框") {
                    w.input = [w.input,reader.text].filter { !$0.isEmpty }.joined(separator:"\n")
                    w.page = .room
                    dismiss()
                }.buttonStyle(Action()).disabled(reader.text.trimmed.isEmpty || reader.busy)
                Button("生成回答") {
                    w.ask(reader.text,forced:forceCode ? .coding : nil,remember:.screen)
                    dismiss()
                }.keyboardShortcut(.return,modifiers:.command).buttonStyle(Action(kind:.primary))
                    .disabled(reader.text.trimmed.isEmpty || reader.busy)
            }
        }.padding(23).frame(width:860,height:565).background(Color.paper).foregroundStyle(Color.ink)
            .tint(.accent).environment(\.colorScheme,.light)
            .task(id:reload) { await reader.list(preferred:w.source?.id,last:w.lastScreenWindow) }
            .onDisappear { reader.cancel() }
    }
}
