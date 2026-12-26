import RhoMobileCore
import SwiftUI

/// What a `ui` call shows in the transcript: the session's surface `id`,
/// an A2UI form or card, drawn under the latest call that showed it. The
/// core keeps what the person enters (`Store.edit`); a button that sends
/// it to the session waits for the daemon's answer (`Store.press`).
struct SurfaceView: View {
    let key: SessionKey
    let id: String
    /// The call whose row this is.
    let call: String
    @State private var pressing: SurfaceTarget?
    /// Why the last press failed, in rho's words, until the next.
    @State private var problem: String?
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL
    @FocusedValue(\.surfaceFieldFocus) private var fieldFocus

    var body: some View {
        if let surface = store.surfaces[key]?[id], surface.call == call {
            let form = SurfaceForm(
                surface: surface, canSend: store.sendsSurfaces(of: key), pressing: pressing, problem: problem,
                edit: { target, edit in store.edit(key, surface: id, target, edit) }, press: press
            )
            VStack(alignment: .leading) {
                if let root = surface.root { SurfaceNodeView(node: root, form: form, stretches: true) }
                SurfaceNotes(form: form)
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("surface-\(id)")
        }
    }

    private func press(_ button: SurfaceButton) {
        problem = nil
        if button.sends {
            fieldFocus?.wrappedValue = false
            pressing = button.target
        }
        Task {
            do {
                for link in try await store.press(key, surface: id, button.target) {
                    if let url = URL(string: link) { openURL(url) }
                }
            } catch {
                problem = store.words(of: error)
            }
            if pressing == button.target { pressing = nil }
        }
    }
}

/// A surface as its parts draw it, and what they do to it.
struct SurfaceForm {
    let surface: Surface
    /// Whether the session takes what a button sends now.
    let canSend: Bool
    /// The button whose action is on its way.
    let pressing: SurfaceTarget?
    let problem: String?
    let edit: (SurfaceTarget, SurfaceEdit) -> Void
    let press: (SurfaceButton) -> Void
}

/// What a surface says under what it shows: the parts it couldn't read,
/// that the session no longer has it, and why a press failed.
private struct SurfaceNotes: View {
    let form: SurfaceForm

    var body: some View {
        Group {
            if !form.surface.refused.isEmpty {
                Text("Unsupported form elements: \(form.surface.refused.joined(separator: " "))")
            }
            if let said = form.surface.stale { Text("Form closed: \(said)") }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        if let problem = form.problem { ProblemLabel(problem) }
    }
}

/// One node of a surface, and all under it.
struct SurfaceNodeView: View {
    let node: SurfaceNode
    let form: SurfaceForm
    /// Whether a button here is as wide as its column.
    var stretches = false
    @ScaledLayout private var layout

    var body: some View {
        switch node {
        case let .text(text, caption):
            if caption {
                Markdown(text: text).font(.footnote).foregroundStyle(.secondary)
            } else {
                Markdown(text: text)
            }
        case let .icon(name):
            SurfaceIcon(name: name ?? "")
        case let .picture(image, description, fit, size):
            SurfacePicture(image: image, name: description, fit: fit, size: size)
        case let .media(kind, name, link):
            SurfaceMediaChip(kind: kind, name: name, link: link)
        case let .divider(vertical):
            if vertical {
                Rectangle()
                    .fill(.separator)
                    .frame(width: Stroke.hairline.points)
                    .frame(minHeight: layout[SurfaceLayout.uprightDivider])
                    .accessibilityHidden(true)
            } else {
                Divider()
            }
        case let .row(children, justify, align):
            SurfaceRowLayout(
                justify: justify, align: align, spacing: layout[Space.sibling]
            ) {
                ForEach(children.indices, id: \.self) { ix in
                    SurfaceNodeView(node: children[ix].node, form: form)
                        .layoutValue(key: SurfaceRowPart.self, value: children[ix].part(layout))
                }
            }
        case let .column(children, align):
            VStack(alignment: align.horizontal, spacing: layout[Space.group]) {
                ForEach(children.indices, id: \.self) { ix in
                    SurfaceNodeView(node: children[ix], form: form, stretches: align == .stretch)
                }
            }
            .frame(maxWidth: .infinity, alignment: Alignment(horizontal: align.horizontal, vertical: .center))
        case let .card(child):
            SurfaceNodeView(node: child, form: form, stretches: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(layout[CardLayout.inset])
                .containerShape(.rect(cornerRadius: Radius.card.points))
                .background(.fill.quaternary, in: .rect(cornerRadius: Radius.card.points))
                .frame(maxWidth: layout[SurfaceLayout.cardMaxWidth], alignment: .leading)
        case let .tabs(target, titles, selected, body):
            VStack(alignment: .leading, spacing: layout[Space.group]) {
                SurfaceTabs(titles: titles, selected: selected) { form.edit(target, .tab(tab: $0)) }
                if let body {
                    SurfaceNodeView(node: body, form: form, stretches: true)
                        // Another tab's fields keep no focus or text here.
                        .id(selected)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case let .collapsible(title, icon, open, actions, content):
            SurfaceCollapsible(title: title, icon: icon, initialOpen: open, actions: actions, content: content, form: form)
        case let .modal(label, name, content):
            SurfaceModal(label: label, name: name, content: content, form: form, stretches: stretches)
        case let .button(button):
            SurfaceButtonView(button: button, form: form, stretches: stretches)
        case let .checkBox(input, checked):
            SurfaceInputView(input: input, showsLabel: false) {
                Toggle(input.label, isOn: Binding { checked } set: { form.edit(input.target, .checked(checked: $0)) })
                    .tint(Color.rhoAccent)
                    .frame(minHeight: Control.hitArea.points)
                    .accessibilityLabel(input.accessibleName, isEnabled: !input.accessibleName.isEmpty)
            }
        case let .field(field):
            SurfaceTextField(field: field) { form.edit(field.input.target, .text(text: $0)) }
        case let .moment(input, kind, value):
            SurfaceMomentField(input: input, kind: kind, value: value) { form.edit(input.target, .moment(moment: $0)) }
        case let .choices(input, options, style):
            SurfaceChoices(input: input, options: options, style: style) { form.edit(input.target, .option(option: $0)) }
        case let .slider(input, value, min, max, step):
            SurfaceSlider(input: input, value: value, range: min ... max, step: step) {
                form.edit(input.target, .slid(value: $0))
            }
        case let .placeholder(text):
            Text(text).font(.footnote).foregroundStyle(.secondary)
        }
    }
}

private extension SurfaceChild {
    func part(_ layout: LayoutScale) -> SurfaceRowPart.Width {
        if case .divider(vertical: true) = node { return .stands }
        return switch width {
        case .own: .own
        case let .fills(share, moment):
            .fills(share, least: layout[moment ? SurfaceLayout.leastMoment : SurfaceLayout.leastFill])
        }
    }
}

private extension Align {
    var horizontal: HorizontalAlignment {
        switch self {
        case .start, .stretch: .leading
        case .center: .center
        case .end: .trailing
        }
    }
}

/// A surface's tabs: segments, or a menu where their titles don't fit.
private struct SurfaceTabs: View {
    let titles: [String]
    let selected: UInt32
    let pick: (UInt32) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            picker.pickerStyle(.segmented)
            picker.pickerStyle(.menu)
        }
    }

    private var picker: some View {
        Picker("Tab", selection: Binding { selected } set: { pick($0) }) {
            ForEach(titles.indices, id: \.self) { ix in
                Text(titles[ix]).tag(UInt32(ix))
            }
        }
        .labelsHidden()
    }
}

/// What a surface's button shows: its icon and its text.
private struct SurfaceLabelView: View {
    let label: SurfaceLabel
    let stretches: Bool

    var body: some View {
        HStack {
            if let icon = label.icon { SurfaceIcon(name: icon) }
            if !label.text.isEmpty {
                Text(label.text)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: stretches ? .infinity : nil)
    }
}

private struct SurfaceButtonView: View {
    let button: SurfaceButton
    let form: SurfaceForm
    let stretches: Bool
    @ScaledLayout private var layout

    var body: some View {
        VStack(alignment: .leading, spacing: layout[Space.part]) {
            styled
                .controlSize(.large)
                .disabled(!button.enabled || (button.sends && (!form.canSend || form.pressing != nil)))
                .accessibilityLabel(button.accessibleName, isEnabled: !button.accessibleName.isEmpty)
            SurfaceFailures(failures: button.failures)
        }
    }

    @ViewBuilder private var styled: some View {
        let sending = form.pressing == button.target
        let plain = Button { form.press(button) } label: {
            SurfaceLabelView(label: button.label, stretches: stretches)
                .opacity(sending ? 0 : 1)
                .overlay { if sending { ProgressView() } }
        }
        switch button.variant {
        case .primary: plain.buttonStyle(.borderedProminent)
        case .default: plain.buttonStyle(.bordered)
        case .borderless: plain.buttonStyle(.borderless).frame(minHeight: Control.hitArea.points)
        }
    }
}

/// A collapsible section with a toggleable header, optional always-visible
/// actions beside the title, and content revealed when open.
private struct SurfaceCollapsible: View {
    let title: String
    let icon: String?
    let actions: [SurfaceNode]
    let content: SurfaceNode?
    let form: SurfaceForm
    @State private var open: Bool
    @ScaledLayout private var layout

    init(
        title: String,
        icon: String?,
        initialOpen: Bool,
        actions: [SurfaceNode],
        content: SurfaceNode?,
        form: SurfaceForm
    ) {
        self.title = title
        self.icon = icon
        self.actions = actions
        self.content = content
        self.form = form
        _open = State(initialValue: initialOpen)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: layout[Space.sibling]) {
            HStack(spacing: layout[Space.compact]) {
                Button {
                    withAnimation(.snappy) { open.toggle() }
                } label: {
                    HStack(spacing: layout[Space.compact]) {
                        Chevron(open: open)
                        if let icon {
                            SurfaceIcon(name: icon)
                        }
                        Markdown(text: title)
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(.rect)
                    .frame(minHeight: Control.hitArea.points)
                }
                .buttonStyle(.plain)
                .disabled(content == nil)
                ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                    SurfaceNodeView(node: action, form: form)
                }
            }
            if open, let content {
                SurfaceNodeView(node: content, form: form, stretches: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A button that opens more of the surface in a sheet, which stands as the
/// surface does while it is up.
private struct SurfaceModal: View {
    let label: SurfaceLabel
    let name: String
    let content: SurfaceNode?
    let form: SurfaceForm
    let stretches: Bool
    @State private var open = false

    var body: some View {
        Button { open = true } label: { SurfaceLabelView(label: label, stretches: stretches) }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(content == nil)
            .accessibilityLabel(name, isEnabled: !name.isEmpty)
            .sheet(isPresented: $open) {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading) {
                            if let content { SurfaceNodeView(node: content, form: form, stretches: true) }
                            SurfaceNotes(form: form)
                        }
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                    }
                    .navigationTitle(label.text.isEmpty ? name : label.text)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close", systemImage: "xmark") { open = false }
                        }
                    }
                }
                // The transcript's full screen view can't open over a sheet.
                .environment(\.surfacePicturesOpen, false)
            }
    }
}

extension EnvironmentValues {
    /// Whether a tap on a surface's picture opens it full screen.
    @Entry var surfacePicturesOpen = true
}

/// A picture the surface carries, in the box its size names.
private struct SurfacePicture: View {
    let image: ImageRef
    let name: String
    let fit: ImageFit
    let size: ImageSize
    @State private var load: Pictures.Load?
    @Environment(\.pictureSource) private var source
    @Environment(\.surfacePicturesOpen) private var opens
    @ScaledLayout private var layout

    var body: some View {
        if let source {
            let key = source.key(image)
            let title = name.isEmpty ? "Image" : name
            framed
                .contentShape(.rect)
                .onTapGesture { if zooms || unread { source.pictures.tapped(key, name: title) } }
                .accessibilityElement()
                .accessibilityLabel(title)
                .accessibilityValue(why ?? "")
                .accessibilityAddTraits(zooms || unread ? [.isImage, .isButton] : .isImage)
                .task(id: TaskID(key: key, retries: source.pictures.retries[key.session] ?? 0)) {
                    load = await source.pictures.load(key)
                }
        }
    }

    /// What reads it again, as a transcript's tile is.
    private struct TaskID: Hashable {
        let key: PictureKey
        let retries: Int
    }

    /// Whether a tap reads it again.
    private var unread: Bool {
        if case .unread = load { true } else { false }
    }

    private var why: String? {
        switch load {
        case let .refused(why)?, let .unread(why)?: why
        case .shown?, nil: nil
        }
    }

    /// Whether a tap shows more than the box does.
    private var zooms: Bool {
        guard opens, case .shown = load else { return false }
        return size != .icon && size != .avatar
    }

    @ViewBuilder private var framed: some View {
        let (wide, height) = size.box
        let width = wide.map { layout[$0] }
        let box = drawn
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(height: layout[height])
            .frame(idealWidth: width, maxWidth: width ?? .infinity)
        if size == .avatar {
            box.clipShape(.circle)
        } else {
            box.clipShape(.rect(cornerRadius: size == .icon ? Radius.ruleEnd.points : Radius.content.points))
        }
    }

    @ViewBuilder private var drawn: some View {
        switch load {
        case let .shown(thumbnail)?:
            let own = Image(decorative: thumbnail.image, scale: 1)
            let whole = own.resizable().scaledToFit()
            switch fit {
            case .contain: whole
            // Over the box, not in it: what covers it is larger, and would
            // size it.
            case .cover: Color.clear.overlay { own.resizable().scaledToFill() }
            case .fill: own.resizable()
            case .none: Color.clear.overlay { own }
            case .scaleDown: ViewThatFits { own; whole }
            }
        case let .refused(why)?, let .unread(why)?:
            if size == .icon || size == .avatar {
                Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary)
            } else {
                PictureProblem(name: name.isEmpty ? "Image" : name, why: why).background(.fill.quaternary)
            }
        case nil:
            Rectangle().fill(.fill.quaternary)
        }
    }
}

private extension ImageSize {
    /// Its picture's box; no width is the surface's own.
    var box: (width: LayoutLength?, height: LayoutLength) {
        switch self {
        case .icon: (SurfaceLayout.iconSide, SurfaceLayout.iconSide)
        case .avatar: (SurfaceLayout.avatarSide, SurfaceLayout.avatarSide)
        case .smallFeature: (SurfaceLayout.smallWidth, SurfaceLayout.smallHeight)
        case .mediumFeature: (SurfaceLayout.mediumWidth, SurfaceLayout.mediumHeight)
        case .largeFeature: (SurfaceLayout.largeWidth, SurfaceLayout.largeHeight)
        case .header: (nil, SurfaceLayout.mediumHeight)
        }
    }
}

/// Media the app names and doesn't load, which nobody asked for: a tap
/// opens its web link.
private struct SurfaceMediaChip: View {
    let kind: MediaKind
    let name: String
    let link: String?

    var body: some View {
        let label = Label(name, systemImage: symbol)
        if let url = link.flatMap(URL.init(string:)) {
            Link(destination: url) { label }.buttonStyle(.bordered)
        } else {
            label.foregroundStyle(.secondary).frame(minHeight: Control.hitArea.points)
        }
    }

    private var symbol: String {
        switch kind {
        case .image: "photo"
        case .video: "film"
        case .audio: "music.note"
        }
    }
}

/// An icon of the A2UI catalog, as the system's symbol for it; a dashed
/// square for one it has none for.
private struct SurfaceIcon: View {
    let name: String

    var body: some View {
        Image(systemName: Self.symbols[name] ?? "square.dashed").accessibilityHidden(true)
    }

    private static let symbols = [
        "accountCircle": "person.crop.circle", "add": "plus", "arrowBack": "arrow.left", "arrowForward": "arrow.right",
        "attachFile": "paperclip", "calendarToday": "calendar", "call": "phone", "camera": "camera", "check": "checkmark",
        "close": "xmark", "delete": "trash", "download": "arrow.down.circle", "edit": "pencil", "error": "exclamationmark.circle",
        "event": "calendar.badge.clock", "fastForward": "forward", "favorite": "heart", "favoriteOff": "heart.slash",
        "folder": "folder", "help": "questionmark.circle", "home": "house", "info": "info.circle",
        "locationOn": "mappin.and.ellipse", "lock": "lock", "lockOpen": "lock.open", "mail": "envelope",
        "menu": "line.3.horizontal", "moreHoriz": "ellipsis", "moreVert": "ellipsis", "notifications": "bell",
        "notificationsOff": "bell.slash", "pause": "pause", "payment": "creditcard", "person": "person", "phone": "phone",
        "photo": "photo", "play": "play", "print": "printer", "refresh": "arrow.clockwise", "rewind": "backward",
        "search": "magnifyingglass", "send": "paperplane", "settings": "gearshape", "share": "square.and.arrow.up",
        "shoppingCart": "cart", "skipNext": "forward.end", "skipPrevious": "backward.end", "star": "star",
        "starHalf": "star.leadinghalf.filled", "starOff": "star.slash", "stop": "stop", "upload": "arrow.up.circle",
        "visibility": "eye", "visibilityOff": "eye.slash", "volumeDown": "speaker.wave.1", "volumeMute": "speaker",
        "volumeOff": "speaker.slash", "volumeUp": "speaker.wave.3", "warning": "exclamationmark.triangle",
    ]
}
