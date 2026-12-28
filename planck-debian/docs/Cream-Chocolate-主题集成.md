# Cream & Chocolate 主题与扩展集成（Planck GNOME 48）

本集成面向 Debian trixie ARM64 / GNOME Shell 48.x，将上游 GNOME 51 的
Cream & Chocolate 主题及两枚配套扩展移植到 Planck 镜像。用户首次进入桌面即可
获得浅/深色主题、匹配壁纸、应用抽屉格线与图标归一化，且可随时自行停用或
恢复 Adwaita。

## 源码来源与许可

固定上游 commit（详见 `assets/cream-chocolate/README.md`）：

- 主题 `bd91d6fa087bceeed75bcc007f7a74af92c2a489`
- Grid 扩展 `3fb02a00a33cb775beed1f4a02b6ca134c868ba7`
- Icon Normalizer `b2ad6afdaa8fc136316bdd793260b832a4e72b86`

三者均保留各自 `MITNC-1.0` 许可文件；Planck 集成脚本仍为 `GPL-2.0-only`。

## 构建步骤

构建流程复用现有入口，无需手动安装主题：

```bash
# 本地（x86 交叉 + QEMU）
sudo make -C planck-debian rootfs

# CNB 云端 arm64 原生节点：推送 tag 触发 .cnb.yml 的 scripts/ci/build-full.sh
```

构建期由 `install-overlay.sh` 调用 `scripts/install-cream-chocolate.sh`，只做
系统级资源安装：

- `/usr/share/themes/Cream-Chocolate{,-Dark}`：Shell、GTK 3、GTK 4、libadwaita
  样式，追加 `gnome48-compat.css`；
- `/usr/share/gnome-shell/extensions/cream-chocolate@yanzhiming.com`、
  `/usr/share/gnome-shell/extensions/icon-normalizer@yanzhiming.com`：UUID 与
  目录名一致，schema 由 `install-overlay.sh` 编译，`zh_CN` 翻译由构建期
  `msgfmt` 编译；
- `/usr/share/backgrounds/cream-chocolate/` 与
  `/usr/share/gnome-background-properties/cream-chocolate.xml`：两组原版壁纸，
  默认柔和系列；HUAWEI 壁纸保留为可选项；
- `/usr/local/share/cream-chocolate/gdm/`、
  `/etc/systemd/user/org.gnome.Shell@gdm.service.d/cream-chocolate.conf` 与
  `/usr/share/gdm/.../cream-chocolate-color-scheme.desktop`：仅当 rootfs 内
  `gresource` 成功提取 GNOME 48 自带浅/深基础样式时才生成深色覆盖并启用
  `G_RESOURCE_OVERLAYS`；任一资源缺失即完全不安装，保证原生 GDM 回退；
- `/usr/local/share/flatpak/overrides/cream-chocolate`：只读放行
  `xdg-config/gtk-4.0`、`xdg-data/themes`、`/usr/share/themes`；
- `/usr/lib/systemd/user/cream-chocolate.service`：只跟随系统 `color-scheme`；
- `/usr/lib/systemd/user/planck-cream-chocolate-session.service`：登录后写用户级
  `gtk-4.0/gtk.css` 导入、首次启用、Flatpak 授权。
- 两个服务都只安装 unit 文件，不创建 `/etc/systemd/user/*.wants/` 系统级启用
  链接，也不调用 `systemctl --user` / `loginctl enable-linger`；由用户在会话内
  按需 `systemctl --user enable --now ...`。

不直接在 rootfs 阶段运行上游 `install.sh`，也不依赖正在运行的 GNOME、D-Bus 或
`systemctl --user`。

## GNOME 48 兼容性说明

这是真正的 48 适配，不只是改 metadata：

1. **Shell CSS**：48 的 `gnome-shell-theme.gresource` 以 `calendar-today.svg`
   提供日历事件点；浅色主题原引用 51 的 `calendar-today-light.svg`，已替换为
   48/51 均存在的资源；额外兼容覆盖由 `gnome48-compat.css` 追加。
2. **User Themes UUID**：48 的 Debian `gnome-shell-extensions` 使用
   `user-theme@gnome-shell-extensions.gnome.org`，而 51 为
   `user-theme@gnome-shell-extensions.gcampax.github.com`。dconf 同时声明两者，
   Grid 扩展同时探测两套 UUID 与已编译 schema，并监听扩展启用时序。
3. **应用抽屉/文件夹 API**：Grid 扩展对 GNOME 48 `AppGridLayout` 的
   `_getChildrenMaxSize()`、`_calculateSpacing()` 与 `getItemsAtPage()` 做特性
   探测与安全回退；绘制坐标按当前 stage allocation 实时计算，兼容触摸/鼠标、
   横竖屏切换与不同缩放；禁用时销毁绘制层并恢复图标阴影前值。
4. **Debian 系统图标保护**：Icon Normalizer 除上游 Fedora 名单外，检查
   `X-Debian-Package` 与系统 hicolor/pixmaps 图标，并跳过用户已有的
   `~/.local/share/icons/hicolor` 图标；生成文件带桌面 ID 后缀，缓存与备份都在
   用户目录。
5. **高对比度与安全回退**：GDM 只覆盖普通浅/深色资源，不影响
   `gnome-shell-high-contrast.css`；`gresource` 或所需样式资源不可用时，不安装
   任何 `G_RESOURCE_OVERLAYS`、autostart 与颜色方案脚本，保留发行版原生登录界面。

## 离线校验（云端可执行）

```bash
bash planck-debian/scripts/check-cream-chocolate.sh
bash -n planck-debian/scripts/install-cream-chocolate.sh
```

覆盖资产清单、metadata UUID 与 `shell-version`、CSS 资源引用、JS 语法、
dconf 默认值、GDM/Flatpak 权限边界；在装有 `glib-compile-schemas`/`msgfmt`
的节点上还执行 schema 严格编译与中文 `.po` 编译（云端当前 NPC 容器缺这两项
工具，对应编译在 rootfs 构建期的 arm64 节点完成）。

此外可在模拟 rootfs 上离线执行安装脚本，验证系统级资源布局与锁屏/GDM 覆盖生成：
`gresource` 缺失或提取失败时只打印 warn，不安装 GDM 覆盖相关文件，也不创建
systemd user 的自动启用链接。

```bash
ROOTFS_DIR=/tmp/planck-sim CHROOT_QEMU_CMD=""   bash -c 'source planck-debian/scripts/common.sh; bash planck-debian/scripts/install-cream-chocolate.sh /tmp/planck-sim'
```

## 验收状态（云端 vs 待实机）

云端可验证：脚本语法、资产与 metadata 完整性、JS 语法、schema/翻译编译、
dconf 默认值、构建期资源安装逻辑；CNB tag 流水线的 rootfs 构建需在云端
arm64 节点实际跑通。

**待 MateBook E 2019 实机测试（云端无法代替）**：

- 首次进入桌面自动启用主题与三枚扩展（含 User Themes），浅/深色切换下 GTK
  3/4、libadwaita 与壁纸显示；
- 应用抽屉、应用文件夹、格线延伸/悬停高亮/图标阴影、Icon Normalizer 88%
  扫描与恢复；
- 触摸屏、鼠标、横竖屏切换、不同缩放、虚拟键盘、应用托盘不受影响；
- GDM 登录、锁屏、解锁、注销重登，以及高对比度模式与原生回退；
- ARM64 上图标扫描性能与 GNOME Shell 响应速度。

## 回滚方案

1. 外观恢复：`gsettings set org.gnome.desktop.interface gtk-theme Adwaita`，
   在 GNOME 优化中把 Shell 主题设为 `Adwaita`。
2. 停用扩展：
   `gnome-extensions disable cream-chocolate@yanzhiming.com icon-normalizer@yanzhiming.com`。
3. 恢复图标：Icon Normalizer 设置面板点击“恢复原始图标”。
4. 移除用户样式导入：删除 `~/.config/gtk-4.0/gtk.css` 中的 `adaptive.css` 行。
5. 系统级彻底移除：删除 `/usr/share/themes/Cream-Chocolate*`、
   `/usr/local/share/cream-chocolate/`、`/etc/systemd/user/org.gnome.Shell@gdm.service.d/cream-chocolate.conf`、
   `/usr/share/gdm/autostart/LoginWindow/cream-chocolate-color-scheme.desktop`、
   `/usr/share/gdm/greeter/autostart/cream-chocolate-color-scheme.desktop`、
   上述两枚系统扩展目录与壁纸文件，以及 `/usr/lib/systemd/user/` 下对应的两个
   user unit 后注销重登。

用户停用主题后，`cream-chocolate.service` 只在当前主题仍是
`Cream-Chocolate`/`Cream-Chocolate-Dark` 时同步，不会把用户强行改回。
