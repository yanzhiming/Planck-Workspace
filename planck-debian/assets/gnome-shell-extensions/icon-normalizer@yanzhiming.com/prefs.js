import Adw from 'gi://Adw';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Gtk from 'gi://Gtk';

import {ExtensionPreferences} from 'resource:///org/gnome/Shell/Extensions/js/extensions/prefs.js';
import {bindtextdomain} from 'gettext';

import {loadStatus} from './lib/normalizer.js';

const GETTEXT_DOMAIN = 'icon-normalizer';

function formatStatus(translate) {
    const status = loadStatus();
    if (!status)
        return translate('Not scanned yet');

    if (status.restored !== undefined) {
        return translate('Last restore: {count} icons restored')
            .replace('{count}', String(status.restored));
    }

    const time = new Date(status.time * 1000);
    const stamp = `${String(time.getMonth() + 1).padStart(2, '0')}-${String(time.getDate()).padStart(2, '0')} ` +
        `${String(time.getHours()).padStart(2, '0')}:${String(time.getMinutes()).padStart(2, '0')}`;

    return translate('Last scan {time} · {checked} checked · {normalized} normalized · {skipped} skipped')
        .replace('{time}', stamp)
        .replace('{checked}', String(status.checked))
        .replace('{normalized}', String(status.normalized.length))
        .replace('{skipped}', String(status.skipped));
}

export default class IconNormalizerPreferences extends ExtensionPreferences {
    fillPreferencesWindow(window) {
        bindtextdomain(GETTEXT_DOMAIN, GLib.build_filenamev([this.path, 'locale']));

        const settings = this.getSettings();
        const _ = text => this.gettext(text);

        const page = new Adw.PreferencesPage();
        const behavior = new Adw.PreferencesGroup({
            title: _('Behavior'),
            description: _('Only third-party application icons are adjusted; system apps are left untouched.'),
        });
        page.add(behavior);

        const enabledRow = new Adw.SwitchRow({
            title: _('Automatic normalization'),
            subtitle: _('Fix icons after an app is installed or its icon changes'),
        });
        settings.bind('enabled', enabledRow, 'active', Gio.SettingsBindFlags.DEFAULT);
        behavior.add(enabledRow);

        const ratioRow = new Adw.SpinRow({
            title: _('Target content ratio'),
            subtitle: _('Share of the square canvas filled by the artwork; closer to 100% makes icons look bigger'),
            adjustment: new Gtk.Adjustment({
                lower: 60, upper: 100, step_increment: 1, page_increment: 5, value: 88,
            }),
            digits: 0,
        });
        ratioRow.set_value(Math.round(settings.get_double('target-ratio') * 100));
        ratioRow.connect('notify::value', () => {
            settings.set_double('target-ratio', ratioRow.get_value() / 100);
        });
        behavior.add(ratioRow);

        const action = new Adw.PreferencesGroup({title: _('Actions')});
        page.add(action);

        const scanRow = new Adw.ActionRow({
            title: _('Scan now'),
            subtitle: _('Re-check all application icons'),
        });
        const scanButton = new Gtk.Button({
            label: _('Scan'),
            valign: Gtk.Align.CENTER,
            css_classes: ['suggested-action'],
        });
        scanButton.connect('clicked', () => {
            settings.set_int('trigger-scan', settings.get_int('trigger-scan') + 1);
        });
        scanRow.add_suffix(scanButton);
        action.add(scanRow);

        const restoreRow = new Adw.ActionRow({
            title: _('Restore original icons'),
            subtitle: _('Remove generated icons and restore modified files'),
        });
        const restoreButton = new Gtk.Button({
            label: _('Restore'),
            valign: Gtk.Align.CENTER,
            css_classes: ['destructive-action'],
        });
        restoreButton.connect('clicked', () => {
            settings.set_int('trigger-restore', settings.get_int('trigger-restore') + 1);
        });
        restoreRow.add_suffix(restoreButton);
        action.add(restoreRow);

        const statusGroup = new Adw.PreferencesGroup({title: _('Status')});
        page.add(statusGroup);

        const statusRow = new Adw.ActionRow({
            title: _('Last result'),
            subtitle: formatStatus(_),
        });
        const refreshButton = new Gtk.Button({
            icon_name: 'view-refresh-symbolic',
            valign: Gtk.Align.CENTER,
            css_classes: ['flat'],
            tooltip_text: _('Refresh status'),
        });
        refreshButton.connect('clicked', () => {
            statusRow.set_subtitle(formatStatus(_));
        });
        statusRow.add_suffix(refreshButton);
        statusGroup.add(statusRow);

        window.add(page);
        window.set_default_size(560, 480);
    }
}
