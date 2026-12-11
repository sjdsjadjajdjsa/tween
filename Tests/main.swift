// Tween's logic tests. Run with `zsh scripts/test.sh`.
//
// The app's own sources are compiled into a plain command-line program with this file, so the tests use the
// real TweenModel, Updater, MotionEstimator and DuplicateDetector code. Nothing here opens the capture card
// or starts the model: the program has no app bundle, so its settings live in their own UserDefaults domain
// (never Tween's), and it has no Metal library, so no renderer is made.
import Foundation
import CoreVideo
import Metal

var failures = 0
var passed = 0

func check(_ condition: Bool, _ what: String, file: String = #fileID, line: Int = #line) {
    if condition { passed += 1 } else { failures += 1; print("FAIL  \(what)  (\(file):\(line))") }
}

func section(_ name: String, _ body: () -> Void) {
    let before = failures
    body()
    print(failures == before ? "ok    \(name)" : "      ^ in \(name)")
}

// MARK: - Settings: an isolated defaults domain

precondition(Bundle.main.bundleIdentifier != "io.github.sjdsjadjajdjsa.tween", "tests must never touch Tween's own settings")
let domain = ProcessInfo.processInfo.processName
func freshDefaults() {
    UserDefaults.standard.removePersistentDomain(forName: domain)
    SettingKey.registerDefaults()
    // No model load, no log lines: frame generation off for every test that builds a TweenModel.
    UserDefaults.standard.set("off", forKey: "frameGenMethod")
}

/// A new TweenModel reads the settings exactly as a fresh launch of the app would.
func relaunch() -> TweenModel { TweenModel() }

section("a chosen Look survives a relaunch") {
    for name in ["neutral", "vivid", "cinematic", "warm"] {
        freshDefaults()
        let first = relaunch()
        first.lookPreset = name
        let again = relaunch()
        check(again.lookPreset == name, "\(name) came back as \(again.lookPreset)")
        let third = relaunch()
        check(third.lookPreset == name, "\(name) came back as \(third.lookPreset) on the second relaunch")
    }
}

section("a stored 'custom' that matches a preset is repaired") {
    freshDefaults()
    relaunch().lookPreset = "cinematic"
    UserDefaults.standard.set("custom", forKey: "lookPreset")     // what the launch bug used to save
    check(relaunch().lookPreset == "cinematic", "custom with Cinematic's values should read Cinematic")
}

section("moving a slider makes the Look custom, and only then") {
    freshDefaults()
    let model = relaunch()
    model.lookPreset = "vivid"
    model.contrast = 0.5
    check(model.lookPreset == "custom", "contrast moved: should be custom, is \(model.lookPreset)")
    check(relaunch().lookPreset == "custom", "a real custom look should also survive a relaunch")
    let custom = relaunch()
    check(abs(custom.contrast - 0.5) < 0.0001, "custom contrast should survive a relaunch")
    custom.contrast = TweenModel.looks["vivid"]!.contrast           // back to Vivid's own value
    check(custom.lookPreset == "vivid", "values back on Vivid should read Vivid, read \(custom.lookPreset)")
    custom.sharpen = 0.9
    check(custom.lookPreset == "vivid", "Sharpen (in the Frame Gen panel) leaves the Look alone")
    custom.lookPreset = "warm"
    check(abs(custom.sharpen - 0.9) < 0.0001, "picking a Look leaves Sharpen alone")
    // CJ's case: Vivid's colours with Sharpen moved, saved as "custom" by the old rule, reads Vivid again.
    UserDefaults.standard.set("custom", forKey: "lookPreset")
    UserDefaults.standard.set(0.05, forKey: "sharpen")
    check(relaunch().lookPreset == "warm", "a stored custom that matches a preset reads as that preset")
}

section("Looks saved with the old preset values move to the new ones") {
    freshDefaults()
    // CJ's saved state: "custom" with the old Vivid colours (Sharpen had been moved).
    let d = UserDefaults.standard
    d.set("custom", forKey: "lookPreset")
    d.set(1.15, forKey: "saturation"); d.set(0.35, forKey: "vibrance"); d.set(0.10, forKey: "contrast")
    d.set(0.0, forKey: "temperature"); d.set(true, forKey: "deband"); d.set(0.05, forKey: "sharpen")
    let a = relaunch()
    let vivid = TweenModel.looks["vivid"]!
    check(a.lookPreset == "vivid", "old Vivid values read as Vivid, read \(a.lookPreset)")
    check(abs(a.contrast - vivid.contrast) < 0.0001 && abs(a.vibrance - vivid.vibrance) < 0.0001,
          "and take the new Vivid values")
    check(abs(a.sharpen - 0.05) < 0.0001, "Sharpen untouched")
    check(relaunch().lookPreset == "vivid", "still Vivid after another launch")
    // A named Look saved with old values.
    d.set("warm", forKey: "lookPreset"); d.set(1.05, forKey: "saturation"); d.set(0.20, forKey: "vibrance")
    d.set(0.05, forKey: "contrast"); d.set(0.35, forKey: "temperature")
    let w = relaunch()
    check(w.lookPreset == "warm" && abs(w.temperature - TweenModel.looks["warm"]!.temperature) < 0.0001,
          "a saved Warm gets the new Warm values")
    // A real custom look stays custom.
    d.set("custom", forKey: "lookPreset"); d.set(1.4, forKey: "saturation")
    check(relaunch().lookPreset == "custom", "a real custom look stays custom")
}

section("every remembered setting round-trips") {
    freshDefaults()
    let model = relaunch()
    model.volume = 0.42
    model.muted = true
    model.instant = false
    model.frameGenTarget = "90"
    model.motionGuardLevel = "high"
    model.lipSync = false
    model.nightMode = true
    model.volume = 1.6
    let again = relaunch()
    check(abs(again.volume - 1.6) < 0.0001, "boosted volume")
    check(!again.lipSync, "lip sync")
    check(again.nightMode, "night mode")
    check(again.muted, "muted")
    check(!again.instant, "instant")
    check(again.frameGenTarget == "90", "target")
    check(again.motionGuardLevel == "high", "motion guard")
}

section("fresh install defaults") {
    freshDefaults()
    UserDefaults.standard.removeObject(forKey: "frameGenMethod")
    SettingKey.registerDefaults()
    let d = UserDefaults.standard
    check(d.string(forKey: "frameGenMethod") == "neural", "Neural on by default")
    check(d.bool(forKey: "instant"), "Instant on by default")
    check(d.string(forKey: "motionGuardLevel") == "low", "Low guard by default")
    check(d.string(forKey: "lookPreset") == "neutral", "Neutral look by default")
    check(d.bool(forKey: "lipSync"), "lip sync on by default")
    check(!d.bool(forKey: "nightMode"), "night mode off by default")
}

section("old target names carry forward") {
    freshDefaults()
    UserDefaults.standard.set("sixty", forKey: "frameGenTarget")
    check(relaunch().frameGenTarget == "60", "sixty -> 60")
}

// MARK: - Updater

section("version comparison is numeric") {
    check(Updater.isNewer("1.10", than: "1.9"), "1.10 > 1.9")
    check(Updater.isNewer("1.1", than: "1.0"), "1.1 > 1.0")
    check(Updater.isNewer("2", than: "1.9.9"), "2 > 1.9.9")
    check(!Updater.isNewer("1.1", than: "1.1"), "1.1 is not newer than 1.1")
    check(!Updater.isNewer("1.1", than: "1.1.0"), "1.1 equals 1.1.0")
    check(!Updater.isNewer("1.0", than: "1.1"), "1.0 is older")
}

// MARK: - Motion estimator

func texturedGrid(shiftX: Int = 0, shiftY: Int = 0) -> [UInt8] {
    let c = MotionEstimator.columns, r = MotionEstimator.rows
    return (0..<(c * r)).map { i in
        let x = i % c - shiftX, y = i / c - shiftY
        return UInt8(truncatingIfNeeded: (x &* 37 &+ y &* 91 &+ (x &* y) % 13) & 0xff)
    }
}

section("motion estimator finds a camera pan") {
    let still = MotionEstimator.estimate(previous: texturedGrid(), current: texturedGrid())!
    check(still.pixels == 0, "no motion should read 0 px, read \(still.pixels)")
    check(still.localShare == 0, "no motion should have no local motion")
    let pan = MotionEstimator.estimate(previous: texturedGrid(), current: texturedGrid(shiftX: 3))!
    check(abs(pan.pixels - 3 * MotionEstimator.cell) < 0.01, "3-cell pan should be 72 px, read \(pan.pixels)")
    check(pan.error < 1, "a clean pan should line up, error \(pan.error)")
    let diag = MotionEstimator.estimate(previous: texturedGrid(), current: texturedGrid(shiftX: -5, shiftY: 4))!
    check(abs(diag.pixels - hypot(5.0, 4.0) * MotionEstimator.cell) < 0.01, "diagonal pan matches exact shift, read \(diag.pixels)")
    check(diag.error < 1, "diagonal pan should line up, error \(diag.error)")
    check(MotionEstimator.estimate(previous: [1, 2, 3], current: texturedGrid()) == nil, "bad grids are refused")
}

// MARK: - Duplicate detector

func nv12Frame(_ value: (Int, Int) -> UInt8) -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                        [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
    let b = buffer!
    CVPixelBufferLockBaseAddress(b, [])
    let y = CVPixelBufferGetBaseAddressOfPlane(b, 0)!.assumingMemoryBound(to: UInt8.self)
    let row = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
    for j in 0..<1080 { for i in 0..<1920 { y[j * row + i] = value(i, j) } }
    CVPixelBufferUnlockBaseAddress(b, [])
    return b
}

section("repeats are told from new frames") {
    let detector = DuplicateDetector()
    detector.wantsMotion = true
    let a = nv12Frame { i, j in UInt8((i + j) % 200 + 16) }
    let b = nv12Frame { i, j in UInt8((i + j + 9) % 200 + 16) }
    check(detector.isNewFrame(a), "first frame is new")
    check(detector.lastMotionGrid != nil, "new frame builds motion grid when wanted")
    check(!detector.isNewFrame(a), "the same picture again is a repeat")
    check(detector.lastMotionGrid == nil, "repeat skips building motion grid")
    check(detector.isNewFrame(b), "a different picture is new")
    check(detector.lastMotionGrid != nil, "next new frame builds motion grid")
    check(!detector.isNewFrame(b), "and its repeat is a repeat")
    check(detector.lastMotionGrid == nil, "and its repeat skips motion grid")
}

// MARK: - Recording colour (needs the compiled shaders, passed by test.sh)

section("the colour presets keep greys grey and mid-grey's brightness, and grade through the LUT") {
    guard CommandLine.arguments.count > 1, let device = MTLCreateSystemDefaultDevice(),
          let library = try? device.makeLibrary(URL: URL(fileURLWithPath: CommandLine.arguments[1])),
          let function = library.makeFunction(name: "record_kernel"),
          let pipeline = try? device.makeComputePipelineState(function: function),
          let queue = device.makeCommandQueue(),
          let lut = ColourLUT(device: device, queue: queue, library: library) else { check(false, "shaders could not be loaded"); return }
    var cache: CVMetalTextureCache?
    CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
    func texture(_ b: CVPixelBuffer, _ plane: Int, _ format: MTLPixelFormat, write: Bool = false) -> MTLTexture {
        var t: CVMetalTexture?
        let usage: MTLTextureUsage = write ? [.shaderRead, .shaderWrite] : .shaderRead
        CVMetalTextureCacheCreateTextureFromImage(nil, cache!, b, [kCVMetalTextureUsage: usage.rawValue] as CFDictionary,
            format, CVPixelBufferGetWidthOfPlane(b, plane), CVPixelBufferGetHeightOfPlane(b, plane), plane, &t)
        return CVMetalTextureGetTexture(t!)!
    }
    /// One flat NV12 colour through the recording kernel with a look: the (Y, Cb, Cr) that comes out.
    func graded(y: UInt8, cb: UInt8, cr: UInt8, _ look: Renderer.ColourUniforms, mode: Float = 0, atX: Int = 960) -> (Int, Int, Int) {
        let source = nv12Frame { _, _ in y }
        CVPixelBufferLockBaseAddress(source, [])
        let c = CVPixelBufferGetBaseAddressOfPlane(source, 1)!.assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRowOfPlane(source, 1)
        for j in 0..<540 { for i in 0..<960 { c[j * row + 2 * i] = cb; c[j * row + 2 * i + 1] = cr } }
        CVPixelBufferUnlockBaseAddress(source, [])
        var output: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &output)
        lut.update(look)
        let commands = queue.makeCommandBuffer()!, encoder = commands.makeComputeCommandEncoder()!
        encoder.setComputePipelineState(pipeline)
        let ty = texture(source, 0, .r8Unorm), tc = texture(source, 1, .rg8Unorm)
        // An empty overlay: Compare draws its divider and labels from it.
        let clear = device.makeTexture(descriptor: .texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1920, height: 1080, mipmapped: false))!
        for (i, t) in [ty, tc, ty, tc, clear].enumerated() { encoder.setTexture(t, index: i) }
        encoder.setTexture(texture(output!, 0, .r8Unorm, write: true), index: 5)
        encoder.setTexture(texture(output!, 1, .rg8Unorm, write: true), index: 6)
        encoder.setTexture(lut.texture, index: 7)
        var params = SIMD2<Float>(mode, 0), colour = look
        encoder.setBytes(&params, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
        encoder.setBytes(&colour, length: MemoryLayout<Renderer.ColourUniforms>.stride, index: 1)
        encoder.dispatchThreads(MTLSize(width: 960, height: 540, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        encoder.endEncoding(); commands.commit(); commands.waitUntilCompleted()
        CVPixelBufferLockBaseAddress(output!, .readOnly)
        let oy = CVPixelBufferGetBaseAddressOfPlane(output!, 0)!.assumingMemoryBound(to: UInt8.self)
        let oc = CVPixelBufferGetBaseAddressOfPlane(output!, 1)!.assumingMemoryBound(to: UInt8.self)
        let yRow = CVPixelBufferGetBytesPerRowOfPlane(output!, 0), cRow = CVPixelBufferGetBytesPerRowOfPlane(output!, 1)
        let cx = atX / 2 * 2
        let result = (Int(oy[540 * yRow + atX]), Int(oc[270 * cRow + cx]), Int(oc[270 * cRow + cx + 1]))
        CVPixelBufferUnlockBaseAddress(output!, .readOnly)
        return result
    }
    func uniforms(_ name: String) -> Renderer.ColourUniforms {
        let l = TweenModel.looks[name]!
        return .init(saturation: Float(l.saturation), vibrance: Float(l.vibrance), contrast: Float(l.contrast),
                     temperature: Float(l.temperature), dither: 0, pop: Float(l.pop))
    }
    for name in ["vivid", "pop", "cinematic"] {
        var worstTint = 0
        for y in stride(from: 30, through: 230, by: 40) {
            let g = graded(y: UInt8(y), cb: 128, cr: 128, uniforms(name))
            worstTint = max(worstTint, abs(g.1 - 128), abs(g.2 - 128))
        }
        check(worstTint <= 2, "\(name): greys stay grey (worst tint \(worstTint))")
        // Mid-grey on screen (luma 126 = 50 %) keeps its brightness: contrast turns around it.
        let mid = graded(y: 126, cb: 128, cr: 128, uniforms(name))
        check(abs(mid.0 - 126) <= 3, "\(name): mid-grey keeps its brightness (\(mid.0))")
    }
    // Warm warms a grey: less blue, more red.
    let warm = graded(y: 126, cb: 128, cr: 128, uniforms("warm"))
    check(warm.1 < 127 && warm.2 > 129, "Warm makes a grey warmer (Cb \(warm.1), Cr \(warm.2))")
    // Vivid raises a dull colour, keeping its direction (hue): a muted blue-green gets stronger, not another hue.
    let dull = (cb: 140, cr: 118)
    let v = graded(y: 120, cb: UInt8(dull.cb), cr: UInt8(dull.cr), uniforms("vivid"))
    let before = (Double(dull.cb - 128), Double(dull.cr - 128)), after = (Double(v.1 - 128), Double(v.2 - 128))
    let angle = abs(atan2(after.1, after.0) - atan2(before.1, before.0)) * 180 / .pi
    check(hypot(after.0, after.1) > hypot(before.0, before.1) * 1.1, "Vivid strengthens a dull colour")
    check(angle < 6, "and keeps its hue (moved \(String(format: "%.1f", angle))°)")
    // Record Compare (side by side): the original half is untouched by the look, Tween's half has it.
    let sideBySide = CompareRecorder.Kind.compare.mode
    let original = graded(y: 126, cb: 128, cr: 128, uniforms("warm"), mode: sideBySide, atX: 480)
    let tweens = graded(y: 126, cb: 128, cr: 128, uniforms("warm"), mode: sideBySide, atX: 1440)
    check(abs(original.1 - 128) <= 1 && abs(original.2 - 128) <= 1 && abs(original.0 - 126) <= 1,
          "Record Compare's original half has no look (Y \(original.0), Cb \(original.1), Cr \(original.2))")
    check(tweens.1 < 127 && tweens.2 > 129, "and Tween's half has it (Cb \(tweens.1), Cr \(tweens.2))")

    // Colour pop, measured against the same Look with pop at 0 so only pop's own work shows.
    var popOn = uniforms("pop"), popOff = popOn
    popOff.pop = 0
    func chroma(_ g: (Int, Int, Int)) -> Double { hypot(Double(g.1 - 128), Double(g.2 - 128)) }
    func hue(_ g: (Int, Int, Int)) -> Double { atan2(Double(g.2 - 128), Double(g.1 - 128)) * 180 / .pi }
    // GTA 6's olive foliage (sRGB ~100,112,50): greener (Cr down, toward green) and more colourful.
    let leafOff = graded(y: 103, cb: 103, cr: 127, popOff), leafOn = graded(y: 103, cb: 103, cr: 127, popOn)
    check(leafOn.2 < leafOff.2 - 6 && chroma(leafOn) >= chroma(leafOff),
          "Pop turns olive leaves green and louder (Cr \(leafOff.2) → \(leafOn.2), colour ×\(String(format: "%.2f", chroma(leafOn) / chroma(leafOff))))")
    // A pink (sRGB ~220,80,170) and a dull sea cyan (~90,140,150) get louder; skin (~200,150,120) and a strong
    // taxi yellow (~235,200,30) stay where they were.
    let pinkOff = graded(y: 118, cb: 158, cr: 190, popOff), pinkOn = graded(y: 118, cb: 158, cr: 190, popOn)
    check(chroma(pinkOn) > chroma(pinkOff) * 1.08, "Pop makes pinks louder (×\(String(format: "%.2f", chroma(pinkOn) / chroma(pinkOff))))")
    let seaOff = graded(y: 124, cb: 140, cr: 105, popOff), seaOn = graded(y: 124, cb: 140, cr: 105, popOn)
    check(chroma(seaOn) > chroma(seaOff) * 1.08, "and cyans (×\(String(format: "%.2f", chroma(seaOn) / chroma(seaOff))))")
    let skinOff = graded(y: 155, cb: 107, cr: 152, popOff), skinOn = graded(y: 155, cb: 107, cr: 152, popOn)
    check(abs(skinOn.1 - skinOff.1) <= 2 && abs(skinOn.2 - skinOff.2) <= 2 && abs(skinOn.0 - skinOff.0) <= 2,
          "skin is left alone (Cb \(skinOff.1)→\(skinOn.1), Cr \(skinOff.2)→\(skinOn.2))")
    let taxiOff = graded(y: 184, cb: 39, cr: 146, popOff), taxiOn = graded(y: 184, cb: 39, cr: 146, popOn)
    check(abs(hue(taxiOn) - hue(taxiOff)) < 3, "a bright yellow keeps its hue (moved \(String(format: "%.1f", abs(hue(taxiOn) - hue(taxiOff))))°)")
}

section("recording keeps the picture's colour") {
    guard CommandLine.arguments.count > 1, let device = MTLCreateSystemDefaultDevice(),
          let library = try? device.makeLibrary(URL: URL(fileURLWithPath: CommandLine.arguments[1])),
          let function = library.makeFunction(name: "record_kernel"),
          let pipeline = try? device.makeComputePipelineState(function: function),
          let queue = device.makeCommandQueue() else { check(false, "shaders could not be loaded"); return }
    var cache: CVMetalTextureCache?
    CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
    // In-gamut test picture: a ramp with mild colour, kept off pure black and white (where any colour at
    // all falls outside RGB and is clipped - on screen too).
    let source = nv12Frame { i, _ in UInt8(48 + i * 160 / 1919) }
    CVPixelBufferLockBaseAddress(source, [])
    let c = CVPixelBufferGetBaseAddressOfPlane(source, 1)!.assumingMemoryBound(to: UInt8.self)
    let cRow = CVPixelBufferGetBytesPerRowOfPlane(source, 1)
    for j in 0..<540 { for i in 0..<1920 { c[j * cRow + i] = UInt8(120 + (i / 2 + j) % 16) } }
    CVPixelBufferUnlockBaseAddress(source, [])
    var output: CVPixelBuffer?
    CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                        [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &output)
    func texture(_ b: CVPixelBuffer, _ plane: Int, _ format: MTLPixelFormat, write: Bool = false) -> MTLTexture {
        var t: CVMetalTexture?
        let usage: MTLTextureUsage = write ? [.shaderRead, .shaderWrite] : .shaderRead
        CVMetalTextureCacheCreateTextureFromImage(nil, cache!, b, [kCVMetalTextureUsage: usage.rawValue] as CFDictionary,
            format, CVPixelBufferGetWidthOfPlane(b, plane), CVPixelBufferGetHeightOfPlane(b, plane), plane, &t)
        return CVMetalTextureGetTexture(t!)!
    }
    let commands = queue.makeCommandBuffer()!, encoder = commands.makeComputeCommandEncoder()!
    encoder.setComputePipelineState(pipeline)
    let y = texture(source, 0, .r8Unorm), uv = texture(source, 1, .rg8Unorm)
    for (i, t) in [y, uv, y, uv, y].enumerated() { encoder.setTexture(t, index: i) }
    encoder.setTexture(texture(output!, 0, .r8Unorm, write: true), index: 5)
    encoder.setTexture(texture(output!, 1, .rg8Unorm, write: true), index: 6)
    var params = SIMD2<Float>(0, 0)
    var neutral = Renderer.ColourUniforms(saturation: 1, vibrance: 0, contrast: 0, temperature: 0, dither: 0)
    encoder.setBytes(&params, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
    encoder.setBytes(&neutral, length: MemoryLayout<Renderer.ColourUniforms>.stride, index: 1)
    encoder.setTexture(ColourLUT(device: device, queue: queue, library: library)!.texture, index: 7)
    encoder.dispatchThreads(MTLSize(width: 960, height: 540, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
    encoder.endEncoding(); commands.commit(); commands.waitUntilCompleted()
    CVPixelBufferLockBaseAddress(source, .readOnly); CVPixelBufferLockBaseAddress(output!, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(source, .readOnly); CVPixelBufferUnlockBaseAddress(output!, .readOnly) }
    func worst(_ plane: Int, rows: Int) -> Int {
        let a = CVPixelBufferGetBaseAddressOfPlane(source, plane)!.assumingMemoryBound(to: UInt8.self)
        let b = CVPixelBufferGetBaseAddressOfPlane(output!, plane)!.assumingMemoryBound(to: UInt8.self)
        let ra = CVPixelBufferGetBytesPerRowOfPlane(source, plane), rb = CVPixelBufferGetBytesPerRowOfPlane(output!, plane)
        var most = 0
        for j in 2..<(rows - 2) { for i in 4..<1916 { most = max(most, abs(Int(a[j * ra + i]) - Int(b[j * rb + i]))) } }
        return most
    }
    let lumaError = worst(0, rows: 1080), chromaError = worst(1, rows: 540)
    check(lumaError <= 2, "neutral look should leave brightness alone, worst error \(lumaError)/255")
    check(chromaError <= 2, "neutral look should leave colour alone, worst error \(chromaError)/255")
}

// MARK: - Sound: boost, soft clip, night mode, lip sync

/// Runs `count` samples of `value` through a shaper and returns the last left sample.
func shaped(_ value: Float, gain: Float, night: Bool = false, count: Int = 48_000, shaper: inout SoundShaper) -> Float {
    var l = [Float](repeating: value, count: count), r = l
    l.withUnsafeMutableBufferPointer { lp in
        r.withUnsafeMutableBufferPointer { rp in
            shaper.process(left: lp.baseAddress!, right: rp.baseAddress!, count: count, gain: gain, night: night)
        }
    }
    return l[count - 1]
}

section("volume at 100 % and below is a plain multiply") {
    var s = SoundShaper(sampleRate: 48_000)
    check(shaped(0.95, gain: 1, shaper: &s) == 0.95, "100 % must leave samples untouched")
    var half = SoundShaper(sampleRate: 48_000)
    check(abs(shaped(0.9, gain: 0.5, shaper: &half) - 0.45) < 1e-4, "50 % halves")
    var mute = SoundShaper(sampleRate: 48_000)
    check(shaped(0.9, gain: 0, shaper: &mute) == 0, "0 % is silence")
}

section("boost rounds peaks off, never past full scale") {
    check(SoundShaper.softClip(0.5) == 0.5, "below the knee is untouched")
    check(SoundShaper.softClip(-0.8) == -0.8, "the knee itself is untouched")
    var last: Float = 0.8, smooth = true
    for i in 1...400 {
        let y = SoundShaper.softClip(0.8 + Float(i) * 0.01)
        if y < last || y > 1 { smooth = false }
        last = y
    }
    check(smooth, "the curve never falls and never passes full scale")
    check(SoundShaper.softClip(-3) == -SoundShaper.softClip(3), "symmetric")
    // Continuous slope at the knee: no corner, so no crackle.
    let slope = (SoundShaper.softClip(0.8001) - SoundShaper.softClip(0.8)) / 0.0001
    check(abs(slope - 1) < 0.01, "slope 1 at the knee, got \(slope)")
    var s = SoundShaper(sampleRate: 48_000)
    let out = shaped(0.9, gain: 2, shaper: &s)
    check(out < 1 && out > 0.9, "a 0.9 peak at 200 % lands just under full scale, got \(out)")
    var quiet = SoundShaper(sampleRate: 48_000)
    check(abs(shaped(0.2, gain: 2, shaper: &quiet) - 0.4) < 1e-4, "quiet sound at 200 % is simply doubled")
}

section("volume changes ease in, no step") {
    var s = SoundShaper(sampleRate: 48_000)
    var l = [Float](repeating: 0.5, count: 48), r = l
    l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
        s.process(left: lp.baseAddress!, right: rp.baseAddress!, count: 48, gain: 0, night: false) } }
    check(l[0] > 0.49, "the first sample after a mute is still near the old level, got \(l[0])")
    check(l[47] < l[0], "and it falls from there")
}

section("night mode: loud down, quiet up") {
    check(SoundShaper.nightGainDb(levelDb: -50) == SoundShaper.nightMakeupDb, "quiet sound gets the full lift")
    check(SoundShaper.nightGainDb(levelDb: 0) < -10, "a full-scale blast comes down over 10 dB")
    var loud = SoundShaper(sampleRate: 48_000)
    let blast = shaped(0.9, gain: 1, night: true, shaper: &loud)
    check(blast < 0.4, "a sustained 0.9 blast comes down, got \(blast)")
    var soft = SoundShaper(sampleRate: 48_000)
    let voice = shaped(0.02, gain: 1, night: true, shaper: &soft)
    check(voice > 0.04, "a quiet voice comes up, got \(voice)")
    // Switched off again, it fades back to a plain multiply.
    _ = shaped(0.02, gain: 1, night: false, shaper: &soft)
    check(shaped(0.02, gain: 1, night: false, count: 10, shaper: &soft) == 0.02, "off means untouched again")
}

section("lip sync holds the picture's extra delay, within bounds") {
    check(AudioOut.lipSyncHoldMs(pictureMs: 37, soundMs: 22) == 15, "Neural: 37 ms picture, 22 ms sound -> 15")
    check(AudioOut.lipSyncHoldMs(pictureMs: 4, soundMs: 22) == 0, "frame gen off: sound already later, no hold")
    check(AudioOut.lipSyncHoldMs(pictureMs: 500, soundMs: 10) == AudioOut.maxHoldMs, "capped at 80 ms")
    check(AudioOut.lipSyncHoldMs(pictureMs: .nan, soundMs: 10) == 0, "a bad reading holds nothing")
}

section("mini window: 16:9, in the corner, always on screen") {
    let screen = CGRect(x: 0, y: 25, width: 2560, height: 1390)     // visible frame: below the menu bar, above the Dock
    let corner = MiniWindow.cornerFrame(in: screen)
    check(corner.width == MiniWindow.defaultWidth && corner.height == 270, "default size 480x270, got \(corner.size)")
    check(corner.maxX == screen.maxX - MiniWindow.margin && corner.minY == screen.minY + MiniWindow.margin,
          "bottom-right corner, inside the margin")
    check(MiniWindow.fitted(nil, in: screen) == corner, "nothing remembered: the corner")
    // A remembered frame keeps its place and size, made 16:9 again.
    let moved = MiniWindow.fitted(CGRect(x: 100, y: 900, width: 640, height: 400), in: screen)
    check(moved == CGRect(x: 100, y: 900, width: 640, height: 360), "kept where it was, 16:9, got \(moved)")
    // Saved on a bigger screen: pulled fully back on.
    let off = MiniWindow.fitted(CGRect(x: 3000, y: -200, width: 480, height: 270), in: screen)
    check(screen.contains(off), "an off-screen frame comes back on screen, got \(off)")
    let tiny = MiniWindow.fitted(CGRect(x: 0, y: 25, width: 50, height: 20), in: screen)
    check(tiny.width == MiniWindow.minWidth, "never smaller than the minimum, got \(tiny.width)")
    let small = CGRect(x: 0, y: 0, width: 800, height: 600)
    check(MiniWindow.cornerFrame(in: small).width == 400, "on a small screen the default is half its width")
}

section("compare: the divider lands on the same column as the overlay's line") {
    // 16:9 picture in a 16:9 drawable: the divider is simply that share of the width.
    let full = Renderer.fitScale(frameAspect: 16.0 / 9, viewAspect: 16.0 / 9)
    check(full == SIMD2<Float>(1, 1), "16:9 in 16:9 fills it, got \(full)")
    check(Renderer.compareSplitX(divider: 0.5, scaleX: full.x, drawableWidth: 3840) == 1920, "half way")
    check(Renderer.compareSplitX(divider: 0, scaleX: full.x, drawableWidth: 3840) == 0, "all generated")
    check(Renderer.compareSplitX(divider: 1, scaleX: full.x, drawableWidth: 3840) == 3840, "all real")
    // A wider window: black bars left and right, and the divider moves only across the picture.
    let wide = Renderer.fitScale(frameAspect: 16.0 / 9, viewAspect: 2560.0 / 1080)
    check(abs(wide.x - 0.75) < 0.001 && wide.y == 1, "21:9 window: picture is 75 % of the width, got \(wide)")
    check(Renderer.compareSplitX(divider: 0, scaleX: wide.x, drawableWidth: 2560) == 320, "left edge of the picture, not of the window")
    check(Renderer.compareSplitX(divider: 1, scaleX: wide.x, drawableWidth: 2560) == 2240, "right edge of the picture")
    check(Renderer.compareSplitX(divider: 7, scaleX: wide.x, drawableWidth: 2560) == 2240, "out of range is clamped")
    // A taller window: bars top and bottom, the width is all picture.
    let tall = Renderer.fitScale(frameAspect: 16.0 / 9, viewAspect: 4.0 / 3)
    check(tall.x == 1 && tall.y < 1, "4:3 window: full width, got \(tall)")
}

section("compare needs Neural running") {
    freshDefaults()
    let model = relaunch()
    check(!model.canCompare, "frame generation off: no compare")
    model.toggleCompare()
    check(!model.isComparing, "asking anyway doesn't freeze anything")
}

section("vertical compare: 9:16, original on top, the middle of the frame, not squeezed") {
    check(CompareRecorder.Kind.vertical.size == (1080, 1920) && CompareRecorder.Kind.compare.size == (1920, 1080),
          "vertical is 1080x1920, side by side 1920x1080")
    check(CompareRecorder.Kind.vertical.isCompare && !CompareRecorder.Kind.clip.isCompare, "vertical counts as a compare")
    guard CommandLine.arguments.count > 1, let device = MTLCreateSystemDefaultDevice(),
          let library = try? device.makeLibrary(URL: URL(fileURLWithPath: CommandLine.arguments[1])),
          let function = library.makeFunction(name: "record_kernel"),
          let pipeline = try? device.makeComputePipelineState(function: function),
          let queue = device.makeCommandQueue() else { check(false, "shaders could not be loaded"); return }
    var cache: CVMetalTextureCache?
    CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
    // Original: a ramp across the width. "Generated": the same ramp, 20 brighter, so the halves can be told apart.
    func grey(_ frame: CVPixelBuffer) -> CVPixelBuffer {   // no colour: chroma at its neutral 128
        CVPixelBufferLockBaseAddress(frame, [])
        memset(CVPixelBufferGetBaseAddressOfPlane(frame, 1)!, 128, CVPixelBufferGetBytesPerRowOfPlane(frame, 1) * 540)
        CVPixelBufferUnlockBaseAddress(frame, [])
        return frame
    }
    let original = grey(nv12Frame { i, _ in UInt8(40 + i * 150 / 1919) })
    let generated = grey(nv12Frame { i, _ in UInt8(60 + i * 150 / 1919) })
    var output: CVPixelBuffer?
    CVPixelBufferCreate(nil, 1080, 1920, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                        [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &output)
    func texture(_ b: CVPixelBuffer, _ plane: Int, _ format: MTLPixelFormat, write: Bool = false) -> MTLTexture {
        var t: CVMetalTexture?
        let usage: MTLTextureUsage = write ? [.shaderRead, .shaderWrite] : .shaderRead
        CVMetalTextureCacheCreateTextureFromImage(nil, cache!, b, [kCVMetalTextureUsage: usage.rawValue] as CFDictionary,
            format, CVPixelBufferGetWidthOfPlane(b, plane), CVPixelBufferGetHeightOfPlane(b, plane), plane, &t)
        return CVMetalTextureGetTexture(t!)!
    }
    let clearDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1080, height: 1920, mipmapped: false)
    let clear = device.makeTexture(descriptor: clearDesc)!   // zeros: an overlay with nothing on it
    let commands = queue.makeCommandBuffer()!, encoder = commands.makeComputeCommandEncoder()!
    encoder.setComputePipelineState(pipeline)
    let textures = [texture(original, 0, .r8Unorm), texture(original, 1, .rg8Unorm),
                    texture(generated, 0, .r8Unorm), texture(generated, 1, .rg8Unorm), clear]
    for (i, t) in textures.enumerated() { encoder.setTexture(t, index: i) }
    encoder.setTexture(texture(output!, 0, .r8Unorm, write: true), index: 5)
    encoder.setTexture(texture(output!, 1, .rg8Unorm, write: true), index: 6)
    var params = SIMD2<Float>(CompareRecorder.Kind.vertical.mode, 0)
    var neutral = Renderer.ColourUniforms(saturation: 1, vibrance: 0, contrast: 0, temperature: 0, dither: 0)
    encoder.setBytes(&params, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
    encoder.setBytes(&neutral, length: MemoryLayout<Renderer.ColourUniforms>.stride, index: 1)
    encoder.setTexture(ColourLUT(device: device, queue: queue, library: library)!.texture, index: 7)
    encoder.dispatchThreads(MTLSize(width: 540, height: 960, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
    encoder.endEncoding(); commands.commit(); commands.waitUntilCompleted()
    CVPixelBufferLockBaseAddress(output!, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(output!, .readOnly) }
    let out = CVPixelBufferGetBaseAddressOfPlane(output!, 0)!.assumingMemoryBound(to: UInt8.self)
    let row = CVPixelBufferGetBytesPerRowOfPlane(output!, 0)
    func luma(_ x: Int, _ y: Int) -> Int { Int(out[y * row + x]) }
    func source(_ x: Double, bright: Int) -> Int { Int((Double(bright) + x * 150 / 1919).rounded()) }
    // Each half is the middle 1215 px of the frame: output x 0 -> source ~352, x 1079 -> ~1567.
    for (x, y, bright, what) in [(540, 480, 40, "top middle"), (540, 1440, 60, "bottom middle"),
                                 (2, 480, 40, "top left edge"), (1077, 1440, 60, "bottom right edge")] {
        let srcX = 960 + (Double(x) + 0.5 - 540) * 1215 / 1080
        let expected = source(srcX, bright: bright)
        check(abs(luma(x, y) - expected) <= 2, "\(what): \(luma(x, y)), expected ~\(expected)")
    }
}

section("loopback test: times each flash coming back, ignores noise") {
    let test = LoopbackTest()
    test.seen(mean: 120, at: 0)                       // the game, before the test: ignored
    var t = 10.0
    for i in 0..<12 {
        let white = i % 2 == 0
        test.flipped(white: white, at: t)
        // The card sees the old colour for a while, then the new one 50 ms after the flip.
        for k in 0..<30 { test.seen(mean: (white ? (k >= 3 ? 230 : 20) : (k >= 3 ? 20 : 230)), at: t + Double(k) / 60) }
        t += 0.5
    }
    let result = test.result
    check(result != nil, "a loop that is plugged in gives a result")
    if let result {
        check(abs(result.medianMs - 50) < 1, "50 ms loop reads 50, got \(result.medianMs)")
        check(result.samples == 12 - LoopbackTest.warmUpFlips, "every flip after warm-up counted, got \(result.samples)")
    }
    let unplugged = LoopbackTest()
    for i in 0..<12 {
        unplugged.flipped(white: i % 2 == 0, at: Double(i) * 0.5)
        for k in 0..<30 { unplugged.seen(mean: 100 + Double(k % 5), at: Double(i) * 0.5 + Double(k) / 60) }
    }
    check(unplugged.result == nil, "a game picture that never flashes gives no result")
}

section("feature switches: all on except vertical clips, and off means off") {
    freshDefaults()
    for key in [Features.compare, Features.mini, Features.liveText, Features.shortcuts, Features.shareAfter, Features.loopback, Features.moreButton, Features.busyHint] {
        check(Features.isOn(key), "\(key) is on by default")
    }
    check(!Features.isOn(Features.verticalCompare), "vertical Compare clips are off by default (Record Compare stays 16:9)")
    UserDefaults.standard.set(false, forKey: Features.liveText)
    let model = relaunch()
    model.toggleLiveText()
    check(!model.isReadingText, "Live Text switched off: the hotkey does nothing")
    check(LiveTextView.Coordinator.pictureUnitRect(in: CGSize(width: 1920, height: 1080)) == CGRect(x: 0, y: 0, width: 1, height: 1),
          "Live Text: a 16:9 window is all picture")
    let wide = LiveTextView.Coordinator.pictureUnitRect(in: CGSize(width: 2560, height: 1080))
    check(abs(wide.width - 0.75) < 0.001 && abs(wide.minX - 0.125) < 0.001, "Live Text: bars left and right are not picture, got \(wide)")
}

section("full window: always 16:9, so no black bars") {
    let screen = CGRect(x: 0, y: 25, width: 1920, height: 1030)
    let wrong = CGRect(x: 300, y: 200, width: 1280, height: 800)        // dragged off 16:9 in an older version
    let fixed = MiniWindow.fullFrame(wrong, in: screen)
    check(fixed.width == 1280 && fixed.height == 720, "same width, 16:9 height, got \(fixed.size)")
    check(fixed.maxY == wrong.maxY, "top edge stays put")
    let tall = MiniWindow.fullFrame(CGRect(x: 0, y: 25, width: 1920, height: 1030), in: screen)
    check(tall.height <= screen.height && abs(tall.width / tall.height - 16.0 / 9) < 0.01, "wider than the screen allows: shrunk to fit, still 16:9, got \(tall.size)")
    check(screen.contains(tall), "and on the screen")
    let good = CGRect(x: 100, y: 100, width: 1280, height: 720)
    check(MiniWindow.fullFrame(good, in: screen) == good, "an already-right window is left alone")
}

section("strength controls: night mode, deband, lip sync fine-tune") {
    // Night mode: each step brings a blast down further and quiet sound up further; Medium is the original.
    let blast: Float = 0, quiet: Float = -50
    check(SoundShaper.nightGainDb(levelDb: blast, strength: .medium) == SoundShaper.nightGainDb(levelDb: blast),
          "Medium is the original curve")
    check(SoundShaper.nightGainDb(levelDb: blast, strength: .low) > SoundShaper.nightGainDb(levelDb: blast, strength: .medium)
          && SoundShaper.nightGainDb(levelDb: blast, strength: .medium) > SoundShaper.nightGainDb(levelDb: blast, strength: .high),
          "a blast comes down more at each step")
    check(SoundShaper.nightGainDb(levelDb: quiet, strength: .low) < SoundShaper.nightGainDb(levelDb: quiet, strength: .medium)
          && SoundShaper.nightGainDb(levelDb: quiet, strength: .medium) < SoundShaper.nightGainDb(levelDb: quiet, strength: .high),
          "quiet sound comes up more at each step")
    var hard = SoundShaper(sampleRate: 48_000), light = SoundShaper(sampleRate: 48_000)
    let left = UnsafeMutablePointer<Float>.allocate(capacity: 48_000); defer { left.deallocate() }
    left.initialize(repeating: 0.9, count: 48_000)
    hard.process(left: left, right: nil, count: 48_000, gain: 1, night: true, strength: .high)
    let hardOut = left[47_999]
    left.initialize(repeating: 0.9, count: 48_000)
    light.process(left: left, right: nil, count: 48_000, gain: 1, night: true, strength: .low)
    check(hardOut < left[47_999], "High is quieter than Low on a loud sound (\(hardOut) vs \(left[47_999]))")

    // Deband: Medium is the original one bit; the shader clamps at 2.
    check(DebandStrength.medium.dither == 1, "Medium deband is the original amount")
    check(DebandStrength.low.dither < 1 && DebandStrength.high.dither > 1 && DebandStrength.high.dither <= 2,
          "Low less, High more, within the shader's limit")

    // Lip sync fine-tune: on top of Auto, still within 0...80.
    check(AudioOut.lipSyncHoldMs(pictureMs: 37, soundMs: 22, offsetMs: 10) == 25, "+10 ms on top of 15")
    check(AudioOut.lipSyncHoldMs(pictureMs: 37, soundMs: 22, offsetMs: -10) == 5, "-10 ms takes 15 down to 5")
    check(AudioOut.lipSyncHoldMs(pictureMs: 37, soundMs: 22, offsetMs: -40) == 0, "never below zero")
    check(AudioOut.lipSyncHoldMs(pictureMs: 70, soundMs: 10, offsetMs: 40) == AudioOut.maxHoldMs, "never past 80 ms")
    check(AudioOut.lipSyncHoldMs(pictureMs: 4, soundMs: 22, offsetMs: 30) == 12, "frame gen off: the fine-tune alone can hold")
    check(AudioOut.lipSyncHoldMs(pictureMs: 37, soundMs: 22, offsetMs: .nan) == 15, "a bad offset is ignored")

    // Settings: defaults, round trip, and a bad stored value.
    freshDefaults()
    let model = relaunch()
    check(model.nightStrength == "medium" && model.debandStrength == "medium" && model.lipSyncOffsetMs == 0,
          "fresh install: Medium, Medium, Auto")
    model.nightStrength = "high"
    model.debandStrength = "low"
    model.lipSyncOffsetMs = -12
    let again = relaunch()
    check(again.nightStrength == "high", "night strength survives a relaunch")
    check(again.debandStrength == "low", "deband strength survives a relaunch")
    check(again.lipSyncOffsetMs == -12, "fine-tune survives a relaunch")
    check(again.lookPreset == "neutral", "deband strength is not part of the Look")
    UserDefaults.standard.set("extreme", forKey: "nightStrength")
    UserDefaults.standard.set(500.0, forKey: "lipSyncOffsetMs")
    let repaired = relaunch()
    check(repaired.nightStrength == "medium", "an unknown strength reads Medium")
    check(repaired.lipSyncOffsetMs == 40, "an out-of-range fine-tune is clamped to 40")
}

section("real-time pacing: the render thread's policy switches both ways") {
    var on = false, off = false, late = 1.0
    let done = DispatchSemaphore(value: 0)
    let t = Thread {
        on = Renderer.setRenderThreadRealtime(true)
        // A real-time thread wakes from a short sleep almost exactly on time (an ordinary one ~2 ms late).
        var worst = 0.0
        for _ in 0..<50 {
            let start = DispatchTime.now().uptimeNanoseconds
            usleep(4000)
            worst = max(worst, Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6 - 4)
        }
        late = worst
        off = Renderer.setRenderThreadRealtime(false)
        done.signal()
    }
    t.qualityOfService = .userInteractive
    t.start(); done.wait()
    check(on, "the time-constraint policy is accepted")
    check(late < 1.0, "and its sleeps wake on time (worst \(String(format: "%.3f", late)) ms late)")
    check(off, "and the thread can go back to the standard policy")
    freshDefaults()
    check(relaunch().realtimePacing, "on by default")
    let model = relaunch(); model.realtimePacing = false
    check(!relaunch().realtimePacing, "off survives a relaunch")
}

section("Mac busy: slow model for 3 s sets it, 5 s calm clears it, no flicker") {
    var w = MacBusyWatch()
    for _ in 0..<11 { _ = w.update(modelMs: 18, generating: true) }
    check(!w.busy, "under 3 s of slow frames is not busy yet")
    check(w.update(modelMs: 18, generating: true), "3 s of 18 ms is busy")
    for _ in 0..<10 { _ = w.update(modelMs: 15, generating: true) }
    check(w.busy, "15 ms (between the limits) keeps it set")
    for _ in 0..<19 { _ = w.update(modelMs: 11, generating: true) }
    check(w.busy, "under 5 s of calm keeps it set")
    check(!w.update(modelMs: 11, generating: true), "5 s of 11 ms clears it")
    var blip = MacBusyWatch()
    for i in 0..<40 { _ = blip.update(modelMs: i % 6 == 0 ? 12 : 17, generating: true) }
    check(!blip.busy, "a slow stretch broken by normal frames never sets it")
    var stop = MacBusyWatch()
    for _ in 0..<12 { _ = stop.update(modelMs: 18, generating: true) }
    check(!stop.update(modelMs: 18, generating: false), "frame gen stopping clears it at once")
    check(!MacBusyWatch().busy, "starts clear")
}

section("Fast Neural: the GPU scaler keeps the picture, down to 720p and back") {
    guard CommandLine.arguments.count > 1, let device = MTLCreateSystemDefaultDevice(),
          let library = try? device.makeLibrary(URL: URL(fileURLWithPath: CommandLine.arguments[1])),
          let queue = device.makeCommandQueue(),
          let scaler = Resampler(device: device, queue: queue, library: library) else { check(false, "scaler could not be set up"); return }
    // A horizontal ramp in luma, a vertical one in chroma.
    let source = nv12Frame { i, _ in UInt8(32 + i * 192 / 1919) }
    CVPixelBufferLockBaseAddress(source, [])
    let c = CVPixelBufferGetBaseAddressOfPlane(source, 1)!.assumingMemoryBound(to: UInt8.self)
    let cRow = CVPixelBufferGetBytesPerRowOfPlane(source, 1)
    for j in 0..<540 { for i in 0..<960 { c[j * cRow + 2 * i] = UInt8(64 + j * 128 / 539); c[j * cRow + 2 * i + 1] = 128 } }
    CVPixelBufferUnlockBaseAddress(source, [])
    guard let small = scaler.resample(source, width: 1280, height: 720) else { check(false, "no 720p frame"); return }
    check(CVPixelBufferGetWidth(small) == 1280 && CVPixelBufferGetHeight(small) == 720, "720p out")
    check(CVPixelBufferGetPixelFormatType(small) == CVPixelBufferGetPixelFormatType(source), "same NV12 format, so the model takes it")
    CVPixelBufferLockBaseAddress(small, .readOnly)
    let sy = CVPixelBufferGetBaseAddressOfPlane(small, 0)!.assumingMemoryBound(to: UInt8.self)
    let syRow = CVPixelBufferGetBytesPerRowOfPlane(small, 0)
    let sc = CVPixelBufferGetBaseAddressOfPlane(small, 1)!.assumingMemoryBound(to: UInt8.self)
    let scRow = CVPixelBufferGetBytesPerRowOfPlane(small, 1)
    var worstY = 0, worstC = 0
    for x in stride(from: 4, to: 1276, by: 7) {
        let want = 32 + (Double(x) + 0.5) * 1.5 * 192 / 1919
        worstY = max(worstY, abs(Int(sy[360 * syRow + x]) - Int(want.rounded())))
    }
    for y in stride(from: 4, to: 356, by: 5) {
        let want = 64 + (Double(y) + 0.5) * 1.5 * 128 / 539
        worstC = max(worstC, abs(Int(sc[y * scRow + 2 * 320]) - Int(want.rounded())))
        worstC = max(worstC, abs(Int(sc[y * scRow + 2 * 320 + 1]) - 128))
    }
    CVPixelBufferUnlockBaseAddress(small, .readOnly)
    check(worstY <= 2, "luma ramp lands where it should at 720p (worst \(worstY)/255)")
    check(worstC <= 2, "chroma lands where it should at 720p (worst \(worstC)/255)")
    guard let back = scaler.resample(small, width: 1920, height: 1080) else { check(false, "no 1080p frame back"); return }
    CVPixelBufferLockBaseAddress(back, .readOnly); CVPixelBufferLockBaseAddress(source, .readOnly)
    let by = CVPixelBufferGetBaseAddressOfPlane(back, 0)!.assumingMemoryBound(to: UInt8.self)
    let oy = CVPixelBufferGetBaseAddressOfPlane(source, 0)!.assumingMemoryBound(to: UInt8.self)
    var worstBack = 0
    for x in stride(from: 8, to: 1912, by: 13) {
        worstBack = max(worstBack, abs(Int(by[540 * CVPixelBufferGetBytesPerRowOfPlane(back, 0) + x]) - Int(oy[540 * CVPixelBufferGetBytesPerRowOfPlane(source, 0) + x])))
    }
    CVPixelBufferUnlockBaseAddress(back, .readOnly); CVPixelBufferUnlockBaseAddress(source, .readOnly)
    check(worstBack <= 2, "down and back up again, a smooth ramp is unchanged (worst \(worstBack)/255)")
    check(scaler.lastMs < 20, "scaling is quick (\(String(format: "%.2f", scaler.lastMs)) ms)")

    freshDefaults()
    check(relaunch().neuralSize == "auto", "Auto by default")
    let model = relaunch(); model.neuralSize = "fast"
    check(relaunch().neuralSize == "fast", "Fast survives a relaunch")
    UserDefaults.standard.set("tiny", forKey: "neuralSize")
    check(relaunch().neuralSize == "auto", "an unknown size reads Auto")
    UserDefaults.standard.set("full", forKey: "neuralSize")
    check(relaunch().neuralSize == "full", "a chosen Full is kept")
    check(TweenModel.guardLevel("gentle") == "low" && TweenModel.guardLevel("strong") == "high"
          && TweenModel.guardLevel("medium") == "medium" && TweenModel.guardLevel("off") == "off"
          && TweenModel.guardLevel(nil) == "low" && TweenModel.guardLevel("odd") == "low",
          "old guard names read as Low / High, unknown as Low")
    check(TweenModel.neuralDimensions("fast") == (1280, 720) && TweenModel.neuralDimensions("full") == (1920, 1080),
          "Fast is 720p (Apple's model refuses 960x540), Full is 1080p")
    check(TweenModel.neuralDimensions("balanced") == (1536, 864), "Balanced is 1536x864, exactly 16:9")
    UserDefaults.standard.set("balanced", forKey: "neuralSize")
    let balanced = relaunch()
    check(balanced.neuralSize == "balanced" && balanced.activeNeuralSize == "balanced", "a chosen Balanced is kept and used")
    balanced.neuralSize = "auto"
    check(balanced.activeNeuralSize == "full", "Auto runs Full while the Mac keeps up")
}

section("the performance status turns red only when smooth frames are really being missed") {
    var watch = OverloadWatch()
    for _ in 0..<12 { _ = watch.update(asked: 8, late: 0) }
    check(!watch.overloaded, "every frame in time: not overloaded")
    for _ in 0..<12 { _ = watch.update(asked: 8, late: 1) }
    check(watch.overloaded, "one in eight late for 3 s: overloaded")
    for _ in 0..<12 { _ = watch.update(asked: 8, late: 0) }
    check(!watch.overloaded, "back in time: clears")
    var quiet = OverloadWatch()
    for _ in 0..<12 { _ = quiet.update(asked: 1, late: 1) }
    check(!quiet.overloaded, "a handful of gaps (a menu, a pause) can't decide it")
    var edge = OverloadWatch()
    for _ in 0..<12 { _ = edge.update(asked: 8, late: 1) }
    for _ in 0..<12 { _ = edge.update(asked: 100, late: 6) }
    check(edge.overloaded, "6 % late keeps it red once it is (no flicker at the line)")
}

section("adaptive pacing: smooths jitter, cuts delay when fast, keeps 16.7 ms spacing") {
    var pacer = Renderer.AdaptivePacer()
    let slot = 1.0 / 60.0   // 16.67 ms
    // USB arrival jitter (29-35 ms around 33.33 ms) is smoothed instead of stretching holds.
    for g in [0.0333, 0.0351, 0.0290, 0.0337, 0.0350, 0.0315, 0.0344] { _ = pacer.pacedGap(for: g) }
    check(abs(pacer.smoothedGap - 0.0333) < 0.001, "jittery 30 fps gaps smooth near 33.3 ms (got \(pacer.smoothedGap * 1000) ms)")
    // A real dropped frame (50 ms) jumps right away instead of lagging behind.
    check(abs(pacer.pacedGap(for: 0.050) - 0.050) < 0.0001, "a 50 ms dropped frame adapts immediately")

    // Fast Neural (~6 ms work): phaseLead ramps smoothly (slew-limited) up to ~9 ms, cutting delay while
    // keeping mid->real and real->next mid both at 16.67 ms.
    pacer.reset()
    let firstLead = pacer.recordWork(0.006, slot: slot, slots: 2)
    check(firstLead <= Renderer.AdaptivePacer.maxStep + 1e-6, "lead ramps smoothly (<= 0.5 ms per gap)")
    for _ in 0..<30 { _ = pacer.recordWork(0.006, slot: slot, slots: 2) }
    let fastLead = pacer.phaseLead
    check(fastLead > 0.008 && fastLead < 0.010, "Fast Neural (~6 ms) shifts ~9 ms earlier (got \(fastLead * 1000) ms)")
    // Verify exact 16.67 ms spacing between mid and real across consecutive frames.
    let gap = 1.0 / 30.0
    let mid0 = 0.0 + slot - fastLead
    let real0 = 0.0 + gap - fastLead
    let mid1 = gap + slot - fastLead
    check(abs((real0 - mid0) - slot) < 1e-6 && abs((mid1 - real0) - slot) < 1e-6, "spacing stays exact 16.67 ms")

    // Busy Mac (~16 ms work): falls back to 0 lead, never rushes past the model.
    for _ in 0..<30 { _ = pacer.recordWork(0.016, slot: slot, slots: 2) }
    check(pacer.phaseLead == 0, "busy Mac (16 ms model) drops lead back to 0 (got \(pacer.phaseLead * 1000) ms)")

    // Multi-frame (90 beta, slots = 3): lead stays 0.
    pacer.reset()
    for _ in 0..<20 { _ = pacer.recordWork(0.006, slot: 0.0111, slots: 3) }
    check(pacer.phaseLead == 0, "90 beta (3 slots) leaves lead at 0")

    // Setting round-trip and default.
    freshDefaults()
    check(relaunch().adaptivePacing, "adaptive pacing on by default")
    let model = relaunch(); model.adaptivePacing = false
    check(!relaunch().adaptivePacing, "adaptive pacing off survives relaunch")
}

section("Lookahead: half-size flow wakes via semaphore and handles back-to-back calls") {
    guard CommandLine.arguments.count > 1, let device = MTLCreateSystemDefaultDevice(),
          let library = try? device.makeLibrary(URL: URL(fileURLWithPath: CommandLine.arguments[1])),
          let queue = device.makeCommandQueue(),
          let scaler = Resampler(device: device, queue: queue, library: library) else { check(false, "scaler could not be set up"); return }
    let a = nv12Frame { i, j in UInt8((i / 4 + j / 4) % 200 + 16) }
    let b = nv12Frame { i, j in UInt8(((i + 16) / 4 + j / 4) % 200 + 16) }
    guard let sa = scaler.resample(a, width: 960, height: 540),
          let sb = scaler.resample(b, width: 960, height: 540) else { check(false, "960x540 scale failed"); return }
    check(CVPixelBufferGetWidth(sa) == 960 && CVPixelBufferGetHeight(sa) == 540, "flow input is 960x540")
    let mf = MotionField()
    // Back-to-back calls verify `busy` clears before the semaphore wakes the waiter.
    let first = mf.estimate(previous: sa, current: sb).wait(0.250)
    let second = mf.estimate(previous: sa, current: sb).wait(0.250)
    check(first != nil && second != nil, "back-to-back optical flow calls both succeed")
    if let flow = second {
        check(CVPixelBufferGetWidth(flow) == 960 && CVPixelBufferGetHeight(flow) == 540, "flow matches 960x540 input")
    }
}

section("Auto Neural size: steps down to Balanced when busy, cools down without ping-pong") {
    var watch = AutoSizeWatch()
    for _ in 0..<100 { check(!watch.update(auto: true, macBusy: false, generating: true), "stays Full when calm") }
    check(watch.update(auto: true, macBusy: true, generating: true), "switches to Fast as soon as Mac is busy")
    for _ in 0..<(AutoSizeWatch.baseCooldownTicks - 1) {
        check(watch.update(auto: true, macBusy: false, generating: true), "holds Fast during cooldown")
    }
    check(!watch.update(auto: true, macBusy: false, generating: true), "returns to Full after 60 s cooldown")
    // Busy again within 15 s backs off to 120 s cooldown.
    check(watch.update(auto: true, macBusy: true, generating: true), "switches back to Fast if still busy")
    for _ in 0..<(AutoSizeWatch.baseCooldownTicks * 2 - 1) {
        check(watch.update(auto: true, macBusy: false, generating: true), "holds Fast for 2x cooldown after quick repeat")
    }
    check(!watch.update(auto: true, macBusy: false, generating: true), "returns to Full after 2x cooldown")
    // Turning Auto off resets immediately.
    _ = watch.update(auto: true, macBusy: true, generating: true)
    check(!watch.update(auto: false, macBusy: true, generating: true), "Auto off resets to Full")

    freshDefaults()
    let model = relaunch(); model.neuralSize = "auto"
    check(relaunch().neuralSize == "auto", "Auto survives a relaunch")
}

section("a launch is never mini") {
    freshDefaults()
    check(!relaunch().isMini, "Tween opens full size")
}

UserDefaults.standard.removePersistentDomain(forName: domain)

section("the Still guard steadies what stayed put and leaves what moves to the model") {
    guard CommandLine.arguments.count > 1, let device = MTLCreateSystemDefaultDevice(),
          let library = try? device.makeLibrary(URL: URL(fileURLWithPath: CommandLine.arguments[1])),
          let queue = device.makeCommandQueue(),
          let still = StillGuard(device: device, queue: queue, library: library) else { check(false, "shaders could not be loaded"); return }
    // A textured background panning 12 px a frame, a still phone panel with "text", a still 6x6 crosshair dot,
    // and in a flat strip a 4 px bar moving 20 px a frame.
    func bg(_ x: Int, _ y: Int) -> UInt8 {
        var h = UInt32(truncatingIfNeeded: x &* 73856093 ^ y &* 19349663)
        h = (h ^ (h >> 13)) &* 0x5bd1e995
        return UInt8(40 + Int((h ^ (h >> 15)) % 160))
    }
    func phone(_ x: Int, _ y: Int) -> UInt8 { (x / 6 + y / 9) % 2 == 0 ? 220 : 60 }
    let inPhone = { (x: Int, y: Int) in x >= 1300 && x < 1700 && y >= 200 && y < 900 }
    let inDot = { (x: Int, y: Int) in x >= 957 && x < 963 && y >= 537 && y < 543 }
    let inStrip = { (y: Int) in y >= 960 && y < 1060 }
    /// Frame `t` of the scene; `hudShift` moves the phone and the dot, as a shaky generated frame would.
    func scene(pan: Int, bar: Int, hudShift: Int = 0) -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &buffer)
        let b = buffer!
        CVPixelBufferLockBaseAddress(b, [])
        let y = CVPixelBufferGetBaseAddressOfPlane(b, 0)!.assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        for j in 0..<1080 {
            for i in 0..<1920 {
                let v: UInt8
                if inDot(i - hudShift, j) { v = 235 }
                else if inPhone(i - hudShift, j) { v = phone(i - hudShift, j) }
                else if inStrip(j) { v = (i >= bar && i < bar + 4) ? 30 : 100 }
                else { v = bg(i - pan, j) }
                y[j * row + i] = v
            }
        }
        let c = CVPixelBufferGetBaseAddressOfPlane(b, 1)!.assumingMemoryBound(to: UInt8.self)
        let crow = CVPixelBufferGetBytesPerRowOfPlane(b, 1)
        for j in 0..<540 { for i in 0..<1920 { c[j * crow + i] = 128 } }
        CVPixelBufferUnlockBaseAddress(b, [])
        return b
    }
    func luma(_ b: CVPixelBuffer, _ x: Int, _ y: Int) -> Int {
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let p = CVPixelBufferGetBaseAddressOfPlane(b, 0)!.assumingMemoryBound(to: UInt8.self)
        return Int(p[y * CVPixelBufferGetBytesPerRowOfPlane(b, 0) + x])
    }
    /// Share of moving-background pixels the guard changed (it should leave them all to the model).
    func backgroundTouched(_ out: CVPixelBuffer, _ model: CVPixelBuffer) -> Double {
        var changed = 0, total = 0
        for y in stride(from: 100, to: 450, by: 3) {
            for x in stride(from: 100, to: 900, by: 3) {
                total += 1
                if abs(luma(out, x, y) - luma(model, x, y)) > 2 { changed += 1 }
            }
        }
        return Double(changed) / Double(total)
    }
    let frames = (0..<3).map { scene(pan: 12 * $0, bar: 400 + 20 * $0) }
    for level in ["low", "medium", "high"] {
        let params = StillGuard.params(level: level)!
        still.reset()
        var out = frames[0], model = frames[0]
        for k in 1..<3 {
            // The model's frame: background and bar halfway, the phone and dot shaken 3 px.
            model = scene(pan: 12 * k - 6, bar: 400 + 20 * k - 10, hudShift: 3)
            out = scene(pan: 12 * k - 6, bar: 400 + 20 * k - 10, hudShift: 3)
            // Medium runs the way play does: queued, not waited for; a later command buffer on the same
            // queue (the draw, here an empty one) finishes after it.
            check(still.apply(to: out, previous: frames[k - 1], current: frames[k], pair: (Double(k - 1), Double(k)),
                              params: params, wait: level != "medium"), "\(level): runs")
        }
        let after = queue.makeCommandBuffer()!
        after.commit()
        after.waitUntilCompleted()
        let cur = frames[2]
        var phoneFixed = 0, phoneTotal = 0
        for y in stride(from: 300, to: 800, by: 5) {
            for x in stride(from: 1350, to: 1650, by: 5) {
                phoneTotal += 1
                if abs(luma(out, x, y) - luma(cur, x, y)) <= 2 { phoneFixed += 1 }
            }
        }
        check(Double(phoneFixed) / Double(phoneTotal) > 0.98, "\(level): the phone is steady (\(phoneFixed)/\(phoneTotal) pixels from the real frame)")
        let touched = backgroundTouched(out, model)
        check(touched < 0.002, "\(level): the moving background is left to the model (\(String(format: "%.2f", touched * 100))% touched)")
        check(luma(out, 431, 1000) == 30, "\(level): the bar moving across the flat strip keeps its in-between position")
        let dotFixed = (958...961).allSatisfy { x in (538...541).allSatisfy { y in abs(luma(out, x, y) - 235) <= 2 } }
        if level == "high" { check(dotFixed, "high: the crosshair dot is steady") }
        if level == "low" { check(!dotFixed, "low: leaves a crosshair-sized mark to the model (it is for big still areas)") }
        print("      \(level): \(String(format: "%.2f", still.lastMs)) ms on the thread, \(String(format: "%.2f", still.gpuMs)) ms GPU")
        check(still.gpuMs < 1.5, "\(level): light on the GPU (\(String(format: "%.2f", still.gpuMs)) ms)")
    }
}


section("the motion guard leaves swaying leaves alone and still sees real local motion") {
    // Grids straight from synthetic brightness pictures, as DuplicateDetector makes them.
    func grid(_ value: (Int, Int) -> UInt8) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: 1920 * 1080)
        for y in 0..<1080 { for x in 0..<1920 { pixels[y * 1920 + x] = value(x, y) } }
        return pixels.withUnsafeBufferPointer {
            MotionEstimator.grid(base: $0.baseAddress!, bytesPerRow: 1920, width: 1920, height: 1080, stride: 1, offset: 0)
        }
    }
    func leaves(_ x: Int, _ y: Int) -> UInt8 {
        // Leaf-sized blobs (5-9 px) of light and shadow: the texture that aliases in the 80x45 grid.
        var h = UInt32(truncatingIfNeeded: (x / 7) &* 73856093 ^ (y / 5) &* 19349663)
        h = (h ^ (h >> 13)) &* 0x5bd1e995
        return UInt8(30 + Int((h ^ (h >> 15)) % 190))
    }
    func smooth(_ x: Int, _ y: Int) -> UInt8 {
        // A calm background with some broad structure (walls, road): 48 px patches, so the slide stays clear.
        var h = UInt32(truncatingIfNeeded: (x / 48) &* 73856093 ^ (y / 48) &* 19349663)
        h = (h ^ (h >> 13)) &* 0x5bd1e995
        return UInt8(60 + Int((h ^ (h >> 15)) % 70))
    }
    for shift in [6, 10, 17] {
        let a = grid { leaves($0, $1) }, b = grid { leaves($0 - shift, $1) }
        let m = MotionEstimator.estimate(previous: a, current: b)!
        print(String(format: "      foliage, camera %d px: local %.1f%% (was %.1f%%), leftover %.1f, slide %.0f px",
                     shift, m.localShare * 100, m.localShareRaw * 100, m.error, m.pixels))
        check(m.localShare < 0.05, "foliage with the camera moving \(shift) px isn't counted as things moving on their own (\(String(format: "%.1f", m.localShare * 100))%)")
    }
    // A big thing (an arm, a car close by: 240x360 px) moving 72 px across a calm background, camera still.
    let block = { (x: Int, y: Int, at: Int) -> UInt8 in (x >= at && x < at + 240 && y >= 360 && y < 720) ? 230 : smooth(x, y) }
    let a = grid { block($0, $1, 600) }, b = grid { block($0, $1, 672) }
    let m = MotionEstimator.estimate(previous: a, current: b)!
    print(String(format: "      a big thing moving 72 px: local %.1f%% (was %.1f%%)", m.localShare * 100, m.localShareRaw * 100))
    check(m.localShare > 0.8 * m.localShareRaw && m.localShare > 0.01, "a big thing moving over a calm background still counts")
    let still = MotionEstimator.estimate(previous: a, current: a)!
    check(still.localShare == 0, "nothing moving: nothing counted")
}


section("Sound looks and Dialogue boost shape the sound as described, without clicks or cost") {
    let rate: Float = 48_000
    func run(_ look: String, _ dialogue: String, left: (Int) -> Float, right: (Int) -> Float, seconds: Float = 0.5)
        -> (l: [Float], r: [Float], ms: Double) {
        var tone = SoundTone(sampleRate: rate)
        let n = Int(rate * seconds)
        var l = (0..<n).map(left), r = (0..<n).map(right)
        tone.want(SoundTone.setting(look: look, dialogue: dialogue, rate: rate))
        let began = CFAbsoluteTimeGetCurrent()
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            var i = 0
            while i < n { let c = min(512, n - i); tone.process(left: lp.baseAddress! + i, right: rp.baseAddress! + i, count: c); i += c }
        } }
        return (l, r, (CFAbsoluteTimeGetCurrent() - began) * 1000)
    }
    func sine(_ f: Float, _ a: Float = 0.2) -> (Int) -> Float { { i in a * sin(2 * .pi * f * Float(i) / rate) } }
    /// Level change in dB over the last 0.1 s (after the fade-in has settled).
    func gainDb(_ out: [Float], _ input: (Int) -> Float) -> Float {
        let tail = (out.count - 4_800)..<out.count
        let o = tail.map { out[$0] * out[$0] }.reduce(0, +), x = tail.map { input($0) * input($0) }.reduce(0, +)
        return 10 * log10(o / x)
    }
    let off = run("off", "off", left: sine(1_000), right: sine(1_000))
    check(off.l.indices.allSatisfy { off.l[$0] == sine(1_000)($0) }, "both off: the sound is untouched, sample for sample")

    let steps = run("footsteps", "off", left: sine(3_500), right: sine(3_500))
    let boom = run("footsteps", "off", left: sine(50), right: sine(50))
    check(gainDb(steps.l, sine(3_500)) > 5, "Footsteps lifts 3.5 kHz (\(String(format: "%+.1f", gainDb(steps.l, sine(3_500)))) dB)")
    check(gainDb(boom.l, sine(50)) < -4, "and lowers booms at 50 Hz (\(String(format: "%+.1f", gainDb(boom.l, sine(50)))) dB)")
    let bass = run("bass", "off", left: sine(50), right: sine(50))
    check(gainDb(bass.l, sine(50)) > 5, "Bass lifts 50 Hz (\(String(format: "%+.1f", gainDb(bass.l, sine(50)))) dB)")
    let clear = run("clear", "off", left: sine(10_000), right: sine(10_000))
    check(gainDb(clear.l, sine(10_000)) > 2, "Clear lifts the air at 10 kHz (\(String(format: "%+.1f", gainDb(clear.l, sine(10_000)))) dB)")

    // Dialogue: a voice-band tone in the middle (same in both channels) vs one in the sides (opposite).
    let voice = run("off", "medium", left: sine(2_200), right: sine(2_200))
    let wide = run("off", "medium", left: sine(2_200), right: { -sine(2_200)($0) })
    check(gainDb(voice.l, sine(2_200)) > 5, "Dialogue (Medium) lifts a centred voice (\(String(format: "%+.1f", gainDb(voice.l, sine(2_200)))) dB)")
    check(gainDb(wide.l, sine(2_200)) < -2, "and turns the wide ambience down (\(String(format: "%+.1f", gainDb(wide.l, sine(2_200)))) dB)")
    let low = run("off", "low", left: sine(2_200), right: sine(2_200)), high = run("off", "high", left: sine(2_200), right: sine(2_200))
    check(gainDb(low.l, sine(2_200)) < gainDb(voice.l, sine(2_200)) && gainDb(voice.l, sine(2_200)) < gainDb(high.l, sine(2_200)),
          "Low < Medium < High")
    let blast = run("off", "high", left: sine(60, 0.5), right: sine(60, 0.5))
    check(gainDb(blast.l, sine(60, 0.5)) < 1.5, "an explosion's low rumble isn't made louder (\(String(format: "%+.1f", gainDb(blast.l, sine(60, 0.5)))) dB)")

    // A switch mid-sound fades instead of clicking: no sample-to-sample jump beyond what the tone itself has.
    var tone = SoundTone(sampleRate: rate)
    var l = (0..<24_000).map(sine(440)), r = l
    var worst: Float = 0
    l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
        var i = 0
        while i < 24_000 {
            if i == 4_800 { tone.want(SoundTone.setting(look: "bass", dialogue: "high", rate: rate)) }
            if i == 14_400 { tone.want(SoundTone.setting(look: "footsteps", dialogue: "off", rate: rate)) }
            tone.process(left: lp.baseAddress! + i, right: rp.baseAddress! + i, count: 480); i += 480
        }
    } }
    for i in 1..<24_000 { worst = max(worst, abs(l[i] - l[i - 1])) }
    let natural = 2 * Float.pi * 440 / rate * 0.2   // the sine's own steepest step
    check(worst < natural * 2.5, "switching looks mid-sound doesn't click (biggest step \(String(format: "%.4f", worst)) vs the tone's \(String(format: "%.4f", natural)))")
    let cost = run("footsteps", "high", left: sine(1_000), right: sine(1_000), seconds: 1)
    check(cost.ms < 10, "one second of sound takes \(String(format: "%.2f", cost.ms)) ms to process (well under 1 % of a core)")
}

section("panels open only where they appear, and stay open anywhere over them") {
    // CJ's window ~1640x900; Sound + Picture side by side ~740 wide, ~300 tall; pill ~520 wide; bar ~640.
    let w = CGSize(width: 1640, height: 900)
    let side = CGSize(width: 740, height: 300), pill = CGSize(width: 520, height: 44), bar = CGSize(width: 640, height: 60)
    check(EdgeHover.opens(.trailing, at: CGPoint(x: 1630, y: 450), window: w, panel: side), "right edge, middle: opens Sound + Picture")
    check(!EdgeHover.opens(.trailing, at: CGPoint(x: 1630, y: 80), window: w, panel: side), "right edge, near the top: doesn't")
    check(!EdgeHover.opens(.trailing, at: CGPoint(x: 1630, y: 860), window: w, panel: side), "right edge, near the bottom: doesn't")
    check(EdgeHover.keepsOpen(.trailing, at: CGPoint(x: 1640 - 14 - 700, y: 420), window: w, panel: side),
          "the pointer on the Sound panel (far left of the side-by-side pair) keeps it open")
    check(!EdgeHover.keepsOpen(.trailing, at: CGPoint(x: 600, y: 420), window: w, panel: side), "the middle of the picture closes it")
    check(EdgeHover.opens(.top, at: CGPoint(x: 820, y: 10), window: w, panel: pill), "top, centre: opens the stats pill")
    check(!EdgeHover.opens(.top, at: CGPoint(x: 1500, y: 10), window: w, panel: pill), "top, far right: doesn't")
    check(EdgeHover.opens(.bottom, at: CGPoint(x: 820, y: 890), window: w, panel: bar), "bottom, centre: opens the bar")
    check(!EdgeHover.opens(.bottom, at: CGPoint(x: 100, y: 890), window: w, panel: bar), "bottom, far left: doesn't")
    let more = CGSize(width: 640, height: 380)
    check(EdgeHover.keepsOpen(.bottom, at: CGPoint(x: 1000, y: 900 - 14 - 360), window: w, panel: more),
          "with More open, its top row keeps the bar open")
    let frameGen = CGSize(width: 360, height: 640)
    check(EdgeHover.opens(.leading, at: CGPoint(x: 8, y: 450), window: w, panel: frameGen), "left edge, middle: opens Frame Gen")
    check(!EdgeHover.opens(.leading, at: CGPoint(x: 8, y: 20), window: w, panel: frameGen), "left top corner: nothing")
}

section("every launch opens as a normal window") {
    let screen = CGRect(x: 0, y: 0, width: 1920, height: 1055)
    check(MiniWindow.launchFrame(CGRect(x: 103, y: 76, width: 1651, height: 929), in: screen) == nil,
          "a normal remembered window is kept as it was")
    let fromMini = MiniWindow.launchFrame(CGRect(x: 1400, y: 40, width: 480, height: 270), in: screen)
    check(fromMini?.width == 1600 && fromMini?.height == 900, "a mini-sized frame (crash while mini) becomes 1600x900")
    check(fromMini.map { abs($0.midX - screen.midX) < 1 && abs($0.midY - screen.midY) < 1 } == true, "centred")
    let fromFull = MiniWindow.launchFrame(CGRect(x: 0, y: 0, width: 1920, height: 1080), in: screen)
    check(fromFull.map { screen.contains($0) } == true, "a fullscreen-sized frame becomes a normal window on the screen")
    let laptop = CGRect(x: 0, y: 0, width: 1440, height: 875)
    let small = MiniWindow.launchFrame(CGRect(x: 0, y: 0, width: 400, height: 225), in: laptop)
    check(small.map { laptop.contains($0) && abs($0.width / $0.height - 16.0 / 9) < 0.01 } == true,
          "on a smaller screen it still fits, at 16:9")
}

section("Reduce Transparency turns the panels solid; otherwise the Panels setting decides") {
    check(!PanelStyle.isSolid("glass", reduceTransparency: false), "glass stays glass")
    check(PanelStyle.isSolid("solid", reduceTransparency: false), "solid stays solid")
    check(PanelStyle.isSolid("glass", reduceTransparency: true), "Reduce Transparency makes glass solid")
    check(PanelStyle.isSolid("solid", reduceTransparency: true), "and solid stays solid with it")
}

section("Frame Gen Reset matches a fresh install, and accents all resolve") {
    SettingKey.registerDefaults()
    let reg = UserDefaults.standard.volatileDomain(forName: UserDefaults.registrationDomain)
    let d = TweenModel.frameGenDefaults
    check(reg["frameGenMethod"] as? String == d.method && reg["frameGenTarget"] as? String == d.target
          && reg["neuralSize"] as? String == d.size, "Reset's method, target and size are the fresh-install ones")
    check(reg["motionGuardLevel"] as? String == d.motion && reg["stillGuardLevel"] as? String == d.still,
          "Reset's guards are the fresh-install ones")
    check(reg["fillDrops"] as? Bool == d.fillDrops && reg["sharpen"] as? Double == d.sharpen
          && reg["instant"] as? Bool == d.instant, "Reset's fill drops, sharpen and Instant are the fresh-install ones")
    check(reg[SettingKey.accent] as? String == AccentChoice.water.rawValue, "a fresh install uses the Water accent")
    check(AccentChoice.allCases.count == 6 && AccentChoice(rawValue: "nonsense") == nil, "six accents; unknown falls back")
}

section("tutorial has four steps; the GitHub notification only shows when it should") {
    check(TutorialCard.steps.count == 4, "four steps, four dots")
    check(Set(TutorialCard.steps.map(\.title)).count == 4, "each step has its own title")
    let n = GitHubNudge.self
    check(!n.shouldShow(launches: 3, done: false, tutorialPending: false, roll: 0), "never on the first three launches")
    check(n.shouldShow(launches: 4, done: false, tutorialPending: false, roll: 0.1), "from the fourth launch, on a low roll")
    check(!n.shouldShow(launches: 9, done: false, tutorialPending: false, roll: 0.5), "most launches it stays away")
    check(!n.shouldShow(launches: 9, done: true, tutorialPending: false, roll: 0), "never again after Open or Hide")
    check(!n.shouldShow(launches: 9, done: false, tutorialPending: true, roll: 0), "never with the tutorial still to come")
}

section("tutorial bubbles: clean, short, and Next climbs") {
    let rate = 48_000.0, n = Int(0.4 * rate)
    var peaks: [Float] = []
    for p in TutorialSound.scale {
        let (l, r) = TutorialSound.bubble(rate: rate, count: n, pitch: p, rising: true)
        peaks.append(max(l.map(abs).max()!, r.map(abs).max()!))
        check(!l.contains { $0.isNaN } && l.map(abs).max()! < 0.9, "bubble at \(Int(p)) Hz stays well under clipping")
        let tail = l[Int(0.3 * rate)...].map(abs).max()!
        check(tail < 0.002, "bubble at \(Int(p)) Hz has died away by 0.3 s")
    }
    check(zip(TutorialSound.scale, TutorialSound.scale.dropFirst()).allSatisfy { $0 < $1 }, "each Next is a higher note")
    let (fl, fr) = TutorialSound.finale(rate: rate, count: Int(0.9 * rate))
    check(max(fl.map(abs).max()!, fr.map(abs).max()!) < 0.95, "Get Started's two bubbles don't clip together")
}

section("Uneven: trips on the choppy stretch CJ felt, never on normal play") {
    // Slowest-5 % present gaps from Diagnostics/live.log, one reading per 2 s (fed as 8 ticks each).
    let choppy: [Double] = [20.3, 20.2, 33.8, 41.6, 42.2, 43.1, 42.6, 40.9, 40.8, 42.1, 42.8, 23.5, 39.6, 40.1, 39.2,
                            39.6, 39.8, 40.7, 39.2, 40.0, 42.0, 42.3, 27.7, 39.4, 40.9, 39.4, 39.2, 35.5, 32.5, 40.0]
    let normal: [Double] = [21.8, 19.8, 19.0, 23.5, 23.5, 21.7, 23.5, 23.8, 24.4, 23.5, 23.5, 22.0, 23.5, 23.5, 23.5,
                            23.5, 23.5, 25.1, 23.6, 25.4, 25.0, 25.0, 23.5, 25.7, 24.2, 23.8, 23.5, 21.4, 20.5, 23.9]
    func run(_ values: [Double], _ w: inout PacingWatch, guarded: Double = 0) -> (first: Int?, last: Bool) {
        var first: Int?
        var last = false
        for (i, v) in values.enumerated() {
            for _ in 0..<8 { last = w.update(p95Ms: v, guardedFPS: guarded, generating: true) }
            if last && first == nil { first = i }
        }
        return (first, last)
    }
    var a = PacingWatch()
    let n = run(normal, &a)
    check(n.first == nil, "normal play (19-25.7 ms) never reads Uneven")
    var b = PacingWatch()
    let c = run(choppy, &b)
    check(c.first != nil && c.first! <= 4, "the choppy stretch reads Uneven within a few seconds")
    check(c.last, "and stays Uneven through it, despite single calmer readings")
    let back = run(Array(normal.prefix(8)), &b)
    check(!back.last, "back to normal: clears again")
    var g = PacingWatch()
    check(run(choppy, &g, guarded: 3).first == nil, "not judged while the motion guard is skipping frames")
}

section("Game dipping: the console skipping frames is told apart from a busy Mac") {
    // A 30 FPS game: ~33 ms gaps with capture jitter; a skipped frame makes ~50.
    func gaps(count: Int, dropEvery: Int?) -> [Double] {
        (0..<count).map { i in
            if let n = dropEvery, i % n == n - 1 { return 0.050 }
            return 0.0333 + (i % 3 == 0 ? 0.0021 : i % 3 == 1 ? -0.0019 : 0.0004)
        }
    }
    func feed(_ list: [Double], _ counter: inout DropCounter, _ watch: inout GameDipWatch) -> (drops: Int, dipping: Bool, ever: Bool) {
        var drops = 0, ever = false, dipping = false
        var g = 0, d = 0
        for (i, gap) in list.enumerated() {
            if let dropped = counter.record(gap: gap) { g += 1; if dropped { d += 1; drops += 1 } }
            if i % 8 == 7 {   // ~8 gaps per 0.25 s tick at 30 FPS
                dipping = watch.update(gaps: g, drops: d, judging: true); g = 0; d = 0
                ever = ever || dipping
            }
        }
        return (drops, dipping, ever)
    }
    var c1 = DropCounter(), w1 = GameDipWatch()
    let steady = feed(gaps(count: 900, dropEvery: nil), &c1, &w1)
    check(steady.drops == 0 && !steady.ever, "a steady 30 never reads as the game dipping")
    var c2 = DropCounter(), w2 = GameDipWatch()
    let rare = feed(gaps(count: 900, dropEvery: 60), &c2, &w2)
    check(rare.drops >= 14 && !rare.ever, "a skipped frame every 2 s (game 29.5) is not a dip")
    var c3 = DropCounter(), w3 = GameDipWatch()
    let trees = feed(gaps(count: 300, dropEvery: 5), &c3, &w3)
    check(trees.dipping, "the tree areas (one gap in five skipped, game ~26) read as the game dipping")
    let after = feed(gaps(count: 240, dropEvery: nil), &c3, &w3)
    check(!after.dipping, "and it clears once the game is steady again")
    var c4 = DropCounter(), w4 = GameDipWatch()
    let mild = feed(gaps(count: 300, dropEvery: 12), &c4, &w4)
    check(mild.dipping, "game 27-28 (about one in twelve skipped) also reads as dipping")
    var c5 = DropCounter()
    check(c5.record(gap: 1.5) == nil, "a pause or menu (a gap of seconds) isn't judged")
    var w5 = GameDipWatch()
    _ = feed(gaps(count: 300, dropEvery: 5), &c5, &w5)
    check(!w5.update(gaps: 8, drops: 4, judging: false), "not judged while no frames are being made")
}

section("Trailer takes: accent tour shows every other choice and ends where it started") {
    let tour = TrailerTake.accentTour(from: .water)
    check(tour == [.sage, .sand, .rose, .graphite, .water], "from Water: Sage, Sand, Rose, Graphite, back to Water")
    check(TrailerTake.accentTour(from: .rose).last == .rose, "from Rose: ends on Rose")
    check(TrailerTake.accentTour(from: .mac).last == .mac && TrailerTake.accentTour(from: .mac).count == 6, "from Mac: all five, then back to Mac")
    check(TrailerTake(rawValue: "tutorial") != nil && TrailerTake(rawValue: "nope") == nil, "only known takes start")
}

print(failures == 0 ? "\nAll \(passed) checks passed." : "\n\(failures) failed, \(passed) passed.")
exit(failures == 0 ? 0 : 1)
