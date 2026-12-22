# Brim performance and Touch Bar comparison

19 December 2026 · Apple silicon Mac · macOS 27 · Standard Touch Bar

**Result.** The installed release averaged **0.84% CPU** and used **38–39 MB** across three closed-panel windows. Memory met the proposed 100 MB idle target. CPU exceeded the 0.5% goal. The earlier sustained rendering spike did not recur during the final samples. The available evidence does not isolate its trigger.

## Pock as the Touch Bar benchmark

[Pock’s official widget guide](https://pock.app/) describes six default widgets and configurable placement. The comparison below uses those documented controls and Brim’s local implementation. Pock was absent from both Applications folders and Spotlight. Its CPU, memory, energy and response times remain unmeasured.

| Task | Pock | Brim | Recommendation |
| --- | --- | --- | --- |
| Change volume or brightness | Slide or hold to reveal a slider | Slide directly or tap for a slider | Keep direct sliding. Compare accidental taps and one-handed operation on hardware. |
| Control music | Tap to toggle, swipe for previous or next | Play/pause button, title when provided by macOS, track controls in the music panel | Test horizontal track swipes on the title area without moving adjacent controls. |
| Check status | Configurable time, battery and Wi-Fi | Stacked date and time, battery ring, charging animation and clickable status menu | Offer per-item visibility before adding more icons. |
| Change placement | Reorder widgets | Standard and Simple presets with fixed positions | Prototype rearranging groups while keeping the current layout as the default. |
| Return to system controls | Escape widget | Escape, hand back to the active app and restore via the mascot | Verify transitions, accessibility and polling suspension together. |
| Launch apps and see weather | Dock with badges and windows, weather widget | No equivalent widgets | Keep these optional in future scope to preserve space for quotas. |
| Check AI usage | No quota widget listed among the six defaults | Claude, Grok Bot, Gemini Neon and Codex | Keep stale and missing readings distinct from exhausted quotas. |

**Next usability test.** Try track swipes first. Measure successful first attempts, incorrect track changes and time to complete the task. Test short and long titles, both Brim layouts and the absence of a title.

## Brim measurements

The baseline was the previously installed Brim on the same Mac. The source baseline was `ba35a55`. Subsequent rows represent local release builds. The measurements cover the main Brim process. A separately running recognition helper or media helper would need separate accounting.

| Build and sampling window | CPU mean | Memory during sample | Observations |
| --- | ---: | ---: | --- |
| Existing installation | 5.63% | 104–105 MB | Process already running. No matching cold launch measurement. |
| First pass after launch settled | 0.35% | 138 MB | Peak physical footprint reached 1.3 GB. |
| Chunked scanner, before panel animation fix | 39.18% | 42 MB | Sample started about 42 seconds after launch. SwiftUI layout and Core Animation were active with no visible Brim panel. |
| Final build, panel visible at start | 1.78% | 36–43 MB | Three consecutive windows beginning about 35 seconds after launch, while charging. |
| Final build, first closed-panel check | 0.88% | 37 MB | Subsequent samples during a reopen check averaged 1.90% and 0.18%. |
| Final build, closed panel | 0.84% | 38–39 MB | Three 12-second windows averaged 1.50%, 0.37% and 0.65%. The highest two-second reading was 6.9%. |

The final process reached a peak physical footprint of 72.9 MB according to `vmmap`. The 1.3 GB observation came from the intermediate build before the scanner change. Both peaks include the app’s other startup work.

The two earlier idle windows had different process ages. Playback, charging, panel visibility and background sync were not controlled throughout. Use the samples as observations. They cannot establish battery life or attribute the entire CPU difference to any single change.

### Isolated activity scanner

The scanner previously read each log’s remaining contents in one operation. It now reads up to 1 MiB per chunk and drains temporary objects between chunks. A single unusually long unfinished line can still require additional memory. Partial records are retried on the next scan.

| Same synthetic workload | Old scanner | New scanner |
| --- | ---: | ---: |
| Peak footprint | 160.2 MiB | 9.0 MiB |
| Wall time, one run | 1.66 s | 1.54 s |
| Token total | 24,576 | 24,576 |

Peak footprint fell **94.4%** in this isolated test. Both versions were compiled with `swiftc -O`, pointed at the same temporary log and measured with `/usr/bin/time -l`. The fixture contained 8,192 unique assistant records, each with 8 KiB of synthetic text and three input tokens. One timing run is insufficient to infer a reliable speed improvement.

### Background work and privacy

| Area | Before | Updated behavior |
| --- | --- | --- |
| Touch Bar | Rebuilt four chips every five seconds | Reuses each image until its data, formatted reset label or layout changes. Stops control polling when minimized. |
| Usage panel | Repeating refresh animation could remain attached to the view | The animation exists only during an open-panel sync. The content view hides after collapse. |
| Music | Hidden views scheduled progress and lyric updates | Schedules follow visibility and playback. |
| Calendar | Overlapping day and alert queries | Shares one query per check and publishes changed day lists. Preserves the 30-second cadence and EventKit notifications. |
| Usage | Repeated panel and wake events could rescan activity | Reuses activity results for up to a minute on automatic checks. Manual refresh still works. Provider checks retain the three-minute schedule and five-minute freshness threshold. |
| Screen sharing | Polled every second even with automatic hiding disabled | Stops polling when automatic hiding is disabled. |
| Voice | Benchmark recording was enabled locally | Disabled on this Mac. Existing recordings remain. Whisper still loads on demand. |

### Verification and limits

- The installer built the release with the macOS 26 SDK. The installed app passed signature verification. All 19 regression scripts passed, including new chip caching, playback scheduling and log boundary tests.
- A focus request brought the panel back onscreen. It was offscreen again after dismissal. The charging state was active during the first final-build sample. No idle Whisper server was detected.
- Physical Touch Bar gestures, microphone input, external calendar delivery, live screen sharing, battery runtime and eight-hour memory stability remain unverified in this pass. No Pock runtime data was collected.

### Repeatable comparison with Pock

1. Run one app at a time on the same Mac with the same power source, brightness and playback state. Match Escape, clock, battery, media, volume and brightness where possible. Report extra active services separately.
2. Record launch peak with `vmmap -summary <pid>`. Allow startup work to finish. Close panels, record the app version and sample each process with `top -l 7 -s 2 -pid <pid> -stats pid,command,cpu,mem,power,idlew`. Discard the initial CPU reading and average the next six. Include helper processes separately.
3. Repeat at least three times in alternating order for idle, music playback, charging and minimized states. Include a longer run spanning multiple refresh cycles. Compare median CPU, memory, wakeups and Energy Impact under matched conditions.
4. Check volume and brightness gestures, media changes, panel reopening, charging transitions and return to native controls on hardware. Record failures separately from performance. An eight-hour memory check and a battery rundown require separate sessions.
