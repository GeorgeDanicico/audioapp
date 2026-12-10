import Accelerate
@preconcurrency import AVFoundation
import CoreMedia
import Foundation

/// Joins cached paragraph CAF files into one AAC `.m4a` with metadata and cover art.
///
/// Recipe (proven in `Spikes/SpeechSpike`): stream the parts through an `AVAudioFile` AAC writer, then add the
/// iTunes tags with a passthrough export (no re-encode), then replace the destination atomically.
public struct AudioEncoder: ChapterAssembling {
    /// Frames read, converted and written at a time.
    static let chunkFrames: AVAudioFrameCount = 16_384

    public init() {}

    public func assemble(parts: [AssemblyPart], metadata: ChapterAudioMetadata, settings: RenderSettings,
                         to destination: URL) async throws -> AssembledChapter {
        let fm = FileManager.default
        let folder = destination.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw RenderError.encodingFailed("cannot create \(folder.path): \(error.localizedDescription)")
        }
        let token = UUID().uuidString
        let rawURL = folder.appendingPathComponent(".\(token)-raw.m4a")
        let taggedURL = folder.appendingPathComponent(".\(token)-tagged.m4a")
        defer {
            try? fm.removeItem(at: rawURL)
            try? fm.removeItem(at: taggedURL)
        }

        let result: AssembledChapter
        do {
            result = try Self.writeAudio(parts: parts, settings: settings, to: rawURL)
        } catch let error as RenderError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw RenderError.encodingFailed("writing audio: \(error.localizedDescription)")
        }
        try Task.checkCancellation()

        do {
            try await Self.addTags(from: rawURL, to: taggedURL, metadata: metadata)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw RenderError.encodingFailed("writing tags: \(error.localizedDescription)")
        }
        try Task.checkCancellation()

        do {
            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(destination, withItemAt: taggedURL)
            } else {
                try fm.moveItem(at: taggedURL, to: destination)
            }
        } catch {
            throw RenderError.encodingFailed("moving into place: \(error.localizedDescription)")
        }
        return result
    }

    // MARK: Bit rate

    /// Bit-rate ranges Apple's AAC encoder accepts for mono audio at `sampleRate`, as it reports them.
    /// Empty when it cannot be asked. Mono at 24 kHz and below tops out at 64 kbps; 44.1 kHz goes to 256 kbps.
    public static func bitRateRanges(sampleRate: Double) -> [ClosedRange<Int>] {
        var input = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 4,
            mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
        var output = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 0, mBytesPerPacket: 0,
            mFramesPerPacket: 1024, mBytesPerFrame: 0, mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0)
        var converter: AudioConverterRef?
        guard sampleRate > 0, AudioConverterNew(&input, &output, &converter) == noErr, let converter else { return [] }
        defer { AudioConverterDispose(converter) }
        var size: UInt32 = 0
        guard AudioConverterGetPropertyInfo(converter, kAudioConverterApplicableEncodeBitRates, &size, nil) == noErr,
              size > 0 else { return [] }
        var values = [AudioValueRange](repeating: AudioValueRange(), count: Int(size) / MemoryLayout<AudioValueRange>.size)
        guard AudioConverterGetProperty(converter, kAudioConverterApplicableEncodeBitRates, &size, &values) == noErr
        else { return [] }
        return values.compactMap { v in
            let low = Int(v.mMinimum), high = Int(v.mMaximum)
            return low <= high ? low...high : nil
        }
    }

    /// `requested`, or the nearest bit rate the encoder accepts at `sampleRate` (the requested one when the
    /// encoder cannot be asked).
    public static func supportedBitRate(_ requested: Int, sampleRate: Double) -> Int {
        let ranges = bitRateRanges(sampleRate: sampleRate)
        guard !ranges.isEmpty else { return requested }
        let candidates = ranges.map { min(max(requested, $0.lowerBound), $0.upperBound) }
        return candidates.min { abs($0 - requested) < abs($1 - requested) } ?? requested
    }

    // MARK: Audio

    private static func writeAudio(parts: [AssemblyPart], settings: RenderSettings,
                                   to url: URL) throws -> AssembledChapter {
        let rate = settings.sampleRate
        guard rate > 0, let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate,
                                                   channels: 1, interleaved: false) else {
            throw RenderError.encodingFailed("invalid sample rate \(rate)")
        }
        let aac: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: supportedBitRate(settings.bitRate, sampleRate: rate),
        ]
        let out = try AVAudioFile(forWriting: url, settings: aac, commonFormat: .pcmFormatFloat32,
                                  interleaved: false)
        var framesWritten: Int64 = 0
        var starts: [Double] = []
        var gain = settings.normalizeLoudness
            ? try loudnessGain(parts: parts, target: settings.targetLoudness, ceiling: settings.peakCeiling) : 1

        func write(_ buffer: AVAudioPCMBuffer) throws {
            guard buffer.frameLength > 0 else { return }
            if gain != 1, let p = buffer.floatChannelData?[0] {
                vDSP_vsmul(p, 1, &gain, p, 1, vDSP_Length(buffer.frameLength))
            }
            try out.write(from: buffer)
            framesWritten += Int64(buffer.frameLength)
        }

        for part in parts {
            try Task.checkCancellation()
            let silenceFrames = Int64((max(0, part.silenceBefore) * rate).rounded())
            try writeSilence(frames: silenceFrames, format: format, write: write)
            starts.append(Double(framesWritten) / rate)

            let input: AVAudioFile
            do {
                input = try AVAudioFile(forReading: part.fileURL, commonFormat: .pcmFormatFloat32,
                                        interleaved: false)
            } catch {
                throw RenderError.encodingFailed(
                    "cannot read \(part.fileURL.lastPathComponent): \(error.localizedDescription)")
            }
            try copy(input, to: format, write: write)
        }
        try writeSilence(frames: Int64((max(0, settings.tailSilence) * rate).rounded()), format: format, write: write)
        out.close()
        return AssembledChapter(duration: Double(framesWritten) / rate, partStartSeconds: starts)
    }

    // MARK: Loudness

    /// Blocks quieter than this (dBFS) are pauses and are left out of the level measurement.
    static let gateLevel = -50.0
    /// Normalization never changes the level by more than this, in dB.
    static let maxGainChange = 12.0

    /// Linear gain that brings the parts' gated RMS to `target` dBFS without lifting the highest peak above
    /// `ceiling` dBFS. 1 when there is no sound to measure.
    static func loudnessGain(parts: [AssemblyPart], target: Double, ceiling: Double) throws -> Float {
        var gatedSquares = 0.0
        var gatedFrames = 0
        var peak: Float = 0
        for part in parts {
            try Task.checkCancellation()
            let input: AVAudioFile
            do {
                input = try AVAudioFile(forReading: part.fileURL, commonFormat: .pcmFormatFloat32, interleaved: false)
            } catch {
                throw RenderError.encodingFailed(
                    "cannot read \(part.fileURL.lastPathComponent): \(error.localizedDescription)")
            }
            let block = AVAudioFrameCount(max(1, (input.processingFormat.sampleRate * 0.05).rounded()))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: block) else {
                throw RenderError.encodingFailed("out of memory")
            }
            let gate = Float(pow(10, gateLevel / 10))  // mean square of a block at the gate level
            while input.framePosition < input.length {
                try input.read(into: buffer, frameCount: block)
                let n = vDSP_Length(buffer.frameLength)
                guard n > 0, let p = buffer.floatChannelData?[0] else { break }
                var meanSquare: Float = 0
                vDSP_measqv(p, 1, &meanSquare, n)
                var blockPeak: Float = 0
                vDSP_maxmgv(p, 1, &blockPeak, n)
                peak = max(peak, blockPeak)
                if meanSquare > gate {
                    gatedSquares += Double(meanSquare) * Double(n)
                    gatedFrames += Int(n)
                }
            }
        }
        guard gatedFrames > 0, peak > 0 else { return 1 }
        let level = 10 * log10(gatedSquares / Double(gatedFrames))
        let peakLevel = 20 * log10(Double(peak))
        let change = min(target - level, ceiling - peakLevel)
        return Float(pow(10, min(max(change, -maxGainChange), maxGainChange) / 20))
    }

    private static func writeSilence(frames: Int64, format: AVAudioFormat,
                                     write: (AVAudioPCMBuffer) throws -> Void) throws {
        var remaining = frames
        while remaining > 0 {
            let n = AVAudioFrameCount(min(remaining, Int64(chunkFrames)))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n) else {
                throw RenderError.encodingFailed("out of memory for silence")
            }
            buffer.frameLength = n
            if let p = buffer.floatChannelData?[0] { p.update(repeating: 0, count: Int(n)) }
            try write(buffer)
            remaining -= Int64(n)
        }
    }

    /// Streams `input` into `write` in chunks, converting to `format` when the file's format differs.
    private static func copy(_ input: AVAudioFile, to format: AVAudioFormat,
                             write: (AVAudioPCMBuffer) throws -> Void) throws {
        let src = input.processingFormat
        let converter: AVAudioConverter? = (src == format) ? nil : AVAudioConverter(from: src, to: format)
        if src != format && converter == nil {
            throw RenderError.encodingFailed("cannot convert \(src) to \(format)")
        }
        guard let inBuffer = AVAudioPCMBuffer(pcmFormat: src, frameCapacity: chunkFrames) else {
            throw RenderError.encodingFailed("out of memory")
        }
        let ratio = format.sampleRate / src.sampleRate
        let outCapacity = AVAudioFrameCount(Double(chunkFrames) * max(ratio, 1)) + 4096
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: outCapacity) else {
            throw RenderError.encodingFailed("out of memory")
        }

        while true {
            try Task.checkCancellation()
            let remaining = input.length - input.framePosition
            if remaining > 0 {
                try input.read(into: inBuffer, frameCount: AVAudioFrameCount(min(Int64(chunkFrames), remaining)))
            } else {
                inBuffer.frameLength = 0
            }
            let atEnd = inBuffer.frameLength == 0
            guard let converter else {
                if atEnd { return }
                try write(inBuffer)
                continue
            }
            // Feed this chunk (or end-of-stream) and drain everything the converter produces for it.
            final class Feed: @unchecked Sendable { var provided = false }
            let feed = Feed()
            while true {
                outBuffer.frameLength = 0
                var error: NSError?
                let status = converter.convert(to: outBuffer, error: &error) { _, status in
                    if atEnd { status.pointee = .endOfStream; return nil }
                    if feed.provided { status.pointee = .noDataNow; return nil }
                    feed.provided = true
                    status.pointee = .haveData
                    return inBuffer
                }
                if status == .error {
                    throw RenderError.encodingFailed("conversion failed: \(error?.localizedDescription ?? "unknown")")
                }
                try write(outBuffer)
                if status != .haveData { break }
            }
            if atEnd { return }
        }
    }

    // MARK: Tags

    private static func addTags(from src: URL, to dst: URL, metadata: ChapterAudioMetadata) async throws {
        let asset = AVURLAsset(url: src)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw RenderError.encodingFailed("no passthrough export session")
        }
        export.metadata = metadataItems(for: metadata)
        try await export.export(to: dst, as: .m4a)
    }

    static func metadataItems(for metadata: ChapterAudioMetadata) -> [AVMetadataItem] {
        func text(_ id: AVMetadataIdentifier, _ value: String) -> AVMutableMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = id
            item.value = value as NSString
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            item.extendedLanguageTag = "und"
            return item
        }
        var items = [
            text(.iTunesMetadataSongName, metadata.title),
            text(.iTunesMetadataAlbum, metadata.bookTitle),
        ]
        if let author = metadata.author, !author.isEmpty {
            items.append(text(.iTunesMetadataArtist, author))
            items.append(text(.iTunesMetadataAlbumArtist, author))
        }
        if let track = trackNumberItem(number: metadata.trackNumber, count: metadata.trackCount) {
            items.append(track)
        }
        if let cover = metadata.coverImage, let type = imageDataType(cover) {
            let item = AVMutableMetadataItem()
            item.identifier = .iTunesMetadataCoverArt
            item.value = cover as NSData
            item.dataType = type
            items.append(item)
        }
        return items
    }

    /// `trkn` atom payload: 2 reserved bytes, track (16 bit), total (16 bit), 2 reserved bytes.
    static func trackNumberItem(number: Int, count: Int) -> AVMutableMetadataItem? {
        guard number > 0, number <= Int(UInt16.max) else { return nil }
        let total = min(max(count, 0), Int(UInt16.max))
        let bytes: [UInt8] = [0, 0, UInt8(number >> 8), UInt8(number & 0xFF),
                              UInt8(total >> 8), UInt8(total & 0xFF), 0, 0]
        let item = AVMutableMetadataItem()
        item.identifier = .iTunesMetadataTrackNumber
        item.value = Data(bytes) as NSData
        item.dataType = kCMMetadataBaseDataType_RawData as String
        return item
    }

    /// PNG or JPEG by magic bytes; nil for anything else (the cover is then left out).
    static func imageDataType(_ data: Data) -> String? {
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return kCMMetadataBaseDataType_PNG as String }
        if data.starts(with: [0xFF, 0xD8, 0xFF]) { return kCMMetadataBaseDataType_JPEG as String }
        return nil
    }
}
