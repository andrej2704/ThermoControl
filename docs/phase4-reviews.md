# Phase 4: feature reviews

Reviewed against ThermoControl `cf964d2` before porting. The comparisons include
the Phase 2 single-selection popover and the Phase 3 command pump, fresh safety
samples, minimum-RPM engagement, sustained-cold release, verified handback,
watchdog and wake arbitration. No port changes the wire protocol, owner-only
`0600` socket, peer checks, daemon RPM clamp or 95°C floor. User JSON is never
loaded in the root daemon. Software checks do not establish firmware behavior.

## [#52 — Custom fan curves with dual-sensor points](https://github.com/ProducerGuy/ThermalForge/pull/52)

**Summary:** Add single-axis and scattered two-sensor points, a profile editor,
CLI save/show/delete/watch, optional point colors and status/polling changes.

**Findings:**

- **High — cooling is not monotone.** Inverse-distance interpolation can lower
  demand as either sensor gets hotter, even with ordered fan percentages at the
  points. Beyond the hottest point it tends back toward the average, not the
  highest cooling demand. The 1D initializer also permits descending fan
  percentages. Treating a missing selected sensor as CPU/GPU peak mixes two
  physically different readings; the CPU/GPU-only start/stop gate can gate out
  a hot RAM or SSD curve entirely. The existing CPU/GPU floor cannot replace
  those missing guarantees.
- **High — the JSON path bypasses invariants.** Synthesized decoding bypasses
  the throwing point initializers. An empty 1D curve is indexed directly, an
  empty 2D curve divides by zero, and unbounded coordinates/point counts,
  conflicting curve variants, arbitrary IDs and unchecked curve settings can
  reach application code. Save/delete interpolate IDs into file paths. The
  upstream CLI routes `watch` through direct root hardware control, outside the
  daemon clamp, ownership checks and floor. The monitor patch also inherits
  immediate reset and optimistic local release rather than Phase 3 handback.
- **Medium — overlap and coverage.** The status-item/UI rewrite, additional
  polling/logging changes and disk reads from a picker helper overlap Phases
  2–3 and #47. Tests cover construction errors, round trips, blends, sensor
  extraction and hysteresis, but not hostile decoded profiles, hotter-input
  monotonicity, missing-sensor control decisions or failed handback.

**Verdict: skipped.** No editor, point-curve format, root CLI activation, or
status-item rewrite. #47 is the only custom-profile feature; it explicitly
rejects #52's point-curve files instead of silently running the underlying
fixed-shape fallback.

## [#47 — Custom profiles in the menu bar and CLI](https://github.com/ProducerGuy/ThermalForge/pull/47)

**Summary:** Discover and restore saved fixed-shape profiles, merge them with
built-ins, and make the profile options visible to the CLI.

**Findings:**

- **High — daemon bypass.** The upstream `watch` selection makes user files
  eligible for the CLI's direct root SMC path. Reading an invoking user's
  configuration as root also creates a new trust boundary. No socket change is
  proposed, but it does not help this path.
- **Medium — unsafe overrides and persistence.** Only Smart and Default IDs
  are reserved upstream. Replacing Max, Balanced or Performance changes the
  meaning of a saved selection. `handsOff` skips validation, comparison-only
  checks are insufficient for nonfinite values, ramp rates have no upper
  bound or meaningful minimum, and save does not constrain the filename or
  write atomically. Sorting by cap alone is not ordering by actual cooling.
- **Medium — test gaps.** Temporary-directory tests, restoration and ordering
  are useful; they do not prove root-path containment or reject point-curve
  schema overlap. No undo/release behavior is changed in this fork.

**Verdict: ported-with-fixes.** The app and read-only `thermocontrol profiles`
share the validated ThermoControl catalog. Custom profiles append in filename
order to the existing list; built-ins cannot be overridden. The existing
selected ID is restored, or Apple Default is used when it cannot be resolved.
Require finite bounded thresholds, ramps and cap, a monotone fixed shape,
matching safe filename/ID and a capped regular JSON file. Reject unsupported
point files and preserve the existing no-import policy for ThermalForge.
`watch` is unchanged. The app reloads this catalog on relaunch; normal monitor
writes still use the daemon, and invalid or missing temperature samples cannot
request a lower target or count toward cold release.

## [#68 — Per-class thermal floor and sustained thresholds](https://github.com/ProducerGuy/ThermalForge/pull/68)

**Summary:** Replace the fixed floor in daemon and app with pressure-first,
per-class thresholds, elapsed-time dwell, and repeated-trip backoff.
Persistence here is time in memory, not persisted settings.

**Findings:**

- **High — hot readings can be ignored.** Pressure `.nominal` can coexist with
  real heat. Raising the hotspot threshold from an immediate 95°C to 118°C
  sustained for 10 seconds, dropping readings above 130°C and using the second
  highest can mask a lone genuine hotspot both when engaging and when clearing.
  The excluded `TG0*` keys are not added to the battery set; excluding them
  globally on the strength of one machine is not a hardware mapping. Missing
  structure/battery samples do not reset their dwell and can count as cool on
  clear. Unknown pressure is treated as nominal.
- **High — write/bookkeeping races.** Engage does not revalidate the captured
  hold under the SMC lock, restore captures the command before that lock,
  and suspension flags change after unlocking. A concurrent reset or hold can
  be undone. `stayAuto` clears ownership even if handback fails, stranding
  potentially manual fans without watchdog ownership. The app can immediately
  resume its profile after `stayAuto`, undermining backoff.
- **Medium — time and coverage.** Clamped wall-clock deltas credit intervals
  without fresh samples and idle/replaced holds can retain dwell history.
  Pure tests cover latching and backoff, but the second-highest trip case uses
  an out-of-range high sample and does not prove a valid single hotspot is
  protected. No integration test covers failed writes, reset/replacement or
  wake. The patch doesn't widen the socket or add a verb.

**Verdict: skipped.** Keep the existing raw peak, immediate floor and
ownership-aware write/release path in both processes. Any M4 false-positive
follow-up needs model-specific evidence and atomic retry/handback tests.

## [#64 — Smart configuration in `smart.json`](https://github.com/ProducerGuy/ThermalForge/pull/64)

**Summary:** Load optional Smart tuning overrides on selection and launch; use
them in the existing adaptive governor.

**Findings:**

- **High — upstream can weaken cooling.** The proposed cap applies even after
  Smart computes a full-speed target above its ceiling. Positive but tiny ramp
  rates, a 300-second start delay, and thresholds just below the emergency
  override can make Smart ineffective until the floor engages. An arbitrary
  shape is not honored equally by the calibrated and uncalibrated paths.
- **Medium — file behavior and coverage.** Arbitrary keys are silently ignored
  by decoding and unreadable files look missing. Partial-override and fallback
  tests are useful but do not cover the cap interaction, lost cold samples, or
  Phase 3 write pacing. Loading a profile must not reintroduce immediate
  handback or read a file in every tick or from root.

**Verdict: ported-with-fixes.** Allow only bounded, no-less-proactive threshold,
rate and delay overrides; reject unknown keys, nonfinite values and the entire
file on error. Keep the S-curve, calibrated lookup, full-speed capability,
raw safety sample, write pacing and sustained-cold gate. The app reads
`ThermoControl/smart.json` on selection and restoration only; reselect Smart
to reload or remove the file to restore defaults. Settings shows the source
when Smart is selected. There is no daemon, CLI-control, or migration change.

## [#18 — Auto-revert to Apple Default](https://github.com/ProducerGuy/ThermalForge/pull/18)

**Summary:** Persist an optional duration and revert the active app profile
to Apple Default at expiry.

**Findings:**

- **High — unsafe automatic reset.** Upstream uses the same unconditional
  reset as explicit Default; expiry can clear a newer Terminal hold. It does
  blocking socket work on the main actor and does not retry a failed reset.
- **Medium — stale callbacks and persistence.** Invalidating a timer cannot
  cancel the `Task` it already queued. The callback doesn't check the current
  selection/duration, and arbitrary persisted integers can overflow when
  multiplied. Startup restoration, sleep and handback failure are untested.
  Its separate picker also conflicts with the unified Settings section.

**Verdict: ported-with-fixes.** Settings offers Off/15/30/60 minutes, with a
fresh monotonic deadline for a restored or newly selected profile or duration.
Check the current deadline on heartbeat, including after wake. Submit
Phase 3's app-only release through the ordered pump; a newer CLI hold is
untouched, even if the UI hasn't seen it yet. Persist Apple Default only after
success; keep the prior selection and retry on failure. Tests cover deadline
policy and existing pump/protocol behavior; expiry, wake and real firmware
handback remain hardware checks.
