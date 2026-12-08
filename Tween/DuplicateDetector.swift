import CoreVideo

/// Tells new game frames from repeats. A 30 FPS game on a 60 Hz signal sends every picture twice;
/// counting only the new ones gives the game's real frame rate (and frame generation will use this
/// to know where the gaps are). Reads a sparse grid of brightness values straight from the capture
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
        return Double(total) / Double(sample.count) > 0.6
    }
}
