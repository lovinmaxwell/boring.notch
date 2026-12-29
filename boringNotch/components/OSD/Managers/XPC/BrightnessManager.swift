//  BrightnessManager.swift
//  boringNotch
//
//  Created by JeanLouis on 08/22/24.

import AppKit
import CoreGraphics
import Defaults

@MainActor
final class BrightnessManager: ObservableObject {
	static let shared = BrightnessManager()

	@Published private(set) var rawBrightness: Float = 0
	@Published private(set) var animatedBrightness: Float = 0
	@Published private(set) var lastChangeAt: Date = .distantPast
	@Published private(set) var canAdjustBrightness = false

	private let visibleDuration: TimeInterval = 1.2
	private let client: any BrightnessHardwareControlling
	private let displayUUID: (CGDirectDisplayID) -> String?
	private let controlEnabled: () -> Bool
	private let eventSink: (Float, String?) -> Void

	/// Key repeats arriving while an XPC call is in flight accumulate here so
	/// no press is lost — each press used to trigger its own 3-RPC sequence
	/// (adjust + read + display lookup), and they would queue behind each other.
	private var pendingDelta: Float = 0
	/// Size of one key press in the pending batch; keeps the level on the
	/// same grid as the system brightness keys (BrightnessStepping).
	private var pendingStep: Float = 0
	/// Grid level the last key press asked for, and when. Presses within
	/// `visibleDuration` of it continue from it instead of reading the
	/// display back while the smooth transition is still fading.
	private var stepped: (level: Float, at: Date)?
	private var flushTask: Task<Void, Never>?
	private var flushTaskToken: UInt64?
	private var nextFlushTaskToken: UInt64 = 0
	private struct Target: Equatable {
		let generation: UInt64
		let displayID: CGDirectDisplayID
		let uuid: String?
	}
	private var target: Target?
	private var topologyGeneration: UInt64 = 0
	private var screenParametersObserver: (any NSObjectProtocol)?
	private var passiveMonitorTask: Task<Void, Never>?

	private convenience init() {
		self.init(
			client: XPCHelperClient.shared,
			displayUUID: { id in
				NSScreen.screens.first(where: { $0.cgDisplayID == id })?.displayUUID
			},
			eventSink: { value, uuid in
				NotchUIEventBus.events.send(
					.sneakPeek(
						type: .brightness, value: CGFloat(value),
						targetScreenUUID: uuid, provider: .builtin))
			},
			controlEnabled: {
				switch OSDPresentationMode.current {
				case .replaceSystem: Defaults[.osdBrightnessSource] == .builtin
				case .keepBoth: true
				case .off: false
				}
			})
	}

	init(
		client: any BrightnessHardwareControlling,
		displayUUID: @escaping (CGDirectDisplayID) -> String?,
		eventSink: @escaping (Float, String?) -> Void,
		observeTopology: Bool = true,
		controlEnabled: @escaping () -> Bool = { true }
	) {
		self.client = client
		self.displayUUID = displayUUID
		self.eventSink = eventSink
		self.controlEnabled = controlEnabled
		if observeTopology {
			screenParametersObserver = NotificationCenter.default.addObserver(
				forName: NSApplication.didChangeScreenParametersNotification,
				object: nil, queue: .main
			) { [weak self] _ in
				Task { @MainActor in self?.invalidateTopology() }
			}
		}
		refresh()
	}

	func brightnessTargetUUID() async -> String? {
		target?.uuid
	}

	var shouldShowOverlay: Bool { Date().timeIntervalSince(lastChangeAt) < visibleDuration }

	func refresh() {
		topologyGeneration &+= 1
		let generation = topologyGeneration
		target = nil
		canAdjustBrightness = false
		guard controlEnabled() else { return }
		Task { @MainActor [weak self] in
			guard let self, controlEnabled(), topologyGeneration == generation,
				  let displayID = await client.displayIDForBrightness(),
				  let result = await client.currentScreenBrightness(displayID: displayID),
				  result.displayID == displayID,
				  topologyGeneration == generation, controlEnabled()
			else { return }
			target = Target(
				generation: generation, displayID: displayID,
				uuid: displayUUID(displayID))
			canAdjustBrightness = true
			publish(brightness: result.brightness, touchDate: false)
		}
	}

	/// Polls the target display so brightness changes made by macOS (keys,
	/// Control Center, ambient light) show the OSD in Keep both mode.
	func startPassiveMonitoring() {
		guard passiveMonitorTask == nil else { return }
		passiveMonitorTask = Task { @MainActor [weak self] in
			while !Task.isCancelled {
				try? await Task.sleep(for: PassiveLevelChange.pollInterval)
				guard !Task.isCancelled, let self else { return }
				guard flushTask == nil, controlEnabled(), let operationTarget = target,
					  let result = await client.currentScreenBrightness(
						displayID: operationTarget.displayID),
					  !Task.isCancelled, flushTask == nil, target == operationTarget,
					  result.displayID == operationTarget.displayID
				else { continue }
				let visible = PassiveLevelChange.isVisible(
					from: rawBrightness, to: result.brightness,
					sinceLastChange: Date().timeIntervalSince(lastChangeAt))
				publish(brightness: result.brightness, touchDate: visible)
				if visible { eventSink(result.brightness, operationTarget.uuid) }
			}
		}
	}

	func stopPassiveMonitoring() {
		passiveMonitorTask?.cancel()
		passiveMonitorTask = nil
	}

	func invalidateTopology() {
		flushTask?.cancel()
		flushTask = nil
		flushTaskToken = nil
		pendingDelta = 0
		pendingStep = 0
		stepped = nil
		refresh()
	}

	@MainActor func setRelative(delta: Float) {
		guard controlEnabled(), let operationTarget = target else { return }
		pendingDelta += delta
		let step = abs(delta)
		if step > 0 { pendingStep = pendingStep > 0 ? min(pendingStep, step) : step }
		guard flushTask == nil else { return }
		nextFlushTaskToken &+= 1
		let taskToken = nextFlushTaskToken
		flushTaskToken = taskToken
		flushTask = Task { @MainActor in
			defer {
				if flushTaskToken == taskToken {
					pendingDelta = 0
					pendingStep = 0
					flushTask = nil
					flushTaskToken = nil
				}
			}
			while pendingDelta != 0 {
				guard !Task.isCancelled, controlEnabled(),
					  flushTaskToken == taskToken, target == operationTarget else { return }
				let requested = pendingDelta
				let step = pendingStep
				pendingDelta = 0
				pendingStep = 0
				// The first press of a burst reads the level fresh so changes
				// made outside the app (ambient light, Control Center) are
				// included; later presses continue from the grid level the
				// burst asked for, because a read mid-fade is not on the grid.
				let current: Float
				if let stepped, Date().timeIntervalSince(stepped.at) < visibleDuration {
					current = stepped.level
				} else {
					guard let read = await client.currentScreenBrightness(
						displayID: operationTarget.displayID),
						  !Task.isCancelled, controlEnabled(),
						  flushTaskToken == taskToken, target == operationTarget,
						  read.displayID == operationTarget.displayID
					else {
						if !Task.isCancelled, flushTaskToken == taskToken { invalidateTopology() }
						return
					}
					current = read.brightness
				}
				// Snap to the key-step grid so presses land on values such as
				// 50% instead of carrying an off-grid offset (51%) forever.
				let level = BrightnessStepping.target(from: current, delta: requested, step: step)
				let delta = level - current
				stepped = (level, Date())
				guard delta != 0 else {
					publish(brightness: current, touchDate: true)
					eventSink(current, operationTarget.uuid)
					continue
				}
				guard let result = await client.adjustScreenBrightness(
					by: delta, displayID: operationTarget.displayID),
					  !Task.isCancelled, controlEnabled(),
					  flushTaskToken == taskToken, target == operationTarget,
					  result.displayID == operationTarget.displayID
				else {
					if !Task.isCancelled, flushTaskToken == taskToken { invalidateTopology() }
					return
				}
				publish(brightness: result.brightness, touchDate: true)
				eventSink(result.brightness, operationTarget.uuid)
			}
		}
	}

	func setAbsolute(value: Float) {
		let clamped = max(0, min(1, value))
		guard controlEnabled(), let operationTarget = target else { return }
		stepped = nil
		Task { @MainActor [weak self] in
			guard let self, !Task.isCancelled, controlEnabled(), target == operationTarget,
				  let result = await client.setScreenBrightness(
					clamped, displayID: operationTarget.displayID),
				  !Task.isCancelled, controlEnabled(), target == operationTarget,
				  result.displayID == operationTarget.displayID
			else { return }
			publish(brightness: result.brightness, touchDate: true)
			eventSink(result.brightness, operationTarget.uuid)
		}
	}

	private func publish(brightness: Float, touchDate: Bool) {
		if rawBrightness != brightness || touchDate {
			if touchDate { lastChangeAt = Date() }
			rawBrightness = brightness
			animatedBrightness = brightness
		}
	}
}

// (DisplayServices helpers moved into XPC helper)

// MARK: - Keyboard Backlight Controller
final class KeyboardBacklightManager: ObservableObject {
	static let shared = KeyboardBacklightManager()

	@Published private(set) var rawBrightness: Float = 0
	@Published private(set) var lastChangeAt: Date = .distantPast
	@Published private(set) var canAdjustBrightness = false

	private let visibleDuration: TimeInterval = 1.2
	private let client = XPCHelperClient.shared
	private var passiveMonitorTask: Task<Void, Never>?

	/// Deltas accumulate while a read or set call is in flight so key repeats
	/// are coalesced into the next adjustment.
	private var pendingDelta: Float = 0
	/// Size of one key press in the pending batch, used to keep the level on
	/// the same grid as the system brightness keys.
	private var pendingStep: Float = 0
	private var flushTask: Task<Void, Never>?

	private init() { refresh() }

	var shouldShowOverlay: Bool { Date().timeIntervalSince(lastChangeAt) < visibleDuration }

	func refresh() {
		Task { @MainActor in
			if let current = await client.currentKeyboardBrightness() {
				canAdjustBrightness = true
				publish(brightness: current, touchDate: false)
			} else {
				canAdjustBrightness = false
			}
		}
	}

	/// Polls the keyboard backlight so changes made by macOS show the OSD in
	/// Keep both mode.
	@MainActor func startPassiveMonitoring() {
		guard passiveMonitorTask == nil else { return }
		passiveMonitorTask = Task { @MainActor [weak self] in
			while !Task.isCancelled {
				try? await Task.sleep(for: PassiveLevelChange.pollInterval)
				guard !Task.isCancelled, let self else { return }
				guard flushTask == nil, canAdjustBrightness,
					  let current = await client.currentKeyboardBrightness(),
					  !Task.isCancelled, flushTask == nil
				else { continue }
				let visible = PassiveLevelChange.isVisible(
					from: rawBrightness, to: current,
					sinceLastChange: Date().timeIntervalSince(lastChangeAt))
				publish(brightness: current, touchDate: visible)
				if visible {
					NotchUIEventBus.events.send(.sneakPeek(type: .backlight, value: CGFloat(current)))
				}
			}
		}
	}

	@MainActor func stopPassiveMonitoring() {
		passiveMonitorTask?.cancel()
		passiveMonitorTask = nil
	}

	/// Moves the backlight by `delta`, where each call is one key press.
	@MainActor func setRelative(delta: Float) {
		pendingDelta += delta
		let step = abs(delta)
		if step > 0 { pendingStep = pendingStep > 0 ? min(pendingStep, step) : step }
		guard flushTask == nil else { return }
		flushTask = Task { @MainActor in
			defer { flushTask = nil }
			while pendingDelta != 0 {
				let delta = pendingDelta
				let step = pendingStep
				pendingDelta = 0
				pendingStep = 0
				// Include changes made outside the app in every adjustment.
				guard let current = await client.currentKeyboardBrightness() else {
					refresh()
					return
				}
				let target = BrightnessStepping.target(from: current, delta: delta, step: step)
				let ok = await client.setKeyboardBrightness(target)
				if ok {
					canAdjustBrightness = true
					publish(brightness: target, touchDate: true)
				} else {
					canAdjustBrightness = false
					refresh()
					return
				}
				NotchUIEventBus.events.send(.sneakPeek(type: .backlight, value: CGFloat(target)))
			}
		}
	}

	func setAbsolute(value: Float) {
		let clamped = max(0, min(1, value))
		Task { @MainActor in
			let ok = await client.setKeyboardBrightness(clamped)
			if ok {
				canAdjustBrightness = true
				publish(brightness: clamped, touchDate: true)
			} else {
				canAdjustBrightness = false
				refresh()
			}
		}
	}

	@MainActor private func publish(brightness: Float, touchDate: Bool) {
		if rawBrightness != brightness || touchDate {
			if touchDate { lastChangeAt = Date() }
			rawBrightness = brightness
		}
	}
}

// MARK: - Passive monitoring

/// Decides when a polled level change is worth an OSD.
enum PassiveLevelChange {
	static let pollInterval: Duration = .milliseconds(350)

	/// While the OSD is hidden, moves of 2% or less between polls are ambient
	/// light drift or read noise and only update the stored level; once it is
	/// showing, every further step of the same change follows.
	static func isVisible(from previous: Float, to current: Float, sinceLastChange: TimeInterval) -> Bool {
		abs(current - previous) > (sinceLastChange < 1.5 ? 0.001 : 0.02)
	}
}

// MARK: - Stepping

enum BrightnessStepping {
	/// Returns the level after moving `current` by `delta` in steps of `step`.
	///
	/// Like the system brightness keys, the result stays on the grid of `step`:
	/// a level that is off the grid (set by ambient light, a slider or another
	/// app) first moves to the nearest grid point in the direction of the key,
	/// so presses always land on values such as 50% instead of drifting to 51%.
	static func target(from current: Float, delta: Float, step: Float) -> Float {
		guard delta != 0, step > 0 else { return clamp(current + delta) }
		let steps = max(1, (abs(delta) / step).rounded())
		// Read-back values can be a hair off the grid (0.49999 for 0.5);
		// treat anything within 1% of a step as being on it.
		let tolerance: Float = 0.01
		let position = clamp(current) / step
		let grid = delta > 0
			? (position + tolerance).rounded(.down) + steps
			: (position - tolerance).rounded(.up) - steps
		return clamp(grid * step)
	}

	private static func clamp(_ value: Float) -> Float {
		max(0, min(1, value))
	}
}
