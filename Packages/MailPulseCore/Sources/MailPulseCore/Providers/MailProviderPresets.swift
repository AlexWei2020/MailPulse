import Foundation

public enum MailProviderPresets {
    public static let all: [MailProviderPreset] = [
        MailProviderPreset(
            id: "qq",
            name: "QQ 邮箱",
            imapHost: "imap.qq.com",
            imapPort: 993,
            imapUseTLS: true,
            smtpHost: "smtp.qq.com",
            smtpPort: 465,
            smtpUseTLS: true,
            note: "请在 QQ 邮箱「设置 → 账户」中开启 IMAP/SMTP 服务并使用授权码登录"
        ),
        MailProviderPreset(
            id: "163",
            name: "163 网易邮箱",
            imapHost: "imap.163.com",
            imapPort: 993,
            imapUseTLS: true,
            smtpHost: "smtp.163.com",
            smtpPort: 465,
            smtpUseTLS: true,
            note: "请在 163 邮箱「设置 → POP3/SMTP/IMAP」中开启服务并使用授权码"
        ),
        MailProviderPreset(
            id: "126",
            name: "126 网易邮箱",
            imapHost: "imap.126.com",
            imapPort: 993,
            imapUseTLS: true,
            smtpHost: "smtp.126.com",
            smtpPort: 465,
            smtpUseTLS: true,
            note: "请在 126 邮箱「设置 → POP3/SMTP/IMAP」中开启服务并使用授权码"
        ),
        MailProviderPreset(
            id: "gmail",
            name: "Gmail",
            imapHost: "imap.gmail.com",
            imapPort: 993,
            imapUseTLS: true,
            smtpHost: "smtp.gmail.com",
            smtpPort: 465,
            smtpUseTLS: true,
            note: "需开启两步验证并在 Google 账户中生成应用专用密码（App Password）"
        ),
        MailProviderPreset(
            id: "outlook",
            name: "Outlook / Office 365",
            imapHost: "outlook.office365.com",
            imapPort: 993,
            imapUseTLS: true,
            smtpHost: "smtp.office365.com",
            smtpPort: 587,
            smtpUseTLS: true,
            note: "企业或个人 Outlook 邮箱（如启用现代验证，建议使用 Apple Mail 接入或应用密码）"
        ),
        MailProviderPreset(
            id: "icloud",
            name: "iCloud 邮箱",
            imapHost: "imap.mail.me.com",
            imapPort: 993,
            imapUseTLS: true,
            smtpHost: "smtp.mail.me.com",
            smtpPort: 587,
            smtpUseTLS: true,
            note: "请前往 appleid.apple.com 生成「App 专用密码」作为邮箱密码"
        ),
        MailProviderPreset(
            id: "exmail",
            name: "腾讯企业邮",
            imapHost: "imap.exmail.qq.com",
            imapPort: 993,
            imapUseTLS: true,
            smtpHost: "smtp.exmail.qq.com",
            smtpPort: 465,
            smtpUseTLS: true,
            note: "若管理员开启了安全登录限制，请使用企业微信或网页端生成的客户端专用密码"
        ),
        MailProviderPreset(
            id: "custom",
            name: "自定义 IMAP / SMTP",
            imapHost: "",
            imapPort: 993,
            imapUseTLS: true,
            smtpHost: "",
            smtpPort: 465,
            smtpUseTLS: true,
            note: "手动填写企业或自建邮件服务器的 IMAP 与 SMTP 主机和端口"
        )
    ]
}
