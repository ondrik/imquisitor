import Foundation

/// Built-in service catalog. Adding a new service type means adding a case here;
/// everything else (unread detection, notifications) is generic.
enum ServiceKind: String, Codable, CaseIterable, Identifiable {
    case discord
    case zulip
    case googleChat
    case whatsapp
    case instagram
    case x
    case bluesky
    case mastodon
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .discord: return "Discord"
        case .zulip: return "Zulip"
        case .googleChat: return "Google Chat"
        case .whatsapp: return "WhatsApp"
        case .instagram: return "Instagram"
        case .x: return "X"
        case .bluesky: return "Bluesky"
        case .mastodon: return "Mastodon"
        case .custom: return "Custom"
        }
    }

    /// Extra words the catalog search matches (former names, categories).
    var searchKeywords: [String] {
        switch self {
        case .discord: return ["chat", "gaming", "voice"]
        case .zulip: return ["chat", "team", "streams", "open source"]
        case .googleChat: return ["hangouts", "workspace", "gmail", "team"]
        case .whatsapp: return ["messenger", "meta", "phone"]
        case .instagram: return ["direct", "dm", "meta", "social"]
        case .x: return ["twitter", "dm", "social"]
        case .bluesky: return ["bsky", "at protocol", "social"]
        case .mastodon: return ["fediverse", "activitypub", "social"]
        case .custom: return ["website", "web app", "url", "other"]
        }
    }

    /// Icon shown in the catalog (the service's own favicon).
    var catalogIconURL: URL? {
        switch self {
        case .discord: return URL(string: "https://discord.com/favicon.ico")
        case .zulip: return URL(string: "https://zulip.com/static/images/logo/zulip-icon-128x128.png")
        case .googleChat: return URL(string: "https://www.gstatic.com/images/branding/product/2x/chat_2020q4_48dp.png")
        case .whatsapp: return URL(string: "https://web.whatsapp.com/favicon.ico")
        case .instagram: return URL(string: "https://www.instagram.com/favicon.ico")
        case .x: return URL(string: "https://abs.twimg.com/favicons/twitter.3.ico")
        case .bluesky: return URL(string: "https://bsky.app/static/apple-touch-icon.png")
        case .mastodon: return URL(string: "https://joinmastodon.org/logos/logo-purple.svg")
        case .custom: return nil
        }
    }

    /// Prefilled URL in the "Add Service" sheet (empty = the user must enter one).
    var defaultURL: String {
        switch self {
        case .discord: return "https://discord.com/app"
        case .googleChat: return "https://chat.google.com/"
        case .whatsapp: return "https://web.whatsapp.com/"
        case .instagram: return "https://www.instagram.com/direct/inbox/"
        case .x: return "https://x.com/messages"
        case .bluesky: return "https://bsky.app/messages"
        case .zulip, .mastodon, .custom: return ""
        }
    }

    var urlPlaceholder: String {
        switch self {
        case .zulip: return "https://your-org.zulipchat.com"
        case .mastodon: return "https://mastodon.social"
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
        case .whatsapp:
            return "Scan the QR code with WhatsApp on your phone (Settings → Linked devices)."
        case .x:
            return "Opens X's direct messages. Sign in with your X username and password; Google/Apple sign-in may open in your browser."
        case .bluesky:
            return "Opens Bluesky's chats. Use an app password (Settings → Privacy and security → App passwords) if you like."
        case .mastodon:
            return "Enter your Mastodon server, e.g. https://mastodon.social or https://fosstodon.org."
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
        case .whatsapp: return ["whatsapp.com"]
        case .instagram: return ["instagram.com"]
        case .x: return ["x.com", "twitter.com"]
        case .bluesky: return ["bsky.app"]
        case .zulip, .mastodon, .custom: return []
        }
    }

    /// Sign-in hosts. A clicked link to them always opens in the service's own view,
    /// even if the page asks for a new tab, so that the login cookies end up in the app.
    var authHosts: [String] {
        switch self {
        case .googleChat: return ["accounts.google.com"]
        default: return []
        }
    }
}
