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

    /// Reads the unread count from the page title, which is how Discord ("(3) Discord",
    /// "• Discord"), Zulip ("(5) … - Zulip") and many others expose it.
    static let unreadCounter = #"""
    (function () {
      if (window.__imqUnread) return;
      window.__imqUnread = true;
      var bridge = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.imq;
      if (!bridge) return;
      var last = null;
      function parse(title) {
        var m = title.match(/\((\d+)\+?\)/) || title.match(/(\d+)\s+unread/i);
        if (m) return { direct: parseInt(m[1], 10) || 0, indirect: false };
        if (/^\s*[•●*]/.test(title)) return { direct: 0, indirect: true };
        return { direct: 0, indirect: false };
      }
      function check() {
        var r = parse(document.title || '');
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

    /// Returns the URL of the best icon the page declares.
    static let iconFinder = #"""
    (function () {
      var best = null, bestScore = -1;
      document.querySelectorAll('link[rel]').forEach(function (l) {
        var rel = (l.getAttribute('rel') || '').toLowerCase();
        if (rel.indexOf('icon') === -1) return;
        var size = 0, sizes = l.getAttribute('sizes');
        if (sizes) { var m = sizes.match(/(\d+)/); if (m) size = parseInt(m[1], 10); }
        var score = size + (rel.indexOf('apple-touch-icon') !== -1 ? 1000 : 0);
        if (score > bestScore) { bestScore = score; best = l.href; }
      });
      return best || (location.origin + '/favicon.ico');
    })();
    """#
}
