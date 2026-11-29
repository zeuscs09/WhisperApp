import Foundation

/// Encodes mono PCM16 samples into RIFF/WAVE bytes with a canonical 44-byte
/// header, ready to upload as `audio.wav` (same layout as Android's `WavEncoder`).
public enum WavEncoder {
    public static let headerSize = 44

    public static func encode(pcm: [Int16], sampleRate: Int = 16_000) -> Data {
        let channels = 1
        let bitsPerSample = 16
        let dataSize = pcm.count * 2
        let blockAlign = channels * bitsPerSample / 8
        let byteRate = sampleRate * blockAlign

        var out = Data(capacity: headerSize + dataSize)
        out.append(ascii: "RIFF")
        out.appendLE(UInt32(36 + dataSize))
        out.append(ascii: "WAVE")

        out.append(ascii: "fmt ")
        out.appendLE(UInt32(16))                 // Subchunk1Size for PCM
        out.appendLE(UInt16(1))                  // AudioFormat = PCM
        out.appendLE(UInt16(channels))
        out.appendLE(UInt32(sampleRate))
        out.appendLE(UInt32(byteRate))
        out.appendLE(UInt16(blockAlign))
        out.appendLE(UInt16(bitsPerSample))

        out.append(ascii: "data")
        out.appendLE(UInt32(dataSize))
        for sample in pcm {
            out.appendLE(UInt16(bitPattern: sample))
        }
        return out
    }
}

private extension Data {
    mutating func append(ascii text: String) {
        for byte in text.utf8 {
            append(byte)
        }
    }

    /// Little-endian, the byte order the WAV spec requires.
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { raw in
            append(contentsOf: raw)
        }
    }
}
