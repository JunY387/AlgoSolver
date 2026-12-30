import SwiftUI

struct ImportSheet: View {
    @ObservedObject var w: Workspace
    @State var merge: LibraryMerge
    @State private var excluded = Set<UUID>()
    @State private var message = ""
    var newItems:[Record] {
        // Without its interview, an answer written for one company would be used for every company.
        let dropped = Set(merge.added.filter { $0.type == .target && excluded.contains($0.id) }.map(\.id))
        return merge.added.filter { !excluded.contains($0.id) }.map { item in
            guard let source = item.draftSource, dropped.contains(source) else { return item }
            var item = item
            item.active = false
            return item
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("合并个人资料库").font(.title2.weight(.semibold))
            Text("将导入 \(newItems.count) 条，跳过 \(merge.duplicates) 条重复项、\(merge.conflicts.count) 条冲突项。保留本机已有记录。")
                .foregroundStyle(Color.sub)
            Text("请检查类型和正文。勾选的资料将保存到本机，启用 API 后会按需发送相关文字。")
                .font(.caption).foregroundStyle(Color.sub)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:10) {
                    ForEach(merge.conflicts.indices,id:\.self) { index in
                        Text("冲突 · " + merge.conflicts[index]).foregroundStyle(Color.orange)
                    }
                    ForEach($merge.added) { $entry in
                        VStack(alignment:.leading,spacing:9) {
                            HStack {
                                let id = entry.id
                                Toggle(entry.title,isOn:Binding(get:{ !excluded.contains(id) },set:{ if $0 { excluded.remove(id) } else { excluded.insert(id) } }))
                                    .lineLimit(2)
                                Spacer()
                                if !entry.active { Tag(text:"未启用",color:.sub) }
                                if entry.type == .pair { Tag(text:"个人问答") }
                                else {
                                    Picker("类型",selection:$entry.type) {
                                        ForEach([RecordType.story,.profile,.target],id:\.self) { type in Text(type.rawValue).tag(type) }
                                    }.labelsHidden().frame(width:130)
                                }
                            }
                            DisclosureGroup("查看内容") {
                                Text(verbatim:entry.body).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
                                if let text = entry.approved { Text(verbatim:text).foregroundStyle(Color.accent) }
                            }
                        }.padding(13).card(10)
                    }
                }.padding(1)
            }
            if !message.isEmpty { Text(message).foregroundStyle(Color.red) }
            HStack {
                Spacer()
                Button("取消") { w.merging = nil }.buttonStyle(Action()).keyboardShortcut(.cancelAction)
                Button("合并 \(newItems.count) 条") {
                    let plan = LibraryMerge(existing:w.records,incoming:newItems)
                    if plan.added.count != newItems.count { message = "修改后的类型与已有资料重名，请去掉重复项。"; return }
                    if w.persist(plan.added + w.records) { w.restorePlans(merge.plans); w.merging = nil }
                    else { message = w.error ?? "未能保存" }
                }.buttonStyle(Action(kind:.primary)).disabled(newItems.isEmpty)
            }
        }.padding(22).frame(width:675,height:545).background(Color.paper).foregroundStyle(Color.ink)
            .modifier(EmptyWhileAway(w:w)).environment(\.colorScheme,.light)
    }
}
