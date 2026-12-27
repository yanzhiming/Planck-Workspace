// 图标归一化核心逻辑：枚举桌面入口、解析图标、测量内容占比、生成统一画布。
// 与 GNOME Shell 无关，可脱离扩展单独运行（gjs -m）。

import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import GdkPixbuf from 'gi://GdkPixbuf';

const ALPHA_MIN = 8;      // 判定为"有内容"的 alpha 阈值
const PROBE_MAX = 192;    // 测量边界前先缩放到的最大边长，避免全尺寸逐像素扫描
const SVG_RENDER = 768;   // SVG 光栅化尺寸，需大于最大输出尺寸以保留缩放余量
const OUT_SIZES = [32, 48, 64, 128, 256, 512];
const ICON_EXTS = ['.png', '.svg', '.xpm'];

// 系统应用：不处理
// 上游 Fedora 跳过名单仅作为基础；Debian 系统应用由发行版 VENDOR 与图标主题判定。
const SKIP_ID_PREFIXES = [
    'org.gnome.', 'org.freedesktop.', 'org.fedoraproject.', 'gnome-', 'fedora-',
];
const SKIP_IDS = new Set([
    'anaconda', 'liveinst', 'firefox', 'org.mozilla.firefox', 'rygel-preferences',
]);
const SYSTEM_THEMES = ['Adwaita', 'AdwaitaLegacy', 'default'];

export function stateDir() {
    return GLib.build_filenamev([GLib.get_user_data_dir(), 'icon-normalizer']);
}

export function userHicolorRoot() {
    return GLib.build_filenamev([GLib.get_user_data_dir(), 'icons', 'hicolor']);
}

function dataDirs() {
    const dirs = [GLib.get_user_data_dir()];
    const extra = GLib.getenv('XDG_DATA_DIRS') ?? '/usr/local/share:/usr/share';
    for (const dir of extra.split(':')) {
        if (dir && !dirs.includes(dir))
            dirs.push(dir);
    }
    return dirs;
}

// ---------------------------------------------------------------- 桌面入口

function readIconRef(file) {
    let contents;
    try {
        [, contents] = GLib.file_get_contents(file);
    } catch {
        return null;
    }

    const keyFile = new GLib.KeyFile();
    try {
        keyFile.load_from_bytes(GLib.Bytes.new(contents), GLib.KeyFileFlags.NONE);
    } catch {
        return null;
    }

    const group = 'Desktop Entry';
    for (const hiddenKey of ['Hidden', 'NoDisplay']) {
        try {
            if (keyFile.get_boolean(group, hiddenKey))
                return null;
        } catch {
            // 键不存在
        }
    }

    try {
        const icon = keyFile.get_string(group, 'Icon');
        return icon || null;
    } catch {
        return null;
    }
}

export function collectCandidates() {
    const seenIds = new Set();
    const seenIcons = new Set();
    const candidates = [];

    for (const dir of dataDirs()) {
        const appDir = GLib.build_filenamev([dir, 'applications']);
        let enumerator;
        try {
            enumerator = Gio.File.new_for_path(appDir).enumerate_children(
                'standard::name', Gio.FileQueryInfoFlags.NONE, null);
        } catch {
            continue;
        }

        while (true) {
            let info;
            try {
                info = enumerator.next_file(null);
            } catch {
                break;
            }
            if (!info)
                break;

            const fileName = info.get_name();
            if (!fileName.endsWith('.desktop'))
                continue;
            if (seenIds.has(fileName))
                continue;
            seenIds.add(fileName);

            const id = fileName.slice(0, -'.desktop'.length);
            if (SKIP_IDS.has(id) || SKIP_ID_PREFIXES.some(prefix => id.startsWith(prefix)))
                continue;

            const iconRef = readIconRef(GLib.build_filenamev([appDir, fileName]));
            if (!iconRef)
                continue;

            const iconPath = resolveIcon(iconRef);
            if (!iconPath)
                continue;

            // 多个桌面入口可能引用同一个图标文件，只处理一次
            if (seenIcons.has(iconPath))
                continue;
            seenIcons.add(iconPath);

            // 覆盖层文件名必须是图标主题里的名字，而不是桌面入口 ID
            const iconName = iconRef.startsWith('/')
                ? GLib.path_get_basename(iconPath).replace(/\.[^.]+$/, '')
                : iconRef.replace(/\.(png|svg|xpm)$/i, '');

            candidates.push({
                id, iconName, iconRef, iconPath,
                desktopPath: GLib.build_filenamev([appDir, fileName]),
            });
        }
    }

    return candidates;
}

// ---------------------------------------------------------------- 图标解析

function findInTheme(root, name) {
    for (const size of [512, 256, 128, 96, 64, 48, 32, 24, 16]) {
        for (const context of ['apps', 'pixmaps']) {
            for (const ext of ICON_EXTS) {
                const path = GLib.build_filenamev([root, `${size}x${size}`, context, name + ext]);
                if (GLib.file_test(path, GLib.FileTest.IS_REGULAR))
                    return path;
            }
        }
    }
    for (const ext of ICON_EXTS) {
        const path = GLib.build_filenamev([root, 'scalable', 'apps', name + ext]);
        if (GLib.file_test(path, GLib.FileTest.IS_REGULAR))
            return path;
    }
    return null;
}

export function resolveIcon(iconRef) {
    if (iconRef.startsWith('/'))
        return GLib.file_test(iconRef, GLib.FileTest.IS_REGULAR) ? iconRef : null;

    const name = iconRef.replace(/\.(png|svg|xpm)$/i, '');

    // 用户覆盖层优先，保证已归一化的图标不会被再次处理
    const userIcon = findInTheme(userHicolorRoot(), name);
    if (userIcon)
        return userIcon;

    for (const dir of dataDirs()) {
        const themed = findInTheme(GLib.build_filenamev([dir, 'icons', 'hicolor']), name);
        if (themed)
            return themed;
        for (const ext of ICON_EXTS) {
            const legacy = GLib.build_filenamev([dir, 'pixmaps', name + ext]);
            if (GLib.file_test(legacy, GLib.FileTest.IS_REGULAR))
                return legacy;
        }
    }
    return null;
}

function isSystemThemeIcon(name) {
    for (const theme of SYSTEM_THEMES) {
        const root = GLib.build_filenamev(['/usr/share/icons', theme]);
        if (findInTheme(root, name))
            return true;
    }
    return false;
}

// Debian 系统应用图标：发行版 vendored 图标、系统 hicolor 图标与系统主题图标都不处理。
// 同时避免改动用户已存在的 ~/.local/share/icons/hicolor 图标（可能是用户手工定制）。
export function isSystemCandidate(candidate) {
    if (candidate.iconRef.startsWith('/'))
        return false;
    const name = candidate.iconRef.replace(/\.(png|svg|xpm)$/i, '');
    if (isSystemThemeIcon(name))
        return true;
    for (const dir of dataDirs().slice(1)) {
        if (findInTheme(GLib.build_filenamev([dir, 'icons', 'hicolor']), name))
            return true;
        for (const ext of ICON_EXTS) {
            if (GLib.file_test(GLib.build_filenamev([dir, 'pixmaps', name + ext]), GLib.FileTest.IS_REGULAR))
                return true;
        }
    }
    const desktop = new GLib.KeyFile();
    try {
        desktop.load_from_file(candidate.desktopPath, GLib.KeyFileFlags.NONE);
    } catch {
        return false;
    }
    try {
        if (desktop.get_string('Desktop Entry', 'X-Debian-Package'))
            return true;
    } catch {
        // 非 Debian 打包的桌面入口
    }
    return false;
}

// 用户已有的同名覆盖图标视为用户资产，绝不改写
export function isUserOwnedOverlay(candidate) {
    return !!findInTheme(userHicolorRoot(), candidate.iconName);
}

// ---------------------------------------------------------------- 像素处理

export function loadPixbuf(path) {
    try {
        // SVG 交给 gdk-pixbuf 自带的矢量加载器，按目标尺寸光栅化
        const pixbuf = path.toLowerCase().endsWith('.svg')
            ? GdkPixbuf.Pixbuf.new_from_file_at_scale(path, SVG_RENDER, SVG_RENDER, true)
            : GdkPixbuf.Pixbuf.new_from_file(path);
        return pixbuf.get_has_alpha() ? pixbuf : pixbuf.add_alpha(false, 0, 0, 0);
    } catch {
        return null;
    }
}

function contentBox(pixbuf) {
    const width = pixbuf.get_width();
    const height = pixbuf.get_height();
    const pixels = pixbuf.get_pixels();
    const channels = pixbuf.get_n_channels();
    const rowStride = pixbuf.get_rowstride();

    let minX = width, minY = height, maxX = -1, maxY = -1;
    for (let y = 0; y < height; y++) {
        const row = y * rowStride;
        for (let x = 0; x < width; x++) {
            if (pixels[row + x * channels + 3] > ALPHA_MIN) {
                if (x < minX) minX = x;
                if (x > maxX) maxX = x;
                if (y < minY) minY = y;
                if (y > maxY) maxY = y;
            }
        }
    }
    if (maxX < 0)
        return null;
    return {x: minX, y: minY, w: maxX - minX + 1, h: maxY - minY + 1};
}

// 在缩小的探针图上找边界，再换算回原图坐标（快 10 倍以上）
function probeContentBox(pixbuf, pad) {
    const width = pixbuf.get_width();
    const height = pixbuf.get_height();
    const factor = Math.min(1, PROBE_MAX / Math.max(width, height));

    let probe = pixbuf;
    if (factor < 1) {
        probe = pixbuf.scale_simple(
            Math.max(1, Math.round(width * factor)),
            Math.max(1, Math.round(height * factor)),
            GdkPixbuf.InterpType.BILINEAR);
    }

    const box = contentBox(probe);
    if (!box)
        return null;

    const scaleX = width / probe.get_width();
    const scaleY = height / probe.get_height();
    const x = Math.max(0, Math.floor(box.x * scaleX) - pad);
    const y = Math.max(0, Math.floor(box.y * scaleY) - pad);
    const w = Math.min(width - x, Math.ceil(box.w * scaleX) + pad * 2);
    const h = Math.min(height - y, Math.ceil(box.h * scaleY) + pad * 2);
    return {x, y, w, h};
}

export function measureRatio(pixbuf) {
    const box = probeContentBox(pixbuf, 0);
    if (!box)
        return 1.0;
    return Math.max(box.w / pixbuf.get_width(), box.h / pixbuf.get_height());
}

function renderAt(source, box, size, ratio) {
    const content = source.new_subpixbuf(box.x, box.y, box.w, box.h);
    const limit = size * ratio;
    const scale = Math.min(limit / box.w, limit / box.h);
    const width = Math.max(1, Math.round(box.w * scale));
    const height = Math.max(1, Math.round(box.h * scale));

    const scaled = content.scale_simple(width, height, GdkPixbuf.InterpType.BILINEAR);
    const canvas = GdkPixbuf.Pixbuf.new(GdkPixbuf.Colorspace.RGB, true, 8, size, size);
    canvas.fill(0x00000000);
    scaled.copy_area(0, 0, width, height, canvas,
        Math.round((size - width) / 2), Math.round((size - height) / 2));
    return canvas;
}

function backupPath(source) {
    return GLib.build_filenamev([stateDir(), 'backup', source.replace(/^\/+/, '')]);
}

function writeOverlay(source, box, name, ratio) {
    const longestSide = Math.max(source.get_width(), source.get_height());
    const sizes = OUT_SIZES.filter(size => size <= longestSide);
    if (!sizes.length)
        sizes.push(Math.min(256, longestSide));

    const written = [];
    for (const size of sizes) {
        const dir = GLib.build_filenamev([userHicolorRoot(), `${size}x${size}`, 'apps']);
        GLib.mkdir_with_parents(dir, 0o755);
        const output = GLib.build_filenamev([dir, `${name}.png`]);
        renderAt(source, box, size, ratio).savev(output, 'png', [], []);
        written.push(output);
    }
    return written;
}

// 图标主题优先读 icon-theme.cache：缓存过期会让新写入的图标查不到。
// 删除后主题退回目录扫描，下一次写入即可生效。
export function refreshIconCache() {
    const cache = GLib.build_filenamev([userHicolorRoot(), 'icon-theme.cache']);
    if (!GLib.file_test(cache, GLib.FileTest.EXISTS))
        return false;
    try {
        Gio.File.new_for_path(cache).delete(null);
        return true;
    } catch {
        return false;
    }
}

function writeInPlace(source, box, iconPath, ratio) {
    const target = Math.max(source.get_width(), source.get_height());
    const backup = backupPath(iconPath);
    if (!GLib.file_test(backup, GLib.FileTest.EXISTS)) {
        GLib.mkdir_with_parents(GLib.path_get_dirname(backup), 0o755);
        source.savev(backup, 'png', [], []);
    }
    renderAt(source, box, target, ratio).savev(iconPath, 'png', [], []);
    return {files: [iconPath], backup: {original: iconPath, file: backup}};
}

function isWritableByUser(path) {
    // 覆盖层里的文件是我们自己的产物，不能当作"就地修改"的对象
    if (path.startsWith(`${userHicolorRoot()}/`))
        return false;
    if (path.startsWith(`${stateDir()}/`))
        return false;
    const home = GLib.get_home_dir();
    if (!path.startsWith(`${home}/`))
        return false;
    try {
        const info = Gio.File.new_for_path(path).query_info(
            'access::can-write', Gio.FileQueryInfoFlags.NONE, null);
        return info.get_attribute_boolean('access::can-write');
    } catch {
        return false;
    }
}

// 图标用绝对路径引用且不可写时，写一个用户级桌面入口把 Icon 指回图标名，
// 这样用户 hicolor 覆盖层才生效。已有的用户入口一律不动。
function redirectDesktopIcon(candidate, iconName) {
    const userApps = GLib.build_filenamev([GLib.get_user_data_dir(), 'applications']);
    const fileName = candidate.id.endsWith('.desktop') ? candidate.id : `${candidate.id}.desktop`;
    const target = GLib.build_filenamev([userApps, fileName]);
    if (GLib.file_test(target, GLib.FileTest.EXISTS))
        return null;

    let contents;
    try {
        [, contents] = GLib.file_get_contents(candidate.desktopPath);
    } catch {
        return null;
    }

    const text = new TextDecoder().decode(contents);
    if (!/^Icon=.*$/m.test(text))
        return null;

    GLib.mkdir_with_parents(userApps, 0o755);
    GLib.file_set_contents(target, text.replace(/^Icon=.*$/m, `Icon=${iconName}`));
    return target;
}

// ---------------------------------------------------------------- 主流程

export function processCandidate(candidate, targetRatio, tolerance) {
    const source = loadPixbuf(candidate.iconPath);
    if (!source)
        return {status: 'unsupported'};

    // 用户手工放置的同名图标是定制资产；首次归一化生成的文件才会被再次处理
    if (isUserOwnedOverlay(candidate))
        return {status: 'user-owned'};

    const box = probeContentBox(source, 2);
    if (!box)
        return {status: 'empty'};

    const current = measureRatio(source);
    if (Math.abs(current - targetRatio) <= tolerance)
        return {status: 'ok', ratio: current};

    let files;
    let backup = null;
    const usesAbsolutePath = candidate.iconRef.startsWith('/');
    // 覆盖层文件名带上桌面入口 ID，降低与用户手工图标撞名的概率
    const name = `${candidate.iconName}--${candidate.id}`.replace(/[^\w.-]/g, '_');

    if (usesAbsolutePath && isWritableByUser(candidate.iconPath)) {
        const outcome = writeInPlace(source, box, candidate.iconPath, targetRatio);
        files = outcome.files;
        backup = outcome.backup;
    } else {
        files = writeOverlay(source, box, name, targetRatio);
        // 绝对路径引用且系统目录不可写：补一个用户级桌面入口，让覆盖层生效
        if (usesAbsolutePath) {
            const desktop = redirectDesktopIcon(candidate, name);
            if (desktop)
                files.push(desktop);
        }
    }

    return {status: 'normalized', ratio: current, files, backup};
}

export function scan({targetRatio, tolerance, skipIds = [], limit = 0}) {
    const candidates = collectCandidates()
        .filter(candidate => !skipIds.includes(candidate.id))
        .filter(candidate => !isSystemCandidate(candidate));

    const result = {checked: 0, normalized: [], skipped: 0, unsupported: 0, files: [], backups: []};
    for (const candidate of candidates) {
        if (limit && result.checked >= limit)
            break;
        result.checked++;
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
    }

    if (result.files.length) {
        const dropped = refreshIconCache();
        if (dropped)
            result.cacheCleared = true;
    }
    return result;
}

// ---------------------------------------------------------------- 清单/状态

export function loadManifest() {
    try {
        const [, bytes] = GLib.file_get_contents(GLib.build_filenamev([stateDir(), 'manifest.json']));
        return JSON.parse(new TextDecoder().decode(bytes));
    } catch {
        return {generated: [], backups: []};
    }
}

export function saveManifest(manifest) {
    GLib.mkdir_with_parents(stateDir(), 0o755);
    GLib.file_set_contents(
        GLib.build_filenamev([stateDir(), 'manifest.json']),
        JSON.stringify(manifest, null, 2));
}

export function saveStatus(result) {
    GLib.mkdir_with_parents(stateDir(), 0o755);
    GLib.file_set_contents(
        GLib.build_filenamev([stateDir(), 'status.json']),
        JSON.stringify({time: Math.floor(Date.now() / 1000), ...result}, null, 2));
}

export function loadStatus() {
    try {
        const [, bytes] = GLib.file_get_contents(GLib.build_filenamev([stateDir(), 'status.json']));
        return JSON.parse(new TextDecoder().decode(bytes));
    } catch {
        return null;
    }
}

export function restore() {
    const manifest = loadManifest();
    const removed = [];

    // 只恢复 manifest 记录的生成文件与备份，不触碰用户原有图标与自定义入口
    for (const file of manifest.generated ?? []) {
        try {
            Gio.File.new_for_path(file).delete(null);
            removed.push(file);
        } catch {
            // 文件已不存在
        }
    }
    for (const entry of manifest.backups ?? []) {
        try {
            const [, bytes] = GLib.file_get_contents(entry.file);
            GLib.file_set_contents(entry.original, bytes);
            Gio.File.new_for_path(entry.file).delete(null);
            removed.push(entry.original);
        } catch {
            // 备份缺失，跳过
        }
    }

    saveManifest({generated: [], backups: []});

    // 清理空目录
    for (const size of OUT_SIZES) {
        try {
            Gio.File.new_for_path(
                GLib.build_filenamev([userHicolorRoot(), `${size}x${size}`, 'apps'])).delete(null);
        } catch {
            // 非空或不存在
        }
    }

    return {restored: removed.length};
}
