import SwiftUI

struct SiteCredentialEditorState: Identifiable {
    let id: UUID
    let credential: SiteCredential?

    init(credential: SiteCredential? = nil) {
        id = credential?.id ?? UUID()
        self.credential = credential
    }
}

extension SettingsView {
    var siteCredentialsSection: some View {
        settingsSection(
            "站点账号",
            trailingAction: AnyView(
                Button("添加账号…") {
                    siteCredentialEditor = SiteCredentialEditorState()
                }
            ),
            rows: {
                if siteCredentialStore.credentials.isEmpty {
                    Text("还没有站点账号")
                        .font(AppTheme.Typography.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 16)
                } else {
                    ForEach(Array(siteCredentialStore.credentials.enumerated()), id: \.element.id) {
                        index, credential in
                        // Rows lead with a 28 pt icon; inset the hairline to
                        // the text column (28 + 12 spacing).
                        if index > 0 { rowDivider.padding(.leading, 40) }
                        HStack(alignment: .center, spacing: 12) {
                            Image(systemName: "person.crop.circle")
                                .font(.system(size: 20))
                                .foregroundStyle(AppTheme.accent)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(credential.username)
                                    .font(AppTheme.Typography.body.weight(.medium))
                                Text(credential.scopeTitle)
                                    .font(AppTheme.Typography.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .layoutPriority(1)
                            Spacer(minLength: 8)
                            Button("编辑…") {
                                siteCredentialEditor = SiteCredentialEditorState(credential: credential)
                            }
                            Button {
                                deletingSiteCredential = credential
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(AppTheme.danger)
                                    .frame(width: 28, height: 28)
                                    .contentShape(Rectangle())
                            }
                            .help("删除账号")
                            .accessibilityLabel("删除账号")
                        }
                        .padding(.vertical, 10)
                    }
                }
            },
            footer: {
                Text("用于需要用户名和密码的下载（HTTP 基本认证）。按主机和目录匹配，密码只保存在本机钥匙串。")
            }
        )
        .alert(
            "删除站点账号？",
            isPresented: Binding(
                get: { deletingSiteCredential != nil },
                set: { if !$0 { deletingSiteCredential = nil } }
            )
        ) {
            Button("删除", role: .destructive) {
                if let credential = deletingSiteCredential {
                    do {
                        try siteCredentialStore.delete(id: credential.id)
                    } catch {
                        model.presentedError = PresentedError(
                            title: String(localized: "无法删除站点账号"),
                            message: error.localizedDescription
                        )
                    }
                }
                deletingSiteCredential = nil
            }
            Button("取消", role: .cancel) {
                deletingSiteCredential = nil
            }
        } message: {
            if let credential = deletingSiteCredential {
                Text("「\(credential.username)」将从 \(credential.scopeTitle) 移除。已有任务不会删除，但之后不会再使用这个账号。")
            }
        }
    }
}

struct SiteCredentialEditorView: View {
    @ObservedObject var store: SiteCredentialStore
    @Environment(\.dismiss) private var dismiss
    @State private var host: String
    @State private var directoryPath: String
    @State private var username: String
    @State private var password = ""
    @State private var showPassword = false
    @State private var errorMessage: String?

    private let credential: SiteCredential?

    init(store: SiteCredentialStore, credential: SiteCredential?) {
        self.store = store
        self.credential = credential
        _host = State(initialValue: credential?.host ?? "")
        _directoryPath = State(initialValue: credential?.directoryPath ?? "/")
        _username = State(initialValue: credential?.username ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(credential == nil ? "添加站点账号" : "编辑站点账号")
                    .font(AppTheme.Typography.title)
                Text("用于需要 HTTP Basic 认证的下载。")
                    .font(AppTheme.Typography.body)
                    .foregroundStyle(.secondary)
            }

            FlatSectionCard("站点与目录") {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 14) {
                    GridRow {
                        label("主机")
                        TextField("主机", text: $host, prompt: Text(verbatim: "example.com"))
                            .textFieldStyle(AppFieldStyle())
                    }
                    GridRow {
                        label("目录")
                        TextField("目录", text: $directoryPath, prompt: Text("/"))
                            .textFieldStyle(AppFieldStyle())
                    }
                }
            }

            FlatSectionCard("账号") {
                Grid(alignment: .center, horizontalSpacing: 14, verticalSpacing: 14) {
                    GridRow {
                        label("用户名")
                        TextField("用户名", text: $username)
                            .textFieldStyle(AppFieldStyle())
                    }
                    GridRow {
                        label("密码")
                        HStack(spacing: 6) {
                            Group {
                                if showPassword {
                                    TextField("密码", text: $password)
                                } else {
                                    SecureField("密码", text: $password)
                                }
                            }
                            .textFieldStyle(AppFieldStyle())
                            Button {
                                showPassword.toggle()
                            } label: {
                                Image(systemName: showPassword ? "eye.slash" : "eye")
                                    .frame(width: 28, height: 28)
                            }
                            .help(showPassword ? "隐藏密码" : "显示密码")
                        }
                    }
                }
                if credential != nil {
                    Text("密码留空表示保留原密码。")
                        .font(AppTheme.Typography.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(AppTheme.Typography.body)
                    .foregroundStyle(AppTheme.dangerText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存", action: save)
                    .buttonStyle(FlatHoverButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 500)
        .buttonStyle(FlatHoverButtonStyle())
        .appWindowSurface()
    }

    private func label(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(AppTheme.Typography.body)
            .foregroundStyle(.secondary)
            .frame(width: 78, alignment: .leading)
    }

    private func save() {
        do {
            _ = try store.save(
                host: host,
                directoryPath: directoryPath,
                username: username,
                password: password,
                editingID: credential?.id
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
