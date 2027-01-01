import AppKit

// Runs both sides of a study room in one app.

/// `Courseware --check-room -data … -vault … -root … -mute 1`: two people in one room over the real connection, watching the same lecture.
@MainActor func roomCheck() {
    Task { @MainActor in
        var bad = 0
        func ok(_ n: String, _ v: Bool, _ more: String = "") {
            print(v ? "  ok   \(n)" : "  FAIL \(n) \(more)")
            if !v { bad += 1 }
        }
        @MainActor func until(_ s: Double, _ f: @MainActor () -> Bool) async -> Bool {
            for _ in 0..<Int(s * 10) {
                if f() { return true }
                try? await Task.sleep(for: .milliseconds(100))
            }
            return f()
        }
        // each side: a library, a player and a room, with the lesson screen's loading done by hand
        @MainActor struct Side { let lib = Library(), player = Player(), room = Room() }
        let a = Side(), b = Side()
        for s in [a, b] {
            s.room.lib = s.lib
            s.room.player = s.player
        }
        let screens = Timer(timeInterval: 0.1, repeats: true) { _ in
            MainActor.assumeIsolated {
                for s in [a, b] {
                    if case .lesson(let id) = s.lib.route, s.player.owner != id, let v = s.lib.lessons[id]?.video {
                        s.player.load(v, for: id, at: s.lib.target?.time ?? 0, from: .file, play: s.lib.target != nil)
                        s.lib.target = nil
                    }
                }
            }
        }
        RunLoop.main.add(screens, forMode: .common)
        a.room.start("Asha")
        ok("a room opens", await until(12) { a.room.phase == .live }, "\(a.room.phase)")
        b.room.join(" " + a.room.code.uppercased() + " ", "Ben")
        ok(
            "a friend joins with the code",
            await until(15) { b.room.phase == .live && a.room.people == ["Ben"] && b.room.people == ["Asha"] },
            "\(b.room.phase) \(a.room.people) \(b.room.people)")
        let l = a.lib.lessons["15.401/part-i-of-present-value-relations"]!
        a.lib.open(l.id, Target(time: 600))
        ok(
            "pressing play starts it for both",
            await until(8) {
                b.player.owner == l.id && b.player.playing && abs(a.player.time - b.player.time) < 1.5 && b.player.time > 600
            }, "\(a.player.time) \(b.player.time) \(b.player.playing)")
        try? await Task.sleep(for: .seconds(4))
        ok(
            "still in step after a few seconds", abs(a.player.time - b.player.time) < 1.2 && a.player.playing && b.player.playing,
            "\(a.player.time) \(b.player.time)")
        b.player.stop()
        ok("the friend's pause pauses both", await until(4) { !a.player.playing && !b.player.playing })
        try? await Task.sleep(for: .seconds(2))
        ok("and it stays paused", !a.player.playing && !b.player.playing)
        b.player.play()
        ok("play again", await until(4) { a.player.playing && b.player.playing })
        try? await Task.sleep(for: .seconds(2.5))
        b.player.seek(1800)
        ok(
            "the friend's skip moves both", await until(5) { a.player.time > 1800 && abs(a.player.time - b.player.time) < 1.5 },
            "\(a.player.time) \(b.player.time)")
        try? await Task.sleep(for: .seconds(2.5))
        a.player.setRate(1.5)
        ok("speed is shared", await until(4) { b.player.rate == 1.5 })
        try? await Task.sleep(for: .seconds(4))
        ok("in step at 1.5x", abs(a.player.time - b.player.time) < 1.8, "\(a.player.time) \(b.player.time)")
        a.room.share(call: Room.callLink("join me https://meet.google.com/abc-defg-hij ok"))
        ok(
            "the call link reaches everyone",
            await until(4) { b.room.call?.absoluteString == "https://meet.google.com/abc-defg-hij" })
        ok(
            "other links are refused",
            Room.callLink("https://evil.example/meet.google.com") == nil
                && Room.callLink("https://meet.google.com.evil.example/x") == nil)
        b.player.close(b.player.owner)
        b.lib.route = .home
        try? await Task.sleep(for: .seconds(2))
        ok("looking elsewhere doesn't stop the group", a.player.playing && !b.room.following)
        b.room.rejoin()
        ok(
            "returning catches up", await until(8) { b.player.playing && abs(a.player.time - b.player.time) < 2 },
            "\(a.player.time) \(b.player.time)")
        a.room.leave()
        ok(
            "ending the room tells the friend", await until(12) { if case .ended = b.room.phase { true } else { false } },
            "\(b.room.phase)")
        let c = Side()
        c.room.lib = c.lib
        c.room.player = c.player
        c.room.join("zzzz-zzzz", "Cy")
        _ = await until(15) { if case .ended = c.room.phase { true } else { false } }
        if case .ended(let w) = c.room.phase {
            ok("a wrong code says so", w.contains("no open room"), w)
        } else {
            ok("a wrong code says so", false)
        }
        for s in [a, b] { s.player.stop() }
        print(bad == 0 ? "room: no problems" : "room: \(bad) PROBLEMS")
        exit(bad == 0 ? 0 : 1)
    }
}
