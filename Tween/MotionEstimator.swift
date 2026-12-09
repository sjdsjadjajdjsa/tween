import CoreVideo
import Foundation

/// How fast the camera is moving: how far the whole picture slid between two frames.
///
/// Works on a tiny 80×45 brightness picture of each frame (each cell the average of 16 pixels,
/// so fine detail like grass doesn't flicker), and finds the shift that lines the two up best.
/// One cell is 24 pixels at 1080p and the search reaches ±336 px sideways, ±168 px up and down;
/// a slide bigger than that, or a camera cut, shows up as a poor best match (`error`).
/// About half a millisecond of CPU on the render thread, once per gap, before the in-between frame is made.
enum MotionEstimator {
    static let columns = 80, rows = 45
    static let cell = 24.0          // pixels per cell at 1080p
    static let reachX = 14, reachY = 7

    struct Motion {
        var pixels: Double          // how far the picture slid, in 1080p pixels
        var error: Double           // how badly it still differs once lined up (0–255 scale)
        /// Share of cells that do not line up even after the best global shift, 0...1. A turning head or a
        /// swinging limb moves a few cells hard while the camera barely moves, so the global numbers stay calm
        /// and this is the only thing that notices - it is what catches the character glitches.
        var localShare: Double
    }

    /// The motion picture of a frame (brightness only). `stride`/`offset` say where brightness sits in each pixel.
    static func grid(base: UnsafePointer<UInt8>, bytesPerRow: Int, width: Int, height: Int,
                     stride: Int, offset: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: columns * rows)
        let cw = width / columns, ch = height / rows
        // 4×4 points spread evenly over each cell, averaged: smooths fine detail so it can't fool the match.
        let sx = max(1, cw / 4), sy = max(1, ch / 4)
        for gy in 0..<rows {
            for gx in 0..<columns {
                var sum = 0
                for j in 0..<4 {
                    let row = (gy * ch + sy / 2 + j * sy) * bytesPerRow
                    for i in 0..<4 {
                        sum += Int(base[row + (gx * cw + sx / 2 + i * sx) * stride + offset])
                    }
                }
                out[gy * columns + gx] = UInt8(sum / 16)
            }
        }
        return out
    }

    /// How far the picture moved from `previous` to `current`.
    static func estimate(previous: [UInt8], current: [UInt8]) -> Motion? {
        guard previous.count == columns * rows, current.count == previous.count else { return nil }
        var best = Double.infinity, bestX = 0, bestY = 0
        previous.withUnsafeBufferPointer { p in
            current.withUnsafeBufferPointer { c in
                for dy in -reachY...reachY {
                    for dx in -reachX...reachX {
                        // Compare current(x, y) with previous(x - dx, y - dy) where both exist.
                        let xs = max(0, dx), xe = min(columns, columns + dx)
                        let ys = max(0, dy), ye = min(rows, rows + dy)
                        var sum = 0, n = 0
                        var y = ys
                        while y < ye {
                            let rowC = y * columns, rowP = (y - dy) * columns - dx
                            var x = xs
                            while x < xe {
                                sum &+= abs(Int(c[rowC + x]) - Int(p[rowP + x]))
                                x += 1
                            }
                            n += xe - xs
                            y += 1
                        }
                        guard n > 0 else { continue }
                        // A slight preference for small moves, so a flat scene doesn't look like a fast pan.
                        let score = Double(sum) / Double(n) + 0.02 * Double(abs(dx) + abs(dy))
                        if score < best { best = score; bestX = dx; bestY = dy }
                    }
                }
            }
        }
        let pixels = (Double(bestX * bestX + bestY * bestY)).squareRoot() * cell

        // Second pass at the winning shift: how many cells still disagree strongly. Cheap - the grid is
        // 80x45 - and it is the only measure that sees local motion.
        var bad = 0, counted = 0
        previous.withUnsafeBufferPointer { p in
            current.withUnsafeBufferPointer { c in
                let xs = max(0, bestX), xe = min(columns, columns + bestX)
                let ys = max(0, bestY), ye = min(rows, rows + bestY)
                var y = ys
                while y < ye {
                    let rowC = y * columns, rowP = (y - bestY) * columns - bestX
                    var x = xs
                    while x < xe {
                        if abs(Int(c[rowC + x]) - Int(p[rowP + x])) > 20 { bad += 1 }
                        counted += 1
                        x += 1
                    }
                    y += 1
                }
            }
        }
        let localShare = counted == 0 ? 0 : Double(bad) / Double(counted)
        return Motion(pixels: pixels,
                      error: best - 0.02 * Double(abs(bestX) + abs(bestY)),
                      localShare: localShare)
    }
}

/// Diagnostics/motion.txt: how fast the camera moved between real frames, and how many the guard caught,
/// so the Gentle and Strong limits can be set from real play. Render thread only.
final class MotionLog {
    private let pixelBins: [Double] = [0, 24, 48, 72, 96, 144, 192, 240, 288, 336, 1e9]
    private let errorBins: [Double] = [0, 2, 4, 6, 8, 10, 12, 15, 20, 30, 1e9]
    private let localBins: [Double] = [0, 2, 5, 8, 12, 16, 20, 30, 40, 60, 1e9]   // per cent of the frame
    private var localCounts = [Int](repeating: 0, count: 10)
    private var pixelCounts = [Int](repeating: 0, count: 10)
    private var errorCounts = [Int](repeating: 0, count: 10)
    private var seen = 0, guarded = 0

    func record(_ m: MotionEstimator.Motion, guarded wasGuarded: Bool) {
        if let i = pixelBins.indices.dropLast().last(where: { pixelBins[$0] <= m.pixels }) { pixelCounts[i] += 1 }
        if let i = errorBins.indices.dropLast().last(where: { errorBins[$0] <= m.error }) { errorCounts[i] += 1 }
        if let i = localBins.indices.dropLast().last(where: { localBins[$0] <= m.localShare * 100 }) { localCounts[i] += 1 }
        seen += 1
        if wasGuarded { guarded += 1 }
        guard seen % 300 == 0 else { return }   // every ~10 s at 30 fps
        func table(_ name: String, _ bins: [Double], _ counts: [Int]) -> String {
            var t = "\(name)\n"
            for i in counts.indices {
                let hi = bins[i + 1] > 1e8 ? "up" : String(format: "%.0f", bins[i + 1])
                t += String(format: "%6.0f – %-5@ %6d  %@\n", bins[i], hi, counts[i],
                            String(repeating: "#", count: min(60, counts[i] * 200 / max(1, seen))))
            }
            return t
        }
        let text = "Camera motion between real frames (\(seen) gaps, \(guarded) guarded)\n\n"
            + table("Slide (pixels at 1080p)", pixelBins, pixelCounts) + "\n"
            + table("Leftover difference once lined up (0–255)", errorBins, errorCounts) + "\n"
            + table("Moving on its own (% of the frame)", localBins, localCounts)
        let dir = DiagnosticsFolder.url
        try? text.write(to: dir.appendingPathComponent("motion.txt"), atomically: true, encoding: .utf8)
    }
}
