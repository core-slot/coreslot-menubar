import CoreslotKit
import Foundation
import Testing
@testable import CoreslotMenubar

@MainActor @Suite struct WatchLineTests {
    private func watch(_ fake: FakeCoreslot, _ change: [String: Any]) {
        fake.edit { raw in var w = raw["watch"] as! [String: Any]; w.merge(change) { $1 }; raw["watch"] = w }
    }

    // Mutation: show the mode asked for while the call settles; after the refused switch it reads
    // on, red. Mutation: clear `watchAsked` when the call ends; the switch is enabled before the
    // reading, red.
    @Test func theSwitchShowsTheModeStatusGivesNeverTheOneAsked() async {
        let fake = FakeCoreslot()
        watch(fake, ["mode": "observe", "mode_source": "override", "protecting": false, "reason": "observe mode logs what it would stop and stops nothing"])
        fake.answer("watch", 75, stderr: "coreslot: watch: the state directory cannot be written\n")
        let store = fake.store()
        await store.readOnce()
        #expect(store.live!.watch == WatchLine(title: "Watching only.", text: "It logs what it would stop and stops nothing. (switched by hand)", enforcing: false, switching: false))
        await store.setWatch(enforce: true)
        #expect(fake.calls == [["watch", "enforce"]])
        #expect(store.live!.watch.enforcing == false && store.live!.watch.switching)
        #expect(store.live!.failure == "coreslot: watch: the state directory cannot be written")
        await store.readOnce()
        #expect(store.live!.watch.enforcing == false && !store.live!.watch.switching)
    }

    // Mutation: keep what was pending across a new choice in Settings; the call's answer is
    // dropped, so the switch would stay disabled, red.
    @Test func aNewChoiceInSettingsDropsWhatWasPending() async {
        let store = FakeCoreslot().store()
        await store.readOnce()
        (store.watchAsked, store.starting) = (WatchAsk(enforce: true), ["x"])
        store.choose(binary: nil)
        #expect(store.watchAsked == nil && store.starting.isEmpty)
    }

    // Mutation: switch off without asking; the call is made and nothing is asked, red.
    @Test func turningItOffAsksFirst() async {
        let fake = FakeCoreslot()
        let store = fake.store()
        var asked: [String] = []
        store.ask = { title, _, _ in asked.append(title); return false }
        await store.readOnce()
        await store.setWatch(enforce: false)
        #expect(asked == ["Stop protecting the Mac?"] && fake.calls.isEmpty && !store.live!.watch.switching)
    }

    // Mutation: drop the do-not-stop case; the reason is said as coreslot's text, red.
    // Mutation: title a reason the app has no words for "Protecting when needed."; red.
    // Mutation: name `next_victim`'s asked need instead of its reservation; "8.0 GiB", red.
    @Test func theLineInEachMode() async {
        let fake = FakeCoreslot()
        let store = fake.store()
        await store.readOnce()
        #expect(store.live!.watch.title == "Protecting." && store.live!.watch.text == "Next to stop if memory runs out: check (4.2 GiB).")
        watch(fake, ["level": "red", "protecting": false, "next_victim": "",
                     "reason": "a round can stop no running command: each is the oldest, still learning, never stopped or marked do-not-stop"])
        await store.readOnce()
        #expect(store.live!.watch.title == "Not protecting:" && store.live!.watch.text == "nothing to stop — every job is marked do-not-stop or too old")
        watch(fake, ["reason": "a reason a newer coreslot gives"])
        await store.readOnce()
        #expect(store.live!.watch.title == "Not protecting:" && store.live!.watch.text == "a reason a newer coreslot gives")
        watch(fake, ["mode": "observe", "mode_source": "config", "next_victim": "01794599400000000000-0000041001-000004-check_web-app"])
        await store.readOnce()
        #expect(store.live!.watch.text == "It logs what it would stop and stops nothing. It would stop check now. (set in config.toml)")
    }

    // Mutation: count every ticket; the dead one is counted, red. Mutation: show 0; red.
    // Mutation: count with the setting off; red.
    @Test func theCountBesideTheGlyph() async {
        let fake = FakeCoreslot()
        fake.edit("tickets", 1, ["state": "stalled"])
        fake.edit("tickets", 2, ["state": "dead", "position": 0])
        let store = fake.store()
        await store.readOnce()
        #expect(store.waitingCount == nil)
        store.showsWaitingCount = true
        #expect(store.waitingCount == 2)
        #expect(MenuBarIcon.words(.waiting(fill: 1), count: store.waitingCount) == "coreslot: commands waiting, 2 jobs waiting")
        fake.edit("tickets", 0, ["state": "dead", "position": 0])
        fake.edit("tickets", 1, ["state": "dead", "position": 0])
        await store.readOnce()
        #expect(store.waitingCount == nil)
    }
}
