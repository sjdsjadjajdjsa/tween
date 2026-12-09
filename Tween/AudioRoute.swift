import CoreAudio

/// Which device the Mac is actually playing through, e.g. "Mac mini Speakers" or a USB DAC.
///
/// Tween hands its audio to AVAudioEngine, which follows the Mac's default output device - the same
/// device every other app uses. Sound "coming out of the wrong place" is almost always the system's own
/// routing, so the Sound panel says the name instead of leaving it to guesswork.
enum AudioRoute {
    static func outputName() -> String {
        var deviceID = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID) == noErr,
              deviceID != 0
        else { return "" }

        // The property hands back a retained CFString; Unmanaged says so instead of writing into a Swift reference.
        var name: Unmanaged<CFString>?
        var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var nameAddress = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                                     mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(deviceID, &nameAddress, 0, nil, &nameSize, &name) == noErr
        else { return "" }
        return name?.takeRetainedValue() as String? ?? ""
    }
}
