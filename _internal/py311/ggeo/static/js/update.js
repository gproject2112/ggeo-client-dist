// GGEO update.js — check the dist repo for a newer release, notify, and
// apply only after the user confirms. The server restarts itself on apply;
// this module polls it back and reloads the page on the new version.

var GUpdate = {
    _banner: null,
    _overlay: null,
    _role: null,

    start: function() {
        var self = this;
        fetch("/api/auth/me").then(function(r) {
            return r.ok ? r.json() : null;
        }).then(function(me) {
            self._role = me && me.data && me.data.role;
            self.check();
        }).catch(function() {
            self.check();
        });
        setInterval(function() { self.check(); }, 120000);
    },

    t: function(key, fallback) {
        if (typeof I18N !== "undefined" && I18N.t) return I18N.t(key, fallback);
        return fallback;
    },

    check: function() {
        var self = this;
        fetch("/api/update/check").then(function(r) { return r.json(); }).then(function(resp) {
            var d = resp && resp.data;
            if (!d) return;
            if (d.in_progress) { self._showOverlay(null); self._pollUntilBack(null); return; }
            if (d.update_available && d.dist_install) self._showBanner(d);
        }).catch(function() {});
    },

    _showBanner: function(d) {
        if (this._banner || this._overlay) return;
        var self = this;
        var b = document.createElement("div");
        b.style.cssText = "position:fixed;top:14px;left:50%;transform:translateX(-50%);" +
            "z-index:9999;background:#0b1f16;border:1px solid #22c55e;color:#e5e7eb;" +
            "padding:10px 16px;border-radius:12px;display:flex;gap:12px;align-items:center;" +
            "box-shadow:0 8px 30px rgba(0,0,0,.45);font-size:14px";
        var txt = document.createElement("span");
        txt.textContent = this.t("update_available", "Update available") + ": v" + d.latest +
            " (" + this.t("update_installed", "installed") + " v" + d.current + ")";
        b.appendChild(txt);
        if (this._role === "client_admin") {
            var btn = document.createElement("button");
            btn.textContent = this.t("update_now", "Update now");
            btn.style.cssText = "background:#22c55e;color:#052e16;border:0;border-radius:8px;" +
                "padding:6px 14px;font-weight:600;cursor:pointer";
            btn.onclick = function() { self._apply(d); };
            b.appendChild(btn);
        }
        var later = document.createElement("button");
        later.textContent = this.t("update_later", "Later");
        later.style.cssText = "background:transparent;color:#9ca3af;border:1px solid #374151;" +
            "border-radius:8px;padding:6px 12px;cursor:pointer";
        later.onclick = function() { self._hideBanner(); };
        b.appendChild(later);
        document.body.appendChild(b);
        this._banner = b;
    },

    _hideBanner: function() {
        if (this._banner) { this._banner.remove(); this._banner = null; }
    },

    _apply: function(d) {
        var self = this;
        var msg = this.t("update_confirm",
            "Update to v{v}? The server restarts itself; this can take a few minutes.")
            .replace("{v}", d.latest);
        if (!window.confirm(msg)) return;
        fetch("/api/update/apply", { method: "POST" }).then(function(r) {
            if (r.status === 409) {
                return r.json().then(function(e) {
                    var err = e && e.error;
                    if (err === "SESSIONS_ACTIVE") {
                        window.alert(self.t("update_sessions_active",
                            "Deactivate GPS on these devices first: ") +
                            (e.devices || []).join(", "));
                    } else {
                        window.alert(self.t("update_failed", "Update failed — see the log. Details: ") +
                            (e.message || err || r.status));
                    }
                });
            }
            self._hideBanner();
            self._showOverlay(d);
            self._pollUntilBack(d);
        }).catch(function() {
            window.alert(self.t("update_failed", "Update failed — see the log. Details: ") + "network");
        });
    },

    _showOverlay: function(d) {
        if (this._overlay) return;
        var label = d && d.latest ? "v" + d.latest : "";
        var o = document.createElement("div");
        o.style.cssText = "position:fixed;inset:0;z-index:10000;background:rgba(2,6,12,.85);" +
            "display:flex;align-items:center;justify-content:center";
        var inner = document.createElement("div");
        inner.style.cssText = "color:#e5e7eb;font-size:16px;text-align:center";
        inner.textContent = this.t("update_in_progress",
            "Updating to v{v} — the server is restarting. Please wait…")
            .replace("{v}", label);
        o.appendChild(inner);
        document.body.appendChild(o);
        this._overlay = o;
    },

    _pollUntilBack: function(d) {
        var want = d && d.latest;
        var started = Date.now();
        var tick = function() {
            fetch("/api/version", { cache: "no-store" }).then(function(r) {
                return r.json();
            }).then(function(v) {
                if (v && v.version && (!want || v.version === want)) {
                    window.location.reload();
                    return;
                }
                setTimeout(tick, 3000);
            }).catch(function() {
                setTimeout(tick, 3000);   // server restarting
            });
            if (Date.now() - started > 10 * 60 * 1000) {
                window.location.reload();  // give up waiting; show current state
            }
        };
        setTimeout(tick, 4000);
    },
};

(function() {
    var boot = function() {
        if (window.location.pathname !== "/login") GUpdate.start();
    };
    if (document.readyState === "loading") {
        document.addEventListener("DOMContentLoaded", boot);
    } else {
        boot();
    }
})();
