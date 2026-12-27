import Gio from 'gi://Gio';
import GLib from 'gi://GLib';

import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import {bindtextdomain} from 'gettext';

import {
    collectCandidates, isSystemCandidate, isUserOwnedOverlay,
    processCandidate, refreshIconCache, restore, loadManifest, saveManifest, saveStatus,
} from './lib/normalizer.js';

const GETTEXT_DOMAIN = 'icon-normalizer';
const DEBOUNCE_MS = 3000;
const STARTUP_DELAY_MS = 4000;
const TIME_BUDGET_US = 25000;   // 每个空闲片最多占用 25ms，避免卡住 Shell

function monitoredDirs() {
    const paths = [
        GLib.build_filenamev([GLib.get_user_data_dir(), 'icons']),
        GLib.build_filenamev([GLib.get_user_data_dir(), 'applications']),
        GLib.build_filenamev([GLib.get_user_data_dir(), 'waydroid', 'data', 'icons']),
        GLib.build_filenamev([GLib.get_user_config_dir(), 'com.qodercn.app.stable', 'application-icons']),
        '/usr/share/icons/hicolor',
        '/usr/share/pixmaps',
        '/usr/share/applications',
        '/var/lib/flatpak/exports/share/icons',
        GLib.build_filenamev([GLib.get_user_data_dir(), 'flatpak', 'exports', 'share', 'icons']),
    ];
    return paths.filter(path => GLib.file_test(path, GLib.FileTest.IS_DIR));
}

export default class IconNormalizerExtension extends Extension {
    enable() {
        bindtextdomain(GETTEXT_DOMAIN, GLib.build_filenamev([this.path, 'locale']));

        this._settings = this.getSettings();
        this._monitors = [];
        this._handlers = [];
        this._debounceId = 0;
        this._scanId = 0;
        this._scanning = false;

        this._handlers.push(
            this._settings.connect('changed::target-ratio', () => this._scheduleScan(DEBOUNCE_MS)));
        this._handlers.push(
            this._settings.connect('changed::tolerance', () => this._scheduleScan(DEBOUNCE_MS)));
        this._handlers.push(
            this._settings.connect('changed::enabled', () => this._scheduleScan(0)));
        this._handlers.push(
            this._settings.connect('changed::trigger-scan', () => this._scheduleScan(0)));
        this._handlers.push(
            this._settings.connect('changed::trigger-restore', () => this._restore()));

        this._startMonitors();
        this._scheduleScan(STARTUP_DELAY_MS);
    }

    disable() {
        for (const id of this._handlers)
            this._settings.disconnect(id);
        this._handlers = [];

        for (const monitor of this._monitors)
            monitor.cancel();
        this._monitors = [];

        if (this._debounceId) {
            GLib.source_remove(this._debounceId);
            this._debounceId = 0;
        }
        if (this._scanId) {
            GLib.source_remove(this._scanId);
            this._scanId = 0;
        }

        this._settings = null;
    }

    _startMonitors() {
        for (const dir of monitoredDirs()) {
            try {
                const file = Gio.File.new_for_path(dir);
                const monitor = file.monitor_directory(Gio.FileMonitorFlags.WATCH_MOVES, null);
                monitor.connect('changed', () => this._scheduleScan(DEBOUNCE_MS));
                this._monitors.push(monitor);
            } catch {
                // 目录不可监控，忽略
            }
        }
    }

    _scheduleScan(delay) {
        if (!this._settings?.get_boolean('enabled'))
            return;
        if (this._scanId) {
            GLib.source_remove(this._scanId);
            this._scanId = 0;
        }
        this._scanId = GLib.timeout_add(GLib.PRIORITY_DEFAULT, delay, () => {
            this._scanId = 0;
            this._startScan();
            return GLib.SOURCE_REMOVE;
        });
    }

    _startScan() {
        if (this._scanning)
            return;

        let candidates;
        try {
            candidates = collectCandidates().filter(candidate =>
                !isSystemCandidate(candidate) && !isUserOwnedOverlay(candidate));
        } catch (error) {
            logError(error, 'Icon Normalizer: failed to enumerate applications');
            return;
        }

        this._scanning = true;
        const targetRatio = this._settings.get_double('target-ratio');
        const tolerance = this._settings.get_double('tolerance');
        const result = {checked: 0, normalized: [], skipped: 0, unsupported: 0, files: [], backups: []};
        let index = 0;

        GLib.idle_add(GLib.PRIORITY_DEFAULT_IDLE, () => {
            if (!this._settings) {
                this._scanning = false;
                return GLib.SOURCE_REMOVE;
            }

            const deadline = GLib.get_monotonic_time() + TIME_BUDGET_US;
            while (index < candidates.length && GLib.get_monotonic_time() < deadline) {
                const candidate = candidates[index++];
                result.checked++;
                try {
                    const outcome = processCandidate(candidate, targetRatio, tolerance);
                    if (outcome.status === 'normalized') {
                        result.normalized.push({id: candidate.id, from: outcome.ratio});
                        result.files.push(...outcome.files);
                        if (outcome.backup)
                            result.backups.push(outcome.backup);
                    } else if (outcome.status === 'unsupported') {
                        result.unsupported++;
                    } else {
                        result.skipped++;
                    }
                } catch (error) {
                    logError(error, `Icon Normalizer: failed to process ${candidate.id}`);
                }
            }

            if (index >= candidates.length) {
                this._finishScan(result);
                return GLib.SOURCE_REMOVE;
            }
            return GLib.SOURCE_CONTINUE;
        });
    }

    _finishScan(result) {
        this._scanning = false;

        if (result.files.length || result.backups.length) {
            const manifest = loadManifest();
            manifest.generated = [...new Set([...(manifest.generated ?? []), ...result.files])];
            const known = new Set((manifest.backups ?? []).map(entry => entry.original));
            manifest.backups = [...(manifest.backups ?? []),
                ...result.backups.filter(entry => !known.has(entry.original))];
            saveManifest(manifest);
        }

        if (result.files.length)
            refreshIconCache();

        saveStatus(result);
        log(`Icon Normalizer: checked ${result.checked}, normalized ${result.normalized.length}`);
    }

    _restore() {
        try {
            const {restored} = restore();
            saveStatus({checked: 0, normalized: [], skipped: 0, unsupported: 0, files: [], restored});
            log(`Icon Normalizer: restored ${restored} icons`);
        } catch (error) {
            logError(error, 'Icon Normalizer: restore failed');
        }
    }
}
