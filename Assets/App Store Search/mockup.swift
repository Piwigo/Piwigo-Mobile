import AppKit
import ImageIO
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

/// iPad Pro 13" (landscape) with the iPhone 18 Pro standing beside it on the right, 6 mm apart,
/// both on the same baseline.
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
    let overhang = iPhoneSize.width + 6 * mm                    // iPhone beside the iPad, 6 mm apart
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

// Logo colours (piwigo/Resources/piwigo.icon/icon.json)
let lensTop = CGColor(srgbRed: 0.235, green: 0.235, blue: 0.235, alpha: 1)        // lens fill
let lensBottom = CGColor(srgbRed: 0.33, green: 0.33, blue: 0.33, alpha: 1)        // a little lighter
let ringColor = NSColor(displayP3Red: 0.872, green: 0.872, blue: 0.872, alpha: 1) // lens ring
let logoOrange = NSColor(srgbRed: 1.0, green: 0x77 / 255.0, blue: 0, alpha: 1)    // #FF7700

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

// MARK: - Search results asset (3:2)
// Canvas and art safe area of Apple's search results template, measured from the
// "Art Safe Area" layer of creative_assets-search_results_template-static.psd (top-left origin).
// The headline is no wider than the devices; with them it is centred on the canvas.
let searchW = 3840, searchH = 2560
let searchSafe = CGRect(x: 836, y: 765, width: 2168, height: 1030)

func renderSearchResults(line1: String, line2: String, devices: CGImage, guides: Bool) -> CGImage {
    let ctx = context(searchW, searchH)
    ctx.translateBy(x: 0, y: CGFloat(searchH)); ctx.scaleBy(x: 1, y: -1)   // top-left origin
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
    let s = searchSafe

    // Background: the dark grey of the logo's lens, a little lighter at the bottom
    let backdrop = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                              colors: [lensTop, lensBottom] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(backdrop, start: .zero, end: CGPoint(x: 0, y: searchH), options: [])

    // Headline as wide as the devices at most: shrunk if its longer line is wider than 95 % of them
    let para = NSMutableParagraphStyle(); para.alignment = .center; para.lineHeightMultiple = 0.95
    var fontSize: CGFloat = 191.5                        // 7.5 % of the canvas height
    func headline(_ size: CGFloat) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: size, weight: .bold)
        let text = NSMutableAttributedString(string: line1 + "\n",
            attributes: [.font: font, .foregroundColor: ringColor, .paragraphStyle: para])
        text.append(NSAttributedString(string: line2,
            attributes: [.font: font, .foregroundColor: logoOrange, .paragraphStyle: para]))
        return text
    }
    func widest(_ size: CGFloat) -> CGFloat {
        let f = NSFont.systemFont(ofSize: size, weight: .bold)
        return [line1, line2].map { NSAttributedString(string: $0, attributes: [.font: f]).size().width }.max()!
    }
    // Headline and devices centred together on the canvas. App Store Connect's iPhone, iPhone Duo
    // and iPad previews show the whole 3:2 image, so the devices are no longer cut by the bottom edge.
    let gap = s.height * 0.05
    let devAspect = CGFloat(devices.width) / CGFloat(devices.height)
    let maxBlock = CGFloat(searchH) * 0.86                              // 7 % margin above and below
    let canvas = CGSize(width: searchW, height: searchH)
    func height(_ size: CGFloat) -> CGFloat {
        headline(size).boundingRect(with: canvas, options: [.usesLineFragmentOrigin]).height
    }
    func devicesHeight(below textHeight: CGFloat) -> CGFloat {
        min(maxBlock - textHeight - gap, CGFloat(searchW) * 0.70 / devAspect)
    }
    // The devices' width at the full font size bounds the headline; a smaller font only makes them larger.
    let widthLimit = devicesHeight(below: height(fontSize)) * devAspect
    while widest(fontSize) > widthLimit * 0.95 { fontSize *= 0.97 }
    let text = headline(fontSize)
    let textHeight = height(fontSize)
    let baseHeight = devicesHeight(below: textHeight)
    let top = (CGFloat(searchH) - (textHeight + gap + baseHeight)) / 2
    // Devices 5 % larger than the centred layout, growing into the bottom margin (headline unchanged)
    let devHeight = baseHeight * 1.05
    let devWidth = devHeight * devAspect
    let textRect = CGRect(x: 0, y: top, width: CGFloat(searchW), height: textHeight)
    let devRect = CGRect(x: CGFloat(searchW) / 2 - devWidth / 2, y: textRect.maxY + gap,
                         width: devWidth, height: devHeight)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 43), blur: 138, color: CGColor(gray: 0, alpha: 0.25))
    draw(devices, in: devRect, of: ctx)
    ctx.restoreGState()

    text.draw(with: textRect, options: [.usesLineFragmentOrigin])

    if guides {
        ctx.setStrokeColor(CGColor(srgbRed: 0, green: 0.8, blue: 0, alpha: 1))
        ctx.setLineWidth(8); ctx.setLineDash(phase: 0, lengths: [40, 25])
        ctx.stroke(s)
    }
    NSGraphicsContext.current = nil
    return ctx.makeImage()!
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
//   - Search Results Asset.png: the 3840 × 2560 image for the search results placement
//   - Search Results Preview.png: the same, 1200 px wide, with its art safe area outlined
for language in languages {
    guard let (line1, line2) = headlines[language] else {
        print("\(language): no headline, skipped"); continue
    }
    let devices = composeDevices(language)
    let folder = language + "/"
    try? FileManager.default.createDirectory(atPath: out + "/" + language, withIntermediateDirectories: true)
    let results = renderSearchResults(line1: line1, line2: line2, devices: devices, guides: false)
    save(opaque(results), folder + "Search Results Asset.png")         // no alpha channel for App Store Connect
    save(scaled(renderSearchResults(line1: line1, line2: line2, devices: devices, guides: true), width: 1200),
         folder + "Search Results Preview.png")
    print("\(language): done")
}
