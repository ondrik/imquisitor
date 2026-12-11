import Foundation

/// Built-in service catalog. Adding a new service type means adding a case here;
/// everything else (unread detection, notifications) is generic.
enum ServiceKind: String, Codable, CaseIterable, Identifiable {
    case discord
    case zulip
    case googleChat
    case instagram
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .discord: return "Discord"
        case .zulip: return "Zulip"
        case .googleChat: return "Google Chat"
        case .instagram: return "Instagram"
        case .custom: return "Custom"
        }
    }

    /// Prefilled URL in the "Add Service" sheet (empty = the user must enter one).
    var defaultURL: String {
        switch self {
        case .discord: return "https://discord.com/app"
        case .googleChat: return "https://chat.google.com/"
        case .instagram: return "https://www.instagram.com/direct/inbox/"
        case .zulip, .custom: return ""
        }
    }

    var urlPlaceholder: String {
        switch self {
        case .zulip: return "https://your-org.zulipchat.com"
        default: return "https://…"
        }
    }

    var hint: String {
        switch self {
        case .discord:
            return "Each service has its own cookies, so you can add Discord several times to use several accounts."
        case .zulip:
            return "Enter your Zulip organization URL, e.g. https://chat.zulip.org."
        case .googleChat:
            return "If Google refuses the sign-in (\"browser may not be secure\"), try a full Safari user agent below."
        case .instagram:
            return "Opens Instagram's direct messages. Log in with your Instagram username and password; \"Log in with Facebook\" opens in your browser."
        case .custom:
            return "Any web app. Unread counts are read from the page title, e.g. \"(3) Inbox\"."
        }
    }

    /// Hosts (matched exactly or as a parent domain) that are part of the service:
    /// clicked links to them stay inside the app, anything else opens in the default browser.
    /// The host of the service URL is always included.
    var extraInternalHosts: [String] {
        switch self {
        case .discord: return ["discord.com"]
        case .googleChat:
            // workspace.google.com: where chat.google.com sends signed-out users ("Sign in" button).
            return ["chat.google.com", "mail.google.com", "accounts.google.com", "workspace.google.com"]
        case .instagram: return ["instagram.com"]
        case .zulip, .custom: return []
        }
    }

    /// Sign-in hosts. A clicked link to them always opens in the service's own view,
    /// even if the page asks for a new tab, so that the login cookies end up in the app.
    var authHosts: [String] {
        switch self {
        case .googleChat: return ["accounts.google.com"]
        case .discord, .zulip, .instagram, .custom: return []
        }
    }
}
