// Writes an MP4 from raw frames, using the video encoder that's built into macOS.
// Usage: swift write_mp4.swift out.mp4 width height fps < pixels
// The pixels are 4 bytes each: blue, green, red, unused.
import AVFoundation

let args = CommandLine.arguments
let file = URL(fileURLWithPath: args[1])
let width = Int(args[2])!, height = Int(args[3])!, fps = Int32(args[4])!

try? FileManager.default.removeItem(at: file)
let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.h264,
    AVVideoWidthKey: width,
    AVVideoHeightKey: height,
    AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 12_000_000],
])
let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    kCVPixelBufferWidthKey as String: width,
    kCVPixelBufferHeightKey as String: height,
])
writer.add(input)
writer.startWriting()
writer.startSession(atSourceTime: .zero)

// Frame number n is shown at n / fps seconds
var n: Int64 = 0
let row = width * 4
while true {
    let data = FileHandle.standardInput.readData(ofLength: row * height)
    if data.count < row * height { break }
    while !input.isReadyForMoreMediaData { usleep(500) }

    var buffer: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, frames.pixelBufferPool!, &buffer)
    CVPixelBufferLockBaseAddress(buffer!, [])
    let pixels = CVPixelBufferGetBaseAddress(buffer!)!, stride = CVPixelBufferGetBytesPerRow(buffer!)
    data.withUnsafeBytes { source in
        for y in 0..<height { memcpy(pixels + y * stride, source.baseAddress! + y * row, row) }
    }
    CVPixelBufferUnlockBaseAddress(buffer!, [])
    frames.append(buffer!, withPresentationTime: CMTime(value: n, timescale: fps))
    n += 1
}

input.markAsFinished()
writer.endSession(atSourceTime: CMTime(value: n, timescale: fps))
let finished = DispatchSemaphore(value: 0)
writer.finishWriting { finished.signal() }
finished.wait()
if writer.status != .completed {
    print("Couldn't write \(file.path): \(writer.error?.localizedDescription ?? "unknown error")")
    exit(1)
}
