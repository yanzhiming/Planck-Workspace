// SPDX-FileCopyrightText: 2026 Djinn Alexio
// SPDX-License-Identifier: GPL-3.0-only

//#region Imports
import Adw from 'gi://Adw';
import Gdk from 'gi://Gdk';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Gtk from 'gi://Gtk';

import {
    ExtensionPreferences,
    gettext as _,
} from 'resource:///org/gnome/Shell/Extensions/js/extensions/prefs.js';

import {DisplayRotateAboutRow} from './prefsModules/about.js';
import {DisplayRotateButtonRow, DisplayRotateKeybindingRow} from './prefsModules/prefsWidgets.js';
//#endregion

/**
 * The preferences window for the **Display Rotate** GNOME Shell extension.
 */
export default class DisplayRotatePreferences extends ExtensionPreferences {
    fillPreferencesWindow(window) {
        window.default_width = 480;
        window.default_height = 760;

        window._settings = this.getSettings();

        // Add path for custom icons
        const iconTheme = Gtk.IconTheme.get_for_display(Gdk.Display.get_default());
        const iconThemePath = GLib.build_filenamev([this.path, 'assets']);
        if (!iconTheme.get_search_path().includes(iconThemePath))
            iconTheme.add_search_path(iconThemePath);

        const mainPage = new Adw.PreferencesPage({
            title: this.metadata.name,
            icon_name: 'rotation-allowed-symbolic',
        });
        window.add(mainPage);

        //#region Disclaimer group
        const monitorCount = Gdk.Display.get_default().get_monitors().get_n_items();
        if (monitorCount > 1) {
            const disclaimerGroup = new Adw.PreferencesGroup();
            mainPage.add(disclaimerGroup);

            const disclaimer = new Adw.Banner({
                title: _('Rotation may not work properly if monitors are not all the same size.'),
                revealed: true,
            });
            disclaimerGroup.add(disclaimer);
            window.default_height = 820;
        }
        //#endregion

        //#region Panel group
        const panelGroup = new Adw.PreferencesGroup({title: _('Panel Buttons')});
        mainPage.add(panelGroup);

        const buttonRowCW = new DisplayRotateButtonRow(
            window._settings,
            'cw-button-enabled',
            'cw-button-position',
            'cw-button-index',
            _('Clockwise')
        );
        panelGroup.add(buttonRowCW);

        const buttonRowCCW = new DisplayRotateButtonRow(
            window._settings,
            'ccw-button-enabled',
            'ccw-button-position',
            'ccw-button-index',
            _('Counter-Clockwise')
        );
        panelGroup.add(buttonRowCCW);
        //#endregion

        //#region Shortcut group
        const shortcutGroup = new Adw.PreferencesGroup({title: _('Keyboard Shortcuts')});
        mainPage.add(shortcutGroup);

        const clockwiseShortcutRow = new DisplayRotateKeybindingRow(
            window._settings,
            'clockwise-keybinding',
            _('Rotate Clockwise')
        );
        shortcutGroup.add(clockwiseShortcutRow);

        const counterClockwiseShortcutRow = new DisplayRotateKeybindingRow(
            window._settings,
            'counter-clockwise-keybinding',
            _('Rotate Counter-Clockwise')
        );
        shortcutGroup.add(counterClockwiseShortcutRow);
        //#endregion

        //#region Behavior group
        const behaviorGroup = new Adw.PreferencesGroup({title: _('Behavior')});
        mainPage.add(behaviorGroup);

        const durationRow = new Adw.SwitchRow({
            title: _('Remember Orientation'),
            subtitle: _('Keep the last orientation across sessions and reboots'),
        });
        window._settings.bind(
            'remember-orientation',
            durationRow,
            'active',
            Gio.SettingsBindFlags.DEFAULT
        );
        behaviorGroup.add(durationRow);
        //#endregion

        //#region About group
        const aboutGroup = new Adw.PreferencesGroup({title: _('About')});
        mainPage.add(aboutGroup);

        const aboutRow = new DisplayRotateAboutRow(this.metadata);
        aboutGroup.add(aboutRow);
        //#endregion
    }
}
