import AppKit
import DesignSystem
import SwiftUI
import UniformTypeIdentifiers

struct StickerLibrarySettingsView: View {
  @Bindable var model: StickerLibraryModel
  var onCreateGenmoji: ((CGRect) -> Void)? = nil
  @State private var creation = NativeGenmoji.Availability.unavailable
  @State private var selectedIDs: Set<String> = []
  @State private var isImporting = false
  @State private var confirmsDeletion = false
  @State private var confirmsReset = false
  @State private var pendingDeletion: [EmojiSelection] = []
  @State private var pendingRename: EmojiSelection?
  @State private var renameText = ""
  @State private var focusedID: String?
  @FocusState private var galleryFocused: Bool
  @FocusState private var searchFocused: Bool
  @Environment(\.layoutDirection) private var layoutDirection
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var title: String { model.collection == .genmoji ? "Genmoji" : "Stickers" }

  var body: some View {
    VStack(spacing: 0) {
      if !emptyCollection {
        HStack(spacing: CGFloat.ds.spacing.sm) {
          searchField
          importActions
            .labelStyle(.iconOnly)
        }
        .padding(.horizontal, CGFloat.ds.spacing.lg)
        .padding(.top, CGFloat.ds.spacing.lg)
        .padding(.bottom, CGFloat.ds.spacing.sm)
      }
      recovery
      if model.isRefreshing || model.importing {
        ProgressView(model.importing ? "Importing…" : "Checking saved items…")
          .controlSize(.small)
          .padding(.bottom, .ds.spacing.sm)
      }
      if emptyCollection {
        ContentUnavailableView {
          Label(
            "No \(title)",
            systemImage: model.collection == .genmoji ? "face.smiling" : "square.grid.2x2")
        } actions: {
          HStack(spacing: .ds.spacing.xs) { importActions }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if model.items.isEmpty {
        ContentUnavailableView("No Results", systemImage: "magnifyingglass")
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        gallery.disabled(model.importing)
      }
    }
    .onAppear {
      model.refresh()
      if model.collection == .genmoji { creation = NativeGenmoji.availability }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    { _ in
      if model.collection == .genmoji { creation = NativeGenmoji.availability }
    }
    .onChange(of: model.items.map(\.id)) { _, ids in
      selectedIDs.formIntersection(ids)
      if let focusedID, !ids.contains(focusedID) {
        self.focusedID = ids.first(where: { selectedIDs.contains($0) }) ?? ids.first
        if galleryFocused, selectedIDs.isEmpty, let first = ids.first { selectedIDs = [first] }
      }
    }
    .fileImporter(
      isPresented: $isImporting, allowedContentTypes: [.image], allowsMultipleSelection: true
    ) { result in
      switch result {
      case .success(let urls): Task { await model.importFiles(urls) }
      case .failure(let error): model.errorMessage = error.localizedDescription
      }
    }
    .confirmationDialog(
      "Reset both collections?", isPresented: $confirmsReset,
      titleVisibility: .visible
    ) {
      Button("Reset Library", role: .destructive) { model.resetUnreadableLibrary() }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(
        "Your previous library and original files will be moved together to a recovery folder. Stickers, Genmoji, favorites, and tone preferences will start empty. Recent Unicode emoji will stay."
      )
    }
    .confirmationDialog(
      "Delete saved items?", isPresented: $confirmsDeletion, titleVisibility: .visible
    ) {
      Button(pendingDeletion.count == 1 ? "Delete Item" : "Delete Items", role: .destructive) {
        _ = model.delete(pendingDeletion)
        selectedIDs.formIntersection(model.items.map(\.id))
        pendingDeletion = []
      }
    } message: {
      Text("Removes the selected copies from Moji Moji, including favorites and recent history.")
    }
    .alert(
      "Rename Item",
      isPresented: Binding(
        get: { pendingRename != nil },
        set: { if !$0 { pendingRename = nil } }
      )
    ) {
      TextField("Name", text: $renameText)
        .lineLimit(1)
      Button("Cancel", role: .cancel) { pendingRename = nil }
      Button("Rename") {
        if let item = pendingRename { model.rename(item, to: renameText) }
        pendingRename = nil
      }
      .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    .alert(
      "Couldn’t Complete Action",
      isPresented: Binding(
        get: { model.errorMessage != nil },
        set: { if !$0 { model.errorMessage = nil } }
      )
    ) {
      Button("OK") { model.errorMessage = nil }
    } message: {
      Text(model.errorMessage ?? "")
    }
  }

  private var emptyCollection: Bool {
    model.query.isEmpty && model.items.isEmpty
  }

  private var searchField: some View {
    HStack(spacing: CGFloat.ds.spacing.xs) {
      Image(systemName: "magnifyingglass")
        .foregroundStyle(Color.ds.textSecondary)
        .accessibilityHidden(true)
      TextField("Search", text: $model.query)
        .textFieldStyle(.plain)
        .focused($searchFocused)
        .accessibilityLabel("Search saved \(title.lowercased())")
      if !model.query.isEmpty {
        Button("Clear search", systemImage: "xmark.circle.fill") {
          model.query = ""
          searchFocused = true
        }
        .buttonStyle(.plain)
        .labelStyle(.iconOnly)
        .foregroundStyle(Color.ds.textSecondary)
        .help("Clear search")
      }
    }
    .font(.ds.body)
    .padding(.horizontal, CGFloat.ds.spacing.sm)
    .frame(height: 28)
    .background(
      Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: CGFloat.ds.radius.sm)
    )
    .overlay {
      RoundedRectangle(cornerRadius: CGFloat.ds.radius.sm)
        .strokeBorder(Color(nsColor: .separatorColor))
    }
    .layoutPriority(1)
  }

  private var importActions: some View {
    Group {
      if model.collection == .stickers {
        Button("Add Images") { isImporting = true }
          .fixedSize()
      } else if creation == .needsAppleIntelligence {
        Button("Turn On Apple Intelligence…") { NativeGenmoji.openIntelligenceSettings() }
      } else if creation == .available, let onCreateGenmoji {
        ScreenAnchoredButton(title: "Create Genmoji", action: onCreateGenmoji)
      }
      Button {
        Task { await model.importClipboard() }
      } label: {
        Label("Import from Clipboard", systemImage: "document.on.clipboard")
      }
      .help("Import from Clipboard")
    }
    .controlSize(.regular)
    .disabled(!canEdit)
  }

  @ViewBuilder private var recovery: some View {
    if model.needsRecovery || model.backup != nil {
      VStack(alignment: .leading, spacing: .ds.spacing.sm) {
        if model.needsRecovery {
          Label(
            "Saved library data is damaged or has changed on disk. Editing is paused.",
            systemImage: "exclamationmark.triangle")
          HStack {
            Button("Export Backup…", action: selectBackupDirectory)
            Button("Reset Library…", role: .destructive) { confirmsReset = true }
            if model.exporting { ProgressView().controlSize(.small) }
          }
          .disabled(model.exporting)
        }
        if let backup = model.backup {
          Button("Show Backup in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([backup])
          }
          .help(backup.path)
        }
      }
      .font(.callout)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, .ds.spacing.lg)
      .padding(.vertical, .ds.spacing.sm)
    }
  }

  private func selectBackupDirectory() {
    let chooser = NSOpenPanel()
    chooser.canChooseDirectories = true
    chooser.canChooseFiles = false
    chooser.canCreateDirectories = true
    chooser.prompt = "Export Backup"
    chooser.begin { response in
      guard response == .OK, let url = chooser.url else { return }
      Task { await model.exportBackup(to: url) }
    }
  }

  private var gallery: some View {
    GeometryReader { geometry in
      let spacing = CGFloat.ds.spacing.md
      let padding = CGFloat.ds.spacing.lg
      let columnCount = max(1, Int((geometry.size.width - 2 * padding + spacing) / (112 + spacing)))
      ScrollViewReader { proxy in
        ScrollView {
          LazyVGrid(
            columns: Array(
              repeating: GridItem(.flexible(minimum: 108, maximum: 128), spacing: spacing),
              count: columnCount),
            spacing: spacing
          ) {
            ForEach(model.items) { item in
              tile(item)
                .id(item.id)
            }
          }
          .padding(padding)
        }
        .focusable()
        .focusEffectDisabled()
        .focused($galleryFocused)
        .onChange(of: galleryFocused) { _, focused in
          if focused,
            let item = model.items.first(where: { $0.id == focusedID }) ?? model.items.first
          {
            focusedID = item.id
            if selectedIDs.isEmpty { selectedIDs = [item.id] }
          }
        }
        .onMoveCommand { direction in
          let modifiers = NSEvent.modifierFlags
          guard galleryFocused, modifiers.isDisjoint(with: [.command, .control, .option]),
            let item = model.items.first(where: { $0.id == focusedID })
          else { return }
          moveSelection(
            from: item, direction: direction, modifiers: modifiers, columnCount: columnCount)
        }
        .onKeyPress(keys: ["c"]) { key in
          guard galleryFocused, key.modifiers.subtracting([.capsLock, .numericPad]) == .command,
            selectedItems.count == 1, let selected = selectedItems.first
          else { return .ignored }
          Task { await model.copy(selected) }
          return .handled
        }
        .onChange(of: focusedID) { _, id in
          if let id { proxy.scrollTo(id) }
        }
        .onDeleteCommand {
          if galleryFocused { requestDeletion(selectedItems) }
        }
      }
    }
  }

  private func tile(_ item: EmojiSelection) -> some View {
    Button {
      if NSEvent.modifierFlags.contains(.command) {
        if !selectedIDs.insert(item.id).inserted { selectedIDs.remove(item.id) }
      } else {
        selectedIDs = [item.id]
      }
      focusedID = item.id
      galleryFocused = true
    } label: {
      VStack(spacing: CGFloat.ds.spacing.sm) {
        preview(item)
          .frame(width: 72, height: 72)
          .padding(CGFloat.ds.spacing.xs)
          .background {
            if selectedIDs.contains(item.id) {
              RoundedRectangle(cornerRadius: CGFloat.ds.radius.md)
                .fill(Color.accentColor.opacity(0.12))
            }
          }
          .overlay(alignment: .topTrailing) {
            if model.isFavorite(item) {
              Image(systemName: "star.fill")
                .font(.caption2)
                .foregroundStyle(Color.accentColor)
            }
          }
          .accessibilityHidden(true)
        Text(item.value)
          .font(.body)
          .lineLimit(2)
          .multilineTextAlignment(.center)
          .frame(maxWidth: .infinity, minHeight: 36, alignment: .top)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(item.value)
    .accessibilityAddTraits(selectedIDs.contains(item.id) ? .isSelected : [])
    .accessibilityHint("Use arrow keys to move between items or open the context menu for actions.")
    .contextMenu {
      Button("Copy") { Task { await model.copy(item) } }
      if canEdit {
        Button("Rename…") { requestRename(item) }
        Button(model.isFavorite(item) ? "Remove from Favorites" : "Add to Favorites") {
          model.toggleFavorite(item)
        }
        Divider()
        Button("Delete…", role: .destructive) {
          requestDeletion(selectedIDs.contains(item.id) ? selectedItems : [item])
        }
      }
    }
  }

  private func moveSelection(
    from item: EmojiSelection, direction: MoveCommandDirection, modifiers: NSEvent.ModifierFlags,
    columnCount: Int
  ) {
    let items = model.items
    guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
    let offset: Int
    switch direction {
    case .left: offset = layoutDirection == .rightToLeft ? 1 : -1
    case .right: offset = layoutDirection == .rightToLeft ? -1 : 1
    case .up: offset = -columnCount
    case .down: offset = columnCount
    @unknown default: return
    }
    let next = items[min(max(index + offset, 0), items.count - 1)]
    if modifiers.contains(.shift) {
      selectedIDs.insert(item.id)
      selectedIDs.insert(next.id)
    } else {
      selectedIDs = [next.id]
    }
    focusedID = next.id
  }

  private func requestRename(_ item: EmojiSelection) {
    renameText = item.value
    pendingRename = item
  }

  private var selectedItems: [EmojiSelection] {
    model.items.filter { selectedIDs.contains($0.id) }
  }

  private var canEdit: Bool {
    !model.needsRecovery && !model.importing && !model.exporting
  }

  private func requestDeletion(_ items: [EmojiSelection]) {
    guard canEdit, !items.isEmpty else { return }
    pendingDeletion = items
    confirmsDeletion = true
  }

  @ViewBuilder private func preview(_ item: EmojiSelection) -> some View {
    if let image = model.image(for: item) {
      EmojiAssetArtwork(
        image: image, animates: !reduceMotion && item.asset?.kind == .image, size: 72)
    } else {
      Image(systemName: "photo.badge.exclamationmark")
        .font(.title2).foregroundStyle(Color.ds.textSecondary)
        .help("Original image unavailable. You can delete it or import it again.")
    }
  }
}
