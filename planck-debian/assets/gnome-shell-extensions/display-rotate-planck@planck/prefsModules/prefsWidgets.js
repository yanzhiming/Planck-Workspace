// SPDX-FileCopyrightText: 2026 Djinn Alexio
// SPDX-License-Identifier: GPL-3.0-only

//#region Imports
import Adw from 'gi://Adw';
import Gdk from 'gi://Gdk';
import Gio from 'gi://Gio';
import GObject from 'gi://GObject';
import Gtk from 'gi://Gtk';

import {gettext as _} from 'resource:///org/gnome/Shell/Extensions/js/extensions/prefs.js';
//#endregion

//#region Button row
export const DisplayRotateButtonRow = GObject.registerClass(
class DisplayRotateButtonRow extends Adw.ExpanderRow {
    constructor(settings, enabledKey, positionKey, indexKey, buttonName) {
        super({title: buttonName});

        //#region Status
        const activeRow = new Adw.SwitchRow({
            title: _('Show Button'),
            subtitle: _('Show this button on the panel'),
        });
        settings.bind(enabledKey, activeRow, 'active', Gio.SettingsBindFlags.DEFAULT);
        this.add_row(activeRow);
        //#endregion

        //#region Position
        const positionLabelList = new Gtk.StringList();
        [_('Left'), _('Center'), _('Right')]
                .forEach((position) => positionLabelList.append(position));

        const positionRow = new Adw.ComboRow({
            title: _('Position'),
            subtitle: _('Where this button appears on the panel'),
            model: positionLabelList,
            selected: settings.get_enum(positionKey),
        });
        positionRow.connect('notify::selected', (widget) =>
            settings.set_enum(positionKey, widget.selected)
        );
        this.add_row(positionRow);
        //#endregion

        //#region Index
        const indexRow = new Adw.SpinRow({
            title: _('Order'),
            subtitle: _('Position among other items in the same panel section'),
            adjustment: new Gtk.Adjustment({
                lower: -1,
                upper: 100,
                step_increment: 1,
            }),
        });
        settings.bind(indexKey, indexRow, 'value', Gio.SettingsBindFlags.DEFAULT);
        this.add_row(indexRow);
        //#endregion
    }
});
//#endregion

//#region Keybinding row
/**
 * A row that allows users to set a keyboard shortcut.
 *
 * @param {Gio.Settings} settings - The settings object for this extension.
 * @param {string} key -  The settings key for this color setting.
 * @param {string} shortcutName - The name of the shortcut and title of the row.
 */
export const DisplayRotateKeybindingRow = GObject.registerClass(
class DisplayRotateKeybindingRow extends Adw.ActionRow {
    #label;
    #box;
    #resetButton;
    #captureWindow;

    constructor(settings, key, shortcutName) {
        super({
            title: shortcutName,
            subtitle: _('Set shortcut'),
            activatable: true,
        });

        // Display current keybinding
        this.#label = new Gtk.ShortcutLabel({
            disabled_text: _('New shortcut…'),
            valign: Gtk.Align.CENTER,
            accelerator: settings.get_strv(key)[0],
        });
        this.#box = new Gtk.Box({orientation: Gtk.Orientation.HORIZONTAL});
        this.#box.append(this.#label);
        this.add_suffix(this.#box);

        // Button to reset keybinding
        this.#resetButton = new Gtk.Button({
            icon_name: 'edit-delete-symbolic',
            css_classes: ['destructive-action'],
            valign: Gtk.Align.CENTER,
        });
        this.#resetButton.connect('clicked', this.#resetKeybinding.bind(this));
        this.add_suffix(this.#resetButton);

        // Hide reset button if no shortcut is set
        if (!this.#label.accelerator)
            this.#resetButton.visible = false;

        // Connect row activation to open capture window
        this.connect('activated', this.#openCaptureWindow.bind(this));

        // Connect change in accelerator to setting update
        this.#label.connect('notify::accelerator', (widget) =>
            settings.set_strv(key, [widget.accelerator])
            // Main.wm.addKeybinding takes string arrays, not strings
        );
    }

    //#region Keybinding row methods
    #resetKeybinding() {
        this.#label.accelerator = '';
        this.#resetButton.visible = false;
    }

    #openCaptureWindow() {
        const controller = new Gtk.EventControllerKey();

        const content = new Adw.StatusPage({
            title: _('Set shortcut'),
            description: _('Press Esc to cancel or Backspace to disable the keyboard shortcut'),
            icon_name: 'preferences-desktop-keyboard-shortcuts-symbolic',
        });

        this.#captureWindow = new Adw.Window({
            modal: true,
            transient_for: this.get_root(),
            width_request: 480,
            height_request: 320,
            content,
        });

        this.#captureWindow.add_controller(controller);
        controller.connect('key-pressed', this.#registerKey.bind(this));
        this.#captureWindow.present();
    }

    #registerKey(widget, keyval, keycode, state) {
        // Get default modifier mask (keys) that are currently pressed
        let mask = state & Gtk.accelerator_get_default_mod_mask();
        // Filter out CAPS LOCK
        mask &= ~Gdk.ModifierType.LOCK_MASK;

        // If Esc is pressed without modifiers, close capture window
        if (!mask && keyval === Gdk.KEY_Escape) {
            this.#captureWindow.destroy();
            return Gdk.EVENT_STOP;
        }

        // If Backspace is pressed, reset keybinding
        if (keyval === Gdk.KEY_BackSpace) {
            this.#resetKeybinding();
            this.#captureWindow.destroy();
            return Gdk.EVENT_STOP;
        }

        // If the key combination is not acceptable, ignore it
        if (!this.#isValidBinding(mask, keycode, keyval) || !this.#isValidAccel(mask, keyval))
            return Gdk.EVENT_STOP;

        this.#label.accelerator = Gtk.accelerator_name_with_keycode(null, keyval, keycode, mask);
        this.#resetButton.visible = true;
        this.#captureWindow.destroy();
        return Gdk.EVENT_STOP;
    }
    //#endregion

    //#region Keybinding validation
    // See https://gitlab.gnome.org/GNOME/gnome-control-center/-/blob/main/panels/keyboard/keyboard-shortcuts.c
    #isValidBinding(mask, keycode, keyval) {
        if ((mask === 0 || mask === Gdk.ModifierType.SHIFT_MASK) && keycode !== 0) {
            if (
                this.#isKeyInRange(keyval, Gdk.KEY_a, Gdk.KEY_z) ||
                this.#isKeyInRange(keyval, Gdk.KEY_A, Gdk.KEY_Z) ||
                this.#isKeyInRange(keyval, Gdk.KEY_0, Gdk.KEY_9) ||
                this.#isKeyInRange(keyval, Gdk.KEY_kana_fullstop, Gdk.KEY_semivoicedsound) ||
                this.#isKeyInRange(keyval, Gdk.KEY_Arabic_comma, Gdk.KEY_Arabic_sukun) ||
                this.#isKeyInRange(keyval, Gdk.KEY_Serbian_dje, Gdk.KEY_Cyrillic_HARDSIGN) ||
                this.#isKeyInRange(keyval, Gdk.KEY_Greek_ALPHAaccent, Gdk.KEY_Greek_omega) ||
                this.#isKeyInRange(keyval, Gdk.KEY_hebrew_doublelowline, Gdk.KEY_hebrew_taf) ||
                this.#isKeyInRange(keyval, Gdk.KEY_Thai_kokai, Gdk.KEY_Thai_lekkao) ||
                this.#isKeyInRange(keyval, Gdk.KEY_Hangul_Kiyeog, Gdk.KEY_Hangul_J_YeorinHieuh) ||
                (keyval === Gdk.KEY_space && mask === 0) ||
                this.#isKeyvalForbidden(keyval)
            )
                return false;
        }
        return true;
    }

    #isKeyvalForbidden(keyval) {
        return [
            // Navigation keys
            Gdk.KEY_Home,
            Gdk.KEY_Left,
            Gdk.KEY_Up,
            Gdk.KEY_Right,
            Gdk.KEY_Down,
            Gdk.KEY_Page_Up,
            Gdk.KEY_Page_Down,
            Gdk.KEY_End,
            Gdk.KEY_Tab,

            // Return
            Gdk.KEY_KP_Enter,
            Gdk.KEY_Return,

            Gdk.KEY_Mode_switch,
        ].includes(keyval);
    }

    #isKeyInRange(keyval, start, end) {
        return keyval >= start && keyval <= end;
    }

    #isValidAccel(mask, keyval) {
        return Gtk.accelerator_valid(keyval, mask) || (keyval === Gdk.KEY_Tab && mask !== 0);
    }
    //#endregion
});
//#endregion
