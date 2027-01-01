import SwiftUI

// The focus timer at the foot of the sidebar.

@MainActor final class Focus: ObservableObject {
    enum Phase: String { case idle, work, rest, over }  // over: work has finished and the break hasn't started
    @Published private(set) var phase = Phase.idle
    @Published private(set) var ends: Date?  // nil while paused
    @Published private(set) var left = 0.0
    private(set) var total = 1.0
    private var timer: Timer?
    weak var lib: Library?
    private func minutes(_ k: String, _ d: Int) -> Double {
        let m = UserDefaults.standard.integer(forKey: k)
        return Double(m > 0 ? m : d) * 60
    }
    func remaining(_ now: Date = Date()) -> Double { max(ends?.timeIntervalSince(now) ?? left, 0) }
    /// Focusing locks every other course until the time is up or you stop. Pausing doesn't unlock them; a break does.
    func start(_ p: Phase, on c: Course? = nil) {
        if p == .work, UserDefaults.standard.object(forKey: "focusLock") as? Bool ?? true {
            lib?.lock(c ?? lib?.current)
        } else {
            lib?.lock(nil)
        }
        total = p == .rest ? minutes("restMinutes", 5) : minutes("focusMinutes", 25)
        phase = p
        left = total
        go()
    }
    private func go() {
        ends = Date().addingTimeInterval(left)
        timer?.invalidate()
        let t = Timer(fire: ends!, interval: 0, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.ring() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    func pause() {
        left = remaining()
        ends = nil
        timer?.invalidate()
    }
    func resume() { go() }
    func stop() {
        timer?.invalidate()
        phase = .idle
        ends = nil
        left = 0
        lib?.lock(nil)
    }
    func ring() {
        if phase == .work {
            lib?.focused()
            lib?.lock(nil)
            phase = .over
        } else {
            phase = .idle
        }
        ends = nil
        left = 0
        if UserDefaults.standard.object(forKey: "focusSound") as? Bool ?? true, !UserDefaults.standard.bool(forKey: "mute") {
            NSSound(named: "Glass")?.play()
        }
        NSApp.requestUserAttention(.informationalRequest)
    }
}

extension Library {
    func focused() {
        objectWillChange.send()
        let k = Self.day(Date())
        saved.focus = (saved.focus ?? [:]).merging([k: 1]) { $0 + $1 }
        save()
    }
}

/// At the foot of the sidebar, on every page.
struct FocusBar: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var focus: Focus
    @AppStorage("focusMinutes") private var work = 25
    @AppStorage("restMinutes") private var rest = 5
    @AppStorage("focusSound") private var sound = true
    @AppStorage("focusLock") private var lock = true
    @State private var options = false
    private var course: Course? { lib.locked.flatMap { id in lib.courses.first { $0.id == id } } }
    var body: some View {
        let today = lib.saved.focus?[Library.day(Date())] ?? 0
        HStack(spacing: 10) {
            // only this small part redraws each second
            TimelineView(.periodic(from: .now, by: focus.ends == nil ? 3600 : 1)) { t in
                let s = focus.remaining(t.date), on = focus.phase == .work || focus.phase == .rest
                HStack(spacing: 10) {
                    ZStack {
                        Circle().stroke(.quaternary, lineWidth: 4)
                        Circle().trim(from: 0, to: on ? s / focus.total : focus.phase == .over ? 1 : 0).stroke(
                            focus.phase == .work ? AnyShapeStyle(.tint) : AnyShapeStyle(.green),
                            style: StrokeStyle(lineWidth: 4, lineCap: .round)
                        ).rotationEffect(.degrees(-90))
                        Image(systemName: focus.phase == .rest || focus.phase == .over ? "cup.and.saucer.fill" : "timer").font(
                            .callout
                        ).foregroundStyle(.secondary)
                    }.frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(on ? clock(s.rounded(.up)) : focus.phase == .over ? "Time for a break" : "Focus").font(
                            .body.weight(.semibold)
                        ).monospacedDigit()
                        Text(
                            on
                                ? (focus.ends == nil
                                    ? "Paused" : focus.phase == .work ? course?.title ?? "Focusing" : "On a break")
                                : focus.phase == .over ? "You did \(work) min" : today > 0 ? "\(today) done today" : "\(work) min"
                        ).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 4)
            switch focus.phase {
            case .idle:
                round("play.fill", lock ? lib.current.map { "Focus on \($0.title)" } ?? "Start focusing" : "Start focusing") {
                    focus.start(.work)
                }
            case .over:
                round("cup.and.saucer.fill", "Start a \(rest) minute break") { focus.start(.rest) }
                round("xmark", "Skip the break") { focus.stop() }
            default:
                if focus.ends == nil {
                    round("play.fill", "Carry on") { focus.resume() }
                } else {
                    round("pause.fill", "Pause") { focus.pause() }
                }
                round("xmark", "Stop") { focus.stop() }
            }
        }
        .padding(.leading, 9).padding(.trailing, 12).frame(height: 54).frame(maxWidth: .infinity).contentShape(Rectangle())
        .onTapGesture { options = true }
        .popover(isPresented: $options, arrowEdge: .trailing) {
            Form {
                Picker("Focus for", selection: $work) {
                    ForEach([15, 20, 25, 30, 45, 60, 90], id: \.self) { Text("\($0) min").tag($0) }
                }
                Picker("Break for", selection: $rest) { ForEach([5, 10, 15, 20], id: \.self) { Text("\($0) min").tag($0) } }
                Toggle("Play a sound at the end", isOn: $sound)
                Toggle("Lock my other courses", isOn: $lock)
                if lock, focus.phase == .idle || focus.phase == .over {
                    Menu("Focus on…") {
                        ForEach(lib.courses) { c in
                            Button(c.title) {
                                options = false
                                focus.start(.work, on: c)
                                lib.route = .course(c.id)
                            }
                        }
                    }
                }
            }.padding(18).frame(width: 270)
        }
        .glassEffect(.regular, in: .capsule).padding(10).animation(Ease.swap, value: focus.phase)
    }
    private func round(_ i: String, _ h: String, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            Image(systemName: i).font(.callout.weight(.semibold)).frame(width: 30, height: 30).background(
                .quaternary, in: Circle()
            ).contentShape(Circle())
        }.buttonStyle(.plain).help(h).accessibilityLabel(h)
    }
}
