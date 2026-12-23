# Image to Multi-Size ICO Converter (`Convert-ImageToIco.ps1`)

[![PowerShell Gallery](https://img.shields.io/powershellgallery/v/Convert-ImageToIco?label=PowerShell%20Gallery&color=0078D6&cacheSeconds=3600)](https://www.powershellgallery.com/packages/Convert-ImageToIco/)
[![GitHub Release](https://img.shields.io/github/v/release/2civics/Image-to-ICO-Converter?label=GitHub%20Release&color=2EA44F&cacheSeconds=3600)](https://github.com/2civics/Image-to-ICO-Converter/releases/latest/)
[![PowerShell 5.1 | 7.x](https://img.shields.io/badge/PowerShell-5.1%20%7C%207.x-5391FE)](https://www.powershellgallery.com/packages/Convert-ImageToIco/)
[![Platform Windows](https://img.shields.io/badge/Platform-Windows%2010%20%7C%2011-0078D6)](https://github.com/2civics/Image-to-ICO-Converter)
[![Formats PNG JPG BMP GIF TIFF](https://img.shields.io/badge/Input-PNG%20%7C%20JPG%20%7C%20BMP%20%7C%20GIF%20%7C%20TIFF-2563EB)](https://github.com/2civics/Image-to-ICO-Converter)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

Turn **PNG, JPG, BMP, GIF, or TIFF** images into transparent, multi-size Windows `.ico` files (`16–256 px`). Strips outer white (leaving inner whites intact) or corner backgrounds, auto-crops, and centers your icon. Run the dark-mode drag-and-drop GUI with live dark/light previews, standalone browse dialogs, or headless CLI on **Windows PowerShell 5.1** and **PowerShell 7.x**.

No Photoshop, no sketchy online icon websites, and no external tools to install. Everything runs out of a single script using built-in Windows/.NET imaging libraries.

---

<img width="766" height="633" alt="Screenshot 2026-12-20 044313" src="https://github.com/user-attachments/assets/6f3546a0-4700-4337-8218-c50c7d7ba808" />

---

## What It Does

* **Smart Background Removal (Without Wrecking Inner Details)**
  * **White Background Mode (Default):** Flood-fills inward from the outer edges of the image, removing outer white and near-white backgrounds while leaving white text, highlights, or shapes *inside* your icon intact. Includes a gentle 1-pixel edge de-halo pass to soften ragged anti-aliased fringes.
  * **Auto-Detect Corner Color Mode:** Samples matching opaque corners of the image, flood-fills inward from the edges, and applies adjustable color-distance matching and edge feathering so colored backgrounds don't leave a halo.
  * **Keep Existing Transparency Mode:** Skips background removal completely and keeps your source image's alpha channel as-is when you already have a clean transparent PNG.
* **Live Dark & Light Background Previews**
  * Shows your processed icon side-by-side on both a dark background and a light background so you can spot stray edge pixels or faint halos before saving.
  * Updates live as you adjust sliders, with a **Reset** button to restore defaults anytime.
* **Auto-Cropping, Squaring & Padding**
  * Automatically trims empty transparent margins around your artwork, centers it onto a square canvas, and adds configurable padding (`0–20%`, default `4%`).
* **Proper Multi-Size `.ico` Packaging**
  * Scales cleanly across standard Windows icon sizes (`16, 24, 32, 48, 64, 128, 256` px) with high-quality bicubic resampling.
  * Encodes `16–64 px` frames as 32-bit DIB bitmaps (with a 1-bit AND transparency fallback mask) and `128–256 px` frames as PNG.
* **Built-In Quality-of-Life Features**
  * Runs on both **Windows PowerShell 5.1** (.NET Framework 4.x) and **PowerShell 7.x** (.NET 8–11+, resolving `System.Drawing` and `System.Private.Windows.GdiPlus` automatically).
  * Uses a self-contained C# imaging engine with a plain `int[]` BFS flood-fill and zero external dependencies.
  * Supports drag-and-drop, Browse / Save As dialogs, size checkboxes, and an **Open Folder** button that selects the saved `.ico` in File Explorer.

---

## Three Ways to Run

| Mode | How to Launch | Best For |
| :--- | :--- | :--- |
| **Dark-Mode GUI (Default)** | `.\Convert-ImageToIco.ps1` | Drag-and-drop conversion, tuning sliders, and checking live dark/light edge previews |
| **Browse Dialogs Only** | `.\Convert-ImageToIco.ps1 -NoGui` | Picking an input image and save path through standalone Open/Save dialogs |
| **Headless CLI** | `.\Convert-ImageToIco.ps1 -InputPath "logo.png"` | Automation, batch conversions, and quick terminal usage |

### What It Does Not Do
* **It does not open `.webp` or `.svg` files directly.** Windows GDI+ does not decode WebP or vector SVG images natively. Save WebP images as `.png` first (for example, in Paint) before converting.
* **It does not require external tools.** No ImageMagick, Python, or third-party binaries are needed.

---

## Requirements

* **Windows 10** or **Windows 11**
* **Windows PowerShell 5.1** or **PowerShell 7.x** to run `Convert-ImageToIco.ps1`
* **PowerShell 7.x (`pwsh.exe`)** on any machine running the optional compiled `.exe` / installer build

---

## Installation

### Option 1: Install from the PowerShell Gallery

```powershell
Install-Script -Name Convert-ImageToIco -Scope CurrentUser
```

Then launch it from any PowerShell terminal:

```powershell
Convert-ImageToIco
```

### Option 2: Download from GitHub

Download `Convert-ImageToIco.ps1` from the [Latest Release](https://github.com/2civics/Image-to-ICO-Converter/releases/latest/) or clone the repository:

```powershell
git clone https://github.com/2civics/Image-to-ICO-Converter.git
cd Image-to-ICO-Converter
.\Convert-ImageToIco.ps1
```

### Option 3: Windows Installer & Executable

Download the latest Windows installer (`*-Setup-*.exe`) from the **[Latest Release](https://github.com/2civics/Image-to-ICO-Converter/releases/latest/)** page.

* **Native `.exe` launcher:** Installs a Windows executable with Start Menu (and optional Desktop) shortcuts—no manual script launch needed.
* **PowerShell 7.x requirement:** Compiled launcher builds require **PowerShell 7.x**. If it isn't installed yet, the installer can prompt to install it via `winget` or the official PowerShell GitHub release.
* **Open-source transparency:** Keeps the `.ps1` source script (along with `LICENSE` and `README.md`) in the install folder (`%LOCALAPPDATA%\Programs\<AppName>`) so you can inspect or run it directly anytime.

---

## Usage & Examples

### 1. Dark-Mode GUI

Run with no arguments (or launch from Start Menu / Desktop if installed via Option 3):

```powershell
.\Convert-ImageToIco.ps1
```

Drag and drop an image anywhere onto the window (or click **Browse...**), adjust background removal or padding sliders if needed, and click **Convert to .ICO**.

### 2. Standalone Browse Dialogs (`-NoGui`)

```powershell
.\Convert-ImageToIco.ps1 -NoGui
```

### 3. Headless CLI (`-InputPath`)

Convert an image next to the original file using default settings:

```powershell
.\Convert-ImageToIco.ps1 -InputPath "C:\Path\To\Image.png"
```

Remove a solid colored background using corner auto-detection:

```powershell
.\Convert-ImageToIco.ps1 -InputPath ".\banner.jpg" -OutputPath ".\app.ico" -BackgroundMode Corner -ColorDistance 40 -FeatherRange 30
```

Convert an already-transparent PNG without cropping margins:

```powershell
.\Convert-ImageToIco.ps1 -InputPath ".\logo.png" -BackgroundMode None -NoCrop -PaddingPercent 0 -Sizes 16,32,48,256
```

---

## CLI Parameters Reference

| Parameter | Type | Default | Description |
| :--- | :--- | :--- | :--- |
| `-InputPath` | `string` | `""` | Source image path (`.png`, `.jpg`, `.jpeg`, `.bmp`, `.gif`, `.tif`, `.tiff`). Runs headless CLI mode when provided. |
| `-OutputPath` | `string` | `""` | Destination `.ico` path. Defaults to `<InputName>.ico` in the same folder as `-InputPath`. |
| `-BackgroundMode` | `White \| Corner \| None` | `White` | Removes outer white (`White`), auto-detected corner color (`Corner`), or keeps source transparency (`None`). |
| `-WhiteThreshold` | `180–255` | `235` | Minimum RGB brightness treated as white background in `White` mode. |
| `-MaxChroma` | `0–80` | `26` | Maximum color spread allowed for neutral white/gray pixels in `White` mode. |
| `-ColorDistance` | `5–120` | `36` | Color match distance from the sampled corner color in `Corner` mode. |
| `-FeatherRange` | `0–80` | `28` | Edge feather / de-halo range in `Corner` mode (`0` disables feathering). |
| `-PaddingPercent` | `0–20` | `4` | Transparent padding percentage around the centered square icon. |
| `-NoCrop` | `switch` | `$false` | Disables auto-cropping of empty transparent margins before centering. |
| `-Sizes` | `int[]` | `16,24,32,48,64,128,256` | Icon resolutions (`16–256` px) to include in the `.ico` file. |
| `-NoGui` | `switch` | `$false` | When run without `-InputPath`, skips the main window and opens standalone Open/Save dialogs. |

---

## Creating a Desktop Shortcut (Hidden Console Window)

If you prefer running the `.ps1` directly instead of using the Windows installer, launching a WPF script from a normal shortcut briefly flashes (or leaves behind) a console window unless it starts hidden. Here are two clean ways to set up a one-click shortcut:

### Method 1: Using PowerShell Desktop Shortcut Creator (GUI)

If you don't want to set shortcut flags by hand, use my [**PowerShell Desktop Shortcut Creator**](https://github.com/2civics/PowerShell-Desktop-Shortcut-Creator) — a dark-mode GUI made for creating `.lnk` desktop shortcuts with hidden console launch settings.

1. Download or install **PowerShell Desktop Shortcut Creator** from https://github.com/2civics/PowerShell-Desktop-Shortcut-Creator.
2. Browse to `Convert-ImageToIco.ps1`:
   * **PowerShell 7 Gallery install location:** `%USERPROFILE%\Documents\PowerShell\Scripts\Convert-ImageToIco.ps1`
   * **PowerShell 5.1 Gallery install location:** `%USERPROFILE%\Documents\WindowsPowerShell\Scripts\Convert-ImageToIco.ps1`
   * **Manual GitHub download:** wherever you saved `Convert-ImageToIco.ps1`
3. Pick `powershell.exe` or `pwsh.exe`, turn on the hidden console option, and save the shortcut to your Desktop.

### Method 2: Pure PowerShell Command

**For Windows PowerShell 5.1 (`powershell.exe`):**

```powershell
# Adjust $ScriptPath if you saved the script somewhere else
$ScriptPath = "$env:USERPROFILE\Documents\WindowsPowerShell\Scripts\Convert-ImageToIco.ps1"
$ShortcutPath = "$env:USERPROFILE\Desktop\Image to ICO Converter.lnk"

$WshShell = New-Object -ComObject WScript.Shell
$Shortcut = $WshShell.CreateShortcut($ShortcutPath)
$Shortcut.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$Shortcut.Arguments = "-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$ScriptPath`""
$Shortcut.WorkingDirectory = Split-Path -Path $ScriptPath -Parent
$Shortcut.WindowStyle = 7
$Shortcut.Description = "Image to Multi-Size ICO Converter"
$Shortcut.Save()
```

**For PowerShell 7 (`pwsh.exe`):**

```powershell
# Adjust $ScriptPath if you saved the script somewhere else
$ScriptPath = "$env:USERPROFILE\Documents\PowerShell\Scripts\Convert-ImageToIco.ps1"
$ShortcutPath = "$env:USERPROFILE\Desktop\Image to ICO Converter.lnk"

$WshShell = New-Object -ComObject WScript.Shell
$Shortcut = $WshShell.CreateShortcut($ShortcutPath)
$Shortcut.TargetPath = (Get-Command pwsh.exe).Source
$Shortcut.Arguments = "-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$ScriptPath`""
$Shortcut.WorkingDirectory = Split-Path -Path $ScriptPath -Parent
$Shortcut.WindowStyle = 7
$Shortcut.Description = "Image to Multi-Size ICO Converter"
$Shortcut.Save()
```

*(Setting `$Shortcut.WindowStyle = 7` launches the host minimized/hidden from Explorer so you avoid the brief console flash.)*

---

## Tips, Tricks & Troubleshooting

* **"Unsupported or unreadable image format" on WebP images:**
  WebP images are not supported directly by Windows GDI+. Open the WebP file in Paint and choose **File > Save as > PNG picture**, then convert the PNG.
* **Inner white details disappeared:**
  `White` mode protects enclosed inner whites by flood-filling only from the outer borders. If the outer background connects directly into a white shape inside your artwork, raise **White Threshold** (e.g., `245–250`) or lower **Max Chroma** so the flood-fill stops at shaded edges—or switch to **Keep existing transparency (none)** if your PNG already has a transparent background.
* **Light or colored halo around the edges on dark backgrounds:**
  Use the **Dark background** preview box to inspect edges. In `White` mode, lower **White Threshold** slightly (for example, `220–230`). In `Corner` mode, raise **Color Match Distance** or **Edge Feather / De-halo**.
* **Blocked script after downloading directly from GitHub:**
  Run `Unblock-File` on the downloaded `.ps1` before running it:
  ```powershell
  Unblock-File -Path .\Convert-ImageToIco.ps1
  ```

---

## Release Notes

### What's New in v1.0.2

- **Code signing:** Now signed with Microsoft Azure Artifact Signing (Authenticode).
- **No functional changes:** Same code and behavior as the previous version—this patch bump is strictly to ship the signed release.

### v1.0.0 - Initial Release

Initial release of `Convert-ImageToIco.ps1`, a single-file PowerShell script that turns PNG, JPG, JPEG, BMP, GIF, and TIFF images into transparent, multi-size Windows `.ico` files (16, 24, 32, 48, 64, 128, and 256 px) with no external dependencies.

* **PowerShell 5.1 and 7.x support:** Runs on both Windows PowerShell 5.1 (.NET Framework 4.x) and PowerShell 7.x (.NET 8–11+), automatically resolving the required `System.Drawing` and `System.Private.Windows.GdiPlus` references at runtime.
* **Three ways to run:**
  * Launch with no arguments for the dark-mode WPF GUI (Windows 10/11 dark title bar, Browse/Save As dialogs, drag-and-drop, size checkboxes, Reset button, Open Folder, and live side-by-side Dark/Light edge previews).
  * Pass `-NoGui` for standalone Open/Save browse dialogs.
  * Pass `-InputPath` for headless CLI conversion (`-OutputPath`, `-BackgroundMode`, `-WhiteThreshold`, `-MaxChroma`, `-ColorDistance`, `-FeatherRange`, `-PaddingPercent`, `-NoCrop`, `-Sizes`).
* **Auto STA relaunch:** Automatically relaunches itself with `-STA` when run interactively outside an STA session.
* **Three background removal modes:**
  * `White` (default): Flood-fills outer white and near-white areas while keeping inner whites intact, plus a 1-pixel de-halo pass to soften anti-alias fringes.
  * `Corner`: Samples matching opaque corners and flood-fills outward with adjustable color distance and edge feathering.
  * `None`: Leaves existing alpha transparency as is.
* **Cropping, resizing, and ICO encoding:** Auto-crops transparent margins, centers onto a square canvas with configurable padding (0–20%, default 4%), and scales with high-quality bicubic resampling. Stores 16–64 px frames as 32-bit DIB (with a 1-bit AND transparency fallback mask) and 128–256 px frames as PNG.
* **Self-contained C# imaging engine:** Uses a plain `int[]` BFS flood-fill with no `System.Collections.Generic` dependency inside the embedded C# code.
* **Notes:** WebP images are not supported directly; save them as PNG first (for example, in Paint) before converting.

---

## License

Licensed under the [MIT License](LICENSE) — Copyright (c) 2026 Danny Wareham (`waresoft` / `2civics`).