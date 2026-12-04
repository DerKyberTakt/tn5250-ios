import SwiftUI

/// The surface colours of the app's own screens (the 5250 screen has its themes).
enum AppColors {
    static let page = Color(white: 0.06)
    static let card = Color(white: 0.14)
    static let bar = Color(white: 0.08)
    static let accent = Color(red: 0.20, green: 0.80, blue: 0.40)
}

/// Icon, title and one explaining sentence at the top of a walkthrough step.
struct StepHeader: View {
    let icon: String
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 40))
                .foregroundColor(AppColors.accent)
            Text(title)
                .font(.title.bold())
            Text(text)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One answer of a walkthrough question: a large row that shows whether it is chosen.
struct ChoiceCard: View {
    let icon: String
    let title: String
    let detail: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 22))
                    .frame(width: 32)
                    .foregroundColor(selected ? AppColors.accent : .secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.headline)
                        .foregroundColor(.primary)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundColor(selected ? AppColors.accent : Color(white: 0.35))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppColors.card)
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(selected ? AppColors.accent : Color.clear, lineWidth: 2)
            )
            .cornerRadius(12)
        }
        .buttonStyle(.plain)
    }
}

/// A label above an input, on a card.
struct LabeledField<Content: View>: View {
    let label: String
    let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.secondary)
            content
                .padding(12)
                .background(AppColors.card)
                .cornerRadius(10)
        }
    }
}

/// A small picture of a 5250 screen in one theme.
struct ThemePreview: View {
    let theme: ScreenTheme
    let selected: Bool
    /// The colours to show for the Custom theme.
    var custom: Palette?

    var body: some View {
        let palette = custom ?? Palette.of(theme)
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Work with Members").foregroundColor(Color(uiColor: palette.color(1)))
                Text("Opt  Member").foregroundColor(Color(uiColor: palette.color(6)))
                Text(" 2   ORDERS").foregroundColor(Color(uiColor: palette.color(0)))
                Text("F3=Exit  F12=Cancel").foregroundColor(Color(uiColor: palette.color(3)))
            }
            .font(.system(size: 11, design: .monospaced))
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(Color(uiColor: palette.background))
            .cornerRadius(6)
            HStack {
                Text(theme.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.primary)
                Spacer()
                if selected {
                    Image(systemName: "checkmark.circle.fill").foregroundColor(AppColors.accent)
                }
            }
            Text(theme.detail)
                .font(.caption)
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
        .padding(10)
        .background(Color(white: 0.18))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(selected ? AppColors.accent : Color.clear, lineWidth: 2)
        )
        .cornerRadius(12)
    }
}

/// The themes as a grid of previews; a tap chooses one.
struct ThemePicker: View {
    @Binding var theme: ScreenTheme
    /// The colours of the Custom theme, for its preview.
    var customColors = StyleSettings.classicHex

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 12)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(ScreenTheme.allCases) { item in
                ThemePreview(theme: item, selected: item == theme,
                             custom: item == .custom ? Palette.custom(customColors) : nil)
                    .contentShape(Rectangle())
                    .onTapGesture { theme = item }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(Text(item.title))
            }
        }
    }
}

/// The style settings as form rows: used for a connection and for the defaults.
struct StyleFields: View {
    @Binding var style: StyleSettings

    private static let colorNames = ["Background", "Green", "White", "Red", "Turquoise", "Yellow", "Pink", "Blue"]

    /// One colour of the Custom theme as a binding for a colour picker.
    private func colorBinding(_ index: Int) -> Binding<Color> {
        return Binding(
            get: {
                let hex = index < style.customColors.count ? style.customColors[index] : ""
                return Color(uiColor: HexColor.color(hex, fallback: .black))
            },
            set: { value in
                var colors = style.customColors
                while colors.count < 8 { colors.append("#000000") }
                colors[index] = HexColor.text(UIColor(value))
                style.customColors = colors
            })
    }

    var body: some View {
        ThemePicker(theme: $style.theme, customColors: style.customColors)
            .padding(.vertical, 4)
        if style.theme == .custom {
            ForEach(0..<StyleFields.colorNames.count, id: \.self) { index in
                ColorPicker(StyleFields.colorNames[index], selection: colorBinding(index), supportsOpacity: false)
            }
        }
        Picker("Cursor", selection: $style.cursor) {
            ForEach(CursorStyle.allCases) { item in
                Text(item.title).tag(item)
            }
        }
        .pickerStyle(.segmented)
        Toggle("Bold text", isOn: $style.boldText)
        Toggle("Fill the width of the screen", isOn: $style.fillWidth)
        Toggle("Tap menu options and function keys", isOn: $style.hotspots)
        Toggle("Colour source code in SEU", isOn: $style.sourceColors)
        Toggle("Function keys in the key bar", isOn: $style.showFunctionKeys)
    }
}

/// The code page as a row: a tap opens the list of pages with a field that narrows it.
/// The list comes up as a sheet, so the row works in a form and outside of one.
struct CodePagePicker: View {
    @Binding var codePage: Int
    @State private var choosing = false

    var body: some View {
        Button {
            choosing = true
        } label: {
            HStack(spacing: 8) {
                Text("Host code page")
                    .foregroundColor(.primary)
                Spacer(minLength: 8)
                Text(verbatim: CodePages.label(codePage))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Color(white: 0.4))
            }
        }
        .sheet(isPresented: $choosing) {
            NavigationStack {
                CodePageList(codePage: $codePage)
            }
            .preferredColorScheme(.dark)
            .tint(AppColors.accent)
        }
    }
}

/// Every host code page, by number. Typing a number, a country or a language narrows the
/// list; a tap chooses a page and goes back.
struct CodePageList: View {
    @Binding var codePage: Int
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let pages = CodePages.matching(query)
        return List {
            if pages.isEmpty {
                Text("No code page fits. Try a number (37), a country (Germany) or a language (German).")
                    .foregroundColor(.secondary)
            }
            ForEach(pages, id: \.0) { item in
                Button {
                    Haptics.tick()
                    codePage = item.0
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        Text(verbatim: String(item.0))
                            .font(.system(size: 15, weight: .semibold, design: .monospaced))
                            .foregroundColor(AppColors.accent)
                            .frame(width: 58, alignment: .leading)
                        Text(verbatim: item.1)
                            .foregroundColor(.primary)
                        Spacer(minLength: 4)
                        if item.0 == codePage {
                            Image(systemName: "checkmark")
                                .foregroundColor(AppColors.accent)
                        }
                    }
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Number, country or language")
        .autocorrectionDisabled()
        .navigationTitle("Host code page")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
    }
}
