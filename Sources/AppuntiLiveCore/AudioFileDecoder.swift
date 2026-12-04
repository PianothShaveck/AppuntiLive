import AVFoundation
import Foundation

/// Decodes any AVFoundation-supported audio or video file directly into 16 kHz mono Float32 samples
/// in memory, without temporary files or external tools like FFmpeg.
public enum AudioFileDecoder {
    public static func decodeToMono16kFloat(url: URL) async throws -> [Float] {
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw AppuntiError.audioImportFailed("File is not readable: \(url.lastPathComponent)")
        }

        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let audioTrack = tracks.first else {
            throw AppuntiError.audioImportFailed("No audio track found in \(url.lastPathComponent).")
        }

        let reader = try AVAssetReader(asset: asset)
        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: outputSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw AppuntiError.audioImportFailed("Cannot decode \(url.lastPathComponent).")
        }
        reader.add(output)
        guard reader.startReading() else {
            throw AppuntiError.audioImportFailed(reader.error?.localizedDescription ?? "Failed to start audio decoding.")
        }

        var samples: [Float] = []
        samples.reserveCapacity(16_000 * 60)

        defer { if reader.status == .reading { reader.cancelReading() } }
        while reader.status == .reading {
            try Task.checkCancellation()
            try Task.checkCancellation()
            guard let sampleBuffer = output.copyNextSampleBuffer() else { break }
            guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
            let length = CMBlockBufferGetDataLength(blockBuffer)
            guard length > 0 else { continue }

            let floatCount = length / MemoryLayout<Float>.size
            guard floatCount > 0 else { continue }
            var chunk = [Float](repeating: 0, count: floatCount)
            let status = chunk.withUnsafeMutableBytes { dest -> OSStatus in
                guard let base = dest.baseAddress else { return kCMBlockBufferBadLengthParameterErr }
                return CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: floatCount * MemoryLayout<Float>.size, destination: base)
            }
            if status == kCMBlockBufferNoErr {
                samples.append(contentsOf: chunk)
            }
        }

        if reader.status == .failed {
            throw AppuntiError.audioImportFailed(reader.error?.localizedDescription ?? "Audio decoding failed.")
        }
        guard !samples.isEmpty else {
            throw AppuntiError.audioImportFailed("The audio file contains no usable samples.")
        }
        return samples
    }

    public static func pcm16LittleEndianToFloat(_ data: Data) -> [Float] {
        let count = data.count / 2
        guard count > 0 else { return [] }
        let scale: Float = 1.0 / 32_768.0
        var out = [Float](repeating: 0, count: count)
        data.withUnsafeBytes { raw in
            for i in 0..<count {
                let s = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))
                out[i] = Float(s) * scale
            }
        }
        return out
    }
}
