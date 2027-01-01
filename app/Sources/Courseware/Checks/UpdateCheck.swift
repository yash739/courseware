import AppKit

// Takes a real update from a throwaway repository, start to finish. checks/run.sh updates sets it up.

@MainActor func updateCheck() {
    Task { @MainActor in
        func until(_ s: Double, _ f: () -> Bool) async {
            for _ in 0..<Int(s * 5) where !f() { try? await Task.sleep(for: .milliseconds(200)) }
        }
        let up = Updates.shared
        up.check(asked: true)
        await until(20) { up.stage != .checking }
        print("found: \(up.stage)")
        guard case .ready = up.stage else { exit(1) }
        up.update()
        await until(400) { up.stage != .building }
        print("then: \(up.stage)")
        up.swap()
        exit(up.stage == .built ? 0 : 1)
    }
}
