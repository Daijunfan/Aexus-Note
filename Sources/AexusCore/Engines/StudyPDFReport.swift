import Foundation
import AppKit
import CoreGraphics
import CoreText

public enum StudyPDFReport {
    /// Renders a paginated multi-page vector PDF study report to `Data` using CoreText framesetting.
    public static func renderPDFReportData(
        documentTitle: String,
        nodes: [StudyTreeNodeInput],
        includeComments: Bool = true
    ) -> Data {
        let flat = StudyOutlineTreeEngine.buildFlatOutline(nodes: nodes)
        let attr = NSMutableAttributedString()

        let titleStyle = NSMutableParagraphStyle()
        titleStyle.paragraphSpacing = 12
        attr.append(
            NSAttributedString(
                string: (documentTitle.isEmpty ? "Study Notes" : documentTitle) + "\n",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 20, weight: .bold),
                    .foregroundColor: NSColor.black,
                    .paragraphStyle: titleStyle
                ]
            )
        )

        let subtitleStyle = NSMutableParagraphStyle()
        subtitleStyle.paragraphSpacing = 18
        attr.append(
            NSAttributedString(
                string: "Aexus-Note Study Studio · 共 \(flat.count) 张精读摘录卡片\n",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
                    .foregroundColor: NSColor.darkGray,
                    .paragraphStyle: subtitleStyle
                ]
            )
        )

        for row in flat {
            let item = row.node
            let indentPt = CGFloat(min(row.depth, 5)) * 18.0

            let headingPara = NSMutableParagraphStyle()
            headingPara.firstLineHeadIndent = indentPt
            headingPara.headIndent = indentPt
            headingPara.paragraphSpacingBefore = 8
            headingPara.paragraphSpacing = 4

            let headingTitle = item.title.isEmpty ? "摘录卡片" : item.title
            let tagSuffix = item.tags.isEmpty ? "" : "  " + item.tags.map { "#\($0)" }.joined(separator: " ")
            attr.append(
                NSAttributedString(
                    string: "[\(row.depth == 0 ? "■" : "•")] \(headingTitle)  (P.\(item.pageIndex + 1))\(tagSuffix)\n",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: row.depth == 0 ? 13 : 11.5, weight: .semibold),
                        .foregroundColor: NSColor.black,
                        .paragraphStyle: headingPara
                    ]
                )
            )

            let cleanQuote = item.quoteText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanQuote.isEmpty && cleanQuote != headingTitle {
                let quotePara = NSMutableParagraphStyle()
                quotePara.firstLineHeadIndent = indentPt + 10
                quotePara.headIndent = indentPt + 10
                quotePara.lineSpacing = 3
                quotePara.paragraphSpacing = 4
                attr.append(
                    NSAttributedString(
                        string: "“\(cleanQuote)”\n",
                        attributes: [
                            .font: NSFont.systemFont(ofSize: 10.5, weight: .regular),
                            .foregroundColor: NSColor(calibratedWhite: 0.25, alpha: 1.0),
                            .paragraphStyle: quotePara
                        ]
                    )
                )
            }

            if includeComments {
                let cleanComment = item.commentText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanComment.isEmpty {
                    let commentPara = NSMutableParagraphStyle()
                    commentPara.firstLineHeadIndent = indentPt + 10
                    commentPara.headIndent = indentPt + 10
                    commentPara.lineSpacing = 3
                    commentPara.paragraphSpacing = 6
                    attr.append(
                        NSAttributedString(
                            string: "\(cleanComment)\n",
                            attributes: [
                                .font: NSFont.systemFont(ofSize: 10.5, weight: .regular),
                                .foregroundColor: NSColor(calibratedWhite: 0.12, alpha: 1.0),
                                .paragraphStyle: commentPara
                            ]
                        )
                    )
                }
            }
        }

        let pdfData = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            return Data()
        }

        let framesetter = CTFramesetterCreateWithAttributedString(attr as CFAttributedString)
        let textRect = mediaBox.insetBy(dx: 52, dy: 54)
        var currentRange = CFRange(location: 0, length: 0)
        let totalLength = attr.length

        while currentRange.location < totalLength {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(mediaBox)

            let path = CGPath(rect: textRect, transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, currentRange, path, nil)
            CTFrameDraw(frame, ctx)

            let visibleRange = CTFrameGetVisibleStringRange(frame)
            ctx.endPDFPage()

            if visibleRange.length <= 0 {
                break
            }
            currentRange.location += visibleRange.length
        }
        ctx.closePDF()
        return pdfData as Data
    }
}
