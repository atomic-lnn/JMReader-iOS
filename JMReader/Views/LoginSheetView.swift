import SwiftUI

struct LoginSheetView: View {
    @EnvironmentObject private var store: LocalStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    enum Mode: Int, CaseIterable, Identifiable {
        case password = 0
        case avs = 1
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .password: return "账号密码登录"
            case .avs: return "AVS Cookie 登录"
            }
        }
    }

    @State private var mode: Mode = .password
    @State private var username = ""
    @State private var password = ""
    @State private var showPassword = false
    @State private var avsText = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                AppTheme.ambientBackground(scheme)

                ScrollView {
                    VStack(spacing: 18) {
                        VStack(spacing: 6) {
                            Image(systemName: "person.crop.circle.badge.checkmark")
                                .font(.system(size: 44))
                                .foregroundColor(AppTheme.text(scheme))
                            Text("登录禁漫官方账号")
                                .font(.title3.weight(.bold))
                                .foregroundColor(AppTheme.text(scheme))
                            Text("直连禁漫官方接口，无需任何中转服务器；会话凭证仅加密存放在本机 iOS 钥匙串。")
                                .font(.caption)
                                .foregroundColor(AppTheme.textDim(scheme))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 12)
                        }
                        .padding(.top, 8)

                        Picker("登录方式", selection: $mode) {
                            ForEach(Mode.allCases) { m in
                                Text(m.title).tag(m)
                            }
                        }
                        .pickerStyle(.segmented)

                        if mode == .password {
                            VStack(spacing: 12) {
                                TextField("禁漫用户名（非邮箱请优先填用户名）", text: $username)
                                    .foregroundColor(AppTheme.text(scheme))
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 12)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.055))
                                    )

                                HStack(spacing: 8) {
                                    Group {
                                        if showPassword {
                                            TextField("密码", text: $password)
                                        } else {
                                            SecureField("密码", text: $password)
                                        }
                                    }
                                    .foregroundColor(AppTheme.text(scheme))
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()

                                    Button {
                                        showPassword.toggle()
                                    } label: {
                                        Image(systemName: showPassword ? "eye.slash" : "eye")
                                            .font(.subheadline)
                                            .foregroundColor(AppTheme.textDim(scheme))
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.055))
                                )
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("粘贴浏览器或抓包获取的 AVS Cookie 值（支持直接粘贴 AVS=xxx 或纯值）：")
                                    .font(.caption)
                                    .foregroundColor(AppTheme.textDim(scheme))
                                TextField("例如：a1b2c3d4e5f6...", text: $avsText, axis: .vertical)
                                    .lineLimit(2...4)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .font(.caption.monospaced())
                                    .padding(12)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.055))
                                    )
                            }
                        }

                        if let errorMessage {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundColor(.orange)
                                Text(errorMessage)
                                    .font(.caption)
                                    .foregroundColor(AppTheme.text(scheme))
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color.orange.opacity(0.12))
                            )
                        }

                        Button {
                            Task { await submit() }
                        } label: {
                            HStack(spacing: 8) {
                                if isSubmitting {
                                    ProgressView()
                                        .tint(AppTheme.accentForeground(scheme))
                                        .scaleEffect(0.85)
                                }
                                Text(isSubmitting ? "正在登录…" : "登录")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundColor(AppTheme.accentForeground(scheme))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(Capsule().fill(AppTheme.accent(scheme)))
                        }
                        .buttonStyle(.plain)
                        .disabled(isSubmitting || !canSubmit)
                        .opacity(canSubmit ? 1.0 : 0.45)

                        VStack(alignment: .leading, spacing: 6) {
                            Text("登录后可解锁：")
                                .font(.caption)
                                .foregroundColor(AppTheme.text(scheme))
                            Text("• 浏览和阅读「仅登录可见」的作品\n• 查看与管理禁漫云端收藏夹分组，并一键同步到本地书架\n• 详情页点爱心、查看云端观看记录与每日签到领 J 币")
                                .font(.caption)
                                .foregroundColor(AppTheme.textDim(scheme))
                                .lineSpacing(3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .paperCard(scheme, cornerRadius: 14)
                    }
                    .padding(20)
                }
            }
            .navigationTitle("账号登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private var canSubmit: Bool {
        switch mode {
        case .password:
            return !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
        case .avs:
            return !avsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private func submit() async {
        guard !isSubmitting else { return }
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }
        do {
            switch mode {
            case .password:
                _ = try await store.login(username: username, password: password)
            case .avs:
                _ = try await store.loginWithAVS(avsText)
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
