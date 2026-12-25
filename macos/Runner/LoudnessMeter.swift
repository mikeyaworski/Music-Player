import AVFoundation

/// Measures how loud a file is by decoding all of it: integrated loudness in
/// LUFS as defined by ITU-R BS.1770 / EBU R128, and the peak in dB. Also where
/// the first sound is and where the last one ends, in ms; the latter is 0 unless
/// at least a second of silence follows. Silence is what stays below -50 dB.
enum LoudnessMeter {
  /// Nil if the file is damaged or in an unsupported format.
  static func measure(_ path: String) -> [Double]? {
    guard let file = try? AVAudioFile(forReading: URL(fileURLWithPath: path)),
      let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 65536)
    else { return nil }
    let rate = file.processingFormat.sampleRate
    let channels = Int(file.processingFormat.channelCount)
    var meter = R128(rate: rate, channels: channels)
    while file.framePosition < file.length {
      guard (try? file.read(into: buffer)) != nil else { return nil }
      guard buffer.frameLength > 0, let data = buffer.floatChannelData else { break }
      meter.add(data, frames: Int(buffer.frameLength))
    }
    return meter.result()
  }
}

private struct R128 {
  /// One second-order filter with its own state per channel.
  struct Filter {
    let b0, b1, b2, a1, a2: Double
    var z1, z2: [Double]

    init(_ b0: Double, _ b1: Double, _ b2: Double, _ a1: Double, _ a2: Double, channels: Int) {
      (self.b0, self.b1, self.b2, self.a1, self.a2) = (b0, b1, b2, a1, a2)
      z1 = Array(repeating: 0, count: channels)
      z2 = z1
    }

    mutating func run(_ ch: Int, _ x: Double) -> Double {
      let y = b0 * x + z1[ch]
      z1[ch] = b1 * x - a1 * y + z2[ch]
      z2[ch] = b2 * x - a2 * y
      return y
    }
  }

  private var shelf: Filter  // The head's effect on high notes.
  private var highPass: Filter  // Hearing is less sensitive to deep bass.
  private let channels: Int

  /// Energy per 100 ms; four in a row make one 400 ms block.
  private var steps: [Double] = []
  private let stepFrames: Int
  private var frames = 0
  private var energy = 0.0
  private var peak = 0.0
  private let rate: Double
  private var count = 0  // Frames so far.
  private var firstSound = -1
  private var lastSound = -1

  init(rate: Double, channels: Int) {
    self.channels = channels
    self.rate = rate
    stepFrames = Int(rate / 10)
    var k = tan(Double.pi * 1681.974450955533 / rate)
    var q = 0.7071752369554196
    let vh = pow(10, 3.999843853973347 / 20)
    let vb = pow(vh, 0.4996667741545416)
    var a0 = 1 + k / q + k * k
    shelf = Filter(
      (vh + vb * k / q + k * k) / a0, 2 * (k * k - vh) / a0, (vh - vb * k / q + k * k) / a0,
      2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0, channels: channels)
    k = tan(Double.pi * 38.13547087602444 / rate)
    q = 0.5003270373238773
    a0 = 1 + k / q + k * k
    highPass = Filter(
      1, -2, 1, 2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0, channels: channels)
  }

  mutating func add(_ data: UnsafePointer<UnsafeMutablePointer<Float>>, frames count: Int) {
    for i in 0..<count {
      for ch in 0..<channels {
        let x = Double(data[ch][i])
        peak = max(peak, abs(x))
        if abs(x) > 0.00316 {
          if firstSound < 0 { firstSound = count }
          lastSound = count
        }
        let y = highPass.run(ch, shelf.run(ch, x))
        energy += y * y
      }
      count += 1
      frames += 1
      if frames == stepFrames {
        steps.append(energy / Double(stepFrames))
        frames = 0
        energy = 0
      }
    }
  }

  func result() -> [Double] {
    func lufs(_ e: Double) -> Double { e <= 0 ? -120 : -0.691 + 10 * log10(e) }
    func average(_ v: [Double]) -> Double { v.reduce(0, +) / Double(v.count) }
    let blocks = steps.indices.dropFirst(3).map { average(Array(steps[($0 - 3)...$0])) }
    // Silence, then passages far quieter than the rest, don't count.
    let audible = blocks.filter { lufs($0) > -70 }
    if audible.isEmpty { return [-70, -70, 0, 0] }
    let gate = lufs(average(audible)) - 10
    let level = lufs(average(audible.filter { lufs($0) > gate }))
    let end = Double(count - lastSound) > rate ? Double(lastSound) * 1000 / rate : 0
    return [
      level, peak > 0 ? 20 * log10(peak) : -70, Double(max(firstSound, 0)) * 1000 / rate, end,
    ]
  }
}
