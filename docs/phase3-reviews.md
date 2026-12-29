# Phase 3: fan reliability reviews

Reviewed against ThermoControl `cf94c65`, including the existing peer authentication,
daemon lock order, command pump, SMC caches, M6 keys, and AppKit status-item/popover.
Tests below cover software decisions, not firmware behavior.

## [#72 — Report rejected SMC reset writes](https://github.com/ProducerGuy/ThermalForge/pull/72)

**Summary:** Report the first rejected SMC write, attempt the other fans and `Ftst`,
and don't zero a target when the corresponding manual-mode write fails.

**Findings:** Better than #30, but an acknowledged mode write is not proof of
handback. There is no reason to write zero to a target during release; it can be
unsafe if firmware mode has not changed yet. Upstream had no rejection tests.

**Verdict: ported-with-fixes.** Write only the mode and `Ftst` keys. Keep trying
the other keys after a rejection. The integrated reset path checks real mode and
`Ftst` readback before the daemon drops ownership; the brief verification retries
are bounded. Stub tests cover partial success, `Ftst` failure and readback.

## [#30 — Surface failed reset writes](https://github.com/ProducerGuy/ThermalForge/pull/30)

**Summary:** Report failures to write fan mode or `Ftst`, retaining best-effort
target clearing.

**Findings:** Writes a zero target even after the corresponding mode write fails.
That can stop a fan left in manual mode. No regression test covers that sequence.

**Verdict: skipped.** Superseded by the safer #72 port; no #30 code brought over.

## [#73 — Confirm sustained cold before fan release](https://github.com/ProducerGuy/ThermalForge/pull/73)

**Summary:** Hold the fans at or ramp them toward minimum before handing control
back to Apple after five seconds below the stop threshold.

**Findings:** The upstream tick-count tests exercise threshold dips but miss
timer stalls, an unreadable temperature, profile changes and failed handback.
Upstream clears local control state on submission, not on completion.

**Verdict: ported-with-fixes.** Use elapsed monotonic time and require fresh,
valid cold samples; reset on gaps, wake, profile changes and safety engagement.
Automatic release is app-owned only. Confirm mode and `Ftst` before declaring
idle; retry on continued cold and reassert the fan target if heat returns. Tests
cover the threshold, interruption, missing samples and the full time window.
#48 uses the same logic for Smart cooldown.

## [#76 — Confirm Apple Default against hardware](https://github.com/ProducerGuy/ThermalForge/pull/76)

**Summary:** Watch for a late manual re-pin after selecting a hands-off profile.

**Findings:** Good scripted cases for late/manual, clean/auto and expiry. But
the watch counts only successful ticks, doesn't check `Ftst`, and its automatic
reset can race a new CLI hold. The fork already has an ordered explicit reset
that must remain the only UI action that can take over a CLI hold.

**Verdict: ported-with-fixes.** Keep the explicit reset and verify readback
before dropping daemon ownership. Watch for ten elapsed seconds, at most once
per second, including after an initial auto reading. Automatic retries use a
distinct daemon verb that checks app ownership under the write lock; a new CLI
hold wins. The watchdog and thermal floor also recheck ownership under that
lock, so a stale decision can't undo a newer reset or takeover. Tests cover
the timing, readback and separate wire verb; hardware confirmation is pending.
Use matching 0.3.0 app and daemon builds for the new verb.

## [#77 — Drain the fan pipeline before quit](https://github.com/ProducerGuy/ThermalForge/pull/77)

**Summary:** Stop monitor submissions, drain the command pump, then release
app-owned control.

**Findings:** The barrier addresses pending and in-flight commands, but upstream
blocks the main thread and checks daemon ownership in a separate request. A CLI
hold could begin between that check and reset. Upstream tests don't cover a
late submission during shutdown.

**Verdict: ported-with-fixes.** Use AppKit's deferred termination callback,
stop monitoring and heartbeats, close pump submissions, and perform the atomic
app-only release off-main after draining. Log a release failure and leave the
watchdog as fallback. The pump test blocks an in-flight write and verifies
pending order, final release and late-submit rejection. Force quit and an
unresponsive daemon still rely on the watchdog.

## [#74 — Rate-limit anomaly reporting](https://github.com/ProducerGuy/ThermalForge/pull/74)

**Summary:** Allow one diagnostic spike/drop report per 60 seconds and collapse
consecutive identical process snapshots in its dump.

**Findings:** No fan writes and no change to the safety override or daemon floor.
Upstream uses wall-clock time and charges cooldown for a report that calibration
suppressed. Its threshold, cooldown and rolling-history tests are useful.

**Verdict: ported-with-fixes.** Use monotonic time, keep history warm without
charging cooldown during calibration, and discard invalid samples. Retained
threshold/cooldown coverage and added a calibration regression.

## [#75 — Reduce routine UI publication to 1 Hz](https://github.com/ProducerGuy/ThermalForge/pull/75)

**Summary:** Publish routine telemetry once a second; publish profile and
monitor state changes on the next successful monitor tick.

**Findings:** The upstream `MenuBarExtra` diagnosis doesn't apply to this fork's
AppKit status item. The cadence change still reduces panel updates. Upstream's
tick counter resets on profile selection, so an unchanged visible identity can
delay publication. Tests cover timing and visible transitions, not AppKit.

**Verdict: ported-with-fixes.** Use a monotonic gate independent of the profile
tick counter. Keep the existing status item, popover and rendering unchanged.
Neither SMC sampling nor the fan-control loop is slowed.

## [#69 — Slow first manual acquisition](https://github.com/ProducerGuy/ThermalForge/pull/69)

**Summary:** Give hardware verbs longer client timeouts and split the server's
body, processing and reply deadlines.

**Findings:** The false `closed` failure is credible: acquisition can outlast the
two-second client read timeout. The processing timer is dispatched on the
serial queue blocked by the handler, including its wait for `smcLock`; it
cannot bound that work. A timed-out caller still cannot tell whether its write
was applied later. The slow-handler and stalled-body tests establish useful
framing behavior, but not queued-write expiry, watchdog responsiveness under
contention, or the real acquisition path.

**Verdict: skipped.** No transport timeout changes. This needs explicit
request admission/expiry semantics and slow-acquisition coverage, not just
larger timeouts. First acquisition on M1–M4 remains a hardware check.

## [#48 — Fan recovery after sleep and cooldown](https://github.com/ProducerGuy/ThermalForge/pull/48)

**Summary:** Recompute supervised app fan targets after wake, preserve deliberate
CLI holds, and let Smart ramp down to minimum in its cooldown band.

**Findings:** A delayed CLI replay captures a command and can reapply it after a
reset or takeover. Unbounded Silent resets can fight external control. The
immediate Smart release would undo #73's sustained-cold protection. No upstream
regression tests cover wake-time ownership.

**Verdict: ported-with-fixes.** Preserve wake-time SMC inventory invalidation.
Revalidate a delayed CLI replay under the SMC lock and replay max if the
thermal floor is suspended. Refresh the app's fan output and discard pre-sleep
Smart rate history without replaying a stale app command in the daemon. Smart
uses the #73 cold gate and #76's ownership-checked release. Added a replay
policy test for release, replacement, takeover and safety suspension.

## [#37 — Smart responsiveness on newer Apple Silicon](https://github.com/ProducerGuy/ThermalForge/pull/37)

**Summary:** Both commits reduce Smart traffic and change its sensor and
menu behavior.

**Findings:** The fork's #80/#70 ports (`d096c5c`, `b616b78`) already avoid repeated
SMC metadata and absent-key probes. The command pump and heartbeat already run
off-main; #75 covers UI publication, and the Phase 2 AppKit popover replaces
both `MenuBarExtra` styles. Using a cached one-second reading, excluding per-core
CPU sensors whenever aggregates exist, or smoothing the raw safety peak could
delay or hide real heat. The upstream command limiter is useful, but it does not
have tests for pacing and minimum-RPM engagement.

**Verdict: ported-with-fixes.** Port just Smart write pacing and direct
minimum-RPM engagement. Keep fresh raw safety samples at the existing cadence
and leave the sensor set, heartbeat and panel alone. Tests cover the half-second
write interval and ramp steps. Both upstream commits use an unlinked local
address, so attribution uses their display name and the PR opener's GitHub
noreply address.
