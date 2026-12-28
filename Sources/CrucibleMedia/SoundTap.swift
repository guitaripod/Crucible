import AVFoundation
import CrucibleCore
import Foundation
import MediaToolbox
import MidgarCore
import os

/// A player's own volume, written as it changes and read on the audio thread, which never waits for it: while it is being
/// written the thread goes on with what it read last.
final class PlayerVolume: Sendable {
    private let kept = OSAllocatedUnfairLock<Float>(initialState: 1)

    func set(_ level: Float) { kept.withLock { $0 = level } }

    var levelIfFree: Float? { kept.withLockIfAvailable { $0 } }
}

/// Puts a `SoundLifter` into a player item's sound. The system makes the lifter's life: `prepare` before the first sound, with
/// the format it chose, `process` on its audio thread for every buffer, `unprepare` and `finalize` when it is done.
final class SoundTap {
    private let key: String
    private let target: LoudnessTarget
    private let volume: PlayerVolume
    private var lifter: SoundLifter?
    private var pointers: UnsafeMutablePointer<UnsafeMutablePointer<Float>>?
    private var channels = 0
    private var isInterleaved = false

    private init(key: String, target: LoudnessTarget, volume: PlayerVolume) {
        self.key = key
        self.target = target
        self.volume = volume
    }

    /// The sound of an item with `plan` applied. From iOS and tvOS 27 the mix of whatever plays is tapped, which reaches a
    /// stream as well as a file (parameters made without a track stand for the mix); before, only a file's own `tracks` can be, and a stream has none. Nil when the system makes
    /// no tap. The mix has `volume`, the player's own, in it already, and a track has not.
    static func mix(for plan: SoundLiftPlan, key: String, volume: PlayerVolume, tracks: [AVAssetTrack]) -> AVAudioMix? {
        let mix = AVMutableAudioMix()
        if #available(iOS 27.0, tvOS 27.0, *) {
            guard let tap = makeTap(plan, key: key, volume: volume, create: { callbacks, tap in
                MTAudioProcessingTapCreateWithPreferredFormat(kCFAllocatorDefault, callbacks, kMTAudioProcessingTapCreationFlag_PreEffects, format(channels: plan.channels), tap)
            }) else { return nil }
            let parameters = AVMutableAudioMixInputParameters()
            parameters.audioTapProcessor = tap
            mix.inputParameters = [parameters]
        } else {
            mix.inputParameters = tracks.compactMap { track in
                guard let tap = makeTap(plan, key: key, volume: PlayerVolume(), create: { callbacks, tap in
                    MTAudioProcessingTapCreate(kCFAllocatorDefault, callbacks, kMTAudioProcessingTapCreationFlag_PreEffects, tap)
                }) else { return nil }
                let parameters = AVMutableAudioMixInputParameters(track: track)
                parameters.audioTapProcessor = tap
                return parameters
            }
        }
        return mix.inputParameters.isEmpty ? nil : mix
    }

    private static func makeTap(
        _ plan: SoundLiftPlan,
        key: String,
        volume: PlayerVolume,
        create: (UnsafePointer<MTAudioProcessingTapCallbacks>, UnsafeMutablePointer<MTAudioProcessingTap?>) -> OSStatus
    ) -> MTAudioProcessingTap? {
        let owned = Unmanaged.passRetained(SoundTap(key: key, target: plan.target, volume: volume))
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: owned.toOpaque(),
            init: { _, info, storage in storage.pointee = info },
            finalize: { Unmanaged<SoundTap>.fromOpaque(MTAudioProcessingTapGetStorage($0)).release() },
            prepare: { tap, _, format in SoundTap.of(tap).prepare(format.pointee) },
            unprepare: { SoundTap.of($0).unprepare() },
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr else {
                    framesOut.pointee = 0
                    return
                }
                SoundTap.of(tap).process(buffers, frames: framesOut.pointee, restarts: flagsOut.pointee & kMTAudioProcessingTapFlag_StartOfStream != 0)
            }
        )
        var tap: MTAudioProcessingTap?
        let status = create(&callbacks, &tap)
        guard status == noErr, let tap else {
            MidgarLog.error("Boost Quiet Sound: no tap, status \(status)", category: .playback)
            return nil
        }
        return tap
    }

    private static func of(_ tap: MTAudioProcessingTap) -> SoundTap {
        Unmanaged<SoundTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    }

    private static func format(channels: Int) -> CMAudioFormatDescription? {
        var description = AudioStreamBasicDescription(
            mSampleRate: 48_000,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32,
            mReserved: 0
        )
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = switch channels {
        case 8: kAudioChannelLayoutTag_MPEG_7_1_C
        case 6: kAudioChannelLayoutTag_MPEG_5_1_A
        default: kAudioChannelLayoutTag_Stereo
        }
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault, asbd: &description, layoutSize: MemoryLayout<AudioChannelLayout>.size, layout: &layout,
            magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format
        )
        return format
    }

    private func prepare(_ format: AudioStreamBasicDescription) {
        channels = Int(format.mChannelsPerFrame)
        isInterleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        guard format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32,
              channels > 0, format.mSampleRate > 0 else {
            MidgarLog.error("Boost Quiet Sound: unreadable format flags=\(format.mFormatFlags) bits=\(format.mBitsPerChannel)", category: .playback)
            return
        }
        let learned = LoudnessMemory.shared.learned(for: key)
        pointers = .allocate(capacity: channels)
        lifter = SoundLifter(channels: channels, sampleRate: format.mSampleRate, target: target, learned: learned)
        MidgarLog.notice("Boost Quiet Sound: channels=\(channels) rate=\(Int(format.mSampleRate)) target=\(Int(target.level)) known=\(learned.map { "\(Int($0.level))" } ?? "no")", category: .playback)
    }

    private func unprepare() {
        if let learned = lifter?.learned {
            LoudnessMemory.shared.keep(learned, for: key)
            MidgarLog.notice("Boost Quiet Sound: title at \(Int(learned.level)) LUFS, lifted \(Int(learned.gain.rounded())) dB", category: .playback)
        }
        lifter = nil
        pointers?.deallocate()
        pointers = nil
    }

    /// Runs on the audio thread. A buffer that is not laid out as `prepare` was told passes through as it came.
    private func process(_ list: UnsafeMutablePointer<AudioBufferList>, frames: CMItemCount, restarts: Bool) {
        guard let lifter, let pointers, frames > 0 else { return }
        if restarts { lifter.restart() }
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        guard buffers.count == (isInterleaved ? 1 : channels) else { return }
        let stride = isInterleaved ? channels : 1
        for channel in 0..<channels {
            let buffer = buffers[isInterleaved ? 0 : channel]
            guard let data = buffer.mData, Int(buffer.mDataByteSize) >= frames * stride * MemoryLayout<Float>.size else { return }
            pointers[channel] = data.assumingMemoryBound(to: Float.self) + (isInterleaved ? channel : 0)
        }
        if let level = volume.levelIfFree { lifter.playerVolume = level }
        lifter.process(pointers, stride: stride, frames: frames)
    }
}
