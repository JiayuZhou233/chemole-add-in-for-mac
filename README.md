English | [简体中文](README_CN.md)

<div align="center">

# ChemOLE Add-in for Mac

**Dual-engine (ChemDraw + InDraw) native OLE bridge for Microsoft Word, PowerPoint, and Excel on macOS.**

[Download latest release](https://github.com/JiayuZhou233/chemole-add-in-for-mac/releases/latest) · [Report an issue](https://github.com/JiayuZhou233/chemole-add-in-for-mac/issues/new) · [Upstream project](https://github.com/BoeingART/chemdraw-add-in-for-mac)

</div>

> **Fork notice:** **ChemOLE Add-in for Mac** (`com.chemole_addin.mac`) is an enhanced fork of [BoeingART/chemdraw-add-in-for-mac](https://github.com/BoeingART/chemdraw-add-in-for-mac) (v2.1.1, released under the Apache License 2.0). It extends the original ChemDraw-only workflow to support **both ChemDraw and InDraw**, cross-platform Windows ↔ macOS OLE round-tripping for both engines, legacy Mac PDF structure upgrading, Finder `.cdx` file pasting, and Windows-style proportional scaling.

---

## Key Enhancements over Upstream v2.1.1

### 1. Dual-Engine Support (ChemDraw + InDraw) & Menu Bar Quick Switch
- **Menu bar icon & one-click switching**: Switch editor preferences directly from the macOS menu bar without opening a window:
  - **ChemDraw (`CDX → ChemDraw, INT → InDraw`)**: Routes standard ChemDraw `.cdx` OLE objects to ChemDraw and InDraw `.int` OLE objects to InDraw.
  - **InDraw (`Always use InDraw`)**: Opens all structures (`.cdx` and `.int`) in InDraw.
- **Native macOS InDraw integration**:
  - Supports **⌘C** in Mac InDraw → **⌘V** in Word / PowerPoint / Excel.
  - Intercepts **red close button**, **⌘W**, and **⌘Q** in InDraw to auto-save and synchronize back to Office without triggering InDraw's save dialog.
  - Reads tight-bounds vector SVG previews directly from InDraw (`openHistory.json`) and normalizes InDraw-exported `.cdx` headers (`04030201` endianness + 22-byte header alignment) for full ChemDraw compatibility.

### 2. True Cross-Platform Windows ↔ macOS OLE Compatibility
- **Native InDraw OLE (`MDLDraw.Document.1`)**: Packages `.int` structures into Windows-native `MDLDraw.Document.1` OLE objects (CLSID `{6CBB9005-9230-4902-95BA-7DB073737339}`, chunked `Contents` stream with embedded 300-DPI bitmap EMF preview and aligned HIMETRIC extent), so structures created on Mac display crisply and open natively in Windows PowerPoint/Word + InDraw with zero resize jump.
- **Native ChemDraw OLE (`ChemDraw.Document.6.0`) extent alignment**: Aligns `<p:oleObj imgW/imgH>` and `\x02OlePres000` HIMETRIC dimensions to the drawing's actual chemical bounding box, eliminating the Windows PowerPoint post-edit shrink bug.
- **ChemDraw 25 SDK windowless renderer**: Enables headless preview rendering and headless `CDXML → CDX` conversion with ChemDraw 25.x installed on macOS.

### 3. Legacy Mac PDF Fallback & In-Place OLE Upgrade
- Double-click ordinary static PDF pictures previously pasted natively from **Mac ChemDraw** (`FlateDecode` `<CDXML>` or binary `VjCD0100` CDX metadata) or **Mac InDraw** (`<indraw-pdf-data>` / `<indraw:structureData>`) in Word or PowerPoint.
- Editing and saving automatically **upgrades** the legacy picture in-place to a native cross-platform OLE object while preserving position, rotation, and scale.
- Ordinary non-chemical images (screenshots, PNG/JPEG photos) are passed straight back to Office with zero error alerts and zero clipboard side effects.

### 4. Copy & Paste `.cdx` / `.cdxml` Files Directly from Finder
- Select any `.cdx` or `.cdxml` file in **Finder** (for example, a `.cdx` file saved from Mac InDraw) and press **⌘C**, then press **⌘V** in Word, PowerPoint, or Excel.
- The add-in embeds it directly as a standard cross-platform **`ChemDraw.Document.6.0` OLE** (editable on Windows PCs that only have ChemDraw installed).
- File copy-paste inside Finder or non-Office apps is completely unaffected.

### 5. Quality-of-Life & Visual Polish
- **Windows-native proportional scaling on edit**: Preserves bond length and font size when adding or removing atoms/rings/arrows instead of squashing structures into the old bounding-box width.
- **Zero Undo pollution on read-only open**: Defers Office document ID (`CFM_DOCUMENT_ID`) and shape-claim writes until an edit is actually saved, and ignores unmodified InDraw closes so peeking at a structure leaves **0 Undo entries** and never marks an Office file dirty.
- **Clean Recent Files lists**:
  - Automatically prunes temporary add-in entries from InDraw's `openHistory.json` on close (**0 temporary entries**).
  - Reuses fixed transport/edit filenames (`ChemOLE-Transport.pptx` for PowerPoint, `ChemOLE-Edit.cdx` for ChemDraw) with `addsToRecentItems = false` so PowerPoint and ChemDraw Recent lists stay uncluttered (**at most 1 entry**).
- **Apple macOS HIG icon & unified bilingual UI**: Re-proportioned app icon (`824/1024` HIG grid) and `14.5 pt` menu bar icon; unified Simplified Chinese / English UI following macOS system language; removed upstream auto-updater to prevent overwriting fork builds.
- **Live Accessibility-revocation freeze protection**: Both `event-monitor` and the main app subscribe to `com.apple.accessibility.api` so revoking Accessibility while running automatically tears down the `CGEventTap` within ~0.2–0.3s (avoiding macOS `WindowServer` input lockups) and seamlessly resumes once re-enabled.

---

## Compatibility Matrix

> **Legend**: **🟢 Double-click editable** (Best: double-click inside Office to edit and auto-sync back) · **🟡 Copy-to-editor editable** (Fallback: no double-click, but manual copy-paste into the editor preserves full chemical structure) · **❌ Not editable** (Neither double-click nor direct copy recovers structure data) · **/** (Not editable locally, so no edited output applies)

### Local Environment: Mac + ChemDraw

The table below is for users running **Mac + MS Office + ChemDraw** (without InDraw installed), comparing local editing across no add-in, the upstream `ChemDraw Add-in for Mac` (v2.1.1), and ChemOLE Add-in, as well as compatibility when sending saved files to **Win + ChemDraw (no add-in)**:

<table>
  <thead>
    <tr>
      <th rowspan="2" align="left">Document Source</th>
      <th colspan="3" align="center">Editable<br><em>(Mac, MS Office + ChemDraw)</em></th>
      <th colspan="3" align="center">Editable<br><em>(After Local Edit → Win, MS Office + ChemDraw)</em></th>
    </tr>
    <tr>
      <th align="center">No Add-in</th>
      <th align="center">Upstream Add-in<br><em>(ChemDraw Add-in for Mac)</em></th>
      <th align="center">Local ChemOLE Add-in</th>
      <th align="center">No Add-in</th>
      <th align="center">Upstream Add-in<br><em>(ChemDraw Add-in for Mac)</em></th>
      <th align="center">Local ChemOLE Add-in</th>
    </tr>
  </thead>
  <tbody>
    <tr>
      <td><strong>1. Win ChemDraw (no add-in)</strong><br><em>(32/64-bit standard <code>.cdx</code> OLE)</em></td>
      <td align="center">❌ Not editable</td>
      <td align="center"><strong>🟢 Double-click editable</strong></td>
      <td align="center"><strong>🟢 Double-click editable</strong></td>
      <td align="center">/</td>
      <td align="center"><strong>🟢 Double-click editable</strong><br><em>(Standard <code>.cdx</code> OLE, prone to shrinking after re-editing in Win PPT)</em></td>
      <td align="center"><strong>🟢 Double-click editable</strong><br><em>(Standard <code>.cdx</code> OLE, natural scale preserved)</em></td>
    </tr>
    <tr>
      <td><strong>2. Win InDraw (ChemDraw-compatible mode, no add-in)</strong><br><em>(Standard <code>.cdx</code> OLE)</em></td>
      <td align="center">❌ Not editable</td>
      <td align="center"><strong>🟢 Double-click editable</strong></td>
      <td align="center"><strong>🟢 Double-click editable</strong></td>
      <td align="center">/</td>
      <td align="center"><strong>🟢 Double-click editable</strong><br><em>(Standard <code>.cdx</code> OLE, prone to shrinking after re-editing in Win PPT)</em></td>
      <td align="center"><strong>🟢 Double-click editable</strong><br><em>(Standard <code>.cdx</code> OLE)</em></td>
    </tr>
    <tr>
      <td><strong>3. Mac ChemDraw (no add-in)</strong><br><em>(Legacy Mac PDF with embedded <code>CDXML</code>)</em></td>
      <td align="center">🟡 Copy-to-editor editable</td>
      <td align="center">🟡 Copy-to-editor editable<br><em>(No double-click extraction for legacy PDFs)</em></td>
      <td align="center"><strong>🟢 Double-click editable</strong></td>
      <td align="center">❌ Not editable</td>
      <td align="center"><strong>🟢 Double-click editable</strong><br><em>(Requires manual copy into ChemDraw and pasting back to replace; not an in-place upgrade)</em></td>
      <td align="center"><strong>🟢 Double-click editable</strong><br><em>(Automatically converted via local ChemDraw SDK and upgraded in-place to standard <code>.cdx</code> OLE)</em></td>
    </tr>
    <tr>
      <td><strong>4. Mac InDraw (no add-in)</strong><br><em>(Legacy Mac PDF with embedded <code>.int</code>)</em></td>
      <td align="center">❌ Not editable</td>
      <td align="center">❌ Not editable</td>
      <td align="center">❌ Not editable<br><em>(Editing <code>.int</code> requires InDraw installed locally)</em></td>
      <td align="center">/</td>
      <td align="center">/</td>
      <td align="center">/</td>
    </tr>
    <tr>
      <td><strong>5. Mac ChemDraw (with add-in)</strong><br><em>(Direct <code>⌘C → Office ⌘V</code>, standard <code>.cdx</code> OLE)</em></td>
      <td align="center">❌ Not editable</td>
      <td align="center"><strong>🟢 Double-click editable</strong></td>
      <td align="center"><strong>🟢 Double-click editable</strong></td>
      <td align="center">/</td>
      <td align="center"><strong>🟢 Double-click editable</strong><br><em>(Standard <code>.cdx</code> OLE, prone to shrinking after re-editing in Win PPT)</em></td>
      <td align="center"><strong>🟢 Double-click editable</strong><br><em>(Standard <code>.cdx</code> OLE, natural scale preserved)</em></td>
    </tr>
    <tr>
      <td><strong>6. Mac InDraw (with add-in)</strong><br><em>(Direct <code>⌘C → Office ⌘V</code>, <code>.int</code> OLE)</em></td>
      <td align="center">❌ Not editable</td>
      <td align="center">❌ Not editable</td>
      <td align="center">❌ Not editable<br><em>(Editing <code>.int</code> requires InDraw installed locally)</em></td>
      <td align="center">/</td>
      <td align="center">/</td>
      <td align="center">/</td>
    </tr>
    <tr>
      <td><strong>7. Saved <code>.cdx</code> file from any editor (with add-in, cross-platform)</strong><br><em>(Finder <code>⌘C → Office ⌘V</code>, standard <code>.cdx</code> OLE)</em></td>
      <td align="center">❌ Not editable</td>
      <td align="center"><strong>🟢 Double-click editable</strong><br><em>(Can edit already-embedded objects, but does not support pasting <code>.cdx</code> files from Finder)</em></td>
      <td align="center"><strong>🟢 Double-click editable</strong></td>
      <td align="center">/</td>
      <td align="center"><strong>🟢 Double-click editable</strong><br><em>(Standard <code>.cdx</code> OLE, prone to shrinking after re-editing in Win PPT)</em></td>
      <td align="center"><strong>🟢 Double-click editable</strong><br><em>(Standard <code>.cdx</code> OLE, natural scale preserved)</em></td>
    </tr>
  </tbody>
</table>

> **Notes**:
> - **Differences vs. upstream add-in**: Even where both show **🟢 Double-click editable**, upstream v2.1.1 lacks ChemDraw 25 windowless SDK rendering, Windows-style proportional scaling on edit, Finder `.cdx` pasting, and zero-Undo read-only inspection, and its saved OLE objects are prone to shrinking after re-editing in Windows PowerPoint.
> - **Recommended workflow**: On Mac + ChemDraw, **Source 5 (`⌘C → Office ⌘V`)** already writes standard `.cdx` OLE directly with no file-saving step; pasting any external `.cdx` file from Finder (Source 7) is also rendered headlessly via local ChemDraw without extra preparation.
> - **Older ChemDraw versions**: Automatic `CDXML → .cdx` in-place OLE upgrade for Source 3 relies on the ChemDraw 25/26 SDK; earlier ChemDraw versions fall back to carrier SVG (still double-click editable on Mac), and can be converted to standard `.cdx` OLE by saving as `.cdx` and inserting via Source 7.
> - **Dual-editor setup**: When both ChemDraw and InDraw are installed locally, `.int` structures in Sources 4 and 6 are automatically routed to InDraw for **🟢 Double-click editing**.

### Local Environment: Mac + InDraw

The table below is for users running **Mac + MS Office + InDraw**, comparing local editing before and after installing ChemOLE Add-in and compatibility when sending saved files to **Win + ChemDraw (no add-in)**:

<table>
  <thead>
    <tr>
      <th rowspan="2" align="left">Document Source</th>
      <th colspan="2" align="center">Editable<br><em>(Mac, MS Office + InDraw)</em></th>
      <th colspan="2" align="center">Editable<br><em>(After Local Edit → Win, MS Office + ChemDraw)</em></th>
    </tr>
    <tr>
      <th align="center">No Add-in</th>
      <th align="center">Local ChemOLE Add-in</th>
      <th align="center">No Add-in</th>
      <th align="center">Local ChemOLE Add-in</th>
    </tr>
  </thead>
  <tbody>
    <tr>
      <td><strong>1. Win ChemDraw (no add-in)</strong><br><em>(32/64-bit standard <code>.cdx</code> OLE)</em></td>
      <td align="center">❌ Not editable</td>
      <td align="center"><strong>🟢 Double-click editable</strong></td>
      <td align="center">/</td>
      <td align="center"><strong>🟢 Double-click editable</strong><br><em>(Standard <code>.cdx</code> OLE, natural scale preserved)</em></td>
    </tr>
    <tr>
      <td><strong>2. Win InDraw (ChemDraw-compatible mode, no add-in)</strong><br><em>(Standard <code>.cdx</code> OLE)</em></td>
      <td align="center">❌ Not editable</td>
      <td align="center"><strong>🟢 Double-click editable</strong></td>
      <td align="center">/</td>
      <td align="center"><strong>🟢 Double-click editable</strong><br><em>(Standard <code>.cdx</code> OLE)</em></td>
    </tr>
    <tr>
      <td><strong>3. Mac ChemDraw (no add-in)</strong><br><em>(Legacy Mac PDF with embedded <code>CDXML</code>)</em></td>
      <td align="center">🟡 Copy-to-editor editable</td>
      <td align="center"><strong>🟢 Double-click editable</strong></td>
      <td align="center">❌ Not editable</td>
      <td align="center">❌ Not editable<br><em>(Saved as carrier SVG; becomes 🟢 if ChemDraw is also installed locally, or via Source 7 workflow)</em></td>
    </tr>
    <tr>
      <td><strong>4. Mac InDraw (no add-in)</strong><br><em>(Legacy Mac PDF with embedded <code>.int</code>)</em></td>
      <td align="center">🟡 Copy-to-editor editable</td>
      <td align="center"><strong>🟢 Double-click editable</strong></td>
      <td align="center">❌ Not editable</td>
      <td align="center">❌ Not editable<br><em>(Upgraded to <code>.int</code> OLE; use Source 7 workflow for 🟢)</em></td>
    </tr>
    <tr>
      <td><strong>5. Mac ChemDraw (with add-in)</strong><br><em>(Direct <code>⌘C → Office ⌘V</code>, standard <code>.cdx</code> OLE)</em></td>
      <td align="center">❌ Not editable</td>
      <td align="center"><strong>🟢 Double-click editable</strong></td>
      <td align="center">/</td>
      <td align="center"><strong>🟢 Double-click editable</strong><br><em>(Standard <code>.cdx</code> OLE, natural scale preserved)</em></td>
    </tr>
    <tr>
      <td><strong>6. Mac InDraw (with add-in)</strong><br><em>(Direct <code>⌘C → Office ⌘V</code>, <code>.int</code> OLE)</em></td>
      <td align="center">❌ Not editable</td>
      <td align="center"><strong>🟢 Double-click editable</strong></td>
      <td align="center">/</td>
      <td align="center">❌ Not editable<br><em>(Saved as <code>.int</code> OLE; use Source 7 workflow for 🟢)</em></td>
    </tr>
    <tr>
      <td><strong>7. Saved <code>.cdx</code> file from any editor (with add-in, cross-platform)</strong><br><em>(Finder <code>⌘C → Office ⌘V</code>, standard <code>.cdx</code> OLE)</em></td>
      <td align="center">❌ Not editable</td>
      <td align="center"><strong>🟢 Double-click editable</strong></td>
      <td align="center">/</td>
      <td align="center"><strong>🟢 Double-click editable</strong><br><em>(Standard <code>.cdx</code> OLE, natural scale preserved)</em></td>
    </tr>
  </tbody>
</table>

> **Notes**:
> - **InDraw-only environments**: When pasting an external `.cdx` file (not saved by local InDraw) from Finder via Source 7 on a Mac without ChemDraw installed, open and save that `.cdx` file once in InDraw first so its SVG preview cache is populated (files saved directly by local InDraw work immediately).
> - **Recommended workflow**: For personal Mac use or collaborating with InDraw users, **Source 6 (`⌘C → ⌘V`)** is the fastest path; when sharing with Windows users who only have ChemDraw installed, use **Source 7 (Save as `.cdx` → Finder `⌘C → ⌘V`)** or edit existing `.cdx` documents to ensure native double-click editing on Win + ChemDraw.

---

## Requirements

- **macOS 12 or later** (Apple Silicon & Intel universal binary)
- **Microsoft Office for Mac** (Word, PowerPoint, and/or Excel)
- **ChemDraw for Mac** and/or **InDraw for Mac** (at least one installed)

---

## Installation

1. Download `ChemOLE-Add-in-for-Mac-*-universal.dmg` from the [Releases](https://github.com/JiayuZhou233/chemole-add-in-for-mac/releases/latest) page.
2. Open the DMG and drag **ChemOLE Add-in for Mac.app** into **Applications**.
   - If you previously installed upstream `ChemDraw Add-in for Mac.app`, **quit it completely from the menu bar first** (verify no background process remains), then follow the safe order in the warning below to disable its Login Item, remove its Accessibility entry, and delete the old app so both apps do not compete for the same event tap and local port (`17524`).
   - Because fork releases are locally ad-hoc signed (without a paid Apple Developer ID), on first launch macOS Gatekeeper may ask for confirmation: right-click the app → **Open** (or allow it under **System Settings → Privacy & Security**).
3. Complete the **Setup & Permissions** prompts:
   - Grant **Accessibility** access to `ChemOLE Add-in for Mac`.
   - Allow **Files & Folders** and **Automation** permissions when prompted for Word, PowerPoint, Excel, ChemDraw, and InDraw.
4. Use the **menu bar icon** anytime to check status, switch editors, open setup/repair, toggle Launch at Login, or quit. Reopen from **Applications** or Spotlight to show the main window.

> [!WARNING]
> **Always quit the app completely before disabling or removing its Accessibility permission (especially upstream `ChemDraw Add-in for Mac`)!**
>
> Because this app (and upstream builds) runs as a menu-bar agent (`LSUIElement`, hidden from the Dock) with an active global `CGEventTap` helper (`event-monitor`), revoking Accessibility permission in **System Settings → Privacy & Security → Accessibility** while an unprotected build is running can cause macOS `WindowServer` to reject event re-injection (`Sender is prohibited from synthesizing events`), making **mouse clicks and keyboard input appear completely frozen** (typically forcing a hard reboot).
>
> *Note: `ChemOLE Add-in for Mac` now includes live Accessibility-revocation teardown protection (automatically destroying its `CGEventTap` within ~0.2–0.3s and recovering seamlessly), whereas **upstream `ChemDraw Add-in for Mac` does not**. Following the safe order below is still strongly recommended:*
>
> **Safe order for revoking permission, re-authorizing, uninstalling, or migrating from an older build:**
> 1. Quit the app from the top menu bar first (and verify in Activity Monitor that neither the app nor `event-monitor` is running).
> 2. If uninstalling or migrating, disable its Login Item in **System Settings → General → Login Items & Extensions**.
> 3. Only **after** the processes have exited, toggle off or remove the entry in **System Settings → Privacy & Security → Accessibility**.

---

## Basic Usage

| Workflow | Steps |
|---|---|
| **Copy from ChemDraw / InDraw** | Copy structure (**⌘C**) → paste (**⌘V** or menu Paste) in Word / PowerPoint / Excel → embeds as native cross-platform OLE |
| **Insert a `.cdx` / `.cdxml` file** | Copy a single `.cdx` or `.cdxml` file in **Finder** (**⌘C**) → paste (**⌘V**) in Office → embeds as standard ChemDraw OLE |
| **Edit any structure** | **Double-click** a managed OLE, Windows ChemDraw/InDraw OLE, or legacy Mac ChemDraw/InDraw PDF picture → edit → **⌘S** or close window to sync back |
| **Peek without modifying** | Double-click to inspect → close window without editing → returns to Office with **zero Undo entries** |

---

## Known Behavior, Uninstalling & Troubleshooting

### Known UI Behavior (Expected)

- **Brief PowerPoint window flash when pasting or saving an edited structure**: Microsoft PowerPoint for Mac exposes no API to insert or replace embedded OLE binary payloads in place, so the add-in must package the updated OLE into a temporary transport file (`ChemOLE-Transport.pptx`), open it briefly in PowerPoint, and copy the shape back into your target slide—this brief flash is a platform limitation and cannot be eliminated.
- **Brief ChemDraw window flash on unsupported ChemDraw versions**: Writing back to Office requires re-rendering a fresh vector preview; headless background rendering is only supported on ChemDraw builds with the `/renderpdf:` interface or the validated `QuickLook` SDK (**ChemDraw 25.x / 26.x**), so other versions must fall back to briefly opening a ChemDraw window to export a PDF preview.

### Re-authorizing Accessibility After an Update
Because local releases use ad-hoc signing, replacing the app with a newer build may require re-granting Accessibility permission. Whenever you need to toggle off or remove and re-add the Accessibility entry, always follow this order:
1. **Quit `ChemOLE Add-in for Mac` completely first** (from the top menu bar, and verify in Activity Monitor that both the app and `event-monitor` have exited).
2. Open **System Settings → Privacy & Security → Accessibility**, remove the old entry, and re-add `/Applications/ChemOLE Add-in for Mac.app`.
3. Relaunch the app.

### Safe Uninstall or Migration from an Older Build
1. Quit the app completely from the top menu bar first (never disable Accessibility while the app is running, as doing so can freeze global mouse/keyboard input).
2. Disable its Login Item in **System Settings → General → Login Items & Extensions**.
3. Remove the entry in **System Settings → Privacy & Security → Accessibility**.
4. Move the app bundle to the Trash.

---

## Building from Source

Requires Apple Command Line Tools (`xcode-select --install`, Swift 5.7+):

```sh
# Build for current architecture
zsh scripts/build.sh

# Build universal binary (arm64 + x86_64) and local-test DMG
zsh scripts/package.sh --local-test
```

---

## License & Attribution

- Upstream project: [BoeingART/chemdraw-add-in-for-mac](https://github.com/BoeingART/chemdraw-add-in-for-mac)
- Released under the [Apache License, Version 2.0](LICENSE).
