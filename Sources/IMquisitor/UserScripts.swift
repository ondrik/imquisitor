import Foundation

/// JavaScript injected into every service page. Messages go to Swift through
/// `window.webkit.messageHandlers.imq` (see ServiceSession).
enum UserScripts {
    /// Replaces the Web Notifications API with a shim that forwards notifications
    /// to macOS (WKWebView does not show web notifications by itself).
    static let notificationShim = #"""
    (function () {
      if (window.__imqNotificationShim) return;
      window.__imqNotificationShim = true;
      var bridge = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.imq;
      if (!bridge) return;

      var live = new Map();
      var seq = 0;
      var prefix = Math.random().toString(36).slice(2, 8);

      class IMQNotification extends EventTarget {
        constructor(title, options) {
          super();
          options = options || {};
          this.title = title === undefined ? '' : String(title);
          this.body = options.body ? String(options.body) : '';
          this.tag = options.tag ? String(options.tag) : '';
          this.icon = options.icon ? String(options.icon) : '';
          this.data = options.data === undefined ? null : options.data;
          this.silent = !!options.silent;
          this.onclick = null; this.onshow = null; this.onclose = null; this.onerror = null;
          this._imqId = prefix + '-' + (++seq);
          live.set(this._imqId, this);
          if (live.size > 200) live.delete(live.keys().next().value);
          bridge.postMessage({ type: 'notification', id: this._imqId, title: this.title,
                               body: this.body, tag: this.tag, silent: this.silent });
          var self = this;
          setTimeout(function () { self._imqFire('show'); }, 0);
        }
        _imqFire(type) {
          var ev = new Event(type, { cancelable: true });
          var handler = this['on' + type];
          if (typeof handler === 'function') {
            try { handler.call(this, ev); } catch (e) { console.error(e); }
          }
          this.dispatchEvent(ev);
        }
        close() {
          if (!live.has(this._imqId)) return;
          live.delete(this._imqId);
          this._imqFire('close');
        }
        static get permission() { return 'granted'; }
        static get maxActions() { return 0; }
        static requestPermission(callback) {
          if (typeof callback === 'function') callback('granted');
          return Promise.resolve('granted');
        }
      }

      window.__imqNotificationClicked = function (id) {
        var n = live.get(id);
        if (!n) return false;
        try { window.focus(); } catch (e) {}
        n._imqFire('click');
        return true;
      };

      Object.defineProperty(window, 'Notification', { value: IMQNotification, writable: true, configurable: true });

      try {
        if (window.ServiceWorkerRegistration && ServiceWorkerRegistration.prototype.showNotification) {
          ServiceWorkerRegistration.prototype.showNotification = function (title, options) {
            new IMQNotification(title, options);
            return Promise.resolve();
          };
        }
      } catch (e) {}

      try {
        if (navigator.permissions && navigator.permissions.query) {
          var originalQuery = navigator.permissions.query.bind(navigator.permissions);
          navigator.permissions.query = function (descriptor) {
            if (descriptor && descriptor.name === 'notifications') {
              return Promise.resolve({ state: 'granted', status: 'granted', name: 'notifications', onchange: null,
                                       addEventListener: function () {}, removeEventListener: function () {} });
            }
            return originalQuery(descriptor);
          };
        }
      } catch (e) {}
    })();
    """#

    /// Parses an unread count out of a page title: "(3) Discord", "Inbox (12) - Gmail",
    /// "Element [5]", "4 unread"; a leading "•", "●", "*" or "(*)" means unread without a count.
    /// A count is read only where sites put it: at the start, at the end, or after the folder
    /// name that starts the title ("Inbox (12) - …"). Numbers elsewhere are usually text of
    /// the page, e.g. Gmail's title is the subject while a message is open (#36).
    /// Kept separate so that the tests can run it in JavaScriptCore.
    static let titleParser = #"""
    function imqParseTitle(title) {
      title = String(title || '');
      var m = title.match(/^\s*[(\[](\d{1,5})\+?[)\]]/) ||
              title.match(/^\s*(\d{1,5})\s+unread/i) ||
              title.match(/(?:^|\s)[(\[](\d{1,5})\+?[)\]]\s*$/) ||
              title.match(/^\s*[^\s\d()\[\]]+\s*[(\[](\d{1,5})\+?[)\]]\s*(?:[-–—|·:]|$)/) ||
              title.match(/^\s*(?:Boîte de réception|Posta in arrivo|Caixa de entrada|Bandeja de entrada|Postvak IN|Doručená pošta|Gelen Kutusu|Kotak Masuk)\s*\((\d{1,5})\+?\)/i);
      if (m) return { direct: parseInt(m[1], 10) || 0, indirect: false };
      if (/^\s*[•●*]/.test(title) || /^\s*\(\s*[•●*]\s*\)/.test(title)) return { direct: 0, indirect: true };
      return { direct: 0, indirect: false };
    }
    function imqNumber(text) {
      var m = String(text || '').replace(/[\s,. ]/g, '').match(/\d+/);
      return m ? Math.min(parseInt(m[0], 10), 99999) : 0;
    }
    function imqMerge(dom, title) {
      if (!dom) return title;
      return { direct: dom.direct > 0 ? dom.direct : title.direct, indirect: !!(dom.indirect || title.indirect) };
    }
    """#

    /// Unread counters for services whose page title has no count (or not the useful one).
    /// They read the badges in the service's own sidebar. Web apps change their markup,
    /// so every counter may stop finding anything; the title is then used again.
    /// Selectors follow the Ferdium recipes (MIT): https://github.com/ferdium/ferdium-recipes
    static let domCounters = #"""
    function imqCounters(document, location) {
      function sum(sel) {
        var t = 0;
        document.querySelectorAll(sel).forEach(function (e) { t += imqNumber(e.textContent); });
        return t;
      }
      function count(sel) { return document.querySelectorAll(sel).length; }
      return {
        slack: function () {
          var unread = '.p-channel_sidebar__channel--unread:not(.p-channel_sidebar__channel--muted)';
          if (!document.querySelector('.p-channel_sidebar')) return null;
          return { direct: sum(unread + ' .p-channel_sidebar__badge'), indirect: count(unread) > 0 };
        },
        googleChat: function () {
          var d = document.querySelector('div[data-section-type="1"] div.TeR7uc');
          var i = document.querySelector('div[data-section-type="2"] div.TeR7uc');
          if (!d && !i) return null;
          return { direct: d ? imqNumber(d.textContent) : 0, indirect: !!(i && imqNumber(i.textContent)) };
        },
        googleMessages: function () {
          return { direct: count('.text-content.unread'), indirect: false };
        },
        googleVoice: function () {
          var el = document.querySelector('.msgCount');
          if (el && el.textContent) return { direct: imqNumber(el.textContent), indirect: false };
          return { direct: sum('a[gv-test-id="sidenav-messages"] .navItemBadge, a[gv-test-id="sidenav-calls"] .navItemBadge, '
                               + 'a[gv-test-id="sidenav-voicemail"] .navItemBadge'), indirect: false };
        },
        telegram: function () {
          if (/^\/k/.test(location.pathname)) {
            var direct = 0, groups = 0;
            document.querySelectorAll('.rp:not(.is-muted)').forEach(function (row) {
              var badge = row.querySelector('.dialog-subtitle-badge');
              if (!badge) return;
              if (Number(row.dataset.peerId) > 0) direct += imqNumber(badge.textContent);
              else groups += imqNumber(badge.textContent);
            });
            return { direct: direct, indirect: groups > 0 };
          }
          return { direct: sum('.chat-list .ListItem.private .ChatBadge.unread:not(.muted)'),
                   indirect: sum('.chat-list .ListItem.group .ChatBadge.unread:not(.muted)') > 0 };
        },
        element: function () {
          return { direct: 0, indirect: count('.mx_SpaceTreeLevel .mx_NotificationBadge_dot') > 0 };
        },
        nextcloudTalk: function () {
          var c = '.counter-bubble__counter';
          return { direct: sum(c + '--highlighted'),
                   indirect: sum('.app-navigation-entry__counter, ' + c + ':not(' + c + '--highlighted)') > 0 };
        },
        zoom: function () {
          return { direct: sum('[class*="lowerBadge-"] [class*="numberBadge-"]'), indirect: count('[class*="modeUnread-"]') > 0 };
        },
        webex: function () {
          var e = document.querySelector('.navigation-list-item--badgeCount, .navigation-list-item--badgeCount-minimized');
          return e ? { direct: imqNumber(e.textContent), indirect: false } : null;
        },
        bluesky: function () {
          var messages = document.querySelector('a[href^="/messages"] [aria-label*="unread"]');
          var notifications = document.querySelector('a[href^="/notifications"] [aria-label*="unread"]');
          if (!messages && !notifications) return null;
          return { direct: messages ? imqNumber(messages.textContent || messages.getAttribute('aria-label')) : 0,
                   indirect: !!notifications };
        },
        outlook: function () {
          // The first folder group ("Favorites", which holds the Inbox by default).
          var favorites = document.querySelector('div[role=tree] > div:nth-of-type(1)');
          if (!favorites) return null;
          var total = 0;
          favorites.querySelectorAll('span.screenReaderOnly').forEach(function (s) {
            if (s.previousSibling) total += imqNumber(s.previousSibling.textContent);
          });
          return { direct: total, indirect: false };
        },
        protonMail: function () {
          var best = 0, found = false;
          document.querySelectorAll('[data-testid="navigation-link:inbox"] [data-testid="navigation-link:unread-count"]')
            .forEach(function (e) { found = true; best = Math.max(best, imqNumber(e.textContent)); });
          return found ? { direct: best, indirect: false } : null;
        },
        fastmail: function () {
          return { direct: sum('.v-MailboxSource--inbox .v-MailboxSource-badge'), indirect: false };
        },
        // A selector chosen by the user: numbers in the matching elements are added up;
        // a matching element without a number means "unread" without a count.
        selector: function (sel) {
          var els = document.querySelectorAll(sel);
          if (!els.length) return null;
          var direct = 0, indirect = false;
          els.forEach(function (e) {
            var n = imqNumber(e.textContent || e.getAttribute('aria-label'));
            if (n) direct += n; else indirect = true;
          });
          return { direct: direct, indirect: indirect };
        }
      };
    }
    """#

    /// Reports the unread count: the service's own counter (or the user's selector) where
    /// one exists, otherwise, or when it finds nothing, the count in the page title.
    static func unreadCounter(kind: ServiceKind, selector: String?) -> String {
        let trimmed = selector?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let settings: [String: String] = ["kind": kind.rawValue, "selector": trimmed]
        let json = (try? JSONSerialization.data(withJSONObject: settings))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return unreadCounterTemplate.replacingOccurrences(of: "__IMQ_SETTINGS__", with: json)
    }

    private static let unreadCounterTemplate = #"""
    (function () {
      if (window.__imqUnread) return;
      window.__imqUnread = true;
      var bridge = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.imq;
      if (!bridge) return;
      var settings = __IMQ_SETTINGS__;
    """# + titleParser + domCounters + #"""
      var counters = imqCounters(document, location);
      var last = null;
      function fromPage() {
        try {
          if (settings.selector) return counters.selector(settings.selector);
          var counter = counters[settings.kind];
          return counter ? counter() : null;
        } catch (e) {
          return null;
        }
      }
      function check() {
        var r = imqMerge(fromPage(), imqParseTitle(document.title));
        var key = r.direct + '|' + r.indirect;
        if (key !== last) {
          last = key;
          bridge.postMessage({ type: 'unread', direct: r.direct, indirect: r.indirect });
        }
      }
      var root = document.head || document.documentElement;
      if (root) new MutationObserver(check).observe(root, { subtree: true, childList: true, characterData: true });
      setInterval(check, 2000);
      check();
    })();
    """#

    /// Login-form detection and filling. Runs in an isolated content world, so the
    /// page's own scripts can neither call `__imqFill` nor post to `imqAutofill`.
    /// Swift only answers with credentials for HTTPS frames on the service's own hosts,
    /// and `__imqFill` re-checks the origin right before writing.
    static let autofill = #"""
    (function () {
      if (window.__imqAutofill) return;
      window.__imqAutofill = true;
      var bridge = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.imqAutofill;
      if (!bridge) return;
      var announced = new WeakSet();

      function visible(el) {
        if (el.disabled || el.readOnly) return false;
        var r = el.getBoundingClientRect();
        if (r.width < 2 || r.height < 2) return false;
        var s = getComputedStyle(el);
        return s.visibility !== 'hidden' && s.display !== 'none' && parseFloat(s.opacity) > 0.05;
      }
      function passwordField() {
        return Array.prototype.find.call(document.querySelectorAll('input[type=password]'), function (el) {
          return visible(el) && !/new-password/.test(el.getAttribute('autocomplete') || '');
        }) || null;
      }
      function usernameField(pw) {
        var sel = 'input[autocomplete~="username"], input[type=email], input[name*="user" i], input[name*="login" i], ' +
                  'input[name*="email" i], input[id*="user" i], input[id*="email" i], input#identifierId';
        var candidates = Array.prototype.filter.call(document.querySelectorAll(sel), function (el) {
          return visible(el) && ['password', 'hidden', 'search', 'checkbox', 'radio'].indexOf(el.type) === -1;
        });
        if (pw && pw.form) {
          var sameForm = candidates.filter(function (el) { return el.form === pw.form; });
          if (sameForm.length) return sameForm[0];
        }
        return candidates[0] || null;
      }
      function isLoginPage() {
        return /(^|\.)accounts\.|login|signin|sign-in|sign_in/i.test(location.hostname + location.pathname);
      }
      function scan(force) {
        var pw = passwordField();
        var user = usernameField(pw);
        var usernameStep = user && /username/.test(user.getAttribute('autocomplete') || '');
        if (!pw && !usernameStep && !(force && user)) return;
        if (!force) {
          if (!isLoginPage()) return;
          if (!((pw && !announced.has(pw)) || (user && !announced.has(user)))) return;
        }
        if (pw) announced.add(pw);
        if (user) announced.add(user);
        bridge.postMessage({ type: 'loginForm', force: !!force });
      }
      function setValue(el, value) {
        el.focus();
        Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(el, value);
        el.dispatchEvent(new Event('input', { bubbles: true }));
        el.dispatchEvent(new Event('change', { bubbles: true }));
      }

      window.__imqFill = function (args) {
        if (location.origin !== args.origin) return false;
        var pw = passwordField();
        var user = usernameField(pw);
        var filled = false;
        if (user && args.username && (args.force || !user.value)) { setValue(user, args.username); filled = true; }
        if (pw && args.password && (args.force || !pw.value)) { setValue(pw, args.password); filled = true; }
        if (pw) pw.focus(); else if (user) user.focus();
        return filled;
      };
      window.__imqRequestFill = function () { scan(true); };

      var pending = null;
      new MutationObserver(function () {
        if (pending) return;
        pending = setTimeout(function () { pending = null; scan(false); }, 300);
      }).observe(document.documentElement, { subtree: true, childList: true, attributes: true,
                                             attributeFilter: ['type', 'style', 'class', 'hidden'] });
      scan(false);
    })();
    """#

    /// Returns the URL of the best icon the page declares.
    static let iconFinder = #"""
    (function () {
      var best = null, bestScore = -1;
      document.querySelectorAll('link[rel]').forEach(function (l) {
        var rel = (l.getAttribute('rel') || '').toLowerCase();
        if (rel.indexOf('icon') === -1 || rel.indexOf('mask-icon') !== -1) return;
        // SVG icons are not drawn by NSImage reliably; prefer bitmaps.
        var type = (l.getAttribute('type') || '').toLowerCase();
        if (type.indexOf('svg') !== -1 || /\.svg(\?|#|$)/i.test(l.href)) return;
        var size = 0, sizes = l.getAttribute('sizes');
        if (sizes) { var m = sizes.match(/(\d+)/); if (m) size = parseInt(m[1], 10); }
        var score = size + (rel.indexOf('apple-touch-icon') !== -1 ? 1000 : 0);
        if (score > bestScore) { bestScore = score; best = l.href; }
      });
      return best || (location.origin + '/favicon.ico');
    })();
    """#
}
