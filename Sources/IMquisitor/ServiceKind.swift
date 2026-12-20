import Foundation

/// Built-in service catalog. Adding a new service type means adding a case here;
/// everything else (unread detection, notifications) is generic.
/// The order of the cases is the order of the "Add Service" catalog.
enum ServiceKind: String, Codable, CaseIterable, Identifiable {
    case discord
    case slack
    case teams
    case whatsapp
    case telegram
    case messenger
    case googleChat
    case googleMessages
    case googleVoice
    case googleMeet
    case zulip
    case mattermost
    case rocketChat
    case element
    case nextcloudTalk
    case zoom
    case webex
    case instagram
    case x
    case bluesky
    case mastodon
    case reddit
    case linkedin
    case gmail
    case outlook
    case protonMail
    case fastmail
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .discord: return "Discord"
        case .slack: return "Slack"
        case .teams: return "Microsoft Teams"
        case .whatsapp: return "WhatsApp"
        case .telegram: return "Telegram"
        case .messenger: return "Messenger"
        case .googleChat: return "Google Chat"
        case .googleMessages: return "Google Messages"
        case .googleVoice: return "Google Voice"
        case .googleMeet: return "Google Meet"
        case .nextcloudTalk: return "Nextcloud Talk"
        case .zoom: return "Zoom"
        case .webex: return "Webex"
        case .reddit: return "Reddit Chat"
        case .protonMail: return "Proton Mail"
        case .fastmail: return "Fastmail"
        case .zulip: return "Zulip"
        case .mattermost: return "Mattermost"
        case .rocketChat: return "Rocket.Chat"
        case .element: return "Element"
        case .instagram: return "Instagram"
        case .x: return "X"
        case .bluesky: return "Bluesky"
        case .mastodon: return "Mastodon"
        case .linkedin: return "LinkedIn"
        case .gmail: return "Gmail"
        case .outlook: return "Outlook"
        case .custom: return "Custom"
        }
    }

    /// Extra words the catalog search matches (former names, categories).
    var searchKeywords: [String] {
        switch self {
        case .discord: return ["chat", "gaming", "voice"]
        case .slack: return ["chat", "team", "work", "workspace", "salesforce"]
        case .teams: return ["ms teams", "office", "office 365", "microsoft 365", "work", "meetings", "skype"]
        case .whatsapp: return ["messenger", "meta", "phone"]
        case .telegram: return ["messenger", "phone", "channels"]
        case .messenger: return ["facebook", "meta", "fb"]
        case .googleChat: return ["hangouts", "workspace", "gmail", "team"]
        case .googleMessages: return ["sms", "rcs", "android", "text"]
        case .googleVoice: return ["phone", "sms", "calls", "voicemail", "google"]
        case .googleMeet: return ["video", "meetings", "calls", "hangouts", "google", "workspace"]
        case .nextcloudTalk: return ["chat", "team", "self-hosted", "open source", "spreed", "video"]
        case .zoom: return ["team chat", "meetings", "video", "work", "workplace"]
        case .webex: return ["cisco", "meetings", "team", "work", "video"]
        case .reddit: return ["chat", "dm", "social", "messages"]
        case .protonMail: return ["mail", "email", "proton", "protonmail", "encrypted", "privacy"]
        case .fastmail: return ["mail", "email", "privacy"]
        case .zulip: return ["chat", "team", "streams", "open source"]
        case .mattermost: return ["chat", "team", "self-hosted", "open source"]
        case .rocketChat: return ["chat", "team", "self-hosted", "open source"]
        case .element: return ["matrix", "chat", "open source", "federated"]
        case .instagram: return ["direct", "dm", "meta", "social"]
        case .x: return ["twitter", "dm", "social"]
        case .bluesky: return ["bsky", "at protocol", "social"]
        case .mastodon: return ["fediverse", "activitypub", "social"]
        case .linkedin: return ["messaging", "jobs", "social", "work"]
        case .gmail: return ["mail", "email", "google"]
        case .outlook: return ["mail", "email", "microsoft", "office", "hotmail", "calendar"]
        case .custom: return ["website", "web app", "url", "other"]
        }
    }

    /// Icon shown in the catalog, and in the sidebar when the site's own icon cannot be loaded.
    /// Must be a bitmap (PNG/ICO/JPEG): SVG is not drawn.
    var catalogIconURL: URL? {
        switch self {
        case .discord: return URL(string: "https://github.com/discord.png")
        case .slack: return URL(string: "https://slack.com/favicon.ico")
        case .teams: return URL(string: "https://teams.microsoft.com/favicon.ico")
        case .whatsapp: return URL(string: "https://web.whatsapp.com/favicon.ico")
        case .telegram: return URL(string: "https://telegram.org/favicon.ico")
        case .messenger: return URL(string: "https://www.facebook.com/favicon.ico")
        case .googleChat: return URL(string: "https://www.gstatic.com/images/branding/product/2x/chat_2020q4_48dp.png")
        case .googleMessages: return URL(string: "https://www.gstatic.com/images/branding/product/2x/messages_48dp.png")
        case .googleVoice: return URL(string: "https://www.gstatic.com/images/branding/product/2x/voice_2020q4_48dp.png")
        case .googleMeet: return URL(string: "https://www.gstatic.com/images/branding/product/2x/meet_2020q4_48dp.png")
        case .nextcloudTalk: return URL(string: "https://github.com/nextcloud.png")
        case .zoom: return URL(string: "https://github.com/zoom.png")
        case .webex: return URL(string: "https://github.com/webex.png")
        case .reddit: return URL(string: "https://www.redditstatic.com/shreddit/assets/favicon/192x192.png")
        case .protonMail: return URL(string: "https://github.com/ProtonMail.png")
        case .fastmail: return URL(string: "https://github.com/fastmail.png")
        case .zulip: return URL(string: "https://zulip.com/static/images/logo/zulip-icon-128x128.png")
        case .mattermost: return URL(string: "https://mattermost.com/favicon.ico")
        case .rocketChat: return URL(string: "https://www.rocket.chat/favicon.ico")
        case .element: return URL(string: "https://github.com/element-hq.png")
        case .instagram: return URL(string: "https://www.instagram.com/favicon.ico")
        case .x: return URL(string: "https://abs.twimg.com/favicons/twitter.3.ico")
        case .bluesky: return URL(string: "https://bsky.app/static/apple-touch-icon.png")
        case .mastodon: return URL(string: "https://github.com/mastodon.png")
        case .linkedin: return URL(string: "https://www.linkedin.com/favicon.ico")
        case .gmail: return URL(string: "https://www.gstatic.com/images/branding/product/2x/gmail_2020q4_48dp.png")
        case .outlook: return URL(string: "https://res.cdn.office.net/assets/mail/pwa/v1/pngs/apple-touch-icon.png")
        case .custom: return nil
        }
    }

    /// Prefilled URL in the "Add Service" page (empty = the user must enter one).
    var defaultURL: String {
        switch self {
        case .discord: return "https://discord.com/app"
        case .slack: return "https://app.slack.com/client"
        case .teams: return "https://teams.microsoft.com/"
        case .whatsapp: return "https://web.whatsapp.com/"
        case .telegram: return "https://web.telegram.org/a/"
        case .messenger: return "https://www.messenger.com/"
        case .googleChat: return "https://chat.google.com/"
        case .googleMessages: return "https://messages.google.com/web/"
        case .googleVoice: return "https://voice.google.com/u/0/"
        case .googleMeet: return "https://meet.google.com/"
        case .zoom: return "https://app.zoom.us/wc/team-chat"
        case .webex: return "https://web.webex.com/"
        case .reddit: return "https://www.reddit.com/chat/"
        case .protonMail: return "https://mail.proton.me/"
        case .fastmail: return "https://app.fastmail.com/"
        case .element: return "https://app.element.io/"
        case .instagram: return "https://www.instagram.com/direct/inbox/"
        case .x: return "https://x.com/messages"
        case .bluesky: return "https://bsky.app/messages"
        case .linkedin: return "https://www.linkedin.com/messaging/"
        case .gmail: return "https://mail.google.com/"
        case .outlook: return "https://outlook.office.com/mail/"
        case .zulip, .mattermost, .rocketChat, .mastodon, .nextcloudTalk, .custom: return ""
        }
    }

    var urlPlaceholder: String {
        switch self {
        case .zulip: return "https://your-org.zulipchat.com"
        case .mattermost: return "https://mattermost.example.com"
        case .rocketChat: return "https://chat.example.com"
        case .mastodon: return "https://mastodon.social"
        case .nextcloudTalk: return "https://cloud.example.com/apps/spreed/"
        default: return "https://…"
        }
    }

    var hint: String {
        switch self {
        case .discord:
            return "Each service has its own cookies, so you can add Discord several times to use several accounts."
        case .slack:
            return "Sign in to your workspace. Add Slack several times to keep separate logins apart."
        case .teams:
            return "For work and school accounts. With a personal Microsoft account use https://teams.live.com/v2/ instead."
        case .whatsapp:
            return "Scan the QR code with WhatsApp on your phone (Settings → Linked devices)."
        case .telegram:
            return "Sign in with the QR code (Telegram on your phone: Settings → Devices → Link Desktop Device) or your phone number."
        case .messenger:
            return "Log in with your Facebook account."
        case .googleChat:
            return "If Google refuses the sign-in (\"browser may not be secure\"), try a full Safari user agent below."
        case .googleMessages:
            return "Pair with Google Messages on your Android phone (profile picture → Device pairing → QR code scanner)."
        case .googleVoice:
            return "Calls, texts and voicemail of your Google Voice number. If Google refuses the sign-in, try a full Safari user agent below."
        case .googleMeet:
            return "Video meetings. IMquisitor asks macOS for camera and microphone access the first time. "
                + "Screen sharing is limited in embedded web views."
        case .nextcloudTalk:
            return "Enter your Nextcloud server followed by /apps/spreed/, e.g. https://cloud.example.com/apps/spreed/."
        case .zoom:
            return "Opens Zoom Team Chat. Meetings you join from it open in the Zoom app."
        case .webex:
            return "Webex messaging and spaces. Sign in with your work email."
        case .reddit:
            return "Opens Reddit's chats and direct messages."
        case .protonMail:
            return "Sign in with your Proton account. Your mailbox password never leaves the page, as in a browser."
        case .fastmail:
            return "Sign in with your Fastmail account."
        case .zulip:
            return "Enter your Zulip organization URL, e.g. https://chat.zulip.org."
        case .mattermost:
            return "Enter your Mattermost server, e.g. https://community.mattermost.com."
        case .rocketChat:
            return "Enter your Rocket.Chat server, e.g. https://open.rocket.chat."
        case .element:
            return "Element for Matrix. Choose your homeserver when signing in, or enter your own Element URL."
        case .instagram:
            return "Opens Instagram's direct messages. Log in with your Instagram username and password; \"Log in with Facebook\" opens in your browser."
        case .x:
            return "Opens X's direct messages. Sign in with your X username and password; Google/Apple sign-in may open in your browser."
        case .bluesky:
            return "Opens Bluesky's chats. Use an app password (Settings → Privacy and security → App passwords) if you like."
        case .mastodon:
            return "Enter your Mastodon server, e.g. https://mastodon.social or https://fosstodon.org."
        case .linkedin:
            return "Opens LinkedIn messaging."
        case .gmail:
            return "If Google refuses the sign-in (\"browser may not be secure\"), try a full Safari user agent below."
        case .outlook:
            return "Work, school and personal Microsoft accounts (personal ones continue on outlook.live.com)."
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
        case .slack: return ["slack.com"]
        case .teams: return ["teams.microsoft.com", "teams.cloud.microsoft", "teams.live.com", "login.microsoftonline.com", "login.live.com", "login.microsoft.com"]
        case .whatsapp: return ["whatsapp.com"]
        case .telegram: return ["telegram.org", "t.me"]
        case .messenger: return ["messenger.com", "facebook.com"]
        case .googleChat: return ["chat.google.com", "mail.google.com", "accounts.google.com", "workspace.google.com"]
        case .googleMessages: return ["messages.google.com", "accounts.google.com"]
        case .googleVoice: return ["voice.google.com", "accounts.google.com"]
        case .googleMeet: return ["meet.google.com", "accounts.google.com"]
        case .zoom: return ["zoom.us", "zoom.com"]
        case .webex: return ["webex.com"]
        case .reddit: return ["reddit.com", "chat.reddit.com"]
        case .protonMail: return ["proton.me"]
        case .fastmail: return ["fastmail.com"]
        case .element: return ["element.io", "matrix.org"]
        case .instagram: return ["instagram.com"]
        case .x: return ["x.com", "twitter.com"]
        case .bluesky: return ["bsky.app"]
        case .linkedin: return ["linkedin.com"]
        case .gmail: return ["mail.google.com", "accounts.google.com"]
        case .outlook: return ["outlook.office.com", "outlook.office365.com", "outlook.live.com", "outlook.cloud.microsoft", "login.microsoftonline.com", "login.live.com", "login.microsoft.com"]
        case .zulip, .mattermost, .rocketChat, .mastodon, .nextcloudTalk, .custom: return []
        }
    }

    /// Sign-in hosts. A clicked link to them always opens in the service's own view,
    /// even if the page asks for a new tab, so that the login cookies end up in the app.
    var authHosts: [String] {
        switch self {
        case .slack: return ["accounts.google.com"]
        case .teams: return ["login.microsoftonline.com", "login.live.com", "login.microsoft.com"]
        case .googleChat: return ["accounts.google.com"]
        case .googleMessages: return ["accounts.google.com"]
        case .googleVoice: return ["accounts.google.com"]
        case .googleMeet: return ["accounts.google.com"]
        case .gmail: return ["accounts.google.com"]
        case .outlook: return ["login.microsoftonline.com", "login.live.com", "login.microsoft.com"]
        default: return []
        }
    }
}
