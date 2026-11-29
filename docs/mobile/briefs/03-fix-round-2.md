# Brief 03 — fix round 2 (for whisper-pi): `DictationControllerTest` only

Round 2 result: production fixes 2, 3 and 4 are correct. Thanks. JVM run: **58 tests, 6 failures**, all in
`DictationControllerTest`, all caused by how the tests drive virtual time. Do NOT touch production code.
Write only `android/app/src/test/java/com/game/whisper/core/DictationControllerTest.kt` (+ a line in NOTES.md).

Failing: happy path, empty transcript, mic unavailable, stt failure, http failure, inserting-before-sink.

## Cause (verified by the lead)
1. **`advanceUntilIdle()` also runs the message-clear timer.** `showMessage()` launches
   `delay(4_000)` / `delay(1_500)` then sets `Idle`. `advanceUntilIdle()` runs every pending task,
   **including delayed ones, by skipping virtual time**. So when the test reads `state.value`, the message
   has already been cleared to `Idle`. The same applies to the `MIC_BUSY` test.
2. **The happy-path `runCurrent()` loop can never see `Transcribing`.** `ioDispatcher` is the same
   `StandardTestDispatcher(testScheduler)` and `FakeStt.transcribe` never suspends, so one `runCurrent()`
   runs the whole job: `Transcribing → Inserting → Idle`. A poll of `state.value` only sees the end.

## Fix recipe
- To check a message, run the work and **not** the timer: use `runCurrent()` (repeat 2–3 times or loop
  while the state is `Recording`/`Transcribing`/`Cleaning`, max 10). Do not use `advanceUntilIdle()`. Assert the
  `Message`, then `advanceTimeBy(4_001)` (or `1_501`) + `runCurrent()` and assert `Idle`.
  Also assert it is NOT `Idle` at `advanceTimeBy(3_999)`, so the 4 s duration itself is pinned.
- To check the sequence of states, **record them with a collector** instead of polling:
  ```kotlin
  val seen = mutableListOf<DictationState>()
  backgroundScope.launch(UnconfinedTestDispatcher(testScheduler)) { subject.state.collect { seen += it } }
  ```
  An unconfined collector receives every assignment as it happens. Then assert on `seen` with the
  `Recording(level)` entries collapsed (level updates repeat), e.g. map each state to its class simple name
  and drop consecutive duplicates. Expected: `Idle, Recording, Transcribing, Inserting, Idle`.
  Use the same collector for "inserting state is published before the text goes into the sink" (have
  `FakeSink.insert` record `seen.last()` at call time).
- Imports: `kotlinx.coroutines.test.UnconfinedTestDispatcher`, `kotlinx.coroutines.launch`.
  `backgroundScope` is a property of `TestScope` in coroutines-test 1.8.1.

## Before you reply
For EACH of the 6 tests, write in NOTES.md (Round 3 section) a 3-line trace: what runs on `runCurrent()`,
what the state is at each assert, and why the assert holds. Last round the tests were reported as checked
but 6 contradicted the scheduler's behaviour. The trace is how you check it without a runner.

## Done when
Reply with the 6 test names and, for each, the production line whose breaking it would catch.
