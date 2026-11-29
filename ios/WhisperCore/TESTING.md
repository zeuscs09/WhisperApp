# WhisperCore — how these tests were verified in pw-pi's sandbox (brief 09)

`cd ios/WhisperCore && swift test` **does not run here**, but not because of our code:

```
error: 'whispercore': Invalid manifest (...)
sandbox-exec: sandbox_apply: Operation not permitted
```

Swift Package Manager spawns `sandbox-exec` to compile `Package.swift`; the agent
sandbox forbids `sandbox_apply`. Two workarounds were tried and both fail:
`SWIFTPM_DISABLE_SANDBOX=1` (the outer `sandbox-exec` is applied regardless) and
pointing the caches at a repo-local directory (same error). **Please run
`swift test` yourself — it is the authority.**

## What was done instead (no changes to the package to accommodate it)

1. `swiftc -typecheck` of `Sources/WhisperCore/*.swift` (module compiles clean, Swift 5
   language mode, macOS 14 target).
2. The test files were compiled against a **throwaway copy** that replaced
   `import XCTest` with ~40 lines of stand-in assertions (XCTest's framework binary is
   not linkable outside a test bundle). The copies lived in a scratch directory that
   has been deleted; nothing in `Tests/` depends on them.
3. That binary was run: **59 tests, 148 assertions, 0 failures**.
4. Mutation check: 16 single-line breakages in the production files, one at a time,
   re-running the suite each time. Every one was caught (see NOTES.md for the table).

## Traps this sandbox run exposed (all fixed in the tests/controller)

- `Task.yield()` is not enough to let queued main-actor tasks run. The status timer
  task needs its own turn, so `settle()` yields several times, and assertions about
  the injected `sleep` happen *after* `settle()`. Reading it immediately after
  `start()`/`stop()` saw an empty list.
- A fake `sleep` captured as a **struct member** is copied by the escaping closure, so
  the test observed a different instance. `FakeSleeper` is a class.
- `Task.isCancelled` inside a `@MainActor` closure that awaits an external `sleep` is
  not a reliable "this timer was superseded" test after the await. The controller now
  uses a generation counter, and a test covers it.
