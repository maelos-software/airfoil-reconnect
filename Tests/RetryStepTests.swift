func testRetryStep(_ t: inout Runner) {
    for (attempts, patience, pause) in [([1, 5], 3, 3), ([6, 20], 5, 10), ([21, 5000], 50, 10)] as [([Int], Double, Double)] {
        for attempt in attempts {
            let step = RetryStep(attempt: attempt)
            t.equal([step.patience, step.pause], [patience, pause], "retry step: patience and pause of attempt \(attempt)")
        }
    }
    t.equal((1...200).filter { RetryStep.isLogged(attempt: $0) }, Array(1...20) + [60, 120, 180],
            "retry step: logs the first 20 attempts, then every 60th")
}
