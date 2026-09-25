import AppKit
import CoreImage
import CoreText
import Foundation
import Transcription

enum CaptionRenderer {
    static func image(cue: CaptionCue, width: Int, height: Int) -> CIImage {
        let shortSide = CGFloat(min(width, height))
        let fontSize = max(32, shortSide * 0.052)
        let font = CTFontCreateWithName("SF Pro Display" as CFString, fontSize, nil)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor.white,
            .paragraphStyle: paragraph
        ]
        let attributed = NSMutableAttributedString(string: cue.text, attributes: attributes)
        if let active = cue.activeWordIndex, cue.words.indices.contains(active) {
            let prefix = cue.words.prefix(active).joined(separator: " ")
            let location = prefix.isEmpty ? 0 : (prefix as NSString).length + 1
            attributed.addAttribute(NSAttributedString.Key(kCTForegroundColorAttributeName as String),
                                    value: CGColor(red: 1, green: 0.23, blue: 0.36, alpha: 1),
                                    range: NSRange(location: location,
                                                   length: (cue.words[active] as NSString).length))
        }
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let maxTextWidth = CGFloat(width) * 0.82
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, CFRange(), nil,
            CGSize(width: maxTextWidth, height: fontSize * 4.2), nil
        )
        let paddingX = max(18, fontSize * 0.42)
        let paddingY = max(10, fontSize * 0.24)
        let boxWidth = min(CGFloat(width) * 0.9, ceil(suggested.width) + paddingX * 2)
        let boxHeight = min(fontSize * 4.7, ceil(suggested.height) + paddingY * 2)
        let box = CGRect(x: 0, y: 0, width: boxWidth, height: boxHeight)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil,
                                      width: max(1, Int(boxWidth.rounded(.up))),
                                      height: max(1, Int(boxHeight.rounded(.up))),
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return CIImage.empty()
        }

        context.setFillColor(CGColor(gray: 0, alpha: 0.72))
        context.addPath(CGPath(roundedRect: box, cornerWidth: fontSize * 0.28,
                               cornerHeight: fontSize * 0.28, transform: nil))
        context.fillPath()

        let textRect = box.insetBy(dx: paddingX, dy: paddingY)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(),
                                             CGPath(rect: textRect, transform: nil), nil)
        CTFrameDraw(frame, context)
        guard let image = context.makeImage() else { return CIImage.empty() }
        let translation = CGAffineTransform(translationX: (CGFloat(width) - boxWidth) / 2,
                                            y: CGFloat(height) * 0.10)
        return CIImage(cgImage: image).transformed(by: translation)
            .composited(over: CIImage.clear.cropped(to: CGRect(x: 0, y: 0, width: width, height: height)))
    }
}
