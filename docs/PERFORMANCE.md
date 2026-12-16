# Performance and verification

The first pass addresses blocked input, slow fallback, session recovery, audio ordering and relay pacing. The [roadmap](ROADMAP.md) describes the end-to-end goals. The measurements below come from Swift 6.2.4 on Linux with synthetic inputs. They do not establish a whole-app speedup.

## Stop during a long insert

The [benchmark](../tools/StopBenchmark.swift) enqueues Stop after the first 16 UTF-16 units of a 4,096-character ASCII insert. The baseline reproduces the blocking delay in `c8ee724` on a serial queue. The new path runs the production [InputSequencer](../Packages/OtoniKit/Sources/OtoniCore/InputSequencer.swift) with a synthetic event receiver. The timed interval covers submitting Stop through receiving its signal. Both paths omit network, macOS event injection, Accessibility and Skydive execution.

| Queue test, 30 runs each | Median | p95 | Maximum |
| --- | ---: | ---: | ---: |
| Blocking delay model | 1,054.208 ms | 1,067.377 ms | 1,071.093 ms |
| Scheduled chunks | 0.010 ms | 0.056 ms | 0.211 ms |

The old loop sleeps on the input queue 256 times. The scheduler preserves chunk pacing and makes those waits interruptible. A fast cancellation does not make typing the entire string faster. The sub-millisecond values mostly measure local dispatch overhead. [Raw samples](stop-benchmark.json) include every observation.

## Connection and media

- In the [transport harness](../tools/tests/TransportHarness.swift), a silent direct negotiation requested socket video at 700 ms after authentication. The previous timer was 7 s. Active local negotiation gets 2 s and a connected peer gets 2.5 s to produce a frame. These are fallback deadlines, separate from first-frame time.
- 100 simulated handoffs passed. The harness uses the real connection coordinator with stand-ins for authentication, connectivity, codecs and rendering. It checks reconnect, stale callbacks, cancellation and microphone isolation. It cannot predict the success rate of cellular handoffs.
- **Connection & Controls** measures from the start of the current attempt. Direct readiness comes from the renderer's video size callback, JPEG readiness from a decoded image and H.264 readiness from the display layer. Physical screen latency needs an independent measurement. FPS counts received or decoded frames on the socket paths.
- For adaptive H.264 the host measures elapsed time to acknowledgment. Every 30 samples it can adjust the encoder bitrate and cap outstanding frames. Acknowledgment indicates delivery to the app. It does not indicate display completion. The phone can turn off adaptation for comparison.
- Voice buffering remains active through the 300 ms microphone settling period. Pending chunks drain before new ones, with a 25-second byte budget. The optional smaller packet setting changes packaging only. It cannot shorten Skydive startup.

## Reproduce

From the repository root with Swift 6.2 or later, run the portable checks and the optimized benchmark separately.

```sh
OTONI_TEST_HANDOFFS=100 tools/check-controls.sh
tools/check-controls.sh bench 30
```

The portable checks parse both apps, compile a dependency-free subset of OtoniCore, run its 22 tests and exercise HostConnection with the transport harness. They do not type-check SwiftUI or Apple media APIs. The relay typecheck and all 21 local end-to-end tests passed independently. See the [relay setup](../server/README.md).

## Before distribution

1. Run `tools/check-apple.sh` on a Mac with Xcode 26+. It runs the full Swift package tests and unsigned builds of the Mac app and iOS Simulator target. These checks remain outstanding.
2. On a paired test Mac with an empty text document, enable `OTONI_PERF=1` in Debug. Compare the host's `stop_queue_us` log with visible Stop behavior. Check that canceling midway leaves no later characters or Return. Repeat with emoji and a modifier shortcut.
3. Test direct WebRTC, H.264 through the relay and Low Data JPEG. In a Debug build, use `OTONI_FORCE_GLANCE=1` on the Mac for a stalled offer or `debugOnlyRoute` on the phone for a specific route. Test idle display attachment, rotation, display removal, failed permissions and old/new peer combinations.
4. Change networks while speaking and dragging. Confirm a single button release, no resumed mic, no stale frame and no replayed action. Interrupt and restart voice during startup. Use synthetic audio markers to measure order and playout time.
5. Verify physical keyboard focus and local shortcuts, secondary click, scrolling, pointer alignment, VoiceOver and Dynamic Type. Run the [device matrix](ROADMAP.md#verification-and-rollout) before claiming latency, energy, direct success or usability targets.

On-device speech recognition, a Watch companion and system Shortcuts remain future work. No relay deployment or signing configuration is required for the portable checks.
