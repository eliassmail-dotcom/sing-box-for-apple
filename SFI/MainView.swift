import ApplicationLibrary
import Libbox
import Library
import NetworkExtension
import SwiftUI
import UIKit

struct MainView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("xv.showDashboard") private var showsDashboard = false
    @GestureState(resetTransaction: Transaction(animation: .spring(response: 0.4, dampingFraction: 0.86))) private var titleDrag: CGFloat = 0
    @GestureState(resetTransaction: Transaction(animation: .spring(response: 0.4, dampingFraction: 0.86))) private var edgeDrag: CGFloat = 0
    @State private var dashboardRootVisible = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @EnvironmentObject private var environments: ExtensionEnvironments
    @EnvironmentObject private var sendManager: TaildropSendManager

    @StateObject private var otaUpdates = IOSOTAUpdateManager()

    @State private var selection: NavigationPage = {
        if Variant.screenshotMode,
           let pageValue = ProcessInfo.processInfo.environment["SCREENSHOT_PAGE"],
           let page = NavigationPage(snapshotValue: pageValue)
        {
            return page
        }
        return .dashboard
    }()

    @State private var importProfile: LibboxProfileContent?
    @State private var importRemoteProfile: LibboxImportRemoteProfile?
    @State private var alert: AlertState?
    @State private var showGroups = false
    @State private var showConnections = false
    @State private var buttonState = ButtonVisibilityState()
    @State private var initializedTabs: Set<NavigationPage> = []
    @State private var logsAccessoryHeight: CGFloat = 0
    @State private var remoteServers: [RemoteServer] = []

    private let profileEditor: (Binding<String>, Bool) -> AnyView = { text, isEditable in
        AnyView(ProfileEditorWrapperView(text: text, isEditable: isEditable))
    }

    private let ghosttyConfigEditor: (Binding<String>) -> AnyView = { text in
        AnyView(GhosttyConfigEditorWrapperView(text: text))
    }

    private var tabViewContent: some View {
        TabView(selection: $selection) {
            ForEach(NavigationPage.tabPages, id: \.self) { page in
                NavigationStackCompat {
                    tabContent(for: page)
                }
                .tag(page)
                .tabItem { page.label }
                .badge(page == .tools ? environments.toolsBadgeCount + sendManager.failedSessionCount : 0)
            }
        }
    }

    private var sidebarPages: [NavigationPage] {
        var pages: [NavigationPage] = [.dashboard]
        if buttonState.showGroupsButton {
            pages.append(.groups)
        }
        if buttonState.showConnectionsButton {
            pages.append(.connections)
        }
        pages.append(contentsOf: NavigationPage.sidebarDefaultPages)
        return pages
    }

    @available(iOS 18.0, *)
    private var adaptiveTabViewContent: some View {
        TabView(selection: $selection) {
            ForEach(sidebarPages) { page in
                Tab(value: page) {
                    TabBarPlacementReader { tabBarPlacement in
                        sidebarPageContent(for: page, remoteControlInToolbar: tabBarPlacement == .sidebar)
                    }
                } label: {
                    page.label
                }
                .badge(page == .tools ? environments.toolsBadgeCount + sendManager.failedSessionCount : 0)
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .onChangeCompat(of: sidebarPages) { pages in
            if !pages.contains(selection) {
                selection = .dashboard
            }
        }
    }

    @available(iOS 16.0, *)
    private var splitViewContent: some View {
        NavigationSplitView {
            SidebarView(selection: $selection)
        } detail: {
            sidebarPageContent(for: selection, remoteControlInToolbar: true)
                .id(selection)
        }
    }

    @available(iOS 18.0, *)
    private struct TabBarPlacementReader<Content: View>: View {
        @Environment(\.tabBarPlacement) private var tabBarPlacement
        @ViewBuilder let content: (TabBarPlacement?) -> Content

        var body: some View {
            content(tabBarPlacement)
        }
    }

    private func sidebarPageContent(for page: NavigationPage, remoteControlInToolbar: Bool) -> some View {
        NavigationStackCompat {
            page.contentView
                .navigationTitle(page.title)
                .toolbar {
                    if remoteControlInToolbar, environments.remoteServer != nil || !remoteServers.isEmpty {
                        ToolbarItem(placement: .topBarLeading) {
                            remoteControlPicker
                        }
                        if #available(iOS 26.0, *) {
                            ToolbarSpacer(.fixed, placement: .topBarLeading)
                        }
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        serviceToolbarItem
                    }
                }
        }
        .environment(\.remoteControlInToolbar, remoteControlInToolbar)
    }

    private var remoteControlPicker: some View {
        Menu {
            RemoteControlMenuItems(servers: remoteServers)
        } label: {
            Text(environments.remoteServer?.displayName ?? String(localized: "Local Device"))
        }
    }

    @ViewBuilder
    private var serviceToolbarItem: some View {
        if environments.remoteServer != nil {
            Button {
                environments.exitRemoteControl()
            } label: {
                HStack(spacing: 8) {
                    RemoteUptimeText(commandClient: environments.commandClient)
                    Image(systemName: "antenna.radiowaves.left.and.right.slash")
                }
            }
            .accessibilityLabel("Disconnect")
        } else {
            StartStopButton(showsRuntimeDuration: true)
        }
    }

    private func reloadRemoteServers() async {
        remoteServers = await (try? RemoteServerManager.list()) ?? []
    }

    @ViewBuilder
    private var rootContent: some View {
        if #available(iOS 18.0, *), SidebarLayout.isEnabled(horizontalSizeClass) {
            adaptiveTabViewContent
        } else if #available(iOS 16.0, *), SidebarLayout.isEnabled(horizontalSizeClass) {
            splitViewContent
        } else {
            tabViewContent
                .onAppear {
                    if !NavigationPage.tabPages.contains(selection) {
                        selection = .dashboard
                    }
                }
        }
    }

    var body: some View {
        if Variant.screenshotMode {
            mainBody.preferredColorScheme(.dark)
        } else {
            mainBody.preferredColorScheme(showsTitleScreen ? .dark : nil)
        }
    }

    private var supportsTitleScreen: Bool {
        !Variant.screenshotMode && !SidebarLayout.isEnabled(horizontalSizeClass) && environments.remoteServer == nil
    }

    private var showsTitleScreen: Bool {
        supportsTitleScreen && !showsDashboard
    }

    private func setDashboardVisible(_ visible: Bool) {
        guard supportsTitleScreen else { return }
        withAnimation(reduceMotion ? nil : .spring(response: 0.46, dampingFraction: 0.88)) {
            if visible { selection = .dashboard }
            showsDashboard = visible
        }
    }

    private var titleScreenContainer: some View {
        dashboardWithUpdateBanner
            .allowsHitTesting(!showsTitleScreen)
            .accessibilityHidden(showsTitleScreen)
            .overlay {
                if supportsTitleScreen {
                    GeometryReader { geometry in
                        let top = geometry.safeAreaInsets.top
                        let bottom = geometry.safeAreaInsets.bottom
                        let width = max(1, geometry.size.width)
                        let shift = showsTitleScreen
                            ? min(width, titleDrag)
                            : max(0, width - edgeDrag)
                        let progress = min(1, shift / width)
                        // Both directions share exactly the same horizontal
                        // coordinate: xv is to the left of the live dashboard.
                        XVTitleScreen(isVisible: showsTitleScreen || edgeDrag > 0,
                                      onManage: { setDashboardVisible(true) })
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .padding(.top, top)
                            .padding(.bottom, bottom)
                            .background(Color(red: 0.055, green: 0.06, blue: 0.055))
                            .clipShape(RoundedRectangle(cornerRadius: reduceMotion ? 0 : min(30, progress * 120), style: .continuous))
                            .shadow(color: .black.opacity(reduceMotion ? 0 : (progress > 0 && progress < 1 ? 0.25 : 0)), radius: 18, y: 8)
                            .offset(x: -shift, y: -top)
                            .contentShape(Rectangle())
                            .simultaneousGesture(titleEdgeSwipe(width: width))
                    }
                    .allowsHitTesting(showsTitleScreen)
                    .accessibilityHidden(!showsTitleScreen)
                    .transaction { transaction in
                        if reduceMotion { transaction.animation = nil }
                    }
                }
            }
            .coordinateSpace(name: "xv-navigation")
    }

    private func titleEdgeSwipe(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .named("xv-navigation"))
            .updating($titleDrag) { value, state, transaction in
                transaction.animation = nil
                guard showsTitleScreen else { state = 0; return }
                state = XVEdgeSwipePolicy.openDistance(startX: value.startLocation.x, width: width,
                                                       translation: value.translation)
            }
            .onEnded { value in
                guard showsTitleScreen,
                      XVEdgeSwipePolicy.shouldOpen(startX: value.startLocation.x, width: width,
                                                   translation: value.translation,
                                                   projectedX: value.predictedEndTranslation.width) else { return }
                setDashboardVisible(true)
            }
    }

    private var canReturnFromDashboardEdge: Bool {
        supportsTitleScreen && !showsTitleScreen && selection == .dashboard && dashboardRootVisible
    }

    private var dashboardEdgeSwipe: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .named("xv-navigation"))
            .updating($edgeDrag) { value, state, transaction in
                transaction.animation = nil
                guard canReturnFromDashboardEdge else { state = 0; return }
                state = XVEdgeSwipePolicy.distance(startX: value.startLocation.x, translation: value.translation)
            }
            .onEnded { value in
                guard canReturnFromDashboardEdge,
                      XVEdgeSwipePolicy.shouldReturn(startX: value.startLocation.x,
                                                     translation: value.translation,
                                                     projectedX: value.predictedEndTranslation.width) else { return }
                setDashboardVisible(false)
            }
    }

    @ViewBuilder
    private func tabContent(for page: NavigationPage) -> some View {
        let accessory = accessoryInset
            .transaction { transaction in
                if !initializedTabs.contains(page) {
                    transaction.disablesAnimations = true
                }
            }
        let content = page.contentView
            .navigationTitle(page.title)
            .toolbar {
                if page == .dashboard, supportsTitleScreen {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { setDashboardVisible(false) } label: {
                            Text("xv.").font(.system(size: 21, weight: .heavy)).tracking(-1.2)
                        }
                        .accessibilityLabel("Главный экран")
                    }
                }
            }
            .simultaneousGesture(dashboardEdgeSwipe, including: page == .dashboard ? .all : .none)
            .onDisappear {
                if page == .dashboard { dashboardRootVisible = false }
            }
            .onAppear {
                if page == .dashboard { dashboardRootVisible = true }
                if !initializedTabs.contains(page) {
                    DispatchQueue.main.async {
                        initializedTabs.insert(page)
                    }
                }
            }
        if page == .logs {
            content
                .navigationBarTitleDisplayMode(.inline)
                .overlay(alignment: .bottom) {
                    accessory.background(
                        GeometryReader { proxy in
                            Color.clear.preference(key: AccessoryHeightKey.self, value: proxy.size.height)
                        }
                    )
                }
                .onPreferenceChange(AccessoryHeightKey.self) { newValue in
                    logsAccessoryHeight = newValue
                }
                .environment(\.logBottomInset, logsAccessoryHeight)
        } else {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                accessory
            }
        }
    }

    @ViewBuilder
    private var accessoryInset: some View {
        if environments.remoteServer != nil {
            remoteStatusBarPill
        } else if let profile = environments.extensionProfile, !environments.extensionProfileLoading, !environments.emptyProfiles {
            AccessoryInset(profile: profile) {
                statusBarPill
            } fab: {
                fabInset(profile: profile)
            }
        }
    }

    private func fabInset(profile: ExtensionProfile) -> some View {
        HStack {
            Spacer()
            FABStartButton(profile: profile, alert: $alert)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    private var statusBarPill: some View {
        bottomAccessoryContent
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .modifier(AccessoryPillBackgroundModifier(cornerRadius: 22))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 12)
    }

    private var remoteStatusBarPill: some View {
        remoteAccessoryContent
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .modifier(AccessoryPillBackgroundModifier(cornerRadius: 22))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 12)
    }

    private var remoteAccessoryContent: some View {
        HStack(spacing: 12) {
            RemoteStatusText(
                commandClient: environments.commandClient,
                serverName: environments.remoteServer?.displayName ?? ""
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            NavigationButtonsView(
                showGroupsButton: buttonState.showGroupsButton,
                showConnectionsButton: buttonState.showConnectionsButton,
                groupsCount: buttonState.groupsCount,
                connectionsCount: buttonState.connectionsCount,
                onGroupsTap: { showGroups = true },
                onConnectionsTap: { showConnections = true }
            )
            Divider()
            RemoteUptimeText(commandClient: environments.commandClient)
            Button {
                environments.exitRemoteControl()
            } label: {
                Label("Disconnect", systemImage: "antenna.radiowaves.left.and.right.slash")
                    .labelStyle(.iconOnly)
            }
        }
        .padding(.horizontal)
        .tint(.primary)
        .buttonStyle(BarItemButtonStyle())
    }

    private struct RemoteStatusText: View {
        @ObservedObject var commandClient: CommandClient
        let serverName: String

        var body: some View {
            statusText
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }

        private var statusText: Text {
            if commandClient.isConnected {
                return Text(serverName)
            } else {
                return Text("Connecting...")
            }
        }
    }

    private struct AccessoryPillBackgroundModifier: ViewModifier {
        let cornerRadius: CGFloat
        func body(content: Content) -> some View {
            if #available(iOS 26.0, *), !Variant.debugNoIOS26 {
                content.glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else {
                content.background(.bar, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }
        }
    }

    private var bottomAccessoryContent: some View {
        HStack(spacing: 12) {
            if let profile = environments.extensionProfile {
                StatusText(profile: profile)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            NavigationButtonsView(
                showGroupsButton: buttonState.showGroupsButton,
                showConnectionsButton: buttonState.showConnectionsButton,
                groupsCount: buttonState.groupsCount,
                connectionsCount: buttonState.connectionsCount,
                onGroupsTap: { showGroups = true },
                onConnectionsTap: { showConnections = true }
            )
            Divider()
            StartStopButton(showsRuntimeDuration: true)
        }
        .padding(.horizontal)
        .tint(.primary)
        .buttonStyle(BarItemButtonStyle())
    }

    private struct BarItemButtonStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .opacity(configuration.isPressed ? 0.5 : 1)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }
    }

    private var dashboardWithUpdateBanner: some View {
        rootContent
            .safeAreaInset(edge: .top, spacing: 0) {
                if otaUpdates.showsBanner, let build = otaUpdates.availableBuild {
                    HStack(spacing: 8) {
                        Button {
                            Task { await otaUpdates.install() }
                        } label: {
                            Label("Обновить · b\(build)", systemImage: "arrow.down.circle.fill")
                                .font(.subheadline.weight(.medium))
                        }
                        .disabled(otaUpdates.busy)
                        Spacer()
                        Button {
                            otaUpdates.dismissBanner()
                        } label: {
                            Image(systemName: "xmark").font(.caption)
                        }
                        .accessibilityLabel("Скрыть обновление")
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.regularMaterial)
                }
            }
    }

    private var mainBody: some View {
        titleScreenContainer
            .environmentObject(otaUpdates)
            .task { await otaUpdates.check() }
            .onAppear {
                updateButtonVisibility()
                Task { await reloadRemoteServers() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .remoteServersUpdated)) { _ in
                Task { await reloadRemoteServers() }
            }
            .onReceive(environments.commandClient.$groups) { _ in
                Task { @MainActor in updateButtonVisibility() }
            }
            .onReceive(environments.commandClient.$connections) { _ in
                Task { @MainActor in updateButtonVisibility() }
            }
            .onReceive(environments.commandClient.$hasAnyConnection) { _ in
                Task { @MainActor in updateButtonVisibility() }
            }
            .onReceive(environments.commandClient.$isConnected) { _ in
                Task { @MainActor in updateButtonVisibility() }
            }
            .onReceive(environments.commandClient.statusPublisher) { _ in
                Task { @MainActor in updateButtonVisibility() }
            }
            .onReceive(environments.$remoteServer) { _ in
                Task { @MainActor in updateButtonVisibility() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NEVPNStatusDidChange)) { _ in
                Task { @MainActor in updateButtonVisibility() }
            }
            .onReceive(environments.$extensionProfile) { _ in
                Task { @MainActor in updateButtonVisibility() }
            }
            .onReceive(environments.$emptyProfiles) { _ in
                Task { @MainActor in updateButtonVisibility() }
            }
            .sheet(isPresented: $showGroups) {
                GroupsSheetContent()
            }
            .sheet(isPresented: $showConnections) {
                ConnectionsSheetContent()
            }
            .onChangeCompat(of: buttonState.showGroupsButton) { newValue in
                if !newValue {
                    showGroups = false
                }
            }
            .onChangeCompat(of: buttonState.showConnectionsButton) { newValue in
                if !newValue {
                    showConnections = false
                }
            }
            .onAppear {
                environments.postReload()
            }
            .alert($alert)
            .globalChecks()
            .onChangeCompat(of: scenePhase) { newValue in
                if newValue == .active {
                    environments.postReload()
                    Task { await otaUpdates.check() }
                }
            }
            .onChangeCompat(of: selection) { newValue in
                if newValue != .dashboard { showsDashboard = true }
                if newValue == .logs {
                    environments.connect()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .reportReceived)) { _ in
                Task {
                    await environments.crashReportManager.refresh()
                    await environments.oomReportManager.refresh()
                    selection = .tools
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .navigateToSettingsPage)) { notification in
                guard notification.object is SettingsPage else { return }
                selection = .settings
            }
            .environment(\.selection, $selection)
            .environment(\.importProfile, $importProfile)
            .environment(\.importRemoteProfile, $importRemoteProfile)
            .environment(\.profileEditor, profileEditor)
            .environment(\.ghosttyConfigEditor, ghosttyConfigEditor)
            .handlesExternalEvents(preferring: [], allowing: ["*"])
            .onOpenURL(perform: openURL)
    }

    private func updateButtonVisibility() {
        var newState = buttonState
        if environments.remoteServer != nil {
            newState.update(remoteClient: environments.commandClient)
        } else {
            newState.update(
                profile: environments.extensionProfile,
                commandClient: environments.commandClient
            )
        }
        if newState != buttonState {
            buttonState = newState
        }
    }

    private struct AccessoryHeightKey: PreferenceKey {
        static var defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
            value = max(value, nextValue())
        }
    }

    private struct AccessoryInset<StatusBar: View, FAB: View>: View {
        @ObservedObject var profile: ExtensionProfile
        @ViewBuilder let statusBar: () -> StatusBar
        @ViewBuilder let fab: () -> FAB

        var body: some View {
            ZStack(alignment: .bottomTrailing) {
                if profile.status == .disconnected {
                    fab()
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    statusBar()
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: profile.status)
        }
    }

    private struct FABStartButton: View {
        @EnvironmentObject private var environments: ExtensionEnvironments
        @ObservedObject var profile: ExtensionProfile
        @Binding var alert: AlertState?
        @State private var isStarting = false

        var body: some View {
            Button {
                guard !isStarting, !profile.isTransitioning else { return }
                isStarting = true
                Task { @MainActor in
                    defer { isStarting = false }
                    do {
                        try await profile.start()
                    } catch {
                        alert = AlertState(action: "start service", error: error)
                    }
                }
            } label: {
                Label("Start", systemImage: "play.fill")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 56, height: 56)
                    .modifier(FABBackgroundModifier())
                    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isStarting || profile.isTransitioning || environments.emptyProfiles)
        }

        private struct FABBackgroundModifier: ViewModifier {
            func body(content: Content) -> some View {
                if #available(iOS 26.0, *), !Variant.debugNoIOS26 {
                    content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else {
                    content.background(.bar, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }
    }

    private struct StatusText: View {
        @ObservedObject var profile: ExtensionProfile

        var body: some View {
            statusText
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }

        private var statusText: Text {
            switch profile.status {
            case .disconnected:
                return Text("Отключено")
            case .connecting:
                return Text("Подключение")
            case .connected:
                return Text("Подключено")
            case .reasserting:
                return Text("Восстановление")
            case .disconnecting:
                return Text("Отключение")
            default:
                return Text("Неизвестно")
                    .foregroundColor(.red)
            }
        }
    }

    private func openURL(url: URL) {
        showsDashboard = true
        if url.schemeAction == "taildrop" {
            environments.pendingTaildropEndpointTag = url.schemeQueryValue("endpoint") ?? ""
            selection = .tools
        } else if url.host == "import-remote-profile" {
            var error: NSError?
            importRemoteProfile = LibboxParseRemoteProfileImportLink(url.absoluteString, &error)
            if let error {
                alert = AlertState(action: "parse remote profile import link", error: error)
            }
        } else if url.pathExtension == "bpf" {
            do {
                importProfile = try url.withSecurityScopedAccess {
                    try .from(Data(contentsOf: url))
                }
            } catch {
                alert = AlertState(action: "import profile from URL", error: error)
            }
        } else {
            alert = AlertState(errorMessage: String(localized: "Handled unknown URL \(url.absoluteString)"))
        }
    }
}


// The title surface is only a presentation layer. StartStopButton remains
// the single connection action and still owns its error and in-flight handling.
@MainActor
private struct XVTitleScreen: View {
    @EnvironmentObject private var environments: ExtensionEnvironments
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var pulseDate: Date?
    let isVisible: Bool
    let onManage: () -> Void

    var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: 0) {
                Text("xv.")
                    .font(.system(size: 48, weight: .heavy))
                    .tracking(-3)
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 20)
                StartStopButton(customLabel: { status, busy in
                    AnyView(XVTitleCard(status: status, busy: busy || environments.extensionProfileLoading, emptyProfiles: environments.emptyProfiles, isVisible: isVisible, pulseDate: pulseDate))
                }, onActivation: {
                    // Only an accepted native button action produces a click.
                    // A cancelled touch or an edge-navigation gesture cannot.
                    UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
                    if !reduceMotion && isVisible && scenePhase == .active { pulseDate = Date() }
                })
                .buttonStyle(XVMechanicalButtonStyle())
                .task(id: pulseDate) {
                    guard let date = pulseDate else { return }
                    do { try await Task.sleep(nanoseconds: 650_000_000) } catch { return }
                    if pulseDate == date { pulseDate = nil }
                }
                .onChangeCompat(of: isVisible) { visible in
                    if !visible { pulseDate = nil }
                }
                .frame(height: min(geometry.size.height * 0.52, 420))
                .disabled(environments.extensionProfileLoading || environments.remoteServer != nil)
                if let profile = environments.extensionProfile {
                    RuntimeDurationText(profile: profile)
                        .padding(.top, 18)
                }
                Spacer(minLength: 18)
                Divider().overlay(Color.white.opacity(0.14))
                Button(action: onManage) {
                    HStack {
                        Text("Управление").font(.system(size: 16, weight: .medium))
                        Spacer()
                        Image(systemName: "chevron.left").font(.system(size: 16, weight: .medium))
                    }
                    .foregroundStyle(Color.white.opacity(0.8))
                    .padding(.vertical, 18)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Открывает расширенный дашборд")
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 4)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(red: 0.055, green: 0.06, blue: 0.055).ignoresSafeArea())
        .accessibilityAction(named: Text("Управление")) { onManage() }
    }
}

private struct XVTitleCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    let status: NEVPNStatus
    let busy: Bool
    let emptyProfiles: Bool
    let isVisible: Bool
    let pulseDate: Date?

    private var connected: Bool { status == .connected }
    private var transitioning: Bool {
        busy || status == .connecting || status == .reasserting || status == .disconnecting
    }
    private var headline: String {
        if emptyProfiles || status == .invalid { return "Не в сети." }
        if status == .reasserting { return "Восстановление…" }
        if status == .disconnecting || (busy && connected) { return "Отключение…" }
        if status == .connecting || busy { return "Подключение…" }
        return connected ? "В сети." : "Не в сети."
    }
    private var subtitle: String {
        if emptyProfiles || status == .invalid { return "Настройте профиль в управлении" }
        if transitioning { return "Пожалуйста, подождите" }
        return connected ? "Нажмите для отключения" : "Нажмите для подключения"
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: connected
                    ? [Color(red: 0.90, green: 0.95, blue: 0.67), Color(red: 0.66, green: 0.76, blue: 0.37)]
                    : [Color(red: 0.23, green: 0.24, blue: 0.25), Color(red: 0.13, green: 0.14, blue: 0.15)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            XVWaveField(progress: connected ? 1 : transitioning ? 0.45 : 0,
                        animated: isVisible && !reduceMotion && scenePhase == .active && (connected || transitioning))
                .mask(LinearGradient(stops: [.init(color: .white, location: 0),
                                             .init(color: .white, location: 0.52),
                                             .init(color: .clear, location: 0.93)],
                                     startPoint: .top, endPoint: .bottom))
                .accessibilityHidden(true)
            if let pulseDate, isVisible, !reduceMotion, scenePhase == .active {
                XVTouchPulse(start: pulseDate)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(headline)
                    .font(.system(size: 38, weight: .medium))
                    .tracking(-1.7)
                    .minimumScaleFactor(0.55)
                    .lineLimit(1)
                Text(subtitle).font(.system(size: 14)).opacity(0.82)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(connected ? Color(red: 0.12, green: 0.15, blue: 0.07) : Color.white)
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.8), value: connected)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.8), value: transitioning)
        .accessibilityElement(children: .combine)
    }
}

// The resting surface stays pixel-identical; only the native pressed state
// adds depth. ButtonStyle preserves the platform's own gesture cancellation.
private struct XVMechanicalButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        configuration.label
            .overlay {
                ZStack {
                    shape.strokeBorder(.black.opacity(0.42), lineWidth: 7)
                        .blur(radius: 5)
                        .offset(y: 2)
                    shape.strokeBorder(
                        LinearGradient(colors: [.black.opacity(0.34), .clear, .white.opacity(0.30)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 1.5)
                }
                .clipShape(shape)
                .opacity(pressed ? 1 : 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .scaleEffect(pressed && !reduceMotion ? 0.974 : 1)
            .offset(y: pressed && !reduceMotion ? 4 : 0)
            .animation(reduceMotion ? nil : (pressed
                ? .easeOut(duration: 0.09)
                : .spring(response: 0.24, dampingFraction: 0.67)), value: pressed)
    }
}

private struct XVTouchPulse: View {
    let start: Date

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            Canvas { context, size in
                let p = min(1, max(0, timeline.date.timeIntervalSince(start) / 0.65))
                let radius = CGFloat(1 - pow(1 - p, 2)) * hypot(size.width, size.height) * 0.62
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let rect = CGRect(x: center.x - radius, y: center.y - radius,
                                  width: radius * 2, height: radius * 2)
                context.stroke(Path(ellipseIn: rect), with: .color(.white.opacity(0.36 * (1 - p))), lineWidth: 1.4)
            }
        }
    }
}

private struct XVWaveField: View, Animatable {
    var progress: Double
    let animated: Bool

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !animated)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                for index in 0..<32 {
                    let i = Double(index)
                    var path = Path()
                    for step in 0...64 {
                        let x = Double(step) / 64
                        let base = 0.10 + i * 0.022
                        let scattered = base + sin(x * (3.2 + i * 0.14) + i * 1.71 + time * 0.14) * 0.16
                        let aligned = 0.33 + sin(x * 5.2 + time * 0.34) * 0.13
                            + (i - 15.5) * (0.012 + 0.009 * (1 + cos(x * 6.0 + time * 0.12)))
                        let y = scattered * (1 - progress) + aligned * progress
                        let point = CGPoint(x: x * size.width, y: y * size.height)
                        if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                    let alpha = 0.11 + progress * 0.39
                    context.stroke(path, with: .color(.white.opacity(alpha)), lineWidth: 0.8)
                }
            }
        }
    }
}
