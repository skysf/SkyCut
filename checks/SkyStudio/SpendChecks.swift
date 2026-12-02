import Foundation

// 积分的每日上限和按天的账（SkyStudioSpendStore，收费方案第 6 刀）：默认 1,000 积分、额度内照做 / 超了不做（2026-11-01 起是硬上限）、记账和退回按那一天、
// 上限夹在 0 到 100 万之间取整、存下来再读回来一样；积分怎么写（整数不带小数，不是整数留一位）。

@MainActor
func runSpendChecks() {
    let scratch = ScratchDefaults("spend-checks")
    defer { scratch.remove() }
    let defaults = scratch.defaults

    let store = SkyStudioSpendStore(defaults: defaults)
    let day = moment()
    checkEqual(store.dailyLimit, 1_000, "the daily limit starts at 1,000 credits (about the old $10 fal default)")
    checkEqual(store.decide(credits: 455, now: day), .allow, "within the limit: go ahead")
    store.record(455, now: day)
    checkEqual(store.spentToday(now: day), 455, "recorded on that day")
    checkEqual(store.decide(credits: 545, now: day), .allow, "exactly up to the limit: still inside")
    checkEqual(store.decide(credits: 600, now: day), .overLimit(spent: 455, estimate: 600, limit: 1_000), "over the limit: blocked, saying how far")
    checkEqual(store.spentToday(now: day.addingTimeInterval(2 * 86_400)), 0, "another day starts at nothing")
    store.refund(455, on: day)
    checkEqual(store.spentToday(now: day), 0, "a refund goes back to the day it was recorded")
    store.refund(100, on: day)
    checkEqual(store.spentToday(now: day), 0, "never below nothing")

    store.setDailyLimit(-5)
    checkEqual(store.dailyLimit, 0, "a negative limit is 0 (paid work paused)")
    store.setDailyLimit(2_000_000)
    checkEqual(store.dailyLimit, 1_000_000, "at most a million")
    store.setDailyLimit(1_234.4)
    checkEqual(store.dailyLimit, 1_234, "whole credits")
    store.setDailyLimit(.nan)
    checkEqual(store.dailyLimit, 1_000, "not a number: back to the default")
    store.setDailyLimit(1_500)
    store.record(12.5, now: day)
    let reloaded = SkyStudioSpendStore(defaults: defaults)
    checkEqual(reloaded.dailyLimit, 1_500, "the limit is kept")
    checkEqual(reloaded.spentToday(now: day), 12.5, "the ledger is kept")

    checkEqual(SkyStudioCredits.text(455), "455", "whole credits have no decimals")
    checkEqual(SkyStudioCredits.text(1.4), "1.4", "otherwise one decimal")
    checkEqual(SkyStudioCredits.amount(1), "1 Sky Studio credit", "one credit is singular (SMK580)")
    checkEqual(SkyStudioCredits.amount(2.5), "2.5 Sky Studio credits", "any other amount is plural")
    checkEqual(SkyStudioCredits.number(2.04), 2.0, "the AI gets one decimal")
    store.setDailyLimit(0)
    check(SkyStudioJobGate.reserveReplacement(credits: 8, approvedCeiling: 20, store: store) == nil, "even an approved replacement cannot bypass a zero hard daily budget")
    store.setDailyLimit(1_000)
    let beforeReplacement = store.spentToday()
    if let reservation = SkyStudioJobGate.reserveReplacement(credits: 8, approvedCeiling: 20, store: store) {
        checkEqual(store.spentToday(), beforeReplacement + 8, "a cheaper authorized replacement reuses the approved ceiling within the hard daily budget")
        var held = SkyStudioHeldCredits(reservation, store: store)
        held.refund(); held.refund()
        checkEqual(store.spentToday(), beforeReplacement, "a replacement's local reservation can be refunded only once")
    } else { check(false, "replacement within the approved ceiling can be reserved") }
    check(SkyStudioJobGate.reserveReplacement(credits: 21, approvedCeiling: 20, store: store) == nil, "a more expensive replacement requires new approval")
    check(SkyStudioJobGate.reserveReplacement(credits: .nan, approvedCeiling: 20, store: store) == nil, "an invalid replacement price is refused")
    acrossMidnightChecks()
}

/// One moment for the check, the booking and the refund's day (MSG1 review, 2026-11-25): a reservation made a second before midnight
/// and refunded after it goes back to its own day. Before, the booking and the reservation's day each read the clock, so a refund
/// of yesterday's 60 could take today's 80 down to 20 and let 50 more through under a limit of 100.
@MainActor
private func acrossMidnightChecks() {
    let scratch = ScratchDefaults("spend-midnight-checks")
    defer { scratch.remove() }
    let store = SkyStudioSpendStore(defaults: scratch.defaults)
    store.setDailyLimit(100)
    let calendar = Calendar.current
    let midnight = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: moment())!)
    let late = midnight.addingTimeInterval(-1), early = midnight.addingTimeInterval(1)
    guard let yesterday = SkyStudioJobGate.reserveWithoutAsking(credits: 60, store: store, now: late),
          let today = SkyStudioJobGate.reserveWithoutAsking(credits: 80, store: store, now: early) else {
        check(false, "both reservations fit their own day"); return
    }
    checkEqual(yesterday.day, late, "the reservation remembers the moment it was booked on")
    checkEqual(today.day, early, "and so does the next day's")
    var held = SkyStudioHeldCredits(yesterday, store: store)
    held.refund()
    checkEqual(store.spentToday(now: late), 0, "the refund goes back to the day it was booked")
    checkEqual(store.spentToday(now: early), 80, "the next day's spending is untouched")
    checkEqual(store.decide(credits: 50, now: early), .overLimit(spent: 80, estimate: 50, limit: 100), "and its limit still holds")
    let access = AIAccessStore(defaults: scratch.defaults)
    if case .reserved(let asked)? = try? SkyStudioJobGate.decide(credits: 10, summary: "Draft", identity: "midnight", args: AIToolArguments([:]),
                                                                 store: store, access: access, now: late) {
        checkEqual(asked.day, late, "the AI's reservation is booked and remembered on the same moment")
        checkEqual(store.spentToday(now: late), 10, "on that moment's day")
    } else { check(false, "a draft within the limit is reserved") }
    timeZoneSwitchChecks()
}

/// A refund reuses the day key recorded at booking (MSG1 review, 2026-11-25): book 60 a second before Shanghai's midnight and 80 a
/// second after, switch the Mac to Tokyo (an hour ahead), refund the 60. It goes back to its own day; before, the refund worked the
/// day out again in Tokyo time, cut the next day's 80 to 20 and let 50 more through under a limit of 100.
@MainActor
private func timeZoneSwitchChecks() {
    let scratch = ScratchDefaults("spend-time-zone-checks")
    let original = NSTimeZone.default
    defer { NSTimeZone.default = original; scratch.remove() }
    NSTimeZone.default = TimeZone(identifier: "Asia/Shanghai")!
    let store = SkyStudioSpendStore(defaults: scratch.defaults)
    store.setDailyLimit(100)
    let calendar = Calendar.current
    let midnight = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: moment())!)
    let late = midnight.addingTimeInterval(-1), early = midnight.addingTimeInterval(1)
    guard let yesterday = SkyStudioJobGate.reserveWithoutAsking(credits: 60, store: store, now: late),
          SkyStudioJobGate.reserveWithoutAsking(credits: 80, store: store, now: early) != nil else {
        check(false, "both reservations fit their own day"); return
    }
    NSTimeZone.default = TimeZone(identifier: "Asia/Tokyo")!
    var held = SkyStudioHeldCredits(yesterday, store: store)
    held.refund()
    check(yesterday.dayKey != nil && store.ledger.days[yesterday.dayKey ?? ""] == nil, "the refund goes back to the day key it was booked on")
    checkEqual(store.ledger.days.values.reduce(0, +), 80, "the next day's 80 is untouched after the time zone changed")
    NSTimeZone.default = TimeZone(identifier: "Asia/Shanghai")!
    checkEqual(store.decide(credits: 50, now: early), .overLimit(spent: 80, estimate: 50, limit: 100), "and its limit still holds")
}
