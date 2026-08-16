// SPDX-FileCopyrightText: 2026 Djinn Alexio
// SPDX-License-Identifier: GPL-3.0-only

//#region Imports
import Adw from 'gi://Adw';
import GObject from 'gi://GObject';
import Gtk from 'gi://Gtk';

import {gettext as _} from 'resource:///org/gnome/Shell/Extensions/js/extensions/prefs.js';
//#endregion

//#region About row
/**
 * A row that opens an AboutDialog window with information about the extension.
 *
 * @param {ExtensionMetadata} metadata - The metadata object from metadata.json.
 */
export const DisplayRotateAboutRow = GObject.registerClass(
class DisplayRotateAboutRow extends Adw.ActionRow {
    // Private properties
    #aboutWindow;

    constructor(metadata) {
        super({
            title: _('About Display Rotate'),
            activatable: true,
        });

        // Add row icons
        this.add_prefix(new Gtk.Image({icon_name: 'help-about-symbolic'}));
        this.add_suffix(new Gtk.Image({icon_name: 'go-next-symbolic'}));

        //#region About dialog
        this.#aboutWindow = new Adw.AboutDialog({
            application_name: metadata.name,
            comments: metadata.description,
            version: metadata['version-name'],
            website: metadata.url,
        });

        this.#aboutWindow.add_link(
            _('Extension Page'),
            'https://extensions.gnome.org/extension/10015/display-rotate/'
        );
        this.#aboutWindow.add_link(_('Donate'), 'https://www.paypal.com/paypalme/djinnalexio');
        this.#aboutWindow.add_acknowledgement_section(
            _('Forked from'),
            ['Screen Rotator https://extensions.gnome.org/extension/7177/screen-rotator/']
        );
        //#endregion

        this.connect('activated', () => this.#aboutWindow.present(this));
    }
});
//#endregion
