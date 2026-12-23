<#PSScriptInfo

.VERSION 1.0.1

.GUID 463d64a6-4f98-4382-992b-6d229ddc6f7a

.AUTHOR waresoft

.COMPANYNAME waresoft

.COPYRIGHT Licensed under the MIT License — Copyright (c) 2026 Danny Wareham (waresoft / 2civics)

.TAGS Windows Icon ICO PNG JPG Converter Image Transparency BackgroundRemoval WPF GUI CLI

.LICENSEURI https://opensource.org/licenses/MIT

.PROJECTURI https://github.com/2civics/Image-to-ICO-Converter

.RELEASENOTES
v1.0.1
Now signed with Microsoft Azure Artifact Signing (Authenticode). No functional changes from the previous version.

v1.0.0 - Initial Release
Single-file PowerShell script that converts PNG, JPG, JPEG, BMP, GIF, and TIFF images into transparent, multi-size Windows .ico files (16-256 px) with no external dependencies.
- Runs on Windows PowerShell 5.1 (.NET Framework 4.x) and PowerShell 7.x (.NET 8-11+), auto-resolving System.Drawing and System.Private.Windows.GdiPlus references.
- Three modes: dark-mode WPF GUI (drag-and-drop, Browse/Save As, size checkboxes, Reset, Open Folder, live Dark/Light edge previews), standalone browse dialogs (-NoGui), and headless CLI (-InputPath).
- Auto-relaunches with -STA when run interactively outside an STA session.
- Three background removal modes: White (keeps inner whites, 1 px de-halo), Corner (samples matching corners with distance and feathering), and None (preserves alpha).
- Auto-crops transparent margins, centers with configurable padding (0-20%, default 4%), and encodes 16-64 px as 32-bit DIB (with 1-bit AND fallback) and 128-256 px as PNG.
- Uses a self-contained C# imaging engine with an int[] BFS flood-fill (no System.Collections.Generic dependency).
- Note: WebP isn't supported directly; save WebP files as PNG first (for example, in Paint).

#>

#Requires -Version 5.1

<#
.SYNOPSIS
    Converts images (PNG, JPG, BMP, GIF, TIFF) into transparent, multi-size Windows .ico files.
.DESCRIPTION
    Turn PNG, JPG, BMP, GIF, or TIFF images into transparent, multi-size Windows .ico files (16-256 px). Strips outer white (leaving inner whites intact) or corner backgrounds, auto-crops, and centers your icon. Run the dark-mode drag-and-drop GUI with live dark/light previews, standalone browse dialogs, or headless CLI on PowerShell 5.1 and 7.x.




.EXAMPLE
    .\Convert-ImageToIco.ps1
.EXAMPLE
    .\Convert-ImageToIco.ps1 -NoGui
.EXAMPLE
    .\Convert-ImageToIco.ps1 -InputPath "C:\Path\To\Image.png" -BackgroundMode White -WhiteThreshold 235
#>

[CmdletBinding()]
param(
    [string]$InputPath = '',

    [string]$OutputPath = '',

    [ValidateSet('White', 'Corner', 'None')]
    [string]$BackgroundMode = 'White',

    [ValidateRange(180, 255)]
    [int]$WhiteThreshold = 235,

    [ValidateRange(0, 80)]
    [int]$MaxChroma = 26,

    [ValidateRange(5, 120)]
    [int]$ColorDistance = 36,

    [ValidateRange(0, 80)]
    [int]$FeatherRange = 28,

    [ValidateRange(0, 20)]
    [int]$PaddingPercent = 4,

    [switch]$NoCrop,

    [string[]]$Sizes = @('16', '24', '32', '48', '64', '128', '256'),

    [switch]$NoGui
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:UseInteractiveUi = [string]::IsNullOrWhiteSpace($InputPath)

# Load System.Drawing (and WPF when running interactively)
Add-Type -AssemblyName System.Drawing
if ($script:UseInteractiveUi) {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
}

# Pure C# 5 imaging engine (no Queue<T> or System.Collections.Generic dependency)
$script:ConverterSource = @'
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;

namespace UniversalIcoTool
{
    public static class IcoEngine
    {
        public static byte[] BuildPreviewPng(
            byte[] sourceBytes,
            string bgMode,
            int whiteThreshold,
            int maxChroma,
            int colorDistance,
            int featherRange,
            int paddingPercent,
            bool autoCrop,
            int previewSize)
        {
            using (Bitmap master = BuildMasterBitmap(
                sourceBytes, bgMode, whiteThreshold, maxChroma,
                colorDistance, featherRange, paddingPercent, autoCrop))
            {
                if (previewSize < 16) previewSize = 16;
                using (Bitmap preview = ResizeSquare(master, previewSize))
                {
                    return EncodePng(preview);
                }
            }
        }

        public static void ConvertBytesToIco(
            byte[] sourceBytes,
            string outputPath,
            string bgMode,
            int whiteThreshold,
            int maxChroma,
            int colorDistance,
            int featherRange,
            int paddingPercent,
            bool autoCrop,
            int[] sizes)
        {
            if (sizes == null || sizes.Length == 0)
            {
                sizes = new int[] { 16, 24, 32, 48, 64, 128, 256 };
            }

            using (Bitmap master = BuildMasterBitmap(
                sourceBytes, bgMode, whiteThreshold, maxChroma,
                colorDistance, featherRange, paddingPercent, autoCrop))
            {
                byte[][] payloads = new byte[sizes.Length][];
                for (int i = 0; i < sizes.Length; i++)
                {
                    int sz = sizes[i];
                    if (sz < 16) sz = 16;
                    if (sz > 256) sz = 256;
                    sizes[i] = sz;

                    using (Bitmap resized = ResizeSquare(master, sz))
                    {
                        if (sz <= 64)
                        {
                            payloads[i] = EncodeDib(resized);
                        }
                        else
                        {
                            payloads[i] = EncodePng(resized);
                        }
                    }
                }

                string outDir = Path.GetDirectoryName(outputPath);
                if (!string.IsNullOrEmpty(outDir) && !Directory.Exists(outDir))
                {
                    Directory.CreateDirectory(outDir);
                }

                WriteIco(outputPath, sizes, payloads);
            }
        }

        public static void ConvertFileToIco(
            string inputPath,
            string outputPath,
            string bgMode,
            int whiteThreshold,
            int maxChroma,
            int colorDistance,
            int featherRange,
            int paddingPercent,
            bool autoCrop,
            int[] sizes)
        {
            byte[] sourceBytes = File.ReadAllBytes(inputPath);
            ConvertBytesToIco(
                sourceBytes, outputPath, bgMode, whiteThreshold, maxChroma,
                colorDistance, featherRange, paddingPercent, autoCrop, sizes);
        }

        private static Bitmap BuildMasterBitmap(
            byte[] sourceBytes,
            string bgMode,
            int whiteThreshold,
            int maxChroma,
            int colorDistance,
            int featherRange,
            int paddingPercent,
            bool autoCrop)
        {
            Bitmap work = null;
            try
            {
                using (MemoryStream ms = new MemoryStream(sourceBytes, false))
                using (Image srcImg = Image.FromStream(ms, false, true))
                {
                    work = new Bitmap(srcImg.Width, srcImg.Height, PixelFormat.Format32bppArgb);
                    using (Graphics g = Graphics.FromImage(work))
                    {
                        g.Clear(Color.Transparent);
                        g.DrawImage(srcImg, 0, 0, srcImg.Width, srcImg.Height);
                    }
                }

                if (string.Equals(bgMode, "White", StringComparison.OrdinalIgnoreCase))
                {
                    RemoveOuterWhiteBackground(work, whiteThreshold, maxChroma);
                }
                else if (string.Equals(bgMode, "Corner", StringComparison.OrdinalIgnoreCase))
                {
                    RemoveOuterCornerColorBackground(work, colorDistance, featherRange);
                }

                return BuildSquareMaster(work, paddingPercent, autoCrop);
            }
            finally
            {
                if (work != null) work.Dispose();
            }
        }

        private static bool IsWhiteBgPixel(byte[] pixels, int offset, int threshold, int maxChroma)
        {
            byte b = pixels[offset];
            byte g = pixels[offset + 1];
            byte r = pixels[offset + 2];
            byte a = pixels[offset + 3];

            if (a < 15) return true;

            int maxC = r;
            if (g > maxC) maxC = g;
            if (b > maxC) maxC = b;

            int minC = r;
            if (g < minC) minC = g;
            if (b < minC) minC = b;

            return (minC >= threshold) && ((maxC - minC) <= maxChroma);
        }

        private static double ColorDist(int r1, int g1, int b1, int r2, int g2, int b2)
        {
            int dr = r1 - r2;
            int dg = g1 - g2;
            int db = b1 - b2;
            return Math.Sqrt((double)(dr * dr + dg * dg + db * db));
        }

        private static bool IsCornerBgPixel(
            byte[] pixels, int offset, int bgR, int bgG, int bgB, int maxDistance)
        {
            byte b = pixels[offset];
            byte g = pixels[offset + 1];
            byte r = pixels[offset + 2];
            byte a = pixels[offset + 3];

            if (a < 15) return true;
            return ColorDist(r, g, b, bgR, bgG, bgB) <= (double)maxDistance;
        }

        private static void RemoveOuterWhiteBackground(Bitmap bmp, int threshold, int maxChroma)
        {
            int w = bmp.Width;
            int h = bmp.Height;
            Rectangle rect = new Rectangle(0, 0, w, h);
            BitmapData data = bmp.LockBits(rect, ImageLockMode.ReadWrite, PixelFormat.Format32bppArgb);
            try
            {
                int stride = data.Stride;
                int totalBytes = stride * h;
                byte[] pixels = new byte[totalBytes];
                Marshal.Copy(data.Scan0, pixels, 0, totalBytes);

                int pixelCount = w * h;
                bool[] isBg = new bool[pixelCount];
                int[] queue = new int[pixelCount];
                int head = 0;
                int tail = 0;

                for (int x = 0; x < w; x++)
                {
                    TryEnqueueWhite(pixels, stride, w, x, 0, threshold, maxChroma, isBg, queue, ref tail);
                    TryEnqueueWhite(pixels, stride, w, x, h - 1, threshold, maxChroma, isBg, queue, ref tail);
                }
                for (int y = 1; y < h - 1; y++)
                {
                    TryEnqueueWhite(pixels, stride, w, 0, y, threshold, maxChroma, isBg, queue, ref tail);
                    TryEnqueueWhite(pixels, stride, w, w - 1, y, threshold, maxChroma, isBg, queue, ref tail);
                }

                while (head < tail)
                {
                    int idx = queue[head++];
                    int cx = idx % w;
                    int cy = idx / w;

                    if (cx > 0)     TryEnqueueWhite(pixels, stride, w, cx - 1, cy, threshold, maxChroma, isBg, queue, ref tail);
                    if (cx < w - 1) TryEnqueueWhite(pixels, stride, w, cx + 1, cy, threshold, maxChroma, isBg, queue, ref tail);
                    if (cy > 0)     TryEnqueueWhite(pixels, stride, w, cx, cy - 1, threshold, maxChroma, isBg, queue, ref tail);
                    if (cy < h - 1) TryEnqueueWhite(pixels, stride, w, cx, cy + 1, threshold, maxChroma, isBg, queue, ref tail);
                }

                for (int y = 0; y < h; y++)
                {
                    int rowStart = y * stride;
                    int idxRow = y * w;
                    for (int x = 0; x < w; x++)
                    {
                        if (isBg[idxRow + x])
                        {
                            pixels[rowStart + (x * 4) + 3] = 0;
                        }
                    }
                }

                // Gentle 1-pixel de-halo pass to soften white anti-alias fringes
                int featherMin = Math.Max(150, threshold - 35);
                if (featherMin < 255)
                {
                    int featherChroma = maxChroma + 18;
                    for (int y = 0; y < h; y++)
                    {
                        int rowStart = y * stride;
                        int idxRow = y * w;
                        for (int x = 0; x < w; x++)
                        {
                            int idx = idxRow + x;
                            if (isBg[idx]) continue;

                            bool touchesBg =
                                (x > 0 && isBg[idx - 1]) ||
                                (x < w - 1 && isBg[idx + 1]) ||
                                (y > 0 && isBg[idx - w]) ||
                                (y < h - 1 && isBg[idx + w]);

                            if (!touchesBg) continue;

                            int off = rowStart + (x * 4);
                            int b = pixels[off];
                            int g = pixels[off + 1];
                            int r = pixels[off + 2];
                            int a = pixels[off + 3];
                            if (a == 0) continue;

                            int maxC = Math.Max(r, Math.Max(g, b));
                            int minC = Math.Min(r, Math.Min(g, b));
                            int chroma = maxC - minC;

                            if (minC >= featherMin && chroma <= featherChroma)
                            {
                                double t = (double)(255 - minC) / (double)(255 - featherMin);
                                if (t < 0.0) t = 0.0;
                                if (t > 1.0) t = 1.0;

                                int newA = (int)Math.Round(a * t);
                                if (newA < 8 || t < 0.08)
                                {
                                    pixels[off + 3] = 0;
                                }
                                else
                                {
                                    double nr = (r - 255.0 * (1.0 - t)) / t;
                                    double ng = (g - 255.0 * (1.0 - t)) / t;
                                    double nb = (b - 255.0 * (1.0 - t)) / t;
                                    pixels[off]     = ClampByte(nb);
                                    pixels[off + 1] = ClampByte(ng);
                                    pixels[off + 2] = ClampByte(nr);
                                    pixels[off + 3] = (byte)newA;
                                }
                            }
                        }
                    }
                }

                Marshal.Copy(pixels, 0, data.Scan0, totalBytes);
            }
            finally
            {
                bmp.UnlockBits(data);
            }
        }

        private static void RemoveOuterCornerColorBackground(Bitmap bmp, int maxDistance, int featherRange)
        {
            int w = bmp.Width;
            int h = bmp.Height;
            Rectangle rect = new Rectangle(0, 0, w, h);
            BitmapData data = bmp.LockBits(rect, ImageLockMode.ReadWrite, PixelFormat.Format32bppArgb);
            try
            {
                int stride = data.Stride;
                int totalBytes = stride * h;
                byte[] pixels = new byte[totalBytes];
                Marshal.Copy(data.Scan0, pixels, 0, totalBytes);

                // Sample 4 corners; average those that are opaque and agree with top-left
                int[] cornerX = new int[] { 0, w - 1, 0, w - 1 };
                int[] cornerY = new int[] { 0, 0, h - 1, h - 1 };
                int bgR = 0, bgG = 0, bgB = 0, sampleCount = 0;
                int refR = 0, refG = 0, refB = 0;
                bool hasRef = false;

                for (int i = 0; i < 4; i++)
                {
                    int off = (cornerY[i] * stride) + (cornerX[i] * 4);
                    int a = pixels[off + 3];
                    if (a < 15) continue;
                    int cr = pixels[off + 2];
                    int cg = pixels[off + 1];
                    int cb = pixels[off];
                    if (!hasRef)
                    {
                        refR = cr; refG = cg; refB = cb;
                        hasRef = true;
                        bgR += cr; bgG += cg; bgB += cb;
                        sampleCount++;
                    }
                    else if (ColorDist(cr, cg, cb, refR, refG, refB) <= 30.0)
                    {
                        bgR += cr; bgG += cg; bgB += cb;
                        sampleCount++;
                    }
                }

                if (sampleCount == 0)
                {
                    // All corners already transparent; nothing to remove
                    return;
                }

                bgR = (int)Math.Round((double)bgR / sampleCount);
                bgG = (int)Math.Round((double)bgG / sampleCount);
                bgB = (int)Math.Round((double)bgB / sampleCount);

                int pixelCount = w * h;
                bool[] isBg = new bool[pixelCount];
                int[] queue = new int[pixelCount];
                int head = 0;
                int tail = 0;

                for (int x = 0; x < w; x++)
                {
                    TryEnqueueCorner(pixels, stride, w, x, 0, bgR, bgG, bgB, maxDistance, isBg, queue, ref tail);
                    TryEnqueueCorner(pixels, stride, w, x, h - 1, bgR, bgG, bgB, maxDistance, isBg, queue, ref tail);
                }
                for (int y = 1; y < h - 1; y++)
                {
                    TryEnqueueCorner(pixels, stride, w, 0, y, bgR, bgG, bgB, maxDistance, isBg, queue, ref tail);
                    TryEnqueueCorner(pixels, stride, w, w - 1, y, bgR, bgG, bgB, maxDistance, isBg, queue, ref tail);
                }

                while (head < tail)
                {
                    int idx = queue[head++];
                    int cx = idx % w;
                    int cy = idx / w;

                    if (cx > 0)     TryEnqueueCorner(pixels, stride, w, cx - 1, cy, bgR, bgG, bgB, maxDistance, isBg, queue, ref tail);
                    if (cx < w - 1) TryEnqueueCorner(pixels, stride, w, cx + 1, cy, bgR, bgG, bgB, maxDistance, isBg, queue, ref tail);
                    if (cy > 0)     TryEnqueueCorner(pixels, stride, w, cx, cy - 1, bgR, bgG, bgB, maxDistance, isBg, queue, ref tail);
                    if (cy < h - 1) TryEnqueueCorner(pixels, stride, w, cx, cy + 1, bgR, bgG, bgB, maxDistance, isBg, queue, ref tail);
                }

                for (int y = 0; y < h; y++)
                {
                    int rowStart = y * stride;
                    int idxRow = y * w;
                    for (int x = 0; x < w; x++)
                    {
                        if (isBg[idxRow + x])
                        {
                            pixels[rowStart + (x * 4) + 3] = 0;
                        }
                    }
                }

                if (featherRange > 0)
                {
                    double inner = maxDistance * 0.7;
                    double outer = maxDistance + featherRange;
                    double span = outer - inner;
                    if (span > 0.0)
                    {
                        for (int y = 0; y < h; y++)
                        {
                            int rowStart = y * stride;
                            int idxRow = y * w;
                            for (int x = 0; x < w; x++)
                            {
                                int idx = idxRow + x;
                                if (isBg[idx]) continue;

                                bool touchesBg =
                                    (x > 0 && isBg[idx - 1]) ||
                                    (x < w - 1 && isBg[idx + 1]) ||
                                    (y > 0 && isBg[idx - w]) ||
                                    (y < h - 1 && isBg[idx + w]);

                                if (!touchesBg) continue;

                                int off = rowStart + (x * 4);
                                int b = pixels[off];
                                int g = pixels[off + 1];
                                int r = pixels[off + 2];
                                int a = pixels[off + 3];
                                if (a == 0) continue;

                                double dist = ColorDist(r, g, b, bgR, bgG, bgB);
                                if (dist < outer)
                                {
                                    double t = (dist - inner) / span;
                                    if (t < 0.0) t = 0.0;
                                    if (t > 1.0) t = 1.0;

                                    int newA = (int)Math.Round(a * t);
                                    if (newA < 8 || t < 0.08)
                                    {
                                        pixels[off + 3] = 0;
                                    }
                                    else
                                    {
                                        double nr = (r - bgR * (1.0 - t)) / t;
                                        double ng = (g - bgG * (1.0 - t)) / t;
                                        double nb = (b - bgB * (1.0 - t)) / t;
                                        pixels[off]     = ClampByte(nb);
                                        pixels[off + 1] = ClampByte(ng);
                                        pixels[off + 2] = ClampByte(nr);
                                        pixels[off + 3] = (byte)newA;
                                    }
                                }
                            }
                        }
                    }
                }

                Marshal.Copy(pixels, 0, data.Scan0, totalBytes);
            }
            finally
            {
                bmp.UnlockBits(data);
            }
        }

        private static void TryEnqueueWhite(
            byte[] pixels, int stride, int w, int x, int y,
            int threshold, int maxChroma, bool[] isBg, int[] queue, ref int tail)
        {
            int idx = (y * w) + x;
            if (isBg[idx]) return;
            int offset = (y * stride) + (x * 4);
            if (IsWhiteBgPixel(pixels, offset, threshold, maxChroma))
            {
                isBg[idx] = true;
                queue[tail++] = idx;
            }
        }

        private static void TryEnqueueCorner(
            byte[] pixels, int stride, int w, int x, int y,
            int bgR, int bgG, int bgB, int maxDistance, bool[] isBg, int[] queue, ref int tail)
        {
            int idx = (y * w) + x;
            if (isBg[idx]) return;
            int offset = (y * stride) + (x * 4);
            if (IsCornerBgPixel(pixels, offset, bgR, bgG, bgB, maxDistance))
            {
                isBg[idx] = true;
                queue[tail++] = idx;
            }
        }

        private static byte ClampByte(double val)
        {
            if (val < 0.0) return 0;
            if (val > 255.0) return 255;
            return (byte)Math.Round(val);
        }

        private static Bitmap BuildSquareMaster(Bitmap src, int paddingPercent, bool autoCrop)
        {
            int w = src.Width;
            int h = src.Height;
            int minX = 0;
            int minY = 0;
            int maxX = w - 1;
            int maxY = h - 1;

            if (autoCrop)
            {
                int foundMinX = w;
                int foundMinY = h;
                int foundMaxX = -1;
                int foundMaxY = -1;

                BitmapData data = src.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
                try
                {
                    int stride = data.Stride;
                    byte[] pixels = new byte[stride * h];
                    Marshal.Copy(data.Scan0, pixels, 0, pixels.Length);

                    for (int y = 0; y < h; y++)
                    {
                        int row = y * stride;
                        for (int x = 0; x < w; x++)
                        {
                            if (pixels[row + (x * 4) + 3] > 12)
                            {
                                if (x < foundMinX) foundMinX = x;
                                if (x > foundMaxX) foundMaxX = x;
                                if (y < foundMinY) foundMinY = y;
                                if (y > foundMaxY) foundMaxY = y;
                            }
                        }
                    }
                }
                finally
                {
                    src.UnlockBits(data);
                }

                if (foundMaxX >= foundMinX && foundMaxY >= foundMinY)
                {
                    minX = foundMinX;
                    minY = foundMinY;
                    maxX = foundMaxX;
                    maxY = foundMaxY;
                }
                else
                {
                    // Image is completely transparent after background removal
                    Bitmap emptyCanvas = new Bitmap(64, 64, PixelFormat.Format32bppArgb);
                    using (Graphics g = Graphics.FromImage(emptyCanvas))
                    {
                        g.Clear(Color.Transparent);
                    }
                    return emptyCanvas;
                }
            }

            int cropW = (maxX - minX) + 1;
            int cropH = (maxY - minY) + 1;
            int baseSide = Math.Max(cropW, cropH);
            int side = (int)Math.Ceiling(baseSide * (1.0 + (2.0 * paddingPercent / 100.0)));
            if (side < 1) side = 1;

            int dstX = (side - cropW) / 2;
            int dstY = (side - cropH) / 2;

            Bitmap canvas = new Bitmap(side, side, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(canvas))
            {
                g.Clear(Color.Transparent);
                g.CompositingMode = CompositingMode.SourceOver;
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.SmoothingMode = SmoothingMode.HighQuality;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.DrawImage(
                    src,
                    new Rectangle(dstX, dstY, cropW, cropH),
                    new Rectangle(minX, minY, cropW, cropH),
                    GraphicsUnit.Pixel);
            }
            return canvas;
        }

        private static Bitmap ResizeSquare(Bitmap master, int size)
        {
            Bitmap target = new Bitmap(size, size, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(target))
            using (ImageAttributes attrs = new ImageAttributes())
            {
                attrs.SetWrapMode(WrapMode.TileFlipXY);
                g.Clear(Color.Transparent);
                g.CompositingQuality = CompositingQuality.HighQuality;
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.SmoothingMode = SmoothingMode.HighQuality;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.DrawImage(
                    master,
                    new Rectangle(0, 0, size, size),
                    0, 0, master.Width, master.Height,
                    GraphicsUnit.Pixel,
                    attrs);
            }
            return target;
        }

        private static byte[] EncodePng(Bitmap bmp)
        {
            using (MemoryStream ms = new MemoryStream())
            {
                bmp.Save(ms, ImageFormat.Png);
                return ms.ToArray();
            }
        }

        private static byte[] EncodeDib(Bitmap bmp)
        {
            int w = bmp.Width;
            int h = bmp.Height;
            int xorBytes = w * h * 4;
            int andStride = ((w + 31) / 32) * 4;
            int andBytes = andStride * h;

            BitmapData data = bmp.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            try
            {
                int stride = data.Stride;
                byte[] pixels = new byte[stride * h];
                Marshal.Copy(data.Scan0, pixels, 0, pixels.Length);

                using (MemoryStream ms = new MemoryStream())
                using (BinaryWriter bw = new BinaryWriter(ms))
                {
                    // BITMAPINFOHEADER (40 bytes)
                    bw.Write((uint)40);
                    bw.Write((int)w);
                    bw.Write((int)(h * 2));
                    bw.Write((ushort)1);
                    bw.Write((ushort)32);
                    bw.Write((uint)0);
                    bw.Write((uint)(xorBytes + andBytes));
                    bw.Write((int)0);
                    bw.Write((int)0);
                    bw.Write((uint)0);
                    bw.Write((uint)0);

                    // XOR mask (bottom-up 32-bit BGRA)
                    for (int y = h - 1; y >= 0; y--)
                    {
                        bw.Write(pixels, y * stride, w * 4);
                    }

                    // AND mask (bottom-up 1-bit transparency fallback)
                    byte[] rowMask = new byte[andStride];
                    for (int y = h - 1; y >= 0; y--)
                    {
                        Array.Clear(rowMask, 0, andStride);
                        int rowOffset = y * stride;
                        for (int x = 0; x < w; x++)
                        {
                            if (pixels[rowOffset + (x * 4) + 3] == 0)
                            {
                                rowMask[x >> 3] |= (byte)(1 << (7 - (x & 7)));
                            }
                        }
                        bw.Write(rowMask);
                    }

                    return ms.ToArray();
                }
            }
            finally
            {
                bmp.UnlockBits(data);
            }
        }

        private static void WriteIco(string outputPath, int[] sizes, byte[][] payloads)
        {
            using (FileStream fs = new FileStream(outputPath, FileMode.Create, FileAccess.Write, FileShare.None))
            using (BinaryWriter bw = new BinaryWriter(fs))
            {
                // ICONDIR header
                bw.Write((ushort)0);
                bw.Write((ushort)1);
                bw.Write((ushort)sizes.Length);

                uint offset = (uint)(6 + (16 * sizes.Length));
                for (int i = 0; i < sizes.Length; i++)
                {
                    byte dim = (sizes[i] >= 256) ? (byte)0 : (byte)sizes[i];
                    bw.Write(dim);
                    bw.Write(dim);
                    bw.Write((byte)0);
                    bw.Write((byte)0);
                    bw.Write((ushort)1);
                    bw.Write((ushort)32);
                    bw.Write((uint)payloads[i].Length);
                    bw.Write(offset);
                    offset += (uint)payloads[i].Length;
                }

                for (int i = 0; i < payloads.Length; i++)
                {
                    bw.Write(payloads[i]);
                }
            }
        }
    }
}
'@

# Compile C# engine cleanly on both Windows PowerShell 5.1 and PowerShell 7.x (.NET 8-11+)
if (-not ([System.Management.Automation.PSTypeName]'UniversalIcoTool.IcoEngine').Type) {
    if ($PSVersionTable.PSEdition -eq 'Core') {
        $visited = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        $pending = New-Object 'System.Collections.Generic.List[System.Reflection.Assembly]'
        foreach ($seedType in @(
            [System.Drawing.Bitmap],
            [System.Drawing.Image],
            [System.Drawing.Rectangle],
            [System.Drawing.Color],
            [System.Drawing.Graphics],
            [System.Drawing.Imaging.BitmapData],
            [System.Drawing.Drawing2D.WrapMode],
            [System.Drawing.Imaging.ImageAttributes],
            [System.IO.FileStream],
            [System.IO.BinaryWriter],
            [System.IO.Directory],
            [System.Runtime.InteropServices.Marshal]
        )) {
            if ($null -ne $seedType -and $null -ne $seedType.Assembly) {
                [void]$pending.Add($seedType.Assembly)
            }
        }

        $refList = New-Object 'System.Collections.Generic.List[string]'
        $i = 0
        while ($i -lt $pending.Count) {
            $asm = $pending[$i]
            $i++
            if ($null -eq $asm -or $asm.IsDynamic) { continue }
            $asmName = $asm.GetName().Name
            if ($asmName -in @('System.Private.CoreLib', 'mscorlib', 'netstandard')) { continue }
            if (-not $visited.Add($asmName)) { continue }

            $loc = $asm.Location
            if (-not [string]::IsNullOrWhiteSpace($loc) -and (Test-Path -LiteralPath $loc -PathType Leaf)) {
                [void]$refList.Add($loc)
            }

            foreach ($dep in $asm.GetReferencedAssemblies()) {
                if ($dep.Name -match '^(System\.Private\.Windows|System\.Drawing|System\.ComponentModel|System\.Runtime\.InteropServices|System\.IO\.FileSystem|System\.Numerics\.Vectors|Microsoft\.Win32\.Primitives)') {
                    try {
                        $depAsm = [System.Reflection.Assembly]::Load($dep)
                        if ($null -ne $depAsm) { [void]$pending.Add($depAsm) }
                    }
                    catch { }
                }
            }
        }

        # Safety check: include any sibling System.Private.Windows*.dll beside System.Drawing.Common.dll
        $drawingDir = Split-Path -Parent ([System.Drawing.Bitmap].Assembly.Location)
        if (-not [string]::IsNullOrWhiteSpace($drawingDir) -and (Test-Path -LiteralPath $drawingDir -PathType Container)) {
            Get-ChildItem -LiteralPath $drawingDir -Filter 'System.Private.Windows*.dll' -ErrorAction SilentlyContinue | ForEach-Object {
                $sName = [System.IO.Path]::GetFileNameWithoutExtension($_.Name)
                if ($visited.Add($sName)) { [void]$refList.Add($_.FullName) }
            }
        }

        $refs = @($refList | Select-Object -Unique)
        Add-Type -ReferencedAssemblies $refs -TypeDefinition $script:ConverterSource
    }
    else {
        Add-Type -ReferencedAssemblies @('System.Drawing') -TypeDefinition $script:ConverterSource
    }
}

function Get-ValidatedSizes {
    param([string[]]$InputSizes)
    $parsed = New-Object System.Collections.Generic.List[int]
    foreach ($entry in @($InputSizes)) {
        if ([string]::IsNullOrWhiteSpace($entry)) { continue }
        foreach ($tok in ($entry -split '[,\s;]+')) {
            $n = 0
            if ([int]::TryParse($tok.Trim(), [ref]$n) -and $n -ge 16 -and $n -le 256) {
                [void]$parsed.Add($n)
            }
        }
    }
    $clean = @($parsed | Sort-Object -Unique)
    if ($clean.Count -eq 0) {
        return ,([int[]]@(16, 24, 32, 48, 64, 128, 256))
    }
    return ,([int[]]$clean)
}

function Get-DefaultOutputPath {
    param([Parameter(Mandatory)][string]$SourcePath)
    $dir  = Split-Path -Parent $SourcePath
    $base = [System.IO.Path]::GetFileNameWithoutExtension($SourcePath)
    return (Join-Path $dir "$base.ico")
}

# ==============================================================================
# MODE 1: HEADLESS CLI (when -InputPath is provided)
# ==============================================================================
if (-not [string]::IsNullOrWhiteSpace($InputPath)) {
    $resolvedIn = (Resolve-Path -LiteralPath $InputPath -ErrorAction Stop).ProviderPath
    $finalOut = if ([string]::IsNullOrWhiteSpace($OutputPath)) {
        Get-DefaultOutputPath -SourcePath $resolvedIn
    }
    else {
        $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
    }
    $validSizes = Get-ValidatedSizes -InputSizes $Sizes

    [UniversalIcoTool.IcoEngine]::ConvertFileToIco(
        $resolvedIn,
        $finalOut,
        $BackgroundMode,
        $WhiteThreshold,
        $MaxChroma,
        $ColorDistance,
        $FeatherRange,
        $PaddingPercent,
        (-not [bool]$NoCrop),
        $validSizes
    )

    $fi = Get-Item -LiteralPath $finalOut
    Write-Host ("Created multi-size icon: {0} ({1:N1} KB | Sizes: {2})" -f $fi.FullName, ($fi.Length / 1KB), ($validSizes -join ', ')) -ForegroundColor Green
    return
}

# ==============================================================================
# MODE 2: BROWSE-DIALOG ONLY (when -NoGui is passed with no -InputPath)
# ==============================================================================
$InteractiveScript = {
    param([hashtable]$UiCfg)

    Set-StrictMode -Version Latest
    $ErrorActionPreference = 'Stop'

    Add-Type -AssemblyName System.Drawing, PresentationFramework, PresentationCore, WindowsBase

    $NoGui          = [bool]$UiCfg.NoGui
    $BackgroundMode = [string]$UiCfg.BackgroundMode
    $WhiteThreshold = [int]$UiCfg.WhiteThreshold
    $MaxChroma      = [int]$UiCfg.MaxChroma
    $ColorDistance  = [int]$UiCfg.ColorDistance
    $FeatherRange   = [int]$UiCfg.FeatherRange
    $PaddingPercent = [int]$UiCfg.PaddingPercent
    $NoCrop         = [bool]$UiCfg.NoCrop
    $Sizes          = [int[]]$UiCfg.Sizes

function Show-OpenImageDialog {
    param(
        [string]$InitialDir = '',
        [System.Windows.Window]$Owner = $null
    )
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Title = 'Select Source Image to Convert'
    $dlg.Filter = 'Supported Images (*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.tif;*.tiff)|*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.tif;*.tiff|PNG Images (*.png)|*.png|All Files (*.*)|*.*'
    $dlg.CheckFileExists = $true
    if (-not [string]::IsNullOrWhiteSpace($InitialDir) -and (Test-Path -LiteralPath $InitialDir -PathType Container)) {
        $dlg.InitialDirectory = $InitialDir
    }
    $res = if ($null -ne $Owner) { $dlg.ShowDialog($Owner) } else { $dlg.ShowDialog() }
    if ($res -eq $true) { return $dlg.FileName }
    return $null
}

function Show-SaveIconDialog {
    param(
        [string]$InitialDir = '',
        [string]$DefaultFileName = 'icon.ico',
        [System.Windows.Window]$Owner = $null
    )
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Title = 'Save Windows Icon As'
    $dlg.Filter = 'Windows Icon (*.ico)|*.ico|All Files (*.*)|*.*'
    $dlg.DefaultExt = '.ico'
    $dlg.AddExtension = $true
    $dlg.FileName = $DefaultFileName
    if (-not [string]::IsNullOrWhiteSpace($InitialDir) -and (Test-Path -LiteralPath $InitialDir -PathType Container)) {
        $dlg.InitialDirectory = $InitialDir
    }
    $res = if ($null -ne $Owner) { $dlg.ShowDialog($Owner) } else { $dlg.ShowDialog() }
    if ($res -eq $true) { return $dlg.FileName }
    return $null
}

function Get-DefaultOutputPath {
    param([Parameter(Mandatory)][string]$SourcePath)
    $dir  = Split-Path -Parent $SourcePath
    $base = [System.IO.Path]::GetFileNameWithoutExtension($SourcePath)
    return (Join-Path $dir "$base.ico")
}
if ($NoGui) {
    $pickedIn = Show-OpenImageDialog
    if ([string]::IsNullOrWhiteSpace($pickedIn)) { return }

    $defOutDir  = Split-Path -Parent $pickedIn
    $defOutName = ([System.IO.Path]::GetFileNameWithoutExtension($pickedIn)) + '.ico'
    $pickedOut  = Show-SaveIconDialog -InitialDir $defOutDir -DefaultFileName $defOutName
    if ([string]::IsNullOrWhiteSpace($pickedOut)) { return }

    $validSizes = [int[]]$Sizes
    [UniversalIcoTool.IcoEngine]::ConvertFileToIco(
        $pickedIn,
        $pickedOut,
        $BackgroundMode,
        $WhiteThreshold,
        $MaxChroma,
        $ColorDistance,
        $FeatherRange,
        $PaddingPercent,
        (-not [bool]$NoCrop),
        $validSizes
    )

    $fi = Get-Item -LiteralPath $pickedOut
    Write-Host ("Created multi-size icon: {0} ({1:N1} KB | Sizes: {2})" -f $fi.FullName, ($fi.Length / 1KB), ($validSizes -join ', ')) -ForegroundColor Green
    return
}

# ==============================================================================
# MODE 3: INTERACTIVE DARK-MODE WPF GUI (default when launched with no arguments)
# ==============================================================================
if (-not ([System.Management.Automation.PSTypeName]'UniversalIcoTool.DwmNative').Type) {
    Add-Type -Namespace 'UniversalIcoTool' -Name 'DwmNative' -MemberDefinition @'
        [System.Runtime.InteropServices.DllImport("dwmapi.dll")]
        public static extern int DwmSetWindowAttribute(System.IntPtr hwnd, int attr, ref int attrValue, int attrSize);
'@
}

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Image to Multi-Size ICO Converter"
        Width="780" Height="640" MinWidth="700" MinHeight="580"
        WindowStartupLocation="CenterScreen"
        AllowDrop="True"
        Background="#111318" Foreground="#E6EDF3"
        FontFamily="Segoe UI" FontSize="12.5"
        UseLayoutRounding="True" SnapsToDevicePixels="True">

    <Window.Resources>
        <SolidColorBrush x:Key="BgCard"     Color="#1A1E26"/>
        <SolidColorBrush x:Key="BgInput"    Color="#141820"/>
        <SolidColorBrush x:Key="BorderSub"  Color="#2C3340"/>
        <SolidColorBrush x:Key="FgMain"     Color="#E6EDF3"/>
        <SolidColorBrush x:Key="FgMuted"    Color="#94A0B4"/>
        <SolidColorBrush x:Key="FgDisabled" Color="#596375"/>
        <SolidColorBrush x:Key="Accent"     Color="#2563EB"/>
        <SolidColorBrush x:Key="AccentHov"  Color="#3B82F6"/>
        <SolidColorBrush x:Key="AccentPrs"  Color="#1D4ED8"/>

        <Style TargetType="ToolTip">
            <Setter Property="Background" Value="#242934"/>
            <Setter Property="Foreground" Value="#E6EDF3"/>
            <Setter Property="BorderBrush" Value="#3A4354"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="8,5"/>
        </Style>

        <Style TargetType="TextBlock">
            <Setter Property="Foreground" Value="{StaticResource FgMain}"/>
        </Style>

        <Style TargetType="TextBox">
            <Setter Property="Background" Value="{StaticResource BgInput}"/>
            <Setter Property="Foreground" Value="{StaticResource FgMain}"/>
            <Setter Property="CaretBrush" Value="{StaticResource AccentHov}"/>
            <Setter Property="SelectionBrush" Value="{StaticResource Accent}"/>
            <Setter Property="BorderBrush" Value="{StaticResource BorderSub}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="8,5"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="TextBox">
                        <Border x:Name="Bd"
                                Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="5">
                            <ScrollViewer x:Name="PART_ContentHost" Margin="0" VerticalAlignment="Stretch"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="BorderBrush" Value="#455064"/>
                            </Trigger>
                            <Trigger Property="IsKeyboardFocused" Value="True">
                                <Setter TargetName="Bd" Property="BorderBrush" Value="{StaticResource AccentHov}"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="DarkBtn" TargetType="Button">
            <Setter Property="Background" Value="#242A36"/>
            <Setter Property="Foreground" Value="{StaticResource FgMain}"/>
            <Setter Property="BorderBrush" Value="#363F50"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="12,6"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd"
                                Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="5"
                                Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#2F3747"/>
                                <Setter TargetName="Bd" Property="BorderBrush" Value="#4B576E"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#1D222C"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Background" Value="#191D25"/>
                                <Setter TargetName="Bd" Property="BorderBrush" Value="#252B36"/>
                                <Setter Property="Foreground" Value="{StaticResource FgDisabled}"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="PrimaryBtn" TargetType="Button" BasedOn="{StaticResource DarkBtn}">
            <Setter Property="Background" Value="{StaticResource Accent}"/>
            <Setter Property="BorderBrush" Value="#3B82F6"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd"
                                Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="5"
                                Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="{StaticResource AccentHov}"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="{StaticResource AccentPrs}"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Background" Value="#1F2B42"/>
                                <Setter TargetName="Bd" Property="BorderBrush" Value="#263552"/>
                                <Setter Property="Foreground" Value="#697894"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="CheckBox">
            <Setter Property="Foreground" Value="{StaticResource FgMain}"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="CheckBox">
                        <StackPanel Orientation="Horizontal" Background="Transparent">
                            <Border x:Name="Box" Width="16" Height="16" CornerRadius="3"
                                    Background="{StaticResource BgInput}"
                                    BorderBrush="#424C60" BorderThickness="1"
                                    VerticalAlignment="Center">
                                <Path x:Name="CheckMark" Data="M 3 8 L 6.5 11.5 L 12.5 4.5"
                                      Stroke="#FFFFFF" StrokeThickness="2"
                                      StrokeStartLineCap="Round" StrokeEndLineCap="Round"
                                      StrokeLineJoin="Round" Visibility="Collapsed"/>
                            </Border>
                            <ContentPresenter Margin="7,0,0,0" VerticalAlignment="Center"/>
                        </StackPanel>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="Box" Property="Background" Value="{StaticResource Accent}"/>
                                <Setter TargetName="Box" Property="BorderBrush" Value="{StaticResource AccentHov}"/>
                                <Setter TargetName="CheckMark" Property="Visibility" Value="Visible"/>
                            </Trigger>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Box" Property="BorderBrush" Value="{StaticResource AccentHov}"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Box" Property="Background" Value="#171B23"/>
                                <Setter TargetName="Box" Property="BorderBrush" Value="#282E3A"/>
                                <Setter Property="Foreground" Value="{StaticResource FgDisabled}"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="ComboBox">
            <Setter Property="Background" Value="{StaticResource BgInput}"/>
            <Setter Property="Foreground" Value="{StaticResource FgMain}"/>
            <Setter Property="BorderBrush" Value="{StaticResource BorderSub}"/>
            <Setter Property="MinHeight" Value="30"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ComboBox">
                        <Grid>
                            <ToggleButton Focusable="False"
                                          IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"
                                          ClickMode="Press">
                                <ToggleButton.Template>
                                    <ControlTemplate TargetType="ToggleButton">
                                        <Border Background="{StaticResource BgInput}"
                                                BorderBrush="{StaticResource BorderSub}"
                                                BorderThickness="1" CornerRadius="5">
                                            <Path Data="M 0 0 L 4.5 4.5 L 9 0"
                                                  Stroke="#94A0B4" StrokeThickness="1.6"
                                                  HorizontalAlignment="Right" VerticalAlignment="Center"
                                                  Margin="0,0,10,0"/>
                                        </Border>
                                    </ControlTemplate>
                                </ToggleButton.Template>
                            </ToggleButton>
                            <ContentPresenter IsHitTestVisible="False"
                                              Content="{TemplateBinding SelectionBoxItem}"
                                              ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}"
                                              Margin="9,0,26,0"
                                              VerticalAlignment="Center" HorizontalAlignment="Left"/>
                            <Popup Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}"
                                   AllowsTransparency="True" Focusable="False">
                                <Border Background="#1A1E26" BorderBrush="#363F50" BorderThickness="1"
                                        CornerRadius="5" Margin="0,3,0,0"
                                        MinWidth="{TemplateBinding ActualWidth}">
                                    <ItemsPresenter/>
                                </Border>
                            </Popup>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="ComboBoxItem">
            <Setter Property="Padding" Value="9,6"/>
            <Setter Property="Foreground" Value="{StaticResource FgMain}"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ComboBoxItem">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}"
                                Padding="{TemplateBinding Padding}" CornerRadius="4" Margin="2">
                            <ContentPresenter/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsHighlighted" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#2A3140"/>
                            </Trigger>
                            <Trigger Property="IsSelected" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#1E3A5F"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <Grid Margin="18">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- Header -->
        <DockPanel Grid.Row="0" Margin="0,0,0,14">
            <Border DockPanel.Dock="Right" Background="#122620" BorderBrush="#1F4A3D" BorderThickness="1"
                    CornerRadius="12" Padding="11,4" VerticalAlignment="Center">
                <TextBlock x:Name="txtHostBadge" Text="PS Ready" FontSize="11.5" Foreground="#6EE7B7"/>
            </Border>
            <StackPanel>
                <TextBlock Text="Image to Multi-Size ICO Converter" FontSize="19" FontWeight="SemiBold"/>
                <TextBlock Text="Browse or drag-and-drop any PNG, JPG, BMP, GIF, or TIFF to create a transparent Windows .ico (16-256 px)"
                           FontSize="12" Foreground="{StaticResource FgMuted}" Margin="0,2,0,0"/>
            </StackPanel>
        </DockPanel>

        <!-- Card 1: File Paths -->
        <Border Grid.Row="1" Background="{StaticResource BgCard}"
                BorderBrush="{StaticResource BorderSub}" BorderThickness="1"
                CornerRadius="8" Padding="14" Margin="0,0,0,12">
            <Grid>
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="Auto"/>
                </Grid.RowDefinitions>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="122"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>

                <TextBlock Grid.Row="0" Grid.Column="0" Text="Source Image" VerticalAlignment="Center" Margin="0,0,0,9"/>
                <TextBox   Grid.Row="0" Grid.Column="1" x:Name="txtInputPath" Margin="0,0,8,9"
                           ToolTip="Choose an image file or drag and drop it onto this window."/>
                <Button    Grid.Row="0" Grid.Column="2" x:Name="btnBrowseInput" Style="{StaticResource DarkBtn}"
                           Content="Browse..." Width="104" Margin="0,0,0,9"/>

                <TextBlock Grid.Row="1" Grid.Column="0" Text="Output Icon (.ico)" VerticalAlignment="Center"/>
                <TextBox   Grid.Row="1" Grid.Column="1" x:Name="txtOutputPath" Margin="0,0,8,0"
                           ToolTip="Auto-filled next to your source image. Click Browse... to save anywhere else."/>
                <Button    Grid.Row="1" Grid.Column="2" x:Name="btnBrowseOutput" Style="{StaticResource DarkBtn}"
                           Content="Save As..." Width="104"/>
            </Grid>
        </Border>

        <!-- Card 2: Settings + Side-by-Side Live Preview -->
        <Grid Grid.Row="2" Margin="0,0,0,12">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="1.25*"/>
                <ColumnDefinition Width="12"/>
                <ColumnDefinition Width="1*"/>
            </Grid.ColumnDefinitions>

            <!-- Left: Options -->
            <Border Grid.Column="0" Background="{StaticResource BgCard}"
                    BorderBrush="{StaticResource BorderSub}" BorderThickness="1"
                    CornerRadius="8" Padding="14">
                <StackPanel>
                    <TextBlock Text="Background Removal" FontWeight="SemiBold" Margin="0,0,0,6"/>
                    <ComboBox x:Name="cmbBgMode" Margin="0,0,0,12"/>

                    <DockPanel Margin="0,0,0,3">
                        <TextBlock DockPanel.Dock="Right" x:Name="lblParam1Val" Text="235" Foreground="{StaticResource FgMuted}"/>
                        <TextBlock x:Name="lblParam1" Text="White Threshold"/>
                    </DockPanel>
                    <Slider x:Name="sldParam1" Minimum="180" Maximum="255" Value="235"
                            IsSnapToTickEnabled="True" TickFrequency="1" Margin="0,0,0,10"/>

                    <DockPanel Margin="0,0,0,3">
                        <TextBlock DockPanel.Dock="Right" x:Name="lblParam2Val" Text="26" Foreground="{StaticResource FgMuted}"/>
                        <TextBlock x:Name="lblParam2" Text="Max Chroma (color spread)"/>
                    </DockPanel>
                    <Slider x:Name="sldParam2" Minimum="0" Maximum="80" Value="26"
                            IsSnapToTickEnabled="True" TickFrequency="1" Margin="0,0,0,12"/>

                    <DockPanel Margin="0,0,0,3">
                        <TextBlock DockPanel.Dock="Right" x:Name="lblPaddingVal" Text="4%" Foreground="{StaticResource FgMuted}"/>
                        <TextBlock Text="Square Canvas Padding"/>
                    </DockPanel>
                    <Slider x:Name="sldPadding" Minimum="0" Maximum="20" Value="4"
                            IsSnapToTickEnabled="True" TickFrequency="1" Margin="0,0,0,12"/>

                    <CheckBox x:Name="chkAutoCrop" IsChecked="True" Margin="0,0,0,14"
                              Content="Auto-crop transparent margins and center icon"/>

                    <Border Height="1" Background="{StaticResource BorderSub}" Margin="0,0,0,10"/>

                    <TextBlock Text="Included Icon Sizes (px)" FontWeight="SemiBold" Margin="0,0,0,7"/>
                    <WrapPanel>
                        <CheckBox x:Name="chkSz16"  Content="16"  IsChecked="True" Margin="0,0,14,6"/>
                        <CheckBox x:Name="chkSz24"  Content="24"  IsChecked="True" Margin="0,0,14,6"/>
                        <CheckBox x:Name="chkSz32"  Content="32"  IsChecked="True" Margin="0,0,14,6"/>
                        <CheckBox x:Name="chkSz48"  Content="48"  IsChecked="True" Margin="0,0,14,6"/>
                        <CheckBox x:Name="chkSz64"  Content="64"  IsChecked="True" Margin="0,0,14,6"/>
                        <CheckBox x:Name="chkSz128" Content="128" IsChecked="True" Margin="0,0,14,6"/>
                        <CheckBox x:Name="chkSz256" Content="256" IsChecked="True" Margin="0,0,0,6"/>
                    </WrapPanel>
                    <TextBlock Text="16-64 px use 32-bit DIB; 128-256 px use compressed PNG."
                               FontSize="11" Foreground="{StaticResource FgMuted}" Margin="0,2,0,0"/>
                </StackPanel>
            </Border>

            <!-- Right: Live Dark / Light Preview -->
            <Border Grid.Column="2" Background="{StaticResource BgCard}"
                    BorderBrush="{StaticResource BorderSub}" BorderThickness="1"
                    CornerRadius="8" Padding="14">
                <DockPanel>
                    <DockPanel DockPanel.Dock="Top" Margin="0,0,0,10">
                        <Button DockPanel.Dock="Right" x:Name="btnResetSliders" Style="{StaticResource DarkBtn}"
                                Content="Reset" Padding="10,3" FontSize="11.5"/>
                        <TextBlock Text="Live Edge Preview" FontWeight="SemiBold" VerticalAlignment="Center"/>
                    </DockPanel>

                    <StackPanel DockPanel.Dock="Bottom" Margin="0,10,0,0">
                        <TextBlock x:Name="txtSourceInfo" Text="No image loaded. Drop a file here or click Browse..."
                                   FontSize="11.5" Foreground="{StaticResource FgMuted}" TextWrapping="Wrap"/>
                    </StackPanel>

                    <UniformGrid Columns="1" Rows="2">
                        <Border Background="#101216" BorderBrush="#2C3340" BorderThickness="1"
                                CornerRadius="6" Margin="0,0,0,6" Padding="8">
                            <Grid>
                                <TextBlock Text="Dark background" FontSize="10.5" Foreground="#6E7B91"
                                           HorizontalAlignment="Left" VerticalAlignment="Top"/>
                                <Image x:Name="imgPreviewDark" Width="108" Height="108"
                                       Stretch="Uniform" RenderOptions.BitmapScalingMode="HighQuality"
                                       HorizontalAlignment="Center" VerticalAlignment="Center"/>
                            </Grid>
                        </Border>

                        <Border Background="#F1F5F9" BorderBrush="#CBD5E1" BorderThickness="1"
                                CornerRadius="6" Margin="0,6,0,0" Padding="8">
                            <Grid>
                                <TextBlock Text="Light background" FontSize="10.5" Foreground="#64748B"
                                           HorizontalAlignment="Left" VerticalAlignment="Top"/>
                                <Image x:Name="imgPreviewLight" Width="108" Height="108"
                                       Stretch="Uniform" RenderOptions.BitmapScalingMode="HighQuality"
                                       HorizontalAlignment="Center" VerticalAlignment="Center"/>
                            </Grid>
                        </Border>
                    </UniformGrid>
                </DockPanel>
            </Border>
        </Grid>

        <!-- Action Bar -->
        <DockPanel Grid.Row="3">
            <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
                <Button x:Name="btnOpenFolder" Style="{StaticResource DarkBtn}" Content="Open Folder"
                        IsEnabled="False" Margin="0,0,8,0"/>
                <Button x:Name="btnConvert" Style="{StaticResource PrimaryBtn}" Content="Convert to .ICO"
                        IsEnabled="False" Padding="18,7"/>
            </StackPanel>
            <TextBlock x:Name="txtStatus" Text="Ready. Select an image to begin."
                       VerticalAlignment="Center" Foreground="{StaticResource FgMuted}"
                       TextTrimming="CharacterEllipsis" Margin="0,0,12,0"/>
        </DockPanel>
    </Grid>
</Window>
'@

$reader = [System.Xml.XmlNodeReader]::new($xaml)
$window = [Windows.Markup.XamlReader]::Load($reader)

# Apply dark title bar on Windows 10/11
$window.Add_SourceInitialized({
    try {
        $hwnd = ([System.Windows.Interop.WindowInteropHelper]::new($window)).Handle
        $val = 1
        $hr = [UniversalIcoTool.DwmNative]::DwmSetWindowAttribute($hwnd, 20, [ref]$val, 4)
        if ($hr -ne 0) {
            [void][UniversalIcoTool.DwmNative]::DwmSetWindowAttribute($hwnd, 19, [ref]$val, 4)
        }
    }
    catch { }
})

# Bind controls
$txtHostBadge    = $window.FindName('txtHostBadge')
$txtInputPath    = $window.FindName('txtInputPath')
$btnBrowseInput  = $window.FindName('btnBrowseInput')
$txtOutputPath   = $window.FindName('txtOutputPath')
$btnBrowseOutput = $window.FindName('btnBrowseOutput')
$cmbBgMode       = $window.FindName('cmbBgMode')
$lblParam1       = $window.FindName('lblParam1')
$lblParam1Val    = $window.FindName('lblParam1Val')
$sldParam1       = $window.FindName('sldParam1')
$lblParam2       = $window.FindName('lblParam2')
$lblParam2Val    = $window.FindName('lblParam2Val')
$sldParam2       = $window.FindName('sldParam2')
$lblPaddingVal   = $window.FindName('lblPaddingVal')
$sldPadding      = $window.FindName('sldPadding')
$chkAutoCrop     = $window.FindName('chkAutoCrop')
$chkSz16         = $window.FindName('chkSz16')
$chkSz24         = $window.FindName('chkSz24')
$chkSz32         = $window.FindName('chkSz32')
$chkSz48         = $window.FindName('chkSz48')
$chkSz64         = $window.FindName('chkSz64')
$chkSz128        = $window.FindName('chkSz128')
$chkSz256        = $window.FindName('chkSz256')
$btnResetSliders = $window.FindName('btnResetSliders')
$imgPreviewDark  = $window.FindName('imgPreviewDark')
$imgPreviewLight = $window.FindName('imgPreviewLight')
$txtSourceInfo   = $window.FindName('txtSourceInfo')
$btnOpenFolder   = $window.FindName('btnOpenFolder')
$btnConvert      = $window.FindName('btnConvert')
$txtStatus       = $window.FindName('txtStatus')

# Populate Background Mode dropdown
[void]$cmbBgMode.Items.Add('White background (keep inner whites)')
[void]$cmbBgMode.Items.Add('Auto-detect corner color')
[void]$cmbBgMode.Items.Add('Keep existing transparency (none)')
$cmbBgMode.SelectedIndex = switch ($BackgroundMode) {
    'Corner' { 1 }
    'None'   { 2 }
    default  { 0 }
}

$hostEdition = if ($PSVersionTable.PSEdition -eq 'Core') { 'PS' } else { 'WinPS' }
$txtHostBadge.Text = "$hostEdition $($PSVersionTable.PSVersion.Major).$($PSVersionTable.PSVersion.Minor) ready"

$sldPadding.Value = $PaddingPercent
$chkAutoCrop.IsChecked = (-not $NoCrop)
$chkSz16.IsChecked  = ($Sizes -contains 16)
$chkSz24.IsChecked  = ($Sizes -contains 24)
$chkSz32.IsChecked  = ($Sizes -contains 32)
$chkSz48.IsChecked  = ($Sizes -contains 48)
$chkSz64.IsChecked  = ($Sizes -contains 64)
$chkSz128.IsChecked = ($Sizes -contains 128)
$chkSz256.IsChecked = ($Sizes -contains 256)

try {
    $procExe = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    if (-not [string]::IsNullOrWhiteSpace($procExe) -and ([System.IO.Path]::GetFileNameWithoutExtension($procExe) -notin @('powershell', 'pwsh', 'powershell_ise'))) {
        $assocIcon = [System.Drawing.Icon]::ExtractAssociatedIcon($procExe)
        if ($null -ne $assocIcon) {
            $window.Icon = [System.Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon(
                $assocIcon.Handle,
                [System.Windows.Int32Rect]::Empty,
                [System.Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions()
            )
            $assocIcon.Dispose()
        }
    }
}
catch { }

# GUI state
$script:UiReady          = $false
$script:UpdatingControls = $false
$script:SourceBytes      = $null
$script:SavedWhiteThr    = $WhiteThreshold
$script:SavedWhiteChroma = $MaxChroma
$script:SavedCornerDist  = $ColorDistance
$script:SavedCornerFth   = $FeatherRange
$script:LastSavedPath    = ''

$script:PreviewTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:PreviewTimer.Interval = [TimeSpan]::FromMilliseconds(160)

function Get-UiBgMode {
    switch ($cmbBgMode.SelectedIndex) {
        1 { return 'Corner' }
        2 { return 'None' }
        default { return 'White' }
    }
}

function Get-UiSelectedSizes {
    $list = New-Object System.Collections.Generic.List[int]
    if ($chkSz16.IsChecked -eq $true)  { [void]$list.Add(16) }
    if ($chkSz24.IsChecked -eq $true)  { [void]$list.Add(24) }
    if ($chkSz32.IsChecked -eq $true)  { [void]$list.Add(32) }
    if ($chkSz48.IsChecked -eq $true)  { [void]$list.Add(48) }
    if ($chkSz64.IsChecked -eq $true)  { [void]$list.Add(64) }
    if ($chkSz128.IsChecked -eq $true) { [void]$list.Add(128) }
    if ($chkSz256.IsChecked -eq $true) { [void]$list.Add(256) }
    return ,([int[]]$list.ToArray())
}

function Sync-SliderModeLabels {
    $script:UpdatingControls = $true
    try {
        $mode = Get-UiBgMode
        if ($mode -eq 'White') {
            $lblParam1.Text = 'White Threshold'
            $lblParam2.Text = 'Max Chroma (color spread)'
            $sldParam1.IsEnabled = $true
            $sldParam2.IsEnabled = $true
            $sldParam1.Minimum = 180
            $sldParam1.Maximum = 255
            $sldParam1.Value = $script:SavedWhiteThr
            $sldParam2.Minimum = 0
            $sldParam2.Maximum = 80
            $sldParam2.Value = $script:SavedWhiteChroma
            $lblParam1Val.Text = ([int]$sldParam1.Value).ToString()
            $lblParam2Val.Text = ([int]$sldParam2.Value).ToString()
        }
        elseif ($mode -eq 'Corner') {
            $lblParam1.Text = 'Color Match Distance'
            $lblParam2.Text = 'Edge Feather / De-halo'
            $sldParam1.IsEnabled = $true
            $sldParam2.IsEnabled = $true
            $sldParam1.Minimum = 5
            $sldParam1.Maximum = 120
            $sldParam1.Value = $script:SavedCornerDist
            $sldParam2.Minimum = 0
            $sldParam2.Maximum = 80
            $sldParam2.Value = $script:SavedCornerFth
            $lblParam1Val.Text = ([int]$sldParam1.Value).ToString()
            $lblParam2Val.Text = ([int]$sldParam2.Value).ToString()
        }
        else {
            $lblParam1.Text = 'Removal disabled'
            $lblParam2.Text = 'Using source alpha channel'
            $sldParam1.IsEnabled = $false
            $sldParam2.IsEnabled = $false
            $lblParam1Val.Text = '-'
            $lblParam2Val.Text = '-'
        }
        $lblPaddingVal.Text = "$([int]$sldPadding.Value)%"
    }
    finally {
        $script:UpdatingControls = $false
    }
}

function Get-EffectiveParams {
    $mode = Get-UiBgMode
    $wThr = $script:SavedWhiteThr
    $wChr = $script:SavedWhiteChroma
    $cDst = $script:SavedCornerDist
    $cFth = $script:SavedCornerFth

    if ($mode -eq 'White') {
        $wThr = [int]$sldParam1.Value
        $wChr = [int]$sldParam2.Value
        $script:SavedWhiteThr = $wThr
        $script:SavedWhiteChroma = $wChr
    }
    elseif ($mode -eq 'Corner') {
        $cDst = [int]$sldParam1.Value
        $cFth = [int]$sldParam2.Value
        $script:SavedCornerDist = $cDst
        $script:SavedCornerFth = $cFth
    }

    return [PSCustomObject]@{
        Mode           = $mode
        WhiteThreshold = $wThr
        MaxChroma      = $wChr
        ColorDistance  = $cDst
        FeatherRange   = $cFth
        PaddingPercent = [int]$sldPadding.Value
        AutoCrop       = ($chkAutoCrop.IsChecked -eq $true)
    }
}

function Update-PreviewImage {
    if ($null -eq $script:SourceBytes -or $script:SourceBytes.Length -eq 0) {
        $imgPreviewDark.Source = $null
        $imgPreviewLight.Source = $null
        return
    }
    $p = Get-EffectiveParams
    $ms = $null
    try {
        $pngBytes = [UniversalIcoTool.IcoEngine]::BuildPreviewPng(
            $script:SourceBytes,
            $p.Mode,
            $p.WhiteThreshold,
            $p.MaxChroma,
            $p.ColorDistance,
            $p.FeatherRange,
            $p.PaddingPercent,
            $p.AutoCrop,
            256
        )
        $ms = New-Object System.IO.MemoryStream(,$pngBytes)
        $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
        $bmp.BeginInit()
        $bmp.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $bmp.StreamSource = $ms
        $bmp.EndInit()
        $bmp.Freeze()
        $imgPreviewDark.Source = $bmp
        $imgPreviewLight.Source = $bmp
        $txtStatus.Text = 'Preview updated. Adjust sliders if needed, then click Convert to .ICO.'
    }
    catch {
        $imgPreviewDark.Source = $null
        $imgPreviewLight.Source = $null
        $txtStatus.Text = "Preview failed: $($_.Exception.Message)"
    }
    finally {
        if ($null -ne $ms) { $ms.Dispose() }
    }
}

function Schedule-Preview {
    if (-not $script:UiReady -or $script:UpdatingControls) { return }
    if ($null -eq $script:SourceBytes) { return }
    $script:PreviewTimer.Stop()
    $script:PreviewTimer.Start()
}

function Load-SourceImageFile {
    param([Parameter(Mandatory)][string]$FilePath)
    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) {
        $txtStatus.Text = 'Selected file does not exist.'
        return
    }
    try {
        $bytes = [System.IO.File]::ReadAllBytes($FilePath)
        $msCheck = New-Object System.IO.MemoryStream(,$bytes)
        try {
            $imgInfo = [System.Drawing.Image]::FromStream($msCheck, $false, $true)
            try {
                $dimW = $imgInfo.Width
                $dimH = $imgInfo.Height
            }
            finally {
                $imgInfo.Dispose()
            }
        }
        finally {
            $msCheck.Dispose()
        }

        $script:SourceBytes = $bytes
        $txtInputPath.Text = $FilePath
        $txtInputPath.Tag  = $FilePath
        $txtOutputPath.Text = Get-DefaultOutputPath -SourcePath $FilePath
        $sizeKb = [Math]::Round(($bytes.Length / 1KB), 1)
        $txtSourceInfo.Text = "$([System.IO.Path]::GetFileName($FilePath))  ($dimW x $dimH px, $sizeKb KB)"
        $btnConvert.IsEnabled = $true
        $btnOpenFolder.IsEnabled = $true
        Update-PreviewImage
    }
    catch {
        $script:SourceBytes = $null
        $imgPreviewDark.Source = $null
        $imgPreviewLight.Source = $null
        $btnConvert.IsEnabled = $false
        $txtSourceInfo.Text = 'Unsupported or unreadable image format.'
        $txtStatus.Text = "Load failed (save WebP images as PNG in Paint first): $($_.Exception.Message)"
    }
}

$script:PreviewTimer.Add_Tick({
    $script:PreviewTimer.Stop()
    Update-PreviewImage
})

# Event handlers
$btnBrowseInput.Add_Click({
    $initDir = ''
    $curIn = $txtInputPath.Text.Trim()
    if (-not [string]::IsNullOrWhiteSpace($curIn) -and (Test-Path -LiteralPath $curIn -PathType Leaf)) {
        $initDir = Split-Path -Parent $curIn
    }
    $picked = Show-OpenImageDialog -InitialDir $initDir -Owner $window
    if (-not [string]::IsNullOrWhiteSpace($picked)) {
        Load-SourceImageFile -FilePath $picked
    }
})

$btnBrowseOutput.Add_Click({
    $initDir = ''
    $defName = 'icon.ico'
    $curOut = $txtOutputPath.Text.Trim()
    $curIn  = $txtInputPath.Text.Trim()

    if (-not [string]::IsNullOrWhiteSpace($curOut)) {
        $parent = Split-Path -Parent $curOut
        if (-not [string]::IsNullOrWhiteSpace($parent) -and (Test-Path -LiteralPath $parent -PathType Container)) {
            $initDir = $parent
        }
        $leaf = Split-Path -Leaf $curOut
        if (-not [string]::IsNullOrWhiteSpace($leaf)) { $defName = $leaf }
    }
    elseif (-not [string]::IsNullOrWhiteSpace($curIn) -and (Test-Path -LiteralPath $curIn -PathType Leaf)) {
        $initDir = Split-Path -Parent $curIn
        $defName = ([System.IO.Path]::GetFileNameWithoutExtension($curIn)) + '.ico'
    }

    $picked = Show-SaveIconDialog -InitialDir $initDir -DefaultFileName $defName -Owner $window
    if (-not [string]::IsNullOrWhiteSpace($picked)) {
        $txtOutputPath.Text = $picked
    }
})

$txtInputPath.Add_LostFocus({
    $typed = $txtInputPath.Text.Trim().Trim('"')
    if (-not [string]::IsNullOrWhiteSpace($typed) -and (Test-Path -LiteralPath $typed -PathType Leaf)) {
        if ($null -eq $script:SourceBytes -or ($typed -ne $txtInputPath.Tag)) {
            $txtInputPath.Tag = $typed
            Load-SourceImageFile -FilePath $typed
        }
    }
})

$window.Add_DragOver({
    param($sender, $e)
    if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
        $e.Effects = [System.Windows.DragDropEffects]::Copy
    }
    else {
        $e.Effects = [System.Windows.DragDropEffects]::None
    }
    $e.Handled = $true
})

$window.Add_Drop({
    param($sender, $e)
    if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
        $files = @($e.Data.GetData([System.Windows.DataFormats]::FileDrop))
        if ($files.Count -gt 0 -and (Test-Path -LiteralPath $files[0] -PathType Leaf)) {
            Load-SourceImageFile -FilePath $files[0]
        }
    }
})

$cmbBgMode.Add_SelectionChanged({
    if (-not $script:UiReady -or $script:UpdatingControls) { return }
    Sync-SliderModeLabels
    Update-PreviewImage
})

$sldParam1.Add_ValueChanged({
    if (-not $script:UiReady -or $script:UpdatingControls) { return }
    $lblParam1Val.Text = ([int]$sldParam1.Value).ToString()
    Schedule-Preview
})

$sldParam2.Add_ValueChanged({
    if (-not $script:UiReady -or $script:UpdatingControls) { return }
    $lblParam2Val.Text = ([int]$sldParam2.Value).ToString()
    Schedule-Preview
})

$sldPadding.Add_ValueChanged({
    if (-not $script:UiReady -or $script:UpdatingControls) { return }
    $lblPaddingVal.Text = "$([int]$sldPadding.Value)%"
    Schedule-Preview
})

$chkAutoCrop.Add_Click({ Schedule-Preview })

$btnResetSliders.Add_Click({
    $script:SavedWhiteThr    = 235
    $script:SavedWhiteChroma = 26
    $script:SavedCornerDist  = 36
    $script:SavedCornerFth   = 28
    $script:UpdatingControls = $true
    try {
        $sldPadding.Value = 4
        $chkAutoCrop.IsChecked = $true
    }
    finally {
        $script:UpdatingControls = $false
    }
    Sync-SliderModeLabels
    Update-PreviewImage
})

$btnConvert.Add_Click({
    if ($null -eq $script:SourceBytes) {
        [System.Windows.MessageBox]::Show($window, 'Choose a source image first.', 'No Image Loaded', 'OK', 'Warning') | Out-Null
        return
    }
    $outPath = $txtOutputPath.Text.Trim().Trim('"')
    if ([string]::IsNullOrWhiteSpace($outPath)) {
        $curIn = $txtInputPath.Text.Trim()
        $initDir = if (-not [string]::IsNullOrWhiteSpace($curIn)) { Split-Path -Parent $curIn } else { '' }
        $defName = if (-not [string]::IsNullOrWhiteSpace($curIn)) { ([System.IO.Path]::GetFileNameWithoutExtension($curIn)) + '.ico' } else { 'icon.ico' }
        $picked = Show-SaveIconDialog -InitialDir $initDir -DefaultFileName $defName -Owner $window
        if ([string]::IsNullOrWhiteSpace($picked)) { return }
        $outPath = $picked
        $txtOutputPath.Text = $outPath
    }

    $chosenSizes = Get-UiSelectedSizes
    if ($null -eq $chosenSizes -or $chosenSizes.Count -eq 0) {
        [System.Windows.MessageBox]::Show($window, 'Select at least one icon size to include.', 'No Sizes Selected', 'OK', 'Warning') | Out-Null
        return
    }

    $p = Get-EffectiveParams
    try {
        [UniversalIcoTool.IcoEngine]::ConvertBytesToIco(
            $script:SourceBytes,
            $outPath,
            $p.Mode,
            $p.WhiteThreshold,
            $p.MaxChroma,
            $p.ColorDistance,
            $p.FeatherRange,
            $p.PaddingPercent,
            $p.AutoCrop,
            $chosenSizes
        )
        $fi = Get-Item -LiteralPath $outPath
        $script:LastSavedPath = $fi.FullName
        $kb = [Math]::Round(($fi.Length / 1KB), 1)
        $txtStatus.Text = "Saved $($fi.Name) ($kb KB | $($chosenSizes -join ', ') px)."
        $btnOpenFolder.IsEnabled = $true
    }
    catch {
        $txtStatus.Text = "Convert failed: $($_.Exception.Message)"
        [System.Windows.MessageBox]::Show($window, "Failed to create icon:`n`n$($_.Exception.Message)", 'Conversion Error', 'OK', 'Error') | Out-Null
    }
})

$btnOpenFolder.Add_Click({
    $targetFile = if (-not [string]::IsNullOrWhiteSpace($script:LastSavedPath) -and (Test-Path -LiteralPath $script:LastSavedPath)) {
        $script:LastSavedPath
    }
    elseif (-not [string]::IsNullOrWhiteSpace($txtOutputPath.Text.Trim())) {
        $txtOutputPath.Text.Trim()
    }
    else {
        $txtInputPath.Text.Trim()
    }

    if (-not [string]::IsNullOrWhiteSpace($targetFile) -and (Test-Path -LiteralPath $targetFile -PathType Leaf)) {
        Start-Process -FilePath 'explorer.exe' -ArgumentList "/select,`"$targetFile`""
    }
    else {
        $folder = if (-not [string]::IsNullOrWhiteSpace($targetFile)) { Split-Path -Parent $targetFile } else { '' }
        if (-not [string]::IsNullOrWhiteSpace($folder) -and (Test-Path -LiteralPath $folder -PathType Container)) {
            Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$folder`""
        }
    }
})

$window.Add_ContentRendered({
    Sync-SliderModeLabels
    $script:UiReady = $true
})

[void]$window.ShowDialog()
}

$uiConfig = @{
    NoGui          = [bool]$NoGui
    BackgroundMode = $BackgroundMode
    WhiteThreshold = $WhiteThreshold
    MaxChroma      = $MaxChroma
    ColorDistance  = $ColorDistance
    FeatherRange   = $FeatherRange
    PaddingPercent = $PaddingPercent
    NoCrop         = [bool]$NoCrop
    Sizes          = (Get-ValidatedSizes -InputSizes $Sizes)
}

if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -eq [System.Threading.ApartmentState]::STA) {
    & $InteractiveScript $uiConfig
}
else {
    $staState = @{ Script = $InteractiveScript; Config = $uiConfig; Error = $null }
    $staThread = New-Object System.Threading.Thread([System.Threading.ParameterizedThreadStart]{
        param($state)
        try {
            & $state.Script $state.Config
        }
        catch {
            $state.Error = $_.Exception
        }
    })
    $staThread.SetApartmentState([System.Threading.ApartmentState]::STA)
    $staThread.Start($staState)
    $staThread.Join()
    if ($null -ne $staState.Error) {
        throw $staState.Error
    }
}


# SIG # Begin signature block
# MII9HAYJKoZIhvcNAQcCoII9DTCCPQkCAQExDzANBglghkgBZQMEAgEFADB5Bgor
# BgEEAYI3AgEEoGswaTA0BgorBgEEAYI3AgEeMCYCAwEAAAQQH8w7YFlLCE63JNLG
# KX7zUQIBAAIBAAIBAAIBAAIBADAxMA0GCWCGSAFlAwQCAQUABCDj+UvTpdrmq1Rj
# G/StV0rkGmoUmMNwvko9Zc4X+GJHFKCCId4wggXMMIIDtKADAgECAhBUmNLR1FsZ
# lUgTecgRwIeZMA0GCSqGSIb3DQEBDAUAMHcxCzAJBgNVBAYTAlVTMR4wHAYDVQQK
# ExVNaWNyb3NvZnQgQ29ycG9yYXRpb24xSDBGBgNVBAMTP01pY3Jvc29mdCBJZGVu
# dGl0eSBWZXJpZmljYXRpb24gUm9vdCBDZXJ0aWZpY2F0ZSBBdXRob3JpdHkgMjAy
# MDAeFw0yMDA0MTYxODM2MTZaFw00NTA0MTYxODQ0NDBaMHcxCzAJBgNVBAYTAlVT
# MR4wHAYDVQQKExVNaWNyb3NvZnQgQ29ycG9yYXRpb24xSDBGBgNVBAMTP01pY3Jv
# c29mdCBJZGVudGl0eSBWZXJpZmljYXRpb24gUm9vdCBDZXJ0aWZpY2F0ZSBBdXRo
# b3JpdHkgMjAyMDCCAiIwDQYJKoZIhvcNAQEBBQADggIPADCCAgoCggIBALORKgeD
# Bmf9np3gx8C3pOZCBH8Ppttf+9Va10Wg+3cL8IDzpm1aTXlT2KCGhFdFIMeiVPvH
# or+Kx24186IVxC9O40qFlkkN/76Z2BT2vCcH7kKbK/ULkgbk/WkTZaiRcvKYhOuD
# PQ7k13ESSCHLDe32R0m3m/nJxxe2hE//uKya13NnSYXjhr03QNAlhtTetcJtYmrV
# qXi8LW9J+eVsFBT9FMfTZRY33stuvF4pjf1imxUs1gXmuYkyM6Nix9fWUmcIxC70
# ViueC4fM7Ke0pqrrBc0ZV6U6CwQnHJFnni1iLS8evtrAIMsEGcoz+4m+mOJyoHI1
# vnnhnINv5G0Xb5DzPQCGdTiO0OBJmrvb0/gwytVXiGhNctO/bX9x2P29Da6SZEi3
# W295JrXNm5UhhNHvDzI9e1eM80UHTHzgXhgONXaLbZ7LNnSrBfjgc10yVpRnlyUK
# xjU9lJfnwUSLgP3B+PR0GeUw9gb7IVc+BhyLaxWGJ0l7gpPKWeh1R+g/OPTHU3mg
# trTiXFHvvV84wRPmeAyVWi7FQFkozA8kwOy6CXcjmTimthzax7ogttc32H83rwjj
# O3HbbnMbfZlysOSGM1l0tRYAe1BtxoYT2v3EOYI9JACaYNq6lMAFUSw0rFCZE4e7
# swWAsk0wAly4JoNdtGNz764jlU9gKL431VulAgMBAAGjVDBSMA4GA1UdDwEB/wQE
# AwIBhjAPBgNVHRMBAf8EBTADAQH/MB0GA1UdDgQWBBTIftJqhSobyhmYBAcnz1AQ
# T2ioojAQBgkrBgEEAYI3FQEEAwIBADANBgkqhkiG9w0BAQwFAAOCAgEAr2rd5hnn
# LZRDGU7L6VCVZKUDkQKL4jaAOxWiUsIWGbZqWl10QzD0m/9gdAmxIR6QFm3FJI9c
# Zohj9E/MffISTEAQiwGf2qnIrvKVG8+dBetJPnSgaFvlVixlHIJ+U9pW2UYXeZJF
# xBA2CFIpF8svpvJ+1Gkkih6PsHMNzBxKq7Kq7aeRYwFkIqgyuH4yKLNncy2RtNwx
# AQv3Rwqm8ddK7VZgxCwIo3tAsLx0J1KH1r6I3TeKiW5niB31yV2g/rarOoDXGpc8
# FzYiQR6sTdWD5jw4vU8w6VSp07YEwzJ2YbuwGMUrGLPAgNW3lbBeUU0i/OxYqujY
# lLSlLu2S3ucYfCFX3VVj979tzR/SpncocMfiWzpbCNJbTsgAlrPhgzavhgplXHT2
# 6ux6anSg8Evu75SjrFDyh+3XOjCDyft9V77l4/hByuVkrrOj7FjshZrM77nq81YY
# uVxzmq/FdxeDWds3GhhyVKVB0rYjdaNDmuV3fJZ5t0GNv+zcgKCf0Xd1WF81E+Al
# GmcLfc4l+gcK5GEh2NQc5QfGNpn0ltDGFf5Ozdeui53bFv0ExpK91IjmqaOqu/dk
# ODtfzAzQNb50GQOmxapMomE2gj4d8yu8l13bS3g7LfU772Aj6PXsCyM2la+YZr9T
# 03u4aUoqlmZpxJTG9F9urJh4iIAGXKKy7aIwggacMIIEhKADAgECAhMzAA5QoBzA
# 6RqoUzgTAAAADlCgMA0GCSqGSIb3DQEBDAUAMFoxCzAJBgNVBAYTAlVTMR4wHAYD
# VQQKExVNaWNyb3NvZnQgQ29ycG9yYXRpb24xKzApBgNVBAMTIk1pY3Jvc29mdCBJ
# RCBWZXJpZmllZCBDUyBFT0MgQ0EgMDMwHhcNMjYxMjIzMDA0NTU1WhcNMjYxMjI2
# MDA0NTU1WjBdMQswCQYDVQQGEwJVUzELMAkGA1UECBMCcGExETAPBgNVBAcTCEFu
# bnZpbGxlMRYwFAYDVQQKEw1EYW5ueSBXYXJlaGFtMRYwFAYDVQQDEw1EYW5ueSBX
# YXJlaGFtMIIBojANBgkqhkiG9w0BAQEFAAOCAY8AMIIBigKCAYEAiTAUMp6jgfJZ
# t2Obo1DtszAzjKqmTTOAUBiJdsKbK7j9/Ke3Li4xUsdYWAvYZJqHvZvd70caa1pY
# Fnk/4t4mVFeEhLrFSkLA3y9t/tiwFHsvaChOSsIEKo/u888ELANwjYVb24NMh2n5
# NR+zqrz3z91axyZiB0MBnRhM+Q2LegC9mzVTmyhKOMbQQTkObM/0sLxqeK+668xz
# H7FCepttVPUIBVYlo1G9EXzz0LeX9u0PhJLwQsLcshjBzP+Lw8+0jhvCCJAHXLnL
# Of21IGsDIqtgxLf0Nhj++QFGRcj601PbXzUhFINxS8GaUjxPZc7Nd0wwmVu6voe5
# Q9KotGxQkz3Amg93bL4qDwDfGQFF60z8ZuxXrLaC4t9D/OkCppisVSAAFgQfpR2N
# KfHzVzHHTwN7dqhyDACcsMIB67DBFq3q4ymAXBD75yF5bhGmZWZVVXuraRUrVJxU
# uq2mDExwiedKbVQysvoDVLlo3xLr/+3qYDNJertIjGZEaqX1YGe1AgMBAAGjggHW
# MIIB0jAMBgNVHRMBAf8EAjAAMA4GA1UdDwEB/wQEAwIHgDA9BgNVHSUENjA0Bgor
# BgEEAYI3YQEABggrBgEFBQcDAwYcKwYBBAGCN2GCzMacVYPZpoJ1g5y2qSaCwfeU
# ZjAdBgNVHQ4EFgQU2wDWOZDbuEbBZaIuOqdy9w88onUwHwYDVR0jBBgwFoAUa16l
# NMMFxWJKIVqOq3NgYtSsY4UwZwYDVR0fBGAwXjBcoFqgWIZWaHR0cDovL3d3dy5t
# aWNyb3NvZnQuY29tL3BraW9wcy9jcmwvTWljcm9zb2Z0JTIwSUQlMjBWZXJpZmll
# ZCUyMENTJTIwRU9DJTIwQ0ElMjAwMy5jcmwwdAYIKwYBBQUHAQEEaDBmMGQGCCsG
# AQUFBzAChlhodHRwOi8vd3d3Lm1pY3Jvc29mdC5jb20vcGtpb3BzL2NlcnRzL01p
# Y3Jvc29mdCUyMElEJTIwVmVyaWZpZWQlMjBDUyUyMEVPQyUyMENBJTIwMDMuY3J0
# MFQGA1UdIARNMEswSQYEVR0gADBBMD8GCCsGAQUFBwIBFjNodHRwOi8vd3d3Lm1p
# Y3Jvc29mdC5jb20vcGtpb3BzL0RvY3MvUmVwb3NpdG9yeS5odG0wDQYJKoZIhvcN
# AQEMBQADggIBAC1kWY+lIQpI/hIsKkaJzsOqKLeXlASV3k0M48MwgzmSh5/vGU09
# RYMtqQI+t2mmcJr9166c4MOUD8IwHIxSGh+lvsT4K+eap81ExdG+Y/z/y2N33aAO
# C3s1rI2rSydMBjwDjF92uG/bDB1gYfXgQxWKosjfH14on3shIHZ14hB7+7+1+xTS
# Jevda7AmaVDpzwSyn9oeBw0wWj+7TibguPG2Ug5Zoy15/H2x3v3lIiuIz0SpFUaR
# YLKSID1ywn7FlPUP7rUrjoJkn3SI3RvBieZRgvgYIW29dSeWCOiDhiYyef35NSrU
# J28o15bfSXYDMd1stp3z2CjbfsuoJ4YyZTqd/Se/sazINYlIncVsj81uRgrpAMn8
# joNmPAXlPC+fV57wMLanoqssN+V8JMUougxZ4O2yqfsjBBwXF1IULm4Eg4B2V8DU
# WSrKlnVdHMHZFPgbFEo/7372AqjfU37/L0uvEZThEPbe5m1d/Hnz2C1g5oLf8pUx
# cpyMd57cN4v5XcyMQDxtbujlVr2lCXm2CUFydhWJjBsnK8dHtOy9zS+oL+66UKZt
# 8mvTafxOwrQ605P1C3jmkoqUbqFWOgb/ooUAP22nDnD1us9z6F/GWrNKQk/D/D5+
# fznpMk10LnIN076UhamQdPL8eLKtOwoFL5bboMuTGCU2nxkpMvNM3hR6MIIGnDCC
# BISgAwIBAgITMwAOUKAcwOkaqFM4EwAAAA5QoDANBgkqhkiG9w0BAQwFADBaMQsw
# CQYDVQQGEwJVUzEeMBwGA1UEChMVTWljcm9zb2Z0IENvcnBvcmF0aW9uMSswKQYD
# VQQDEyJNaWNyb3NvZnQgSUQgVmVyaWZpZWQgQ1MgRU9DIENBIDAzMB4XDTI2MTIy
# MzAwNDU1NVoXDTI2MTIyNjAwNDU1NVowXTELMAkGA1UEBhMCVVMxCzAJBgNVBAgT
# AnBhMREwDwYDVQQHEwhBbm52aWxsZTEWMBQGA1UEChMNRGFubnkgV2FyZWhhbTEW
# MBQGA1UEAxMNRGFubnkgV2FyZWhhbTCCAaIwDQYJKoZIhvcNAQEBBQADggGPADCC
# AYoCggGBAIkwFDKeo4HyWbdjm6NQ7bMwM4yqpk0zgFAYiXbCmyu4/fynty4uMVLH
# WFgL2GSah72b3e9HGmtaWBZ5P+LeJlRXhIS6xUpCwN8vbf7YsBR7L2goTkrCBCqP
# 7vPPBCwDcI2FW9uDTIdp+TUfs6q898/dWscmYgdDAZ0YTPkNi3oAvZs1U5soSjjG
# 0EE5DmzP9LC8anivuuvMcx+xQnqbbVT1CAVWJaNRvRF889C3l/btD4SS8ELC3LIY
# wcz/i8PPtI4bwgiQB1y5yzn9tSBrAyKrYMS39DYY/vkBRkXI+tNT2181IRSDcUvB
# mlI8T2XOzXdMMJlbur6HuUPSqLRsUJM9wJoPd2y+Kg8A3xkBRetM/GbsV6y2guLf
# Q/zpAqaYrFUgABYEH6UdjSnx81cxx08De3aocgwAnLDCAeuwwRat6uMpgFwQ++ch
# eW4RpmVmVVV7q2kVK1ScVLqtpgxMcInnSm1UMrL6A1S5aN8S6//t6mAzSXq7SIxm
# RGql9WBntQIDAQABo4IB1jCCAdIwDAYDVR0TAQH/BAIwADAOBgNVHQ8BAf8EBAMC
# B4AwPQYDVR0lBDYwNAYKKwYBBAGCN2EBAAYIKwYBBQUHAwMGHCsGAQQBgjdhgszG
# nFWD2aaCdYOctqkmgsH3lGYwHQYDVR0OBBYEFNsA1jmQ27hGwWWiLjqncvcPPKJ1
# MB8GA1UdIwQYMBaAFGtepTTDBcViSiFajqtzYGLUrGOFMGcGA1UdHwRgMF4wXKBa
# oFiGVmh0dHA6Ly93d3cubWljcm9zb2Z0LmNvbS9wa2lvcHMvY3JsL01pY3Jvc29m
# dCUyMElEJTIwVmVyaWZpZWQlMjBDUyUyMEVPQyUyMENBJTIwMDMuY3JsMHQGCCsG
# AQUFBwEBBGgwZjBkBggrBgEFBQcwAoZYaHR0cDovL3d3dy5taWNyb3NvZnQuY29t
# L3BraW9wcy9jZXJ0cy9NaWNyb3NvZnQlMjBJRCUyMFZlcmlmaWVkJTIwQ1MlMjBF
# T0MlMjBDQSUyMDAzLmNydDBUBgNVHSAETTBLMEkGBFUdIAAwQTA/BggrBgEFBQcC
# ARYzaHR0cDovL3d3dy5taWNyb3NvZnQuY29tL3BraW9wcy9Eb2NzL1JlcG9zaXRv
# cnkuaHRtMA0GCSqGSIb3DQEBDAUAA4ICAQAtZFmPpSEKSP4SLCpGic7Dqii3l5QE
# ld5NDOPDMIM5koef7xlNPUWDLakCPrdppnCa/deunODDlA/CMByMUhofpb7E+Cvn
# mqfNRMXRvmP8/8tjd92gDgt7NayNq0snTAY8A4xfdrhv2wwdYGH14EMViqLI3x9e
# KJ97ISB2deIQe/u/tfsU0iXr3WuwJmlQ6c8Esp/aHgcNMFo/u04m4LjxtlIOWaMt
# efx9sd795SIriM9EqRVGkWCykiA9csJ+xZT1D+61K46CZJ90iN0bwYnmUYL4GCFt
# vXUnlgjog4YmMnn9+TUq1CdvKNeW30l2AzHdbLad89go237LqCeGMmU6nf0nv7Gs
# yDWJSJ3FbI/NbkYK6QDJ/I6DZjwF5Twvn1ee8DC2p6KrLDflfCTFKLoMWeDtsqn7
# IwQcFxdSFC5uBIOAdlfA1FkqypZ1XRzB2RT4GxRKP+9+9gKo31N+/y9LrxGU4RD2
# 3uZtXfx589gtYOaC3/KVMXKcjHee3DeL+V3MjEA8bW7o5Va9pQl5tglBcnYViYwb
# JyvHR7Tsvc0vqC/uulCmbfJr02n8TsK0OtOT9Qt45pKKlG6hVjoG/6KFAD9tpw5w
# 9brPc+hfxlqzSkJPw/w+fn856TJNdC5yDdO+lIWpkHTy/HiyrTsKBS+W26DLkxgl
# Np8ZKTLzTN4UejCCBygwggUQoAMCAQICEzMAAAAVBT5uGY6TKdkAAAAAABUwDQYJ
# KoZIhvcNAQEMBQAwYzELMAkGA1UEBhMCVVMxHjAcBgNVBAoTFU1pY3Jvc29mdCBD
# b3Jwb3JhdGlvbjE0MDIGA1UEAxMrTWljcm9zb2Z0IElEIFZlcmlmaWVkIENvZGUg
# U2lnbmluZyBQQ0EgMjAyMTAeFw0yNjAzMjYxODExMjhaFw0zMTAzMjYxODExMjha
# MFoxCzAJBgNVBAYTAlVTMR4wHAYDVQQKExVNaWNyb3NvZnQgQ29ycG9yYXRpb24x
# KzApBgNVBAMTIk1pY3Jvc29mdCBJRCBWZXJpZmllZCBDUyBFT0MgQ0EgMDMwggIi
# MA0GCSqGSIb3DQEBAQUAA4ICDwAwggIKAoICAQDg9Ms9AqovDnMePvMOe+KybhCd
# 8+lokzYORlS3kBVXseecbyGwBcsenlm5bLtMGPjiIFLzBQF+ghlVV/U29q5GcdeE
# EBCHTTGhL2koIrLc4UrliMRcbv9mOMtR/l7/xAmv0Fx4BJHn1dHt37fvrBqXmKjK
# fGf5DpyO/+hnV7TEreMtS19iO+bjZ/9Hnpg3PCk0e7YSbRTFkx97FZwRWpC4s3Ne
# pRfRXQh/WMAj7JmsYeVZohi4TF5yW2JMrJZqwHcyzJZYtD2Hlno5ZEJkdiZcEaxH
# OobmwO06Z1J9c23ps9PGIhGaq1sKLEAz9Doc5rLkYWGteDrscKhAp2kIc/oYlH9I
# j6BkOqqgWINEkEtC8ZNG1Mak+h3o65aj0iQKmdxW7IZaHO5cuyoMi+KtYfXeIIg3
# sVIbS2EL8kUtsDGdEqNqAq/isqTi1jXqLe6iKp1ni1SPdvPW9G03CTsYF68b/yuI
# QRwbdoBCXemMNJCS0dorCRY4b2WAAy4ng7SANcEgrBgZf535+QfLU5hGzrKjIpbM
# abauWb5FKWUKkMsPcXFkXRWO4noKPm4KWlFypqOpbJ/KONVReIlxHQRegAOBzIhR
# B7gr9IDQ1sc2MgOgQ+xVGW4oq4HD0mfAiwiyLskZrkaQ7JoanYjBNcR9RS26YxAV
# bcBtLitFTzCIEg5ZdQIDAQABo4IB3DCCAdgwDgYDVR0PAQH/BAQDAgGGMBAGCSsG
# AQQBgjcVAQQDAgEAMB0GA1UdDgQWBBRrXqU0wwXFYkohWo6rc2Bi1KxjhTBUBgNV
# HSAETTBLMEkGBFUdIAAwQTA/BggrBgEFBQcCARYzaHR0cDovL3d3dy5taWNyb3Nv
# ZnQuY29tL3BraW9wcy9Eb2NzL1JlcG9zaXRvcnkuaHRtMBkGCSsGAQQBgjcUAgQM
# HgoAUwB1AGIAQwBBMBIGA1UdEwEB/wQIMAYBAf8CAQAwHwYDVR0jBBgwFoAU2UEp
# sA8PY2zvadf1zSmepEhqMOYwcAYDVR0fBGkwZzBloGOgYYZfaHR0cDovL3d3dy5t
# aWNyb3NvZnQuY29tL3BraW9wcy9jcmwvTWljcm9zb2Z0JTIwSUQlMjBWZXJpZmll
# ZCUyMENvZGUlMjBTaWduaW5nJTIwUENBJTIwMjAyMS5jcmwwfQYIKwYBBQUHAQEE
# cTBvMG0GCCsGAQUFBzAChmFodHRwOi8vd3d3Lm1pY3Jvc29mdC5jb20vcGtpb3Bz
# L2NlcnRzL01pY3Jvc29mdCUyMElEJTIwVmVyaWZpZWQlMjBDb2RlJTIwU2lnbmlu
# ZyUyMFBDQSUyMDIwMjEuY3J0MA0GCSqGSIb3DQEBDAUAA4ICAQBdbiI8zwXLX8gl
# JEh/8Q22UMCUhWBO46Z9FPhwOR3mdlqRVLkYOon/MczUwrjDhx3X99SPH5PSflkG
# oTvnO9ZWHM5YFVYpO7NYuB+mfVSGAGZwiGOASWk0i2B7vn9nElJJmoiXxugfH5Yd
# BsrUgTt0AFNXkzmqTgk+S1Hxb1u/0HCqEHVZPk2A/6eJXYbtpRM5Fcz00jisUl9B
# RZgSebODV85bBzOveqyC3f0PnHCxRJNhMb8xP/sB/VI7pf2rheSV7zqUSv8vn/fI
# MblXeaVIlpqoq8SP9BJMjE/CoVXJxnkZQRM1Fa7kN9yztvReOhxSgPgpZx/Xl/jk
# wyEFVJTBfBp3sTgfIc/pmqv2ehtakL2AEj78EmOPQohxJT3wyX+P78GA25tLpAvz
# j3RMMHd8z18ZuuVi+60MAzGpOASH1L8Nlr3fZRZnQO+pyye2DCvYmHaIfdUgYJqn
# 7noxxGVv89+RaETh1tgCDvwNpFCSG7vl5A4ako+2fx409r9TWjXC7Oif1IQ5ZJzB
# 4Rf8GvBiHYjvMmHpledp1FGRLdSRFVpC3/OKpZY6avIqZp7+8pP/WQP903DdgrvA
# T6W4xPOBxXPa4tGksN3SuqJaiFYHSNyeBufn8iseujW4IbBSbHD4BPqbF3qZ+7nG
# 9d/d/G2/Lx4kH9cCmBfmsZdSkHmukDCCB54wggWGoAMCAQICEzMAAAAHh6M0o3ul
# jhwAAAAAAAcwDQYJKoZIhvcNAQEMBQAwdzELMAkGA1UEBhMCVVMxHjAcBgNVBAoT
# FU1pY3Jvc29mdCBDb3Jwb3JhdGlvbjFIMEYGA1UEAxM/TWljcm9zb2Z0IElkZW50
# aXR5IFZlcmlmaWNhdGlvbiBSb290IENlcnRpZmljYXRlIEF1dGhvcml0eSAyMDIw
# MB4XDTIxMDQwMTIwMDUyMFoXDTM2MDQwMTIwMTUyMFowYzELMAkGA1UEBhMCVVMx
# HjAcBgNVBAoTFU1pY3Jvc29mdCBDb3Jwb3JhdGlvbjE0MDIGA1UEAxMrTWljcm9z
# b2Z0IElEIFZlcmlmaWVkIENvZGUgU2lnbmluZyBQQ0EgMjAyMTCCAiIwDQYJKoZI
# hvcNAQEBBQADggIPADCCAgoCggIBALLwwK8ZiCji3VR6TElsaQhVCbRS/3pK+MHr
# JSj3Zxd3KU3rlfL3qrZilYKJNqztA9OQacr1AwoNcHbKBLbsQAhBnIB34zxf52bD
# pIO3NJlfIaTE/xrweLoQ71lzCHkD7A4As1Bs076Iu+mA6cQzsYYH/Cbl1icwQ6C6
# 5rU4V9NQhNUwgrx9rGQ//h890Q8JdjLLw0nV+ayQ2Fbkd242o9kH82RZsH3HEyqj
# AB5a8+Ae2nPIPc8sZU6ZE7iRrRZywRmrKDp5+TcmJX9MRff241UaOBs4NmHOyke8
# oU1TYrkxh+YeHgfWo5tTgkoSMoayqoDpHOLJs+qG8Tvh8SnifW2Jj3+ii11TS8/F
# GngEaNAWrbyfNrC69oKpRQXY9bGH6jn9NEJv9weFxhTwyvx9OJLXmRGbAUXN1U9n
# f4lXezky6Uh/cgjkVd6CGUAf0K+Jw+GE/5VpIVbcNr9rNE50Sbmy/4RTCEGvOq3G
# hjITbCa4crCzTTHgYYjHs1NbOc6brH+eKpWLtr+bGecy9CrwQyx7S/BfYJ+ozst7
# +yZtG2wR461uckFu0t+gCwLdN0A6cFtSRtR8bvxVFyWwTtgMMFRuBa3vmUOTnfKL
# sLefRaQcVTgRnzeLzdpt32cdYKp+dhr2ogc+qM6K4CBI5/j4VFyC4QFeUP2YAidL
# tvpXRRo3AgMBAAGjggI1MIICMTAOBgNVHQ8BAf8EBAMCAYYwEAYJKwYBBAGCNxUB
# BAMCAQAwHQYDVR0OBBYEFNlBKbAPD2Ns72nX9c0pnqRIajDmMFQGA1UdIARNMEsw
# SQYEVR0gADBBMD8GCCsGAQUFBwIBFjNodHRwOi8vd3d3Lm1pY3Jvc29mdC5jb20v
# cGtpb3BzL0RvY3MvUmVwb3NpdG9yeS5odG0wGQYJKwYBBAGCNxQCBAweCgBTAHUA
# YgBDAEEwDwYDVR0TAQH/BAUwAwEB/zAfBgNVHSMEGDAWgBTIftJqhSobyhmYBAcn
# z1AQT2ioojCBhAYDVR0fBH0wezB5oHegdYZzaHR0cDovL3d3dy5taWNyb3NvZnQu
# Y29tL3BraW9wcy9jcmwvTWljcm9zb2Z0JTIwSWRlbnRpdHklMjBWZXJpZmljYXRp
# b24lMjBSb290JTIwQ2VydGlmaWNhdGUlMjBBdXRob3JpdHklMjAyMDIwLmNybDCB
# wwYIKwYBBQUHAQEEgbYwgbMwgYEGCCsGAQUFBzAChnVodHRwOi8vd3d3Lm1pY3Jv
# c29mdC5jb20vcGtpb3BzL2NlcnRzL01pY3Jvc29mdCUyMElkZW50aXR5JTIwVmVy
# aWZpY2F0aW9uJTIwUm9vdCUyMENlcnRpZmljYXRlJTIwQXV0aG9yaXR5JTIwMjAy
# MC5jcnQwLQYIKwYBBQUHMAGGIWh0dHA6Ly9vbmVvY3NwLm1pY3Jvc29mdC5jb20v
# b2NzcDANBgkqhkiG9w0BAQwFAAOCAgEAfyUqnv7Uq+rdZgrbVyNMul5skONbhls5
# fccPlmIbzi+OwVdPQ4H55v7VOInnmezQEeW4LqK0wja+fBznANbXLB0KrdMCbHQp
# bLvG6UA/Xv2pfpVIE1CRFfNF4XKO8XYEa3oW8oVH+KZHgIQRIwAbyFKQ9iyj4aOW
# eAzwk+f9E5StNp5T8FG7/VEURIVWArbAzPt9ThVN3w1fAZkF7+YU9kbq1bCR2YD+
# MtunSQ1Rft6XG7b4e0ejRA7mB2IoX5hNh3UEauY0byxNRG+fT2MCEhQl9g2i2fs6
# VOG19CNep7SquKaBjhWmirYyANb0RJSLWjinMLXNOAga10n8i9jqeprzSMU5ODmr
# MCJE12xS/NWShg/tuLjAsKP6SzYZ+1Ry358ZTFcx0FS/mx2vSoU8s8HRvy+rnXqy
# UJ9HBqS0DErVLjQwK8VtsBdekBmdTbQVoCgPCqr+PDPB3xajYnzevs7eidBsM71P
# INK2BoE2UfMwxCCX3mccFgx6UsQeRSdVVVNSyALQe6PT12418xon2iDGE81OGCre
# LzDcMAZnrUAx4XQLUz6ZTl65yPUiOh3k7Yww94lDf+8oG2oZmDh5O1Qe38E+M3vh
# KwmzIeoB1dVLlz4i3IpaDcR+iuGjH2TdaC1ZOmBXiCRKJLj4DT2uhJ04ji+tHD6n
# 58vhavFIrmcxghqUMIIakAIBATBxMFoxCzAJBgNVBAYTAlVTMR4wHAYDVQQKExVN
# aWNyb3NvZnQgQ29ycG9yYXRpb24xKzApBgNVBAMTIk1pY3Jvc29mdCBJRCBWZXJp
# ZmllZCBDUyBFT0MgQ0EgMDMCEzMADlCgHMDpGqhTOBMAAAAOUKAwDQYJYIZIAWUD
# BAIBBQCgXjAQBgorBgEEAYI3AgEMMQIwADAZBgkqhkiG9w0BCQMxDAYKKwYBBAGC
# NwIBBDAvBgkqhkiG9w0BCQQxIgQgf49aFhGlGRCu5w6z4V3M9Uf0CesYfomHu+Lw
# XV94BqwwDQYJKoZIhvcNAQEBBQAEggGAA7aAAX1a/lD/MbGGLvvq8mDaZVgpAfcH
# lyjv+TN0MgfnPhe3lm2cZykvzQCPvSwLJtGrZZykqE0QToWYC1eGnfSF2NKIOmfo
# kRDCmgwqFd23tsqr1pDAORTe+iNJdAtxZTzeC0mFNx8roWHRLp5DKo7mVGgxkQPH
# 7/HCmM43Zn4eQRYxB28KNpPtnDxtnyIieTBwqcwKxec21oekgjKMZIr63JIWwHNT
# qr7iWL5UxX9ed1l0PJr3nukyoH73sg/rKlzhfvOmaBC8H1G+D7mkw0ULqTmb5SJT
# B9dVXvOVP2iNGA2w+VuterdUr7bDBBkDWrXJANFg/LacDe7J1ao4gn7iY80urWkY
# zSdxdoney63uyLw+N4NxDG/Er7Tytmg/xa5LsB6Jb11v1szJyV6TXrPESvhiVXxJ
# B5Tr+9G7XBK8Dc0y1Enihr+UOrYAm+6GoqfAZSiSm0Wo7ZH0CEB7IhTn3irlEkkj
# HkGMmqRR8e3ifK2N890CzbelkH2dXkj8oYIYFDCCGBAGCisGAQQBgjcDAwExghgA
# MIIX/AYJKoZIhvcNAQcCoIIX7TCCF+kCAQMxDzANBglghkgBZQMEAgEFADCCAWIG
# CyqGSIb3DQEJEAEEoIIBUQSCAU0wggFJAgEBBgorBgEEAYRZCgMBMDEwDQYJYIZI
# AWUDBAIBBQAEIOlHzbqdXUFewBNkOlD//uMBQPAQ/BX75wt5lj8O1pu+AgZrJPFc
# 9ogYEzIwMjYxMjIzMDkxMjUxLjE2OFowBIACAfSggeGkgd4wgdsxCzAJBgNVBAYT
# AlVTMRMwEQYDVQQIEwpXYXNoaW5ndG9uMRAwDgYDVQQHEwdSZWRtb25kMR4wHAYD
# VQQKExVNaWNyb3NvZnQgQ29ycG9yYXRpb24xJTAjBgNVBAsTHE1pY3Jvc29mdCBB
# bWVyaWNhIE9wZXJhdGlvbnMxJzAlBgNVBAsTHm5TaGllbGQgVFNTIEVTTjo3ODAw
# LTA1RTAtRDk0NzE1MDMGA1UEAxMsTWljcm9zb2Z0IFB1YmxpYyBSU0EgVGltZSBT
# dGFtcGluZyBBdXRob3JpdHmggg8hMIIHgjCCBWqgAwIBAgITMwAAAAXlzw//Zi7J
# hwAAAAAABTANBgkqhkiG9w0BAQwFADB3MQswCQYDVQQGEwJVUzEeMBwGA1UEChMV
# TWljcm9zb2Z0IENvcnBvcmF0aW9uMUgwRgYDVQQDEz9NaWNyb3NvZnQgSWRlbnRp
# dHkgVmVyaWZpY2F0aW9uIFJvb3QgQ2VydGlmaWNhdGUgQXV0aG9yaXR5IDIwMjAw
# HhcNMjAxMTE5MjAzMjMxWhcNMzUxMTE5MjA0MjMxWjBhMQswCQYDVQQGEwJVUzEe
# MBwGA1UEChMVTWljcm9zb2Z0IENvcnBvcmF0aW9uMTIwMAYDVQQDEylNaWNyb3Nv
# ZnQgUHVibGljIFJTQSBUaW1lc3RhbXBpbmcgQ0EgMjAyMDCCAiIwDQYJKoZIhvcN
# AQEBBQADggIPADCCAgoCggIBAJ5851Jj/eDFnwV9Y7UGIqMcHtfnlzPREwW9ZUZH
# d5HBXXBvf7KrQ5cMSqFSHGqg2/qJhYqOQxwuEQXG8kB41wsDJP5d0zmLYKAY8Zxv
# 3lYkuLDsfMuIEqvGYOPURAH+Ybl4SJEESnt0MbPEoKdNihwM5xGv0rGofJ1qOYST
# Ncc55EbBT7uq3wx3mXhtVmtcCEr5ZKTkKKE1CxZvNPWdGWJUPC6e4uRfWHIhZcgC
# sJ+sozf5EeH5KrlFnxpjKKTavwfFP6XaGZGWUG8TZaiTogRoAlqcevbiqioUz1Yt
# 4FRK53P6ovnUfANjIgM9JDdJ4e0qiDRm5sOTiEQtBLGd9Vhd1MadxoGcHrRCsS5r
# O9yhv2fjJHrmlQ0EIXmp4DhDBieKUGR+eZ4CNE3ctW4uvSDQVeSp9h1SaPV8UWEf
# yTxgGjOsRpeexIveR1MPTVf7gt8hY64XNPO6iyUGsEgt8c2PxF87E+CO7A28TpjN
# q5eLiiunhKbq0XbjkNoU5JhtYUrlmAbpxRjb9tSreDdtACpm3rkpxp7AQndnI0Sh
# u/fk1/rE3oWsDqMX3jjv40e8KN5YsJBnczyWB4JyeeFMW3JBfdeAKhzohFe8U5w9
# WuvcP1E8cIxLoKSDzCCBOu0hWdjzKNu8Y5SwB1lt5dQhABYyzR3dxEO/T1K/BVF3
# rV69AgMBAAGjggIbMIICFzAOBgNVHQ8BAf8EBAMCAYYwEAYJKwYBBAGCNxUBBAMC
# AQAwHQYDVR0OBBYEFGtpKDo1L0hjQM972K9J6T7ZPdshMFQGA1UdIARNMEswSQYE
# VR0gADBBMD8GCCsGAQUFBwIBFjNodHRwOi8vd3d3Lm1pY3Jvc29mdC5jb20vcGtp
# b3BzL0RvY3MvUmVwb3NpdG9yeS5odG0wEwYDVR0lBAwwCgYIKwYBBQUHAwgwGQYJ
# KwYBBAGCNxQCBAweCgBTAHUAYgBDAEEwDwYDVR0TAQH/BAUwAwEB/zAfBgNVHSME
# GDAWgBTIftJqhSobyhmYBAcnz1AQT2ioojCBhAYDVR0fBH0wezB5oHegdYZzaHR0
# cDovL3d3dy5taWNyb3NvZnQuY29tL3BraW9wcy9jcmwvTWljcm9zb2Z0JTIwSWRl
# bnRpdHklMjBWZXJpZmljYXRpb24lMjBSb290JTIwQ2VydGlmaWNhdGUlMjBBdXRo
# b3JpdHklMjAyMDIwLmNybDCBlAYIKwYBBQUHAQEEgYcwgYQwgYEGCCsGAQUFBzAC
# hnVodHRwOi8vd3d3Lm1pY3Jvc29mdC5jb20vcGtpb3BzL2NlcnRzL01pY3Jvc29m
# dCUyMElkZW50aXR5JTIwVmVyaWZpY2F0aW9uJTIwUm9vdCUyMENlcnRpZmljYXRl
# JTIwQXV0aG9yaXR5JTIwMjAyMC5jcnQwDQYJKoZIhvcNAQEMBQADggIBAF+Idsd+
# bbVaFXXnTHho+k7h2ESZJRWluLE0Oa/pO+4ge/XEizXvhs0Y7+KVYyb4nHlugBes
# nFqBGEdC2IWmtKMyS1OWIviwpnK3aL5JedwzbeBF7POyg6IGG/XhhJ3UqWeWTO+C
# zb1c2NP5zyEh89F72u9UIw+IfvM9lzDmc2O2END7MPnrcjWdQnrLn1Ntday7JSyr
# DvBdmgbNnCKNZPmhzoa8PccOiQljjTW6GePe5sGFuRHzdFt8y+bN2neF7Zu8hTO1
# I64XNGqst8S+w+RUdie8fXC1jKu3m9KGIqF4aldrYBamyh3g4nJPj/LR2CBaLyD+
# 2BuGZCVmoNR/dSpRCxlot0i79dKOChmoONqbMI8m04uLaEHAv4qwKHQ1vBzbV/nG
# 89LDKbRSSvijmwJwxRxLLpMQ/u4xXxFfR4f/gksSkbJp7oqLwliDm/h+w0aJ/U5c
# cnYhYb7vPKNMN+SZDWycU5ODIRfyoGl59BsXR/HpRGtiJquOYGmvA/pk5vC1lcnb
# eMrcWD/26ozePQ/TWfNXKBOmkFpvPE8CH+EeGGWzqTCjdAsno2jzTeNSxlx3glDG
# Jgcdz5D/AAxw9Sdgq/+rY7jjgs7X6fqPTXPmaCAJKVHAP19oEjJIBwD1LyHbaEgB
# xFCogYSOiUIr0Xqcr1nJfiWG2GwYe6ZoAF1bMIIHlzCCBX+gAwIBAgITMwAAAF4u
# EW4cdpzvBQAAAAAAXjANBgkqhkiG9w0BAQwFADBhMQswCQYDVQQGEwJVUzEeMBwG
# A1UEChMVTWljcm9zb2Z0IENvcnBvcmF0aW9uMTIwMAYDVQQDEylNaWNyb3NvZnQg
# UHVibGljIFJTQSBUaW1lc3RhbXBpbmcgQ0EgMjAyMDAeFw0yNjA5MTcxODU3MjNa
# Fw0yNzA5MTQxODU3MjNaMIHbMQswCQYDVQQGEwJVUzETMBEGA1UECBMKV2FzaGlu
# Z3RvbjEQMA4GA1UEBxMHUmVkbW9uZDEeMBwGA1UEChMVTWljcm9zb2Z0IENvcnBv
# cmF0aW9uMSUwIwYDVQQLExxNaWNyb3NvZnQgQW1lcmljYSBPcGVyYXRpb25zMScw
# JQYDVQQLEx5uU2hpZWxkIFRTUyBFU046NzgwMC0wNUUwLUQ5NDcxNTAzBgNVBAMT
# LE1pY3Jvc29mdCBQdWJsaWMgUlNBIFRpbWUgU3RhbXBpbmcgQXV0aG9yaXR5MIIC
# IjANBgkqhkiG9w0BAQEFAAOCAg8AMIICCgKCAgEA1gvOf5GJOt6tgiCImsal0qsT
# NpZZxdPZ0BgboTfVpGX4ciReP1lrOqGv3R6XiKgHqxckp2pqnNRJ6/emfINX3idx
# iueutOYRMa6Geywf+XhIfuDbLOBvWivVAwJgqXq9exjpo4PnjaF0SrAaKu+ECf5k
# L/i0h5pOWIQIHCI3XJVf835ZChkmLvuAvIQ4OalAHaFYrKF8PNmqmc4Lfr6MY0t1
# BcKCtTkuVIlKP6VMjJ8d2vuVZnIT3FaTLJQizcABC1OAb3ZR8MPQACDYfgUOuV+5
# V796DMO7ySpL4OVoMdVcH7mGP5LU+cY4b0OXBUlWRRQDw6F1DuLjFIkrwgOtnUqw
# LmVePfmd9XyVr3JNArx2YUOVhg51wZ0KJml1fsnsfFkhlqo/hx2NCfzvO/2n7Ifl
# uieMVTmlAiIn1mFLZ0Rgdgw9YknK7zPdeWIv8N0GBmK8d4yn05XopzMnAfSt7xXV
# ejk2atcXdGtVBi0IoJHNr/aJ65G3Q9iSWhoxqfMwbprR31qHGEO2ITXVpCFeuWX9
# 1pmYeEGJ5Jwz3t5hPh76TQresBX3od9TqxW0ZeKnku8ndzv48EMyQlh9CX/L+loz
# meFb3BIQgBPyBh0Y9GorOiVh1qb0a+y3xeYdeRBuXq5RswLHADdTYJ4328iHkq9q
# X7t0FmxDjouziOGmQGUCAwEAAaOCAcswggHHMB0GA1UdDgQWBBSQn4797VyQVkhb
# Kvv62rAV6ylG7jAfBgNVHSMEGDAWgBRraSg6NS9IY0DPe9ivSek+2T3bITBsBgNV
# HR8EZTBjMGGgX6BdhltodHRwOi8vd3d3Lm1pY3Jvc29mdC5jb20vcGtpb3BzL2Ny
# bC9NaWNyb3NvZnQlMjBQdWJsaWMlMjBSU0ElMjBUaW1lc3RhbXBpbmclMjBDQSUy
# MDIwMjAuY3JsMHkGCCsGAQUFBwEBBG0wazBpBggrBgEFBQcwAoZdaHR0cDovL3d3
# dy5taWNyb3NvZnQuY29tL3BraW9wcy9jZXJ0cy9NaWNyb3NvZnQlMjBQdWJsaWMl
# MjBSU0ElMjBUaW1lc3RhbXBpbmclMjBDQSUyMDIwMjAuY3J0MAwGA1UdEwEB/wQC
# MAAwFgYDVR0lAQH/BAwwCgYIKwYBBQUHAwgwDgYDVR0PAQH/BAQDAgeAMGYGA1Ud
# IARfMF0wUQYMKwYBBAGCN0yDfQEBMEEwPwYIKwYBBQUHAgEWM2h0dHA6Ly93d3cu
# bWljcm9zb2Z0LmNvbS9wa2lvcHMvRG9jcy9SZXBvc2l0b3J5Lmh0bTAIBgZngQwB
# BAIwDQYJKoZIhvcNAQEMBQADggIBAEW79lPhy+PiUzaKdluIb+ZnLCWQ+h0AoCTe
# h+n+4F78DPqCYIArlLet6k2O0e35wmkYZPVYMgmSsLQeHNyBNRHEFaIe7Aut0CvA
# +UipCAcY1XQq7pjVSOyq5cEy5Pl9NVq+nCqEM6AN00OnGJu+w3gi5joBLYGG0lCj
# nLbc6KzpFTPN3JRsR0OqXxDy4b4qOQ8df2YGB1yzMfYYKO87kY40T5KlUUNQL9CJ
# KPQto93WYQ8EFhI+hqHq7G9y9NwF/7BjizZu7bhbJoX4C9ybfA/sIjfCSBhulWYg
# 0zsEfRzug5MyWb/lZlc1+V6FuA8PifWDqU15Mi18URV/uPtpb+R6jMbvOgG871Hc
# RZjpsln52amTLf/U526cRCxp5Meyjgw01DQ4NYE14od3w8RYR6KE3hbG585OW70n
# mW5RDwc7UWZV0KUvTv7ppgNZn5E5OyyDO/hA16DcnfGvVJ1Hs6i7eXoIIUvgAfqJ
# OSM3UXBH2rrskV+arneJqIRYnsGjdcKmhMz5ZpA8yOLEkDhfHX4bq7ToR6lM2Lpk
# mOLc5b0oHahBl1aippN69lGno6jINvbE+FC0pH0gOu22wMfpbQTSVbufWyKGy9EA
# jDfPK/p/DwPsbGaQ/RVa2RILLNcFtpHRFhccSBSCdVjBdTABr5hy51fHAn7XomWu
# ecLu9IMDMYIHRjCCB0ICAQEweDBhMQswCQYDVQQGEwJVUzEeMBwGA1UEChMVTWlj
# cm9zb2Z0IENvcnBvcmF0aW9uMTIwMAYDVQQDEylNaWNyb3NvZnQgUHVibGljIFJT
# QSBUaW1lc3RhbXBpbmcgQ0EgMjAyMAITMwAAAF4uEW4cdpzvBQAAAAAAXjANBglg
# hkgBZQMEAgEFAKCCBJ8wEQYLKoZIhvcNAQkQAg8xAgUAMBoGCSqGSIb3DQEJAzEN
# BgsqhkiG9w0BCRABBDAcBgkqhkiG9w0BCQUxDxcNMjYxMjIzMDkxMjUxWjAvBgkq
# hkiG9w0BCQQxIgQgOzOIy8alBuUykKn8qGPcWrsTtvgv4Mol2MVzf2f3ZcYwgbkG
# CyqGSIb3DQEJEAIvMYGpMIGmMIGjMIGgBCDZ9WbMO4dGDK2ZdHltUvszCHQIaqqi
# z7eQNuZeUFfuozB8MGWkYzBhMQswCQYDVQQGEwJVUzEeMBwGA1UEChMVTWljcm9z
# b2Z0IENvcnBvcmF0aW9uMTIwMAYDVQQDEylNaWNyb3NvZnQgUHVibGljIFJTQSBU
# aW1lc3RhbXBpbmcgQ0EgMjAyMAITMwAAAF4uEW4cdpzvBQAAAAAAXjCCA2EGCyqG
# SIb3DQEJEAISMYIDUDCCA0yhggNIMIIDRDCCAiwCAQEwggEJoYHhpIHeMIHbMQsw
# CQYDVQQGEwJVUzETMBEGA1UECBMKV2FzaGluZ3RvbjEQMA4GA1UEBxMHUmVkbW9u
# ZDEeMBwGA1UEChMVTWljcm9zb2Z0IENvcnBvcmF0aW9uMSUwIwYDVQQLExxNaWNy
# b3NvZnQgQW1lcmljYSBPcGVyYXRpb25zMScwJQYDVQQLEx5uU2hpZWxkIFRTUyBF
# U046NzgwMC0wNUUwLUQ5NDcxNTAzBgNVBAMTLE1pY3Jvc29mdCBQdWJsaWMgUlNB
# IFRpbWUgU3RhbXBpbmcgQXV0aG9yaXR5oiMKAQEwBwYFKw4DAhoDFQDerh3ZsDx8
# cNiNdj8L5q428f/oBaBnMGWkYzBhMQswCQYDVQQGEwJVUzEeMBwGA1UEChMVTWlj
# cm9zb2Z0IENvcnBvcmF0aW9uMTIwMAYDVQQDEylNaWNyb3NvZnQgUHVibGljIFJT
# QSBUaW1lc3RhbXBpbmcgQ0EgMjAyMDANBgkqhkiG9w0BAQsFAAIFAO7WB04wIhgP
# MjAyNjEyMjMwODM5NDJaGA8yMDI2MTIyNDA4Mzk0MlowdzA9BgorBgEEAYRZCgQB
# MS8wLTAKAgUA7tYHTgIBADAKAgEAAgIU5wIB/zAHAgEAAgISOzAKAgUA7tdYzgIB
# ADA2BgorBgEEAYRZCgQCMSgwJjAMBgorBgEEAYRZCgMCoAowCAIBAAIDB6EgoQow
# CAIBAAIDAYagMA0GCSqGSIb3DQEBCwUAA4IBAQAWepi2pPR1D+LVWIj2fLJ+XimQ
# UmUKUwzaWYG44PAyz0LhaPxDA8MyMlDd/FL45Bu3gdUG3A8IghZUtFYhDOhiof8K
# fZZsfSacrIHgpaKZ+cSXVk7BLfoEigXirx+3h/ot6nZ616VB2clPqeGVMCKOPEo6
# kciXsskbFlrbVhw9DKiw1anSQzyVlhO0/3W70G0Fuk2z69yGTzdCPgsTKyJqj5k9
# ICHOUWd8gnmHpP/MWUy0xk80Kz09YWFYBrHCgjRy/xe84eQb/kSs62YFsRt/mTqK
# i7yEQ9ryvl14aBePgBZWhBg9OqQ7y4DAHipdGQAijZ2d4JczveJtb8TWbQ7gMA0G
# CSqGSIb3DQEBAQUABIICAGWpz1BimtA6Bf7SSrBAhYf28mmRj9Y79WmuetkXZ0eK
# tPzCu7T0dHT7sMpP6LQb59xLz/+A0/2wDD32vTUuhjKWKmUK39+j0WE3Fv1xwob1
# OLkKqAZrbSWoy+ZuJpjqvJzvgeeHRGTTe7XNhDkgklafyz6s4qCQHFmboR1h7MUu
# P0wv3yQsLu6Qkz9jsNm44uN6FBx7Ae1EHozEeqjFAKhKlc97K+ER/ZYV0n9APXs7
# 0chqh2l9075gY4Bfem7o/+72l6yeikP01iJBTTbS/jmDdndLyCUGnR5MbAIwAjBK
# UszzwXLkebpItoDuMDIe5FdG3ueVOds0P4UwgeYISBVFk5Vt+vafExfECVfpnfia
# PnHLzhhIW4NeC3TeKmSVBMyZ1tbUXY1A4QWMecdr1v//J/SiquLV+EvBdwdt7Wmk
# ZLq+1d59Hnen05XN3cldHPDBMKkYxtlTLfiGU7cN3euZ6/CjaFJVMk81jjDtH9at
# C6kty+F0liGVMhtsfDofJXmW5YzGSlcLs/x4IATcM0mokPFC4EYDuG/+HzZeUsJr
# seYXzgrza4bvw07Ss21GB9WghcXihCKQrXqa64aFTwhwiBD8Mp8OEeu6CO5XmHei
# vrUDTR1NFlhpUPKIL0sUnv7/uF7xt8Hc022JD3zV9XMbH5s7GC2ryA7n4F+fZcHL
# SIG # End signature block

