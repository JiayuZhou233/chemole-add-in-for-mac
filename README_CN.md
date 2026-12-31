[English](README.md) | 简体中文

<div align="center">

# ChemOLE Add-in for Mac

**面向 macOS 版 Microsoft Word、PowerPoint 和 Excel 的双引擎（ChemDraw + InDraw）原生化学结构 OLE 桥接插件。**

[下载最新版](https://github.com/JiayuZhou233/chemole-add-in-for-mac/releases/latest) · [反馈问题](https://github.com/JiayuZhou233/chemole-add-in-for-mac/issues/new) · [上游原项目](https://github.com/BoeingART/chemdraw-add-in-for-mac)

</div>

> **分支说明**：**ChemOLE Add-in for Mac**（`com.chemole_addin.mac`）基于 [BoeingART/chemdraw-add-in-for-mac](https://github.com/BoeingART/chemdraw-add-in-for-mac)（v2.1.1，Apache License 2.0）进行深度二次开发。在完整保留上游 ChemDraw 能力的基础上，拓展支持 **ChemDraw + InDraw 双引擎**、Windows ↔ macOS 跨平台双向原生 OLE 互通、旧版 Mac PDF 结构式双击兜底升级、访达 `.cdx` 文件直接粘贴为标准 OLE 以及 Windows 同款等比缩放回写。

---

## 相比上游原版（v2.1.1）的核心增强

### 1. ChemDraw + InDraw 双引擎与菜单栏快速切换
- **菜单栏一级快速切换**：在 macOS 顶部菜单栏图标中即可一键切换编辑策略，无需打开主窗口：
  - **ChemDraw（CDX → ChemDraw，INT → InDraw）**：标准 ChemDraw `.cdx` 结构式走 ChemDraw，InDraw `.int` 结构式自动路由到 InDraw。
  - **InDraw（始终用 InDraw）**：所有结构式（`.cdx` 与 `.int`）统一用 InDraw 打开编辑。
- **Mac InDraw 原生深度适配**：
  - 支持在 Mac InDraw 中 **⌘C** → 在 Word / PowerPoint / Excel 中 **⌘V** 直接插入可编辑原生 OLE。
  - 拦截 InDraw 的**红色关闭按钮**、**⌘W** 与 **⌘Q**，自动保存并同步写回 Office，彻底消除 InDraw 原生保存弹窗。
  - 直接从 InDraw 的 `openHistory.json` 提取紧致边界矢量 SVG，并自动规整 InDraw 导出的 `.cdx` 头部（修正 `04030201` 字节序与 22 字节标准偏移），确保与 ChemDraw 100% 互通。

### 2. 真正的 Windows ↔ macOS 跨平台原生 OLE 互通
- **原生 InDraw OLE（`MDLDraw.Document.1`）**：完整对齐 Windows 版 InDraw 的复合文档封装（CLSID `{6CBB9005-9230-4902-95BA-7DB073737339}`、分块 `Contents` 流、内嵌 300 DPI 位图 EMF 预览与精确 HIMETRIC 尺寸），Mac 生成的文件发到 Windows PowerPoint / Word 中正常显示且双击无缩放跳变。
- **ChemDraw OLE（`ChemDraw.Document.6.0`）自然尺寸对齐**：依据结构式真实化学边界（`kCDXProp_BoundingBox`）写入 `<p:oleObj imgW/imgH>` 与 `\x02OlePres000` 的 HIMETRIC 尺寸，彻底修复发到 Windows PowerPoint 编辑后结构式被异常缩小的问题。
- **ChemDraw 25 无窗口 SDK 渲染支持**：支持 ChemDraw 25.x 内置 Quick Look SDK 无窗口矢量渲染以及无窗口 `CDXML → CDX` 转换。

### 3. 旧版 Mac PDF 图片双击兜底提取与原位 OLE 升级
- 以前未装插件时在 Mac 上从 **ChemDraw**（`FlateDecode` `<CDXML>` 或二进制 `VjCD0100` CDX 元数据）或 **InDraw**（`<indraw-pdf-data>` / `<indraw:structureData>`）直接粘贴进 Word / PowerPoint 的静态 PDF 图片，现在**直接双击即可打开编辑**。
- 修改保存后自动**原位升级**为跨平台原生 OLE 对象（保留原位置、尺寸与旋转角度），升级后的文档发到 Windows 亦可原生双击编辑。
- 双击普通非化学图片（PNG 截图、照片等）自动无损透传回 Office 原生“图片格式”面板，不弹窗报错、不破坏剪贴板。

### 4. 访达 `.cdx` / `.cdxml` 文件直接复制粘贴为标准 ChemDraw OLE
- 在**访达（Finder）**中选中任意 `.cdx` 或 `.cdxml` 文件（例如 Mac InDraw 另存的 `.cdx` 文件）按 **⌘C**，切到 Word、PowerPoint 或 Excel 按 **⌘V**，即可直接嵌入为标准跨平台 **`ChemDraw.Document.6.0` OLE**（发到只装了 ChemDraw 的 Windows 电脑也能直接双击编辑）。
- 在访达或其他软件中正常复制粘贴文件完全不受影响。

### 5. 交互体验与视觉打磨
- **Windows 同款等比缩放回写**：增删基团、环或反应箭头时自动按化学自然尺寸伸缩外框，**保持键长与字号恒定**，不再将新结构压缩进旧框宽度。
- **“延迟打标”实现只看不改 0 条 Undo**：推迟文档 ID 与图形认领标记的写入直到真正保存修改，同时识别未修改的 InDraw 关闭操作，确保双击查看后直接关窗在 Office 中 **0 条撤销记录、不将文档标脏**。
- **告别“最近打开”临时文件刷屏**：
  - InDraw 关闭会话后自动清理 `openHistory.json` 中的插件临时记录（**0 条残留**）；
  - PowerPoint 与 ChemDraw 分别复用固定中转/编辑文件名（`ChemOLE-Transport.pptx`、`ChemOLE-Edit.cdx`）并禁用系统最近项，永久最多仅占 **1 条**。
- **macOS HIG 规范图标与统一双语界面**：应用图标对齐 Apple HIG `824/1024` 视觉比例、菜单栏图标优化为 `14.5 pt`；中英文界面严格跟随 macOS 系统语言完全统一；移除上游自动更新避免覆盖二次开发版本。
- **运行中撤销“辅助功能”防假死保护**：`event-monitor` 与主程序双重监听 `com.apple.accessibility.api` 权限变更通知，若运行中权限被关闭或移除，在 `0.2–0.3s` 内自动销毁 `CGEventTap` 并平滑进入待授权状态，重新勾选后自动无缝恢复，避免触发 `WindowServer` 整机输入假死。

---

## 兼容性对比

> **图例**：**🟢 双击可编辑**（最优：Office 内直接双击跳转编辑并自动回写）｜**🟡 复制可编辑**（次优：无法双击，但手动复制到对应软件可保留完整结构编辑）｜**❌ 不可编辑**（双击与直接复制均无法还原结构信息）｜**/**（本地已不可编辑，无对应编辑后输出）

### 本地环境：Mac + ChemDraw

下表适用于本地使用 **Mac + MS Office + ChemDraw**（未安装 InDraw）的用户，对比无插件、原版插件（`ChemDraw Add-in for Mac` v2.1.1）与 ChemOLE 插件的本地编辑体验，以及发往 **Win + ChemDraw（无插件）** 后的兼容表现：

<table>
  <thead>
    <tr>
      <th rowspan="2" align="left">文档来源</th>
      <th colspan="3" align="center">能否编辑<br><em>(Mac, MS Office + ChemDraw)</em></th>
      <th colspan="3" align="center">能否编辑<br><em>(本地编辑后传输至 Win, MS Office + ChemDraw)</em></th>
    </tr>
    <tr>
      <th align="center">无插件</th>
      <th align="center">原版插件<br><em>(ChemDraw Add-in for Mac)</em></th>
      <th align="center">本地安装 ChemOLE 插件</th>
      <th align="center">无插件</th>
      <th align="center">原版插件<br><em>(ChemDraw Add-in for Mac)</em></th>
      <th align="center">本地安装 ChemOLE 插件</th>
    </tr>
  </thead>
  <tbody>
    <tr>
      <td><strong>1. Win ChemDraw（无插件）</strong><br><em>(32/64 位标准 <code>.cdx</code> OLE)</em></td>
      <td align="center">❌ 不可编辑</td>
      <td align="center"><strong>🟢 双击可编辑</strong></td>
      <td align="center"><strong>🟢 双击可编辑</strong></td>
      <td align="center">/</td>
      <td align="center"><strong>🟢 双击可编辑</strong><br><em>(保持标准 <code>.cdx</code> OLE，但 Win PPT 再编辑后易异常缩小)</em></td>
      <td align="center"><strong>🟢 双击可编辑</strong><br><em>(保持标准 <code>.cdx</code> OLE，自然尺寸不缩小)</em></td>
    </tr>
    <tr>
      <td><strong>2. Win InDraw（兼容模式，无插件）</strong><br><em>(标准 <code>.cdx</code> OLE)</em></td>
      <td align="center">❌ 不可编辑</td>
      <td align="center"><strong>🟢 双击可编辑</strong></td>
      <td align="center"><strong>🟢 双击可编辑</strong></td>
      <td align="center">/</td>
      <td align="center"><strong>🟢 双击可编辑</strong><br><em>(保持标准 <code>.cdx</code> OLE，但 Win PPT 再编辑后易异常缩小)</em></td>
      <td align="center"><strong>🟢 双击可编辑</strong><br><em>(保持标准 <code>.cdx</code> OLE)</em></td>
    </tr>
    <tr>
      <td><strong>3. Mac ChemDraw（无插件）</strong><br><em>(旧版 Mac PDF，嵌 <code>CDXML</code>)</em></td>
      <td align="center">🟡 复制可编辑</td>
      <td align="center">🟡 复制可编辑<br><em>(不支持旧版 PDF 双击提取)</em></td>
      <td align="center"><strong>🟢 双击可编辑</strong></td>
      <td align="center">❌ 不可编辑</td>
      <td align="center"><strong>🟢 双击可编辑</strong><br><em>(需手动复制到 ChemDraw 编辑后再粘贴替换，非原位升级)</em></td>
      <td align="center"><strong>🟢 双击可编辑</strong><br><em>(由本机 ChemDraw SDK 自动转为标准 <code>.cdx</code> OLE 并原位升级)</em></td>
    </tr>
    <tr>
      <td><strong>4. Mac InDraw（无插件）</strong><br><em>(旧版 Mac PDF，嵌 <code>.int</code>)</em></td>
      <td align="center">❌ 不可编辑</td>
      <td align="center">❌ 不可编辑</td>
      <td align="center">❌ 不可编辑<br><em>(<code>.int</code> 需本机同时安装 InDraw)</em></td>
      <td align="center">/</td>
      <td align="center">/</td>
      <td align="center">/</td>
    </tr>
    <tr>
      <td><strong>5. Mac ChemDraw（含插件）</strong><br><em>(直接 <code>⌘C → Office ⌘V</code>，标准 <code>.cdx</code> OLE)</em></td>
      <td align="center">❌ 不可编辑</td>
      <td align="center"><strong>🟢 双击可编辑</strong></td>
      <td align="center"><strong>🟢 双击可编辑</strong></td>
      <td align="center">/</td>
      <td align="center"><strong>🟢 双击可编辑</strong><br><em>(保持标准 <code>.cdx</code> OLE，但 Win PPT 再编辑后易异常缩小)</em></td>
      <td align="center"><strong>🟢 双击可编辑</strong><br><em>(保持标准 <code>.cdx</code> OLE，自然尺寸不缩小)</em></td>
    </tr>
    <tr>
      <td><strong>6. Mac InDraw（含插件）</strong><br><em>(直接 <code>⌘C → Office ⌘V</code>，<code>.int</code> OLE)</em></td>
      <td align="center">❌ 不可编辑</td>
      <td align="center">❌ 不可编辑</td>
      <td align="center">❌ 不可编辑<br><em>(<code>.int</code> 需本机同时安装 InDraw)</em></td>
      <td align="center">/</td>
      <td align="center">/</td>
      <td align="center">/</td>
    </tr>
    <tr>
      <td><strong>7. 任意软件另存的 <code>.cdx</code> 文件（含插件，跨平台通用）</strong><br><em>(访达 <code>⌘C → Office ⌘V</code>，标准 <code>.cdx</code> OLE)</em></td>
      <td align="center">❌ 不可编辑</td>
      <td align="center"><strong>🟢 双击可编辑</strong><br><em>(仅可编辑已嵌入对象，不支持访达直接复制粘贴新建)</em></td>
      <td align="center"><strong>🟢 双击可编辑</strong></td>
      <td align="center">/</td>
      <td align="center"><strong>🟢 双击可编辑</strong><br><em>(保持标准 <code>.cdx</code> OLE，但 Win PPT 再编辑后易异常缩小)</em></td>
      <td align="center"><strong>🟢 双击可编辑</strong><br><em>(写为标准 <code>.cdx</code> OLE，自然尺寸不缩小)</em></td>
    </tr>
  </tbody>
</table>

> **说明**：
> - **与原版插件的体验差异**：即便在同为 **🟢 双击可编辑** 的场景下，原版插件（v2.1.1）仍不支持 ChemDraw 25 无窗口 SDK 渲染、Windows 同款等比缩放回写（增删结构易压扁键长）、访达 `.cdx` 直接粘贴及只看不改 0 条 Undo，且发往 Windows PowerPoint 再编辑后易出现尺寸异常缩小。
> - **使用建议**：本地使用 Mac + ChemDraw 时，直接按 **来源 5（`⌘C → Office ⌘V`）** 粘贴即默认生成标准 `.cdx` OLE，无需另存文件；从访达粘贴任意外部 `.cdx` 文件（来源 7）也可直接通过本机 ChemDraw 无窗口渲染嵌入，无需额外预处理。
> - **旧版 ChemDraw 提示**：来源 3 的自动 `CDXML → .cdx` 原位升级依赖 ChemDraw 25/26 内置 SDK；较早期版本 ChemDraw 会回写为载体 SVG（Mac 端仍可继续双击编辑），如需发给 Win + ChemDraw，可先另存为 `.cdx` 后按来源 7 方式重新插入。
> - **双软件共存**：若本机同时安装了 ChemDraw 与 InDraw，来源 4 与来源 6 的 `.int` 结构式会自动路由至 InDraw 实现 **🟢 双击可编辑**。

### 本地环境：Mac + InDraw

下表适用于本地使用 **Mac + MS Office + InDraw** 的用户，对比安装 ChemOLE 插件前后的本地编辑体验及发往 **Win + ChemDraw（无插件）** 后的兼容表现：

<table>
  <thead>
    <tr>
      <th rowspan="2" align="left">文档来源</th>
      <th colspan="2" align="center">能否编辑<br><em>(Mac, MS Office + InDraw)</em></th>
      <th colspan="2" align="center">能否编辑<br><em>(本地编辑后传输至 Win, MS Office + ChemDraw)</em></th>
    </tr>
    <tr>
      <th align="center">无插件</th>
      <th align="center">本地安装 ChemOLE 插件</th>
      <th align="center">无插件</th>
      <th align="center">本地安装 ChemOLE 插件</th>
    </tr>
  </thead>
  <tbody>
    <tr>
      <td><strong>1. Win ChemDraw（无插件）</strong><br><em>(32/64 位标准 <code>.cdx</code> OLE)</em></td>
      <td align="center">❌ 不可编辑</td>
      <td align="center"><strong>🟢 双击可编辑</strong></td>
      <td align="center">/</td>
      <td align="center"><strong>🟢 双击可编辑</strong><br><em>(保持标准 <code>.cdx</code> OLE，自然尺寸不缩小)</em></td>
    </tr>
    <tr>
      <td><strong>2. Win InDraw（兼容模式，无插件）</strong><br><em>(标准 <code>.cdx</code> OLE)</em></td>
      <td align="center">❌ 不可编辑</td>
      <td align="center"><strong>🟢 双击可编辑</strong></td>
      <td align="center">/</td>
      <td align="center"><strong>🟢 双击可编辑</strong><br><em>(保持标准 <code>.cdx</code> OLE)</em></td>
    </tr>
    <tr>
      <td><strong>3. Mac ChemDraw（无插件）</strong><br><em>(旧版 Mac PDF，嵌 <code>CDXML</code>)</em></td>
      <td align="center">🟡 复制可编辑</td>
      <td align="center"><strong>🟢 双击可编辑</strong></td>
      <td align="center">❌ 不可编辑</td>
      <td align="center">❌ 不可编辑<br><em>(回写为载体 SVG；若本机同时安装了 ChemDraw，或按来源 7 方式，均可转为 🟢 双击可编辑)</em></td>
    </tr>
    <tr>
      <td><strong>4. Mac InDraw（无插件）</strong><br><em>(旧版 Mac PDF，嵌 <code>.int</code>)</em></td>
      <td align="center">🟡 复制可编辑</td>
      <td align="center"><strong>🟢 双击可编辑</strong></td>
      <td align="center">❌ 不可编辑</td>
      <td align="center">❌ 不可编辑<br><em>(升级为 <code>.int</code> OLE；可按来源 7 方式转为 🟢 双击可编辑)</em></td>
    </tr>
    <tr>
      <td><strong>5. Mac ChemDraw（含插件）</strong><br><em>(直接 <code>⌘C → Office ⌘V</code>，标准 <code>.cdx</code> OLE)</em></td>
      <td align="center">❌ 不可编辑</td>
      <td align="center"><strong>🟢 双击可编辑</strong></td>
      <td align="center">/</td>
      <td align="center"><strong>🟢 双击可编辑</strong><br><em>(保持标准 <code>.cdx</code> OLE，自然尺寸不缩小)</em></td>
    </tr>
    <tr>
      <td><strong>6. Mac InDraw（含插件）</strong><br><em>(直接 <code>⌘C → Office ⌘V</code>，<code>.int</code> OLE)</em></td>
      <td align="center">❌ 不可编辑</td>
      <td align="center"><strong>🟢 双击可编辑</strong></td>
      <td align="center">/</td>
      <td align="center">❌ 不可编辑<br><em>(写为 <code>.int</code> OLE；可按来源 7 方式转为 🟢 双击可编辑)</em></td>
    </tr>
    <tr>
      <td><strong>7. 任意软件另存的 <code>.cdx</code> 文件（含插件，跨平台通用）</strong><br><em>(访达 <code>⌘C → Office ⌘V</code>，标准 <code>.cdx</code> OLE)</em></td>
      <td align="center">❌ 不可编辑</td>
      <td align="center"><strong>🟢 双击可编辑</strong></td>
      <td align="center">/</td>
      <td align="center"><strong>🟢 双击可编辑</strong><br><em>(写为标准 <code>.cdx</code> OLE，自然尺寸不缩小)</em></td>
    </tr>
  </tbody>
</table>

> **说明**：
> - **纯 InDraw 环境提示**：通过来源 7 从访达粘贴非本机 InDraw 刚保存的外部 `.cdx` 文件时，若本机未安装 ChemDraw，需先在 InDraw 中打开并保存一次该 `.cdx` 文件以生成 SVG 预览缓存（由本机 InDraw 直接另存的 `.cdx` 无需此步）。
> - **使用建议**：日常自用或与同样使用 InDraw 的伙伴协作，直接使用 **来源 6（`⌘C → ⌘V`）** 最快捷；需要发给仅安装 ChemDraw 的 Windows 用户时，使用 **来源 7（另存 `.cdx` 后访达 `⌘C → ⌘V`）** 或编辑已有 `.cdx` 文档，即可在 Win + ChemDraw 中原生双击编辑。

---

## 运行环境

- **macOS 12 及以上**（Apple Silicon 与 Intel 通用架构）
- **Microsoft Office for Mac**（Word、PowerPoint、Excel）
- **ChemDraw for Mac** 和/或 **InDraw for Mac**（至少安装其一）

---

## 安装与首次授权

1. 前往 [Releases 发布页](https://github.com/JiayuZhou233/chemole-add-in-for-mac/releases/latest) 下载 `ChemOLE-Add-in-for-Mac-*-universal.dmg`。
2. 打开镜像，将 **ChemOLE Add-in for Mac.app** 拖入 **Applications（应用程序）** 文件夹。
   - 若此前安装过原版 `ChemDraw Add-in for Mac.app`，请**务必先从菜单栏完全退出旧版**（确认无后台进程残留），再按下方警告中的安全顺序关闭开机启动、移除旧版辅助功能权限并删除旧版应用，以免两个应用同时抢占事件监听与本地端口（`17524`）。
   - 本二次开发版采用本地 ad-hoc 签名（无付费 Apple Developer ID），首次打开若遇到 macOS 拦截，请右键应用选择“**打开**”，或在“**系统设置 → 隐私与安全性**”中允许运行。
3. 按首次引导完成授权：
   - 在“**系统设置 → 隐私与安全性 → 辅助功能**”中勾选 **ChemOLE Add-in for Mac**；
   - 首次与 Word、PowerPoint、Excel、ChemDraw、InDraw 交互时，允许系统弹出的“文件与文件夹”及“自动化”权限请求。
4. 日常可通过右上角**菜单栏图标**查看状态、快速切换编辑器、进入设置与权限、开关开机自启或退出应用；从“应用程序”或聚焦搜索再次打开本应用可唤出主窗口。

> [!WARNING]
> **关闭或移除「辅助功能」权限前，请务必先完全退出对应应用（尤其是旧版 `ChemDraw Add-in for Mac`）！**
>
> 本应用（及上游原版）默认驻留顶部菜单栏后台运行（不在 Dock 显示），并通过系统级全局事件监听（`CGEventTap` / `event-monitor`）支持粘贴与双击编辑。如果在应用仍在运行时直接于「**系统设置 → 隐私与安全性 → 辅助功能**」中关闭或删除其权限，上游旧版会因未注销 `CGEventTap` 触发 macOS `WindowServer` 拒绝回注事件，导致**整机鼠标点击和键盘输入假死（现象类似死机，通常被迫强制重启）**。
>
> *注：`ChemOLE Add-in for Mac` 已内置运行中权限撤销自动销毁 `CGEventTap` 保护（约 0.2–0.3 秒内自动退避恢复），但**旧版 `ChemDraw Add-in for Mac` 无此保护**，且作为最佳实践仍建议按以下安全顺序操作：*
>
> **安全操作顺序（关闭权限 / 重新授权 / 卸载 / 从旧版迁移）：**
> 1. 先点击顶部菜单栏图标选择**退出（Quit）**，或在「活动监视器」中确认主程序与 `event-monitor` 进程均已完全结束；
> 2. 如需卸载或从旧版迁移，先在「**系统设置 → 通用 → 登录项与扩展**」中关闭其开机启动；
> 3. **最后**再前往「**系统设置 → 隐私与安全性 → 辅助功能**」关闭开关或移除对应条目。

---

## 常用操作速查

| 场景 | 操作方式 |
|---|---|
| **从 ChemDraw / InDraw 复制粘贴** | 选中结构按 **⌘C** → 在 Word / PowerPoint / Excel 中按 **⌘V**（或右键粘贴）→ 自动封装为跨平台原生 OLE |
| **插入 `.cdx` / `.cdxml` 文件** | 在访达选中单个 `.cdx` 或 `.cdxml` 文件按 **⌘C** → 在 Office 中按 **⌘V** → 直接嵌入标准 ChemDraw OLE |
| **双击编辑结构式** | 直接**双击**已有 OLE（Mac / Windows 均可）或旧版 Mac ChemDraw / InDraw PDF 图片 → 编辑 → 按 **⌘S** 或直接关窗即自动同步回 Office |
| **只看不改** | 双击打开查看 → 不做修改直接关窗 → 自动返回原 Office 文档且不留 Undo 记录 |

---

## 已知现象、卸载与故障排查

### 已知界面现象（属正常机制，非故障）

- **在 PowerPoint 中粘贴或保存编辑结果时，窗口会短暂闪烁一次**：由于 macOS 版 PowerPoint 未开放任何可原地插入或替换 OLE 二进制数据的接口，插件必须先把更新后的原生 OLE 打包进临时中转文件（`ChemOLE-Transport.pptx`），短暂由 PowerPoint 打开并将对象复制回目标幻灯片，因此会闪现一次过渡窗口（受限于 PowerPoint 自身机制，无法消除）。
- **部分 ChemDraw 版本在保存或粘贴时，会短暂闪现 ChemDraw 界面**：回写 Office 时插件需要重新生成矢量预览图；目前仅内置 `/renderpdf:` 命令或已适配 `QuickLook` 预览 SDK（**ChemDraw 25.x / 26.x**）的版本支持后台无窗口渲染，版本不符时只能回退为短暂唤起 ChemDraw 窗口导出 PDF 预览，从而出现一次闪窗。

### 权限失效 / 更新版本后重新授权
由于本地构建采用 ad-hoc 签名，覆盖安装新版本后 macOS 可能需要重新授予「辅助功能」权限。如需在系统设置中**关闭再重开**或**删除旧条目重新添加**，请严格遵循以下顺序：
1. **先完全退出** `ChemOLE Add-in for Mac`（菜单栏点击**退出**，或在活动监视器中确认主程序与 `event-monitor` 已结束）；
2. 前往「**系统设置 → 隐私与安全性 → 辅助功能**」，删除旧条目并重新添加 `/Applications/ChemOLE Add-in for Mac.app`；
3. 重新启动应用。

### 安全卸载或从旧版迁移
1. 先从顶部菜单栏完全退出应用（切勿在运行中直接关闭辅助功能开关，否则可能触发整机输入假死）；
2. 在「**系统设置 → 通用 → 登录项与扩展**」中关闭对应应用的开机启动；
3. 在「**系统设置 → 隐私与安全性 → 辅助功能**」中移除对应条目；
4. 将应用程序移到废纸篓即可。

---

## 从源码构建

需安装 Apple 命令行工具（`xcode-select --install`，Swift 5.7+）：

```sh
# 为当前架构构建
zsh scripts/build.sh

# 构建通用架构（arm64 + x86_64）并打包本地测试 DMG
zsh scripts/package.sh --local-test
```

---

## 许可与致谢

- 上游原项目：[BoeingART/chemdraw-add-in-for-mac](https://github.com/BoeingART/chemdraw-add-in-for-mac)
- 本项目继续遵循 [Apache License, Version 2.0](LICENSE) 开源许可发布。
