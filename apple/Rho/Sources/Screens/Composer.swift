import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The field a prompt is written in, with its attachments and one action:
/// the session screen's, and the start sheet's for a session's first
/// prompt.
struct Composer: View {
    /// What the composer's action does when tapped.
    struct Action {
        let enabled: Bool
        let run: @MainActor () -> Void
    }

    let hint: String
    @Binding var text: String
    let focus: FocusState<Bool>.Binding
    /// What the composer has attached, and its pickers' state.
    @Bindable var attachments: ComposerAttachments
    /// Why the session's runtime takes no attachments; nil when it does.
    var attachRefused: String? = nil
    /// Whether picking is off without a line, as while disconnected or a
    /// steer can take text alone.
    var attachDisabled = false
    /// The one control at the composer's trailing end.
    let action: ComposerAction

    // Scale the 30 pt action like a title, independently of the body text.
    @ScaledLayout(relativeTo: .title) private var layout

    private var glyph: CGFloat { layout[ComposerLayout.buttonGlyph] }

    /// The square each end control fills: the action's circle with the
    /// corner inset around it, never under the hit area. The field's end is
    /// rounded by half of it, so a centred control shares its corner's
    /// centre: inset alike from the bottom and its edge, and on one line
    /// from the top.
    private var end: CGFloat {
        max(Control.hitArea.points, glyph + layout[ComposerLayout.cornerInset] + layout[ComposerLayout.cornerInset])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: layout[Space.joined]) {
            attachmentStrip
            HStack(alignment: .bottom, spacing: layout[Space.joined]) {
                attachMenu
                PromptEditor(hint: hint, text: $text, focus: focus)
                    .frame(maxWidth: .infinity, minHeight: end, alignment: .leading)
                    .contentShape(.rect)
                    .onTapGesture { focus.wrappedValue = true }
                switch action {
                case let .busy(label):
                    ProgressView()
                        .frame(width: end, height: end)
                        .accessibilityLabel(label)
                case .send, .steer, .stop:
                    GlyphButton(action: action, glyph: glyph, end: end)
                }
            }
        }
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: cornerRadius, style: .circular))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("Composer bar")
        .photosPicker(
            isPresented: $attachments.pickingPhotos,
            selection: $attachments.photoSelection,
            matching: .images
        )
        .onChange(of: attachments.photoSelection) { _, selection in
            if !selection.isEmpty { attachments.loadPhotos() }
        }
        .fileImporter(
            isPresented: $attachments.pickingFiles,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case let .success(urls): attachments.loadFiles(urls)
            case .failure: attachments.problem = "The files couldn't be read"
            }
        }
        .sheet(isPresented: $attachments.takingPhoto) {
            CameraPicker { image in
                attachments.takingPhoto = false
                attachments.tookPhoto(image)
            }
        }
    }

    /// The end corner concentric with the control inside it.
    private var cornerRadius: CGFloat { end * ComposerLayout.endCornerRatio }

    private var attachMenu: some View {
        Menu {
            Button("Photos", systemImage: "photo.on.rectangle") { attachments.pickingPhotos = true }
            Button("Take Photo", systemImage: "camera") { attachments.takingPhoto = true }
                .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
            Button("Files", systemImage: "folder") { attachments.pickingFiles = true }
            PasteButton(supportedContentTypes: [.fileURL, .image]) { attachments.loadPasted($0) }
        } label: {
            Label("Attach", systemImage: "paperclip")
                .labelStyle(.iconOnly)
                .font(.body.weight(.regular))
                .imageScale(.medium)
                .foregroundStyle(attachRefused == nil && !attachDisabled ? Color.primary : Color(uiColor: .systemGray3))
                // The secondary leading control fills the same end square
                // as the action: its glyph is then centred on the corner's
                // centre, inset alike from the leading edge and the bottom.
                .frame(width: end, height: end)
                .contentShape(.rect)
        }
        .disabled(attachRefused != nil || attachDisabled)
        .accessibilityIdentifier("Attach")
    }

    @ViewBuilder private var attachmentStrip: some View {
        if !attachments.items.isEmpty || attachments.loading > 0 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: layout[Space.sibling]) {
                    ForEach(attachments.items) { attachment in
                        AttachmentChip(attachment: attachment, side: max(ComposerLayout.attachmentHeight.points, end)) {
                            attachments.remove(attachment.id)
                        }
                    }
                    if attachments.loading > 0 {
                        ProgressView()
                            .frame(width: Control.hitArea.points, height: Control.hitArea.points)
                            .accessibilityLabel("Attaching")
                    }
                }
            }
            .padding([.horizontal, .top], layout[ComposerLayout.cornerInset])
        }
        if let problem = attachments.problem ?? attachRefused {
            ProblemLabel(problem)
                .padding(.horizontal, layout[Space.paneInset])
                .padding(.top, layout[Space.paneInset])
        }
    }
}

/// The composer's one trailing control, by what it does.
enum ComposerAction {
    case send(Composer.Action)
    case steer(Composer.Action)
    case stop(Composer.Action)
    case busy(String)

    fileprivate var button: (title: String, symbol: String, tint: Color, control: Composer.Action)? {
        switch self {
        case let .send(control): ("Send", "arrow.up.circle.fill", .accentColor, control)
        case let .steer(control): ("Steer", "arrowshape.turn.up.right.circle.fill", .rhoWarning, control)
        case let .stop(control): ("Stop", "stop.circle.fill", .rhoDanger, control)
        case .busy: nil
        }
    }
}

/// One attachment above the field, with a remove control of the platform's
/// minimum hit area, separate from the picture preview.
private struct AttachmentChip: View {
    let attachment: PendingAttachment
    let side: CGFloat
    let remove: @MainActor () -> Void
    @ScaledLayout(relativeTo: .title) private var layout

    @Environment(\.displayScale) private var displayScale
    @State private var thumbnail: CGImage?
    @State private var viewing = false
    @State private var visible = false

    var body: some View {
        HStack(spacing: layout[Space.joined]) {
            content
            removeButton
        }
        .background(.fill.secondary, in: .rect(cornerRadius: Radius.content.points))
        .clipShape(.rect(cornerRadius: Radius.content.points))
        .onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
        .task(id: visible || viewing ? pixels : nil) {
            guard let data = attachment.preview else { return }
            guard visible || viewing else {
                thumbnail = nil
                return
            }
            let image = await Task.detached(priority: .userInitiated) { [pixels] in
                Pictures.decode(data, fitting: pixels)?.image
            }.value
            if !Task.isCancelled { thumbnail = image }
        }
    }

    private var removeButton: some View {
        Button(action: remove) {
            removeMark
                .padding(layout[ComposerLayout.attachmentRemoveInset])
                .frame(width: Control.hitArea.points, height: Control.hitArea.points)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove \(attachment.name)")
    }

    private var removeMark: some View {
        Image(systemName: "xmark.circle.fill")
            .font(.system(size: layout[ComposerLayout.attachmentRemoveGlyph]))
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, Color(uiColor: .systemGray))
    }

    private var pixels: Int { Int((side * displayScale).rounded(.up)) }

    @ViewBuilder private var content: some View {
        if let data = attachment.preview, let thumbnail {
            Button { viewing = true } label: {
                Image(decorative: thumbnail, scale: displayScale)
                    .resizable()
                    .scaledToFit()
                    .frame(width: side, height: side)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Preview \(attachment.name)")
            .fullScreenCover(isPresented: $viewing) {
                PictureViewer(name: attachment.name, preview: thumbnail, data: data)
            }
        } else if attachment.preview != nil {
            Text(attachment.name)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: side, height: side)
        } else {
            Label(attachment.name, systemImage: "doc.text")
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.leading, layout[Space.paneInset])
                .frame(maxWidth: layout[ComposerLayout.attachmentFileWidth], alignment: .leading)
        }
    }
}

/// The camera, since PhotosPicker only chooses from the library.
private struct CameraPicker: UIViewControllerRepresentable {
    let picked: @MainActor (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(picker: self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let controller = UIImagePickerController()
        controller.sourceType = .camera
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let picker: CameraPicker

        init(picker: CameraPicker) {
            self.picker = picker
        }

        func imagePickerController(
            _ controller: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage {
                picker.picked(image)
            } else {
                picker.dismiss()
            }
        }

        func imagePickerControllerDidCancel(_ controller: UIImagePickerController) {
            picker.dismiss()
        }
    }
}

/// A single button so the symbol can change without replacing the hit target.
private struct GlyphButton: View {
    let action: ComposerAction
    let glyph: CGFloat
    let end: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let button = action.button {
            Button(action: button.control.run) {
                Label(button.title, systemImage: button.symbol)
                    .labelStyle(.iconOnly)
                    .font(.system(size: glyph))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, button.control.enabled ? button.tint : Color(uiColor: .systemGray3))
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .animation(reduceMotion ? nil : .snappy, value: button.symbol)
                    .frame(width: end, height: end)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(!button.control.enabled)
        }
    }
}
