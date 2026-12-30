import SwiftUI
import TamuCore
import UniformTypeIdentifiers

/// The settings of the user's own icons: single images chosen for a file name, an extension or a folder
/// name, and one set of icons read in from a folder. What is chosen is handed to `IconLibrary`, which copies
/// it; this view keeps nothing.
struct IconSettings: View {
    let icons: IconLibrary
    let language: AppLanguage

    private enum Purpose { case image, openImage, pack }

    @State private var kind = IconIndex.Kind.fileExtension
    @State private var name = ""
    @State private var image: URL?
    @State private var openImage: URL?
    /// One panel serves all three choices (a view shows only one file importer); what it is open for is
    /// kept apart from whether it is open, which the panel itself resets before it reports the choice
    @State private var purpose = Purpose.image
    @State private var isChoosing = false

    var body: some View {
        Form {
            Section(L10n.string(.iconRules, language)) {
                ForEach(icons.index.rules) { rule in
                    HStack(spacing: 8) {
                        preview(rule.image)
                        Text(L10n.string(title(rule.kind), language)).foregroundStyle(.secondary)
                        Text(rule.name).font(Theme.Fonts.code)
                        Spacer()
                        Button(L10n.string(.iconRemove, language)) { icons.remove(rule) }
                    }
                }
                HStack(spacing: 8) {
                    Picker("", selection: $kind) {
                        ForEach(IconIndex.Kind.allCases, id: \.self) { Text(L10n.string(title($0), language)).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 130)
                    TextField("", text: $name, prompt: Text(L10n.string(.iconNamePlaceholder, language)))
                        .labelsHidden()
                }
                HStack(spacing: 8) {
                    Button(image?.lastPathComponent ?? L10n.string(.iconChooseImage, language)) { choose(.image) }
                    if kind == .folderName {
                        Button(openImage?.lastPathComponent ?? L10n.string(.iconChooseOpenImage, language)) { choose(.openImage) }
                    }
                    Spacer()
                    Button(L10n.string(.iconAdd, language)) { add() }
                        .disabled(image == nil || IconStore.ruleName(name, kind) == nil)
                }
                hint(.iconRulesHint)
            }
            Section(L10n.string(.iconPack, language)) {
                if let pack = icons.index.pack {
                    HStack(spacing: 8) {
                        Text(pack.name)
                        Text(String(format: L10n.string(.iconPackCount, language), pack.images.count)).foregroundStyle(.secondary)
                        Spacer()
                        Button(L10n.string(.iconRemove, language)) { icons.removePack() }
                    }
                }
                HStack(spacing: 8) {
                    Button(L10n.string(.iconPackImport, language)) { choose(.pack) }
                    if icons.isBusy { ProgressView().controlSize(.small) }
                }
                hint(.iconPackHint)
                if icons.skipped > 0 {
                    Text(String(format: L10n.string(.iconSkipped, language), icons.skipped))
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(.secondary)
                }
                if let failure = icons.failure {
                    Text(message(failure)).font(Theme.Fonts.caption).foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .disabled(icons.isBusy)
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: purpose == .pack ? [.folder] : [.svg, .png]) { result in
            guard case .success(let url) = result else { return }
            switch purpose {
            case .image: image = url
            case .openImage: openImage = url
            case .pack: icons.importPack(from: url)
            }
        }
    }

    private func choose(_ purpose: Purpose) {
        self.purpose = purpose
        isChoosing = true
    }

    private func add() {
        guard let image else { return }
        icons.add(kind, name, image: image, openImage: kind == .folderName ? openImage : nil)
        name = ""
        self.image = nil
        openImage = nil
    }

    @ViewBuilder
    private func preview(_ stored: String) -> some View {
        if case .image(let image) = icons.shown(stored) {
            IconImage(image: image)
        } else {
            Color.clear.frame(width: 16, height: 16)
        }
    }

    private func hint(_ key: L10nKey) -> some View {
        Text(L10n.string(key, language)).font(Theme.Fonts.caption).foregroundStyle(.secondary)
    }

    private func title(_ kind: IconIndex.Kind) -> L10nKey {
        switch kind {
        case .fileName: .iconKindFileName
        case .fileExtension: .iconKindExtension
        case .folderName: .iconKindFolder
        }
    }

    private func message(_ failure: IconStore.Failure) -> String {
        switch failure {
        case .invalidName: L10n.string(.iconInvalidName, language)
        case .notAnImage(let name): String(format: L10n.string(.iconNotAnImage, language), name)
        case .tooLarge(let name): String(format: L10n.string(.iconTooLarge, language), name)
        case .noIcons: L10n.string(.iconNoIcons, language)
        case .unreadableIndex: L10n.string(.iconUnreadableIndex, language)
        case .failed(let reason): String(format: L10n.string(.iconFailed, language), reason)
        }
    }
}
