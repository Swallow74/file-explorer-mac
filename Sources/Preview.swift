import SwiftUI
import AppKit
import Quartz
import AVFoundation
import ImageIO
import PDFKit

// MARK: - Live preview

/// Quick Look inside the window: PDFs scroll, video and audio play, text can
/// be selected — whatever the system, or an installed extension, can show.
struct QuickLookView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal) ?? QLPreviewView()
        view.autostarts = false
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        if (view.previewItem as? NSURL) as URL? != url { view.previewItem = url as NSURL }
    }

    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) { view.close() }
}

/// The item's preview with its name and vital details underneath.
struct PreviewCard: View {
    let item: FileItem
    /// Follows the selection with a short delay, so running down a list with
    /// the arrow keys does not start a preview for every file on the way.
    @State private var shown: URL?

    var body: some View {
        VStack(spacing: 10) {
            if item.isDirectory && !item.isPackage {
                ItemIcon(item: item, size: 128).frame(maxHeight: .infinity)
            } else if let shown {
                QuickLookView(url: shown).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Color.clear
            }
            VStack(spacing: 2) {
                Text(item.displayName).font(Win.body(12, weight: .semibold)).foregroundStyle(Win.text)
                    .lineLimit(2).multilineTextAlignment(.center)
                Text([item.typeName, item.isDirectory ? "" : FileItem.friendlySize(item.size)]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Win.body(11)).foregroundStyle(Win.textSecondary)
                Text(item.modifiedText).font(Win.body(11)).foregroundStyle(Win.textTertiary)
            }
        }
        .padding(12)
        .task(id: "\(item.id)|\(item.modified.timeIntervalSince1970)") {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            shown = item.url
        }
    }
}

struct PreviewPane: View {
    @ObservedObject var ex: Explorer
    @ObservedObject private var prefs = Prefs.shared

    var body: some View {
        HStack(spacing: 0) {
            SplitHandle(width: Binding(get: { CGFloat(prefs.previewWidth) }, set: { prefs.previewWidth = Double($0) }),
                        min: 220, max: 900, inverted: true)
            Group {
                if ex.selectedItems.count == 1, let item = ex.selectedItems.first, !ex.isInsideArchive {
                    PreviewCard(item: item)
                } else {
                    Text(tr("Select a file to preview."))
                        .font(Win.body(12)).foregroundStyle(Win.textTertiary).padding(16)
                }
            }
            .frame(width: CGFloat(prefs.previewWidth))
            .frame(maxHeight: .infinity)
        }
        .background(Win.sidebar)
    }
}

// MARK: - Media details

/// What a photo, a recording or a document says about itself.
enum MediaInfo {
    struct Field: Identifiable, Equatable { let label: String; let value: String; var id: String { label } }

    static func load(_ item: FileItem) async -> [Field] {
        switch item.kind {
        case .image: return image(item.url)
        case .video, .audio: return await media(item.url)
        case .pdf:
            guard let pages = PDFDocument(url: item.url)?.pageCount else { return [] }
            return [Field(label: tr("Pages"), value: "\(pages)")]
        default: return []
        }
    }

    private static func image(_ url: URL) -> [Field] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return [] }
        var out: [Field] = []
        if let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int {
            out.append(Field(label: tr("Dimensions"), value: "\(w) × \(h)"))
        }
        let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        if let raw = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy:MM:dd HH:mm:ss"
            out.append(Field(label: tr("Date taken"), value: f.date(from: raw).map(FileItem.winDate.string(from:)) ?? raw))
        }
        if let model = tiff[kCGImagePropertyTIFFModel] as? String {
            out.append(Field(label: tr("Camera"), value: model))
        }
        var shot: [String] = []
        if let n = exif[kCGImagePropertyExifFNumber] as? Double { shot.append("ƒ/\(n.formatted())") }
        if let t = exif[kCGImagePropertyExifExposureTime] as? Double, t > 0 {
            shot.append(t < 1 ? "1/\(Int((1 / t).rounded())) s" : "\(t.formatted()) s")
        }
        if let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first { shot.append("ISO \(iso)") }
        if !shot.isEmpty { out.append(Field(label: tr("Exposure"), value: shot.joined(separator: "  "))) }
        return out
    }

    private static func media(_ url: URL) async -> [Field] {
        let asset = AVURLAsset(url: url)
        var out: [Field] = []
        if let d = try? await asset.load(.duration), d.seconds.isFinite, d.seconds > 0 {
            let s = Int(d.seconds.rounded())
            out.append(Field(label: tr("Duration"), value: s >= 3600
                ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)))
        }
        var codecs: [String] = []
        for track in (try? await asset.load(.tracks)) ?? [] {
            if track.mediaType == .video, let size = try? await track.load(.naturalSize) {
                out.append(Field(label: tr("Dimensions"), value: "\(Int(abs(size.width))) × \(Int(abs(size.height)))"))
            }
            if let f = (try? await track.load(.formatDescriptions))?.first {
                let c = CMFormatDescriptionGetMediaSubType(f)
                let name = String(bytes: [24, 16, 8, 0].map { UInt8(c >> UInt32($0) & 0xff) }, encoding: .ascii) ?? ""
                codecs.append(name.trimmingCharacters(in: .whitespaces))
            }
        }
        if !codecs.isEmpty { out.append(Field(label: tr("Codec"), value: codecs.joined(separator: ", "))) }
        for m in (try? await asset.load(.commonMetadata)) ?? [] {
            guard let key = m.commonKey, let value = try? await m.load(.stringValue), !value.isEmpty else { continue }
            switch key {
            case .commonKeyTitle: out.append(Field(label: tr("Title"), value: value))
            case .commonKeyArtist: out.append(Field(label: tr("Artist"), value: value))
            case .commonKeyAlbumName: out.append(Field(label: tr("Album"), value: value))
            default: break
            }
        }
        // A file with several tracks of one kind would repeat a label.
        var seen = Set<String>()
        return out.filter { seen.insert($0.label).inserted }
    }
}

/// The media fields of one file, loaded when it is shown.
struct MediaFields<Row: View>: View {
    let item: FileItem
    @ViewBuilder let row: (String, String) -> Row
    @State private var fields: [MediaInfo.Field] = []

    var body: some View {
        // Never empty: a view with nothing in it does not run its task.
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 0)
            ForEach(fields) { row($0.label, $0.value) }
        }
        .task(id: item.id) {
            fields = []
            let item = item
            let found = await Task.detached(priority: .userInitiated) { await MediaInfo.load(item) }.value
            if !Task.isCancelled { fields = found }
        }
    }
}
