import RhoMobileCore
import SwiftUI

extension FocusedValues {
    /// The surface's field the keyboard is up for.
    @Entry var surfaceFieldFocus: FocusState<Bool>.Binding?
}

/// The checks of a surface's control that fail.
struct SurfaceFailures: View {
    let failures: [SurfaceFailure]

    var body: some View {
        ForEach(failures.indices, id: \.self) { ix in
            Text(failures[ix].message)
                .font(.footnote)
                .foregroundStyle(failures[ix].blocks ? Color.rhoDanger : Color.rhoWarning)
        }
    }
}

/// A surface's input under its label, over its checks that fail.
struct SurfaceInputView<Content: View>: View {
    let input: SurfaceInput
    /// Whether its label shows above it, not in it.
    var showsLabel = true
    /// Whether what it holds says its name to VoiceOver itself.
    var namesItself = true
    @ViewBuilder let content: Content
    @ScaledLayout private var layout

    var body: some View {
        VStack(alignment: .leading, spacing: layout[Space.part]) {
            if showsLabel, !input.label.isEmpty {
                Text(input.label).fontWeight(.medium).accessibilityHidden(namesItself)
            }
            content.disabled(!input.editable)
            SurfaceFailures(failures: input.failures)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A text field. Its text is the core's, which answers each edit at once.
struct SurfaceTextField: View {
    let field: SurfaceField
    let edit: (String) -> Void
    @FocusState private var typing: Bool

    var body: some View {
        SurfaceInputView(input: field.input) {
            control
                .focused($typing)
                .focusedValue(\.surfaceFieldFocus, $typing)
                .accessibilityLabel(field.input.accessibleName, isEnabled: !field.input.accessibleName.isEmpty)
                .fieldBox(focus: $typing)
        }
    }

    @ViewBuilder private var control: some View {
        // A field that gains or loses focus writes its text again.
        let text = Binding { field.value } set: { if $0 != field.value { edit($0) } }
        switch field.kind {
        case .short:
            // Often a name, a branch or a path, which goes as typed.
            TextField(field.placeholder, text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
        case .number:
            // The number pads have no minus sign, and no Return to close them.
            TextField(field.placeholder, text: text)
                .keyboardType(.numbersAndPunctuation)
                .submitLabel(.done)
        case .obscured:
            SecureField(field.placeholder, text: text)
                .textContentType(.password)
                .submitLabel(.done)
        case .long:
            TextField(field.placeholder, text: text, axis: .vertical).lineLimit(3 ... 10)
        }
    }
}

/// A date, a time, or both. An empty one is a button, as the system's
/// picker always holds a date.
struct SurfaceMomentField: View {
    let input: SurfaceInput
    let kind: SurfaceMomentKind
    let value: SurfaceMoment?
    let edit: (SurfaceMoment?) -> Void

    var body: some View {
        SurfaceInputView(input: input) {
            HStack {
                if let value {
                    DatePicker(
                        input.accessibleName,
                        selection: Binding { value.date } set: { date in
                            let picked = SurfaceMoment(date, in: SurfaceMoment.calendar)
                            if picked != value { edit(picked) }
                        },
                        displayedComponents: components
                    )
                    .labelsHidden()
                    .environment(\.calendar, SurfaceMoment.calendar)
                    .environment(\.timeZone, SurfaceMoment.calendar.timeZone)
                    Button("Clear", systemImage: "xmark.circle.fill") { edit(nil) }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.secondary)
                        .frame(minWidth: Control.hitArea.points, minHeight: Control.hitArea.points)
                        .contentShape(.rect)
                } else {
                    Button("Choose", systemImage: kind == .time ? "clock" : "calendar") {
                        edit(SurfaceMoment(.now, in: Calendar(identifier: .gregorian)))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .accessibilityLabel("Choose \(input.accessibleName)")
                }
            }
        }
    }

    private var components: DatePickerComponents {
        switch kind {
        case .date: .date
        case .time: .hourAndMinute
        case .dateTime: [.date, .hourAndMinute]
        }
    }
}

private extension SurfaceMoment {
    /// A moment names no time zone: its picker works in one with no
    /// daylight saving, where every time of every day exists.
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    /// `date` as `calendar` reads it.
    init(_ date: Date, in calendar: Calendar) {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        self.init(
            year: Int16(clamping: parts.year ?? 1970), month: Int8(clamping: parts.month ?? 1),
            day: Int8(clamping: parts.day ?? 1), hour: Int8(clamping: parts.hour ?? 0),
            minute: Int8(clamping: parts.minute ?? 0)
        )
    }

    var date: Date {
        let parts = DateComponents(year: Int(year), month: Int(month), day: Int(day), hour: Int(hour), minute: Int(minute))
        return Self.calendar.date(from: parts) ?? .now
    }
}

/// A choice among options: rows that check, or chips.
struct SurfaceChoices: View {
    let input: SurfaceInput
    let options: [SurfaceOption]
    let style: ChoiceStyle
    let pick: (UInt32) -> Void
    @ScaledLayout private var layout

    var body: some View {
        SurfaceInputView(input: input, namesItself: false) {
            switch style {
            case .chips, .oneChip:
                SurfaceRowLayout(
                    justify: .start, align: .center, spacing: layout[Space.sibling], leastFill: layout[SurfaceLayout.leastFill]
                ) {
                    ForEach(options.indices, id: \.self) { chip($0) }
                }
            case .radios, .checkboxes:
                VStack(alignment: .leading, spacing: Space.joined.points) {
                    ForEach(options.indices, id: \.self) { row($0) }
                }
            }
        }
    }

    private func chip(_ ix: Int) -> some View {
        let on = options[ix].selected
        return Button(options[ix].label) { pick(UInt32(ix)) }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(on ? Color.rhoAccent : Color.secondary)
            .frame(minHeight: Control.hitArea.points)
            .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func row(_ ix: Int) -> some View {
        let on = options[ix].selected
        let symbol = style == .checkboxes
            ? (on ? "checkmark.square.fill" : "square")
            : (on ? "largecircle.fill.circle" : "circle")
        return Button { pick(UInt32(ix)) } label: {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: symbol)
                    .foregroundStyle(on && input.editable ? Color.rhoAccent : Color.secondary)
                    .accessibilityHidden(true)
                Text(options[ix].label).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, minHeight: Control.hitArea.points, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(style == .checkboxes ? "Multiple choice" : "Single choice")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A slider beside its value. The core takes it to the nearest step.
struct SurfaceSlider: View {
    let input: SurfaceInput
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let edit: (Double) -> Void

    var body: some View {
        SurfaceInputView(input: input) {
            HStack {
                slider.accessibilityLabel(input.accessibleName, isEnabled: !input.accessibleName.isEmpty)
                Text(value.formatted(.number.grouping(.never).precision(.fractionLength(0 ... 6))))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: Control.hitArea.points)
        }
    }

    @ViewBuilder private var slider: some View {
        let slid = Binding { value } set: { if $0 != value { edit($0) } }
        let length = range.upperBound - range.lowerBound
        if length <= 0 {
            Slider(value: .constant(0)).disabled(true)
        } else if length / step <= 10 {
            // VoiceOver moves a slider by a tenth of its length unless told
            // its step, which would leave a step longer than that where it is.
            Slider(value: slid, in: range, step: Swift.min(step, length))
        } else {
            Slider(value: slid, in: range)
        }
    }
}
