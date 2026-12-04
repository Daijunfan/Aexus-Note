import Foundation
import SwiftUI
import AppKit
import AexusCore

// MARK: - Smooth Zoomable & Pannable Image Reader with Region Excerpt & Caption Creation

public struct StudyImageReaderView: View {
    public let document: StudyDocument
    public let image: NSImage
    public let pixelSize: CGSize
    public let excerpts: [StudyExcerpt]
    public let selectedExcerptId: UUID?
    @ObservedObject public var controller: StudyReaderController
    public let paperTone: StudyPaperTone
    public let snapshotDirectoryURL: URL?
    public let accentColor: Color
    public let onCreateExcerpt: (StudyExcerptDraft) -> Void
    public let onSelectExcerpt: (StudyExcerpt) -> Void

    @ObservedObject private var i18n = AexusLocalization.shared

    @State private var panOffset: CGSize = .zero
    @State private var liveDragDelta: CGSize = .zero
    @State private var liveMagnifyFactor: CGFloat = 1.0
    @State private var isRegionCropMode: Bool = false
    @State private var marqueeStart: CGPoint? = nil
    @State private var marqueeCurrent: CGPoint? = nil
    @State private var isCaptionPopoverPresented: Bool = false
    @State private var captionTitleDraft: String = ""
    @State private var captionNoteDraft: String = ""

    public init(
        document: StudyDocument,
        image: NSImage,
        pixelSize: CGSize,
        excerpts: [StudyExcerpt],
        selectedExcerptId: UUID?,
        controller: StudyReaderController,
        paperTone: StudyPaperTone,
        snapshotDirectoryURL: URL?,
        accentColor: Color,
        onCreateExcerpt: @escaping (StudyExcerptDraft) -> Void,
        onSelectExcerpt: @escaping (StudyExcerpt) -> Void
    ) {
        self.document = document
        self.image = image
        self.pixelSize = pixelSize
        self.excerpts = excerpts
        self.selectedExcerptId = selectedExcerptId
        self.controller = controller
        self.paperTone = paperTone
        self.snapshotDirectoryURL = snapshotDirectoryURL
        self.accentColor = accentColor
        self.onCreateExcerpt = onCreateExcerpt
        self.onSelectExcerpt = onSelectExcerpt
    }

    private var effectiveZoom: CGFloat {
        min(5.0, max(0.25, controller.zoomScale * liveMagnifyFactor))
    }

    public var body: some View {
        let _ = i18n.isEnglish
        let palette = StudyPaperTonePalette.palette(for: paperTone)

        GeometryReader { geo in
            let fitted = fittedImageSize(in: geo.size)
            let displaySize = CGSize(width: fitted.width * effectiveZoom, height: fitted.height * effectiveZoom)
            let center = CGPoint(
                x: geo.size.width * 0.5 + panOffset.width + liveDragDelta.width,
                y: geo.size.height * 0.5 + panOffset.height + liveDragDelta.height
            )
            let imageOrigin = CGPoint(x: center.x - displaySize.width * 0.5, y: center.y - displaySize.height * 0.5)
            let imageFrame = CGRect(origin: imageOrigin, size: displaySize)

            ZStack {
                palette.backgroundColor

                // Main rendered high-res image + saved crop anchors
                ZStack(alignment: .topLeading) {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: displaySize.width, height: displaySize.height)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(palette.borderColor, lineWidth: 0.75)
                        )
                        .shadow(color: Color.black.opacity(0.08), radius: 10, y: 4)

                    // Saved region excerpt anchors
                    if controller.showHighlights {
                        ForEach(excerpts) { ex in
                            if let rect = ex.rect, rect.isValid {
                                let box = CGRect(
                                    x: CGFloat(rect.x) * displaySize.width,
                                    y: CGFloat(rect.y) * displaySize.height,
                                    width: max(18, CGFloat(rect.width) * displaySize.width),
                                    height: max(18, CGFloat(rect.height) * displaySize.height)
                                )
                                let isSelected = ex.id == selectedExcerptId
                                let color = Color(studyHex: ex.colorHex)

                                Button {
                                    onSelectExcerpt(ex)
                                } label: {
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(color.opacity(isSelected ? 0.22 : 0.10))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                .stroke(color, style: StrokeStyle(lineWidth: isSelected ? 2 : 1.3, dash: isSelected ? [] : [5, 3]))
                                        )
                                }
                                .buttonStyle(.plain)
                                .frame(width: box.width, height: box.height)
                                .position(x: box.midX, y: box.midY)
                                .studyPointingHand()
                            }
                        }
                    }

                    // Pulse spotlight when jumping from Mind Map card
                    if let pulse = controller.pulseTarget {
                        StudyPulseLocatorOverlay(
                            rect: pulse.rect,
                            pageSize: displaySize,
                            accentColor: accentColor
                        )
                        .id(pulse.id)
                        .allowsHitTesting(false)
                    }
                }
                .frame(width: displaySize.width, height: displaySize.height)
                .position(center)

                // Live marquee selection preview
                if isRegionCropMode, let start = marqueeStart, let cur = marqueeCurrent {
                    let rect = CGRect(
                        x: min(start.x, cur.x),
                        y: min(start.y, cur.y),
                        width: abs(cur.x - start.x),
                        height: abs(cur.y - start.y)
                    )
                    let activeColor = Color(studyHex: controller.activeHighlightColorHex)
                    Rectangle()
                        .fill(activeColor.opacity(0.14))
                        .overlay(
                            Rectangle()
                                .strokeBorder(style: StrokeStyle(lineWidth: 1.6, dash: [5, 3]))
                                .foregroundStyle(activeColor)
                        )
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                        .allowsHitTesting(false)
                }

                // Bottom floating Apple-Craft controls pill
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        Text("\(Int(pixelSize.width)) × \(Int(pixelSize.height))")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(StudyDesignTokens.secondaryText)

                        StudyHairlineDivider(axis: .vertical).frame(height: 14)

                        Button {
                            withAnimation(StudyDesignTokens.microSpring) {
                                controller.setZoom(max(0.25, controller.zoomScale - 0.25))
                            }
                        } label: {
                            Image(systemName: "minus")
                                .font(.system(size: 11, weight: .semibold))
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(AexusTactileButtonStyle(cornerRadius: 6, showHoverBackground: true))
                        .studyPointingHand()

                        Button {
                            withAnimation(StudyDesignTokens.microSpring) {
                                controller.resetZoom()
                                panOffset = .zero
                            }
                        } label: {
                            Text("\(Int((effectiveZoom * 100).rounded()))%")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .frame(minWidth: 38, minHeight: 24)
                        }
                        .buttonStyle(AexusTactileButtonStyle(cornerRadius: 6, showHoverBackground: true))
                        .help(StudyL10n.t("适应窗口", "Fit to Window"))
                        .studyPointingHand()

                        Button {
                            withAnimation(StudyDesignTokens.microSpring) {
                                controller.setZoom(min(5.0, controller.zoomScale + 0.25))
                            }
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 11, weight: .semibold))
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(AexusTactileButtonStyle(cornerRadius: 6, showHoverBackground: true))
                        .studyPointingHand()

                        StudyHairlineDivider(axis: .vertical).frame(height: 14)

                        Button {
                            isRegionCropMode.toggle()
                        } label: {
                            Label(StudyL10n.t("框选摘图", "Crop Region"), systemImage: "crop")
                                .font(.system(size: 11.5, weight: .medium))
                                .padding(.horizontal, 8)
                                .frame(height: 24)
                                .background(isRegionCropMode ? StudyDesignTokens.selectedFill(accent: accentColor) : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .foregroundStyle(isRegionCropMode ? accentColor : StudyDesignTokens.primaryText)
                        }
                        .buttonStyle(.plain)
                        .studyPointingHand()

                        Button {
                            captionTitleDraft = ""
                            captionNoteDraft = ""
                            isCaptionPopoverPresented = true
                        } label: {
                            Label(StudyL10n.t("摘录卡片", "Add Excerpt"), systemImage: "plus.rectangle.on.rectangle")
                                .font(.system(size: 11.5, weight: .semibold))
                                .padding(.horizontal, 8.5)
                                .frame(height: 24)
                                .background(accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .foregroundStyle(accentColor)
                        }
                        .buttonStyle(.plain)
                        .studyPointingHand()
                        .popover(isPresented: $isCaptionPopoverPresented, arrowEdge: .top) {
                            captionExcerptPopover
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(AexusTokens.glassBorder, lineWidth: 0.75))
                    .shadow(color: Color.black.opacity(0.10), radius: 10, y: 4)
                    .padding(.bottom, 16)
                }
            }
            .contentShape(Rectangle())
            .clipped()
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        if isRegionCropMode {
                            marqueeStart = value.startLocation
                            marqueeCurrent = value.location
                        } else {
                            liveDragDelta = value.translation
                        }
                    }
                    .onEnded { value in
                        if isRegionCropMode {
                            if let start = marqueeStart {
                                let rect = CGRect(
                                    x: min(start.x, value.location.x),
                                    y: min(start.y, value.location.y),
                                    width: abs(value.location.x - start.x),
                                    height: abs(value.location.y - start.y)
                                )
                                commitRegionCrop(overlayRect: rect, in: imageFrame)
                            }
                            marqueeStart = nil
                            marqueeCurrent = nil
                            isRegionCropMode = false
                        } else {
                            panOffset.width += value.translation.width
                            panOffset.height += value.translation.height
                            liveDragDelta = .zero
                        }
                    }
            )
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { val in
                        liveMagnifyFactor = val
                    }
                    .onEnded { val in
                        controller.setZoom(min(5.0, max(0.25, controller.zoomScale * val)))
                        liveMagnifyFactor = 1.0
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation(StudyDesignTokens.microSpring) {
                    if abs(controller.zoomScale - 1.0) > 0.05 || panOffset != .zero {
                        controller.resetZoom()
                        panOffset = .zero
                    } else {
                        controller.setZoom(2.0)
                    }
                }
            }
        }
        .onChange(of: document.id) { _, _ in
            panOffset = .zero
            isRegionCropMode = false
        }
    }

    private var captionExcerptPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(StudyL10n.t("创建图文摘录卡片", "Create Image Excerpt Card"))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(StudyDesignTokens.primaryText)

            TextField(StudyL10n.t("卡片标题（如：核心架构图）", "Card title…"), text: $captionTitleDraft)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12.5))

            TextField(StudyL10n.t("批注或图解说明…", "Caption or note…"), text: $captionNoteDraft)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12.5))
                .onSubmit { commitFullImageExcerpt() }

            HStack {
                Spacer()
                Button(StudyL10n.t("取消", "Cancel")) {
                    isCaptionPopoverPresented = false
                }
                .buttonStyle(.plain)
                .foregroundStyle(StudyDesignTokens.secondaryText)

                Button(StudyL10n.t("添加到思维导图", "Add to Mind Map")) {
                    commitFullImageExcerpt()
                }
                .buttonStyle(.borderedProminent)
                .tint(accentColor)
            }
        }
        .padding(14)
        .frame(width: 290)
    }

    private func fittedImageSize(in viewport: CGSize) -> CGSize {
        let padW = max(120, viewport.width - 56)
        let padH = max(120, viewport.height - 96)
        let imgW = max(1, image.size.width)
        let imgH = max(1, image.size.height)
        let ratio = min(padW / imgW, padH / imgH)
        return CGSize(width: max(60, imgW * ratio), height: max(60, imgH * ratio))
    }

    private func commitRegionCrop(overlayRect: CGRect, in imageFrame: CGRect) {
        let norm = StudyPDFCoordinateMapper.normalizedRect(fromOverlayRect: overlayRect, in: imageFrame)
        guard norm.width >= 0.02, norm.height >= 0.02 else { return }
        let pngData = cropPNG(normalizedRect: norm)
        let savedPath = pngData.flatMap {
            StudyPDFCoordinateMapper.saveSnapshotPNG($0, documentId: document.id, pageIndex: 0, in: snapshotDirectoryURL)
        }
        let draft = StudyExcerptDraft(
            kind: .rectSnapshot,
            pageIndex: 0,
            rect: norm,
            quoteText: "",
            cardTitle: StudyL10n.t("图像局部摘录", "Image Region Excerpt"),
            commentText: "",
            colorHex: controller.activeHighlightColorHex,
            annotationStyle: .box,
            snapshotPNGData: pngData,
            snapshotImagePath: savedPath
        )
        onCreateExcerpt(draft)
    }

    private func commitFullImageExcerpt() {
        let title = captionTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = captionNoteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let pngData = cropPNG(normalizedRect: .fullPage)
        let savedPath = pngData.flatMap {
            StudyPDFCoordinateMapper.saveSnapshotPNG($0, documentId: document.id, pageIndex: 0, in: snapshotDirectoryURL)
        }
        let draft = StudyExcerptDraft(
            kind: .rectSnapshot,
            pageIndex: 0,
            rect: .fullPage,
            quoteText: note,
            cardTitle: title.isEmpty ? document.title : title,
            commentText: note,
            colorHex: controller.activeHighlightColorHex,
            annotationStyle: .box,
            snapshotPNGData: pngData,
            snapshotImagePath: savedPath
        )
        onCreateExcerpt(draft)
        isCaptionPopoverPresented = false
    }

    private func cropPNG(normalizedRect: StudyNormalizedRect) -> Data? {
        guard let cgImg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = CGFloat(cgImg.width)
        let h = CGFloat(cgImg.height)
        let cropRect = CGRect(
            x: max(0, CGFloat(normalizedRect.x) * w),
            y: max(0, CGFloat(normalizedRect.y) * h),
            width: max(8, CGFloat(normalizedRect.width) * w),
            height: max(8, CGFloat(normalizedRect.height) * h)
        ).intersection(CGRect(x: 0, y: 0, width: w, height: h))
        guard !cropRect.isEmpty, let cropped = cgImg.cropping(to: cropRect) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cropped)
        return rep.representation(using: .png, properties: [:])
    }
}
