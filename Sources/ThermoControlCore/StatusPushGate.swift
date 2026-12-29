//
//  StatusPushGate.swift
//  ThermoControl
//
//  Pure decision logic for when the monitor pushes UI state (onUpdate).
//  Hardware-free so it unit-tests without SMC.
//
//

import Foundation

struct StatusPushGate {
    private var lastPushedAt: TimeInterval?
    private var lastPushedProfileID: String?
    private var lastPushedState: MonitorState?

    func isDue(now: TimeInterval, profileID: String, state: MonitorState) -> Bool {
        let cadenceDue = lastPushedAt.map { now - $0 >= 1 } ?? true
        return cadenceDue || profileID != lastPushedProfileID || state != lastPushedState
    }

    /// Whether this tick should push. `true` when the cadence is due OR the
    /// visible identity (profile, state) changed since the last push — a
    /// switch or a safety transition must not wait out the interval.
    mutating func shouldPush(now: TimeInterval, profileID: String, state: MonitorState) -> Bool {
        guard isDue(now: now, profileID: profileID, state: state) else { return false }
        lastPushedAt = now
        lastPushedProfileID = profileID
        lastPushedState = state
        return true
    }
}
