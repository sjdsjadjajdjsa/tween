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
    custom.contrast = 0.10                                          // back to Vivid's own value
    check(custom.lookPreset == "vivid", "values back on Vivid should read Vivid, read \(custom.lookPreset)")
    custom.sharpen = 0.9
    check(custom.lookPreset == "custom", "sharpen is part of the Look")
}

section("every remembered setting round-trips") {
    freshDefaults()
    let model = relaunch()
    model.volume = 0.42
    model.muted = true
    model.instant = false
    model.frameGenTarget = "90"
    model.motionGuardLevel = "strong"
    let again = relaunch()
    check(abs(again.volume - 0.42) < 0.0001, "volume")
    check(again.muted, "muted")
    check(!again.instant, "instant")
    check(again.frameGenTarget == "90", "target")
    check(again.motionGuardLevel == "strong", "motion guard")
}

section("fresh install defaults") {
    freshDefaults()
    UserDefaults.standard.removeObject(forKey: "frameGenMethod")
    SettingKey.registerDefaults()
    let d = UserDefaults.standard
    check(d.string(forKey: "frameGenMethod") == "neural", "Neural on by default")
    check(d.bool(forKey: "instant"), "Instant on by default")
    check(d.string(forKey: "motionGuardLevel") == "gentle", "Gentle guard by default")
    check(d.string(forKey: "lookPreset") == "neutral", "Neutral look by default")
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
    let a = nv12Frame { i, j in UInt8((i + j) % 200 + 16) }
    let b = nv12Frame { i, j in UInt8((i + j + 9) % 200 + 16) }
    _ = detector.isNewFrame(a)
    check(!detector.isNewFrame(a), "the same picture again is a repeat")
    check(detector.isNewFrame(b), "a different picture is new")
    check(!detector.isNewFrame(b), "and its repeat is a repeat")
}

// MARK: - Recording colour (needs the compiled shaders, passed by test.sh)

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

UserDefaults.standard.removePersistentDomain(forName: domain)
print(failures == 0 ? "\nAll \(passed) checks passed." : "\n\(failures) failed, \(passed) passed.")
exit(failures == 0 ? 0 : 1)
