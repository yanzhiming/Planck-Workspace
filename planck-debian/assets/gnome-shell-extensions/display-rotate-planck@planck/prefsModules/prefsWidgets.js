// SPDX-FileCopyrightText: 2026 Djinn Alexio
// SPDX-License-Identifier: GPL-3.0-only

//#region Imports
import Adw from 'gi://Adw';
import Gio from 'gi://Gio';
import GObject from 'gi://GObject';
import Gtk from 'gi://Gtk';

import {gettext as _} from 'resource:///org/gnome/Shell/Extensions/js/extensions/prefs.js';
//#endregion

//#region Button row
export const DisplayRotateButtonRow = GObject.registerClass(
class DisplayRotateButtonRow extends Adw.ExpanderRow {
    constructor(settings, positionKey, indexKey, buttonName) {
        super({title: buttonName});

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
