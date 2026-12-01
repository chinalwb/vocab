import SwiftUI
import AVFoundation

/// What the sidebar picks: everything, one stage, or one group.
enum Pick: Hashable {
    case all
    case stage(Stage)
    case group(String)
    case history
}

/// Three columns like the web's desk layout: sidebar · entry list · the entry.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var pick: Pick? = .all
    @State private var selected: String?
    @State private var query = ""
    @State private var settings = false
    @State private var columns = NavigationSplitViewVisibility.all
    /// Cross-references opened from the entry, so ← 返回 can walk back.
    @State private var trail: [String] = []
    @State private var portrait = false
    /// 学习历史 as it was when opened, so the row I tap doesn't jump to the top under my finger
    @State private var histOrder: [Visit] = []
    @State private var clearArmed = false

    /// 复习 / 考核 grouped by why each entry is there, in the order a run takes them.
    private var groups: [(title: String, entries: [Entry])]? {
        guard query.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        if pick == .history {
            // a heading per day: 今天 / 昨天 / 10 月 14 日 · 周二
            var out: [(title: String, entries: [Entry])] = []
            for v in histOrder { guard let e = model.entry(v.a) else { continue }
                let d = histDay(v.t)
                if out.last?.title == d { out[out.count - 1].entries.append(e) } else { out.append((d, [e])) }
            }
            return out
        }
        guard case .stage(let s) = pick ?? .all, s == .review || s == .test else { return nil }
        if s == .review {
            let p = model.reviewPlan(), planned = Set((p.due + p.fresh).map(\.anchor))
            let later = model.inStage(.review).filter { !planned.contains($0.anchor) }
                .sorted { (model.card($0)?.due ?? .max) < (model.card($1)?.due ?? .max) }
            return [("今天到期", p.due), ("新加入", p.fresh), ("以后到期", later)].filter { !$0.1.isEmpty }
        }
        let q = model.quizQueue(.test)
        return [(0, "没做过"), (1, "上次没对"), (2, "上次答对")].map { g, t in (t, q.filter { model.lastGroup($0) == g }) }.filter { !$0.1.isEmpty }
    }

    private var list: [Entry] {
        if let groups { return groups.flatMap(\.entries) }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let base = model.entries.filter { e in
            switch pick ?? .all {
            case .all: return true
            case .stage(let s): return model.stage(e) == s
            case .group(let g): return e.level == g
            case .history: return false
            }
        }
        guard !q.isEmpty else { return base }
        // #12 or 12 finds entry 12; anything else searches the notes (all entries, not just this list)
        let num = Int(q.hasPrefix("#") ? String(q.dropFirst()) : q)
        // 我的笔记 is searched too
        return model.entries.filter { e in num.map { e.no == $0 } ?? (e.searchText.contains(q) || model.noteOf(e).lowercased().contains(q)) }
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            sidebar
        } content: {
            entryList
        } detail: {
            NavigationStack {
                if let a = trail.last ?? selected, let e = model.entry(a) {
                    Group {
                        if e.isPractice {
                            SpecialPracticeView(entry: e, onXref: { trail.append($0) })
                        } else {
                            EntryView(entry: e, place: place(of: selected), onNext: next, onXref: { trail.append($0) })
                        }
                    }
                        .id(e.anchor)
                        .toolbar {
                            if !trail.isEmpty {
                                ToolbarItem(placement: .topBarLeading) {
                                    Button { trail.removeLast() } label: { Label("返回", systemImage: "chevron.left") }
                                }
                            }
                        }
                } else {
                    ContentUnavailableView("选一条笔记", systemImage: "book.closed", description: Text("左边的列表里点一条,就在这里打开"))
                }
            }
        }
        .tint(Theme.selInk)
        .background(GeometryReader { g in Color.clear.onAppear { portrait = g.size.height > g.size.width }
            .onChange(of: g.size) { portrait = g.size.height > g.size.width } })
        .task {
            // `-open <anchor>` at launch (simulator testing) opens that entry; `-quiz YES` flips to 自测;
            if let a = UserDefaults.standard.string(forKey: "open") { selected = a; if UserDefaults.standard.string(forKey: "pick") == nil { columns = .detailOnly } }
            // `-pick review` shows a stage's list; `-run review` starts its run (simulator testing too)
            if let p = UserDefaults.standard.string(forKey: "pick") { pick = p == "history" ? .history : Stage(rawValue: p).map { .stage($0) } ?? .all }
            if let r = UserDefaults.standard.string(forKey: "run").flatMap(Stage.init) {
                model.run = RunSession(stage: r, queue: model.quizQueue(r).map(\.anchor))
            }
            await model.refresh()
        }
        .task { if !UserDefaults.standard.bool(forKey: "offline") { await model.syncNow() } }
        .onChange(of: phase) {
            // back in the app: pull what the page did; leaving it: push what's waiting
            if phase == .active && !UserDefaults.standard.bool(forKey: "offline") { Task { await model.refresh(); await model.syncNow() } }
            if phase == .background { model.flush() }
        }
        .onChange(of: selected) { trail = [] }
        .onChange(of: pick) { if pick == .history { histOrder = model.history.visits; clearArmed = false } }
        .sheet(isPresented: $settings) { SettingsView().environment(model) }
        .fullScreenCover(item: Binding(get: { model.run }, set: { model.run = $0 })) { RunView(run: $0).environment(model) }
    }

    private var sidebar: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    if let img = UIImage(named: "avatar.jpg") ?? Bundle.main.path(forResource: "avatar", ofType: "jpg").flatMap(UIImage.init(contentsOfFile:)) {
                        Image(uiImage: img).resizable().scaledToFill().frame(width: 40, height: 40).clipShape(Circle())
                    }
                    Text("taobao").font(Theme.font(24, .black)).foregroundStyle(Theme.brand)
                }.padding(.vertical, 4)
            }
            Section("学习阶段") {
                side(.all, "全部条目", model.entries.count) { Image(systemName: "square.grid.2x2") }
                ForEach(Stage.allCases) { s in
                    side(.stage(s), s.label, model.entries.filter { model.stage($0) == s }.count) {
                        Circle().fill(Theme.dot(s)).frame(width: 12, height: 12)
                    }
                }
            }
            Section("分类") {
                ForEach(groupNames.filter { g in model.entries.contains { $0.level == g.key } }, id: \.key) { g in
                    side(.group(g.key), g.label, model.entries.filter { $0.level == g.key }.count) {
                        Image(systemName: g.key == "PRACTICE" ? "checklist" : g.key == "ESSAY" ? "doc.richtext" : g.key == "TALK" ? "mic" : g.key == "COLLOC" ? "link" : "text.quote")
                    }
                }
            }
            Section("其他") {
                side(.history, "学习历史", model.history.visits.filter { model.entry($0.a) != nil }.count) { Image(systemName: "clock") }
            }
            Section {
                Button { settings = true } label: { Label("设置", systemImage: "gearshape").font(Theme.font(17, .bold)) }
                if let err = model.sync.error {
                    Text("同步出错:\(err)").font(Theme.font(14, .semibold)).foregroundStyle(Theme.badInk)
                        .onTapGesture { settings = true }
                }
                if let note = model.updateNote {
                    Text(note).font(Theme.font(14, .semibold)).foregroundStyle(Theme.okInk)
                        .onTapGesture { model.updateNote = nil }
                }
            }
        }
        .navigationTitle("VoCab")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// A sidebar row; the picked one is drawn like a picked chip (light blue, blue text and rim) instead of
    /// the system's dark highlight, whose white text the fixed greys couldn't follow on the iPad.
    private func side<Icon: View>(_ p: Pick, _ t: String, _ n: Int, @ViewBuilder icon: () -> Icon) -> some View {
        let on = (pick ?? .all) == p
        return Button { pick = p } label: {
            Label { HStack { Text(t); Spacer(); Text("\(n)").font(Theme.font(15, .bold)).foregroundStyle(on ? Theme.selInk : Theme.ink3) } } icon: { icon() }
                .font(Theme.font(17, .bold)).foregroundStyle(on ? Theme.selInk : Theme.ink)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Picked(on: on))
    }

    private var entryList: some View {
        List {
            if query.trimmingCharacters(in: .whitespaces).isEmpty, case .stage(let st) = pick ?? .all, st == .review || st == .test {
                Section { StageSummary(stage: st, onReady: { selected = $0 }) }
            }
            if pick == .history && query.trimmingCharacters(in: .whitespaces).isEmpty {
                Section {
                    Text(histOrder.isEmpty ? "还没有看过的条目。打开一条、或在复习 / 考核里做到它,都会记在这里。"
                         : "最近看过的 \(list.count) 条,最新的在最上面;同一条再看会移到最上面,最多留 \(historyMax) 条。开了同步的话,网页和 iPad 共用这份历史。")
                        .font(Theme.font(14, .medium)).foregroundStyle(Theme.ink3)
                }
            }
            if let groups {
                ForEach(groups, id: \.title) { g in
                    Section("\(g.title) · \(g.entries.count)") { ForEach(g.entries) { row($0) } }
                }
                if pick == .history && !histOrder.isEmpty {
                    Section {
                        Button(clearArmed ? "确定清空?再点一次确认(其他设备同步后也会清空)" : "清空学习历史", role: .destructive) {
                            if !clearArmed { clearArmed = true; return }
                            model.clearHistory(); histOrder = []; clearArmed = false
                        }
                        .font(Theme.font(15, .bold))
                    }
                }
            } else {
                ForEach(list) { row($0) }
            }
        }
        .searchable(text: $query, prompt: "搜索,或输入 #12")
        .navigationTitle(title)
        .overlay { if list.isEmpty && !query.isEmpty { ContentUnavailableView.search(text: query) } }
    }

    private func row(_ e: Entry) -> some View {
        let on = selected == e.anchor
        return Button {
            selected = e.anchor
            // in portrait the list floats over the entry: put it away, as picking from a List did
            if portrait { columns = .detailOnly }
        } label: {
            EntryRow(entry: e, color: e.isPractice ? Theme.brand : Theme.dot(model.stage(e), speaking: e.level == "TALK"), sub: sub(e), on: on).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Picked(on: on))
    }

    /// #12 · 复习中 · 试 3 · 对 2 · 明天到期 · 📝 笔记 — in 学习历史 the time and how I met it first
    private func sub(_ e: Entry) -> String {
        if let practice = e.practice {
            let summary = model.special(e).summary(practice)
            return "\(summary.done) / \(practice.questions.count) 题 · \(summary.done == 0 ? "未开始" : summary.done == practice.questions.count ? "已完成" : "进行中") · \(summary.review.count) 题需重练"
        }
        let tries = model.attempts(e).filter { !$0.text.isEmpty }
        var xs = [e.no.map { "#\($0)" }, model.stage(e)?.label ?? groupLabel(e.level)].compactMap { $0 }
        if pick == .history, let v = histOrder.first(where: { $0.a == e.anchor }) {
            let hm = Date(timeIntervalSince1970: Double(v.t) / 1000).formatted(date: .omitted, time: .shortened)
            xs.insert("\(hm) \(["review": "复习", "test": "考核"][v.via] ?? "打开")", at: 0)
        }
        if !model.noteOf(e).isEmpty { xs.append("📝 笔记") }
        if !tries.isEmpty { xs.append("试 \(tries.count) · 对 \(tries.filter(\.ok).count)") }
        if model.stage(e) == .review, let d = model.card(e)?.due {
            let today = dayNo()
            xs.append(d <= today ? "今天到期" : d == today + 1 ? "明天到期" : "\(d - today) 天后到期")
        }
        return xs.joined(separator: " · ")
    }

    private var title: String {
        switch pick ?? .all {
        case .all: return "全部条目"
        case .stage(let s): return s.label
        case .group(let g): return groupLabel(g)
        case .history: return "学习历史"
        }
    }

    private func place(of a: String?) -> (at: Int, of: Int)? {
        guard let a, let i = list.firstIndex(where: { $0.anchor == a }) else { return nil }
        return (i + 1, list.count)
    }

    /// 下一个 / 下一条: the next entry of the list it was opened from.
    private func next() {
        guard let a = selected, let i = list.firstIndex(where: { $0.anchor == a }), i + 1 < list.count else { return }
        selected = list[i + 1].anchor
    }
}

/// 今天 / 昨天 / 10 月 14 日 · 周二
private func histDay(_ ms: Int64) -> String {
    let d = Date(timeIntervalSince1970: Double(ms) / 1000), cal = Calendar.current
    let n = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: Date())).day ?? 0
    if n == 0 { return "今天" }
    if n == 1 { return "昨天" }
    let c = cal.dateComponents([.month, .day, .weekday], from: d)
    return "\(c.month!) 月 \(c.day!) 日 · 周\(Array("日一二三四五六")[c.weekday! - 1])"
}

/// What a picked row sits on: the light blue of a picked chip, with its blue rim.
private struct Picked: View {
    let on: Bool
    var body: some View {
        if on {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.selBg)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.selEdge, lineWidth: 2))
                .padding(.horizontal, 6).padding(.vertical, 2)
        } else {
            Color.clear
        }
    }
}

private struct EntryRow: View {
    let entry: Entry
    let color: Color
    let sub: String
    let on: Bool
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 4).fill(color).frame(width: 12, height: 12).padding(.top, 6)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title).font(Theme.font(18, .heavy)).foregroundStyle(on ? Theme.selInk : Theme.ink).lineLimit(2)
                Text(plain(entry.gloss)).font(Theme.font(14, .medium)).foregroundStyle(Theme.ink2).lineLimit(2)
                Text(sub).font(Theme.font(12, .bold)).foregroundStyle(Theme.ink3)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @Bindable private var speaker = Speaker.shared
    @State private var token = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if model.sync.connected {
                        LabeledContent("状态", value: syncLine)
                        Button("立即同步") { Task { await model.syncNow() } }.disabled(model.sync.busy)
                        Button("断开", role: .destructive) { model.disconnect() }
                    } else {
                        SecureField("粘贴 GitHub token", text: $token)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("连接") { model.connect(token); token = "" }
                            .disabled(token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } header: { Text("同步到 GitHub") } footer: {
                    Text("和 taobao 的网页共用一份进度(progress 分支的 progress-taobao.json):学习阶段、复习排期、自测结果、学习历史。自测里写的句子原文不上传。token 只存在这台 iPad 的钥匙串里,只需要 chinalwb/vocab 的 Contents 读写权限。")
                }
                Section {
                    Picker("朗读音色", selection: $speaker.voiceID) {
                        Text("自动(\(speaker.autoVoice?.name ?? "系统默认"))").tag("")
                        ForEach(Speaker.voices, id: \.identifier) { v in Text(voiceLabel(v)).tag(v.identifier) }
                    }
                    .onChange(of: speaker.voiceID) { speaker.speak("Let's read the essay together, one sentence at a time.") }
                    Picker("句间停顿", selection: $speaker.pause) {
                        ForEach(Speaker.pauses, id: \.self) { Text(String(format: "%.1f 秒", Double($0) / 1000)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Button("试听") { speaker.speak("Let's read the essay together, one sentence at a time.") }
                } header: { Text("朗读") } footer: {
                    Text("选了音色会马上试读一句。句间停顿是文章「朗读全文」时两句之间停多久。想要更自然的声音:iPad 的「设置 → 辅助功能 → 朗读内容 → 声音 → 英语」里下载「增强」或「高级」音色,回来这里就能选。")
                }
            }
            .navigationTitle("设置")
            .formStyle(.grouped)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }

    private func voiceLabel(_ v: AVSpeechSynthesisVoice) -> String {
        let accent = v.language == "en-GB" ? "英" : "美"
        let q = v.quality == .premium ? " · 高级" : v.quality == .enhanced ? " · 增强" : ""
        return "\(v.name)(\(accent)\(q))"
    }

    private var syncLine: String {
        if model.sync.busy { return "同步中…" }
        if let e = model.sync.error { return "出错:\(e)" }
        guard model.sync.ok > 0 else { return "还没同步过" }
        return "上次同步 " + Date(timeIntervalSince1970: Double(model.sync.ok) / 1000).formatted(date: .abbreviated, time: .shortened)
    }
}

/// A stage's summary on top of its list: the big number, the counts, the start button; and when some
/// entries have every question right, the offer to move them on. Same as summaryHtml() on the page.
struct StageSummary: View {
    let stage: Stage
    let onReady: (String) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        let mine = model.inStage(stage), queue = model.quizQueue(stage)
        let ready = mine.filter { model.advanceReady($0) }
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(stage == .review ? queue.count : mine.count)").font(Theme.font(52, .black)).foregroundStyle(Theme.ink)
                Text(caption(mine, queue)).font(Theme.font(17, .bold)).foregroundStyle(Theme.ink2)
            }
            if stage == .review {
                let p = model.reviewPlan()
                Text("今天到期 \(p.due.count) · 新加入 \(p.fresh.count)").font(Theme.font(15, .bold)).foregroundStyle(Theme.ink3)
            } else if !mine.isEmpty {
                let by = (0...2).map { g in mine.filter { model.lastGroup($0) == g }.count }
                GeometryReader { g in
                    HStack(spacing: 3) {
                        ForEach(0..<3, id: \.self) { k in
                            if by[k] > 0 {
                                Capsule().fill([Theme.rule, Theme.badInk, Theme.go][k])
                                    .frame(width: max(8, g.size.width * CGFloat(by[k]) / CGFloat(mine.count) - 3))
                            }
                        }
                    }
                }.frame(height: 10)
                Text("没做过 \(by[0]) · 上次没对 \(by[1]) · 上次答对 \(by[2])").font(Theme.font(14, .bold)).foregroundStyle(Theme.ink3)
            }
            Button(queue.isEmpty ? (stage == .review ? "今天没有要复习的" : "还没有考核中的条目")
                   : stage == .review ? "开始复习 \(queue.count) 条 →" : "开始考核 \(queue.count) 题 →") {
                model.run = RunSession(stage: stage, queue: queue.map(\.anchor))
            }
            .buttonStyle(LedgeButtonStyle()).disabled(queue.isEmpty).opacity(queue.isEmpty ? 0.5 : 1)
            if stage == .review {
                Text("先看一遍笔记,再翻面做题(先选词、再打字)。全部答对了下次隔得更久,答错了明天再来;连续答对 \(promoteReps) 次(隔开几天)、例句也都答对过,就自动移到考核。")
                    .font(Theme.font(13, .medium)).foregroundStyle(Theme.ink3)
            }
            if !ready.isEmpty, let nx = stage.next {
                Button { onReady(ready[0].anchor) } label: {
                    Label("\(ready.count) 条的题都答对过了,可以移到\(nx.short)", systemImage: "checkmark.circle.fill")
                        .font(Theme.font(15, .bold)).foregroundStyle(Theme.okInk)
                }.buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 8)
    }

    private func caption(_ mine: [Entry], _ queue: [Entry]) -> String {
        if stage == .test { return "条考核中" }
        return mine.isEmpty ? "条 · 还没有复习中的条目" : queue.isEmpty ? "条 · 今天的都复习完了" : "条 · 今天要复习"
    }
}
