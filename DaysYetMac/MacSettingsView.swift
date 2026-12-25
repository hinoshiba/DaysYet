import AppKit
import SwiftUI

private struct MacSettingsStatus: View {
    let title: String
    let color: Color

    var body: some View {
        Text(title)
            .font(.caption)
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.1), in: Capsule())
            .fixedSize()
    }
}

#if DAYSYET_DIRECT_DOCK_DRAG
private struct MacAccessibilitySettingsRow: View {
    @ObservedObject var direct: MacDockDirectDragController

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(L10n.text("アクセシビリティ", "Accessibility"))
                    MacSettingsStatus(title: direct.accessibilityGranted
                        ? L10n.text("許可済み", "Allowed") : L10n.text("未許可", "Not allowed"),
                        color: direct.accessibilityGranted ? .green : .secondary)
                }
                Text(L10n.text("有効にするとDockにも設置できます。", "Allow access to place DaysYet in the Dock."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button(L10n.text("設定を開く…", "Open Settings…")) {
                direct.openAccessibilitySettings()
            }
            .controlSize(.small)
            .accessibilityLabel(L10n.text("アクセシビリティの設定を開く", "Open Accessibility Settings"))
        }
    }
}
#endif

struct MacSettingsView: View {
    @ObservedObject var store: ProfileStore
    @ObservedObject var preferences: MacWidgetPreferences
    @ObservedObject var controller: MacWidgetController

    @StateObject private var loginItem = MacLoginItemSettings()
    @State private var showResetConfirmation = false
    @State private var showStudySchedule = MacSettingsView.isStudyScreenshot
    @State private var selectedTab = MacSettingsView.isStudyScreenshot ? 1 : 0
    @State private var selectedDocument: MacLegalDocument?

    private static var isStudyScreenshot: Bool {
#if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("--screenshot-mode") && arguments.contains("--screenshot-study-days")
#else
        return false
#endif
    }

    var body: some View {
        if store.needsRecovery {
            ProfileRecoveryView(store: store)
                .frame(minWidth: 680, idealWidth: 760, minHeight: 560, idealHeight: 620)
        } else {
            settings
        }
    }

    private var settings: some View {
        VStack(spacing: 0) {
            TabView(selection: $selectedTab) {
                widgetSettings
                    .tabItem { Label(L10n.text("ウィジェット", "Widget"), systemImage: "rectangle.righthalf.inset.filled") }
                    .tag(0)
                timelineSettings
                    .tabItem { Label(L10n.text("時間", "Timelines"), systemImage: "calendar.badge.clock") }
                    .tag(1)
                privacySettings
                    .tabItem { Label(L10n.text("プライバシーと情報", "Privacy & About"), systemImage: "hand.raised") }
                    .tag(2)
            }
            .padding(12)

            HStack {
                Spacer()
                Button(L10n.text("DaysYetを終了", "Quit DaysYet")) {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
        .frame(minWidth: 680, idealWidth: 760, minHeight: 560, idealHeight: 620)
        .onAppear { refreshGeneralSettings() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshGeneralSettings()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            // The settings window is reused, so onAppear alone is insufficient.
            refreshGeneralSettings()
        }
        .sheet(item: $selectedDocument) { document in
            MacLegalDocumentView(document: document)
        }
        .sheet(isPresented: $showStudySchedule) {
            MacStudyScheduleSheet(
                schedule: personalBinding(\.studySchedule),
                weekStartDay: store.profile.weekStartDay
            )
        }
        .alert(
            L10n.text("このMacのデータをすべて消去しますか？", "Delete all data on this Mac?"),
            isPresented: $showResetConfirmation
        ) {
            Button(L10n.text("キャンセル", "Cancel"), role: .cancel) {}
            Button(L10n.text("すべて消去", "Delete All"), role: .destructive) {
                store.reset()
                controller.resetPreferences()
            }
        } message: {
            Text(L10n.text(
                "入力した日付、目標、表示設定、ウィジェットの位置を初期設定に戻します。この操作は取り消せません。",
                "Your dates, goals, appearance, and widget position will return to their defaults. This cannot be undone."
            ))
        }
    }

    private var widgetSettings: some View {
        HStack(spacing: 0) {
            previewSidebar
                .frame(width: 224)
            Divider()
            Form {
                generalSettings

                Section {
                    Toggle(L10n.text("ウィジェットを表示", "Show widget"), isOn: visibilityBinding)
                    if !preferences.isVisible {
                        Text(L10n.text(
                            "非表示にした場合は、DaysYetをもう一度起動して設定を開けます。",
                            "When the widget is hidden, open DaysYet again to access settings."
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    if !preferences.isInSystemDock {
                        Toggle(L10n.text("詳細を開いたままにする", "Keep details open"), isOn: $preferences.keepDetailsOpen)
                        widgetSizeControl
                    }
                } header: {
                    Text(L10n.text("常駐表示", "Resident widget"))
                } footer: {
                    if preferences.isInSystemDock {
                        Text(L10n.text("アイコンの大きさと拡大は、macOSのDock設定に従います。",
                                       "Icon size and magnification follow your macOS Dock settings."))
                    } else {
                        Text(L10n.text(
                            "ポインタを重ねると、同じ黒い面が広がってコンパクトな詳細を表示します。左右では、選んだサークルの高さに詳細がなめらかに移動します。ダブルクリックで設定を開きます。",
                            "Hover to reveal compact details within the same black surface. At either side, details glide to the height of the selected circle. Double-click to open settings."
                        ))
                    }
                }

                Section(L10n.text("位置", "Position")) {
                    screenEdgePositionSettings
                    if let error = preferences.systemDockError {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                    if preferences.dockPermissionRequired {
                        Text(L10n.text("Dockに入れるにはアクセシビリティの許可が必要です。許可後に、もう一度Dock側の辺へ移動してください。",
                                       "Accessibility permission is required to enter the Dock. After allowing it, move to the Dock’s edge again."))
                            .font(.caption).foregroundStyle(.secondary)
#if DAYSYET_DIRECT_DOCK_DRAG
                        if let direct = controller.directDockDrag {
                            Button(L10n.text("アクセシビリティの設定を開く…", "Open Accessibility Settings…")) {
                                direct.openAccessibilitySettings()
                            }
                        }
#endif
                    }
                }

                if !preferences.isInSystemDock, preferences.edge != .top {
                    hoverMagnificationSettings
                }

                if !preferences.isInSystemDock {
                    Section(L10n.text("表示", "Appearance")) {
                        detailSizeControl

                        Picker(L10n.text("詳細の表示モード", "Detail display mode"), selection: binding(\.widgetDisplayMode)) {
                            ForEach(WidgetDisplayMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.menu)

                        if store.profile.widgetDisplayMode == .progressBars {
                            Picker(L10n.text("バーの値", "Bar value"), selection: binding(\.dashboardValueStyle)) {
                                ForEach(MetricValueStyle.allCases) { style in
                                    Text(style.title).tag(style)
                                }
                            }
                            .pickerStyle(.menu)
                        }

                        Text(L10n.text(
                            "色のついた部分は残り時間を表し、100%から0%へ減ります。バーは右端が左へ縮み、サークルは12時の位置から時計回りに色が消えていきます。",
                            "The colored portion shows time remaining and decreases from 100% to 0%. Bars shrink from right to left; circles empty clockwise from the 12 o’clock position."
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }

                MacWidgetColorSettings(store: store, preferences: preferences)
            }
            .formStyle(.grouped)
        }
    }

    private var screenEdgePositionSettings: some View {
        Group {
            Picker(L10n.text("画面の端", "Screen edge"), selection: Binding(
                get: { preferences.edge }, set: { controller.selectEdge($0) }
            )) {
                ForEach(MacWidgetEdge.allCases) { edge in
                    Text(edge.title).tag(edge)
                }
            }
            .pickerStyle(.segmented)

            Text(MacDockPermission.canRequest ? L10n.text(
                "macOSのDockがある辺を選ぶと、アクセシビリティの許可を確認してDock内へ入ります。ほかの辺では、画面の端に吸着して表示します。",
                "Choosing the macOS Dock’s edge checks Accessibility permission before joining it. Other edges show the widget attached to the screen."
            ) : L10n.text("上下左右に配置できます。Dockがある辺では、Dockに重ならない位置に表示します。",
                          "Choose any screen edge. At the Dock’s edge, the widget stays clear of the Dock."))
            .font(.caption).foregroundStyle(.secondary)

            Picker(L10n.text("ディスプレイ", "Display"), selection: $preferences.displayID) {
                Text(L10n.text("自動（メイン画面）", "Automatic (main display)")).tag("")
                ForEach(controller.displays) { display in
                    Text(display.name).tag(display.id)
                }
                if !preferences.displayID.isEmpty,
                   !controller.displays.contains(where: { $0.id == preferences.displayID }) {
                    Text(L10n.text("未接続のディスプレイ", "Disconnected display"))
                        .tag(preferences.displayID)
                }
            }
            .disabled(preferences.isInSystemDock)

            if preferences.isInSystemDock {
                Text(L10n.text(
                    "サークルごとにDockの枠を使い、まとめて移動できます。丸をクリックするとグループが開きます。表示するディスプレイと大きさは、macOSのDockに従います。",
                    "Each circle uses a Dock slot and moves with the group. Click a circle to open the group. Display and icon size follow the macOS Dock."
                ))
                .font(.caption).foregroundStyle(.secondary)
            } else if preferences.edge == .top {
                Text(L10n.text(
                    "カメラの切り欠きの下に、サイズに合わせた厚みの残り時間バーを表示します。バーのすぐ上でも項目を選べます。ノッチにポインタを重ねると詳細が開きます。切り欠きのない画面では、上端の中央に表示します。",
                    "A time-remaining strip sits below the camera notch, with thickness controlled by the widget size. You can select a timeline just above its bar, too. Hover over the notch to open details. Displays without a notch use the top center."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            } else if preferences.edge == .bottom {
                Text(L10n.text("サークルを画面の下端につなげて表示します。ポインタを重ねると、同じ面が上へ広がって詳細を表示します。",
                               "Circles attach to the bottom edge. Hover to expand the same surface upward and show details."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(L10n.text(
                "別のディスプレイへもドラッグで移動できます。各画面の端から約1/4が吸着エリアで、角では近い辺を選びます。丸を画面の縁に近づけると、触れる少し手前で吸着して展開します。引き離すと丸に戻り、離すと画面と位置を保存。中央で離すかEscで元の画面と位置に戻ります。",
                "Drag to another display to move there. Each display’s outer quarter is a drop zone; corners use the nearer edge. Bring the circle near an edge to snap and unfold. Pull away to collect it again. Release to save the display and position; release in the center or press Esc to return to the original display and position."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            if !preferences.isInSystemDock, preferences.edge != .top {
                Button(L10n.text("中央に戻す", "Center")) { controller.recenter() }
                    .controlSize(.small)
            }
        }
    }

    private func refreshGeneralSettings() {
        loginItem.refresh()
#if DAYSYET_DIRECT_DOCK_DRAG
        controller.directDockDrag?.refreshAccessibility()
#endif
    }

    private var loginStatus: String {
        switch loginItem.status {
        case .enabled: L10n.text("オン", "On")
        case .notRegistered: L10n.text("オフ", "Off")
        case .requiresApproval: L10n.text("承認待ち", "Approval needed")
        case .notFound: L10n.text("利用不可", "Unavailable")
        @unknown default: L10n.text("確認できません", "Unknown")
        }
    }

    private var generalSettings: some View {
        Section {
            Toggle(isOn: Binding(
                get: { loginItem.isEnabled },
                set: { loginItem.setEnabled($0) }
            )) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(L10n.text("ログイン時に起動", "Launch at login"))
                        MacSettingsStatus(title: loginStatus,
                            color: loginItem.isEnabled ? .green : loginItem.requiresApproval ? .orange : .secondary)
                    }
                    Text(L10n.text("Macへのログイン時にDaysYetを開きます。", "Open DaysYet when you log in to your Mac."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .accessibilityLabel(L10n.text("ログイン時に起動", "Launch at login"))
            .accessibilityValue(loginStatus)

            if loginItem.requiresApproval {
                Label(L10n.text(
                    "macOSの承認待ちです。ログイン項目の設定でDaysYetを有効にしてください。",
                    "Waiting for macOS approval. Enable DaysYet in Login Items in System Settings."
                ), systemImage: "exclamationmark.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            if loginItem.status == .notFound {
                Label(L10n.text(
                    "DaysYetのログイン項目が見つかりません。アプリのインストール先を確認して、DaysYetを開き直してください。",
                    "DaysYet’s login item could not be found. Check where the app is installed and reopen DaysYet."
                ), systemImage: "exclamationmark.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            if let errorMessage = loginItem.errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if loginItem.requiresApproval || loginItem.errorMessage != nil {
                Button(L10n.text("ログイン項目の設定を開く…", "Open Login Items Settings…")) {
                    loginItem.openSystemSettings()
                }
            }
#if DAYSYET_DIRECT_DOCK_DRAG
            if let direct = controller.directDockDrag {
                MacAccessibilitySettingsRow(direct: direct)
            }
#endif
        } header: {
            Text(L10n.text("一般", "General"))
        }
    }

    private var widgetSizeControl: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.text("ウィジェットのサイズ", "Widget size"))
                Spacer()
                Text("\(Int((preferences.scale * 100).rounded()))%")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Button(L10n.text("標準に戻す", "Reset Size")) { preferences.scale = 1 }
                    .controlSize(.small)
                    .disabled(abs(preferences.scale - 1) < 0.001)
                    .help(L10n.text("サイズを100%に戻します", "Reset widget size to 100%"))
            }
            Slider(value: $preferences.scale, in: 0.8...1.5, step: 0.1) {
                Text(L10n.text("ウィジェットのサイズ", "Widget size"))
            } minimumValueLabel: {
                Text("80%").font(.caption)
            } maximumValueLabel: {
                Text("150%").font(.caption)
            }
            .labelsHidden()
            .accessibilityLabel(L10n.text("ウィジェットのサイズ", "Widget size"))
            .accessibilityValue("\(Int((preferences.scale * 100).rounded()))%")
            Text(preferences.edge == .top ? L10n.text(
                "横幅・バーの厚み・詳細の文字サイズが一緒に変わります。カメラの切り欠き自体の高さは変わりません。",
                "Width, bar thickness, and detail text scale together. The camera notch height stays unchanged."
            ) : L10n.text(
                "サークルと文字が一緒に拡大・縮小されます。",
                "Circles and text scale together."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            if preferences.edge == .top {
                let thickness = (8 * preferences.scale).formatted(.number.precision(.fractionLength(1)))
                Text(L10n.text(
                    "カメラ下の厚み \(thickness) pt",
                    "Thickness below camera: \(thickness) pt"
                ))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private var hoverMagnificationSettings: some View {
        Section {
            Toggle(L10n.text("ポインタを重ねたグラフを拡大", "Enlarge the graph under the pointer"),
                   isOn: $preferences.magnifiesOnHover)
                .accessibilityIdentifier("widget.hover.enabled")
                .accessibilityLabel(L10n.text("ポインタを重ねたグラフを拡大", "Enlarge the graph under the pointer"))

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(L10n.text("拡大率", "Magnification"))
                    Spacer()
                    Text("\(Int((preferences.hoverScale * 100).rounded()))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Slider(value: $preferences.hoverScale, in: 1.1...1.8, step: 0.05) {
                    Text(L10n.text("ポインタを重ねたグラフの拡大率", "Graph magnification on hover"))
                } minimumValueLabel: {
                    Text("110%").font(.caption)
                } maximumValueLabel: {
                    Text("180%").font(.caption)
                }
                .labelsHidden()
                .accessibilityIdentifier("widget.hover.scale")
                .accessibilityLabel(L10n.text("ポインタを重ねたグラフの拡大率", "Graph magnification on hover"))
                .accessibilityValue("\(Int((preferences.hoverScale * 100).rounded()))%")
            }
            .disabled(!preferences.magnifiesOnHover)
            .padding(.vertical, 2)
        } header: {
            Text(L10n.text("グラフの拡大", "Graph magnification"))
        } footer: {
            Text(L10n.text(
                "拡大するときは画面の中央側へ少し移動し、端で見切れないようにします。初期設定はオフです。macOSの「視差効果を減らす」が有効な場合は、アニメーションなしで切り替わります。",
                "The graph moves slightly toward the screen center as it grows to stay within the edge. Off by default. When Reduce Motion is enabled in macOS, changes happen without animation."
            ))
        }
    }

    private var detailSizeControl: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.text("詳細のサイズ", "Detail size"))
                Spacer()
                Text("\(Int((preferences.detailScale * 100).rounded()))%")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Button(L10n.text("標準に戻す", "Reset Size")) { preferences.detailScale = 1 }
                    .controlSize(.small)
                    .disabled(abs(preferences.detailScale - 1) < 0.001)
                    .accessibilityLabel(L10n.text("詳細のサイズを標準に戻す", "Reset detail size"))
                    .help(L10n.text("詳細のサイズを100%に戻します", "Reset detail size to 100%"))
            }
            Slider(value: $preferences.detailScale, in: 1...1.5, step: 0.1) {
                Text(L10n.text("詳細のサイズ", "Detail size"))
            } minimumValueLabel: {
                Text("100%").font(.caption)
            } maximumValueLabel: {
                Text("150%").font(.caption)
            }
            .labelsHidden()
            .accessibilityIdentifier("widget.detail.scale")
            .accessibilityLabel(L10n.text("詳細のサイズ", "Detail size"))
            .accessibilityValue("\(Int((preferences.detailScale * 100).rounded()))%")
            Text(L10n.text(
                "詳細の文字やバーを、ウィジェット全体のサイズに対してさらに拡大します。上下左右のどの配置でも使えます。",
                "Enlarge detail text and bars further relative to the widget size. Available at all four edges."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private var previewSidebar: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text("DaysYet")
                    .font(.system(size: 25, weight: .bold, design: .rounded))
                Text(L10n.text("時間を、そっと視界に。", "Time, quietly in view."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if preferences.isInSystemDock {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(store.profile.macDashboardMetrics) { metric in
                        MacSystemDockTileView(presentation: MacSystemDockPresentation(
                            snapshot: TimeProgressCalculator.snapshot(for: metric, profile: store.profile),
                            accent: MacWidgetStyle.accent(for: metric, theme: store.profile.widgetTheme,
                                                         customColors: preferences.customColors)))
                            .scaleEffect(0.5)
                            .frame(width: 64, height: 64)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel(L10n.text("Dockアイコンのプレビュー", "Dock icons preview"))
            } else {
                MacPlacementPreview(profile: store.profile, edge: preferences.edge, position: preferences.edge == .bottom ? preferences.horizontalPosition : preferences.verticalPosition,
                                    scale: preferences.scale, customColors: preferences.customColors)
                    .frame(height: 150)
                    .accessibilityLabel(L10n.text("画面の端に表示するウィジェットのプレビュー", "Preview of the widget at the screen edge"))
            }

            Text(preferences.isInSystemDock
                ? L10n.text("選んだ時間を、Dockの中に。", "Your chosen timelines, inside the Dock.")
                : L10n.text("今週、今月、今年。\n選んだ時間を、デスクトップの端に。",
                            "Your week, month, and year.\nYour chosen timelines at the edge of your desktop."))
            .font(.callout)
            .lineSpacing(3)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Button {
                controller.showWidget()
            } label: {
                Label(
                    L10n.text("ウィジェットを表示", "Show Widget"),
                    systemImage: preferences.isInSystemDock || preferences.edge == .bottom ? "dock.rectangle"
                        : preferences.edge == .top ? "rectangle.topthird.inset.filled"
                        : preferences.edge == .left ? "sidebar.left" : "sidebar.right"
                )
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            Spacer(minLength: 10)

            Label(L10n.text("アカウント不要・端末内に保存", "No account. Stored on this Mac."), systemImage: "lock.shield")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var timelineSettings: some View {
        Form {
            Section {
                ForEach(store.profile.macDashboardMetrics.indices, id: \.self) { index in
                    HStack {
                        Picker(
                            L10n.text("\(index + 1)つ目の時間", "Timeline \(index + 1)"),
                            selection: Binding(
                                get: {
                                    let metrics = store.profile.macDashboardMetrics
                                    return metrics.indices.contains(index) ? metrics[index] : .week
                                },
                                set: { store.setDashboardMetric($0, at: index) }
                            )
                        ) {
                            ForEach(MetricKind.allCases) { metric in
                                Label(metric.title(profile: store.profile), systemImage: metric.symbolName).tag(metric)
                            }
                        }
                        if store.profile.macDashboardMetrics.count > 3 {
                            Button(role: .destructive) {
                                store.removeMacDashboardMetric(at: index)
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .help(L10n.text("このサークルを削除", "Remove this circle"))
                            .accessibilityLabel(L10n.text(
                                "\(index + 1)つ目のサークルを削除", "Remove circle \(index + 1)"
                            ))
                        }
                    }
                }
                Button {
                    store.addMacDashboardMetric()
                } label: {
                    Label(L10n.text("サークルを追加", "Add Circle"), systemImage: "plus.circle")
                }
                .disabled(store.profile.macDashboardMetrics.count == MetricKind.allCases.count)
            } header: {
                Text(L10n.text("表示する時間", "Your timelines"))
            } footer: {
                Text(L10n.text(
                    "サークルは標準で3つ、最大\(MetricKind.allCases.count)つまで追加できます。画面上端・カメラの切り欠きでは、この一覧の上から3つだけを表示・選択できます。すでに表示中の時間を選ぶと、順番を入れ替えます。",
                    "Three circles are shown by default, with up to \(MetricKind.allCases.count) in total. At the top edge or camera notch, only the first three timelines in this list are displayed and selectable. Selecting a timeline already in use swaps its position."
                ))
            }

            studyScheduleSection

            weekStartSection

            ForEach(MetricKind.activityKinds) { kind in
                activityHoursSection(for: kind)
            }

            Section {
                DatePicker(
                    L10n.text("生年月日", "Birth date"),
                    selection: personalBinding(\.birthDate),
                    in: ...Date.now,
                    displayedComponents: .date
                )
                Stepper(value: personalBinding(\.healthyLifeYears), in: UserProfile.healthyLifeYearRange, step: 1) {
                    LabeledContent(
                        L10n.text("健康でいたい年齢", "Healthy-age goal"),
                        value: L10n.text("\(Int(store.profile.healthyLifeYears))歳", "Age \(Int(store.profile.healthyLifeYears))")
                    )
                }
            } header: {
                Text(L10n.text("健康目標（任意）", "Healthy-age goal (optional)"))
            } footer: {
                Text(L10n.text(
                    "ご自身で決める計画上の目標です。健康状態や寿命の予測ではありません。",
                    "A personal planning marker you choose. It does not predict health or lifespan."
                ))
            }

            Section {
                TextField(L10n.text("名前", "Name"), text: personalBinding(\.customTargetName), prompt: Text(L10n.text("目標日まで", "Target date")))
                DatePicker(
                    L10n.text("起算日", "Start date"),
                    selection: milestoneStartBinding,
                    displayedComponents: .date
                )
                DatePicker(
                    L10n.text("目標日時", "Target date"),
                    selection: personalBinding(\.customTargetDate),
                    in: minimumMilestoneTarget...,
                    displayedComponents: [.date, .hourAndMinute]
                )
            } header: {
                Text(L10n.text("目標日まで（任意）", "Target date (optional)"))
            } footer: {
                Text(L10n.text(
                    "起算日の午前0時を100%として、目標日時に0%となる残り時間を表示します。設定は自動で保存されます。",
                    "Time remaining starts at 100% at midnight on the start date and reaches 0% at the target time. Changes save automatically."
                ))
            }
        }
        .formStyle(.grouped)
    }

    private var studyScheduleSection: some View {
        Section {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let snapshot = TimeProgressCalculator.snapshot(for: .study, profile: store.profile, now: context.date)
                LabeledContent(snapshot.title, value: snapshot.remainingText)
                    .accessibilityIdentifier("study.settings.summary")
            }
            Button {
                showStudySchedule = true
            } label: {
                Label(L10n.text("学習日を選ぶ…", "Choose Study Days…"), systemImage: "calendar.badge.checkmark")
            }
            .accessibilityIdentifier("study.settings.edit")
        } header: {
            Text(L10n.text("学習日", "Study days"))
        } footer: {
            Text(L10n.text(
                "短期の計画に合わせて、カレンダーの日付や曜日から学習できる日を選べます。上の「表示する時間」で学習日を選ぶと、残りの学習日数を表示します。",
                "Choose available days by date or weekday for a short-term plan. Select Study days in Your timelines above to display the number of study days left."
            ))
        }
    }

    private var weekStartSection: some View {
        let weekday = store.profile.weekStartDay.resolvedTitle()
        return Section {
            Picker(L10n.text("開始曜日", "First day"), selection: binding(\.weekStartDay)) {
                ForEach(WeekStartDay.allCases) { day in
                    Text(day.title).tag(day)
                }
            }
        } header: {
            Text(L10n.text("週の始まり", "Week starts on"))
        } footer: {
            Text(L10n.text(
                "\(weekday)の午前0時から、翌週の\(weekday)の午前0時までを「今週」として表示します。",
                "“This week” runs from midnight on \(weekday) to midnight on the following \(weekday)."
            ))
        }
    }

    private func activityHoursSection(for kind: MetricKind) -> some View {
        let schedule = store.profile.activitySchedule(for: kind)
        let slotTitle = ActivityScheduleEditorText.title(for: kind)
        return Section {
            TextField(
                L10n.text("ラベル", "Label"),
                text: activityBinding(for: kind, \.name),
                prompt: Text(kind.title)
            )
            .accessibilityLabel("\(slotTitle)、\(L10n.text("ラベル", "Label"))")
            .accessibilityIdentifier("\(kind.rawValue).name")
            MacWorkTimeEditor(
                title: L10n.text("開始時刻", "Start time"),
                minute: activityBinding(for: kind, \.startMinute)
            )
            .accessibilityLabel("\(slotTitle)、\(L10n.text("開始時刻", "Start time"))")
            .accessibilityIdentifier("\(kind.rawValue).startTime")
            MacWorkTimeEditor(
                title: ActivityScheduleEditorText.endTimeTitle(for: schedule),
                minute: activityBinding(for: kind, \.endMinute)
            )
            .accessibilityLabel("\(slotTitle)、\(ActivityScheduleEditorText.endTimeTitle(for: schedule))")
            .accessibilityIdentifier("\(kind.rawValue).endTime")
            ActivityWeekdayPicker(
                activeWeekdays: activityBinding(for: kind, \.activeWeekdays),
                slotTitle: slotTitle,
                identifier: kind.rawValue
            )
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let snapshot = TimeProgressCalculator.snapshot(for: kind, profile: store.profile, now: context.date)
                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent(L10n.text("現在", "Now"), value: snapshot.remainingText)
                    if !snapshot.isOff {
                        ProgressView(value: snapshot.remainingFraction)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(snapshot.accessibilitySummary)
            }
        } header: {
            Text(slotTitle)
        } footer: {
            Text(ActivityScheduleEditorText.description(for: kind, schedule: schedule))
        }
    }

    private func activityBinding<Value>(
        for kind: MetricKind,
        _ keyPath: WritableKeyPath<ActivitySchedule, Value>
    ) -> Binding<Value> {
        Binding(
            get: { store.profile.activitySchedule(for: kind)[keyPath: keyPath] },
            set: { value in
                store.update { profile in
                    profile.updateActivitySchedule(for: kind) { $0[keyPath: keyPath] = value }
                }
            }
        )
    }

    private var privacySettings: some View {
        Form {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.text("あなたの時間は、このMacに。", "Your time stays on this Mac."))
                            .font(.headline)
                        Text(L10n.text(
                            "日付・目標・活動時間とラベル・曜日・学習日・表示設定はこのMac内に保存します。iPhoneやiPadとの同期も行いません。",
                            "Dates, goals, activity hours with labels and weekdays, study days, and display preferences are saved on this Mac. There is no sync with iPhone or iPad."
                        ))
                        .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "hand.raised.fill")
                        .foregroundStyle(.green)
                }
                Link(L10n.text("公開プライバシーポリシー", "Public privacy policy"), destination: MacProjectLinks.privacy)
                Button(L10n.text("このMacのデータをすべて消去…", "Delete all data on this Mac…"), role: .destructive) {
                    showResetConfirmation = true
                }
            } header: {
                Text(L10n.text("プライバシー", "Privacy"))
            }

            Section(L10n.text("このアプリについて", "About DaysYet")) {
                LabeledContent(L10n.text("バージョン", "Version"), value: appVersion)
                Link(L10n.text("Webサイト", "Website"), destination: MacProjectLinks.website)
                Link(L10n.text("サポート", "Support"), destination: MacProjectLinks.support)
                Link(L10n.text("ソースコード", "Source code"), destination: MacProjectLinks.source)
            }

            Section {
                ForEach(MacLegalDocument.all) { document in
                    Button {
                        selectedDocument = document
                    } label: {
                        HStack {
                            Text(document.title)
                            Spacer()
                            Image(systemName: "doc.text")
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text(L10n.text("ライセンスと出典", "Licenses & sources"))
            } footer: {
                Text(L10n.text("同梱文書はオフラインでも読めます。", "Bundled documents are available offline."))
            }
        }
        .formStyle(.grouped)
    }

    private var visibilityBinding: Binding<Bool> {
        Binding(
            get: { preferences.isVisible },
            set: { $0 ? controller.showWidget() : controller.hideWidget() }
        )
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<UserProfile, Value>) -> Binding<Value> {
        Binding(get: { store.profile[keyPath: keyPath] }, set: { newValue in
            store.update { $0[keyPath: keyPath] = newValue }
        })
    }

    private func personalBinding<Value>(_ keyPath: WritableKeyPath<UserProfile, Value>) -> Binding<Value> {
        Binding(get: { store.profile[keyPath: keyPath] }, set: { newValue in
            store.update {
                $0[keyPath: keyPath] = newValue
                if keyPath == \UserProfile.birthDate || keyPath == \UserProfile.healthyLifeYears {
                    $0.isHealthyLifeConfigured = true
                }
                $0.isConfigured = true
            }
        })
    }

    private var minimumMilestoneTarget: Date {
        store.profile.customTargetStartDate.addingTimeInterval(60)
    }

    private var milestoneStartBinding: Binding<Date> {
        Binding(get: { store.profile.customTargetStartDate }, set: { newValue in
            store.update { profile in
                profile.customTargetStartDate = Calendar.autoupdatingCurrent.startOfDay(for: newValue)
                let minimum = profile.customTargetStartDate.addingTimeInterval(60)
                if profile.customTargetDate < minimum {
                    profile.customTargetDate = Calendar.autoupdatingCurrent.date(
                        byAdding: .year, value: 1, to: profile.customTargetStartDate
                    ) ?? minimum
                }
                profile.isConfigured = true
            }
        })
    }

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "\(version) (\(build))"
    }
}

private struct MacStudyScheduleSheet: View {
    @Binding var schedule: StudySchedule
    let weekStartDay: WeekStartDay
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L10n.text("学習日", "Study days"))
                    .font(.headline)
                Spacer()
                Button(L10n.text("完了", "Done")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("study.settings.done")
            }
            .padding(20)
            Divider()
            StudyScheduleEditor(schedule: $schedule, weekStartDay: weekStartDay)
        }
        .frame(width: 820, height: 620)
    }
}

/// Keeps NSDatePicker's hidden date intact when its clock rolls past midnight.
/// Only wall-clock minutes belong to the saved, repeating activity schedule.
struct MacWorkTimeEditorState {
    private(set) var date: Date

    init(minute: Int, calendar: Calendar) {
        let minute = UserProfile.clampedWorkMinute(minute)
        date = calendar.date(from: DateComponents(
            year: 2001, month: 1, day: 15, hour: minute / 60, minute: minute % 60
        )) ?? calendar.startOfDay(for: .now)
    }

    mutating func accept(_ value: Date, calendar: Calendar) -> Int {
        date = value
        return clockMinute(in: calendar)
    }

    mutating func synchronize(minute: Int, calendar: Calendar) {
        let minute = UserProfile.clampedWorkMinute(minute)
        // The store echoes every edit. Rebuilding its date here would undo a
        // step from 23:00 into the next day while the native field is editing.
        guard clockMinute(in: calendar) != minute else { return }
        date = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: date,
                             matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward) ?? date
    }

    private func clockMinute(in calendar: Calendar) -> Int {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }
}

private struct MacWorkTimeEditor: View {
    let title: String
    @Binding var minute: Int
    @State private var editor: MacWorkTimeEditorState
    @Environment(\.timeZone) private var timeZone

    init(title: String, minute: Binding<Int>) {
        self.title = title
        _minute = minute
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        _editor = State(initialValue: MacWorkTimeEditorState(minute: minute.wrappedValue, calendar: calendar))
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    var body: some View {
        DatePicker(title, selection: Binding(
            get: { editor.date },
            set: { value in minute = editor.accept(value, calendar: calendar) }
        ), displayedComponents: .hourAndMinute)
        .environment(\.calendar, calendar)
        .onChange(of: minute, initial: true) { _, value in
            editor.synchronize(minute: value, calendar: calendar)
        }
        .onChange(of: timeZone) { _, _ in
            editor.synchronize(minute: minute, calendar: calendar)
        }
    }
}

private struct MacPlacementPreview: View {
    let profile: UserProfile
    let edge: MacWidgetEdge
    let position: Double
    let scale: Double
    let customColors: [MetricKind: MacWidgetColor]

    var body: some View {
        GeometryReader { geometry in
            // Keep space for the largest setting while showing the relative size.
            let metrics = profile.macWidgetMetrics(for: edge)
            let baseHeight = CGFloat(104 + 25 * (metrics.count - 3))
            let previewScale = min(0.75, max(geometry.size.height - 28, 0) / (baseHeight * 1.5))
                * min(max(scale, 0.8), 1.5)
            let widgetWidth = 27 * previewScale
            let widgetHeight = baseHeight * previewScale
            ZStack(alignment: .topLeading) {
                LinearGradient(
                    colors: [Color(red: 0.24, green: 0.29, blue: 0.42), Color(red: 0.08, green: 0.11, blue: 0.20)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                Circle()
                    .fill(MacWidgetStyle.accent(for: .month, theme: profile.widgetTheme,
                        customColors: customColors).opacity(0.22))
                    .frame(width: 160, height: 160)
                    .blur(radius: 30)
                    .offset(x: -70, y: 20)
                HStack(spacing: 3) {
                    Image(systemName: "apple.logo")
                    Text("DaysYet").fontWeight(.semibold)
                    Spacer()
                    Image(systemName: "wifi")
                }
                .font(.system(size: 5))
                .foregroundStyle(.white.opacity(0.7))
                .padding(.horizontal, 7)
                .frame(height: 11)
                .background(.white.opacity(0.08))

                if edge != .bottom {
                    HStack(alignment: .bottom, spacing: 4) {
                        ForEach(0..<6, id: \.self) { index in
                            RoundedRectangle(cornerRadius: 3)
                                .fill(.white.opacity(index == 2 ? 0.8 : 0.25))
                                .frame(width: 10, height: 10)
                        }
                    }
                    .padding(5)
                    .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 6))
                    .frame(maxWidth: .infinity)
                    .offset(y: geometry.size.height - 25)
                }

                if edge == .top {
                    let topWidth = max(36, 64 * previewScale)
                    // Use 3/8 of the native 32-point camera and 8-point strip.
                    let cameraHeight = 12.0
                    let extraThickness = 3 * min(max(scale, 0.8), 1.5)
                    let lineThickness = 0.75 * min(max(scale, 0.8), 1.5)
                    UnevenRoundedRectangle(
                        topLeadingRadius: 0, bottomLeadingRadius: 3,
                        bottomTrailingRadius: 3, topTrailingRadius: 0
                    )
                        .fill(MacWidgetStyle.background)
                        .frame(width: topWidth, height: cameraHeight + extraThickness)
                        .overlay(alignment: .topLeading) {
                            HStack(spacing: 2) {
                                ForEach(metrics) { kind in
                                    let snapshot = TimeProgressCalculator.snapshot(for: kind, profile: profile)
                                    GeometryReader { track in
                                        Capsule().fill(.white.opacity(0.16))
                                            .overlay(alignment: .leading) {
                                                if snapshot.remainingFraction > 0 {
                                                    Capsule()
                                                        .fill(MacWidgetStyle.accent(for: kind, theme: profile.widgetTheme,
                                                            customColors: customColors))
                                                        .frame(width: track.size.width * snapshot.remainingFraction)
                                                }
                                            }
                                    }
                                }
                            }
                            .frame(width: topWidth - 10, height: lineThickness)
                            .offset(x: 5, y: cameraHeight + (extraThickness - lineThickness) / 2)
                        }
                        .offset(x: (geometry.size.width - topWidth) / 2)
                } else if edge == .bottom {
                    let size = CGSize(width: MacWidgetPlacement.dockWidth(for: metrics.count),
                                      height: MacWidgetPlacement.dockHeight)
                    let dockScale = min(previewScale / 2, (geometry.size.width - 12) / size.width)
                    let dockWidth = size.width * dockScale
                    ZStack(alignment: .topLeading) {
                        Path(MacWidgetSurface.dockPath(in: size, selectedIndex: 0, scale: 1,
                            metricCount: metrics.count, detailScale: 1, magnifications: [:], expansion: 0))
                            .fill(MacWidgetStyle.background)
                        ForEach(Array(metrics.enumerated()), id: \.element) { index, kind in
                            let ring = MacWidgetPlacement.dockRingFrame(in: size, index: CGFloat(index),
                                scale: 1, metricCount: metrics.count)
                            previewMetric(kind, scale: 1).position(x: ring.midX, y: ring.midY)
                        }
                    }
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(dockScale, anchor: .bottomLeading)
                    .frame(width: dockWidth, height: size.height * dockScale, alignment: .bottomLeading)
                    .offset(x: max(geometry.size.width - dockWidth, 0) * min(max(position, 0), 1),
                            y: geometry.size.height - size.height * dockScale)
                } else {
                    VStack(spacing: 7) {
                        ForEach(metrics) { kind in
                            previewMetric(kind)
                        }
                    }
                    .frame(width: 27, height: baseHeight)
                    .background(MacWidgetStyle.background, in: MacEdgeNotchShape(edge: edge))
                    .scaleEffect(previewScale, anchor: .topLeading)
                    .frame(width: widgetWidth, height: widgetHeight, alignment: .topLeading)
                    .offset(
                        x: edge == .right ? geometry.size.width - widgetWidth : 0,
                        y: 14 + max(geometry.size.height - 28 - widgetHeight, 0) * min(max(position, 0), 1)
                    )
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.15), lineWidth: 1)
            }
        }
        .accessibilityElement(children: .ignore)
    }

    private func previewMetric(_ kind: MetricKind, scale: CGFloat = 0.5625) -> some View {
        let snapshot = TimeProgressCalculator.snapshot(for: kind, profile: profile)
        let accent = MacWidgetStyle.accent(for: kind, theme: profile.widgetTheme, customColors: customColors)
        return MacPercentageRing(fraction: snapshot.remainingFraction, accent: accent,
                                 isOff: snapshot.isOff, requiresSetup: snapshot.requiresSetup)
            .scaleEffect(scale)
            .frame(width: 32 * scale, height: 32 * scale)
    }
}

private enum MacProjectLinks {
    static let source = URL(string: "https://github.com/hinoshiba/DaysYet")!
    static let website = URL(string: "https://daysyet.hinoshiba.com/\(L10n.isJapanese ? "" : "?lang=en")")!
    static let privacy = URL(string: "#privacy", relativeTo: website)!.absoluteURL
    static let support = URL(string: "#support", relativeTo: website)!.absoluteURL
}

private struct MacLegalDocument: Identifiable {
    let title: String
    let resource: String
    let fileExtension: String?

    var id: String { resource }

    static var all: [MacLegalDocument] {
        [
            MacLegalDocument(title: "Apache License 2.0", resource: "LICENSE", fileExtension: nil),
            MacLegalDocument(title: "NOTICE", resource: "NOTICE", fileExtension: nil),
            MacLegalDocument(title: L10n.text("第三者ライセンス台帳", "Third-party notices"), resource: "THIRD_PARTY_NOTICES", fileExtension: "md"),
            MacLegalDocument(title: L10n.text("素材の権利台帳", "Asset license register"), resource: "ASSET_LICENSES", fileExtension: "md"),
            MacLegalDocument(title: L10n.text("データ出典台帳", "Data source register"), resource: "DATA_SOURCES", fileExtension: "md")
        ]
    }
}

private struct MacLegalDocumentView: View {
    @Environment(\.dismiss) private var dismiss
    let document: MacLegalDocument

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(document.title).font(.headline)
                Spacer()
                Button(L10n.text("完了", "Done")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(20)
            Divider()
            ScrollView {
                Text(contents)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
            }
        }
        .frame(width: 620, height: 480)
    }

    private var contents: String {
        guard let url = Bundle.main.url(forResource: document.resource, withExtension: document.fileExtension),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return L10n.text("文書を読み込めませんでした。", "The document could not be loaded.")
        }
        return text
    }
}
