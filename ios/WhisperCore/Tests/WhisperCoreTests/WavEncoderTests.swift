import XCTest
@testable import WhisperCore

@MainActor
final class WavEncoderTests: XCTestCase {
    func testHeaderIsTheCanonicalFortyFourByteRiffHeader() {
        let pcm: [Int16] = [0, 1, -1, 32_767, -32_768]
        let wav = WavEncoder.encode(pcm: pcm)
        let bytes = [UInt8](wav)

        XCTAssertEqual(bytes.count, 44 + pcm.count * 2)
        XCTAssertEqual(String(decoding: bytes[0..<4], as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: bytes[8..<12], as: UTF8.self), "WAVE")
        XCTAssertEqual(String(decoding: bytes[12..<16], as: UTF8.self), "fmt ")
        XCTAssertEqual(String(decoding: bytes[36..<40], as: UTF8.self), "data")

        // ChunkSize = 36 + dataSize, little endian.
        XCTAssertEqual(readUInt32(bytes, 4), UInt32(36 + pcm.count * 2))
        XCTAssertEqual(readUInt32(bytes, 16), 16)          // Subchunk1Size
        XCTAssertEqual(readUInt16(bytes, 20), 1)           // AudioFormat = PCM
        XCTAssertEqual(readUInt16(bytes, 22), 1)           // channels
        XCTAssertEqual(readUInt32(bytes, 24), 16_000)      // sampleRate
        XCTAssertEqual(readUInt32(bytes, 28), 32_000)      // byteRate
        XCTAssertEqual(readUInt16(bytes, 32), 2)           // blockAlign
        XCTAssertEqual(readUInt16(bytes, 34), 16)          // bitsPerSample
        XCTAssertEqual(readUInt32(bytes, 40), UInt32(pcm.count * 2))
    }

    func testSamplesAreLittleEndianTwosComplement() {
        let wav = WavEncoder.encode(pcm: [0x0102, -2])
        let bytes = [UInt8](wav)

        XCTAssertEqual(bytes[44], 0x02)
        XCTAssertEqual(bytes[45], 0x01)
        XCTAssertEqual(bytes[46], 0xFE)
        XCTAssertEqual(bytes[47], 0xFF)
    }

    func testSampleRateIsParameterisable() {
        let wav = WavEncoder.encode(pcm: [0], sampleRate: 8_000)
        XCTAssertEqual(readUInt32([UInt8](wav), 24), 8_000)
        XCTAssertEqual(readUInt32([UInt8](wav), 28), 16_000)
    }

    func testEmptyPcmStillProducesAValidHeader() {
        let wav = WavEncoder.encode(pcm: [])
        XCTAssertEqual(wav.count, 44)
        XCTAssertEqual(readUInt32([UInt8](wav), 40), 0)
    }

    private func readUInt32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16
            | UInt32(bytes[offset + 3]) << 24
    }

    private func readUInt16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }
}
