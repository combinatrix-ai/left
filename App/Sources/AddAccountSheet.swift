import AppKit
import LeftCore
import SwiftUI

/// What the "+" sheet starts from. `--capture` uses it to photograph the sheet after a check.
struct AddAccountDraft {
    var kind: ProviderKind = .claude
    var dir = ""
    var result: AccountStatus?
}

/// "+" in the Accounts sidebar: pick a service and folder, optionally read the quota once, then add.
struct AddAccountSheet: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var kind: ProviderKind
    @State private var dir: String
    @State private var result: AccountStatus?
    @State private var isChecking = false
    @State private var copied = false
    @State private var checkTask: Task<Void, Never>?

    init(model: AppModel, draft: AddAccountDraft) {
        self.model = model
        _kind = State(initialValue: draft.kind)
        _dir = State(initialValue: draft.dir)
        _result = State(initialValue: draft.result)
    }

    /// Nil while the folder text is not a usable path.
    private var accountID: AccountID? {
        do { return AccountID(kind: kind, dir: try AccountID.normalizedDir(dir, kind: kind, home: model.home)) } catch { return nil }
    }

    private var existing: ResolvedAccount? {
        accountID.flatMap { id in model.resolved.first { $0.id == id } }
    }

    private var defaultFolder: String { kind == .codex ? "~/.codex" : "~/.claude" }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add Account").font(.headline)
            Picker("Service", selection: $kind) {
                ForEach(ProviderKind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of: kind) { _, _ in resetResult() }

            if kind == .antigravity { antigravityNote } else { folderField }
            if let existing {
                Label("Already listed as \(existing.name)", systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange)
            } else if accountID == nil {
                Label("Enter an absolute path or one starting with ~", systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange)
            }

            HStack {
                Button(isChecking ? "Checking…" : "Check") { check() }.disabled(accountID == nil || isChecking)
                if isChecking { ProgressView().controlSize(.small) }
            }
            if let result { resultBox(result) }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { checkTask?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") { add() }.keyboardShortcut(.defaultAction).disabled(accountID == nil || existing != nil)
            }
        }
        .padding(20).frame(width: 440)
    }

    private var folderField: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Folder").font(.subheadline).foregroundStyle(.secondary)
            HStack {
                TextField(defaultFolder, text: $dir).textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                    .onChange(of: dir) { _, _ in resetResult() }
                Button("Choose…") { choose() }
            }
            Text("Passed as \(kind == .codex ? "CODEX_HOME" : "CLAUDE_CONFIG_DIR"). Empty means \(defaultFolder).")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var antigravityNote: some View {
        Text("Antigravity has a single account, read through agy.").font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func resultBox(_ status: AccountStatus) -> some View {
        switch status {
        case .ok(let plan, let windows, _):
            VStack(alignment: .leading, spacing: 4) {
                Label("Read OK" + (plan.map { " · \($0.capitalized)" } ?? ""), systemImage: "checkmark.circle.fill").foregroundStyle(.green).fontWeight(.medium)
                ForEach(windows) { window in
                    HStack {
                        Text(window.id).font(.system(size: 12, design: .monospaced))
                        Spacer()
                        Text(AccountCheck.percentText(window)).foregroundStyle(.secondary)
                    }
                }
            }
            .boxed(.green)
        case .failed(.needsLogin(let command)):
            VStack(alignment: .leading, spacing: 6) {
                Label("Login needed", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).fontWeight(.medium)
                HStack {
                    Text(command).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                    Spacer()
                    Button(copied ? "Copied" : "Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                        copied = true
                    }
                }
                Text("Run it in a terminal, then Check again. You can also add the account now and log in later.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .boxed(.red)
        case .failed(let failure):
            Label(Format.failure(failure), systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).boxed(.red)
        }
    }

    private func resetResult() {
        checkTask?.cancel()
        isChecking = false
        result = nil
        copied = false
    }

    private func check() {
        guard let id = accountID else { return }
        result = nil
        copied = false
        isChecking = true
        checkTask = Task {
            let status = await model.check(id)
            guard !Task.isCancelled else { return }
            result = status
            isChecking = false
        }
    }

    private func add() {
        guard let id = accountID else { return }
        do {
            try model.addAccount(id)
            dismiss()
        } catch {
            result = .failed(.unexpected(message: error.localizedDescription))
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.showsHiddenFiles = true
        panel.canCreateDirectories = true
        panel.directoryURL = model.home
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        dir = abbreviateHome(url, home: model.home)
    }
}

private extension View {
    func boxed(_ tint: Color) -> some View {
        padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }
}
