import Foundation
import AudioToolbox
import AVFoundation
import CryptoKit

// MARK: - Errors

enum SilenceGenerationError: LocalizedError {
    case unreadableOriginal(String)
    case unsupportedFormat(String)
    case probeFailed(String)
    case generationFailed(String)
    case zeroDuration(String)
    /// Both attempts failed. The attached details are written into the user
    /// message and the log so a new tone format can be reported with evidence.
    case cannotMatchSpec(original: String, sameFormat: String, fallback: String)

    var errorDescription: String? {
        switch self {
        case .unreadableOriginal(let n): return "Cannot read original tone: \(n)"
        case .unsupportedFormat(let f): return "Unsupported tone format: \(f)"
        case .probeFailed(let m): return "Tone probe failed: \(m)"
        case .generationFailed(let m): return "Silence generation failed: \(m)"
        case .zeroDuration(let n): return "Zero duration in original tone: \(n)"
        case .cannotMatchSpec(let original, let sameFormat, let fallback):
            return String(
                format: String(localized: "Cannot generate silence with the same spec. Original: %1$@. Same-format attempt: %2$@. Same-spec fallback: %3$@."),
                original, sameFormat, fallback
            )
        }
    }
}

// MARK: - Spec

struct ToneSpec {
    var formatID: UInt32 = 0
    var sampleRate: Double = 0
    var channels: UInt32 = 1
    var framesPerPacket: UInt32 = 0
    var packetCount: Int = 0
    var duration: Double = 0
    var fileType: AudioFileTypeID = 0

    var formatName: String {
        let c = [
            UInt8((formatID >> 24) & 0xff), UInt8((formatID >> 16) & 0xff),
            UInt8((formatID >> 8) & 0xff), UInt8(formatID & 0xff)
        ]
        return String(bytes: c, encoding: .ascii) ?? "0x\(String(format: "%08x", formatID))"
    }

    /// Fields that decide whether silence built from one tone can stand in for
    /// another. Duration is deliberately excluded: encoder priming makes it
    /// vary by milliseconds between otherwise identical renders, and treating
    /// that as a format change would recreate the false alarm this comparison
    /// exists to remove. It is still measured and shown, just not gated on.
    static func differences(_ lhs: ToneSpec, _ rhs: ToneSpec) -> [String] {
        var out: [String] = []
        if lhs.formatID != rhs.formatID {
            out.append(String(format: String(localized: "format (%@ → %@)"), lhs.formatName, rhs.formatName))
        }
        if lhs.sampleRate != rhs.sampleRate {
            out.append(String(format: String(localized: "sample rate (%d → %d Hz)"), Int(lhs.sampleRate), Int(rhs.sampleRate)))
        }
        if lhs.channels != rhs.channels {
            out.append(String(format: String(localized: "channels (%d → %d)"), lhs.channels, rhs.channels))
        }
        if lhs.framesPerPacket != rhs.framesPerPacket {
            out.append(String(format: String(localized: "frames per packet (%d → %d)"), lhs.framesPerPacket, rhs.framesPerPacket))
        }
        return out
    }
}

// MARK: - Result

/// Which path produced the silence. Recorded in the log so a future format can
/// be diagnosed without guessing whether same-format encoding or the
/// compatible fallback was used.
enum SilenceStrategy: String {
    case sameFormat
    case compatibleFallback
}

struct SilenceGenerationResult {
    let data: Data
    let strategy: SilenceStrategy
    let generatedSpec: ToneSpec
}

// MARK: - Converter callback context

private final class SilenceContext {
    let channels: Int
    var pcm: [Int16]
    var offset = 0

    init(frames: Int, channels: Int) {
        self.channels = max(1, channels)
        pcm = [Int16](repeating: 0, count: frames * self.channels)
    }
}

private func silenceInputProc(
    _ converter: AudioConverterRef,
    _ ioNumberDataPackets: UnsafeMutablePointer<UInt32>,
    _ ioData: UnsafeMutablePointer<AudioBufferList>,
    _ outDataPacketDescription: UnsafeMutablePointer<UnsafeMutablePointer<AudioStreamPacketDescription>?>?,
    _ inUserData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let raw = inUserData else { return OSStatus(-1) }
    let ctx = Unmanaged<SilenceContext>.fromOpaque(raw).takeUnretainedValue()
    let availableFrames = ctx.pcm.count / ctx.channels
    let give = min(Int(ioNumberDataPackets.pointee), availableFrames - ctx.offset)
    ioData.pointee.mNumberBuffers = 1
    ioData.pointee.mBuffers.mNumberChannels = UInt32(ctx.channels)
    ioData.pointee.mBuffers.mDataByteSize = UInt32(give * ctx.channels * 2)
    ioData.pointee.mBuffers.mData = ctx.pcm.withUnsafeMutableBufferPointer { b in
        UnsafeMutableRawPointer(b.baseAddress!.advanced(by: ctx.offset * ctx.channels))
    }
    ioNumberDataPackets.pointee = UInt32(give)
    ctx.offset += give
    return noErr
}

// MARK: - Generator

enum SilenceGenerator {

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func normalizedExtension(_ pathExtension: String) -> String {
        pathExtension.isEmpty ? "caf" : pathExtension
    }

    private static func pcmASBD(rate: Double, channels: Int) -> AudioStreamBasicDescription {
        let ch = UInt32(max(1, channels))
        return AudioStreamBasicDescription(
            mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: ch * 2, mFramesPerPacket: 1, mBytesPerFrame: ch * 2,
            mChannelsPerFrame: ch, mBitsPerChannel: 16, mReserved: 0)
    }

    /// Same-spec fallback. The container stays the same; the codec may change.
    /// This is the path verified by ios-calltone-silence issue 2: an Opus CAF
    /// original accepted a PCM s16 CAF of equal rate/channels/duration.
    private static func fallbackASBD(for spec: ToneSpec) -> AudioStreamBasicDescription? {
        guard spec.sampleRate > 0 else { return nil }
        switch spec.fileType {
        case kAudioFileM4AType:
            return AudioStreamBasicDescription(
                mSampleRate: spec.sampleRate, mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 0,
                mBytesPerPacket: 0, mFramesPerPacket: 1024, mBytesPerFrame: 0,
                mChannelsPerFrame: spec.channels, mBitsPerChannel: 0, mReserved: 0)
        case kAudioFileCAFType, kAudioFileWAVEType:
            return pcmASBD(rate: spec.sampleRate, channels: Int(spec.channels))
        default:
            return nil
        }
    }

    /// Probe a tone file on disk.
    static func probe(url: URL) -> Result<ToneSpec, SilenceGenerationError> {
        var af: AudioFileID?
        let st = AudioFileOpenURL(url as CFURL, .readPermission, 0, &af)
        guard st == noErr, let file = af else {
            return .failure(.probeFailed("AudioFileOpenURL \(st)"))
        }
        defer { AudioFileClose(file) }
        var asbd = AudioStreamBasicDescription()
        var sz = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let pst = AudioFileGetProperty(file, kAudioFilePropertyDataFormat, &sz, &asbd)
        guard pst == noErr else { return .failure(.probeFailed("GetProperty(format) \(pst)")) }
        var packets: UInt64 = 0
        sz = UInt32(MemoryLayout<UInt64>.size)
        _ = AudioFileGetProperty(file, kAudioFilePropertyAudioDataPacketCount, &sz, &packets)
        var spec = ToneSpec()
        spec.formatID = asbd.mFormatID
        spec.sampleRate = asbd.mSampleRate
        spec.channels = asbd.mChannelsPerFrame
        spec.framesPerPacket = asbd.mFramesPerPacket
        spec.packetCount = Int(packets)
        spec.fileType = Self.fileType(for: url.pathExtension)
        if asbd.mSampleRate > 0 && asbd.mFramesPerPacket > 0 {
            spec.duration = Double(packets) * Double(asbd.mFramesPerPacket) / asbd.mSampleRate
        }
        let asset = AVURLAsset(url: url)
        if asset.duration.timescale > 0 {
            let d = CMTimeGetSeconds(asset.duration)
            if d.isFinite && d > 0 { spec.duration = d }
        }
        return .success(spec)
    }

    /// Reads the complete stream description. `ToneSpec` intentionally keeps
    /// only the fields needed for comparisons; LPCM silence must be recreated
    /// with the original ASBD (bit depth, flags, bytes per frame/packet), so
    /// the full value is required here.
    private static func readASBD(url: URL) -> Result<AudioStreamBasicDescription, SilenceGenerationError> {
        var af: AudioFileID?
        let st = AudioFileOpenURL(url as CFURL, .readPermission, 0, &af)
        guard st == noErr, let file = af else {
            return .failure(.probeFailed("AudioFileOpenURL \(st)"))
        }
        defer { AudioFileClose(file) }
        var asbd = AudioStreamBasicDescription()
        var sz = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let pst = AudioFileGetProperty(file, kAudioFilePropertyDataFormat, &sz, &asbd)
        guard pst == noErr else { return .failure(.probeFailed("GetProperty(format) \(pst)")) }
        return .success(asbd)
    }

    private static func fileType(for pathExtension: String) -> AudioFileTypeID {
        switch normalizedExtension(pathExtension).lowercased() {
        case "m4a", "m4b", "mp4", "aac": return kAudioFileM4AType
        case "wav", "wave": return kAudioFileWAVEType
        default: return kAudioFileCAFType
        }
    }

    private static func outputExtension(for fileType: AudioFileTypeID) -> String {
        switch fileType {
        case kAudioFileM4AType: return "m4a"
        case kAudioFileWAVEType: return "wav"
        default: return "caf"
        }
    }

    /// Creates an all-zero PCM file using the supplied ASBD verbatim. For LPCM
    /// there is no encoder to derive from, so the safest silence is a byte-for-
    /// byte same layout with every sample zeroed and the same packet count.
    private static func writeLPCMSilence(
        asbd: AudioStreamBasicDescription,
        packetCount: Int,
        fileType: AudioFileTypeID,
        to url: URL
    ) throws {
        guard asbd.mFramesPerPacket > 0,
              asbd.mBytesPerPacket > 0,
              asbd.mBytesPerFrame > 0 else {
            throw SilenceGenerationError.generationFailed("LPCM layout has zero frame or byte size")
        }
        let frames = packetCount > 0
            ? packetCount * Int(asbd.mFramesPerPacket)
            : 0
        guard frames > 0 else {
            throw SilenceGenerationError.zeroDuration("LPCM")
        }
        let interleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0
        let buffers = interleaved ? 1 : Int(asbd.mChannelsPerFrame)
        guard buffers > 0 else {
            throw SilenceGenerationError.generationFailed("LPCM has no channels")
        }
        let totalBytes = frames * Int(asbd.mBytesPerFrame) * buffers
        guard totalBytes > 0, totalBytes <= Int(UInt32.max) else {
            throw SilenceGenerationError.generationFailed("LPCM silence size out of range")
        }

        try? FileManager.default.removeItem(at: url)
        var format = asbd
        var af: AudioFileID?
        let createStatus = AudioFileCreateWithURL(
            url as CFURL, fileType, &format, .eraseFile, &af)
        guard createStatus == noErr, let file = af else {
            throw SilenceGenerationError.generationFailed("AudioFileCreate \(createStatus)")
        }
        defer { AudioFileClose(file) }

        let zeros = Data(repeating: 0, count: totalBytes)
        var offset = 0
        var remaining = UInt32(totalBytes)
        while remaining > 0 {
            var chunk = remaining
            let status = zeros.withUnsafeBytes { raw -> OSStatus in
                guard let base = raw.baseAddress else {
                    return OSStatus(-1)
                }
                return AudioFileWriteBytes(
                    file, false, Int64(offset), &chunk, base.advanced(by: offset))
            }
            guard status == noErr else {
                throw SilenceGenerationError.generationFailed("WriteBytes \(status)")
            }
            guard chunk > 0 else {
                throw SilenceGenerationError.generationFailed("WriteBytes made no progress")
            }
            offset += Int(chunk)
            remaining -= chunk
        }
    }

    /// Probe a tone held in memory. Used by the safety gate, which compares
    /// the current original with its backup without a second device read.
    static func probe(_ data: Data, pathExtension: String) -> Result<ToneSpec, SilenceGenerationError> {
        guard data.count > 32 else { return .failure(.probeFailed("tone too short")) }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("tonezero-probe-\(UUID().uuidString)", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else {
            return .failure(.probeFailed("cannot create temp folder"))
        }
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("tone.\(normalizedExtension(pathExtension))")
        guard (try? data.write(to: url)) != nil else {
            return .failure(.probeFailed("cannot write temp tone"))
        }
        return probe(url: url)
    }

    /// Write a silence file; returns packet count. All AudioFile/Converter handles closed on return.
    private static func writeSilenceFile(
        inputFrames: Int,
        outputASBD: inout AudioStreamBasicDescription,
        fileType: AudioFileTypeID,
        to url: URL
    ) -> Result<Int, SilenceGenerationError> {
        let channels = max(1, Int(outputASBD.mChannelsPerFrame))
        var pcm = pcmASBD(rate: outputASBD.mSampleRate, channels: channels)
        var conv: AudioConverterRef?
        let cst = AudioConverterNew(&pcm, &outputASBD, &conv)
        guard cst == noErr, let c = conv else {
            return .failure(.generationFailed("AudioConverterNew \(cst)"))
        }
        defer { AudioConverterDispose(c) }

        let ctx = SilenceContext(frames: inputFrames, channels: channels)
        let raw = Unmanaged.passUnretained(ctx).toOpaque()
        try? FileManager.default.removeItem(at: url)
        var actualFmt = AudioStreamBasicDescription()
        var fmtSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        if AudioConverterGetProperty(c, kAudioConverterCurrentOutputStreamDescription, &fmtSize, &actualFmt) == noErr {
            outputASBD = actualFmt
        }
        var af: AudioFileID?
        let fst = AudioFileCreateWithURL(url as CFURL, fileType, &outputASBD, .eraseFile, &af)
        guard fst == noErr, let file = af else {
            return .failure(.generationFailed("AudioFileCreate \(fst)"))
        }

        var cookieSize: UInt32 = 0
        if AudioConverterGetPropertyInfo(c, kAudioConverterCompressionMagicCookie, &cookieSize, nil) == noErr && cookieSize > 0 {
            var cookie = [UInt8](repeating: 0, count: Int(cookieSize))
            var cs = cookieSize
            if AudioConverterGetProperty(c, kAudioConverterCompressionMagicCookie, &cs, &cookie) == noErr {
                _ = AudioFileSetProperty(file, kAudioFilePropertyMagicCookieData, cs, &cookie)
            }
        }

        let maxP = 4096
        let descs = UnsafeMutableBufferPointer<AudioStreamPacketDescription>.allocate(capacity: maxP)
        let buf = UnsafeMutableRawPointer.allocate(byteCount: maxP * 16, alignment: 4)
        defer { descs.deallocate(); buf.deallocate() }

        var pos: Int64 = 0
        var total = 0
        var writeError: SilenceGenerationError?
        while ctx.offset < inputFrames {
            var np = UInt32(maxP)
            var abl = AudioBufferList(
                mNumberBuffers: 1,
                mBuffers: AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: UInt32(maxP * 16), mData: buf))
            let est = withUnsafeMutablePointer(to: &np) { n in
                withUnsafeMutablePointer(to: &abl) { a in
                    AudioConverterFillComplexBuffer(c, silenceInputProc, raw, n, a, descs.baseAddress)
                }
            }
            if est != noErr { writeError = .generationFailed("FillComplexBuffer \(est)"); break }
            if np == 0 { break }
            var used = 0
            for i in 0..<Int(np) {
                used = max(used, Int(descs[i].mStartOffset) + Int(descs[i].mDataByteSize))
            }
            let wst = AudioFileWritePackets(file, false, UInt32(used), descs.baseAddress, pos, &np, buf)
            if wst != noErr { writeError = .generationFailed("WritePackets \(wst)"); break }
            pos += Int64(np)
            total += Int(np)
        }
        AudioFileClose(file)
        if let e = writeError { return .failure(e) }
        return .success(total)
    }

    // MARK: - Attempts

    private static func specSummary(_ spec: ToneSpec) -> String {
        String(
            format: "%@, %.0f Hz, %d ch, %.3f s, %d packets",
            spec.formatName, spec.sampleRate, spec.channels, spec.duration, spec.packetCount
        )
    }

    private static func packetCount(for spec: ToneSpec, asbd: AudioStreamBasicDescription) -> Int {
        if spec.packetCount > 0 { return spec.packetCount }
        if spec.duration > 0, asbd.mFramesPerPacket > 0 {
            return Int((spec.duration * spec.sampleRate / Double(asbd.mFramesPerPacket)).rounded())
        }
        return 0
    }

    /// Packets the encoder will actually write for a requested length.
    /// Compressed encoders snap to their packet grid and emit at least two
    /// packets: one packet of input still produces a priming packet on top, so
    /// a 0.02 s request becomes 0.04 s on disk. LPCM writes exact frames.
    private static func targetPackets(
        for target: Double,
        formatID: AudioFormatID,
        sampleRate: Double,
        framesPerPacket: UInt32
    ) -> Int {
        let rate = max(sampleRate, 1)
        if formatID == kAudioFormatLinearPCM {
            return max(1, Int((target * rate).rounded()))
        }
        let fpp = max(Int(framesPerPacket), 1)
        return max(2, Int((target * rate / Double(fpp)).rounded()))
    }

    /// Frames to feed the encoder so the written file is `target` seconds long.
    /// Both Opus and AAC emit one priming packet beyond the packets derived
    /// from the input, so feeding P-1 packets yields exactly P output packets —
    /// the requested length, not requested + one packet. LPCM has no priming.
    private static func inputFrames(
        for target: Double,
        formatID: AudioFormatID,
        sampleRate: Double,
        framesPerPacket: UInt32
    ) -> Int {
        let packets = targetPackets(
            for: target, formatID: formatID,
            sampleRate: sampleRate, framesPerPacket: framesPerPacket)
        if formatID == kAudioFormatLinearPCM { return packets }
        return (packets - 1) * max(Int(framesPerPacket), 1)
    }

    /// The length the written file will have for a requested target, used as
    /// the verification baseline so half-packet rounding is not a false fail.
    private static func expectedDuration(
        for target: Double,
        formatID: AudioFormatID,
        sampleRate: Double,
        framesPerPacket: UInt32
    ) -> Double {
        let rate = max(sampleRate, 1)
        if formatID == kAudioFormatLinearPCM {
            return Double(targetPackets(
                for: target, formatID: formatID,
                sampleRate: sampleRate, framesPerPacket: framesPerPacket)) / rate
        }
        let fpp = max(Int(framesPerPacket), 1)
        return Double(targetPackets(
            for: target, formatID: formatID,
            sampleRate: sampleRate, framesPerPacket: framesPerPacket))
            * Double(fpp) / rate
    }

    /// Attempt 1: rebuild silence in the original format.
    private static func sameFormatSilence(
        originalURL: URL,
        spec: ToneSpec,
        targetSeconds: Double?,
        directory: URL,
        fileType: AudioFileTypeID
    ) throws -> Data {
        switch readASBD(url: originalURL) {
        case .failure(let error): throw error
        case .success(let asbd):
            let url = directory.appendingPathComponent(
                "same-format.\(outputExtension(for: fileType))")
            if spec.formatID == kAudioFormatLinearPCM {
                try writeLPCMSilence(
                    asbd: asbd,
                    packetCount: packetCount(for: spec, asbd: asbd),
                    fileType: fileType,
                    to: url
                )
            } else {
                var output = asbd
                if output.mSampleRate <= 0 { output.mSampleRate = spec.sampleRate }
                if output.mChannelsPerFrame == 0 { output.mChannelsPerFrame = spec.channels }
                let frames: Int
                if let target = targetSeconds {
                    frames = inputFrames(
                        for: target, formatID: output.mFormatID,
                        sampleRate: output.mSampleRate,
                        framesPerPacket: output.mFramesPerPacket)
                } else {
                    frames = Int((spec.duration * spec.sampleRate).rounded())
                }
                guard frames > 0 else { throw SilenceGenerationError.zeroDuration(spec.formatName) }
                switch writeSilenceFile(
                    inputFrames: frames, outputASBD: &output, fileType: fileType, to: url
                ) {
                case .failure(let error): throw error
                case .success: break
                }
            }
            guard let data = try? Data(contentsOf: url) else {
                throw SilenceGenerationError.generationFailed("read back same-format silence")
            }
            return data
        }
    }

    /// Attempt 2: keep container, rate, channels and duration; allow the codec
    /// to change when the original codec cannot be encoded by this device.
    private static func compatibleFallbackSilence(
        spec: ToneSpec,
        targetSeconds: Double?,
        directory: URL,
        fileType: AudioFileTypeID
    ) throws -> Data {
        guard let asbd = fallbackASBD(for: spec) else {
            throw SilenceGenerationError.unsupportedFormat(spec.formatName)
        }
        guard spec.duration > 0, spec.sampleRate > 0 else {
            throw SilenceGenerationError.zeroDuration(spec.formatName)
        }
        let url = directory.appendingPathComponent(
            "fallback.\(outputExtension(for: fileType))")
        if asbd.mFormatID == kAudioFormatLinearPCM {
            let frames: Int
            if let target = targetSeconds {
                frames = inputFrames(
                    for: target, formatID: asbd.mFormatID,
                    sampleRate: asbd.mSampleRate, framesPerPacket: asbd.mFramesPerPacket)
            } else {
                frames = Int((spec.duration * spec.sampleRate).rounded())
            }
            guard frames > 0 else { throw SilenceGenerationError.zeroDuration(spec.formatName) }
            try writeLPCMSilence(asbd: asbd, packetCount: frames, fileType: fileType, to: url)
        } else {
            var output = asbd
            let frames: Int
            if let target = targetSeconds {
                frames = inputFrames(
                    for: target, formatID: output.mFormatID,
                    sampleRate: output.mSampleRate,
                    framesPerPacket: output.mFramesPerPacket)
            } else {
                frames = Int((spec.duration * spec.sampleRate).rounded())
            }
            guard frames > 0 else { throw SilenceGenerationError.zeroDuration(spec.formatName) }
            switch writeSilenceFile(
                inputFrames: frames, outputASBD: &output, fileType: fileType, to: url
            ) {
            case .failure(let error): throw error
            case .success: break
            }
        }
        guard let data = try? Data(contentsOf: url) else {
            throw SilenceGenerationError.generationFailed("read back fallback silence")
        }
        return data
    }

    // MARK: - Verification

    private struct SilenceVerification {
        let ok: Bool
        let summary: String
    }

    private static func verify(
        _ data: Data,
        pathExtension: String,
        against original: ToneSpec,
        requireSameFormat: Bool,
        expectedDuration: Double? = nil
    ) -> SilenceVerification {
        guard case .success(let generated) = probe(data, pathExtension: pathExtension) else {
            let reason = probeFailureText(data, pathExtension: pathExtension)
            return SilenceVerification(ok: false, summary: "generated file could not be probed (\(reason))")
        }
        var issues: [String] = []
        if requireSameFormat, generated.formatID != original.formatID {
            issues.append("format \(original.formatName) → \(generated.formatName)")
        }
        if generated.sampleRate != original.sampleRate {
            issues.append(String(format: "rate %.0f → %.0f Hz", original.sampleRate, generated.sampleRate))
        }
        if generated.channels != original.channels {
            issues.append("channels \(original.channels) → \(generated.channels)")
        }
        // Lossy encoders add at most a couple of priming packets. LPCM is exact.
        // When a shorter silence was requested, compare against that target
        // instead of the original's length — otherwise every short file would
        // be rejected as "too short" and generation would fail.
        let packetSeconds = Double(original.framesPerPacket) / max(original.sampleRate, 1)
        let tolerance = min(0.5, max(0.05, packetSeconds * 3))
        let wanted = expectedDuration ?? original.duration
        if abs(generated.duration - wanted) > tolerance {
            issues.append(String(format: "duration %.3f → %.3f s", wanted, generated.duration))
        }
        guard let loudness = ToneLoudnessMeter.measure(data, pathExtension: pathExtension) else {
            issues.append("generated file could not be decoded")
            return SilenceVerification(ok: false, summary: issues.joined(separator: "; "))
        }
        if !loudness.isSilent {
            issues.append("generated peak \(loudness.peakLabel)")
        }
        if issues.isEmpty {
            return SilenceVerification(
                ok: true,
                summary: "\(generated.formatName), \(Int(generated.sampleRate)) Hz, \(generated.channels) ch, \(String(format: "%.3f", generated.duration)) s"
            )
        }
        return SilenceVerification(ok: false, summary: issues.joined(separator: "; "))
    }

    private static func probeFailureText(_ data: Data, pathExtension: String) -> String {
        switch probe(data, pathExtension: pathExtension) {
        case .failure(let error): return error.localizedDescription
        case .success: return "unknown"
        }
    }

    /// Removes the container padding AVFoundation reserves, then re-checks the
    /// result exactly like a fresh candidate. A compaction that cannot be
    /// verified is thrown away: the padded bytes play identically, so there is
    /// no reason to risk writing an edit this parser got wrong.
    private static func compacted(
        _ data: Data,
        pathExtension ext: String,
        against spec: ToneSpec,
        requireSameFormat: Bool,
        expectedDuration: Double?
    ) -> Data {
        guard let slim = SilenceCompactor.compact(data, pathExtension: ext) else { return data }
        let verdict = verify(
            slim, pathExtension: ext, against: spec,
            requireSameFormat: requireSameFormat, expectedDuration: expectedDuration)
        return verdict.ok ? slim : data
    }

    // MARK: - Public entry points

    /// Generate silence with a three-step policy:
    /// 1. same format as the original (preserving its ASBD where possible);
    /// 2. same container / rate / channels / duration with a format this device
    ///    can encode (the fallback verified by ios-calltone-silence issue 2);
    /// 3. otherwise throw with both failure reasons so the user can file an
    ///    issue. Nothing is returned in that case, so nothing can be written.
    ///
    /// `targetDuration` overrides only the length. Format, sample rate,
    /// channels and container still come from the original — those are what
    /// decide whether the device accepts the file. Pass nil (the default) to
    /// keep the original's length, which is the historical behaviour.
    static func generateSilenceDetailed(
        matching original: Data,
        pathExtension: String,
        targetDuration: Double? = nil
    ) throws -> SilenceGenerationResult {
        let ext = normalizedExtension(pathExtension)
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("tonezero-gen-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let originalURL = tmp.appendingPathComponent("original.\(ext)")
        try original.write(to: originalURL)
        guard FileManager.default.fileExists(atPath: originalURL.path) else {
            throw SilenceGenerationError.unreadableOriginal(ext)
        }

        let spec: ToneSpec
        switch probe(url: originalURL) {
        case .success(let value): spec = value
        case .failure(let error): throw error
        }
        guard spec.sampleRate > 0, spec.duration > 0 else {
            throw SilenceGenerationError.zeroDuration(spec.formatName)
        }
        let fileType = fileType(for: ext)
        let originalDescription = specSummary(spec)

        // Length is the only field the user may change. Build a generation
        // spec from the original with duration (and its packet count) replaced
        // so both attempts derive frame counts from the target. The real spec
        // is still passed to verify for format/rate/channel checks.
        var generationSpec = spec
        if let target = targetDuration, target > 0 {
            generationSpec.duration = target
            generationSpec.packetCount = 0
        }

        var sameFormatDetail: String
        do {
            let candidate = try sameFormatSilence(
                originalURL: originalURL, spec: generationSpec,
                targetSeconds: targetDuration, directory: tmp, fileType: fileType)
            let verdict = verify(
                candidate, pathExtension: ext, against: spec, requireSameFormat: true,
                expectedDuration: targetDuration)
            if verdict.ok {
                let output = compacted(
                    candidate, pathExtension: ext, against: spec,
                    requireSameFormat: true, expectedDuration: targetDuration)
                return SilenceGenerationResult(
                    data: output, strategy: .sameFormat,
                    generatedSpec: (try? probe(output, pathExtension: ext).get()) ?? generationSpec)
            }
            sameFormatDetail = verdict.summary
        } catch {
            sameFormatDetail = error.localizedDescription
        }

        var fallbackDetail: String
        do {
            let candidate = try compatibleFallbackSilence(
                spec: generationSpec, targetSeconds: targetDuration,
                directory: tmp, fileType: fileType)
            let verdict = verify(
                candidate, pathExtension: ext, against: spec, requireSameFormat: false,
                expectedDuration: targetDuration)
            if verdict.ok {
                let output = compacted(
                    candidate, pathExtension: ext, against: spec,
                    requireSameFormat: false, expectedDuration: targetDuration)
                return SilenceGenerationResult(
                    data: output, strategy: .compatibleFallback,
                    generatedSpec: (try? probe(output, pathExtension: ext).get()) ?? generationSpec)
            }
            fallbackDetail = verdict.summary
        } catch {
            fallbackDetail = error.localizedDescription
        }

        throw SilenceGenerationError.cannotMatchSpec(
            original: originalDescription,
            sameFormat: sameFormatDetail,
            fallback: fallbackDetail
        )
    }

    /// Compatibility wrapper: returns only the bytes. Callers that want the
    /// strategy for logging should use `generateSilenceDetailed`.
    @discardableResult
    static func generateSilence(
        matching original: Data,
        pathExtension: String,
        targetDuration: Double? = nil
    ) throws -> Data {
        try generateSilenceDetailed(
            matching: original, pathExtension: pathExtension, targetDuration: targetDuration).data
    }
}
