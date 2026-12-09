import AppKit
import CoreGraphics

let repositoryRoot = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent()
  .deletingLastPathComponent()
let iconSetDirectory = repositoryRoot
  .appendingPathComponent("macos/Runner/Assets.xcassets/AppIcon.appiconset")
let documentationDirectory = repositoryRoot.appendingPathComponent("docs")

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
  CGColor(
    colorSpace: colorSpace,
    components: [
      CGFloat((hex >> 16) & 0xFF) / 255,
      CGFloat((hex >> 8) & 0xFF) / 255,
      CGFloat(hex & 0xFF) / 255,
      alpha,
    ])!
}

func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
  CGGradient(
    colorsSpace: colorSpace,
    colors: stops.map(\.1) as CFArray,
    locations: stops.map(\.0))!
}

func makeContext(width: Int, height: Int) -> CGContext {
  let context = CGContext(
    data: nil,
    width: width,
    height: height,
    bitsPerComponent: 8,
    bytesPerRow: width * 4,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  context.interpolationQuality = .high
  context.setShouldAntialias(true)
  context.translateBy(x: 0, y: CGFloat(height))
  context.scaleBy(x: 1, y: -1)
  return context
}

func squirclePath(in rect: CGRect, cornerRadius: CGFloat = 185) -> CGPath {
  let extent = cornerRadius * 1.528
  let exponent: CGFloat = 3.26
  let corners = [
    CGPoint(x: rect.maxX - extent, y: rect.minY + extent),
    CGPoint(x: rect.maxX - extent, y: rect.maxY - extent),
    CGPoint(x: rect.minX + extent, y: rect.maxY - extent),
    CGPoint(x: rect.minX + extent, y: rect.minY + extent),
  ]
  let path = CGMutablePath()
  let steps = 90
  for (index, center) in corners.enumerated() {
    for step in 0...steps {
      let angle = (CGFloat(index) - 1 + CGFloat(step) / CGFloat(steps)) * .pi / 2
      let cosine = cos(angle)
      let sine = sin(angle)
      let point = CGPoint(
        x: center.x + extent * copysign(pow(abs(cosine), 2 / exponent), cosine),
        y: center.y + extent * copysign(pow(abs(sine), 2 / exponent), sine))
      if index == 0 && step == 0 {
        path.move(to: point)
      } else {
        path.addLine(to: point)
      }
    }
  }
  path.closeSubpath()
  return path
}

func hash(_ x: Int, _ y: Int, _ seed: UInt32) -> CGFloat {
  var value = UInt32(truncatingIfNeeded: x) &* 0x9E37_79B1
  value ^= UInt32(truncatingIfNeeded: y) &* 0x85EB_CA77
  value ^= seed &* 0xC2B2_AE3D
  value ^= value >> 15
  value = value &* 0x2C1B_3C6D
  value ^= value >> 12
  value = value &* 0x297A_2D39
  value ^= value >> 15
  return CGFloat(value) / CGFloat(UInt32.max)
}

struct Layout {
  let iconRect = CGRect(x: 100, y: 100, width: 824, height: 824)
  let windowRect: CGRect
  let windowCornerRadius: CGFloat
  let sprockets: [CGRect]
  let dividerRect: CGRect
  let handleRadius: CGFloat
  let handleCenterY: CGFloat
  let grainAmount: CGFloat
  let showScratches: Bool

  static func sprocketRows(columns: [ClosedRange<CGFloat>], rows: [ClosedRange<CGFloat>]) -> [CGRect] {
    rows.flatMap { row in
      columns.map { column in
        CGRect(
          x: column.lowerBound, y: row.lowerBound,
          width: column.upperBound - column.lowerBound, height: row.upperBound - row.lowerBound)
      }
    }
  }

  init(pixelSize: Int) {
    switch pixelSize {
    case ...16:
      windowRect = CGRect(x: 128, y: 320, width: 768, height: 384)
      windowCornerRadius = 32
      sprockets = Layout.sprocketRows(
        columns: [192...320, 448...576, 704...832], rows: [192...256, 768...832])
      dividerRect = CGRect(x: 512, y: 320, width: 64, height: 384)
      handleRadius = 0
      grainAmount = 0
      showScratches = false
    case ...32:
      windowRect = CGRect(x: 160, y: 288, width: 704, height: 448)
      windowCornerRadius = 40
      sprockets = Layout.sprocketRows(
        columns: [192...320, 448...576, 704...832], rows: [160...224, 800...864])
      dividerRect = CGRect(x: 480, y: 256, width: 64, height: 512)
      handleRadius = 0
      grainAmount = 0
      showScratches = false
    default:
      windowRect = CGRect(x: 180, y: 290, width: 664, height: 444)
      windowCornerRadius = 30
      sprockets = Layout.sprocketRows(
        columns: (-2...2).map { 512 + CGFloat($0) * 132 - 30...512 + CGFloat($0) * 132 + 30 },
        rows: [173...217, 807...851])
      let dividerWidth: CGFloat = pixelSize <= 64 ? 22 : 12
      dividerRect = CGRect(x: 512 - dividerWidth / 2, y: 262, width: dividerWidth, height: 500)
      handleRadius = pixelSize <= 64 ? 60 : 46
      grainAmount = pixelSize >= 256 ? 0.075 : pixelSize >= 128 ? 0.04 : 0.015
      showScratches = pixelSize >= 128
    }
    handleCenterY = 612
  }
}

func drawScene(in context: CGContext, size: CGSize) {
  let width = size.width
  let height = size.height

  context.drawLinearGradient(
    gradient([
      (0, color(0x24506A)),
      (0.45, color(0x6F8A93)),
      (0.75, color(0xE6B577)),
      (1, color(0xF6D398)),
    ]),
    start: CGPoint(x: 0, y: 0),
    end: CGPoint(x: 0, y: height * 0.66),
    options: [.drawsAfterEndLocation])

  let sunCenter = CGPoint(x: width * 0.5, y: height * 0.47)
  let sunRadius = height * 0.17
  context.drawRadialGradient(
    gradient([(0, color(0xFFE6B0, 0.85)), (1, color(0xFFD08A, 0))]),
    startCenter: sunCenter, startRadius: sunRadius,
    endCenter: sunCenter, endRadius: sunRadius * 3.2,
    options: [])
  context.setFillColor(color(0xFFF1D2))
  context.fillEllipse(
    in: CGRect(
      x: sunCenter.x - sunRadius, y: sunCenter.y - sunRadius,
      width: sunRadius * 2, height: sunRadius * 2))

  let farHills = CGMutablePath()
  farHills.move(to: CGPoint(x: 0, y: height * 0.62))
  farHills.addCurve(
    to: CGPoint(x: width * 0.55, y: height * 0.6),
    control1: CGPoint(x: width * 0.2, y: height * 0.5),
    control2: CGPoint(x: width * 0.38, y: height * 0.52))
  farHills.addCurve(
    to: CGPoint(x: width, y: height * 0.56),
    control1: CGPoint(x: width * 0.72, y: height * 0.68),
    control2: CGPoint(x: width * 0.86, y: height * 0.5))
  farHills.addLine(to: CGPoint(x: width, y: height))
  farHills.addLine(to: CGPoint(x: 0, y: height))
  farHills.closeSubpath()
  context.addPath(farHills)
  context.setFillColor(color(0xA9622F))
  context.fillPath()

  let nearHills = CGMutablePath()
  nearHills.move(to: CGPoint(x: 0, y: height * 0.8))
  nearHills.addCurve(
    to: CGPoint(x: width * 0.62, y: height * 0.76),
    control1: CGPoint(x: width * 0.22, y: height * 0.66),
    control2: CGPoint(x: width * 0.42, y: height * 0.66))
  nearHills.addCurve(
    to: CGPoint(x: width, y: height * 0.7),
    control1: CGPoint(x: width * 0.78, y: height * 0.84),
    control2: CGPoint(x: width * 0.9, y: height * 0.72))
  nearHills.addLine(to: CGPoint(x: width, y: height))
  nearHills.addLine(to: CGPoint(x: 0, y: height))
  nearHills.closeSubpath()
  context.addPath(nearHills)
  context.setFillColor(color(0x3B2417))
  context.fillPath()
}

func ageLeftHalf(of context: CGContext, layout: Layout, scale: CGFloat) {
  let width = context.width
  let height = context.height
  let pixels = context.data!.bindMemory(to: UInt8.self, capacity: width * height * 4)
  let half = width / 2
  let grainCell = max(1, Int((1.5 * scale).rounded()))
  for y in 0..<height {
    for x in 0..<half {
      let offset = (y * width + x) * 4
      let red = CGFloat(pixels[offset]) / 255
      let green = CGFloat(pixels[offset + 1]) / 255
      let blue = CGFloat(pixels[offset + 2]) / 255
      let luminance = 0.3 * red + 0.59 * green + 0.11 * blue
      let flattened = 0.2 + luminance * 0.64
      var outRed = flattened * 1.12 + 0.03
      var outGreen = flattened * 0.94
      var outBlue = flattened * 0.68
      let horizontal = CGFloat(x) / CGFloat(width)
      let vertical = CGFloat(y) / CGFloat(height) - 0.5
      let vignette = 1 - 0.35 * pow(max(0, 0.5 - horizontal) * 2, 2) - 0.25 * vertical * vertical
      let noise = (hash(x / grainCell, y / grainCell, 1987) - 0.5) * 2 * layout.grainAmount
      outRed = outRed * vignette + noise
      outGreen = outGreen * vignette + noise
      outBlue = outBlue * vignette + noise
      pixels[offset] = UInt8(max(0, min(1, outRed)) * 255)
      pixels[offset + 1] = UInt8(max(0, min(1, outGreen)) * 255)
      pixels[offset + 2] = UInt8(max(0, min(1, outBlue)) * 255)
    }
  }
}

func drawScratches(in context: CGContext, size: CGSize, scale: CGFloat) {
  let lines: [(x: CGFloat, top: CGFloat, bottom: CGFloat, alpha: CGFloat)] = [
    (0.13, 0.05, 0.72, 0.35),
    (0.29, 0.3, 1.0, 0.25),
    (0.41, 0.0, 0.45, 0.2),
  ]
  context.setLineCap(.round)
  for line in lines {
    context.setStrokeColor(color(0xFFF4DC, line.alpha))
    context.setLineWidth(max(1, 2.5 * scale))
    context.move(to: CGPoint(x: size.width * line.x, y: size.height * line.top))
    context.addLine(to: CGPoint(x: size.width * line.x + 3 * scale, y: size.height * line.bottom))
    context.strokePath()
  }
  let specks: [(x: CGFloat, y: CGFloat, radius: CGFloat)] = [
    (0.08, 0.22, 4), (0.21, 0.58, 3), (0.34, 0.16, 5), (0.44, 0.83, 3), (0.18, 0.9, 4),
  ]
  context.setFillColor(color(0x1A120C, 0.55))
  for speck in specks {
    let radius = speck.radius * scale
    context.fillEllipse(
      in: CGRect(
        x: size.width * speck.x - radius, y: size.height * speck.y - radius,
        width: radius * 2, height: radius * 2))
  }
}

func renderPicture(layout: Layout, scale: CGFloat) -> CGImage {
  let width = Int((layout.windowRect.width * scale).rounded())
  let height = Int((layout.windowRect.height * scale).rounded())
  let context = makeContext(width: max(1, width), height: max(1, height))
  let size = CGSize(width: width, height: height)
  drawScene(in: context, size: size)
  ageLeftHalf(of: context, layout: layout, scale: scale)
  if layout.showScratches {
    context.saveGState()
    context.clip(to: CGRect(x: 0, y: 0, width: size.width / 2, height: size.height))
    drawScratches(in: context, size: size, scale: scale)
    context.restoreGState()
  }
  return context.makeImage()!
}

func drawFlipped(_ image: CGImage, in rect: CGRect, context: CGContext) {
  context.saveGState()
  context.translateBy(x: rect.minX, y: rect.maxY)
  context.scaleBy(x: 1, y: -1)
  context.draw(image, in: CGRect(origin: .zero, size: rect.size))
  context.restoreGState()
}

func renderIcon(pixelSize: Int) -> CGImage {
  let layout = Layout(pixelSize: pixelSize)
  let scale = CGFloat(pixelSize) / 1024
  let context = makeContext(width: pixelSize, height: pixelSize)
  context.scaleBy(x: scale, y: scale)

  let body = squirclePath(in: layout.iconRect)

  context.saveGState()
  context.setShadow(
    offset: CGSize(width: 0, height: -12 * scale), blur: 28 * scale,
    color: color(0x000000, 0.45))
  context.addPath(body)
  context.setFillColor(color(0x17130F))
  context.fillPath()
  context.restoreGState()

  context.saveGState()
  context.addPath(body)
  context.clip()

  context.drawLinearGradient(
    gradient([(0, color(0x2E241B)), (1, color(0x120E0B))]),
    start: CGPoint(x: 0, y: layout.iconRect.minY),
    end: CGPoint(x: 0, y: layout.iconRect.maxY),
    options: [])

  for hole in layout.sprockets {
    let cornerRadius = pixelSize <= 32 ? 0 : hole.height * 0.24
    let path = CGPath(
      roundedRect: hole, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    context.saveGState()
    context.addPath(path)
    context.clip()
    context.drawLinearGradient(
      gradient([(0, color(0xEBD9B6)), (1, color(0xC6A572))]),
      start: CGPoint(x: 0, y: hole.minY),
      end: CGPoint(x: 0, y: hole.maxY),
      options: [])
    context.restoreGState()
  }

  let windowPath = CGPath(
    roundedRect: layout.windowRect,
    cornerWidth: layout.windowCornerRadius,
    cornerHeight: layout.windowCornerRadius,
    transform: nil)
  context.saveGState()
  context.addPath(windowPath)
  context.clip()
  let picture = renderPicture(layout: layout, scale: scale)
  drawFlipped(picture, in: layout.windowRect, context: context)
  context.restoreGState()

  context.saveGState()
  context.addPath(windowPath)
  context.setStrokeColor(color(0x000000, 0.35))
  context.setLineWidth(4)
  context.strokePath()
  context.restoreGState()

  let dividerRadius = pixelSize <= 32 ? 0 : layout.dividerRect.width / 2
  context.saveGState()
  if pixelSize > 32 {
    context.setShadow(offset: .zero, blur: 24 * scale, color: color(0xE2A04A, 0.7))
  }
  context.addPath(
    CGPath(
      roundedRect: layout.dividerRect,
      cornerWidth: dividerRadius,
      cornerHeight: dividerRadius,
      transform: nil))
  context.setFillColor(color(pixelSize <= 32 ? 0xF0B158 : 0xE2A04A))
  context.fillPath()
  context.restoreGState()

  if layout.handleRadius > 0 {
    let radius = layout.handleRadius
    let center = CGPoint(x: 512, y: layout.handleCenterY)
    let handle = CGRect(
      x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
    context.saveGState()
    context.setShadow(
      offset: CGSize(width: 0, height: -6 * scale), blur: 16 * scale,
      color: color(0x000000, 0.5))
    context.setFillColor(color(0xE2A04A))
    context.fillEllipse(in: handle)
    context.restoreGState()

    context.saveGState()
    context.addEllipse(in: handle)
    context.clip()
    context.drawLinearGradient(
      gradient([(0, color(0xF6C77F)), (1, color(0xD08A35))]),
      start: CGPoint(x: 0, y: handle.minY),
      end: CGPoint(x: 0, y: handle.maxY),
      options: [])
    context.restoreGState()

    let arrowHeight = pixelSize > 64 ? radius * 0.56 : 0
    let arrowWidth = radius * 0.34
    let gap = radius * 0.14
    context.setFillColor(color(0x2A1C10))
    for direction in [-1.0, 1.0] as [CGFloat] {
      let base = center.x + direction * gap
      let tip = base + direction * arrowWidth
      context.move(to: CGPoint(x: tip, y: center.y))
      context.addLine(to: CGPoint(x: base, y: center.y - arrowHeight / 2))
      context.addLine(to: CGPoint(x: base, y: center.y + arrowHeight / 2))
      context.closePath()
      context.fillPath()
    }
  }

  context.drawLinearGradient(
    gradient([(0, color(0xFFFFFF, 0.07)), (0.35, color(0xFFFFFF, 0))]),
    start: CGPoint(x: 0, y: layout.iconRect.minY),
    end: CGPoint(x: 0, y: layout.iconRect.maxY),
    options: [])

  context.addPath(body.copy(strokingWithWidth: 6, lineCap: .butt, lineJoin: .round, miterLimit: 1))
  context.clip()
  context.drawLinearGradient(
    gradient([(0, color(0xFFF1DC, 0.32)), (0.3, color(0xFFF1DC, 0.04)), (1, color(0xFFF1DC, 0))]),
    start: CGPoint(x: 0, y: layout.iconRect.minY),
    end: CGPoint(x: 0, y: layout.iconRect.maxY),
    options: [])
  context.restoreGState()

  return context.makeImage()!
}

func writePNG(_ image: CGImage, to url: URL) throws {
  let representation = NSBitmapImageRep(cgImage: image)
  representation.size = NSSize(width: image.width, height: image.height)
  guard let data = representation.representation(using: .png, properties: [:]) else {
    throw CocoaError(.fileWriteUnknown)
  }
  try data.write(to: url)
  print("Wrote \(url.path) (\(image.width)x\(image.height))")
}

try FileManager.default.createDirectory(
  at: documentationDirectory, withIntermediateDirectories: true)
for size in [16, 32, 64, 128, 256, 512, 1024] {
  try writePNG(
    renderIcon(pixelSize: size),
    to: iconSetDirectory.appendingPathComponent("app_icon_\(size).png"))
}
try writePNG(renderIcon(pixelSize: 512), to: documentationDirectory.appendingPathComponent("icon.png"))
