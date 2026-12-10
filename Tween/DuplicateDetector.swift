import CoreVideo

/// Tells new game frames from repeats. A 30 FPS game on a 60 Hz signal sends every picture twice;
/// counting only the new ones gives the game's real frame rate, and tells frame generation where
/// the gaps are. Reads a sparse grid of brightness values straight from the capture
/// buffer, no copy of the frame.
final class DuplicateDetector {
    private var previous: [UInt8] = []
    private let columns = 96, rows = 54

    func isNewFrame(_ buffer: CVPixelBuffer) -> Bool {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

        let planar = CVPixelBufferIsPlanar(buffer)
        guard let base = planar ? CVPixelBufferGetBaseAddressOfPlane(buffer, 0) : CVPixelBufferGetBaseAddress(buffer) else { return true }
        let bytesPerRow = planar ? CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) : CVPixelBufferGetBytesPerRow(buffer)
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let format = CVPixelBufferGetPixelFormatType(buffer)

        // Where a pixel's brightness byte sits: YUY2 = every 2nd byte, NV12 = its own plane, BGRA = green.
        let stride: Int, offset: Int
        switch format {
        case kCVPixelFormatType_422YpCbCr8_yuvs: stride = 2; offset = 0
        case kCVPixelFormatType_32BGRA: stride = 4; offset = 1
        default: stride = 1; offset = 0
        }

        let bytes = base.assumingMemoryBound(to: UInt8.self)
        lastMotionGrid = wantsMotion
            ? MotionEstimator.grid(base: bytes, bytesPerRow: bytesPerRow, width: width, height: height,
                                   stride: stride, offset: offset)
            : nil
        var sample = [UInt8]()
        sample.reserveCapacity(columns * rows)
        for gy in 0..<rows {
            let y = gy * height / rows + height / (rows * 2)
            for gx in 0..<columns {
                let x = gx * width / columns + width / (columns * 2)
                sample.append(bytes[y * bytesPerRow + x * stride + offset])
            }
        }
        defer { previous = sample }
        guard previous.count == sample.count else { return true }

        var total = 0
        for i in 0..<sample.count { total += abs(Int(sample[i]) - Int(previous[i])) }
        if wantsMean { lastMean = Double(sample.reduce(0) { $0 + Int($1) }) / Double(sample.count) }
        let diff = Double(total) / Double(sample.count)
        recordForDiagnostics(diff)
        return diff > threshold
    }

    /// Set only while the loopback test runs: also keep the frame's mean brightness.
    var wantsMean = false
    private(set) var lastMean = 0.0

    /// Set while the motion guard is on: also make the motion picture of each frame (~0.1 ms).
    var wantsMotion = false
    /// The motion picture of the last frame checked, if `wantsMotion`.
    private(set) var lastMotionGrid: [UInt8]?

    /// Mean brightness change (0–255 scale) above which a frame counts as new. A repeat from the card
    /// is near 0; `Diagnostics/dupdiff.txt` shows the real spread so this can be set from data.
    var threshold = 0.05   // repeats from the card are exact copies (0.00 across 1800 frames)

    // MARK: - Diagnostics: how different consecutive frames are (Diagnostics/dupdiff.txt)

    private static let bins: [Double] = [0, 0.02, 0.05, 0.1, 0.2, 0.3, 0.45, 0.6, 0.8, 1, 1.5, 2, 3, 5, 7.5, 10, 12.5, 15, 20, 25, 30, 40, 60, 1e9]
    private var counts = [Int](repeating: 0, count: bins.count - 1)
    private var seen = 0

    private func recordForDiagnostics(_ diff: Double) {
        if let i = Self.bins.indices.dropLast().last(where: { Self.bins[$0] <= diff }) { counts[i] += 1 }
        seen += 1
        guard seen % 1800 == 0 else { return }   // every ~30 s at 60 Hz
        var text = "Mean brightness change between consecutive frames (\(seen) frames). Threshold: \(threshold)\n"
        for i in counts.indices {
            let bar = String(repeating: "#", count: min(60, counts[i] * 300 / max(1, seen)))
            text += String(format: "%6.2f – %-6@ %6d  %@\n", Self.bins[i],
                           Self.bins[i + 1] > 1e8 ? "up" : String(format: "%.2f", Self.bins[i + 1]), counts[i], bar)
        }
        // Written off the capture queue: nothing on the picture's path waits on the disk.
        let url = DiagnosticsFolder.url.appendingPathComponent("dupdiff.txt")
        DispatchQueue.global(qos: .utility).async { try? text.write(to: url, atomically: true, encoding: .utf8) }
    }
}
