# Cream & Chocolate · Planck GNOME 48 移植

本目录保存 Cream & Chocolate 主题在 Debian trixie / GNOME Shell 48 (ARM64) 的
构建期资产，来源固定为上游 commit，并按 MITNC-1.0 许可独立保留（不套用 Planck
本体的 GPL-2.0-only）。

## 上游固定版本

| 项目 | Commit | 上游地址 | 许可 |
| --- | --- | --- | --- |
| 主题 | `bd91d6fa087bceeed75bcc007f7a74af92c2a489` | https://cnb.cool/yanzhiming/gnome-themes/creamchocolate | MITNC-1.0 |
| Grid 扩展 | `3fb02a00a33cb775beed1f4a02b6ca134c868ba7` | https://cnb.cool/yanzhiming/gnome-extensions/creamchocolate-grid | MITNC-1.0 |
| Icon Normalizer | `b2ad6afdaa8fc136316bdd793260b832a4e72b86` | https://cnb.cool/yanzhiming/gnome-extensions/icon-normalizer | MITNC-1.0 |

上游 CSS 产物由上游 `build.sh`（Node.js + sass 1.97.3）生成，本仓库只收录生成
结果与 Planck 专属适配层，不在 rootfs 构建期执行 `npm`/网络下载。

## Planck 专属适配（与上游 GNOME 51 兼容并存）

- `themes/Cream-Chocolate/gnome-shell/gnome-shell.css`：将日历事件点资源改为
  GNOME 48 gresource 中确实存在的 `calendar-today.svg`（48 与 51 都存在）。
- `gnome48-compat.css`：额外的 GNOME 48 兼容覆盖，由 `install-overlay.sh`
  追加到两套主题样式末尾，保持浅/深一致，不改动 `Cream-Chocolate-Dark`。
- `session/cream-chocolate.service`：ExecStart 指向系统路径
  `/usr/local/share/cream-chocolate/theme-mode.mjs`，避免 `%E` 依赖家目录展开；
  主题存在时才运行。该服务只跟随系统 `color-scheme`，用户手动切换主题后
  不会被强制改回（仅当当前值仍属于 Cream/Chocolate 两套时才自动同步）。
  只安装 systemd user unit，不做系统级自动启用。
- `session/cream-chocolate-gdm.conf` / `gdm-color-scheme.*`：GDM 固定深色资源
  覆盖，高对比度模式保持发行版样式与原生安全回退路径。
- `planck-wallpapers.xml` / `wallpapers/`：两组原版壁纸，浅色与深色分别对应
  `picture-uri` 与 `picture-uri-dark`，默认柔和系列；HUAWEI 壁纸全部保留。
- `flatpak/cream-chocolate.override`：最小只读权限（`xdg-config/gtk-4.0:ro`、
  `xdg-data/themes:ro`、`/usr/share/themes:ro`），不放行 HOME。

## 扩展适配

- `assets/gnome-shell-extensions/cream-chocolate@yanzhiming.com/`
  - `metadata.json` UUID 改为 `cream-chocolate@yanzhiming.com`，`shell-version`
    声明 48–51，目录名与 UUID 一致。
  - 同时探测 GNOME 48 (`user-theme@gnome-shell-extensions.gnome.org`) 与 GNOME 51
    (`user-theme@gnome-shell-extensions.gcampax.github.com`) 的 User Themes
    schema/UUID，并在扩展启用时序竞争时延迟订阅。
  - 格线绘制对 GNOME 48 `AppGridLayout` 的私有方法做特性探测与安全回退，
    只在 Cream/Chocolate 主题启用时绘制，禁用时清理全部绘制层与图标阴影。

- `assets/gnome-shell-extensions/icon-normalizer@yanzhiming.com/`
  - 默认第三方图标内容占比 88%，保留自动扫描、手动扫描、占比调整与恢复。
  - `isSystemCandidate()` 增加 Debian `X-Debian-Package` 判定及系统
    hicolor/pixmaps 图标保护，不只依赖上游 Fedora 跳过名单。
  - `isUserOwnedOverlay()` 保护用户已有的 `~/.local/share/icons/hicolor` 图标；
    生成文件带桌面 ID 后缀，降低撞名概率。
  - GSettings schema 与 `po/zh_CN.po` 由构建期编译到扩展目录；所有生成的图标、
    备份、manifest 与缓存留在用户目录，不修改 `/usr/share` 图标文件。

## 回滚

1. GNOME 优化 → 外观：Shell / 旧版应用程序改回 `Adwaita`，或执行
   `gsettings set org.gnome.desktop.interface gtk-theme Adwaita`。
2. `gnome-extensions disable cream-chocolate@yanzhiming.com icon-normalizer@yanzhiming.com`
   （User Themes 可按需保留或停用）。
3. Icon Normalizer 设置面板点击“恢复原始图标”，或
   `gsettings set org.gnome.shell.extensions.icon-normalizer trigger-restore N`。
4. 删除 `~/.config/gtk-4.0/gtk.css` 中的 adaptive.css `@import` 行；如需彻底
   移除系统资产，删除 `/usr/share/themes/Cream-Chocolate*`、
   `/usr/share/gnome-shell/extensions/cream-chocolate@yanzhiming.com`、
   `/usr/share/gnome-shell/extensions/icon-normalizer@yanzhiming.com`、
   `/usr/share/backgrounds/cream-chocolate/` 及
   `/usr/lib/systemd/user/cream-chocolate.service` 与
   `/usr/lib/systemd/user/planck-cream-chocolate-session.service` 后注销重登。
