import ActivityKit
import Foundation

@available(iOS 16.1, *)
struct HandstandActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var phase: String           // "WORK", "REST", "WARMUP", "COMPLETE"
        var exerciseName: String
        var setLabel: String        // "2/3"
        var iconKey: String         // key in ExerciseIcons.shapes
        var endDate: Date
        var isRunning: Bool
        var remainingSec: Int
    }

    var sessionTitle: String
}
