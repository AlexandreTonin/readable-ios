import CoreText
import Foundation
import SwiftUI
import UIKit

nonisolated enum PagePaginator {
    static func buildAttributedString(
        for chapter: EPUBChapter,
        fontSize: CGFloat,
        textColor: UIColor
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()

        for (index, paragraph) in chapter.paragraphs.enumerated() {
            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.alignment = .natural

            if paragraph.isHeading {
                paragraphStyle.lineHeightMultiple = 1.32
                paragraphStyle.paragraphSpacingBefore = index == 0 ? 0 : fontSize * 0.4
                paragraphStyle.paragraphSpacing = fontSize * 0.85
            } else {
                paragraphStyle.lineHeightMultiple = 1.42
                paragraphStyle.paragraphSpacing = fontSize * 0.65
            }

            let targetSize = paragraph.isHeading ? fontSize * 1.18 : fontSize

            for run in paragraph.runs {
                let font = serifFont(
                    size: targetSize,
                    isBold: run.isBold || paragraph.isHeading,
                    isItalic: run.isItalic
                )
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: textColor,
                    .paragraphStyle: paragraphStyle
                ]
                result.append(NSAttributedString(string: run.text, attributes: attributes))
            }

            if index < chapter.paragraphs.count - 1 {
                let newlineFont = serifFont(
                    size: targetSize,
                    isBold: paragraph.isHeading,
                    isItalic: false
                )
                let newlineAttributes: [NSAttributedString.Key: Any] = [
                    .font: newlineFont,
                    .foregroundColor: textColor,
                    .paragraphStyle: paragraphStyle
                ]
                result.append(NSAttributedString(string: "\n", attributes: newlineAttributes))
            }
        }

        return result
    }

    static func paginate(
        attributedString: NSAttributedString,
        containerSize: CGSize
    ) -> [NSRange] {
        guard containerSize.width > 40,
              containerSize.height > 40,
              attributedString.length > 0 else {
            return [NSRange(location: 0, length: 0)]
        }

        let framesetter = CTFramesetterCreateWithAttributedString(attributedString)
        let path = CGPath(rect: CGRect(origin: .zero, size: containerSize), transform: nil)
        let totalLength = attributedString.length
        var offset = 0
        var ranges: [NSRange] = []

        while offset < totalLength {
            let frame = CTFramesetterCreateFrame(
                framesetter,
                CFRange(location: offset, length: 0),
                path,
                nil
            )
            let visible = CTFrameGetVisibleStringRange(frame)
            guard visible.length > 0 else { break }
            ranges.append(NSRange(location: visible.location, length: visible.length))
            offset += visible.length
        }

        return ranges.isEmpty ? [NSRange(location: 0, length: 0)] : ranges
    }

    static func pageIndex(forCharacterOffset targetOffset: Int, in pages: [NSRange]) -> Int {
        guard !pages.isEmpty else { return 0 }
        let clampedTarget = max(0, targetOffset)
        for (index, range) in pages.enumerated() {
            if clampedTarget < range.location + range.length {
                return index
            }
        }
        return pages.count - 1
    }

    private static func serifFont(size: CGFloat, isBold: Bool, isItalic: Bool) -> UIFont {
        let baseFont = UIFont.systemFont(ofSize: size)
        var descriptor = baseFont.fontDescriptor.withDesign(.serif) ?? baseFont.fontDescriptor
        var traits: UIFontDescriptor.SymbolicTraits = []
        if isBold { traits.insert(.traitBold) }
        if isItalic { traits.insert(.traitItalic) }
        if !traits.isEmpty, let styled = descriptor.withSymbolicTraits(traits) {
            descriptor = styled
        }
        return UIFont(descriptor: descriptor, size: size)
    }
}

struct CoreTextPageView: UIViewRepresentable {
    let pageAttributedString: NSAttributedString
    let textColor: UIColor

    func makeUIView(context: Context) -> CoreTextDrawView {
        let view = CoreTextDrawView()
        view.isOpaque = true
        view.backgroundColor = .black
        view.contentMode = .redraw
        return view
    }

    func updateUIView(_ uiView: CoreTextDrawView, context: Context) {
        uiView.update(attributedString: pageAttributedString, textColor: textColor)
    }
}

final class CoreTextDrawView: UIView {
    private var renderedAttributedString: NSAttributedString = NSAttributedString()
    private var lastSourceString: NSAttributedString?
    private var lastColor: UIColor?

    func update(attributedString: NSAttributedString, textColor: UIColor) {
        if lastSourceString === attributedString && lastColor == textColor {
            return
        }
        lastSourceString = attributedString
        lastColor = textColor

        let mutable = NSMutableAttributedString(attributedString: attributedString)
        if mutable.length > 0 {
            mutable.addAttribute(
                .foregroundColor,
                value: textColor,
                range: NSRange(location: 0, length: mutable.length)
            )
        }
        renderedAttributedString = mutable
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }

        context.setFillColor(UIColor.black.cgColor)
        context.fill(bounds)

        guard renderedAttributedString.length > 0,
              bounds.width > 1,
              bounds.height > 1 else {
            return
        }

        context.saveGState()
        context.textMatrix = .identity
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)

        let framesetter = CTFramesetterCreateWithAttributedString(renderedAttributedString)
        let path = CGPath(rect: bounds, transform: nil)
        let frame = CTFramesetterCreateFrame(
            framesetter,
            CFRange(location: 0, length: renderedAttributedString.length),
            path,
            nil
        )
        CTFrameDraw(frame, context)
        context.restoreGState()
    }
}
