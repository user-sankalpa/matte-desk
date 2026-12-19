import SwiftUI

struct PopoverView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var thumbnails: Thumbnails
    @Namespace private var tabs

    static let size = CGSize(width: 380, height: 580)

    var body: some View {
        VStack(spacing: 0) {
            header
            tabBar
            ScrollView(showsIndicators: false) {
                Group {
                    switch model.tab {
                    case .looks: LooksTab(model: model, thumbnails: thumbnails)
                    case .texture: TextureTab(model: model, thumbnails: thumbnails)
                    case .color: ColorTab(model: model)
                    case .rules: RulesTab(model: model)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 18)
            }
            .id(model.tab) // each tab starts at its own top
        }
        .frame(width: Self.size.width)
        .frame(maxHeight: .infinity)
        .background(Theme.paper.ignoresSafeArea())
        .tint(Theme.accent)
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Matte Desk").font(.system(size: 25, weight: .semibold, design: .serif)).foregroundStyle(Theme.ink)
                HStack(spacing: 6) {
                    Circle().fill(model.isActive ? Theme.accent : Theme.soft.opacity(0.5)).frame(width: 6, height: 6)
                    Text(model.statusText).font(.system(size: 12.5)).foregroundStyle(Theme.soft).lineLimit(1)
                }
                .animation(.easeOut(duration: 0.2), value: model.activity)
            }
            Spacer(minLength: 12)
            Toggle("Texture", isOn: Binding(get: { model.switchOn }, set: { model.switchOn = $0 }))
                .toggleStyle(PaperSwitch(width: 56))
                .labelsHidden()
                .help("Turn the texture on or off (Option+Shift+M)")
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(AppModel.Tab.allCases, id: \.self) { tab in
                let selected = model.tab == tab
                Button { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { model.tab = tab } } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Theme.ink : Theme.soft)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background {
                            if selected {
                                Capsule().fill(Theme.tab).shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "tab", in: tabs)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(Theme.well))
        .padding(.horizontal, 16)
    }
}

private struct Thumb: View {
    let image: CGImage?
    let size: CGSize
    var body: some View {
        ZStack {
            Color(nsColor: RGB(0xf6efe2).ns)
            if let image { Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fill).transition(.opacity) }
        }
        .frame(height: size.height)
        .frame(maxWidth: .infinity)
        .clipped()
        .animation(.easeOut(duration: 0.25), value: image != nil)
    }
}

// MARK: - Looks

private struct LooksTab: View {
    @ObservedObject var model: AppModel
    @ObservedObject var thumbnails: Thumbnails

    var body: some View {
        VStack(spacing: 14) {
            // Light and Dark Mode have separate strengths. This slider moves the one in use now,
            // so dragging it always changes the screen.
            Card {
                if model.isDark {
                    PaperSlider(label: "Intensity", note: "in Dark Mode", value: $model.look.darkIntensity, range: 0...100, reset: Appearance().darkIntensity)
                } else {
                    PaperSlider(label: "Intensity", value: $model.look.intensity, range: 0...100, reset: Appearance().intensity)
                }
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                ForEach(Look.all) { look in
                    Button { model.apply(look) } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Thumb(image: thumbnails.images["look-" + look.id], size: Thumbnails.lookSize)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(look.name).font(.system(size: 13.5, weight: .semibold, design: .serif)).foregroundStyle(Theme.ink)
                                Text(look.note).font(.system(size: 11)).foregroundStyle(Theme.soft).lineLimit(1)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                        }
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .modifier(Pickable(selected: look.matches(model.look), radius: 14))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(look.matches(model.look) ? .isSelected : [])
                }
            }
        }
    }
}

// MARK: - Texture

private struct TextureTab: View {
    @ObservedObject var model: AppModel
    @ObservedObject var thumbnails: Thumbnails

    var body: some View {
        let d = Appearance()
        VStack(alignment: .leading, spacing: 14) {
            Card {
                PaperSlider(label: "Intensity", note: model.isDark ? nil : "in use", value: $model.look.intensity, range: 0...100, reset: d.intensity)
                PaperSlider(label: "In Dark Mode", note: model.isDark ? "in use" : nil, value: $model.look.darkIntensity, range: 0...100, reset: d.darkIntensity)
                PaperSlider(label: "Relief", value: $model.look.relief, range: 0...100, reset: d.relief)
                PaperSlider(label: "Grain size", value: $model.look.grain, range: 50...300, reset: d.grain)
            }
            ForEach(TextureInfo.Group.allCases, id: \.self) { group in
                VStack(alignment: .leading, spacing: 8) {
                    Text(group.rawValue).font(.system(size: 14, weight: .semibold, design: .serif)).foregroundStyle(Theme.ink)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 4), spacing: 10) {
                        ForEach(TextureEngine.all.filter { $0.group == group }) { info in
                            let selected = model.look.texture == info.id
                            Button { model.look.texture = info.id } label: {
                                VStack(spacing: 4) {
                                    Thumb(image: thumbnails.images[info.id], size: Thumbnails.textureSize)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .modifier(Pickable(selected: selected, radius: 10))
                                    Text(info.name).font(.system(size: 11, weight: selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? Theme.ink : Theme.soft).lineLimit(1)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Color

private struct ColorTab: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let d = Appearance()
        VStack(spacing: 14) {
            Card(title: "Paper color") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6, alignment: .top), count: 6), spacing: 12) {
                    swatch("None", nil, Appearance.noTint)
                    ForEach(TintOption.all) { swatch($0.name, $0.color, $0.id) }
                    Button {
                        model.pick(tint: Appearance.customTint)
                        ColorPanel.shared.open(model)
                    } label: {
                        label("Custom", selected: model.look.tint == Appearance.customTint) {
                            Circle().fill(AngularGradient(colors: [0xe8a0a0, 0xe8cf9a, 0xb9dba6, 0xa3d3dc, 0xb3aee6, 0xe2a8d2, 0xe8a0a0].map { Color(nsColor: RGB($0).ns) }, center: .center))
                            Circle().fill(Color(nsColor: RGB(model.look.customColor).ns)).padding(7)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            Card {
                PaperSlider(label: "Color strength", value: $model.look.tintStrength, range: 0...50, reset: d.tintStrength)
                    .disabled(model.look.tint == Appearance.noTint)
                    .opacity(model.look.tint == Appearance.noTint ? 0.45 : 1)
                PaperSlider(label: "Desk lamp warmth", value: $model.look.warmth, range: 0...100, reset: d.warmth)
                PaperSlider(label: "Soft edges", value: $model.look.vignette, range: 0...100, reset: d.vignette)
            }
        }
    }

    private func swatch(_ name: String, _ color: RGB?, _ id: String) -> some View {
        Button { model.pick(tint: id) } label: {
            label(name, selected: model.look.tint == id) {
                if let color {
                    Circle().fill(Color(nsColor: color.ns))
                } else {
                    Circle().fill(Theme.paper)
                    Capsule().fill(Theme.soft).frame(width: 1.5, height: 24).rotationEffect(.degrees(45))
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func label<C: View>(_ name: String, selected: Bool, @ViewBuilder circle: () -> C) -> some View {
        VStack(spacing: 4) {
            ZStack { circle() }
                .frame(width: 34, height: 34)
                .overlay(Circle().strokeBorder(Color.black.opacity(0.12), lineWidth: 1))
                .padding(3)
                .overlay(Circle().strokeBorder(selected ? Theme.accent : .clear, lineWidth: 2))
                .animation(.easeOut(duration: 0.16), value: selected)
            Text(name).font(.system(size: 10.5, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Theme.ink : Theme.soft).lineLimit(1).fixedSize()
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The system color panel, wired straight to the model, so it keeps working after the controls close.
@MainActor
final class ColorPanel: NSObject {
    static let shared = ColorPanel()
    private weak var model: AppModel?

    func open(_ model: AppModel) {
        self.model = model
        let panel = NSColorPanel.shared
        panel.setTarget(nil)
        panel.showsAlpha = false
        panel.isContinuous = true
        panel.color = RGB(model.look.customColor).ns
        panel.setTarget(self)
        panel.setAction(#selector(changed(_:)))
        NSApp.activate(ignoringOtherApps: true)
        if let controls = NSApp.windows.first(where: { $0 is ControlPanel && $0.isVisible })?.frame { // beside, not underneath
            panel.setFrameTopLeftPoint(NSPoint(x: controls.minX - panel.frame.width - 12, y: controls.maxY))
        }
        panel.makeKeyAndOrderFront(nil)
    }

    @objc private func changed(_ panel: NSColorPanel) {
        guard let model else { return }
        var next = model.look
        next.customColor = RGB(panel.color).hex
        next.tint = Appearance.customTint
        model.look = next
    }
}

// MARK: - Rules

private struct RulesTab: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 14) {
            Card(title: "Pause") {
                if case .paused(let until) = model.activity {
                    HStack {
                        Text("Back at \(AppModel.describe(until))").font(.system(size: 12.5)).foregroundStyle(Theme.ink)
                        Spacer()
                        Button("Resume") { model.switchOn = true }.buttonStyle(PillButton(prominent: true))
                    }
                } else {
                    HStack(spacing: 6) {
                        Button("30 min") { model.snooze(minutes: 30) }
                        Button("1 hour") { model.snooze(minutes: 60) }
                        Button("4 hours") { model.snooze(minutes: 240) }
                        Button("Tomorrow") { model.snoozeUntilTomorrow() }.help("Pause until 8:00 tomorrow morning")
                    }
                    .buttonStyle(PillButton())
                    .disabled(!model.enabled)
                    .opacity(model.enabled ? 1 : 0.45)
                }
            }
            Card {
                row("Only on a schedule", $model.rules.scheduleOn)
                if model.rules.scheduleOn {
                    HStack(spacing: 8) {
                        Text("From").foregroundStyle(Theme.soft)
                        time("Start", $model.rules.start)
                        Text("to").foregroundStyle(Theme.soft)
                        time("End", $model.rules.end)
                        Spacer()
                    }
                    .font(.system(size: 12.5))
                }
            }
            Card(title: "Turn off while using") {
                ForEach(model.rules.excludedApps, id: \.self) { id in
                    HStack(spacing: 8) {
                        Image(nsImage: AppModel.appIcon(id)).resizable().frame(width: 20, height: 20)
                        Text(AppModel.appName(id)).font(.system(size: 12.5)).foregroundStyle(Theme.ink).lineLimit(1)
                        Spacer()
                        Button { model.include(id) } label: {
                            Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.soft)
                                .frame(width: 24, height: 24).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Remove \(AppModel.appName(id))")
                        .accessibilityLabel("Remove \(AppModel.appName(id))")
                    }
                }
                if let app = model.frontmost, !model.rules.excludedApps.contains(app) {
                    Button { model.exclude(app) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus").font(.system(size: 10, weight: .bold))
                            Text("Add \(AppModel.appName(app))")
                        }
                    }
                    .buttonStyle(PillButton())
                }
                if model.rules.excludedApps.isEmpty {
                    Text("Good for photo and video work, where color matters.").font(.system(size: 11.5)).foregroundStyle(Theme.soft)
                }
            }
            Card {
                row("Launch at login", Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                if let message = model.loginMessage {
                    Text(message).font(.system(size: 11.5)).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Text("Option+Shift+M turns the texture on or off").font(.system(size: 11.5)).foregroundStyle(Theme.soft)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(PillButton())
            }
            .padding(.horizontal, 2)
        }
        .animation(.easeOut(duration: 0.2), value: model.rules)
    }

    private func row(_ title: String, _ isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.ink)
            Spacer()
            Toggle(title, isOn: isOn).toggleStyle(PaperSwitch()).labelsHidden()
        }
    }

    private func time(_ label: String, _ minute: Binding<Int>) -> some View {
        DatePicker(label, selection: Binding(
            get: { Calendar.current.date(bySettingHour: minute.wrappedValue / 60, minute: minute.wrappedValue % 60, second: 0, of: Date()) ?? Date() },
            set: { minute.wrappedValue = Rules.minute(of: $0) }
        ), displayedComponents: .hourAndMinute)
        .datePickerStyle(.stepperField)
        .labelsHidden()
        .fixedSize()
    }
}
