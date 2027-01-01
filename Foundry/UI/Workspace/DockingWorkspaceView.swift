import AppKit
import SwiftUI

struct DockingWorkspaceView<PanelContent: View>: View {
    @Binding var layout: WorkspaceLayout
    @Binding var canvasEditorOptions: CanvasEditorOptions
    @Binding var canvasViewportWidth: Double
    let canvasScreens: ScreenTokens
    @Binding var canvasAppearance: SiteAppearance
    let appearanceMode: SiteAppearanceMode
    let setAppearanceMode: (SiteAppearanceMode) -> Void
    let openProjectSettings: () -> Void
    let openThemeEditor: () -> Void
    let openSiteCode: () -> Void
    let previewSite: () -> Void
    let isGeneratingPreview: Bool
    let publishSite: () -> Void
    let publishingDestinations: [PublishingDestination]
    let defaultPublishingDestinationID: UUID?
    let selectPublishingDestination: (UUID) -> Void
    let republishAllFiles: () -> Void
    let openPublishingSetup: () -> Void
    let showPartUpdates: () -> Void
    let clipboardDragPayload: String?
    let clipboardPartCount: Int
    let pasteClipboard: () -> Void
    @ViewBuilder let panelContent: (WorkspacePanel) -> PanelContent
    @Environment(WorkspacePresetLibrary.self) private var workspaceLibrary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SceneStorage("foundry.workspace.selectedPresetID") private var selectedWorkspaceIDValue = ""
    @AppStorage(AppPreferenceKey.showsDeveloperPanel) private var showsDeveloperPanel = false
    @State private var isNamingPreset = false
    @State private var isManagingWorkspaces = false
    @State private var presetName = ""
    @State private var inspectorIsTransitioning = false
    @State private var workspacePresentationID = UUID()
    @State private var partUpdateManager = PartUpdateManager.shared

    var body: some View {
        AppKitWorkspaceSplitView(
            layout: $layout,
            showsSidebar: layout.showsSidebar,
            showsInspector: layout.showsInspector,
            toolbarContent: WorkspaceToolbarContent(
                sidebarToggle: AnyView(sidebarToggleButton),
                partUpdates: AnyView(partUpdatesButton),
                theme: AnyView(themeEditorButton),
                workspaces: AnyView(workspacePresetsMenu),
                preview: AnyView(previewSiteButton),
                settings: AnyView(projectSettingsButton),
                publish: AnyView(publishButton),
                inspectorToggle: AnyView(inspectorToggleButton),
                clipboard: AnyView(clipboardButton)
            ),
            inspectorTransitionCompleted: {
                inspectorIsTransitioning = false
            },
            columnContent: { columnBinding in
                innerColumnView(columnBinding)
            }
        )
        .id(workspacePresentationID)
        .ignoresSafeArea(.container, edges: .top)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(minWidth: requiredMinimumWidth)
        .alert("Save Workspace As", isPresented: $isNamingPreset) {
            TextField("Preset name", text: $presetName)
            Button("Cancel", role: .cancel) {}
            Button("Save", action: savePreset)
                .disabled(presetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: {
            Text("Save the current panels, tabs, windows, and column widths.")
        }
        .onChange(of: workspaceLibrary.presets.map(\.id), initial: true) { _, presetIDs in
            if let selectedWorkspaceID, !presetIDs.contains(selectedWorkspaceID) {
                setSelectedWorkspaceID(nil)
            }
        }
        .onAppear {
            restoreInitialWorkspaceSelection()
        }
        .onChange(of: showsDeveloperPanel, initial: true) { _, isVisible in
            layout.setDeveloperPanelVisible(isVisible)
            workspacePresentationID = UUID()
        }
        .background {
            WindowMinimumContentSize(
                width: requiredMinimumWidth,
                height: EditorWindowSize.minimumHeight
            )
            .frame(width: 0, height: 0)
        }
    }

    private func innerColumnView(_ columnBinding: Binding<WorkspaceColumn>) -> AnyView {
        let column = columnBinding.wrappedValue

        if column.role == .canvas {
            return AnyView(
                FixedCanvasColumn(
                    columnID: column.id,
                    editorOptions: $canvasEditorOptions,
                    viewportWidth: $canvasViewportWidth,
                    screens: canvasScreens,
                    appearance: $canvasAppearance,
                    dockBeside: dockBeside,
                    content: { panelContent(.canvas) }
                )
            )
        }

        return AnyView(
            WorkspaceColumnView(
                column: columnBinding,
                usesSidebarMaterial: column.role == .sidebarDock,
                canMoveSelectedTabToNewColumn: column.panels.count > 1 || column.role.isPersistentDock,
                movePanel: movePanel,
                dockBeside: dockBeside,
                moveToNewColumn: { panel in
                    layout.moveToNewColumn(panel, after: column.id)
                },
                detachPanel: { panel in
                    layout.detach(panel)
                },
                panelContent: panelContent
            )
        )
    }

    private var requiredMinimumWidth: CGFloat {
        let visibleColumns = layout.columns.filter { column in
            switch column.role {
            case .sidebarDock:
                layout.showsSidebar
            case .inspectorDock:
                layout.showsInspector
            case .workspace, .canvas:
                true
            }
        }
        return max(EditorWindowSize.minimumWidth, minimumWidth(for: visibleColumns))
    }

    private func minimumWidth(for columns: [WorkspaceColumn]) -> CGFloat {
        let splitDividerWidth: CGFloat = 10
        let columnWidths = columns.reduce(CGFloat.zero) { width, column in
            width + sizing(for: column).minimum
        }
        let dividerWidths = CGFloat(max(columns.count - 1, 0)) * splitDividerWidth
        return columnWidths + dividerWidths
    }

    private func movePanel(_ panel: WorkspacePanel, _ destinationID: UUID, _ target: WorkspacePanel?) {
        // A drop destination invokes this while SwiftUI is updating its targeted
        // state. Defer the layout publication until that update has completed.
        Task { @MainActor in
            await Task.yield()
            layout.move(panel, to: destinationID, before: target)
        }
    }

    private func dockBeside(_ panel: WorkspacePanel, _ columnID: UUID, _ before: Bool) {
        // Side docking is also initiated by a dropDestination callback.
        Task { @MainActor in
            await Task.yield()
            layout.dockAsColumn(panel, beside: columnID, before: before)
        }
    }

    private func sizing(for column: WorkspaceColumn) -> PanelSizing {
        guard !column.panels.isEmpty else {
            switch column.role {
            case .sidebarDock:
                return PanelSizing(panel: .pages)
            case .inspectorDock:
                return PanelSizing(panel: .inspector)
            case .canvas:
                return PanelSizing(panel: .canvas)
            case .workspace:
                return .zero
            }
        }
        return column.panels.map(PanelSizing.init).reduce(.zero) { $0.combined(with: $1) }
    }

    private func preferredWidth(for column: WorkspaceColumn, sizing: PanelSizing) -> CGFloat {
        guard let preferredWidth = column.preferredWidth else { return sizing.ideal }
        return min(max(CGFloat(preferredWidth), sizing.minimum), sizing.maximum)
    }

    private var inspectorToggleButton: some View {
        Button {
            inspectorIsTransitioning = true
            layout.showsInspector.toggle()
        } label: {
            Label("Toggle Inspector", systemImage: "sidebar.trailing")
                .labelStyle(.iconOnly)
        }
        .help(layout.showsInspector ? "Hide Inspector" : "Show Inspector")
    }

    private var sidebarToggleButton: some View {
        Button {
            layout.showsSidebar.toggle()
        } label: {
            Label("Toggle Sidebar", systemImage: "sidebar.leading")
                .labelStyle(.iconOnly)
        }
        .help(layout.showsSidebar ? "Hide Sidebar" : "Show Sidebar")
    }

    private var partUpdatesButton: some View {
        Button(action: showPartUpdates) {
            Label(
                "Part Updates",
                systemImage: partUpdateManager.hasActionableUpdates
                    ? "exclamationmark.arrow.trianglehead.2.clockwise.rotate.90"
                    : "arrow.trianglehead.2.clockwise.rotate.90"
            )
            .labelStyle(.iconOnly)
            .foregroundStyle(partUpdateManager.hasActionableUpdates ? Color.red : Color.primary)
        }
        .help(
            partUpdateManager.hasActionableUpdates
                ? "Part Updates Available"
                : "Check for Part Updates"
        )
    }

    private var clipboardButton: some View {
        let label = Label("Clipboard", systemImage: "doc.on.clipboard")
            .labelStyle(.iconOnly)
        return Group {
            if let clipboardDragPayload {
                Button(action: pasteClipboard) {
                    label
                }
                .help("\(clipboardPartCount == 1 ? "1 Part" : "\(clipboardPartCount) Parts") on the Clipboard — drag onto a page or click to paste")
                .draggable(clipboardDragPayload) {
                    clipboardDragPreview
                }
            } else {
                Button(action: pasteClipboard) {
                    label
                }
                .disabled(true)
                .help("Copy or cut parts to put them on the Clipboard")
            }
        }
    }

    private var clipboardDragPreview: some View {
        Label(
            clipboardPartCount == 1 ? "1 Part" : "\(clipboardPartCount) Parts",
            systemImage: "doc.on.clipboard"
        )
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
    }

    private var previewSiteButton: some View {
        Button(action: previewSite) {
            Group {
                if isGeneratingPreview {
                    Image(systemName: "arrow.trianglehead.2.clockwise.rotate.90")
                        .symbolEffect(.rotate, isActive: !reduceMotion)
                } else {
                    Image(systemName: "safari")
                }
            }
            .frame(width: 18, height: 18)
        }
        .accessibilityLabel(isGeneratingPreview ? "Generating Preview" : "Preview Site")
        .help(isGeneratingPreview ? "Generating preview…" : "Generate and open a production preview")
    }

    private var themeEditorButton: some View {
        Button(action: openThemeEditor) {
            Label("Theme Editor", systemImage: "b.square")
        }
        .labelStyle(.iconOnly)
        .help("Open Theme Editor")
    }

    private var projectSettingsButton: some View {
        ControlGroup {
            Menu {
                ForEach([SiteAppearanceMode.both, .light, .dark], id: \.self) { mode in
                    Button {
                        setAppearanceMode(mode)
                    } label: {
                        if appearanceMode == mode {
                            Label(mode.title, systemImage: "checkmark")
                        } else {
                            Text(mode.title)
                        }
                    }
                }
            } label: {
                Label("Browser Default: \(appearanceMode.title)", systemImage: appearanceMode.symbol)
            }
            .labelStyle(.iconOnly)
            .menuIndicator(.hidden)
            .help("Browser default: \(appearanceMode.title)")
            .overlay(alignment: .trailing) {
                Rectangle()
                    .fill(Color(nsColor: .separatorColor))
                    .frame(width: 1, height: 24)
                    .allowsHitTesting(false)
            }
            Button("Site Settings", systemImage: "gearshape", action: openProjectSettings)
                .labelStyle(.iconOnly)
                .help("Open site settings")
            Button("Site Code", systemImage: "chevron.left.forwardslash.chevron.right", action: openSiteCode)
                .labelStyle(.iconOnly)
                .help("Edit site-wide code")
        }
        .controlGroupStyle(.navigation)
        .fixedSize()
    }

    private var publishButton: some View {
        Group {
            if publishingDestinations.isEmpty {
                Button(action: publishSite) {
                    publishButtonLabel
                }
                .buttonStyle(.bordered)
            } else {
                Menu {
                    ForEach(publishingDestinations) { destination in
                        Toggle(
                            destination.name,
                            isOn: Binding(
                                get: { destination.id == defaultPublishingDestinationID },
                                set: { isSelected in
                                    if isSelected {
                                        selectPublishingDestination(destination.id)
                                    }
                                }
                            )
                        )
                    }

                    Divider()
                    Button("Re-Publish All Files", action: republishAllFiles)
                    Divider()
                    Button("Publishing Setup…", action: openPublishingSetup)
                } label: {
                    publishButtonLabel
                } primaryAction: {
                    publishSite()
                }
                .buttonStyle(.bordered)
            }
        }
        .help("Publish site")
    }

    private var publishButtonLabel: some View {
        Label("Publish", systemImage: "cloud")
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 5)
    }

    private var workspacePresetsMenu: some View {
        Menu("Workspaces", systemImage: "rectangle.split.3x1") {
            Toggle(
                "Default Workspace",
                isOn: Binding(
                    get: { selectedWorkspaceID == nil },
                    set: { _ in
                        layout.reset(includingDeveloperPanel: showsDeveloperPanel)
                        setSelectedWorkspaceID(nil)
                        workspacePresentationID = UUID()
                    }
                )
            )

            if !workspaceLibrary.presets.isEmpty {
                Divider()
                ForEach(workspaceLibrary.presets) { preset in
                    Toggle(
                        preset.name,
                        isOn: Binding(
                            get: { selectedWorkspaceID == preset.id },
                            set: { _ in
                                applyWorkspacePreset(preset.id)
                            }
                        )
                    )
                }
            }

            Divider()
            Button("Save Workspace") {
                saveWorkspace()
            }
            Button("Save Workspace As…") {
                presetName = ""
                isNamingPreset = true
            }

            Divider()
            Button("Manage Workspaces…") {
                isManagingWorkspaces = true
            }
        }
        .menuIndicator(.hidden)
        .help("Save or restore a workspace arrangement")
        .popover(isPresented: $isManagingWorkspaces, arrowEdge: .bottom) {
            WorkspaceManagementPopover(
                presets: workspaceLibrary.presets,
                requestDeletion: { preset in
                    deleteWorkspace(preset.id)
                }
            )
        }
    }

    private var selectedWorkspacePreset: WorkspacePreset? {
        guard let selectedWorkspaceID else { return nil }
        return workspaceLibrary.presets.first(where: { $0.id == selectedWorkspaceID })
    }

    private func saveWorkspace() {
        guard let selectedWorkspaceID,
              let preset = workspaceLibrary.presets.first(where: { $0.id == selectedWorkspaceID }) else {
            presetName = ""
            isNamingPreset = true
            return
        }

        _ = workspaceLibrary.save(name: preset.name, layout: layout, replacing: selectedWorkspaceID)
    }

    private func savePreset() {
        let name = presetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        setSelectedWorkspaceID(workspaceLibrary.save(name: name, layout: layout))
    }

    private func deleteWorkspace(_ id: UUID) {
        workspaceLibrary.delete(id)
        if selectedWorkspaceID == id {
            layout.reset(includingDeveloperPanel: showsDeveloperPanel)
            setSelectedWorkspaceID(nil)
            workspacePresentationID = UUID()
        }
    }

    private func applyWorkspacePreset(_ id: UUID) {
        guard let preset = workspaceLibrary.presets.first(where: { $0.id == id }) else { return }
        var appliedLayout = preset.layout
        appliedLayout.setDeveloperPanelVisible(showsDeveloperPanel)
        layout = appliedLayout
        setSelectedWorkspaceID(id)
        workspacePresentationID = UUID()
    }

    private func restoreInitialWorkspaceSelection() {
        guard selectedWorkspaceID == nil,
              let lastSelectedID = WorkspaceSelectionStore.restored(),
              workspaceLibrary.presets.contains(where: { $0.id == lastSelectedID }) else {
            return
        }
        selectedWorkspaceIDValue = lastSelectedID.uuidString
    }

    private var selectedWorkspaceID: UUID? {
        UUID(uuidString: selectedWorkspaceIDValue)
    }

    private func setSelectedWorkspaceID(_ id: UUID?) {
        selectedWorkspaceIDValue = id?.uuidString ?? ""
        WorkspaceSelectionStore.persist(id)
    }
}

private struct WorkspaceManagementPopover: View {
    let presets: [WorkspacePreset]
    let requestDeletion: (WorkspacePreset) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Workspaces")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

            Divider()

            if presets.isEmpty {
                Text("No saved workspaces")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(presets) { preset in
                            WorkspaceManagementRow(
                                name: preset.name,
                                delete: { requestDeletion(preset) }
                            )
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 360)
            }
        }
        .frame(width: 320)
    }
}

private struct WorkspaceManagementRow: View {
    let name: String
    let delete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(name)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button(role: .destructive, action: delete) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Delete \(name)")
            .help("Delete \(name)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

private struct WorkspaceToolbarContent {
    let sidebarToggle: AnyView
    let partUpdates: AnyView?
    let theme: AnyView
    let workspaces: AnyView
    let preview: AnyView
    let settings: AnyView
    let publish: AnyView
    let inspectorToggle: AnyView
    let clipboard: AnyView
}

private struct AppKitWorkspaceSplitView: NSViewControllerRepresentable {
    @Binding var layout: WorkspaceLayout
    let showsSidebar: Bool
    let showsInspector: Bool
    let toolbarContent: WorkspaceToolbarContent
    let inspectorTransitionCompleted: @MainActor () -> Void
    let columnContent: @MainActor (Binding<WorkspaceColumn>) -> AnyView

    func makeNSViewController(context: Context) -> AppKitWorkspaceSplitViewController {
        AppKitWorkspaceSplitViewController()
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsViewController: AppKitWorkspaceSplitViewController,
        context: Context
    ) -> CGSize? {
        let currentSize = nsViewController.view.bounds.size
        let width = proposal.width ?? currentSize.width
        let height = proposal.height ?? currentSize.height

        guard width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }

    func updateNSViewController(
        _ splitViewController: AppKitWorkspaceSplitViewController,
        context: Context
    ) {
        let layoutBinding = $layout
        let contentBuilder = columnContent
        let transitionCompleted = inspectorTransitionCompleted
        let columns = layout.columns

        splitViewController.update(
            columns: columns,
            showsSidebar: showsSidebar,
            showsInspector: showsInspector,
            toolbarContent: toolbarContent,
            content: { columnID in
                let fallback = columns.first(where: { $0.id == columnID })
                    ?? WorkspaceColumn(role: .workspace, panels: [])
                let columnBinding = Binding<WorkspaceColumn>(
                    get: {
                        layoutBinding.wrappedValue.columns.first(where: { $0.id == columnID })
                            ?? fallback
                    },
                    set: { updatedColumn in
                        guard let index = layoutBinding.wrappedValue.columns.firstIndex(
                            where: { $0.id == columnID }
                        ) else { return }
                        layoutBinding.wrappedValue.columns[index] = updatedColumn
                    }
                )
                return contentBuilder(columnBinding)
            },
            preferredWidthChanged: { columnID, width in
                guard let index = layoutBinding.wrappedValue.columns.firstIndex(
                    where: { $0.id == columnID }
                ) else { return }
                layoutBinding.wrappedValue.columns[index].preferredWidth = Double(width)
            },
            inspectorTransitionCompleted: transitionCompleted
        )
    }
}

@MainActor
private final class AppKitWorkspaceSplitViewController: NSSplitViewController, NSToolbarDelegate {
    private struct OuterEntry {
        let id: UUID
        var column: WorkspaceColumn
        let hostingController: NSHostingController<AnyView>
        let splitViewItem: NSSplitViewItem
        var sizing: PanelSizing
        var preferredWidth: CGFloat
    }

    private enum ToolbarIdentifier {
        static let toolbar = NSToolbar.Identifier("foundry.editor.toolbar")
        static let trailingSeparator = NSToolbarItem.Identifier("foundry.toolbar.inspector-separator")
        static let sidebarToggle = NSToolbarItem.Identifier("foundry.toolbar.sidebar-toggle")
        static let partUpdates = NSToolbarItem.Identifier("foundry.toolbar.part-updates")
        static let leadingSeparator = NSToolbarItem.Identifier("foundry.toolbar.sidebar-separator")
        static let workspaces = NSToolbarItem.Identifier("foundry.toolbar.workspaces")
        static let theme = NSToolbarItem.Identifier("foundry.toolbar.theme")
        static let preview = NSToolbarItem.Identifier("foundry.toolbar.preview")
        static let clipboard = NSToolbarItem.Identifier("foundry.toolbar.clipboard")
        static let settings = NSToolbarItem.Identifier("foundry.toolbar.settings")
        static let publish = NSToolbarItem.Identifier("foundry.toolbar.publish")
        static let inspectorToggle = NSToolbarItem.Identifier("foundry.toolbar.inspector-toggle")
    }

    private let detailSplitViewController = AppKitDetailSplitViewController()
    private lazy var detailContainerController = AppKitDetailContainerViewController(
        detailSplitViewController: detailSplitViewController
    )
    private var sidebarEntry: OuterEntry?
    private var inspectorEntry: OuterEntry?
    private var detailSplitViewItem: NSSplitViewItem?
    private var preferredWidthChanged: (UUID, CGFloat) -> Void = { _, _ in }
    private var inspectorTransitionCompleted: () -> Void = {}
    private var toolbarContent: WorkspaceToolbarContent?
    private weak var configuredToolbarWindow: NSWindow?
    private var toolbarHostingViews: [NSToolbarItem.Identifier: NSHostingView<AnyView>] = [:]
    private var activeDividerIndex: Int?
    private var dividerCommitTask: Task<Void, Never>?
    private var widthApplicationGeneration = 0
    private var visibilityUpdateGeneration = 0
    private var toolbarInstallationScheduled = false
    private var needsInitialWidthApplication = false
    private var isApplyingInitialWidths = false
    private var lastShowsSidebar: Bool?
    private var lastShowsInspector: Bool?
    private var lastColumns: [WorkspaceColumn]?

    private lazy var editorToolbar: NSToolbar = {
        let toolbar = NSToolbar(identifier: ToolbarIdentifier.toolbar)
        toolbar.delegate = self
        toolbar.displayMode = .default
        toolbar.allowsUserCustomization = false
        toolbar.autosavesConfiguration = true
        return toolbar
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        splitView.isVertical = true
        splitView.dividerStyle = .thin
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        scheduleWindowToolbarInstallation()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        scheduleWindowToolbarInstallation()
        guard needsInitialWidthApplication else { return }
        needsInitialWidthApplication = false
        scheduleInitialWidths()
    }

    deinit {
        dividerCommitTask?.cancel()
    }

    func update(
        columns: [WorkspaceColumn],
        showsSidebar: Bool,
        showsInspector: Bool,
        toolbarContent: WorkspaceToolbarContent,
        content: (UUID) -> AnyView,
        preferredWidthChanged: @escaping (UUID, CGFloat) -> Void,
        inspectorTransitionCompleted: @escaping () -> Void
    ) {
        loadViewIfNeeded()
        self.preferredWidthChanged = preferredWidthChanged
        self.inspectorTransitionCompleted = inspectorTransitionCompleted
        self.toolbarContent = toolbarContent
        updateToolbarHostingViews()
        let refreshOnlyChangedColumns = lastColumns.map { $0 != columns } ?? false
        lastColumns = columns

        guard let sidebar = columns.first(where: { $0.role == .sidebarDock }),
              let inspector = columns.first(where: { $0.role == .inspectorDock }) else {
            return
        }
        let detailColumns = columns.filter { $0.role == .workspace || $0.role == .canvas }

        if sidebarEntry?.id != sidebar.id || inspectorEntry?.id != inspector.id {
            rebuildOuterSplit(
                sidebar: sidebar,
                inspector: inspector,
                detailColumns: detailColumns,
                showsSidebar: showsSidebar,
                showsInspector: showsInspector,
                content: content
            )
        } else {
            updateOuterEntries(
                sidebar: sidebar,
                inspector: inspector,
                detailColumns: detailColumns,
                refreshOnlyChangedColumns: refreshOnlyChangedColumns,
                content: content
            )
            scheduleVisibilityUpdate(
                showsSidebar: showsSidebar,
                showsInspector: showsInspector
            )
        }

        detailSplitViewController.update(
            columns: detailColumns,
            showsSidebar: true,
            showsInspector: true,
            content: content,
            refreshOnlyChangedColumns: refreshOnlyChangedColumns,
            preferredWidthChanged: preferredWidthChanged,
            inspectorTransitionCompleted: {}
        )
    }

    private func rebuildOuterSplit(
        sidebar: WorkspaceColumn,
        inspector: WorkspaceColumn,
        detailColumns: [WorkspaceColumn],
        showsSidebar: Bool,
        showsInspector: Bool,
        content: (UUID) -> AnyView
    ) {
        widthApplicationGeneration += 1
        activeDividerIndex = nil
        dividerCommitTask?.cancel()
        dividerCommitTask = nil

        for item in splitViewItems.reversed() {
            removeSplitViewItem(item)
        }

        let sidebarSizing = sizing(for: sidebar)
        let sidebarPreferredWidth = preferredWidth(for: sidebar, sizing: sidebarSizing)
        let sidebarHostingController = NSHostingController(rootView: hostedRootView(content(sidebar.id)))
        sidebarHostingController.sizingOptions = []
        sidebarHostingController.view.frame.size.width = sidebarPreferredWidth
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarHostingController)
        sidebarEntry = OuterEntry(
            id: sidebar.id,
            column: sidebar,
            hostingController: sidebarHostingController,
            splitViewItem: sidebarItem,
            sizing: sidebarSizing,
            preferredWidth: sidebarPreferredWidth
        )

        let detailItem = NSSplitViewItem(viewController: detailContainerController)
        detailSplitViewItem = detailItem

        let inspectorSizing = sizing(for: inspector)
        let inspectorPreferredWidth = preferredWidth(for: inspector, sizing: inspectorSizing)
        let inspectorHostingController = NSHostingController(rootView: hostedRootView(content(inspector.id)))
        inspectorHostingController.sizingOptions = []
        inspectorHostingController.view.frame.size.width = inspectorPreferredWidth
        let inspectorItem = NSSplitViewItem(inspectorWithViewController: inspectorHostingController)
        // Keep the inspector below the titlebar; only the sidebar should
        // extend its material through the full window height.
        inspectorItem.allowsFullHeightLayout = false
        inspectorEntry = OuterEntry(
            id: inspector.id,
            column: inspector,
            hostingController: inspectorHostingController,
            splitViewItem: inspectorItem,
            sizing: inspectorSizing,
            preferredWidth: inspectorPreferredWidth
        )

        configureOuterItems(detailColumns: detailColumns)
        sidebarItem.isCollapsed = !showsSidebar
        inspectorItem.isCollapsed = !showsInspector
        addSplitViewItem(sidebarItem)
        addSplitViewItem(detailItem)
        addSplitViewItem(inspectorItem)
        sidebarItem.isCollapsed = !showsSidebar
        inspectorItem.isCollapsed = !showsInspector

        lastShowsSidebar = showsSidebar
        lastShowsInspector = showsInspector
        needsInitialWidthApplication = true
        view.needsLayout = true
        scheduleWindowToolbarInstallation()
    }

    private func updateOuterEntries(
        sidebar: WorkspaceColumn,
        inspector: WorkspaceColumn,
        detailColumns: [WorkspaceColumn],
        refreshOnlyChangedColumns: Bool,
        content: (UUID) -> AnyView
    ) {
        if var entry = sidebarEntry {
            entry.sizing = sizing(for: sidebar)
            entry.preferredWidth = preferredWidth(for: sidebar, sizing: entry.sizing)
            if !refreshOnlyChangedColumns || contentChanged(from: entry.column, to: sidebar) {
                entry.hostingController.rootView = hostedRootView(content(sidebar.id))
            }
            entry.column = sidebar
            sidebarEntry = entry
        }
        if var entry = inspectorEntry {
            entry.sizing = sizing(for: inspector)
            entry.preferredWidth = preferredWidth(for: inspector, sizing: entry.sizing)
            if !refreshOnlyChangedColumns || contentChanged(from: entry.column, to: inspector) {
                entry.hostingController.rootView = hostedRootView(content(inspector.id))
            }
            entry.column = inspector
            inspectorEntry = entry
        }
        configureOuterItems(detailColumns: detailColumns)
    }

    private func contentChanged(from previous: WorkspaceColumn, to current: WorkspaceColumn) -> Bool {
        previous.role != current.role
            || previous.panels != current.panels
            || previous.selectedPanel != current.selectedPanel
    }

    private func configureOuterItems(detailColumns: [WorkspaceColumn]) {
        if let sidebarEntry {
            configurePersistentDock(sidebarEntry)
        }
        if let inspectorEntry {
            configurePersistentDock(inspectorEntry)
        }
        if let detailSplitViewItem {
            detailSplitViewItem.minimumThickness = minimumWidth(for: detailColumns)
            detailSplitViewItem.maximumThickness = NSSplitViewItem.unspecifiedDimension
            detailSplitViewItem.automaticMaximumThickness = NSSplitViewItem.unspecifiedDimension
            detailSplitViewItem.holdingPriority = .defaultLow
        }
    }

    private func configurePersistentDock(_ entry: OuterEntry) {
        let item = entry.splitViewItem
        item.minimumThickness = entry.sizing.minimum
        item.maximumThickness = entry.sizing.maximum.isFinite
            ? entry.sizing.maximum
            : NSSplitViewItem.unspecifiedDimension
        item.automaticMaximumThickness = NSSplitViewItem.unspecifiedDimension
        item.holdingPriority = NSLayoutConstraint.Priority(rawValue: 489)
        item.canCollapse = true
        item.canCollapseFromWindowResize = false
        item.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
    }

    private func minimumWidth(for columns: [WorkspaceColumn]) -> CGFloat {
        let paneWidths = columns.reduce(CGFloat.zero) { $0 + sizing(for: $1).minimum }
        let dividers = CGFloat(max(columns.count - 1, 0)) * splitView.dividerThickness
        return paneWidths + dividers
    }

    private func scheduleInitialWidths() {
        widthApplicationGeneration += 1
        let generation = widthApplicationGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in
            guard let self, generation == self.widthApplicationGeneration else { return }
            self.applyInitialWidths()
        }
    }

    private func applyInitialWidths() {
        guard splitView.arrangedSubviews.count == 3,
              let sidebarEntry,
              let inspectorEntry,
              let detailSplitViewItem else {
            return
        }

        let dividerSpace = splitView.dividerThickness * 2
        let availableWidth = max(splitView.bounds.width - dividerSpace, 0)
        let detailMinimum = detailSplitViewItem.minimumThickness
        var sidebarWidth = sidebarEntry.splitViewItem.isCollapsed ? 0 : sidebarEntry.preferredWidth
        var inspectorWidth = inspectorEntry.splitViewItem.isCollapsed ? 0 : inspectorEntry.preferredWidth
        let panelIdealTotal = sidebarWidth + inspectorWidth
        let panelMinimumTotal = (sidebarEntry.splitViewItem.isCollapsed ? 0 : sidebarEntry.sizing.minimum)
            + (inspectorEntry.splitViewItem.isCollapsed ? 0 : inspectorEntry.sizing.minimum)
        let availablePanelWidth = max(availableWidth - detailMinimum, 0)

        if panelIdealTotal > availablePanelWidth {
            let capacity = panelIdealTotal - panelMinimumTotal
            let shortage = panelIdealTotal - availablePanelWidth
            let fraction = capacity > 0 ? min(shortage / capacity, 1) : 1
            if !sidebarEntry.splitViewItem.isCollapsed {
                sidebarWidth -= (sidebarEntry.preferredWidth - sidebarEntry.sizing.minimum) * fraction
            }
            if !inspectorEntry.splitViewItem.isCollapsed {
                inspectorWidth -= (inspectorEntry.preferredWidth - inspectorEntry.sizing.minimum) * fraction
            }
        }

        isApplyingInitialWidths = true
        defer { isApplyingInitialWidths = false }
        splitView.setPosition(sidebarWidth, ofDividerAt: 0)
        splitView.setPosition(splitView.bounds.width - inspectorWidth, ofDividerAt: 1)
    }

    private func scheduleVisibilityUpdate(showsSidebar: Bool, showsInspector: Bool) {
        visibilityUpdateGeneration += 1
        let generation = visibilityUpdateGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in
            guard let self, generation == self.visibilityUpdateGeneration else { return }
            self.updateSidebarVisibility(showsSidebar, animated: true)
            self.updateInspectorVisibility(showsInspector, animated: true)
        }
    }

    private func updateSidebarVisibility(_ showsSidebar: Bool, animated: Bool) {
        guard let sidebarEntry else {
            lastShowsSidebar = showsSidebar
            return
        }
        let visibilityChanged = lastShowsSidebar != showsSidebar
        guard visibilityChanged || sidebarEntry.splitViewItem.isCollapsed == showsSidebar else { return }
        let shouldAnimate = animated && visibilityChanged && lastShowsSidebar != nil
            && view.window?.isVisible == true
        lastShowsSidebar = showsSidebar
        guard shouldAnimate else {
            sidebarEntry.splitViewItem.isCollapsed = !showsSidebar
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            sidebarEntry.splitViewItem.animator().isCollapsed = !showsSidebar
        }
    }

    private func updateInspectorVisibility(_ showsInspector: Bool, animated: Bool) {
        guard let inspectorEntry else {
            lastShowsInspector = showsInspector
            return
        }
        let visibilityChanged = lastShowsInspector != showsInspector
        guard visibilityChanged || inspectorEntry.splitViewItem.isCollapsed == showsInspector else { return }
        let shouldAnimate = animated && visibilityChanged && lastShowsInspector != nil
            && view.window?.isVisible == true
        lastShowsInspector = showsInspector
        guard shouldAnimate else {
            inspectorEntry.splitViewItem.isCollapsed = !showsInspector
            inspectorTransitionCompleted()
            return
        }
        let transitionCompleted = inspectorTransitionCompleted
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            inspectorEntry.splitViewItem.animator().isCollapsed = !showsInspector
        } completionHandler: {
            Task { @MainActor in
                transitionCompleted()
            }
        }
    }

    override func splitView(
        _ splitView: NSSplitView,
        constrainSplitPosition proposedPosition: CGFloat,
        ofSubviewAt dividerIndex: Int
    ) -> CGFloat {
        guard !isApplyingInitialWidths,
              NSEvent.pressedMouseButtons & 1 == 1 else {
            return proposedPosition
        }
        activeDividerIndex = dividerIndex
        scheduleDividerWidthCommit()
        return proposedPosition
    }

    private func scheduleDividerWidthCommit() {
        dividerCommitTask?.cancel()
        dividerCommitTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let self else { return }
            if NSEvent.pressedMouseButtons & 1 == 1 {
                self.scheduleDividerWidthCommit()
            } else {
                self.finishDividerDrag()
            }
        }
    }

    private func finishDividerDrag() {
        defer {
            activeDividerIndex = nil
            dividerCommitTask = nil
        }
        guard let dividerIndex = activeDividerIndex else { return }

        if dividerIndex == 0,
           var sidebarEntry,
           !sidebarEntry.splitViewItem.isCollapsed {
            let width = constrained(splitView.arrangedSubviews[0].frame.width, for: sidebarEntry.sizing)
            sidebarEntry.preferredWidth = width
            self.sidebarEntry = sidebarEntry
            preferredWidthChanged(sidebarEntry.id, width)
        } else if dividerIndex == 1,
                  var inspectorEntry,
                  !inspectorEntry.splitViewItem.isCollapsed {
            let width = constrained(splitView.arrangedSubviews[2].frame.width, for: inspectorEntry.sizing)
            inspectorEntry.preferredWidth = width
            self.inspectorEntry = inspectorEntry
            preferredWidthChanged(inspectorEntry.id, width)
        }
    }

    private func constrained(_ width: CGFloat, for sizing: PanelSizing) -> CGFloat {
        min(max(width, sizing.minimum), sizing.maximum)
    }

    private func scheduleWindowToolbarInstallation() {
        guard !toolbarInstallationScheduled else { return }
        toolbarInstallationScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.toolbarInstallationScheduled = false
            self.installWindowToolbarIfNeeded()
        }
    }

    private func installWindowToolbarIfNeeded() {
        guard splitViewItems.count == 3,
              toolbarContent != nil,
              let window = view.window else {
            return
        }
        // Layout runs repeatedly during resizing. Configure only when this
        // controller attaches its toolbar, not on every layout pass.
        guard configuredToolbarWindow !== window || window.toolbar !== editorToolbar else { return }
        configuredToolbarWindow = window
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        if window.toolbar !== editorToolbar {
            window.toolbar = editorToolbar
        }
        // Include the new item in already-saved toolbar configurations too.
        if !editorToolbar.items.contains(where: { $0.itemIdentifier == ToolbarIdentifier.theme }),
           let workspaceIndex = editorToolbar.items.firstIndex(where: { $0.itemIdentifier == ToolbarIdentifier.workspaces }) {
            editorToolbar.insertItem(withItemIdentifier: ToolbarIdentifier.theme, at: workspaceIndex)
            editorToolbar.insertItem(withItemIdentifier: .space, at: workspaceIndex + 1)
        }
        // Include the clipboard in already-saved toolbar configurations too.
        if !editorToolbar.items.contains(where: { $0.itemIdentifier == ToolbarIdentifier.clipboard }),
           let themeIndex = editorToolbar.items.firstIndex(where: { $0.itemIdentifier == ToolbarIdentifier.theme }) {
            editorToolbar.insertItem(withItemIdentifier: ToolbarIdentifier.clipboard, at: themeIndex)
            editorToolbar.insertItem(withItemIdentifier: .space, at: themeIndex + 1)
        }
        // A saved toolbar from the previous experiment may omit this item.
        if !editorToolbar.items.contains(where: { $0.itemIdentifier == ToolbarIdentifier.trailingSeparator }),
           let settingsIndex = editorToolbar.items.firstIndex(where: { $0.itemIdentifier == ToolbarIdentifier.settings }) {
            editorToolbar.insertItem(withItemIdentifier: ToolbarIdentifier.trailingSeparator, at: settingsIndex)
            editorToolbar.insertItem(withItemIdentifier: .flexibleSpace, at: settingsIndex + 1)
        }
    }

    private func updateToolbarHostingViews() {
        updatePartUpdatesToolbarItem()
        for (identifier, hostingView) in toolbarHostingViews {
            guard let content = toolbarView(for: identifier) else { continue }
            hostingView.rootView = content
        }
    }

    private func updatePartUpdatesToolbarItem() {
        let identifier = ToolbarIdentifier.partUpdates
        let existingIndex = editorToolbar.items.firstIndex { $0.itemIdentifier == identifier }
        if toolbarContent?.partUpdates != nil, existingIndex == nil {
            let sidebarIndex = editorToolbar.items.firstIndex {
                $0.itemIdentifier == ToolbarIdentifier.sidebarToggle
            } ?? -1
            editorToolbar.insertItem(withItemIdentifier: .space, at: sidebarIndex + 1)
            editorToolbar.insertItem(withItemIdentifier: identifier, at: sidebarIndex + 2)
        } else if toolbarContent?.partUpdates == nil, let existingIndex {
            editorToolbar.removeItem(at: existingIndex)
            let spacerIndex = existingIndex - 1
            if editorToolbar.items.indices.contains(spacerIndex),
               editorToolbar.items[spacerIndex].itemIdentifier == .space {
                editorToolbar.removeItem(at: spacerIndex)
            }
            toolbarHostingViews.removeValue(forKey: identifier)
        }
    }

    private func toolbarView(for identifier: NSToolbarItem.Identifier) -> AnyView? {
        guard let toolbarContent else { return nil }
        switch identifier {
        case ToolbarIdentifier.sidebarToggle: return toolbarContent.sidebarToggle
        case ToolbarIdentifier.partUpdates: return toolbarContent.partUpdates
        case ToolbarIdentifier.theme: return toolbarContent.theme
        case ToolbarIdentifier.workspaces: return toolbarContent.workspaces
        case ToolbarIdentifier.preview: return toolbarContent.preview
        case ToolbarIdentifier.settings: return toolbarContent.settings
        case ToolbarIdentifier.publish: return toolbarContent.publish
        case ToolbarIdentifier.inspectorToggle: return toolbarContent.inspectorToggle
        case ToolbarIdentifier.clipboard: return toolbarContent.clipboard
        default: return nil
        }
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        var identifiers = [
            ToolbarIdentifier.sidebarToggle,
            ToolbarIdentifier.leadingSeparator,
            ToolbarIdentifier.clipboard,
            .space,
            ToolbarIdentifier.theme,
            .space,
            ToolbarIdentifier.workspaces,
            .space,
            ToolbarIdentifier.preview,
            .flexibleSpace,
            ToolbarIdentifier.trailingSeparator,
            .flexibleSpace,
            ToolbarIdentifier.settings,
            .space,
            ToolbarIdentifier.publish,
            .space,
            ToolbarIdentifier.inspectorToggle
        ]
        if toolbarContent?.partUpdates != nil {
            identifiers.insert(contentsOf: [.space, ToolbarIdentifier.partUpdates], at: 1)
        }
        return identifiers
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        switch itemIdentifier {
        case ToolbarIdentifier.trailingSeparator:
            return NSTrackingSeparatorToolbarItem(
                identifier: itemIdentifier,
                splitView: splitView,
                dividerIndex: 1
            )
        case ToolbarIdentifier.leadingSeparator:
            return NSTrackingSeparatorToolbarItem(
                identifier: itemIdentifier,
                splitView: splitView,
                dividerIndex: 0
            )
        default:
            guard let content = toolbarView(for: itemIdentifier) else { return nil }
            let hostingView = NSHostingView(rootView: content)
            toolbarHostingViews[itemIdentifier] = hostingView
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            let label = toolbarLabel(for: itemIdentifier)
            item.label = label
            item.paletteLabel = label
            item.view = hostingView
            item.visibilityPriority = itemIdentifier == ToolbarIdentifier.inspectorToggle
                || itemIdentifier == ToolbarIdentifier.sidebarToggle
                ? .user
                : .standard
            return item
        }
    }


    private func toolbarLabel(for identifier: NSToolbarItem.Identifier) -> String {
        switch identifier {
        case ToolbarIdentifier.sidebarToggle: "Sidebar"
        case ToolbarIdentifier.partUpdates: "Part Updates"
        case ToolbarIdentifier.theme: "Theme Editor"
        case ToolbarIdentifier.clipboard: "Clipboard"
        case ToolbarIdentifier.workspaces: "Workspaces"
        case ToolbarIdentifier.preview: "Preview"
        case ToolbarIdentifier.settings: "Settings"
        case ToolbarIdentifier.publish: "Publish"
        case ToolbarIdentifier.inspectorToggle: "Inspector"
        default: ""
        }
    }

    private func sizing(for column: WorkspaceColumn) -> PanelSizing {
        guard !column.panels.isEmpty else {
            switch column.role {
            case .sidebarDock: return PanelSizing(panel: .pages)
            case .inspectorDock: return PanelSizing(panel: .inspector)
            case .canvas: return PanelSizing(panel: .canvas)
            case .workspace: return .zero
            }
        }
        return column.panels.map(PanelSizing.init).reduce(.zero) { $0.combined(with: $1) }
    }

    private func preferredWidth(for column: WorkspaceColumn, sizing: PanelSizing) -> CGFloat {
        guard let preferredWidth = column.preferredWidth else { return sizing.ideal }
        return constrained(CGFloat(preferredWidth), for: sizing)
    }

    private func hostedRootView(_ content: AnyView) -> AnyView {
        AnyView(content.frame(maxWidth: .infinity, maxHeight: .infinity))
    }
}

@MainActor
private final class AppKitDetailContainerViewController: NSViewController {
    private let detailSplitViewController: AppKitDetailSplitViewController

    init(detailSplitViewController: AppKitDetailSplitViewController) {
        self.detailSplitViewController = detailSplitViewController
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let containerView = NSView()
        containerView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        containerView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view = containerView

        addChild(detailSplitViewController)
        let detailView = detailSplitViewController.view
        detailView.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(detailView)
        NSLayoutConstraint.activate([
            detailView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            detailView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            detailView.topAnchor.constraint(equalTo: containerView.safeAreaLayoutGuide.topAnchor),
            detailView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor)
        ])
    }
}

@MainActor
private final class AppKitDetailSplitViewController: NSSplitViewController {
    private struct Entry {
        let id: UUID
        var column: WorkspaceColumn
        let hostingController: NSHostingController<AnyView>
        let splitViewItem: NSSplitViewItem
        var sizing: PanelSizing
        var preferredWidth: CGFloat
    }

    private var entries: [Entry] = []
    private var preferredWidthChanged: (UUID, CGFloat) -> Void = { _, _ in }
    private var inspectorTransitionCompleted: () -> Void = {}
    private var lastShowsSidebar: Bool?
    private var lastShowsInspector: Bool?
    private var activeDividerIndex: Int?
    private var dividerCommitTask: Task<Void, Never>?
    private var widthApplicationGeneration = 0
    private var visibilityUpdateGeneration = 0
    private var needsInitialWidthApplication = false
    private var isApplyingInitialWidths = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        splitView.isVertical = true
        splitView.dividerStyle = .thin
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        guard needsInitialWidthApplication else { return }
        needsInitialWidthApplication = false
        scheduleInitialWidths()
    }

    deinit {
        dividerCommitTask?.cancel()
    }

    func update(
        columns: [WorkspaceColumn],
        showsSidebar: Bool,
        showsInspector: Bool,
        content: (UUID) -> AnyView,
        refreshOnlyChangedColumns: Bool,
        preferredWidthChanged: @escaping (UUID, CGFloat) -> Void,
        inspectorTransitionCompleted: @escaping () -> Void
    ) {
        loadViewIfNeeded()
        self.preferredWidthChanged = preferredWidthChanged
        self.inspectorTransitionCompleted = inspectorTransitionCompleted

        let needsRebuild = entries.map(\.id) != columns.map(\.id)
        if needsRebuild {
            rebuild(
                columns: columns,
                showsSidebar: showsSidebar,
                showsInspector: showsInspector,
                content: content
            )
            return
        }

        for index in entries.indices {
            let column = columns[index]
            entries[index].sizing = sizing(for: column)
            entries[index].preferredWidth = preferredWidth(for: column, sizing: entries[index].sizing)
            if !refreshOnlyChangedColumns || contentChanged(from: entries[index].column, to: column) {
                entries[index].hostingController.rootView = hostedRootView(content(column.id))
            }
            entries[index].column = column
            configureSplitViewItem(at: index)
        }

        scheduleVisibilityUpdate(
            showsSidebar: showsSidebar,
            showsInspector: showsInspector
        )
    }

    private func rebuild(
        columns: [WorkspaceColumn],
        showsSidebar: Bool,
        showsInspector: Bool,
        content: (UUID) -> AnyView
    ) {
        widthApplicationGeneration += 1
        activeDividerIndex = nil
        dividerCommitTask?.cancel()
        dividerCommitTask = nil

        for item in splitViewItems.reversed() {
            removeSplitViewItem(item)
        }
        entries.removeAll(keepingCapacity: true)

        for column in columns {
            let hostingController = NSHostingController(rootView: hostedRootView(content(column.id)))
            hostingController.sizingOptions = []
            let item: NSSplitViewItem
            switch column.role {
            case .sidebarDock:
                item = NSSplitViewItem(sidebarWithViewController: hostingController)
            case .inspectorDock:
                item = NSSplitViewItem(inspectorWithViewController: hostingController)
            case .workspace, .canvas:
                item = NSSplitViewItem(viewController: hostingController)
            }
            let panelSizing = sizing(for: column)
            let panelPreferredWidth = preferredWidth(for: column, sizing: panelSizing)
            hostingController.view.frame.size.width = panelPreferredWidth
            entries.append(
                Entry(
                    id: column.id,
                    column: column,
                    hostingController: hostingController,
                    splitViewItem: item,
                    sizing: panelSizing,
                    preferredWidth: panelPreferredWidth
                )
            )
            configureSplitViewItem(at: entries.index(before: entries.endIndex))
            if column.role == .sidebarDock {
                item.isCollapsed = !showsSidebar
            } else if column.role == .inspectorDock {
                item.isCollapsed = !showsInspector
            }
            addSplitViewItem(item)
        }

        lastShowsSidebar = showsSidebar
        lastShowsInspector = showsInspector
        needsInitialWidthApplication = true
        view.needsLayout = true
    }

    private func configureSplitViewItem(at index: Int) {
        let entry = entries[index]
        let item = entry.splitViewItem
        item.minimumThickness = entry.sizing.minimum
        item.maximumThickness = entry.sizing.maximum.isFinite
            ? entry.sizing.maximum
            : NSSplitViewItem.unspecifiedDimension
        item.holdingPriority = entry.column.role == .canvas
            ? .defaultLow
            : NSLayoutConstraint.Priority(rawValue: 489)
        item.automaticMaximumThickness = NSSplitViewItem.unspecifiedDimension

        if entry.column.role == .sidebarDock || entry.column.role == .inspectorDock {
            item.canCollapse = true
            item.canCollapseFromWindowResize = false
            item.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
        }
    }

    private func updateSidebarVisibility(_ showsSidebar: Bool, animated: Bool) {
        guard let sidebar = entries.first(where: { $0.column.role == .sidebarDock }) else {
            lastShowsSidebar = showsSidebar
            return
        }
        let visibilityChanged = lastShowsSidebar != showsSidebar
        guard visibilityChanged || sidebar.splitViewItem.isCollapsed == showsSidebar else { return }
        let shouldAnimate = animated && visibilityChanged && lastShowsSidebar != nil
            && view.window?.isVisible == true
        lastShowsSidebar = showsSidebar

        guard shouldAnimate else {
            sidebar.splitViewItem.isCollapsed = !showsSidebar
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            sidebar.splitViewItem.animator().isCollapsed = !showsSidebar
        }
    }

    private func scheduleVisibilityUpdate(showsSidebar: Bool, showsInspector: Bool) {
        visibilityUpdateGeneration += 1
        let generation = visibilityUpdateGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in
            guard let self, generation == self.visibilityUpdateGeneration else { return }
            self.updateSidebarVisibility(showsSidebar, animated: true)
            self.updateInspectorVisibility(showsInspector, animated: true)
        }
    }

    private func updateInspectorVisibility(_ showsInspector: Bool, animated: Bool) {
        guard let inspector = entries.first(where: { $0.column.role == .inspectorDock }) else {
            lastShowsInspector = showsInspector
            return
        }
        let visibilityChanged = lastShowsInspector != showsInspector
        guard visibilityChanged || inspector.splitViewItem.isCollapsed == showsInspector else { return }
        let shouldAnimate = animated && visibilityChanged && lastShowsInspector != nil
            && view.window?.isVisible == true
        lastShowsInspector = showsInspector

        guard shouldAnimate else {
            inspector.splitViewItem.isCollapsed = !showsInspector
            inspectorTransitionCompleted()
            return
        }

        let transitionCompleted = inspectorTransitionCompleted
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            inspector.splitViewItem.animator().isCollapsed = !showsInspector
        } completionHandler: {
            Task { @MainActor in
                transitionCompleted()
            }
        }
    }

    private func scheduleInitialWidths() {
        widthApplicationGeneration += 1
        let generation = widthApplicationGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in
            guard let self, generation == self.widthApplicationGeneration else { return }
            self.applyInitialWidths()
        }
    }

    private func applyInitialWidths() {
        guard entries.count == splitView.arrangedSubviews.count,
              let canvasIndex = entries.firstIndex(where: { $0.column.role == .canvas }) else {
            return
        }
        let totalPaneWidth = splitView.arrangedSubviews.reduce(CGFloat.zero) { $0 + $1.frame.width }
        let dividerSpace = max(splitView.bounds.width - totalPaneWidth, 0)
        let availableWidth = max(splitView.bounds.width - dividerSpace, 0)
        guard availableWidth > 0 else { return }

        var targets = Array(repeating: CGFloat.zero, count: entries.count)
        var resizablePanelIndices: [Int] = []
        var panelIdealTotal: CGFloat = 0
        var panelMinimumTotal: CGFloat = 0

        for index in entries.indices where index != canvasIndex {
            let entry = entries[index]
            guard !entry.splitViewItem.isCollapsed else { continue }
            targets[index] = entry.preferredWidth
            resizablePanelIndices.append(index)
            panelIdealTotal += entry.preferredWidth
            panelMinimumTotal += entry.sizing.minimum
        }

        let canvasMinimum = entries[canvasIndex].sizing.minimum
        let panelSpace = max(availableWidth - canvasMinimum, 0)
        if panelIdealTotal > panelSpace {
            let capacity = panelIdealTotal - panelMinimumTotal
            let shortage = panelIdealTotal - panelSpace
            let fraction = capacity > 0 ? min(shortage / capacity, 1) : 1
            for index in resizablePanelIndices {
                let entry = entries[index]
                targets[index] -= (entry.preferredWidth - entry.sizing.minimum) * fraction
            }
        }

        let allocatedPanels = resizablePanelIndices.reduce(CGFloat.zero) { $0 + targets[$1] }
        targets[canvasIndex] = max(availableWidth - allocatedPanels, canvasMinimum)

        isApplyingInitialWidths = true
        defer { isApplyingInitialWidths = false }

        let dividerThickness = entries.count > 1
            ? dividerSpace / CGFloat(entries.count - 1)
            : 0
        var position = splitView.bounds.minX
        for dividerIndex in 0..<max(entries.count - 1, 0) {
            position += targets[dividerIndex]
            splitView.setPosition(position, ofDividerAt: dividerIndex)
            position += dividerThickness
        }
    }

    private func contentChanged(from previous: WorkspaceColumn, to current: WorkspaceColumn) -> Bool {
        previous.role != current.role
            || previous.panels != current.panels
            || previous.selectedPanel != current.selectedPanel
    }

    override func splitView(
        _ splitView: NSSplitView,
        constrainSplitPosition proposedPosition: CGFloat,
        ofSubviewAt dividerIndex: Int
    ) -> CGFloat {
        guard !isApplyingInitialWidths,
              NSEvent.pressedMouseButtons & 1 == 1 else {
            return proposedPosition
        }
        activeDividerIndex = dividerIndex
        scheduleDividerWidthCommit()
        return proposedPosition
    }

    private func scheduleDividerWidthCommit() {
        dividerCommitTask?.cancel()
        dividerCommitTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let self else { return }
            if NSEvent.pressedMouseButtons & 1 == 1 {
                self.scheduleDividerWidthCommit()
            } else {
                self.finishDividerDrag()
            }
        }
    }

    private func finishDividerDrag() {
        defer {
            activeDividerIndex = nil
            dividerCommitTask = nil
        }
        guard let dividerIndex = activeDividerIndex else { return }

        for index in [dividerIndex, dividerIndex + 1] where entries.indices.contains(index) {
            guard entries[index].column.role != .canvas,
                  !entries[index].splitViewItem.isCollapsed else {
                continue
            }
            let width = min(
                max(splitView.arrangedSubviews[index].frame.width, entries[index].sizing.minimum),
                entries[index].sizing.maximum
            )
            entries[index].preferredWidth = width
            preferredWidthChanged(entries[index].id, width)
        }
    }

    private func sizing(for column: WorkspaceColumn) -> PanelSizing {
        guard !column.panels.isEmpty else {
            switch column.role {
            case .sidebarDock:
                return PanelSizing(panel: .pages)
            case .inspectorDock:
                return PanelSizing(panel: .inspector)
            case .canvas:
                return PanelSizing(panel: .canvas)
            case .workspace:
                return .zero
            }
        }
        return column.panels.map(PanelSizing.init).reduce(.zero) { $0.combined(with: $1) }
    }

    private func preferredWidth(for column: WorkspaceColumn, sizing: PanelSizing) -> CGFloat {
        guard let preferredWidth = column.preferredWidth else { return sizing.ideal }
        return min(max(CGFloat(preferredWidth), sizing.minimum), sizing.maximum)
    }

    private func hostedRootView(_ content: AnyView) -> AnyView {
        AnyView(content.frame(maxWidth: .infinity, maxHeight: .infinity))
    }
}

private struct WindowMinimumContentSize: NSViewRepresentable {
    let width: CGFloat
    let height: CGFloat

    func makeNSView(context: Context) -> WindowMinimumSizeReaderView {
        let view = WindowMinimumSizeReaderView()
        view.minimumContentSize = NSSize(width: width, height: height)
        return view
    }

    func updateNSView(_ nsView: WindowMinimumSizeReaderView, context: Context) {
        nsView.minimumContentSize = NSSize(width: width, height: height)
    }
}

final class WindowMinimumSizeReaderView: NSView {
    private weak var observedWindow: NSWindow?
    private var windowObservers: [NSObjectProtocol] = []
    private var isApplyingMinimumContentSize = false
    private var minimumSizeCheckScheduled = false

    var minimumContentSize = NSSize.zero {
        didSet {
            applyMinimumContentSize()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observeWindow()
        applyMinimumContentSize()
    }

    deinit {
        stopObservingWindow()
    }

    private func observeWindow() {
        guard observedWindow !== window else { return }
        stopObservingWindow()
        observedWindow = window
        guard let window else { return }

        let center = NotificationCenter.default
        windowObservers = [
            NSWindow.willStartLiveResizeNotification,
            NSWindow.didResizeNotification
        ].map { notification in
            center.addObserver(forName: notification, object: window, queue: .main) { [weak self] _ in
                // A resize notification can arrive inside setFrame, before
                // contentLayoutRect reflects the new size. Read it next turn.
                self?.scheduleMinimumSizeCheck()
            }
        }
    }

    private func stopObservingWindow() {
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers.removeAll()
        observedWindow = nil
    }

    private func applyMinimumContentSize() {
        guard let window else { return }
        guard !isApplyingMinimumContentSize else {
            scheduleMinimumSizeCheck()
            return
        }
        isApplyingMinimumContentSize = true
        defer { isApplyingMinimumContentSize = false }

        let contentBounds = window.contentView?.bounds.size ?? window.contentLayoutRect.size
        let layoutSize = window.contentLayoutRect.size
        let windowChrome = NSSize(
            width: max(contentBounds.width - layoutSize.width, 0),
            height: max(contentBounds.height - layoutSize.height, 0)
        )
        let effectiveContentMinimum = NSSize(
            width: minimumContentSize.width + windowChrome.width,
            height: minimumContentSize.height + windowChrome.height
        )

        if abs(window.contentMinSize.width - effectiveContentMinimum.width) > 0.5
            || abs(window.contentMinSize.height - effectiveContentMinimum.height) > 0.5 {
            window.contentMinSize = effectiveContentMinimum
        }

        let missingWidth = max(minimumContentSize.width - layoutSize.width, 0)
        let missingHeight = max(minimumContentSize.height - layoutSize.height, 0)
        guard missingWidth > 0.5 || missingHeight > 0.5 else {
            return
        }

        let currentFrame = window.frame
        var targetFrame = currentFrame
        targetFrame.size.width += missingWidth
        targetFrame.size.height += missingHeight
        targetFrame.origin.y = currentFrame.maxY - targetFrame.height

        if let visibleFrame = window.screen?.visibleFrame {
            targetFrame.origin.x = min(
                max(targetFrame.minX, visibleFrame.minX),
                max(visibleFrame.maxX - targetFrame.width, visibleFrame.minX)
            )
            targetFrame.origin.y = max(targetFrame.minY, visibleFrame.minY)
        }

        window.setFrame(targetFrame, display: true)
    }

    private func scheduleMinimumSizeCheck() {
        guard !minimumSizeCheckScheduled else { return }
        minimumSizeCheckScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.minimumSizeCheckScheduled = false
            self.applyMinimumContentSize()
        }
    }
}


nonisolated private struct PanelSizing {
    let minimum: CGFloat
    let ideal: CGFloat
    let maximum: CGFloat

    static let zero = PanelSizing(minimum: 0, ideal: 0, maximum: 0)

    init(panel: WorkspacePanel) {
        switch panel {
        case .pages:
            self.init(minimum: 180, ideal: 230, maximum: 300)
        case .parts, .reusableParts, .globalParts:
            self.init(minimum: 210, ideal: 260, maximum: 330)
        case .structure:
            self.init(minimum: 230, ideal: 290, maximum: 380)
        case .assets:
            self.init(minimum: 220, ideal: 280, maximum: 360)
        case .developer:
            self.init(minimum: 260, ideal: 340, maximum: 520)
        case .inspector:
            self.init(minimum: 380, ideal: 380, maximum: 494)
        case .canvas:
            self.init(minimum: 400, ideal: 760, maximum: .infinity)
        }
    }

    init(minimum: CGFloat, ideal: CGFloat, maximum: CGFloat) {
        self.minimum = minimum
        self.ideal = ideal
        self.maximum = maximum
    }

    func combined(with other: PanelSizing) -> PanelSizing {
        PanelSizing(
            minimum: max(minimum, other.minimum),
            ideal: max(ideal, other.ideal),
            maximum: max(maximum, other.maximum)
        )
    }
}

private struct SplitViewItemCollapseController: NSViewRepresentable {
    let isCollapsed: Bool
    let minimumThickness: CGFloat
    let maximumThickness: CGFloat
    let transitionCompleted: @MainActor @Sendable () -> Void

    func makeNSView(context: Context) -> SplitViewItemProbeView {
        SplitViewItemProbeView()
    }

    func updateNSView(_ probeView: SplitViewItemProbeView, context: Context) {
        probeView.update(
            isCollapsed: isCollapsed,
            minimumThickness: minimumThickness,
            maximumThickness: maximumThickness,
            transitionCompleted: { transitionCompleted() }
        )
    }
}

@MainActor
private final class SplitViewItemProbeView: NSView {
    private var desiredCollapsed = false
    private var minimumThickness: CGFloat = 0
    private var maximumThickness: CGFloat = .greatestFiniteMagnitude
    private var transitionCompleted: @MainActor @Sendable () -> Void = {}
    private weak var configuredItem: NSSplitViewItem?
    private var lastAppliedCollapsed: Bool?
    private var updateGeneration = 0

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        scheduleUpdate()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        scheduleUpdate()
    }

    func update(
        isCollapsed: Bool,
        minimumThickness: CGFloat,
        maximumThickness: CGFloat,
        transitionCompleted: @escaping @MainActor @Sendable () -> Void
    ) {
        desiredCollapsed = isCollapsed
        self.minimumThickness = minimumThickness
        self.maximumThickness = maximumThickness
        self.transitionCompleted = transitionCompleted
        scheduleUpdate()
    }

    private func scheduleUpdate() {
        updateGeneration += 1
        let generation = updateGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self, generation == self.updateGeneration else { return }
            self.applyUpdate()
        }
    }

    private func applyUpdate() {
        guard let (splitViewItem, splitView) = enclosingSplitViewItem() else {
            return
        }

        if configuredItem !== splitViewItem {
            configuredItem = splitViewItem
            lastAppliedCollapsed = nil
        }

        splitViewItem.canCollapse = true
        splitViewItem.canCollapseFromWindowResize = false
        splitViewItem.minimumThickness = minimumThickness
        splitViewItem.maximumThickness = maximumThickness.isFinite
            ? maximumThickness
            : NSSplitViewItem.unspecifiedDimension
        splitViewItem.collapseBehavior = .preferResizingSiblingsWithFixedSplitView

        guard lastAppliedCollapsed != desiredCollapsed else { return }

        let shouldAnimate = lastAppliedCollapsed != nil && splitView.window?.isVisible == true
        lastAppliedCollapsed = desiredCollapsed

        guard shouldAnimate else {
            splitViewItem.isCollapsed = desiredCollapsed
            transitionCompleted()
            return
        }

        let transitionCompleted = transitionCompleted
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.allowsImplicitAnimation = true
            splitViewItem.animator().isCollapsed = desiredCollapsed
        } completionHandler: {
            Task { @MainActor in
                transitionCompleted()
            }
        }
    }

    private func enclosingSplitViewItem() -> (NSSplitViewItem, NSSplitView)? {
        var descendant: NSView = self
        var ancestor = superview

        while let current = ancestor {
            if let splitView = current as? NSSplitView,
               let pane = directChild(of: splitView, containing: descendant),
               let paneIndex = splitView.subviews.firstIndex(of: pane),
               let splitViewController = splitView.delegate as? NSSplitViewController,
               splitViewController.splitViewItems.indices.contains(paneIndex) {
                return (splitViewController.splitViewItems[paneIndex], splitView)
            }
            descendant = current
            ancestor = current.superview
        }

        return nil
    }

    private func directChild(of splitView: NSSplitView, containing descendant: NSView) -> NSView? {
        var candidate: NSView? = descendant
        while let current = candidate, current.superview !== splitView {
            candidate = current.superview
        }
        return candidate
    }
}

private extension View {
    func captureWidth(
        _ preferredWidth: Binding<Double?>,
        constrainedBy sizing: PanelSizing,
        isEnabled: Bool = true
    ) -> some View {
        background {
            SplitPaneBehaviorController(
                holdingPriority: NSLayoutConstraint.Priority(rawValue: 489),
                capturesDirectDividerResizes: isEnabled,
                widthChanged: { width in
                    let constrainedWidth = min(max(width, sizing.minimum), sizing.maximum)
                    if abs((preferredWidth.wrappedValue ?? 0) - Double(constrainedWidth)) > 1 {
                        preferredWidth.wrappedValue = Double(constrainedWidth)
                    }
                }
            )
            .frame(width: 0, height: 0)
        }
    }

    func splitPaneHoldingPriority(_ priority: NSLayoutConstraint.Priority) -> some View {
        background {
            SplitPaneBehaviorController(
                holdingPriority: priority,
                capturesDirectDividerResizes: false,
                widthChanged: { _ in }
            )
            .frame(width: 0, height: 0)
        }
    }
}

private struct SplitPaneBehaviorController: NSViewRepresentable {
    let holdingPriority: NSLayoutConstraint.Priority
    let capturesDirectDividerResizes: Bool
    let widthChanged: @MainActor @Sendable (CGFloat) -> Void

    func makeNSView(context: Context) -> SplitPaneBehaviorProbeView {
        SplitPaneBehaviorProbeView()
    }

    func updateNSView(_ probeView: SplitPaneBehaviorProbeView, context: Context) {
        probeView.update(
            holdingPriority: holdingPriority,
            capturesDirectDividerResizes: capturesDirectDividerResizes,
            widthChanged: { width in
                widthChanged(width)
            }
        )
    }
}

private final class SplitPaneBehaviorProbeView: NSView {
    private var holdingPriority: NSLayoutConstraint.Priority = .defaultLow
    private var capturesDirectDividerResizes = false
    private var widthChanged: @MainActor @Sendable (CGFloat) -> Void = { _ in }
    private weak var configuredItem: NSSplitViewItem?
    private weak var observedSplitView: NSSplitView?
    private weak var observedPane: NSView?
    private var observedPaneIndex = 0
    private var resizeObserver: NSObjectProtocol?
    private var mouseUpMonitor: Any?
    private var updateGeneration = 0
    private var pendingWidth: CGFloat?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopObserving()
        } else {
            scheduleUpdate()
        }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        scheduleUpdate()
    }

    deinit {
        if let resizeObserver {
            NotificationCenter.default.removeObserver(resizeObserver)
        }
        if let mouseUpMonitor {
            NSEvent.removeMonitor(mouseUpMonitor)
        }
    }

    func update(
        holdingPriority: NSLayoutConstraint.Priority,
        capturesDirectDividerResizes: Bool,
        widthChanged: @escaping @MainActor @Sendable (CGFloat) -> Void
    ) {
        self.holdingPriority = holdingPriority
        self.capturesDirectDividerResizes = capturesDirectDividerResizes
        self.widthChanged = widthChanged
        scheduleUpdate()
    }

    private func scheduleUpdate() {
        updateGeneration += 1
        let generation = updateGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self, generation == self.updateGeneration else { return }
            self.configureEnclosingItem()
        }
    }

    private func configureEnclosingItem() {
        guard let (item, splitView, pane, paneIndex) = enclosingSplitViewItem() else { return }

        if configuredItem !== item {
            configuredItem = item
        }
        if item.holdingPriority != holdingPriority {
            item.holdingPriority = holdingPriority
        }

        guard observedSplitView !== splitView
                || observedPane !== pane
                || observedPaneIndex != paneIndex else {
            return
        }
        stopObserving()
        observedSplitView = splitView
        observedPane = pane
        observedPaneIndex = paneIndex
        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSSplitView.didResizeSubviewsNotification,
            object: splitView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.captureDirectDividerResize()
            }
        }
    }

    private func captureDirectDividerResize() {
        guard capturesDirectDividerResizes,
              let splitView = observedSplitView,
              let pane = observedPane,
              splitView.window?.inLiveResize != true,
              NSEvent.pressedMouseButtons & 1 == 1,
              isMouseDraggingAdjacentDivider(in: splitView),
              pane.frame.width > 0 else {
            return
        }

        pendingWidth = pane.frame.width
        if mouseUpMonitor == nil {
            mouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
                MainActor.assumeIsolated {
                    self?.commitPendingWidth()
                }
                return event
            }
        }
    }

    private func commitPendingWidth() {
        guard let pendingWidth else {
            removeMouseUpMonitor()
            return
        }
        self.pendingWidth = nil
        removeMouseUpMonitor()
        widthChanged(pendingWidth)
    }

    private func removeMouseUpMonitor() {
        if let mouseUpMonitor {
            NSEvent.removeMonitor(mouseUpMonitor)
            self.mouseUpMonitor = nil
        }
    }

    private func isMouseDraggingAdjacentDivider(in splitView: NSSplitView) -> Bool {
        guard let window = splitView.window else { return false }
        let windowPoint = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let point = splitView.convert(windowPoint, from: nil)
        let dividerIndices = [observedPaneIndex - 1, observedPaneIndex]
            .filter { splitView.subviews.indices.contains($0) && $0 < splitView.subviews.count - 1 }

        return dividerIndices.contains { dividerIndex in
            let precedingFrame = splitView.subviews[dividerIndex].frame
            let hitSlop: CGFloat = 6
            let dividerRect: NSRect
            if splitView.isVertical {
                dividerRect = NSRect(
                    x: precedingFrame.maxX - hitSlop,
                    y: splitView.bounds.minY,
                    width: splitView.dividerThickness + hitSlop * 2,
                    height: splitView.bounds.height
                )
            } else {
                dividerRect = NSRect(
                    x: splitView.bounds.minX,
                    y: precedingFrame.maxY - hitSlop,
                    width: splitView.bounds.width,
                    height: splitView.dividerThickness + hitSlop * 2
                )
            }
            return dividerRect.contains(point)
        }
    }

    private func stopObserving() {
        if let resizeObserver {
            NotificationCenter.default.removeObserver(resizeObserver)
        }
        resizeObserver = nil
        observedSplitView = nil
        observedPane = nil
        pendingWidth = nil
        removeMouseUpMonitor()
    }

    private func enclosingSplitViewItem() -> (NSSplitViewItem, NSSplitView, NSView, Int)? {
        var descendant: NSView = self
        var ancestor = superview

        while let current = ancestor {
            if let splitView = current as? NSSplitView,
               let pane = directChild(of: splitView, containing: descendant),
               let paneIndex = splitView.subviews.firstIndex(of: pane),
               let splitViewController = splitView.delegate as? NSSplitViewController,
               splitViewController.splitViewItems.indices.contains(paneIndex) {
                return (splitViewController.splitViewItems[paneIndex], splitView, pane, paneIndex)
            }
            descendant = current
            ancestor = current.superview
        }

        return nil
    }

    private func directChild(of splitView: NSSplitView, containing descendant: NSView) -> NSView? {
        var candidate: NSView? = descendant
        while let current = candidate, current.superview !== splitView {
            candidate = current.superview
        }
        return candidate
    }
}

private struct CanvasOptionsButton: View {
    @Binding var options: CanvasEditorOptions
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 15, weight: .medium))
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .accessibilityLabel("Canvas Options")
        .help("Canvas Options")
        .popover(isPresented: $isPresented, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Canvas Options")
                    .font(.headline)

                Divider()

                Toggle("Part Labels", isOn: $options.showsTitles)
                Toggle("Hover Outlines", isOn: $options.showsOutlines)
                Toggle("Selection Chrome", isOn: $options.showsSelection)
                Toggle("Scroll Selection into View", isOn: $options.scrollsToSelection)
            }
            .padding(16)
            .frame(width: 240, alignment: .leading)
        }
    }
}

private struct FixedCanvasColumn<Content: View>: View {
    let columnID: UUID
    @Binding var editorOptions: CanvasEditorOptions
    @Binding var viewportWidth: Double
    let screens: ScreenTokens
    @Binding var appearance: SiteAppearance
    let dockBeside: (WorkspacePanel, UUID, Bool) -> Void
    @ViewBuilder let content: () -> Content
    @State private var leadingTargeted = false
    @State private var trailingTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                CanvasOptionsButton(options: $editorOptions)
                Spacer()
                HStack(spacing: 0) {
                    ForEach(screens.enabledScreens) { screen in
                        Button {
                            selectBreakpoint(screen)
                        } label: {
                            Image(systemName: screen.id.systemImage)
                                .font(.system(size: 15, weight: .medium))
                                .frame(width: 34, height: 34)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(isSelected(screen) ? Color.accentColor : .secondary)
                        .accessibilityLabel(screen.id.shortTitle)
                        .help("\(screen.id.shortTitle) · \(Int(screens.canvasWidth(for: screen))) px")
                    }
                    Divider().frame(height: 18)
                    appearancePreviewButton(.light)
                    appearancePreviewButton(.dark)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(
                Color(.windowBackgroundColor)
            )
            Divider()
            GeometryReader { proxy in
                content()
                    .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: screens) { old, value in
            viewportWidth = CanvasBreakpointPreference.viewportWidth(afterChanging: old, to: value, currentWidth: viewportWidth)
        }
        .overlay(alignment: .leading) {
            SideDockTarget(title: "Dock Left", isTargeted: leadingTargeted)
                .dropDestination(for: WorkspacePanelDragPayload.self) { values, _ in
                    dock(values, before: true)
                } isTargeted: {
                    leadingTargeted = $0
                }
        }
        .overlay(alignment: .trailing) {
            SideDockTarget(title: "Dock Right", isTargeted: trailingTargeted)
                .dropDestination(for: WorkspacePanelDragPayload.self) { values, _ in
                    dock(values, before: false)
                } isTargeted: {
                    trailingTargeted = $0
                }
        }
    }

    private func appearancePreviewButton(_ mode: SiteAppearance) -> some View {
        Button { appearance = mode } label: {
            Image(systemName: mode.symbol)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(appearance == mode ? Color.accentColor : .secondary)
        .help("Preview \(mode.rawValue) appearance on the canvas")
        .accessibilityLabel("Preview \(mode.rawValue) appearance")
    }

    private func selectBreakpoint(_ screen: ThemeScreen) {
        viewportWidth = screens.canvasWidth(for: screen)
        CanvasBreakpointPreference.remember(viewportWidth)
    }

    private func isSelected(_ screen: ThemeScreen) -> Bool {
        screens.activeScreen(for: viewportWidth).id == screen.id
    }

    private func dock(_ values: [WorkspacePanelDragPayload], before: Bool) -> Bool {
        guard let panel = values.first?.panel,
              panel != .canvas else { return false }
        dockBeside(panel, columnID, before)
        return true
    }
}

private struct WorkspaceColumnView<PanelContent: View>: View {
    @Environment(\.displayScale) private var displayScale
    @Binding var column: WorkspaceColumn
    let usesSidebarMaterial: Bool
    let canMoveSelectedTabToNewColumn: Bool
    let movePanel: (WorkspacePanel, UUID, WorkspacePanel?) -> Void
    let dockBeside: (WorkspacePanel, UUID, Bool) -> Void
    let moveToNewColumn: (WorkspacePanel) -> Void
    let detachPanel: (WorkspacePanel) -> Void
    @ViewBuilder let panelContent: (WorkspacePanel) -> PanelContent
    @State private var leadingTargeted = false
    @State private var trailingTargeted = false
    @State private var consolidationTargeted = false
    @State private var targetedTab: WorkspacePanel?
    @State private var appendTabTargeted = false
    @State private var emptyDockTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Divider()
            if column.panels.isEmpty {
                emptyDockContent
            } else {
                // Panels that draw their own headers with actions.
                if ![.pages, .parts, .assets, .inspector, .reusableParts, .globalParts, .developer].contains(column.selectedPanel) {
                    HStack {
                        Text(column.selectedPanel.title)
                            .font(.headline)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    Divider()
                }
                panelContent(column.selectedPanel)
                    .scrollContentBackground(.hidden)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .contentShape(Rectangle())
        .dropDestination(for: WorkspacePanelDragPayload.self) { values, _ in
            accept(values, before: nil)
        } isTargeted: {
            consolidationTargeted = $0
        }
//        .background {
//            // The sidebar dock is an AppKit sidebar split item, which already
//            // carries the system's vibrant material. Painting nothing there
//            // lets it through.
//            if !usesSidebarMaterial {
//                Color(.clear)
//            }
//        }
        .overlay(alignment: .leading) {
            if column.role == .inspectorDock {
                Rectangle()
                    .fill(Color(nsColor: .separatorColor))
                    .frame(width: 1 / displayScale)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .trailing) {
            if column.role == .sidebarDock {
                Rectangle()
                    .fill(Color(nsColor: .separatorColor))
                    .frame(width: 1 / displayScale)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if consolidationTargeted,
               !leadingTargeted,
               !trailingTargeted,
               targetedTab == nil,
               !appendTabTargeted,
               !column.panels.isEmpty {
                ConsolidationDockTarget()
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .leading) {
            SideDockTarget(title: "Dock Left", isTargeted: leadingTargeted)
                .dropDestination(for: WorkspacePanelDragPayload.self) { values, _ in
                    dock(values, before: true)
                } isTargeted: {
                    leadingTargeted = $0
                }
        }
        .overlay(alignment: .trailing) {
            SideDockTarget(title: "Dock Right", isTargeted: trailingTargeted)
                .dropDestination(for: WorkspacePanelDragPayload.self) { values, _ in
                    dock(values, before: false)
                } isTargeted: {
                    trailingTargeted = $0
                }
        }
    }

    private var emptyDockContent: some View {
        VStack(spacing: 10) {
            Image(systemName: "square.and.arrow.down")
                .font(.system(size: 28))
            Text("Dock a panel here")
                .font(.headline)
        }
        .foregroundStyle(.tertiary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .dropDestination(for: WorkspacePanelDragPayload.self) { values, _ in
            accept(values, before: nil)
        } isTargeted: {
            emptyDockTargeted = $0
        }
        .overlay {
            if emptyDockTargeted {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.accentColor, lineWidth: 2)
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
    }

    private var tabBar: some View {
        GeometryReader { geometry in
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    ForEach(column.panels) { panel in
                        WorkspaceTab(
                            panel: panel,
                            isSelected: panel == column.selectedPanel,
                            isDropTargeted: targetedTab == panel,
                            canMoveToNewColumn: canMoveSelectedTabToNewColumn,
                            select: {
                                column.selectedPanel = panel
                            },
                            moveToNewColumn: { moveToNewColumn(panel) },
                            detach: { detachPanel(panel) }
                        )
                        .dropDestination(for: WorkspacePanelDragPayload.self) { values, _ in
                            accept(values, before: panel)
                        } isTargeted: { isTargeted in
                            if isTargeted {
                                targetedTab = panel
                            } else if targetedTab == panel {
                                targetedTab = nil
                            }
                        }
                    }
                    if appendTabTargeted, targetedTab == nil {
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(width: 3, height: 24)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, 6)
                .frame(minWidth: geometry.size.width, maxHeight: .infinity)
            }
            .scrollIndicators(.hidden)
        }
        .frame(height: 36)
        .background {
            // The sidebar dock's tab bar stays clear so the sidebar material
            // behind the whole column shows through.
            if !usesSidebarMaterial {
                Color(.windowBackgroundColor)
            }
        }
        .dropDestination(for: WorkspacePanelDragPayload.self) { values, _ in
            accept(values, before: nil)
        } isTargeted: {
            appendTabTargeted = $0
        }
    }

    private func accept(_ values: [WorkspacePanelDragPayload], before target: WorkspacePanel?) -> Bool {
        guard let panel = values.first?.panel else { return false }
        movePanel(panel, column.id, target)
        return true
    }

    private func dock(_ values: [WorkspacePanelDragPayload], before: Bool) -> Bool {
        guard let panel = values.first?.panel else { return false }
        dockBeside(panel, column.id, before)
        return true
    }
}

private struct ConsolidationDockTarget: View {
    var body: some View {
        ZStack {
            Color.accentColor.opacity(0.10)
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.accentColor, lineWidth: 2)
                .padding(8)
            Label("Add as Tab", systemImage: "rectangle.stack")
                .font(.callout.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
        }
    }
}

private struct SideDockTarget: View {
    let title: String
    let isTargeted: Bool

    var body: some View {
        ZStack {
            Color.accentColor.opacity(isTargeted ? 0.24 : 0.001)
            if isTargeted {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .padding(6)
                    .background(.regularMaterial, in: Capsule())
            }
        }
        .frame(width: isTargeted ? 72 : 18)
        .animation(.easeOut(duration: 0.12), value: isTargeted)
    }
}

private struct WorkspaceTab: View {
    @State private var catalog = PartPackageCatalog.shared
    let panel: WorkspacePanel
    let isSelected: Bool
    let isDropTargeted: Bool
    let canMoveToNewColumn: Bool
    let select: () -> Void
    let moveToNewColumn: () -> Void
    let detach: () -> Void

    private var hasIssues: Bool {
        panel == .developer && catalog.diagnostics.values.contains { !$0.isEmpty }
    }

    var body: some View {
        Button(action: select) {
            Image(systemName: panel.systemImage)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 28, height: 26)
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .foregroundStyle(hasIssues ? Color.red : (isSelected ? Color.accentColor : .secondary))
        .background {
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.accentColor.opacity(isDropTargeted ? 0.16 : 0))
        }
        .overlay(alignment: .leading) {
            if isDropTargeted {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 3, height: 24)
                    .offset(x: -2)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityLabel(panel.title)
        .accessibilityValue(hasIssues ? "Issues need attention" : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(panel.title)
        .draggable(WorkspacePanelDragPayload(panel: panel))
        .contextMenu {
            Button("Move Tab to New Column", systemImage: "rectangle.split.2x1", action: moveToNewColumn)
                .disabled(!canMoveToNewColumn)
            Button("Detach Tab", systemImage: "macwindow.on.rectangle", action: detach)
        }
    }
}
