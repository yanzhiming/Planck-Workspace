// SPDX-FileCopyrightText: 2023-2024 Bronzdragon <Bronzdragon@gmail.com>
// SPDX-FileCopyrightText: 2026 Djinn Alexio
// SPDX-License-Identifier: GPL-3.0-only

//#region Imports
import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import Meta from 'gi://Meta';
import Shell from 'gi://Shell';
import St from 'gi://St';

import {Extension, gettext as _} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as PanelMenu from 'resource:///org/gnome/shell/ui/panelMenu.js';
//#endregion

//#region Constants
/**
 * Method argument controlling whether the configuration is applied temporarily
 * (lost on logout) or written persistently to disk.
 *
 * @enum {number}
 */
const APPLY_METHOD = Object.freeze({
    VERIFY_ONLY: 0,
    TEMPORARY: 1,
    PERSISTENT: 2,
});
/**
 * D-Bus interface XML for `org.gnome.Mutter.DisplayConfig`.
 * Defines the `GetCurrentState` and `ApplyMonitorsConfig` methods and the
 * `MonitorsChanged` signal used to track and apply display configuration changes.
 *
 * @type {string}
 */
const DISPLAY_INTERFACE_INFO = `
<node><interface name="org.gnome.Mutter.DisplayConfig">
    <method name="GetCurrentState">
        <arg name="serial" direction="out" type="u" />
        <arg name="monitors" direction="out" type="a((ssss)a(siiddada{sv})a{sv})" />
        <arg name="logical_monitors" direction="out" type="a(iiduba(ssss)a{sv})" />
        <arg name="properties" direction="out" type="a{sv}" />
    </method>
    <method name="ApplyMonitorsConfig">
        <arg name="serial" direction="in" type="u" />
        <arg name="method" direction="in" type="u" />
        <arg name="logical_monitors" direction="in" type="a(iiduba(ssa{sv}))" />
        <arg name="properties" direction="in" type="a{sv}" />
    </method>
    <signal name='MonitorsChanged'/>
</interface></node>
`;
/**
 * Rotation steps of 90° to apply to display transform.
 *
 * @enum {number}
 */
const ROTATION_DIRECTION = Object.freeze({
    COUNTER_CLOCKWISE: 1,
    HALF: 2,
    CLOCKWISE: 3,
    FULL: 4,
});
//#endregion

//#region Classes
/**
 * The region of a screen defined by its top-left corner and dimensions.
 * Used to compute the bounding area across all logical monitors.
 *
 * @param {number} x - Left edge of the box in screen coordinates.
 * @param {number} y - Top edge of the box in screen coordinates.
 * @param {number} width - Width of the box in pixels.
 * @param {number} height - Height of the box in pixels.
 */
class Box {
    constructor(x, y, width, height) {
        this.x = x;
        this.y = y;
        this.width = width;
        this.height = height;
    }

    union(otherBox) {
        return new Box(
            Math.min(this.x, otherBox.x),
            Math.min(this.y, otherBox.y),
            Math.max(this.x + this.width, otherBox.x + otherBox.width) - this.x,
            Math.max(this.y + this.height, otherBox.y + otherBox.height) - this.y
        );
    }
}

/**
 * The logical monitor data as reported by the Mutter DisplayConfig D-Bus proxy.
 *
 * @param {number} x - Horizontal position of the monitor in the screen layout.
 * @param {number} y - Vertical position of the monitor in the screen layout.
 * @param {number} scale - Fractional scaling factor applied to the monitor.
 * @param {number} transform - Rotation and flip state (0–3 normal, 4–7 flipped variants).
 * @param {boolean} primary - Whether this is the primary monitor.
 * @param {string[]} connectors - Connector names of physical monitors assigned to this logical monitor.
 */
class LogicalMonitor {
    constructor(x, y, scale, transform, primary, connectors) {
        this.x = x;
        this.y = y;
        this.scale = scale;
        this.transform = transform;
        this.primary = primary;
        this.connectors = connectors;
    }

    // eslint-disable-next-line @stylistic/array-element-newline
    static fromGetState([x, y, scale, transform, primary, monitorsInUse]) {
        const connectors = monitorsInUse.map(([connector]) => connector);
        return new LogicalMonitor(x, y, scale, transform, primary, connectors);
    }

    rotate(amount) {
        const isFlipped = this.transform > 3;
        // Strip the flip bit, apply rotation, then restore the flip bit
        this.transform = ((this.transform + amount) % 4) + (isFlipped ? 4 : 0);
    }

    getConfig(availableMonitors) {
        const sparseMonitorList = this.connectors.map((connector) => {
            const physicalMonitor =
                availableMonitors.find((monitor) => monitor[0][0] === connector);
            if (!physicalMonitor)
                return null;
            const currentMode = physicalMonitor[1].find((mode) => mode[6]['is-current']);
            if (!currentMode)
                return null;
            return [connector, currentMode[0], {}];
        });
        const monitorList = sparseMonitorList.filter((monitor) => monitor !== null);
        // eslint-disable-next-line @stylistic/array-element-newline
        const config = [this.x, this.y, this.scale, this.transform, this.primary, monitorList];
        return config;
    }
}
//#endregion

/**
 * The **Display Rotate** GNOME Shell extension.
 */
export default class DisplayRotateExtension extends Extension {
    #settings;
    #buttons = [];

    #mutterProxy = null;
    #signalHandle = null;
    #fetchToken = 0;
    #configSerial = 0;
    #logicalMonitors = [];
    #physicalMonitors = [];

    // DO NOT create objects, connect signals or add main loop sources here
    // constructor(metadata) {
    //     super(metadata);
    // }

    //#region Enable
    /**
     * Enables the extension.
     */
    async enable() {
        this.#settings = this.getSettings();

        // Create proxy
        this.#mutterProxy = await this.#createAsyncProxy(DISPLAY_INTERFACE_INFO);

        // Fetch initial monitor data
        this.#fetchMonitorState();

        // Fetch monitor data whenever it changes
        this.#signalHandle = this.#mutterProxy.connectSignal(
            'MonitorsChanged',
            this.#fetchMonitorState.bind(this)
        );

        // Connect keyboard shortcuts
        Main.wm.addKeybinding(
            'counter-clockwise-keybinding',
            this.#settings,
            Meta.KeyBindingFlags.NONE,
            Shell.ActionMode.ALL,
            () => {
                this.#rotateAllMonitors(ROTATION_DIRECTION.COUNTER_CLOCKWISE);
                this.#applyCurrentMonitorConfig();
            }
        );
        Main.wm.addKeybinding(
            'clockwise-keybinding',
            this.#settings,
            Meta.KeyBindingFlags.NONE,
            Shell.ActionMode.ALL,
            () => {
                this.#rotateAllMonitors(ROTATION_DIRECTION.CLOCKWISE);
                this.#applyCurrentMonitorConfig();
            }
        );

        // Add panel buttons
        this.#buttons = this.#buildButtons();

        // Connect panel button settings
        [
            'cw-button-enabled',
            'cw-button-position',
            'cw-button-index',
            'ccw-button-enabled',
            'ccw-button-position',
            'ccw-button-index',
        ].forEach((key) =>
            this.#settings.connectObject(
                `changed::${key}`,
                () => {
                    this.#buttons.forEach((button) => button?.destroy());
                    this.#buttons = this.#buildButtons();
                },
                this
            )
        );
    }
    //#endregion

    //#region Disable
    /**
     * Disables the extension.
     */
    disable() {
        // Bump the token so that a reply from the proxy that arrives after disable() is ignored
        this.#fetchToken++;

        // Disconnect keyboard shortcuts
        Main.wm.removeKeybinding('clockwise-keybinding');
        Main.wm.removeKeybinding('counter-clockwise-keybinding');

        // Disconnect panel button settings
        this.#settings.disconnectObject(this);
        this.#settings = null;

        // Destroy panel buttons
        this.#buttons.forEach((button) => button?.destroy());
        this.#buttons = [];

        // Disconnect fetch signal
        if (this.#signalHandle) {
            this.#mutterProxy.disconnectSignal(this.#signalHandle);
            this.#signalHandle = null;
        }

        // Drop references
        this.#logicalMonitors = [];
        this.#physicalMonitors = [];
        this.#mutterProxy = null;
    }
    //#endregion

    //#region Buttons method
    #buildButtons() {
        let buttonCW = null;
        let buttonCCW = null;

        if (this.#settings.get_boolean('cw-button-enabled')) {
            buttonCW = new PanelMenu.Button(0, _('Rotate Clockwise'), true);
            buttonCW.style_class = 'panel-button';
            buttonCW.add_child(new St.Icon({
                icon_name: 'object-rotate-right-symbolic',
                style_class: 'system-status-icon',
            }));

            buttonCW.connectObject(
                'button-press-event',
                (actor, event) => {
                    if (event.get_button() !== Clutter.BUTTON_PRIMARY)
                        return Clutter.EVENT_PROPAGATE;

                    return this.#onButtonActivated(ROTATION_DIRECTION.CLOCKWISE);
                },
                'touch-event',
                (actor, event) => {
                    if (event.type() !== Clutter.EventType.TOUCH_END)
                        return Clutter.EVENT_PROPAGATE;

                    return this.#onButtonActivated(ROTATION_DIRECTION.CLOCKWISE);
                },
                this);

            Main.panel.addToStatusArea(
                `${this.metadata['gettext-domain']}-cw`,
                buttonCW,
                this.#settings.get_int('cw-button-index'),
                this.#settings.get_string('cw-button-position')
            );
        }

        if (this.#settings.get_boolean('ccw-button-enabled')) {
            buttonCCW = new PanelMenu.Button(0, _('Rotate Counter-Clockwise'), true);
            buttonCCW.style_class = 'panel-button';
            buttonCCW.add_child(new St.Icon({
                icon_name: 'object-rotate-left-symbolic',
                style_class: 'system-status-icon',
            }));

            buttonCCW.connectObject(
                'button-press-event',
                (actor, event) => {
                    if (event.get_button() !== Clutter.BUTTON_PRIMARY)
                        return Clutter.EVENT_PROPAGATE;

                    return this.#onButtonActivated(ROTATION_DIRECTION.COUNTER_CLOCKWISE);
                },
                'touch-event',
                (actor, event) => {
                    if (event.type() !== Clutter.EventType.TOUCH_END)
                        return Clutter.EVENT_PROPAGATE;

                    return this.#onButtonActivated(ROTATION_DIRECTION.COUNTER_CLOCKWISE);
                },
                this);

            Main.panel.addToStatusArea(
                `${this.metadata['gettext-domain']}-ccw`,
                buttonCCW,
                this.#settings.get_int('ccw-button-index'),
                this.#settings.get_string('ccw-button-position')
            );
        }

        return [buttonCW, buttonCCW];
    }

    #onButtonActivated(direction) {
        this.#rotateAllMonitors(direction);
        this.#applyCurrentMonitorConfig();
        return Clutter.EVENT_STOP;
    }
    //#endregion

    //#region Initialization methods
    #createAsyncProxy(xml) {
        const proxyWrapper = Gio.DBusProxy.makeProxyWrapper(xml);
        return new Promise((resolve, reject) => {
            proxyWrapper(
                Gio.DBus.session,
                'org.gnome.Mutter.DisplayConfig',
                '/org/gnome/Mutter/DisplayConfig',
                (proxy, error) => {
                    if (error)
                        reject(error);
                    else
                        resolve(proxy);
                }, null, Gio.DBusProxyFlags.NONE);
        });
    }

    #fetchMonitorState() {
        const token = ++this.#fetchToken;

        // Update monitors info
        this.#mutterProxy.GetCurrentStateRemote((result) => {
            if (token !== this.#fetchToken)
                return; // If there is a newer fetch, ignore this one

            const [serial, physicalMonitors, logicalMonitors] = result;
            this.#configSerial = serial; // "serial" type="u"
            this.#physicalMonitors = physicalMonitors; // "monitors" type="a((ssss)a(siiddada{sv})a{sv})"
            this.#logicalMonitors = logicalMonitors.map( // "logical_monitors" type="a(iiduba(ssss)a{sv})"
                (monitor) => LogicalMonitor.fromGetState(monitor)
            );
        });
    }
    //#endregion

    //#region Rotation methods
    #getScreenSizeByConnector(connector) {
        const physicalMonitor = this.#physicalMonitors.find(([info]) => info[0] === connector);
        if (!physicalMonitor) {
            return {
                width: 0,
                height: 0,
            };
        }
        const activeMode = physicalMonitor[1].find((mode) => mode[6]['is-current']);
        if (!activeMode) {
            return {
                width: 0,
                height: 0,
            };
        }
        const [info_, width, height] = activeMode;
        return {
            width,
            height,
        };
    }

    #computeLayoutBounds() {
        const boxes = this.#logicalMonitors.map((logical) => {
            const sizes =
                logical.connectors.map((connector) => this.#getScreenSizeByConnector(connector));
            if (sizes
                .some((size) => size.width !== sizes[0].width || size.height !== sizes[0].height)
            ) {
                console.warn(
                    'Display Rotate: Not all physical displays in this logical monitor share the ' +
                    'same resolution. cannot rotate.'
                );
                return null;
            }
            const {width, height} = sizes[0];
            return new Box(logical.x, logical.y, width, height);
        })
        .filter((box) => box !== null);

        if (boxes.length === 0)
            return null;

        return boxes.reduce((previous, current) => previous.union(current));
    }

    #rotateAllMonitors(direction) {
        if (direction === ROTATION_DIRECTION.FULL) // Changes nothing
            return;

        const hitBox = this.#computeLayoutBounds();
        if (!hitBox)
            return;

        const xPivot = hitBox.x + (hitBox.width / 2);
        const yPivot = hitBox.y + (hitBox.height / 2);
        const offset = (hitBox.height - hitBox.width) / 2;

        for (const logical of this.#logicalMonitors) {
            // Calculate new X/Y coordinates
            const {width, height} = this.#getScreenSizeByConnector(logical.connectors[0]);
            if (direction === ROTATION_DIRECTION.COUNTER_CLOCKWISE) {
                const newX = xPivot + logical.y - yPivot;
                logical.y = yPivot + -(logical.x - xPivot) - width;
                logical.x = newX;
                logical.rotate(ROTATION_DIRECTION.COUNTER_CLOCKWISE);
            } else {
                const newY = yPivot + logical.x - xPivot;
                logical.x = xPivot + -(logical.y - yPivot) - height;
                logical.y = newY;
                logical.rotate(ROTATION_DIRECTION.CLOCKWISE);
            }
            logical.x += offset;
            logical.y -= offset;
        }

        // ... move all monitors so that they're at 0,0
        const newHitBox = this.#computeLayoutBounds();

        const xOffset = -newHitBox.x;
        const yOffset = -newHitBox.y;
        for (const logical of this.#logicalMonitors) {
            logical.x += xOffset;
            logical.y += yOffset;
        }

        if (direction === ROTATION_DIRECTION.HALF)
            this.#rotateAllMonitors(ROTATION_DIRECTION.CLOCKWISE); // Just rotate it again
    }

    #applyCurrentMonitorConfig() {
        let method;
        if (this.#settings.get_boolean('remember-orientation'))
            method = APPLY_METHOD.PERSISTENT;
        else
            method = APPLY_METHOD.TEMPORARY;

        const primaryCount = this.#logicalMonitors.filter((monitor) => monitor.primary).length;
        if (primaryCount !== 1) {
            console.warn(
                'Display Rotate: expected exactly one primary monitor among ' +
                `${this.#logicalMonitors.length} valid logical monitors, found ${primaryCount}. ` +
                'Skipping apply and refetching current state instead.'
            );

            this.#fetchMonitorState();
            return;
        }

        const logicalMonitors =
            this.#logicalMonitors.map((monitor) => monitor.getConfig(this.#physicalMonitors));

        this.#mutterProxy.ApplyMonitorsConfigRemote(
            this.#configSerial, // "serial" type="u"
            method, // "method" type="u"
            logicalMonitors, // "logical_monitors" type="a(iiduba(ssa{sv}))"
            {} // "properties" type="a{sv}"
        );
    }
    //#endregion
}
