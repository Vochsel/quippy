import PhotosUI
import SwiftUI

/// One control per param (APPS.md subset):
/// member → avatar chips · media-url → photo/video picker + upload · date-time → date & time
/// picker · integer → stepper (with min/max) · enum → segmented (≤ 4) else menu ·
/// boolean → toggle · multiline → text area · arrays → multi-select chips or a list.
struct SchemaFieldView: View {
    let property: SchemaProperty
    @Binding var value: JSONValue
    let problem: String?
    let store: GroupStore
    @Binding var uploading: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            if property.kind != .boolean {
                HStack(spacing: 4) {
                    Text(property.title)
                        .font(Theme.Fonts.headline)
                        .foregroundStyle(Theme.text)
                    if property.required {
                        Text("*").font(Theme.Fonts.headline).foregroundStyle(Theme.accent)
                    }
                    Spacer()
                    if let max = property.maxLength, property.kind == .string, !property.hasEnum, !property.isMember, !property.isMedia {
                        Text("\(value.string?.count ?? 0)/\(max)")
                            .font(Theme.Fonts.caption)
                            .foregroundStyle((value.string?.count ?? 0) > max ? Theme.bad : Theme.muted)
                            .monospacedDigit()
                    }
                }
            }

            control

            if let help = property.help, property.kind != .boolean {
                Text(help).font(Theme.Fonts.caption).foregroundStyle(Theme.muted)
            }
            if let problem {
                Text(problem).font(Theme.Fonts.captionBold).foregroundStyle(Theme.bad)
            }
        }
    }

    @ViewBuilder
    private var control: some View {
        if property.isMember {
            MemberPicker(members: store.members, me: store.me?.id, selection: singleMemberBinding, multiple: false)
        } else if property.isMemberList {
            MemberPicker(members: store.members, me: store.me?.id, selection: memberListBinding, multiple: true)
        } else if property.isMedia {
            MediaParamField(value: $value, uploading: $uploading, groupId: store.groupId)
        } else if property.isDateTime {
            DateTimeField(value: $value, required: property.required, asString: property.kind == .string)
        } else if property.hasEnum {
            EnumField(property: property, value: $value)
        } else {
            switch property.kind {
            case .string:
                StringField(property: property, value: $value)
            case .integer:
                IntegerField(property: property, value: $value)
            case .number:
                NumberField(property: property, value: $value)
            case .boolean:
                BoolField(property: property, value: $value)
            case .array:
                ArrayField(property: property, value: $value)
            case .unknown:
                StringField(property: property, value: $value)
            }
        }
    }

    private var singleMemberBinding: Binding<[String]> {
        Binding(
            get: { value.string.map { [$0] } ?? [] },
            set: { ids in value = ids.last.map(JSONValue.string) ?? .null }
        )
    }

    private var memberListBinding: Binding<[String]> {
        Binding(
            get: { value.array?.compactMap(\.string) ?? [] },
            set: { ids in value = .array(ids.map(JSONValue.string)) }
        )
    }
}

// MARK: - Text

private struct StringField: View {
    let property: SchemaProperty
    @Binding var value: JSONValue

    private var text: Binding<String> {
        Binding(get: { value.string ?? "" }, set: { value = .string($0) })
    }

    var body: some View {
        if property.isMultiline {
            TextField(property.help ?? property.title, text: text, axis: .vertical)
                .lineLimit(4...10)
                .shoutField()
        } else {
            TextField(property.title, text: text)
                .shoutField()
        }
    }
}

// MARK: - Numbers

private struct IntegerField: View {
    let property: SchemaProperty
    @Binding var value: JSONValue

    private var lower: Int { property.minimum.map { Int($0.rounded(.up)) } ?? Int.min / 2 }
    private var upper: Int { property.maximum.map { Int($0.rounded(.down)) } ?? Int.max / 2 }
    private var start: Int { max(lower, min(upper, property.minimum.map { Int($0) } ?? 0)) }

    private var number: Binding<Int> {
        Binding(
            get: { value.int ?? start },
            set: { newValue in
                Haptics.selection()
                value = .number(Double(max(lower, min(upper, newValue))))
            }
        )
    }

    private var text: Binding<String> {
        Binding(
            get: { value.int.map(String.init) ?? "" },
            set: { input in
                let digits = input.filter { $0.isNumber || $0 == "-" }
                if let parsed = Int(digits) { value = .number(Double(parsed)) } else if digits.isEmpty { value = .null }
            }
        )
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            TextField(property.minimum.map { "\(Int($0))" } ?? "0", text: text)
                .keyboardType(.numbersAndPunctuation)
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .monospacedDigit()
                .shoutField()
                .frame(maxWidth: 140)
            Stepper("", value: number, in: lower...upper)
                .labelsHidden()
            Spacer()
            if let min = property.minimum, let max = property.maximum {
                Text("\(Int(min))–\(Int(max))").font(Theme.Fonts.caption).foregroundStyle(Theme.muted)
            }
        }
    }
}

private struct NumberField: View {
    let property: SchemaProperty
    @Binding var value: JSONValue
    @State private var text = ""

    var body: some View {
        TextField(placeholder, text: $text)
            .keyboardType(.decimalPad)
            .shoutField()
            .onAppear { text = value.double.map { JSONValue.number($0).displayString } ?? "" }
            .onChange(of: text) { _, input in
                let normalised = input.replacingOccurrences(of: ",", with: ".")
                if let parsed = Double(normalised) { value = .number(parsed) } else if input.isEmpty { value = .null }
            }
    }

    private var placeholder: String {
        switch (property.minimum, property.maximum) {
        case let (min?, max?): return "\(JSONValue.number(min).displayString) – \(JSONValue.number(max).displayString)"
        case let (min?, nil): return "At least \(JSONValue.number(min).displayString)"
        case let (nil, max?): return "Up to \(JSONValue.number(max).displayString)"
        default: return "Number"
        }
    }
}

// MARK: - Boolean

private struct BoolField: View {
    let property: SchemaProperty
    @Binding var value: JSONValue

    var body: some View {
        Toggle(isOn: Binding(get: { value.bool ?? false }, set: { value = .bool($0) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(property.title).font(Theme.Fonts.headline).foregroundStyle(Theme.text)
                if let help = property.help {
                    Text(help).font(Theme.Fonts.caption).foregroundStyle(Theme.muted)
                }
            }
        }
        .tint(Theme.accent)
        .padding(Theme.Spacing.m)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.input, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.input, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
    }
}

// MARK: - Enums

private struct EnumField: View {
    let property: SchemaProperty
    @Binding var value: JSONValue

    var body: some View {
        if property.enumValues.count <= 4 {
            Picker(property.title, selection: $value) {
                ForEach(property.enumValues, id: \.self) { option in
                    Text(property.title(forEnum: option)).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: value) { _, _ in Haptics.selection() }
        } else {
            Menu {
                Picker(property.title, selection: $value) {
                    if !property.required { Text("None").tag(JSONValue.null) }
                    ForEach(property.enumValues, id: \.self) { option in
                        Text(property.title(forEnum: option)).tag(option)
                    }
                }
            } label: {
                HStack {
                    Text(value.isNull ? "Choose…" : property.title(forEnum: value))
                        .foregroundStyle(value.isNull ? Theme.muted : Theme.text)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").foregroundStyle(Theme.muted)
                }
                .shoutField()
            }
        }
    }
}

// MARK: - Arrays

private struct ArrayField: View {
    let property: SchemaProperty
    @Binding var value: JSONValue

    private var items: [JSONValue] { value.array ?? [] }
    private var canAdd: Bool { property.maxItems.map { items.count < $0 } ?? true }

    var body: some View {
        if !property.itemEnumValues.isEmpty {
            FlowLayout(spacing: 8) {
                ForEach(property.itemEnumValues, id: \.self) { option in
                    let selected = items.contains(option)
                    Button {
                        Haptics.selection()
                        var next = items
                        if selected { next.removeAll { $0 == option } } else if canAdd { next.append(option) }
                        value = .array(next)
                    } label: {
                        HStack(spacing: 4) {
                            if selected { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)) }
                            Text(property.title(forItemEnum: option))
                        }
                    }
                    .buttonStyle(CapsuleButtonStyle(filled: selected))
                }
            }
        } else {
            VStack(spacing: Theme.Spacing.s) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack {
                        TextField("Item \(index + 1)", text: Binding(
                            get: { item.string ?? item.double.map { JSONValue.number($0).displayString } ?? "" },
                            set: { input in
                                var next = items
                                guard index < next.count else { return }
                                if property.itemKind == .string {
                                    next[index] = .string(input)
                                } else if let number = Double(input.replacingOccurrences(of: ",", with: ".")) {
                                    next[index] = .number(property.itemKind == .integer ? number.rounded() : number)
                                }
                                value = .array(next)
                            }
                        ))
                        .keyboardType(property.itemKind == .string ? .default : .decimalPad)
                        .shoutField()
                        Button {
                            var next = items
                            if index < next.count { next.remove(at: index) }
                            value = .array(next)
                        } label: {
                            Image(systemName: "minus.circle.fill").font(.system(size: 22)).foregroundStyle(Theme.bad)
                        }
                        .accessibilityLabel("Remove item \(index + 1)")
                    }
                }
                if canAdd {
                    Button {
                        value = .array(items + [property.itemKind == .string ? .string("") : .number(0)])
                    } label: {
                        Label("Add", systemImage: "plus.circle.fill")
                    }
                    .buttonStyle(.shoutCapsule)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

// MARK: - Members

/// Avatar chips. Single select replaces; multiple toggles.
struct MemberPicker: View {
    let members: [Member]
    let me: String?
    @Binding var selection: [String]
    let multiple: Bool

    private var ordered: [Member] {
        members.sorted { lhs, rhs in
            if lhs.id == me { return true }
            if rhs.id == me { return false }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Spacing.m) {
                ForEach(ordered) { member in
                    let selected = selection.contains(member.id)
                    Button {
                        Haptics.selection()
                        if multiple {
                            if selected { selection.removeAll { $0 == member.id } } else { selection.append(member.id) }
                        } else {
                            selection = selected ? [] : [member.id]
                        }
                    } label: {
                        VStack(spacing: 6) {
                            Avatar(member: member, size: 48)
                                .overlay(Circle().strokeBorder(selected ? Theme.accent : Color.clear, lineWidth: 3).padding(-4))
                                .overlay(alignment: .bottomTrailing) {
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 18))
                                            .foregroundStyle(Theme.accentText, Theme.accent)
                                            .offset(x: 4, y: 4)
                                    }
                                }
                            Text(member.id == me ? "Me" : member.name)
                                .font(.system(size: 12, weight: selected ? .bold : .regular, design: .rounded))
                                .foregroundStyle(selected ? Theme.text : Theme.muted)
                                .lineLimit(1)
                                .frame(maxWidth: 64)
                        }
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 6)
        }
    }
}

// MARK: - Media

/// Photo/video picker that uploads to `POST /api/media` and stores the URL as the value.
private struct MediaParamField: View {
    @Binding var value: JSONValue
    @Binding var uploading: Bool
    let groupId: String

    @Environment(AppModel.self) private var app
    @State private var item: PhotosPickerItem?
    @State private var progress: Double = 0
    @State private var media: Media?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            if let media, !uploading {
                HStack(spacing: Theme.Spacing.m) {
                    MediaThumbnail(media: media) {}
                        .frame(maxWidth: 160)
                        .allowsHitTesting(false)
                    VStack(alignment: .leading, spacing: 6) {
                        Label(media.isVideo ? "Video ready" : "Photo ready", systemImage: "checkmark.circle.fill")
                            .font(Theme.Fonts.captionBold)
                            .foregroundStyle(Theme.good)
                        Button("Remove", role: .destructive) {
                            self.media = nil
                            value = .null
                        }
                        .font(Theme.Fonts.caption)
                    }
                }
            } else if let url = value.string, !uploading {
                Label(url, systemImage: "link").font(Theme.Fonts.caption).foregroundStyle(Theme.muted).lineLimit(1)
            }

            if uploading {
                HStack {
                    ProgressView(value: max(progress, 0.02)).tint(Theme.accent)
                    Text("\(Int(progress * 100))%").font(Theme.Fonts.caption).foregroundStyle(Theme.muted).monospacedDigit()
                }
            }

            PhotosPicker(selection: $item, matching: .any(of: [.images, .videos]), preferredItemEncoding: .compatible) {
                Label(value.isNull ? "Choose photo or video" : "Choose another", systemImage: "photo.on.rectangle.angled")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.shoutSecondary)
            .disabled(uploading)

            if let error {
                Text(error).font(Theme.Fonts.caption).foregroundStyle(Theme.bad)
            }
        }
        .onChange(of: item) { _, newItem in
            guard let newItem else { return }
            upload(newItem)
        }
    }

    private func upload(_ item: PhotosPickerItem) {
        uploading = true
        progress = 0
        error = nil
        let api = app.api
        Task {
            do {
                let picked = try await MediaPipeline.load(item)
                let uploaded = try await MediaPipeline.upload(picked, groupId: groupId, api: api) { fraction in
                    progress = fraction
                }
                media = uploaded
                value = .string(uploaded.url)
                Haptics.success()
            } catch {
                self.error = error.userMessage
                Haptics.error()
            }
            uploading = false
            self.item = nil
        }
    }
}

// MARK: - Date & time

/// `format: "date-time"` → a number of ms (or an ISO string if the schema says string).
private struct DateTimeField: View {
    @Binding var value: JSONValue
    let required: Bool
    let asString: Bool

    private static let iso = ISO8601DateFormatter()

    private var date: Date? {
        if let ms = value.double, !asString { return Formatting.date(ms: ms) }
        if let text = value.string { return Self.iso.date(from: text) }
        return nil
    }

    private var binding: Binding<Date> {
        Binding(
            get: { date ?? Self.nextHour() },
            set: { newDate in value = asString ? .string(Self.iso.string(from: newDate)) : .number(Formatting.ms(newDate)) }
        )
    }

    var body: some View {
        if date == nil {
            Button {
                binding.wrappedValue = Self.nextHour()
            } label: {
                Label("Set date & time", systemImage: "calendar.badge.plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(.shoutSecondary)
        } else {
            HStack {
                DatePicker("", selection: binding, displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .tint(Theme.accent)
                Spacer()
                if !required {
                    Button { value = .null } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted) }
                        .accessibilityLabel("Clear date")
                }
            }
        }
    }

    static func nextHour() -> Date {
        let calendar = Calendar.current
        let now = Date()
        let hour = calendar.dateInterval(of: .hour, for: now)?.start ?? now
        return calendar.date(byAdding: .hour, value: 1, to: hour) ?? now
    }
}
