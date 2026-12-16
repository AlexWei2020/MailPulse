import SwiftUI
import MailPulseCore

struct SettingsView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var showingAddIMAP = false
    @State private var editingAccount: IMAPAccountConfig?

    private let intervalOptions = [5, 10, 15, 30, 60]
    private let reminderOptions = [0, 5, 10, 15, 30, 60]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                appleMailSection
                imapSMTPSection
                pollingAndCalendarSection
                llmEnhancementSection
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: $showingAddIMAP) {
            IMAPAccountSheet(existingAccount: nil, viewModel: viewModel)
        }
        .sheet(item: $editingAccount) { account in
            IMAPAccountSheet(existingAccount: account, viewModel: viewModel)
        }
    }

    // MARK: - 方式 1：Apple Mail

    private var appleMailSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("方式 1：macOS 自带邮箱 (Apple Mail)", systemImage: "apple.logo")
                    .font(.headline)
                Spacer()
                Toggle("启用", isOn: Binding(
                    get: { viewModel.settings.enableAppleMail },
                    set: {
                        viewModel.settings.enableAppleMail = $0
                        viewModel.saveSettings()
                    }
                ))
                .toggleStyle(.switch)
            }

            Text("直接通过 macOS 自动化接口读取「邮件」App 中今日收到的邮件，无需重复输入邮箱密码。")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                Text("账户过滤（可选）：")
                    .font(.callout)
                TextField("留空读取全部 Apple Mail 账户，或输入账户名关键词", text: Binding(
                    get: { viewModel.settings.appleMailAccountFilter },
                    set: {
                        viewModel.settings.appleMailAccountFilter = $0
                        viewModel.saveSettings()
                    }
                ))
                .textFieldStyle(.roundedBorder)
            }

            HStack(spacing: 10) {
                Button {
                    Task { await viewModel.testAppleMailConnection() }
                } label: {
                    if viewModel.isTestingAppleMail {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("测试读取", systemImage: "bolt.horizontal.circle")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(PulseTheme.indigo)
                .disabled(viewModel.isTestingAppleMail)

                Button {
                    viewModel.openAutomationPrivacySettings()
                } label: {
                    Label("打开自动化权限设置", systemImage: "lock.shield")
                }
                .buttonStyle(.bordered)

                if let status = viewModel.appleMailTestStatus {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(status.contains("成功") ? PulseTheme.emerald : PulseTheme.coral)
                        .lineLimit(2)
                }
            }
        }
        .pulseCard(padding: 18, cornerRadius: 14)
    }

    // MARK: - 方式 2：IMAP / SMTP

    private var imapSMTPSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Label("方式 2：IMAP / SMTP 通用协议", systemImage: "server.rack")
                        .font(.headline)
                    Text("支持 QQ 邮箱、163/126、Gmail、Outlook、iCloud、腾讯企业邮及任意标准 IMAP/SMTP 邮箱（密码安全存储于 macOS 钥匙串）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    showingAddIMAP = true
                } label: {
                    Label("添加邮箱账号", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .tint(PulseTheme.indigo)
            }

            if viewModel.settings.imapAccounts.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "envelope.badge.shield.half.filled")
                        .foregroundStyle(.secondary)
                    Text("暂未配置 IMAP/SMTP 邮箱账号。点击右上角「添加邮箱账号」可一键套用常见邮箱预设。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            } else {
                VStack(spacing: 10) {
                    ForEach(viewModel.settings.imapAccounts) { account in
                        HStack(spacing: 12) {
                            Toggle("", isOn: Binding(
                                get: { account.isEnabled },
                                set: { viewModel.toggleIMAPAccount(account, isEnabled: $0) }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 8) {
                                    Text(account.displayName.isEmpty ? account.emailAddress : account.displayName)
                                        .font(.callout.weight(.semibold))
                                    Text(account.emailAddress)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Text("IMAP: \(account.imapHost):\(account.imapPort) (\(account.imapUseTLS ? "TLS" : "明文"))  ·  SMTP: \(account.smtpHost):\(account.smtpPort) (\(account.smtpUseTLS ? "TLS/STARTTLS" : "明文"))")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }

                            Spacer()

                            Button("编辑 / 测试") {
                                editingAccount = account
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button(role: .destructive) {
                                viewModel.deleteIMAPAccount(account)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(11)
                        .background(Color(nsColor: .windowBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        }
        .pulseCard(padding: 18, cornerRadius: 14)
    }

    // MARK: - 后台整理与日历设置

    private var pollingAndCalendarSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("后台整理与日历设置", systemImage: "calendar.badge.clock")
                .font(.headline)

            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 12) {
                GridRow {
                    Text("自动整理频率")
                        .font(.callout)
                        .frame(width: 140, alignment: .leading)
                    Picker("", selection: Binding(
                        get: { viewModel.settings.refreshIntervalMinutes },
                        set: {
                            viewModel.settings.refreshIntervalMinutes = $0
                            viewModel.saveSettings()
                        }
                    )) {
                        ForEach(intervalOptions, id: \.self) { min in
                            Text("每 \(min) 分钟").tag(min)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }

                GridRow {
                    Text("邮件时间范围")
                        .font(.callout)
                    Toggle("同时包含过去 24 小时内的邮件（跨午夜更完整）", isOn: Binding(
                        get: { viewModel.settings.includeLast24Hours },
                        set: {
                            viewModel.settings.includeLast24Hours = $0
                            viewModel.saveSettings()
                        }
                    ))
                }

                GridRow {
                    Text("桌面通知提醒")
                        .font(.callout)
                    Toggle("同步发现紧急邮件或新日程时发送系统通知", isOn: Binding(
                        get: { viewModel.settings.enableNotifications },
                        set: {
                            viewModel.settings.enableNotifications = $0
                            viewModel.saveSettings()
                        }
                    ))
                }

                GridRow {
                    Text("日历权限状态")
                        .font(.callout)
                    HStack(spacing: 10) {
                        calendarStatusBadge
                        if viewModel.calendarAuthStatus != .authorized {
                            Button("授权日历权限") {
                                Task { _ = await viewModel.requestCalendarAccess() }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(PulseTheme.indigo)
                            .controlSize(.small)
                        }
                        Button("打开日历隐私设置") {
                            viewModel.openCalendarPrivacySettings()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                GridRow {
                    Text("默认写入日历")
                        .font(.callout)
                    if viewModel.writableCalendars.isEmpty {
                        Text("系统默认日历（授权后可选择具体日历）")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("", selection: Binding(
                            get: { viewModel.settings.defaultCalendarIdentifier ?? "" },
                            set: {
                                viewModel.settings.defaultCalendarIdentifier = $0.isEmpty ? nil : $0
                                viewModel.saveSettings()
                            }
                        )) {
                            Text("跟随系统默认日历").tag("")
                            ForEach(viewModel.writableCalendars) { cal in
                                Text("\(cal.title) (\(cal.sourceTitle))").tag(cal.id)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 280)
                    }
                }

                GridRow {
                    Text("默认日程提醒")
                        .font(.callout)
                    Picker("", selection: Binding(
                        get: { viewModel.settings.defaultReminderMinutesBefore },
                        set: {
                            viewModel.settings.defaultReminderMinutesBefore = $0
                            viewModel.saveSettings()
                        }
                    )) {
                        ForEach(reminderOptions, id: \.self) { min in
                            Text(min == 0 ? "准时提醒" : "提前 \(min) 分钟").tag(min)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }
            }
        }
        .pulseCard(padding: 18, cornerRadius: 14)
    }

    @ViewBuilder
    private var calendarStatusBadge: some View {
        switch viewModel.calendarAuthStatus {
        case .authorized:
            Label("已授权访问", systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(PulseTheme.emerald)
        case .denied, .restricted:
            Label("权限受限或被拒绝", systemImage: "xmark.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(PulseTheme.coral)
        case .notDetermined:
            Label("尚未授权", systemImage: "questionmark.circle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(PulseTheme.amber)
        }
    }

    // MARK: - 可选 LLM 增强

    private var llmEnhancementSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Label("智能摘要增强（可选 OpenAI 兼容接口）", systemImage: "brain.head.profile")
                        .font(.headline)
                    Text("默认使用本地零依赖中文/英文智能规则引擎；开启后将调用兼容 OpenAI Chat Completions 接口进一步润色今日总览与邮件摘要。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("启用", isOn: Binding(
                    get: { viewModel.settings.llmConfig.isEnabled },
                    set: {
                        viewModel.settings.llmConfig.isEnabled = $0
                        viewModel.saveSettings()
                    }
                ))
                .toggleStyle(.switch)
            }

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                GridRow {
                    Text("API Base URL")
                        .font(.callout)
                        .frame(width: 120, alignment: .leading)
                    TextField("https://api.openai.com/v1", text: Binding(
                        get: { viewModel.settings.llmConfig.baseURL },
                        set: {
                            viewModel.settings.llmConfig.baseURL = $0
                            viewModel.saveSettings()
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                }

                GridRow {
                    Text("模型名称")
                        .font(.callout)
                    TextField("gpt-4o-mini", text: Binding(
                        get: { viewModel.settings.llmConfig.model },
                        set: {
                            viewModel.settings.llmConfig.model = $0
                            viewModel.saveSettings()
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                }

                GridRow {
                    Text("API Key")
                        .font(.callout)
                    HStack {
                        SecureField("sk-...（保存在 macOS 钥匙串）", text: $viewModel.llmAPIKeyInput)
                            .textFieldStyle(.roundedBorder)
                        Button("保存密钥") {
                            viewModel.saveLLMAPIKey(viewModel.llmAPIKeyInput)
                            viewModel.showToast("LLM API Key 已安全保存至钥匙串")
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
        .pulseCard(padding: 18, cornerRadius: 14)
    }
}

// MARK: - IMAP Account Sheet

struct IMAPAccountSheet: View {
    let existingAccount: IMAPAccountConfig?
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var id: String
    @State private var displayName: String
    @State private var emailAddress: String
    @State private var username: String
    @State private var password: String
    @State private var imapHost: String
    @State private var imapPort: Int
    @State private var imapUseTLS: Bool
    @State private var smtpHost: String
    @State private var smtpPort: Int
    @State private var smtpUseTLS: Bool
    @State private var isEnabled: Bool
    @State private var selectedPresetNote: String = ""

    @State private var isTesting = false
    @State private var testResult: ConnectionTestResult?

    init(existingAccount: IMAPAccountConfig?, viewModel: AppViewModel) {
        self.existingAccount = existingAccount
        self.viewModel = viewModel

        let base = existingAccount ?? IMAPAccountConfig(
            id: UUID().uuidString,
            displayName: "",
            emailAddress: "",
            username: "",
            imapHost: "",
            imapPort: 993,
            imapUseTLS: true,
            smtpHost: "",
            smtpPort: 465,
            smtpUseTLS: true,
            isEnabled: true
        )
        _id = State(initialValue: base.id)
        _displayName = State(initialValue: base.displayName)
        _emailAddress = State(initialValue: base.emailAddress)
        _username = State(initialValue: base.username)
        _password = State(initialValue: existingAccount.map { viewModel.loadIMAPPassword(for: $0.id) } ?? "")
        _imapHost = State(initialValue: base.imapHost)
        _imapPort = State(initialValue: base.imapPort)
        _imapUseTLS = State(initialValue: base.imapUseTLS)
        _smtpHost = State(initialValue: base.smtpHost)
        _smtpPort = State(initialValue: base.smtpPort)
        _smtpUseTLS = State(initialValue: base.smtpUseTLS)
        _isEnabled = State(initialValue: base.isEnabled)
    }

    private var currentConfig: IMAPAccountConfig {
        let trimmedEmail = emailAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        return IMAPAccountConfig(
            id: id,
            displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            emailAddress: trimmedEmail,
            username: trimmedUser.isEmpty ? trimmedEmail : trimmedUser,
            imapHost: imapHost.trimmingCharacters(in: .whitespacesAndNewlines),
            imapPort: imapPort,
            imapUseTLS: imapUseTLS,
            smtpHost: smtpHost.trimmingCharacters(in: .whitespacesAndNewlines),
            smtpPort: smtpPort,
            smtpUseTLS: smtpUseTLS,
            isEnabled: isEnabled
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(existingAccount == nil ? "添加 IMAP / SMTP 邮箱账号" : "编辑邮箱账号", systemImage: "server.rack")
                    .font(.title3.weight(.semibold))
                Spacer()
                Toggle("启用此账号", isOn: $isEnabled)
                    .toggleStyle(.switch)
            }

            // One-click presets
            VStack(alignment: .leading, spacing: 6) {
                Text("常用邮箱服务商预设（点击自动填入端口与协议）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(MailProviderPresets.all) { preset in
                            Button(preset.name) {
                                applyPreset(preset)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                if !selectedPresetNote.isEmpty {
                    Text("提示：\(selectedPresetNote)")
                        .font(.caption2)
                        .foregroundStyle(PulseTheme.indigo)
                }
            }

            Form {
                Section("账号信息") {
                    TextField("显示名称（例如：工作邮箱）", text: $displayName)
                    TextField("邮箱地址", text: $emailAddress)
                        .onChange(of: emailAddress) { _, newValue in
                            if username.isEmpty || existingAccount == nil {
                                username = newValue
                            }
                        }
                    TextField("登录用户名（通常与邮箱地址相同）", text: $username)
                    SecureField("密码或专用授权码（存储于钥匙串）", text: $password)
                }

                Section("IMAP 接收服务器") {
                    TextField("IMAP 主机（如 imap.qq.com）", text: $imapHost)
                    HStack {
                        TextField("端口", value: $imapPort, format: .number)
                            .frame(width: 90)
                        Toggle("使用 SSL/TLS", isOn: $imapUseTLS)
                    }
                }

                Section("SMTP 发送服务器") {
                    TextField("SMTP 主机（如 smtp.qq.com）", text: $smtpHost)
                    HStack {
                        TextField("端口", value: $smtpPort, format: .number)
                            .frame(width: 90)
                        Toggle("使用 TLS / STARTTLS", isOn: $smtpUseTLS)
                    }
                }
            }
            .formStyle(.grouped)

            if let result = testResult {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("连接测试结果", systemImage: "network")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Text("总耗时 \(result.latencyMs) ms")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        Image(systemName: result.imapOK ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(result.imapOK ? PulseTheme.emerald : PulseTheme.coral)
                        Text("IMAP：\(result.imapDetail)")
                            .font(.caption)
                    }
                    HStack(spacing: 8) {
                        Image(systemName: result.smtpOK ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(result.smtpOK ? PulseTheme.emerald : PulseTheme.coral)
                        Text("SMTP：\(result.smtpDetail)")
                            .font(.caption)
                    }
                }
                .padding(10)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack {
                Button {
                    Task {
                        isTesting = true
                        testResult = await IMAPMailProvider.testAccount(config: currentConfig, password: password)
                        isTesting = false
                    }
                } label: {
                    if isTesting {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("测试 IMAP & SMTP 连接", systemImage: "bolt.horizontal.circle")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(isTesting || imapHost.isEmpty || emailAddress.isEmpty || password.isEmpty)

                Spacer()

                Button("取消") {
                    dismiss()
                }

                Button("保存账号") {
                    viewModel.upsertIMAPAccount(currentConfig, password: password)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(PulseTheme.indigo)
                .disabled(emailAddress.trimmingCharacters(in: .whitespaces).isEmpty || imapHost.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 560, height: 610)
    }

    private func applyPreset(_ preset: MailProviderPreset) {
        if !preset.imapHost.isEmpty {
            imapHost = preset.imapHost
        }
        imapPort = preset.imapPort
        imapUseTLS = preset.imapUseTLS
        if !preset.smtpHost.isEmpty {
            smtpHost = preset.smtpHost
        }
        smtpPort = preset.smtpPort
        smtpUseTLS = preset.smtpUseTLS
        if displayName.isEmpty {
            displayName = preset.name
        }
        selectedPresetNote = preset.note
    }
}

// MARK: - Send Summary Email Sheet

struct SendSummaryEmailSheet: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var selectedAccountID: String = ""
    @State private var recipient: String = ""
    @State private var errorText: String?

    private var enabledAccounts: [IMAPAccountConfig] {
        viewModel.settings.imapAccounts.filter(\.isEnabled)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("发送今日摘要到邮箱", systemImage: "paperplane.fill")
                .font(.title3.weight(.semibold))

            Form {
                Picker("发件账号", selection: $selectedAccountID) {
                    ForEach(enabledAccounts) { acc in
                        Text("\(acc.displayName.isEmpty ? acc.emailAddress : acc.displayName) <\(acc.emailAddress)>")
                            .tag(acc.id)
                    }
                }
                TextField("收件人邮箱", text: $recipient)
            }
            .formStyle(.grouped)
            .onAppear {
                if selectedAccountID.isEmpty, let first = enabledAccounts.first {
                    selectedAccountID = first.id
                    if recipient.isEmpty {
                        recipient = first.emailAddress
                    }
                }
            }

            if let errorText {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(PulseTheme.coral)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button {
                    guard let account = enabledAccounts.first(where: { $0.id == selectedAccountID }) else { return }
                    Task {
                        errorText = nil
                        do {
                            try await viewModel.sendDigestEmail(using: account, to: recipient)
                            dismiss()
                        } catch {
                            errorText = error.localizedDescription
                        }
                    }
                } label: {
                    if viewModel.isSendingSummaryEmail {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("发送邮件")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(PulseTheme.indigo)
                .disabled(viewModel.isSendingSummaryEmail || recipient.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440, height: 260)
    }
}
