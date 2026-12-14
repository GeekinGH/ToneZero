import AVFoundation
import AudioToolbox
import Foundation

/// What a tone file actually sounds like, measured from its decoded samples.
///
/// The old check compared the file byte-for-byte against a silence file this
/// app had generated earlier. That answers "is this the same file I wrote",
/// which is not the question someone asks when they press Check — a silence
/// produced by another tool, by an earlier install, or by this app after its
/// fingerprint cache was wiped is still silent but has different bytes, so the
/// check reported "the silence has not taken effect" on a device that was
/// silent.
///
/// This measures the waveform instead: peak and RMS in dBFS. Silence is silence
/// whoever encoded it, in whatever format, on whatever iOS release.
struct ToneLoudness: Equatable, Sendable {
    let peakDBFS: Double
    let rmsDBFS: Double
    let sampleRate: Double
    let duration: Double
    let frameCount: Int

    /// −60 dBFS is far below anything audible through a phone speaker and well
    /// above the quantisation floor a lossy codec leaves behind after encoding
    /// zeros, so it separates the two states without needing a tolerance band.
    static let silenceCeilingDBFS: Double = -60

    var isSilent: Bool { peakDBFS <= Self.silenceCeilingDBFS }

    /// `−∞ dB` for digital silence, `−12.3 dB` otherwise. Always signed, so a
    /// reader can compare two readings without guessing the sign.
    var peakLabel: String {
        guard peakDBFS.isFinite else { return "−∞ dB" }
        return String(format: "%.1f dB", peakDBFS)
    }

    var durationLabel: String {
        String(format: "%.2f s", duration)
    }
}

/// Decodes a tone file and measures it. Both paths are synchronous: the caller
/// already has the bytes, so nothing here touches the device or the network.
enum ToneLoudnessMeter {

    /// Returns `nil` when the bytes are not decodable audio. That is deliberately
    /// distinct from "silent" — a file that cannot be decoded proves nothing,
    /// and must never be reported as a quiet tone.
    static func measure(_ data: Data, pathExtension: String) -> ToneLoudness? {
        guard data.count > 32 else { return nil }

        let folder = FileManager.default.temporaryDirectory
            .appending(path: "tonezero-meter-\(UUID().uuidString)", directoryHint: .isDirectory)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else {
            return nil
        }
        defer { try? FileManager.default.removeItem(at: folder) }

        let ext = pathExtension.isEmpty ? "caf" : pathExtension
        let url = folder.appending(path: "probe.\(ext)")
        guard (try? data.write(to: url)) != nil else { return nil }

        // ExtAudioFile decodes CAF/AAC/Opus without building an asset graph, so
        // it is tried first. AVAssetReader covers whatever it refuses.
        return readWithExtAudioFile(url: url) ?? readWithAssetReader(url: url)
    }

    // MARK: - ExtAudioFile

    private static func readWithExtAudioFile(url: URL) -> ToneLoudness? {
        var fileRef: ExtAudioFileRef?
        guard ExtAudioFileOpenURL(url as CFURL, &fileRef) == noErr, let file = fileRef else {
            return nil
        }
        defer { ExtAudioFileDispose(file) }

        var source = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileDataFormat, &size, &source) == noErr,
              source.mSampleRate > 0 else {
            return nil
        }

        // Mono 16-bit integer PCM: enough resolution to see a −90 dB codec
        // floor, and half the arithmetic of float.
        var client = AudioStreamBasicDescription(
            mSampleRate: source.mSampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2,
            mFramesPerPacket: 1,
            mBytesPerFrame: 2,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        guard ExtAudioFileSetProperty(
            file,
            kExtAudioFileProperty_ClientDataFormat,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
            &client
        ) == noErr else {
            return nil
        }

        let chunk = 8192
        var buffer = [Int16](repeating: 0, count: chunk)
        var peak: Int32 = 0
        var sumSquares = 0.0
        var total = 0

        while true {
            var framesToRead = UInt32(chunk)
            let status: OSStatus = buffer.withUnsafeMutableBytes { raw -> OSStatus in
                var list = AudioBufferList(
                    mNumberBuffers: 1,
                    mBuffers: AudioBuffer(
                        mNumberChannels: 1,
                        mDataByteSize: UInt32(chunk * 2),
                        mData: raw.baseAddress
                    )
                )
                return ExtAudioFileRead(file, &framesToRead, &list)
            }
            guard status == noErr else { return nil }
            guard framesToRead > 0 else { break }

            for index in 0..<Int(framesToRead) {
                let sample = Int32(buffer[index])
                let magnitude = sample < 0 ? -sample : sample
                if magnitude > peak { peak = magnitude }
                let wide = Double(sample)
                sumSquares += wide * wide
            }
            total += Int(framesToRead)
        }

        guard total > 0 else { return nil }
        return build(
            peak: peak,
            sumSquares: sumSquares,
            count: total,
            sampleRate: source.mSampleRate,
            duration: Double(total) / source.mSampleRate,
            frames: total
        )
    }

    // MARK: - AVAssetReader

    /// Swift rejects a direct `as?` to a CoreFoundation type as "always
    /// succeeds"; routing the cast through a generic keeps it conditional and
    /// safe across both the macOS and iOS SDKs.
    private static func safeCast<T>(_ value: Any) -> T? {
        value as? T
    }

    private static func readWithAssetReader(url: URL) -> ToneLoudness? {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else {
            return nil
        }

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }

        var peak: Int32 = 0
        var sumSquares = 0.0
        var count = 0

        while let sample = output.copyNextSampleBuffer() {
            defer { CMSampleBufferInvalidate(sample) }
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }

            var length = 0
            var pointer: UnsafeMutablePointer<CChar>?
            guard CMBlockBufferGetDataPointer(
                block,
                atOffset: 0,
                lengthAtOffsetOut: nil,
                totalLengthOut: &length,
                dataPointerOut: &pointer
            ) == noErr, let base = pointer, length >= 2 else {
                continue
            }

            let samples = length / 2
            base.withMemoryRebound(to: Int16.self, capacity: samples) { table in
                for index in 0..<samples {
                    let value = Int32(table[index])
                    let magnitude = value < 0 ? -value : value
                    if magnitude > peak { peak = magnitude }
                    let wide = Double(value)
                    sumSquares += wide * wide
                }
            }
            count += samples
        }

        guard count > 0 else { return nil }

        var sampleRate = Double(track.naturalTimeScale)
        // A track's format descriptions are not guaranteed to be audio — a
        // video or caption track on the same asset would also land here. Keep
        // the timeline's time scale as the fallback rather than crash the
        // whole loudness measurement on an unexpected description.
        if let description = track.formatDescriptions.first,
           let format: CMFormatDescription = Self.safeCast(description),
           CMFormatDescriptionGetMediaType(format) == kCMMediaType_Audio,
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
           asbd.mSampleRate > 0 {
            sampleRate = asbd.mSampleRate
        }

        var seconds = CMTimeGetSeconds(asset.duration)
        if !seconds.isFinite || seconds <= 0 {
            seconds = sampleRate > 0 ? Double(count) / sampleRate : 0
        }

        return build(
            peak: peak,
            sumSquares: sumSquares,
            count: count,
            sampleRate: sampleRate,
            duration: seconds,
            frames: count
        )
    }

    // MARK: - Shared maths

    private static func build(
        peak: Int32,
        sumSquares: Double,
        count: Int,
        sampleRate: Double,
        duration: Double,
        frames: Int
    ) -> ToneLoudness {
        let fullScale = 32768.0
        let peakDB: Double = peak <= 0
            ? -Double.infinity
            : 20 * log10(Double(peak) / fullScale)
        let rmsDB: Double = sumSquares <= 0 || count == 0
            ? -Double.infinity
            : 20 * log10((sumSquares / Double(count)).squareRoot() / fullScale)

        return ToneLoudness(
            peakDBFS: peakDB,
            rmsDBFS: rmsDB,
            sampleRate: sampleRate,
            duration: duration.isFinite ? duration : 0,
            frameCount: frames
        )
    }
}
