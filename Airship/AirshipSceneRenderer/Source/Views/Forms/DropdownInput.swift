/* Copyright Airship and Contributors */

import Combine
import Foundation
import SwiftUI
@_spi(AirshipInternal) import AirshipBasement

/// A single-selection input that lists its options in a drop down menu.
///
/// The selection is reported to the form as a radio value, so state actions,
/// attributes and payloads behave the same as they do for a radio input controller.
struct DropdownInput: View {
    private let info: ThomasViewInfo.DropdownInput
    private let constraints: ViewConstraints

    @Environment(\.pageIdentifier) private var pageID
    @Environment(\.thomasSelectorEnvironment) private var selectorEnvironment
    @Environment(\.thomasAssociatedLabelResolver) private var associatedLabelResolver

    @EnvironmentObject private var formDataCollector: ThomasFormDataCollector
    @EnvironmentObject private var formState: ThomasFormState
    @EnvironmentObject private var thomasState: ThomasState
    @EnvironmentObject private var validatableHelper: ValidatableHelper
    @EnvironmentObject private var thomasEnvironment: ThomasEnvironment

    @StateObject private var viewModel = ViewModel()
    @State private var showOptions = false

    init(info: ThomasViewInfo.DropdownInput, constraints: ViewConstraints) {
        self.info = info
        self.constraints = constraints
    }

    private var associatedLabel: String? {
        associatedLabelResolver?.labelFor(
            identifier: info.properties.identifier,
            viewType: .dropdownInput,
            thomasState: thomasState
        )
    }

    /// The options in the order they are shown: the shuffle, if any, then by `order`.
    ///
    /// A `preset` list comes from the bundled lists until a host can resolve it, so an unknown
    /// preset name has no options.
    private var options: [ThomasViewInfo.DropdownInput.Option] {
        let options: [ThomasViewInfo.DropdownInput.Option]
        switch info.properties.options {
        case .default(let inline): options = inline
        case .preset(let name): options = DropdownOptionPresets.options(named: name) ?? []
        }
        let base = info.properties.randomizeOptions == true
            ? thomasEnvironment.shuffledOrder(count: options.count, identifier: info.properties.identifier)
            : Array(options.indices)
        return ItemOrder.sorted(base, orders: options.map { $0.order.map(Double.init) }).map { options[$0] }
    }

    private func resolvedLabel(_ option: ThomasViewInfo.DropdownInput.Option) -> String {
        option.resolvedLabel(localizer: thomasEnvironment.extensions.localizer)
    }

    /// Whether a content description or an associated label names the control.
    private var hasAccessibilityLabel: Bool {
        associatedLabel != nil || thomasEnvironment.resolveContentDescription(for: info.accessible) != nil
    }

    /// The placeholder is a selectable row that clears the answer, so only an optional dropdown
    /// has it.
    private var showsPlaceholderRow: Bool {
        info.properties.placeholder != nil && info.validation.isRequired != true
    }

    private var selectedOption: ThomasViewInfo.DropdownInput.Option? {
        viewModel.selected
    }

    private var displayText: String {
        selectedOption.map(resolvedLabel) ?? info.properties.placeholder ?? ""
    }

    private var displayAppearance: ThomasTextAppearance {
        var appearance = info.properties.textAppearance
        if selectedOption == nil, let placeHolderColor = appearance.placeHolderColor {
            appearance.color = placeHolderColor
        }
        return appearance
    }

    private var fontSize: Double {
        AirshipFont.scaledSize(info.properties.textAppearance.fontSize)
    }

    @ViewBuilder
    private var optionButtons: some View {
        if showsPlaceholderRow, let placeholder = info.properties.placeholder {
            Button {
                userSelected(nil)
            } label: {
                if selectedOption == nil {
                    SwiftUI.Label(placeholder, systemImage: "checkmark")
                } else {
                    Text(placeholder)
                }
            }
        }
        ForEach(Array(options.enumerated()), id: \.offset) { _, option in
            Button {
                userSelected(option)
            } label: {
                if option == selectedOption {
                    SwiftUI.Label(resolvedLabel(option), systemImage: "checkmark")
                } else {
                    Text(resolvedLabel(option))
                }
            }
        }
    }

    @ViewBuilder
    private var dropdown: some View {
#if os(watchOS)
        // There is no Menu on watchOS, so use the system picker.
        Picker(
            selection: Binding<ThomasViewInfo.DropdownInput.Option?>(
                get: { viewModel.selected },
                set: { userSelected($0) }
            )
        ) {
            // A required picker still needs the row to show the placeholder until a choice is made.
            if let placeholder = info.properties.placeholder, showsPlaceholderRow || selectedOption == nil {
                Text(placeholder).tag(Optional<ThomasViewInfo.DropdownInput.Option>.none)
            }
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                Text(resolvedLabel(option)).tag(Optional(option))
            }
        } label: {
            Text(displayText)
        }
        .labelsHidden()
#else
        let fieldLabel = HStack {
            Text(displayText)
                .textAppearance(displayAppearance, selectorEnvironment: selectorEnvironment)
                .frame(maxWidth: .infinity, alignment: textAlignment)
                // With a description the element is labelled by it and the text is its value.
                .accessibilityHidden(hasAccessibilityLabel)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: fontSize * 0.8))
                .foregroundColor(displayAppearance.color.toColor(selectorEnvironment))
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())

#if os(macOS) || targetEnvironment(macCatalyst)
        // A system menu draws its own label in system colors, which can be unreadable on the
        // scene's background on Mac, so the options open in a popover from a plain button.
        Button {
            showOptions = true
        } label: {
            fieldLabel
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showOptions) {
            VStack(alignment: .leading, spacing: 0) {
                if showsPlaceholderRow, let placeholder = info.properties.placeholder {
                    Button {
                        showOptions = false
                        userSelected(nil)
                    } label: {
                        HStack {
                            Text(placeholder)
                            Spacer(minLength: 12)
                            if selectedOption == nil {
                                Image(systemName: "checkmark")
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                    Button {
                        showOptions = false
                        userSelected(option)
                    } label: {
                        HStack {
                            Text(resolvedLabel(option))
                            Spacer(minLength: 12)
                            if option == selectedOption {
                                Image(systemName: "checkmark")
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
            .frame(minWidth: 180)
        }
#else
        Menu {
            optionButtons
        } label: {
            fieldLabel
        }
        .buttonStyle(.plain)
        // Keep the list order when the system opens the menu above the field.
        .menuOrder(.fixed)
#endif
#endif
    }

    private var textAlignment: Alignment {
        switch info.properties.textAppearance.alignment ?? .start {
        case .start: .leading
        case .center: .center
        case .end: .trailing
        }
    }

    var body: some View {
        dropdown
            .constraints(constraints)
            .thomasCommon(info, formInputID: info.properties.identifier)
            .accessible(
                info.accessible,
                associatedLabel: associatedLabel,
                hideIfDescriptionIsMissing: false
            )
            // Without a label the visible text is the label, so a value would repeat it.
            .accessibilityValue(hasAccessibilityLabel ? (selectedOption.map(resolvedLabel) ?? "") : "")
            .formElement()
            .onAppear {
                warnIfPresetIsUnknown()
                restoreIfNeeded()
                updateFormState(selected: viewModel.selected)

                validatableHelper.subscribe(
                    forIdentifier: info.properties.identifier,
                    formState: formState,
                    initialValue: viewModel.selected,
                    valueUpdates: viewModel.$selected,
                    validatables: info.validation
                ) { [weak thomasState = thomasState, weak viewModel = viewModel] outcomes in
                    guard let thomasState, let viewModel else { return }
                    thomasState.processSync(
                        outcomes: outcomes,
                        formFieldValue: .radio(viewModel.selected?.reportingValue)
                    )
                }
            }
            .airshipOnChangeOf(viewModel.selected) { incoming in
                updateFormState(selected: incoming)
            }
    }

    private func userSelected(_ option: ThomasViewInfo.DropdownInput.Option?) {
        guard option != viewModel.selected else { return }
        viewModel.selected = option
    }

    private func warnIfPresetIsUnknown() {
        guard
            case .preset(let name) = info.properties.options,
            DropdownOptionPresets.options(named: name) == nil
        else {
            return
        }
        AirshipLogger.warn(
            "Unknown dropdown preset '\(name)' for \(info.properties.identifier), it has no options"
        )
    }

    private func restoreIfNeeded() {
        guard !viewModel.didRestore else { return }
        viewModel.didRestore = true

        viewModel.selected = Self.initialSelection(
            options: options,
            stored: formState.fieldValue(identifier: info.properties.identifier),
            defaultValue: info.properties.defaultValue
        )
    }

    /// The selection a dropdown starts with.
    ///
    /// A stored value always wins, including a stored "nothing" from the user clearing the
    /// answer. `defaultValue` only applies when the form has no value for the field.
    ///
    /// - Parameters:
    ///   - options: the options, in display order
    ///   - stored: the form's value for this field, if it has one
    ///   - defaultValue: the `reporting_value` of the option that starts selected
    static func initialSelection(
        options: [ThomasViewInfo.DropdownInput.Option],
        stored: ThomasFormField.Value?,
        defaultValue: AirshipJSON?
    ) -> ThomasViewInfo.DropdownInput.Option? {
        let value: AirshipJSON?
        if case .radio(let storedValue) = stored {
            value = storedValue
        } else {
            value = defaultValue
        }
        guard let value else { return nil }
        return options.first { $0.reportingValue == value }
    }

    private func makeAttributes(
        selected: ThomasViewInfo.DropdownInput.Option?
    ) -> [ThomasFormField.Attribute]? {
        guard
            let name = info.properties.attributeName,
            let value = selected?.attributeValue
        else {
            return nil
        }
        return [ThomasFormField.Attribute(attributeName: name, attributeValue: value)]
    }

    private func updateFormState(selected: ThomasViewInfo.DropdownInput.Option?) {
        let identifier = info.properties.identifier
        let value = selected?.reportingValue

        // Without options nothing can be picked, so a required dropdown must not block the form.
        let blocksForm = info.validation.isRequired == true && !options.isEmpty
        let field: ThomasFormField = if value != nil || !blocksForm {
            ThomasFormField.validField(
                identifier: identifier,
                input: .radio(value),
                result: .init(
                    value: .radio(value),
                    attributes: makeAttributes(selected: selected)
                )
            )
        } else {
            ThomasFormField.invalidField(identifier: identifier, input: .radio(value))
        }

        formDataCollector.updateField(field, pageID: pageID)
    }

    @MainActor
    private final class ViewModel: ObservableObject {
        @Published var selected: ThomasViewInfo.DropdownInput.Option?
        var didRestore = false
    }
}

extension ThomasViewInfo.DropdownInput.Option {
    /// The label to show: the first localized `refs` key that resolves, else `ref`, else `label`.
    func resolvedLabel(localizer: any ThomasLocalizer) -> String {
        if let refs {
            for ref in refs {
                if let string = localizer.localizedString(key: ref) {
                    return string
                }
            }
        } else if let ref, let string = localizer.localizedString(key: ref) {
            return string
        }
        return label
    }
}
