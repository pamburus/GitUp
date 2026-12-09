import Foundation

/// Chooses the preferred lane and allowed corridor without placing the path.
@objc(GICompactLanePreference)
public final class GICompactLanePreference: NSObject {
    @objc public let preferredLane: CGFloat
    @objc public let lowerBound: CGFloat
    @objc public let upperBound: CGFloat
    @objc public let sourceLane: CGFloat
    @objc public let spinOff: Bool

    private init(preferred: CGFloat, lower: CGFloat, upper: CGFloat, source: CGFloat, spinOff: Bool) {
        preferredLane = preferred
        lowerBound = lower
        upperBound = upper
        sourceLane = source
        self.spinOff = spinOff
        super.init()
    }

    @objc public convenience init(initialLane: CGFloat) {
        self.init(preferred: initialLane, lower: 0, upper: .greatestFiniteMagnitude, source: 0, spinOff: false)
    }

    @objc public convenience init(
        satelliteSourceLane: CGFloat,
        trunkLane: CGFloat,
        trunkOrigin: CGFloat,
        ancestorFan: Bool,
        projectedLabelPadding: Bool,
        incomingLane: NSNumber?
    ) {
        var lower: CGFloat = 0
        var upper = CGFloat.greatestFiniteMagnitude
        if ancestorFan {
            // Ordered ancestor prefixes stay on the left of their shared path.
            upper = satelliteSourceLane - 1
            if projectedLabelPadding { lower = 1 }
        } else if abs(trunkLane - trunkOrigin) < 0.000001 {
            upper = trunkLane - 1
        } else {
            lower = trunkLane + 1
        }
        if let incoming = incomingLane {
            // A remote integration uses the corridor between trunks instead.
            let lane = CGFloat(incoming.doubleValue)
            self.init(preferred: floor((trunkLane + lane) / 2),
                      lower: min(trunkLane, lane) + 1, upper: max(trunkLane, lane) - 1,
                      source: trunkLane, spinOff: false)
        } else {
            self.init(preferred: satelliteSourceLane, lower: lower, upper: upper,
                      source: satelliteSourceLane, spinOff: true)
        }
    }

    @objc public convenience init(sourceLane: CGFloat, owned: Bool, incomingLane: NSNumber?) {
        if let incoming = incomingLane {
            let lane = CGFloat(incoming.doubleValue)
            self.init(preferred: floor((sourceLane + lane) / 2),
                      lower: min(sourceLane, lane) + 1, upper: max(sourceLane, lane) - 1,
                      source: sourceLane, spinOff: false)
        } else {
            // Unowned continuations stay with their integration; closed topics
            // search symmetrically on both sides of their owning trunk.
            self.init(preferred: owned ? sourceLane : sourceLane + 1,
                      lower: 0, upper: .greatestFiniteMagnitude,
                      source: sourceLane, spinOff: owned)
        }
    }
}
