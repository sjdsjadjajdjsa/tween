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
        /// The old count (every cell over 20 after the shift), kept for the log so the two can be compared.
        var localShareRaw: Double = 0
    }

    /// The motion picture of a frame (brightness only). `stride`/`offset` say where brightness sits in each pixel.
    static func grid(base: UnsafePointer<UInt8>, bytesPerRow: Int, width: Int, height: Int,
                     stride: Int, offset: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: columns * rows)
        let cw = width / columns, ch = height / rows
        // 4×4 points spread evenly over each cell, averaged: smooths fine detail so it can't fool the match.
        let sx = max(1, cw / 4), sy = max(1, ch / 4)
        let sxStride = sx * stride
        let syRow = sy * bytesPerRow
        out.withUnsafeMutableBufferPointer { dst in
            for gy in 0..<rows {
                let r0 = (gy * ch + sy / 2) * bytesPerRow + offset
                let r1 = r0 + syRow
                let r2 = r1 + syRow
                let r3 = r2 + syRow
                let dstRow = gy * columns
                for gx in 0..<columns {
                    let c0 = (gx * cw + sx / 2) * stride
                    let c1 = c0 + sxStride
                    let c2 = c1 + sxStride
                    let c3 = c2 + sxStride
                    let sum = Int(base[r0 + c0]) &+ Int(base[r0 + c1]) &+ Int(base[r0 + c2]) &+ Int(base[r0 + c3])
                            &+ Int(base[r1 + c0]) &+ Int(base[r1 + c1]) &+ Int(base[r1 + c2]) &+ Int(base[r1 + c3])
                            &+ Int(base[r2 + c0]) &+ Int(base[r2 + c1]) &+ Int(base[r2 + c2]) &+ Int(base[r2 + c3])
                            &+ Int(base[r3 + c0]) &+ Int(base[r3 + c1]) &+ Int(base[r3 + c2]) &+ Int(base[r3 + c3])
                    dst[dstRow + gx] = UInt8(sum >> 4)
                }
            }
        }
        return out
    }

    /// Sums |a[i] - b[i]| over `count` bytes using 16-wide SIMD.
    @inline(__always)
    private static func rowSAD(_ a: UnsafePointer<UInt8>, _ b: UnsafePointer<UInt8>, count: Int) -> Int {
        var sum = 0
        var i = 0
        let rawA = UnsafeRawPointer(a)
        let rawB = UnsafeRawPointer(b)
        while i + 16 <= count {
            let va = rawA.loadUnaligned(fromByteOffset: i, as: SIMD16<UInt8>.self)
            let vb = rawB.loadUnaligned(fromByteOffset: i, as: SIMD16<UInt8>.self)
            let diff = pointwiseMax(va, vb) &- pointwiseMin(va, vb)
            let lo = SIMD8<UInt16>(truncatingIfNeeded: diff.lowHalf)
            let hi = SIMD8<UInt16>(truncatingIfNeeded: diff.highHalf)
            sum &+= Int((lo &+ hi).wrappedSum())
            i &+= 16
        }
        while i < count {
            sum &+= abs(Int(a[i]) - Int(b[i]))
            i &+= 1
        }
        return sum
    }

    /// How far the picture moved from `previous` to `current`.
    /// Checks (0, 0) first to establish a tight bound, then uses exact early-exit + 16-wide SIMD so the
    /// result is mathematically identical to an exhaustive search at a fraction of the CPU cost.
    static func estimate(previous: [UInt8], current: [UInt8]) -> Motion? {
        guard previous.count == columns * rows, current.count == previous.count else { return nil }
        var best = Double.infinity, bestX = 0, bestY = 0
        previous.withUnsafeBufferPointer { pBuf in
            current.withUnsafeBufferPointer { cBuf in
                guard let p = pBuf.baseAddress, let c = cBuf.baseAddress else { return }

                @inline(__always)
                func evaluate(dx: Int, dy: Int) {
                    let xs = max(0, dx), xe = min(columns, columns + dx)
                    let ys = max(0, dy), ye = min(rows, rows + dy)
                    let width = xe - xs, height = ye - ys
                    let n = width * height
                    guard n > 0 else { return }
                    let penalty = 0.02 * Double(abs(dx) + abs(dy))
                    // Exact upper bound: once partial sum reaches `limit`, this shift cannot beat `best`.
                    let maxAllowed = best.isFinite ? (best - penalty) * Double(n) : Double.infinity
                    if maxAllowed <= 0 { return }
                    let limit = maxAllowed.isFinite ? Int(maxAllowed.rounded(.up)) : Int.max
                    var sum = 0
                    var y = ys
                    while y < ye {
                        sum &+= rowSAD(c + y * columns + xs, p + (y - dy) * columns + xs - dx, count: width)
                        if sum >= limit { return }
                        y &+= 1
                    }
                    let score = Double(sum) / Double(n) + penalty
                    if score < best { best = score; bestX = dx; bestY = dy }
                }

                // Most gaps have little or no camera motion: checking (0, 0) first makes early-exit prune
                // almost every distant shift after just a few rows.
                evaluate(dx: 0, dy: 0)
                for dy in -reachY...reachY {
                    for dx in -reachX...reachX where !(dx == 0 && dy == 0) {
                        evaluate(dx: dx, dy: dy)
                    }
                }
            }
        }
        let pixels = (Double(bestX * bestX + bestY * bestY)).squareRoot() * cell

        // Second pass at the winning shift: how many cells still disagree strongly. Cheap - the grid is
        // 80x45 - and it is the only measure that sees local motion.
        // A cell is only a few sample points of its 24 px square, so in leaves and grass any slide that isn't a
        // whole number of cells lands those points on different leaves and gaps: the value jumps although
        // nothing moved on its own. That made the guard skip frames all through foliage (CJ, 2026-12-09:
        // 39 of 58 choppy moments in an hour). So a changed cell only counts when its new value is something
        // its old neighbourhood didn't have (outside the 3x3 range: a thing moved in), or the change spans
        // most of that range (a thing moved out of a calm area). Swaying leaves stay inside their own range.
        var bad = 0, rawBad = 0, counted = 0
        previous.withUnsafeBufferPointer { p in
            current.withUnsafeBufferPointer { c in
                let xs = max(0, bestX), xe = min(columns, columns + bestX)
                let ys = max(0, bestY), ye = min(rows, rows + bestY)
                var y = ys
                while y < ye {
                    let rowC = y * columns
                    var x = xs
                    while x < xe {
                        let px = x - bestX, py = y - bestY
                        let now = Int(c[rowC + x]), before = Int(p[py * columns + px])
                        let d = abs(now - before)
                        if d > 20 {
                            rawBad &+= 1
                            var lo = 255, hi = 0
                            for ny in max(0, py - 1)...min(rows - 1, py + 1) {
                                for nx in max(0, px - 1)...min(columns - 1, px + 1) {
                                    let v = Int(p[ny * columns + nx])
                                    lo = min(lo, v); hi = max(hi, v)
                                }
                            }
                            let outside = max(lo - now, now - hi, 0)
                            if outside > 10 || Double(d) > 0.8 * Double(hi - lo) { bad &+= 1 }
                        }
                        counted &+= 1
                        x &+= 1
                    }
                    y &+= 1
                }
            }
        }
        let localShare = counted == 0 ? 0 : Double(bad) / Double(counted)
        return Motion(pixels: pixels,
                      error: best - 0.02 * Double(abs(bestX) + abs(bestY)),
                      localShare: localShare,
                      localShareRaw: counted == 0 ? 0 : Double(rawBad) / Double(counted))
    }
}

/// Diagnostics/motion.txt: how fast the camera moved between real frames, and how many the guard caught,
/// so the Low, Medium and High limits can be set from real play. Render thread only.
final class MotionLog {
    private let pixelBins: [Double] = [0, 24, 48, 72, 96, 144, 192, 240, 288, 336, 1e9]
    private let errorBins: [Double] = [0, 2, 4, 6, 8, 10, 12, 15, 20, 30, 1e9]
    private let localBins: [Double] = [0, 2, 5, 8, 12, 16, 20, 30, 40, 60, 1e9]   // per cent of the frame
    private var localCounts = [Int](repeating: 0, count: 10)
    private var pixelCounts = [Int](repeating: 0, count: 10)
    private var errorCounts = [Int](repeating: 0, count: 10)
    private var seen = 0, guarded = 0
    private var reasons: [String: Int] = [:]
    private var rawLocalCounts = [Int](repeating: 0, count: 10)
    private let ioQueue = DispatchQueue(label: "tween.motionlog", qos: .utility)

    func record(_ m: MotionEstimator.Motion, guarded wasGuarded: Bool, why: String? = nil) {
        if let why { reasons[why, default: 0] += 1 }
        if let i = localBins.indices.dropLast().last(where: { localBins[$0] <= m.localShareRaw * 100 }) { rawLocalCounts[i] += 1 }
        if let i = pixelBins.indices.dropLast().last(where: { pixelBins[$0] <= m.pixels }) { pixelCounts[i] += 1 }
        if let i = errorBins.indices.dropLast().last(where: { errorBins[$0] <= m.error }) { errorCounts[i] += 1 }
        if let i = localBins.indices.dropLast().last(where: { localBins[$0] <= m.localShare * 100 }) { localCounts[i] += 1 }
        seen += 1
        if wasGuarded { guarded += 1 }
        guard seen % 300 == 0 else { return }   // every ~10 s at 30 fps
        // Format and write off the real-time render thread so disk I/O can never cause a frame hitch.
        let total = seen, skipped = guarded
        let pixels = pixelCounts, errors = errorCounts, locals = localCounts, rawLocals = rawLocalCounts
        let why = reasons.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        let pBins = pixelBins, eBins = errorBins, lBins = localBins
        let url = DiagnosticsFolder.url.appendingPathComponent("motion.txt")
        ioQueue.async {
            func table(_ name: String, _ bins: [Double], _ counts: [Int]) -> String {
                var t = "\(name)\n"
                for i in counts.indices {
                    let hi = bins[i + 1] > 1e8 ? "up" : String(format: "%.0f", bins[i + 1])
                    t += String(format: "%6.0f – %-5@ %6d  %@\n", bins[i], hi, counts[i],
                                String(repeating: "#", count: min(60, counts[i] * 200 / max(1, total))))
                }
                return t
            }
            let text = "Camera motion between real frames (\(total) gaps, \(skipped) guarded"
                + (why.isEmpty ? "" : ": \(why)") + ")\n\n"
                + table("Slide (pixels at 1080p)", pBins, pixels) + "\n"
                + table("Leftover difference once lined up (0–255)", eBins, errors) + "\n"
                + table("Moving on its own (% of the frame)", lBins, locals) + "\n"
                + table("Before the foliage fix, for comparison (% of the frame)", lBins, rawLocals)
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
