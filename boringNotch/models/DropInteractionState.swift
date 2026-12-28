//
//  DropInteractionState.swift
//  boringNotch
//

import Observation

@Observable
final class DropInteractionState {
    var dragDetectorTargeting = false
    var generalDropTargeting = false
    var dropZoneTargeting = false
    /// The shelf's Apple Intelligence PDF summary tile.
    var appleIntelligenceDropTargeting = false
    var dropEvent = false

    var anyDropZoneTargeting: Bool {
        dragDetectorTargeting || generalDropTargeting || dropZoneTargeting || appleIntelligenceDropTargeting
    }

    func reset() {
        dragDetectorTargeting = false
        generalDropTargeting = false
        dropZoneTargeting = false
        appleIntelligenceDropTargeting = false
        dropEvent = false
    }
}
