import AppKit
import ImageIO
import CoreImage
import UniformTypeIdentifiers

let assets = "/Users/lelievre/Privé - GitHub/Piwigo-Mobile/Assets"
let out = assets + "/App Store Search/Mock-ups"
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func load(_ path: String) -> CGImage {
    let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)!
    return CGImageSourceCreateImageAtIndex(src, 0, nil)!
}

func save(_ img: CGImage, _ name: String) {
    let url = URL(fileURLWithPath: out + "/" + name) as CFURL
    let dst = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dst, img, nil)
    CGImageDestinationFinalize(dst)
}

func context(_ w: Int, _ h: Int) -> CGContext {
    CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpace(name: CGColorSpace.sRGB)!,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

// MARK: - Canvas and art safe area of Apple's universal creative asset template
// Measured from creative_assets-universal_asset_template-static.psd (16:9 Universal),
// top-left origin. Re-measure if Apple updates the template.
let W = 5244, H = 2950
let safe = CGRect(x: 1921, y: 660, width: 1402, height: 962)

// Region shown by the search result card, measured on App Store Connect's preview:
// a 3:2 crop of about 2220 × 1480 px centred on the art safe area. The headline and the
// devices are laid out for it, with a margin, as the image is placed in search results only.
let searchVisible = CGRect(x: safe.midX - 1110, y: safe.midY - 740, width: 2220, height: 1480)
let contentArea = searchVisible.insetBy(dx: 2220 * 0.05, dy: 1480 * 0.06)

// MARK: - Devices: fastlane captures (SearchResults scheme) in Apple's bezels
// Work in a top-left coordinate system from here on
let captures = assets + "/../fastlane/search results"
let iPadCapture = "iPad Pro 13-inch (M5)-Search-AlbumGrid.png"
let iPhoneCapture = "iPhone 18 Pro-Search-FullScreenPhoto.png"

// Bezels from Apple's design resources. Their screen openings were measured from the
// transparent pixels: each matches the capture of the device exactly.
let bezels = assets + "/App Store Search/Bezels"
let iPadBezel = load(bezels + "/iPad Pro (M5) 13\" - Silver - Landscape.png")       // 3000 × 2300
let iPadScreen = CGRect(x: 124, y: 118, width: 2752, height: 2064)
let iPhoneBezel = load(bezels + "/iPhone 18 Pro - Silver - Portrait.png")            // 1350 × 2760
let iPhoneScreen = CGRect(x: 72, y: 69, width: 1206, height: 2622)

/// Draws `img` into `rect` of a context whose origin is at the top left.
func draw(_ img: CGImage, in rect: CGRect, of ctx: CGContext) {
    ctx.saveGState()
    ctx.translateBy(x: rect.minX, y: rect.maxY); ctx.scaleBy(x: 1, y: -1)
    ctx.draw(img, in: CGRect(origin: .zero, size: rect.size))
    ctx.restoreGState()
}

/// The capture placed in the screen opening, under the bezel, at the bezel's resolution.
/// The capture is clipped with a smaller corner radius than the opening so that its
/// corners stay hidden under the bezel.
func device(bezel: CGImage, screen: CGRect, shot: CGImage, cornerRadius: CGFloat) -> CGImage {
    let ctx = context(bezel.width, bezel.height)
    ctx.translateBy(x: 0, y: CGFloat(bezel.height)); ctx.scaleBy(x: 1, y: -1)
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: screen, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
    ctx.clip()
    draw(shot, in: screen, of: ctx)
    ctx.restoreGState()
    draw(bezel, in: CGRect(x: 0, y: 0, width: bezel.width, height: bezel.height), of: ctx)
    return ctx.makeImage()!
}

/// iPad Pro 13" (landscape) with the iPhone 18 Pro in front of its right edge, both standing
/// on the same baseline as in "Images - Readme/iPad Pro 13 M4 + iPhone 17 Pro.webp".
/// Both devices are shown at their real relative size: the iPad screen has 264 ppi and the
/// iPhone screen 460 ppi, so the iPhone is scaled by 264/460 in the iPad's pixels.
func composeDevices(_ language: String) -> CGImage {
    // The iPhone photo shows no text: a language without its own capture uses the en-US one
    let iPadShot = load(captures + "/" + language + "/" + iPadCapture)
    let iPhonePath = captures + "/" + language + "/" + iPhoneCapture
    let iPhoneShot = load(FileManager.default.fileExists(atPath: iPhonePath)
                          ? iPhonePath : captures + "/en-US/" + iPhoneCapture)
    let iPad = device(bezel: iPadBezel, screen: iPadScreen, shot: iPadShot, cornerRadius: 50)
    let iPhone = device(bezel: iPhoneBezel, screen: iPhoneScreen, shot: iPhoneShot, cornerRadius: 120)
    let mm: CGFloat = 264 / 25.4                                // iPad pixels per millimetre
    let iPhoneScale: CGFloat = 264 / 460
    let iPhoneSize = CGSize(width: CGFloat(iPhone.width) * iPhoneScale, height: CGFloat(iPhone.height) * iPhoneScale)
    let margin = 12 * mm                                        // room for the shadows
    let overhang = iPhoneSize.width * 0.70                      // iPhone beyond the right edge of the iPad: 30 % in front of it
    let size = CGSize(width: CGFloat(iPad.width) + overhang + 2 * margin,
                      height: CGFloat(iPad.height) + 2 * margin)
    let ctx = context(Int(size.width), Int(size.height))
    ctx.translateBy(x: 0, y: size.height); ctx.scaleBy(x: 1, y: -1)   // top-left origin
    ctx.interpolationQuality = .high
    ctx.setShadow(offset: CGSize(width: 0, height: 4 * mm), blur: 10 * mm, color: CGColor(gray: 0, alpha: 0.35))

    let iPadRect = CGRect(x: margin, y: margin, width: CGFloat(iPad.width), height: CGFloat(iPad.height))
    draw(iPad, in: iPadRect, of: ctx)
    let iPhoneRect = CGRect(x: iPadRect.maxX + overhang - iPhoneSize.width, y: iPadRect.maxY - iPhoneSize.height,
                            width: iPhoneSize.width, height: iPhoneSize.height)
    draw(iPhone, in: iPhoneRect, of: ctx)
    return ctx.makeImage()!
}


// MARK: - Blurred Delft photo grid background (iPad-like album grid)
let delftDir = assets + "/Images - Delft"
let delft = try! FileManager.default.contentsOfDirectory(atPath: delftDir)
    .filter { $0.hasSuffix(".jpg") }.sorted().map { load(delftDir + "/" + $0) }

func gridBackground() -> CGImage {
    let ctx = context(W, H)
    ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: 1, y: -1)
    ctx.setFillColor(CGColor(gray: 0.96, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
    // Cells as in the iPad album view: 4:3 thumbnails, thin gaps, room for a caption below
    let cellW: CGFloat = 420, cellH: CGFloat = 315, gap: CGFloat = 16, caption: CGFloat = 60
    let cols = Int(ceil(CGFloat(W) / (cellW + gap))) + 1
    let rows = Int(ceil(CGFloat(H) / (cellH + caption))) + 1
    let x0 = (CGFloat(W) - CGFloat(cols) * (cellW + gap)) / 2
    for r in 0..<rows {
        for c in 0..<cols {
            let img = delft[(r * 7 + c * 5) % delft.count]
            let cell = CGRect(x: x0 + CGFloat(c) * (cellW + gap), y: CGFloat(r) * (cellH + caption) - 40,
                              width: cellW, height: cellH)
            // aspect fill
            let s = max(cell.width / CGFloat(img.width), cell.height / CGFloat(img.height))
            let dw = CGFloat(img.width) * s, dh = CGFloat(img.height) * s
            ctx.saveGState(); ctx.clip(to: cell)
            ctx.translateBy(x: cell.midX - dw / 2, y: cell.midY + dh / 2); ctx.scaleBy(x: 1, y: -1)
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: dw, height: dh))
            ctx.restoreGState()
            // caption placeholder line
            ctx.setFillColor(CGColor(gray: 0.75, alpha: 1))
            ctx.fill(CGRect(x: cell.midX - 90, y: cell.maxY + 20, width: 180, height: 16))
        }
    }
    let sharp = CIImage(cgImage: ctx.makeImage()!)
    let blurred = sharp.clampedToExtent()
        .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 18])
        .cropped(to: sharp.extent)
    let ci = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
    return ci.createCGImage(blurred, from: sharp.extent)!
}
let background = gridBackground()

enum Layout { case textAbove, textLeft }

func render(_ layout: Layout, line1: String, line2: String, devices: CGImage, guides: Bool) -> CGImage {
    let devAspect = CGFloat(devices.width) / CGFloat(devices.height)
    let ctx = context(W, H)
    ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: 1, y: -1)   // top-left origin
    let ns = NSGraphicsContext(cgContext: ctx, flipped: true)
    NSGraphicsContext.current = ns

    // Background: blurred Delft grid, softened, with a light glow behind the safe area
    ctx.saveGState()
    ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: 1, y: -1)
    ctx.draw(background, in: CGRect(x: 0, y: 0, width: W, height: H))
    ctx.restoreGState()
    ctx.setFillColor(CGColor(srgbRed: 1, green: 0.97, blue: 0.93, alpha: 0.30))   // warm white veil
    ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
    let glow = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                          colors: [CGColor(srgbRed: 1, green: 0.98, blue: 0.95, alpha: 0.92),
                                   CGColor(srgbRed: 1, green: 0.98, blue: 0.95, alpha: 0.80),
                                   CGColor(srgbRed: 1, green: 0.98, blue: 0.95, alpha: 0)] as CFArray,
                          locations: [0, 0.45, 1])!
    ctx.saveGState()
    ctx.translateBy(x: contentArea.midX, y: contentArea.midY); ctx.scaleBy(x: 1.15, y: 1)   // elliptical
    ctx.drawRadialGradient(glow, startCenter: .zero, startRadius: 0, endCenter: .zero,
                           endRadius: contentArea.height * 0.78, options: [])
    ctx.restoreGState()

    let s = contentArea
    var textRect: CGRect, devRect: CGRect, fontSize: CGFloat, align: NSTextAlignment
    let para = NSMutableParagraphStyle(); para.lineHeightMultiple = 0.95
    func widest(_ size: CGFloat) -> CGFloat {
        let f = NSFont.systemFont(ofSize: size, weight: .bold)
        return [line1, line2].map { NSAttributedString(string: $0, attributes: [.font: f]).size().width }.max()!
    }
    func headline(_ size: CGFloat) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: size, weight: .bold)
        let text = NSMutableAttributedString(string: line1 + "\n",
            attributes: [.font: font, .foregroundColor: NSColor(white: 0.11, alpha: 1), .paragraphStyle: para])
        text.append(NSAttributedString(string: line2,
            attributes: [.font: font, .foregroundColor: NSColor(srgbRed: 0.85, green: 0.40, blue: 0.0, alpha: 1),
                         .paragraphStyle: para]))
        return text
    }

    switch layout {
    case .textAbove:
        fontSize = s.height * 0.085
        while widest(fontSize) > s.width * 0.95 { fontSize *= 0.97 }
        let textHeight = headline(fontSize).boundingRect(with: s.size, options: [.usesLineFragmentOrigin]).height
        // Margins above the text (from the card's top edge) and between the text and the devices,
        // 30 % smaller than the original layout (text centred in a 0.24 band, 0.02 gap below it).
        let band = s.height * 0.24, marginScale: CGFloat = 0.7
        let topMargin = ((s.minY - searchVisible.minY) + s.height * 0.03 + (band - textHeight) / 2) * marginScale
        let gapBelow = ((band - textHeight) / 2 + s.height * 0.02) * marginScale
        textRect = CGRect(x: s.minX, y: searchVisible.minY + topMargin, width: s.width, height: textHeight)
        let avail = CGRect(x: s.minX, y: textRect.maxY + gapBelow,
                           width: s.width, height: s.maxY - textRect.maxY - gapBelow)
        let w = min(avail.width, avail.height * devAspect)
        devRect = CGRect(x: avail.midX - w / 2, y: avail.minY, width: w, height: w / devAspect)
        align = .center
    case .textLeft:
        fontSize = s.height * 0.075
        textRect = CGRect(x: s.minX, y: s.minY, width: s.width * 0.36, height: s.height)
        let avail = CGRect(x: s.minX + s.width * 0.38, y: s.minY, width: s.width * 0.62, height: s.height)
        let w = min(avail.width, avail.height * devAspect)
        devRect = CGRect(x: avail.minX, y: avail.midY - (w / devAspect) / 2, width: w, height: w / devAspect)
        align = .left
    }

    // Devices (flip the image back since the context is flipped)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 25), blur: 80,
                  color: CGColor(gray: 0, alpha: 0.25))
    ctx.translateBy(x: devRect.minX, y: devRect.maxY); ctx.scaleBy(x: 1, y: -1)
    ctx.draw(devices, in: CGRect(origin: .zero, size: devRect.size))
    ctx.restoreGState()

    // Text: shrink the font until the longer line fits in 95 % of the text area
    para.alignment = align
    while widest(fontSize) > textRect.width * 0.95 { fontSize *= 0.97 }
    let text = headline(fontSize)
    let bounds = text.boundingRect(with: textRect.size, options: [.usesLineFragmentOrigin])
    let drawRect = CGRect(x: textRect.minX, y: textRect.midY - bounds.height / 2,
                          width: textRect.width, height: bounds.height)
    text.draw(with: drawRect, options: [.usesLineFragmentOrigin])

    if guides {
        ctx.setStrokeColor(CGColor(srgbRed: 0, green: 0.7, blue: 0, alpha: 1))
        ctx.setLineWidth(8); ctx.setLineDash(phase: 0, lengths: [40, 25])
        ctx.stroke(safe)
        ctx.setStrokeColor(CGColor(srgbRed: 0.1, green: 0.4, blue: 0.9, alpha: 1))
        ctx.stroke(searchVisible)
    }
    NSGraphicsContext.current = nil
    return ctx.makeImage()!
}

/// The same image without an alpha channel.
func opaque(_ img: CGImage) -> CGImage {
    let c = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
    return c.makeImage()!
}

func scaled(_ img: CGImage, width: Int) -> CGImage {
    let h = Int(CGFloat(img.height) * CGFloat(width) / CGFloat(img.width))
    let c = context(width, h); c.interpolationQuality = .high
    c.draw(img, in: CGRect(x: 0, y: 0, width: width, height: h))
    return c.makeImage()!
}

// MARK: - Headlines (two lines) for the App Store locales of fastlane/Snapfile
// Drafts to be reviewed by native speakers. Same form of address as each locale's subtitle
// in fastlane/metadata, and the photo library name used by Apple's Photos app where it has one.
let headlines: [String: (String, String)] = [
    "ar-SA":   ("مكتبة صورك،", "على خادمك الخاص"),
    "cs":      ("Vaše fotoknihovna,", "na vašem vlastním serveru"),
    "da":      ("Dit fotobibliotek,", "på din egen server"),
    "de-DE":   ("Ihre Fotobibliothek,", "auf Ihrem eigenen Server"),
    "en-US":   ("Your photo library,", "on your own server"),
    "es-ES":   ("Tu fototeca,", "en tu propio servidor"),
    "fr-FR":   ("Votre photothèque,", "sur votre propre serveur"),
    "hu":      ("A fotókönyvtárad,", "a saját szervereden"),
    "id":      ("Perpustakaan foto Anda,", "di server Anda sendiri"),
    "it":      ("La tua libreria foto,", "sul tuo server personale"),
    "ja":      ("あなたの写真ライブラリを、", "あなた自身のサーバーに"),
    "nl-NL":   ("Jouw fotobibliotheek,", "op jouw eigen server"),
    "pl":      ("Twoja biblioteka zdjęć,", "na własnym serwerze"),
    "pt-BR":   ("Sua fototeca,", "no seu próprio servidor"),
    "pt-PT":   ("A sua fototeca,", "no seu próprio servidor"),
    "ru":      ("Ваша медиатека,", "на Вашем собственном сервере"),
    "sv":      ("Ditt bildbibliotek,", "på din egen server"),
    "uk":      ("Ваша медіатека,", "на вашому власному сервері"),
    "zh-Hans": ("你的照片图库，", "存于你自己的服务器"),
    "zh-Hant": ("您的照片圖庫，", "存放在您自己的伺服器"),
]

// Languages given as arguments, or every language captured by fastlane
let captured = (try? FileManager.default.contentsOfDirectory(atPath: captures)) ?? []
let languages = CommandLine.arguments.count > 1
    ? Array(CommandLine.arguments.dropFirst())
    : captured.filter { FileManager.default.fileExists(atPath: captures + "/" + $0 + "/" + iPadCapture) }.sorted()

// For each language, in Mock-ups/<language>/:
//   - Search Asset.png: the 5244 × 2950 image to upload to App Store Connect
//   - Preview.png: the same, 2000 px wide, with the art safe area (green) and the search card (blue) outlined
//   - Search Crop.png: the region shown by the search result card
for language in languages {
    guard let (line1, line2) = headlines[language] else {
        print("\(language): no headline, skipped"); continue
    }
    let devices = composeDevices(language)
    let folder = language + "/"
    try? FileManager.default.createDirectory(atPath: out + "/" + language, withIntermediateDirectories: true)
    let clean = render(.textAbove, line1: line1, line2: line2, devices: devices, guides: false)
    save(opaque(clean), folder + "Search Asset.png")         // no alpha channel for App Store Connect
    save(scaled(clean.cropping(to: searchVisible)!, width: 720), folder + "Search Crop.png")   // CGImage crop: top-left origin
    let guided = render(.textAbove, line1: line1, line2: line2, devices: devices, guides: true)
    save(scaled(guided, width: 2000), folder + "Preview.png")
    print("\(language): done")
}
