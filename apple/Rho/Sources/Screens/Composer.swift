import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The field a prompt is written in, with its attachments and buttons:
/// the session screen's, and the start sheet's for a session's first
/// prompt.
struct Composer: View {
    /// One of the composer's buttons.
    struct Action {
        let title: String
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
    /// Whether picking is off without a line, as while a steer can take
    /// text alone.
    var attachDisabled = false
    /// Stops the running turn; none while no turn runs.
    var stop: Action?
    /// Sends the text; none hides it.
    var send: Action?
    /// What is under way in place of Send, as "Sending".
    var busy: String?

    @ScaledLayout(relativeTo: .body) private var layout

    private var glyph: CGFloat { layout[ComposerLayout.buttonGlyph] }

    /// The square the last button fills: its circle with the corner inset
    /// around it, never under the hit area. The field's end is rounded by
    /// half of it, so that circle shares its corner's centre: inset alike
    /// from the bottom and the trailing edge, and on one line from the top.
    private var end: CGFloat {
        max(Control.hitArea.points, glyph + layout[ComposerLayout.cornerInset] + layout[ComposerLayout.cornerInset])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: layout[Space.joined]) {
            attachmentStrip
            HStack(alignment: .bottom, spacing: layout[Space.joined]) {
                attachMenu
                WrappingField(hint: hint, text: $text, lines: 1 ... 6, focus: focus, identifier: "Composer")
                    .padding(.leading, layout[Space.sibling])
                    .padding(.trailing, layout[Space.sibling])
                    .padding(.vertical, layout[ComposerLayout.textVertical])
                    .frame(maxWidth: .infinity, minHeight: end, alignment: .leading)
                    .contentShape(.rect)
                    .onTapGesture { focus.wrappedValue = true }
                if let stop {
                    // Last, it fills the end as Send does; before Send or the
                    // spinner, it is as tall but only as wide as its circle, so
                    // the field keeps its width at AX sizes.
                    let last = send == nil && busy == nil
                    GlyphButton(
                        title: stop.title, symbol: "stop.circle.fill", tint: .rhoDanger, glyph: glyph,
                        target: CGSize(width: last ? end : max(Control.hitArea.points, glyph), height: end), action: stop.run
                    )
                    .disabled(!stop.enabled)
                }
                if let busy {
                    ProgressView()
                        .frame(width: end, height: end)
                        .accessibilityLabel(busy)
                } else if let send {
                    GlyphButton(
                        title: send.title, symbol: "arrow.up.circle.fill", tint: .accentColor, glyph: glyph,
                        target: CGSize(width: end, height: end), action: send.run
                    )
                    .disabled(!send.enabled)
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

    /// The end corner concentric with the circular button inside it.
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
                .font(.title3)
                .foregroundStyle(attachRefused == nil && !attachDisabled ? Color.accentColor : Color(uiColor: .systemGray3))
                // A secondary leading control keeps its fixed touch width:
                // scaling it with the end would crowd Stop and Steer out at
                // accessibility text sizes.
                .frame(width: Control.hitArea.points, height: end)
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
                        AttachmentChip(attachment: attachment) { attachments.remove(attachment.id) }
                    }
                    if attachments.loading > 0 {
                        ProgressView()
                            .frame(width: Control.hitArea.points, height: Control.hitArea.points)
                            .accessibilityLabel("Attaching")
                    }
                }
                .padding(.horizontal, layout[Space.paneInset])
            }
            .padding(.top, layout[Space.paneInset])
        }
        if let problem = attachments.problem ?? attachRefused {
            ProblemLabel(problem)
                .padding(.horizontal, layout[Space.paneInset])
                .padding(.top, layout[Space.paneInset])
        }
    }
}

/// One attachment above the field, with a remove control of the platform's
/// minimum hit area. The picture itself has no action.
private struct AttachmentChip: View {
    let attachment: PendingAttachment
    let remove: @MainActor () -> Void
    @ScaledLayout(relativeTo: .body) private var layout

    private var width: LayoutLength {
        attachment.preview == nil ? ComposerLayout.attachmentFileWidth : ComposerLayout.attachmentHeight
    }

    var body: some View {
        content
            .frame(minHeight: layout[ComposerLayout.attachmentHeight])
            .frame(maxWidth: layout[width], alignment: .leading)
            .background(.fill.secondary, in: .rect(cornerRadius: Radius.content.points))
            .clipShape(.rect(cornerRadius: Radius.content.points))
    }

    private func removeButton(alignment: Alignment) -> some View {
        Button(action: remove) {
            removeMark
                .padding(layout[ComposerLayout.attachmentRemoveInset])
                .frame(width: Control.hitArea.points, height: Control.hitArea.points, alignment: alignment)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove \(attachment.name)")
    }

    /// The remove affordance. Its size is fixed while its hit area is the
    /// control's, so it does not cover more of the picture as text grows.
    private var removeMark: some View {
        Image(systemName: "xmark.circle.fill")
            .font(.system(size: layout[ComposerLayout.attachmentRemoveGlyph]))
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, Color(uiColor: .systemGray))
    }

    @ViewBuilder private var content: some View {
        if let preview = attachment.preview, let image = UIImage(data: preview) {
            ZStack(alignment: .topTrailing) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(
                        width: layout[ComposerLayout.attachmentHeight],
                        height: layout[ComposerLayout.attachmentHeight]
                    )
                    .clipped()
                removeButton(alignment: .topTrailing)
            }
        } else {
            HStack(spacing: layout[Space.sibling]) {
                Image(systemName: "doc.text")
                    .foregroundStyle(Color.accentColor)
                Text(attachment.name)
                    .font(.caption)
                    .lineLimit(1)
                removeButton(alignment: .trailing)
            }
            .padding(.horizontal, layout[Space.paneInset])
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

/// A composer's round button: a filled circle `glyph` across, centred in
/// its `target`. Gray while it can't be pressed.
private struct GlyphButton: View {
    let title: String
    /// A filled circle's symbol, such as `arrow.up.circle.fill`.
    let symbol: String
    let tint: Color
    let glyph: CGFloat
    let target: CGSize
    let action: @MainActor () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            // The target is the label's: the frame inside it.
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.system(size: glyph))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, enabled ? tint : Color(uiColor: .systemGray3))
                .frame(width: target.width, height: target.height)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
