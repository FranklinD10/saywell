import Foundation

/// The plainest sound file there is: one channel of 16-bit samples behind a short header.
public enum WaveFile {
    public static func data(samples: [Int16], sampleRate: Int) -> Data {
        var data = Data()
        func add(_ text: String) { data.append(contentsOf: text.utf8) }
        func add32(_ value: Int) { withUnsafeBytes(of: UInt32(value).littleEndian) { data.append(contentsOf: $0) } }
        func add16(_ value: Int) { withUnsafeBytes(of: UInt16(value).littleEndian) { data.append(contentsOf: $0) } }
        add("RIFF")
        add32(36 + samples.count * 2)
        add("WAVEfmt ")
        add32(16)
        add16(1)
        add16(1)
        add32(sampleRate)
        add32(sampleRate * 2)
        add16(2)
        add16(16)
        add("data")
        add32(samples.count * 2)
        samples.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}
