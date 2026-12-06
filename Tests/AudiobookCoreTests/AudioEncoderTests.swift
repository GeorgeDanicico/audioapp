import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import AudiobookCore

@Suite("AudioEncoder")
struct AudioEncoderTests {
    // MARK: Helpers

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("enc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Sine-wave CAF, 16-bit integer PCM mono.
    private func sineCAF(in folder: URL, name: String, seconds: Double, rate: Double = 22050,
                         frequency: Double = 440) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32,
                                   interleaved: false)
        let frames = AVAudioFrameCount(seconds * rate)
        let format = file.processingFormat
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let p = try #require(buffer.floatChannelData?[0])
        for i in 0..<Int(frames) { p[i] = Float(0.3 * sin(2 * .pi * frequency * Double(i) / rate)) }
        try file.write(from: buffer)
        if #available(macOS 15.0, *) { file.close() }
        return url
    }

    private func image(_ type: UTType) throws -> Data {
        let ctx = try #require(CGContext(data: nil, width: 40, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.setFillColor(red: 0.8, green: 0.3, blue: 0.2, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 60))
        let cg = try #require(ctx.makeImage())
        let data = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cg, nil)
        #expect(CGImageDestinationFinalize(dest))
        return data as Data
    }

    private func metadata(cover: Data? = nil) -> ChapterAudioMetadata {
        ChapterAudioMetadata(title: "Chapter One", bookTitle: "The Book", author: "Jane Author",
                             trackNumber: 3, trackCount: 12, coverImage: cover)
    }

    private func contents(_ folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    // MARK: Tests

    @Test func durationAndPartStartsMatchInputs() async throws {
        let dir = try makeFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let a = try sineCAF(in: dir, name: "a.caf", seconds: 1.5)
        let b = try sineCAF(in: dir, name: "b.caf", seconds: 2.0, frequency: 660)
        let c = try sineCAF(in: dir, name: "c.caf", seconds: 0.75)
        let parts = [AssemblyPart(fileURL: a, silenceBefore: 0), AssemblyPart(fileURL: b, silenceBefore: 0.8),
                     AssemblyPart(fileURL: c, silenceBefore: 0.4)]
        let out = dir.appendingPathComponent("out/book/01 - One.m4a")  // folders do not exist yet
        let started = Date()
        let result = try await AudioEncoder().assemble(parts: parts, metadata: metadata(),
                                                       settings: RenderSettings(), to: out)
        let elapsed = Date().timeIntervalSince(started)
        print("encoded \(result.duration) s of audio in \(elapsed) s")

        #expect(abs(result.duration - 5.45) < 0.01)
        #expect(result.partStartSeconds.count == 3)
        #expect(abs(result.partStartSeconds[0] - 0) < 0.001)
        #expect(abs(result.partStartSeconds[1] - 2.3) < 0.001)
        #expect(abs(result.partStartSeconds[2] - 4.7) < 0.001)

        let asset = AVURLAsset(url: out)
        let duration = try await asset.load(.duration).seconds
        #expect(abs(duration - 5.45) < 0.1)
        let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let desc = try #require(try await track.load(.formatDescriptions).first)
        let asbd = try #require(CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee)
        #expect(asbd.mFormatID == kAudioFormatMPEG4AAC)
        #expect(asbd.mChannelsPerFrame == 1)
        #expect(asbd.mSampleRate == 22050)
        #expect(try contents(out.deletingLastPathComponent()) == ["01 - One.m4a"])
    }

    @Test func tagsAndPNGCoverReadBack() async throws {
        let dir = try makeFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let a = try sineCAF(in: dir, name: "a.caf", seconds: 1)
        let png = try image(.png)
        let out = dir.appendingPathComponent("t.m4a")
        _ = try await AudioEncoder().assemble(parts: [AssemblyPart(fileURL: a, silenceBefore: 0)],
                                              metadata: metadata(cover: png), settings: RenderSettings(), to: out)
        let items = try await AVURLAsset(url: out).load(.metadata)

        func item(_ id: AVMetadataIdentifier) -> AVMetadataItem? { items.first { $0.identifier == id } }
        func string(_ id: AVMetadataIdentifier) async throws -> String? {
            guard let i = item(id) else { return nil }
            return try await i.load(.stringValue)
        }
        #expect(try await string(.iTunesMetadataSongName) == "Chapter One")
        #expect(try await string(.iTunesMetadataAlbum) == "The Book")
        #expect(try await string(.iTunesMetadataArtist) == "Jane Author")
        #expect(try await string(.iTunesMetadataAlbumArtist) == "Jane Author")

        let track = try #require(item(.iTunesMetadataTrackNumber))
        let trackData = try #require(try await track.load(.dataValue))
        // trkn payload: 2 reserved, track, total, 2 reserved (big endian 16 bit).
        let bytes = [UInt8](trackData)
        #expect(bytes.count >= 6)
        if bytes.count >= 6 {
            #expect(Int(bytes[2]) << 8 | Int(bytes[3]) == 3)
            #expect(Int(bytes[4]) << 8 | Int(bytes[5]) == 12)
        }

        let cover = try #require(item(.iTunesMetadataCoverArt))
        #expect(try await cover.load(.dataValue) == png)
        #expect(cover.dataType == kCMMetadataBaseDataType_PNG as String)

        #expect(items.filter { $0.identifier == .iTunesMetadataSongName }.count == 1)
    }

    @Test func jpegCoverReadsBackAndMissingAuthorIsOmitted() async throws {
        let dir = try makeFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let a = try sineCAF(in: dir, name: "a.caf", seconds: 0.5)
        let jpeg = try image(.jpeg)
        var meta = metadata(cover: jpeg)
        meta.author = nil
        let out = dir.appendingPathComponent("j.m4a")
        _ = try await AudioEncoder().assemble(parts: [AssemblyPart(fileURL: a, silenceBefore: 0)],
                                              metadata: meta, settings: RenderSettings(), to: out)
        let items = try await AVURLAsset(url: out).load(.metadata)
        let cover = try #require(items.first { $0.identifier == .iTunesMetadataCoverArt })
        #expect(try await cover.load(.dataValue) == jpeg)
        #expect(cover.dataType == kCMMetadataBaseDataType_JPEG as String)
        #expect(items.first { $0.identifier == .iTunesMetadataArtist } == nil)
    }

    @Test func existingDestinationIsReplaced() async throws {
        let dir = try makeFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let a = try sineCAF(in: dir, name: "a.caf", seconds: 1)
        let out = dir.appendingPathComponent("existing.m4a")
        try Data("old".utf8).write(to: out)
        _ = try await AudioEncoder().assemble(parts: [AssemblyPart(fileURL: a, silenceBefore: 0)],
                                              metadata: metadata(), settings: RenderSettings(), to: out)
        let duration = try await AVURLAsset(url: out).load(.duration).seconds
        #expect(abs(duration - 1) < 0.1)
        #expect(try contents(dir) == ["a.caf", "existing.m4a"])
    }

    @Test func failureLeavesNoTempFilesAndKeepsOldDestination() async throws {
        let dir = try makeFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let a = try sineCAF(in: dir, name: "a.caf", seconds: 1)
        let out = dir.appendingPathComponent("keep.m4a")
        try Data("old".utf8).write(to: out)
        let parts = [AssemblyPart(fileURL: a, silenceBefore: 0),
                     AssemblyPart(fileURL: dir.appendingPathComponent("missing.caf"), silenceBefore: 0.4)]
        await #expect {
            _ = try await AudioEncoder().assemble(parts: parts, metadata: metadata(), settings: RenderSettings(),
                                                  to: out)
        } throws: { error in
            if case RenderError.encodingFailed(let message) = error { return message.contains("missing.caf") }
            return false
        }
        #expect(try contents(dir) == ["a.caf", "keep.m4a"])
        #expect(try Data(contentsOf: out) == Data("old".utf8))
    }

    @Test func sixteenKilohertzPartIsResampled() async throws {
        let dir = try makeFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let a = try sineCAF(in: dir, name: "a.caf", seconds: 1, rate: 22050)
        let b = try sineCAF(in: dir, name: "b.caf", seconds: 2, rate: 16000)
        let parts = [AssemblyPart(fileURL: a, silenceBefore: 0), AssemblyPart(fileURL: b, silenceBefore: 0.5)]
        let out = dir.appendingPathComponent("r.m4a")
        let result = try await AudioEncoder().assemble(parts: parts, metadata: metadata(),
                                                       settings: RenderSettings(), to: out)
        #expect(abs(result.duration - 3.5) < 0.05)
        #expect(abs(result.partStartSeconds[1] - 1.5) < 0.001)
        let duration = try await AVURLAsset(url: out).load(.duration).seconds
        #expect(abs(duration - 3.5) < 0.1)
    }

    @Test func longInputStreamsInChunks() async throws {
        let dir = try makeFolder(); defer { try? FileManager.default.removeItem(at: dir) }
        let a = try sineCAF(in: dir, name: "long.caf", seconds: 600)
        let out = dir.appendingPathComponent("long.m4a")
        let started = Date()
        let result = try await AudioEncoder().assemble(parts: [AssemblyPart(fileURL: a, silenceBefore: 0)],
                                                       metadata: metadata(), settings: RenderSettings(), to: out)
        print("encoded 600 s of audio in \(Date().timeIntervalSince(started)) s")
        #expect(abs(result.duration - 600) < 0.01)
    }
}
