import CoreHaptics
import Foundation

/// The hour: the one custom haptic (`HourRing.ahap`), tracing the mark: six light taps rising as the ring draws, then
/// one soft full tap as the dot lands, under 600 ms in all. Only for the brand moment: the splash, a date set and a
/// good date rated, so it stays special. Does nothing on hardware without haptics, or with the Haptics switch off.
enum HourRing {
    nonisolated static let pattern = Bundle.main.url(forResource: "HourRing", withExtension: "ahap")

    /// All engine work runs here, never on the main thread: making and starting a `CHHapticEngine` blocks for tens of
    /// milliseconds on a cold launch, and on the main thread that froze the splash's ring mid-draw.
    nonisolated private static let queue = DispatchQueue(label: "HourRing", qos: .userInteractive)
    /// Read and written only on `queue`.
    nonisolated(unsafe) private static var engine: CHHapticEngine?

    /// Starts the engine ahead of a play, so the play lands on time. The splash calls it as it appears.
    static func prepare() {
        guard HapticsSetting.isOn, CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        queue.async { _ = try? startedEngine() }
    }

    static func play() {
        guard HapticsSetting.isOn, CHHapticEngine.capabilitiesForHardware().supportsHaptics, let pattern else { return }
        queue.async {
            do {
                try startedEngine().playPattern(from: pattern)
            } catch {
                engine = nil  // made anew on the next play
            }
        }
    }

    /// The engine, started. Before every play: this restarts it after a reset, or after iOS stopped it in the
    /// background. On `queue` only.
    nonisolated private static func startedEngine() throws -> CHHapticEngine {
        let started = try engine ?? CHHapticEngine()
        started.playsHapticsOnly = true
        engine = started
        try started.start()
        return started
    }
}
