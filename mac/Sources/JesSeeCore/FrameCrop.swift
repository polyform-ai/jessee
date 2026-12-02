import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct FrameCrop: Codable, Sendable {
  public var x: Double
  public var y: Double
  public var width: Double
  public var height: Double

  /// Return the actual pixel-aligned region so annotations can be mapped onto the copy.
  public func writeCopy(from source: URL, to destination: URL) throws -> FrameCrop {
    guard [x, y, width, height].allSatisfy(\.isFinite),
      x >= 0, y >= 0, width > 0, height > 0, x + width <= 1.000001, y + height <= 1.000001,
      let file = CGImageSourceCreateWithURL(source as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(file, 0, nil)
    else { throw JesSeeError.invalidResponse("Choose a region inside the screenshot.") }
    let w = Double(image.width), h = Double(image.height)
    let pixels = CGRect(x: x * w, y: y * h, width: width * w, height: height * h)
      .integral.intersection(CGRect(x: 0, y: 0, width: w, height: h))
    let data = NSMutableData()
    guard let cropped = image.cropping(to: pixels),
      let output = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
    else { throw JesSeeError.invalidResponse("The screenshot could not be cropped.") }
    CGImageDestinationAddImage(output, cropped, nil)
    guard CGImageDestinationFinalize(output) else {
      throw JesSeeError.invalidResponse("The cropped image could not be encoded.")
    }
    try (data as Data).write(to: destination, options: .atomic)
    return FrameCrop(x: pixels.minX / w, y: pixels.minY / h, width: pixels.width / w, height: pixels.height / h)
  }
}
