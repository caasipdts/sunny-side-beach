/** @odoo-module **/

import { Component, onMounted, onWillUnmount, useState } from "@odoo/owl";
import { registry } from "@web/core/registry";

class SunnysideSyncStatus extends Component {
    static template = "sunnyside_sync.Status";

    setup() {
        this.status = useState({
            available: false,
            state: "unknown",
            pending_count: null,
            quarantined_count: 0,
            last_success_at: false,
            offline_since: false,
            last_error: "",
        });
        this.timer = null;
        this.refresh = this.refresh.bind(this);
        onMounted(() => {
            this.refresh();
            this.timer = setInterval(this.refresh, 20000);
        });
        onWillUnmount(() => clearInterval(this.timer));
    }

    async refresh() {
        try {
            const response = await fetch("/sunnyside_sync/status", {
                method: "GET",
                headers: { Accept: "application/json" },
                credentials: "same-origin",
                cache: "no-store",
            });
            if (!response.ok) {
                throw new Error(`Status request failed: ${response.status}`);
            }
            const data = await response.json();
            if (!Number.isInteger(data.pending_count) || data.pending_count < 0) {
                throw new Error("The sync status response has an invalid pending count.");
            }
            Object.assign(this.status, data, { available: true });
        } catch {
            Object.assign(this.status, {
                available: false,
                state: "unknown",
                pending_count: null,
                quarantined_count: 0,
                last_error: "Sync status is unavailable.",
            });
        }
    }

    get label() {
        if (!this.status.available) {
            return "Sync status unavailable";
        }
        const label = {
            online: "Online",
            degraded: "Degraded",
            offline: "Offline",
            unknown: "Sync",
        }[this.status.state] || "Sync";
        return `${label} \u00b7 ${this.status.pending_count} pending`;
    }

    get title() {
        if (!this.status.available) {
            return this.status.last_error;
        }
        if (this.status.state === "offline") {
            return `Offline since ${this.status.offline_since || "unknown"}; ${this.status.pending_count} records queued. ${this.status.last_error}`;
        }
        return `${this.status.last_error || "Synchronization status"} \u00b7 ${this.status.quarantined_count} quarantined`;
    }
}

registry.category("systray").add("sunnyside_sync.status", {
    Component: SunnysideSyncStatus,
}, { sequence: 80 });
