# Run several Claude Desktop accounts side by side on Windows. Unofficial.
#
# Usage (PowerShell):
#   .\claude-profile.ps1 install   <Name> [color]    # red orange yellow green teal blue indigo purple pink, or hue 0-360
#   .\claude-profile.ps1 launch    <Name> [claude://url]
#   .\claude-profile.ps1 list
#   .\claude-profile.ps1 uninstall <Name> [-RemoveData]
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true, Position = 0)][ValidateSet('install', 'launch', 'list', 'uninstall')][string]$Command,
  [Parameter(Position = 1)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$Name,
  [Parameter(Position = 2)][string]$Option,
  [switch]$RemoveData
)
$ErrorActionPreference = 'Stop'

$Root   = Join-Path $env:LOCALAPPDATA 'ClaudeProfiles'
$Self   = Join-Path $Root 'claude-profiles.ps1'
$Colors = @{ red = 0; orange = 25; yellow = 50; green = 140; teal = 180; blue = 210; indigo = 240; purple = 270; pink = 330 }

if ($Command -ne 'list') {
  if (-not $Name) { throw "'$Command' needs a profile name." }
  $ProfileDir = Join-Path $Root $Name
  $IconPath   = Join-Path $ProfileDir 'icon.ico'
  $DataDir    = Join-Path $env:APPDATA "Claude-$Name"
  $AppId      = "ClaudeProfiles.$Name"
  $Links      = 'Desktop', 'Programs' | ForEach-Object { Join-Path ([Environment]::GetFolderPath($_)) "Claude ($Name).lnk" }
  $LaunchArgs = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$Self`" launch `"$Name`""
}

function Get-Claude {
  $pkg = Get-AppxPackage -Name 'Claude' -ErrorAction SilentlyContinue |
         Where-Object { $_.Publisher -like '*Anthropic*' } | Select-Object -First 1
  $exe = (Get-Command 'claude-desktop.exe' -ErrorAction SilentlyContinue).Source   # Store/MSIX alias
  $iconSource = $null
  if ($pkg) {
    $png = Join-Path $pkg.InstallLocation 'assets\Square44x44Logo.targetsize-256.png'
    $iconSource = if (Test-Path $png) { $png } else { Join-Path $pkg.InstallLocation 'app\Claude.exe' }
  }
  if (-not $exe) {                                                                 # classic installer
    $exe = Get-ChildItem "$env:LOCALAPPDATA\AnthropicClaude" -Filter 'claude.exe' -Recurse -ErrorAction SilentlyContinue |
           Where-Object { $_.DirectoryName -match '\\app-[\d.]+$' } |
           Sort-Object LastWriteTime -Descending | Select-Object -First 1 -ExpandProperty FullName
    if ($exe) { $iconSource = $exe }
  }
  if (-not $exe) { throw 'Claude Desktop was not found. Install it from https://claude.ai/download first.' }
  [pscustomobject]@{ Exe = $exe; Package = $pkg; IconSource = $iconSource }
}

function Get-ProfileProcessIds([string]$dir) {
  $pattern = 'user-data-dir="?' + [regex]::Escape($dir) + '("|\s|$)'
  @(Get-CimInstance Win32_Process -Filter "Name='Claude.exe'" |
    Where-Object { $_.CommandLine -match $pattern } | ForEach-Object { [uint32]$_.ProcessId })
}

function Import-Native {
  if ('ClaudeProfilesNative' -as [type]) { return }
  Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;

public static class ClaudeProfilesNative {
  // ---------- recolored .ico ----------
  public static void MakeIcon(Bitmap src, double hue, string icoPath) {
    var img = new Bitmap(256, 256, PixelFormat.Format32bppArgb);
    using (var g = Graphics.FromImage(img)) { g.InterpolationMode = InterpolationMode.HighQualityBicubic; g.DrawImage(src, 0, 0, 256, 256); }
    for (int y = 0; y < 256; y++) for (int x = 0; x < 256; x++) {
      Color c = img.GetPixel(x, y);
      if (c.A == 0 || c.GetSaturation() < 0.15f) continue;              // keep white/grey/transparent
      img.SetPixel(x, y, FromHsl(c.A, hue % 360, c.GetSaturation(), c.GetBrightness()));
    }
    int[] sizes = { 256, 64, 48, 32, 16 };
    var pngs = new List<byte[]>();
    foreach (int sz in sizes) {
      using (var b = new Bitmap(sz, sz, PixelFormat.Format32bppArgb)) {
        using (var g = Graphics.FromImage(b)) { g.InterpolationMode = InterpolationMode.HighQualityBicubic; g.DrawImage(img, 0, 0, sz, sz); }
        using (var ms = new MemoryStream()) { b.Save(ms, ImageFormat.Png); pngs.Add(ms.ToArray()); }
      }
    }
    img.Dispose();
    using (var w = new BinaryWriter(File.Create(icoPath))) {
      w.Write((ushort)0); w.Write((ushort)1); w.Write((ushort)sizes.Length);
      int off = 6 + 16 * sizes.Length;
      for (int i = 0; i < sizes.Length; i++) {
        byte d = (byte)(sizes[i] >= 256 ? 0 : sizes[i]);
        w.Write(d); w.Write(d); w.Write((byte)0); w.Write((byte)0);
        w.Write((ushort)1); w.Write((ushort)32); w.Write((uint)pngs[i].Length); w.Write((uint)off);
        off += pngs[i].Length;
      }
      foreach (var p in pngs) w.Write(p);
    }
  }
  static Color FromHsl(int a, double h, double s, double l) {
    double c = (1 - Math.Abs(2 * l - 1)) * s, hp = h / 60.0, x = c * (1 - Math.Abs(hp % 2 - 1)), m = l - c / 2, r = 0, g = 0, b = 0;
    switch (((int)Math.Floor(hp)) % 6) {
      case 0: r = c; g = x; break; case 1: r = x; g = c; break; case 2: g = c; b = x; break;
      case 3: g = x; b = c; break; case 4: r = x; b = c; break; default: r = c; b = x; break;
    }
    return Color.FromArgb(a, Clamp(r + m), Clamp(g + m), Clamp(b + m));
  }
  static int Clamp(double v) { return Math.Max(0, Math.Min(255, (int)Math.Round(v * 255))); }

  // ---------- per-window taskbar identity + icon ----------
  [StructLayout(LayoutKind.Sequential)] public struct PROPERTYKEY { public Guid fmtid; public uint pid; }
  [StructLayout(LayoutKind.Explicit, Size = 24)] public struct PROPVARIANT { [FieldOffset(0)] public ushort vt; [FieldOffset(8)] public IntPtr p; }
  [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IPropertyStore {
    [PreserveSig] int GetCount(out uint c);
    [PreserveSig] int GetAt(uint i, out PROPERTYKEY k);
    [PreserveSig] int GetValue(ref PROPERTYKEY k, out PROPVARIANT v);
    [PreserveSig] int SetValue(ref PROPERTYKEY k, ref PROPVARIANT v);
    [PreserveSig] int Commit();
  }
  delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("shell32.dll")] static extern int SHGetPropertyStoreForWindow(IntPtr h, ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out IPropertyStore ps);
  [DllImport("ole32.dll")] static extern int PropVariantClear(ref PROPVARIANT pv);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern int GetWindowTextLength(IntPtr h);
  [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
  [DllImport("user32.dll")] static extern int GetSystemMetrics(int i);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr LoadImage(IntPtr hi, string name, uint type, int cx, int cy, uint flags);
  [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
  static readonly Guid AUM = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");

  static void SetStr(IPropertyStore ps, uint pid, string val) {
    var k = new PROPERTYKEY { fmtid = AUM, pid = pid };
    var v = new PROPVARIANT { vt = 31, p = Marshal.StringToCoTaskMemUni(val) };   // VT_LPWSTR
    ps.SetValue(ref k, ref v);
    PropVariantClear(ref v);
  }

  public static int BrandWindows(uint[] pids, string appId, string icon, string relaunchCmd, string displayName) {
    var set = new HashSet<uint>(pids);
    var wins = new List<IntPtr>();
    EnumWindows((h, l) => {
      uint pid; GetWindowThreadProcessId(h, out pid);
      if (set.Contains(pid) && IsWindowVisible(h) && GetWindowTextLength(h) > 0 && GetWindow(h, 4) == IntPtr.Zero) wins.Add(h);
      return true;
    }, IntPtr.Zero);
    IntPtr big   = LoadImage(IntPtr.Zero, icon, 1, GetSystemMetrics(11), GetSystemMetrics(12), 0x10);
    IntPtr small = LoadImage(IntPtr.Zero, icon, 1, GetSystemMetrics(49), GetSystemMetrics(50), 0x10);
    foreach (var h in wins) {
      Guid iid = typeof(IPropertyStore).GUID;
      IPropertyStore ps;
      if (SHGetPropertyStoreForWindow(h, ref iid, out ps) == 0) {
        SetStr(ps, 2, relaunchCmd);   // RelaunchCommand (used when pinned)
        SetStr(ps, 3, icon);          // RelaunchIconResource
        SetStr(ps, 4, displayName);   // RelaunchDisplayNameResource
        SetStr(ps, 5, appId);         // AppUserModel.ID -> own taskbar button
        ps.Commit();
        Marshal.ReleaseComObject(ps);
      }
      SendMessage(h, 0x80, (IntPtr)1, big);     // WM_SETICON big
      SendMessage(h, 0x80, IntPtr.Zero, small); // WM_SETICON small
    }
    return wins.Count;
  }
}
'@
}

function New-Shortcut([string]$path) {
  $s = (New-Object -ComObject WScript.Shell).CreateShortcut($path)
  $s.TargetPath   = 'powershell.exe'
  $s.Arguments    = $LaunchArgs
  $s.IconLocation = $IconPath
  $s.Save()
}

switch ($Command) {
  'install' {
    if (-not $Option) { $Option = 'blue' }
    $hue = 0.0
    if ($Colors.ContainsKey($Option)) { $hue = $Colors[$Option] }
    elseif (-not [double]::TryParse($Option, [ref]$hue)) { throw "Unknown color '$Option'." }
    $claude = Get-Claude
    New-Item -ItemType Directory -Force -Path $ProfileDir | Out-Null
    if ($PSCommandPath -ne $Self) { Copy-Item -LiteralPath $PSCommandPath -Destination $Self -Force }

    Import-Native
    Add-Type -AssemblyName System.Drawing
    $src = if ($claude.IconSource -like '*.png') { New-Object System.Drawing.Bitmap $claude.IconSource }
           else { [System.Drawing.Icon]::ExtractAssociatedIcon($claude.IconSource).ToBitmap() }
    [ClaudeProfilesNative]::MakeIcon($src, $hue, $IconPath)
    $src.Dispose()
    foreach ($l in $Links) { New-Shortcut $l }

    $skill = Join-Path $PSScriptRoot 'skills\takeover'
    if (Test-Path -LiteralPath $skill) {
      $dst = Join-Path $env:USERPROFILE '.claude\skills\takeover'
      New-Item -ItemType Directory -Force -Path $dst | Out-Null
      Copy-Item -Path (Join-Path $skill '*') -Destination $dst -Force
    }
    Write-Host "Installed 'Claude ($Name)'. Open it from the desktop or Start menu shortcut."
    Write-Host "Sign in with 'Continue with email' and type the emailed code into the app."
  }

  'launch' {
    $claude = Get-Claude
    $argList = @("--user-data-dir=`"$DataDir`"")
    if ($Option) { $argList += "`"$Option`"" }
    Start-Process -FilePath $claude.Exe -ArgumentList $argList
    if (-not (Test-Path -LiteralPath $IconPath)) { return }
    Import-Native
    $pids = @()
    for ($i = 0; $i -lt 45; $i++) {               # wait up to ~90 s for the window
      Start-Sleep -Seconds 2
      $pids = Get-ProfileProcessIds $DataDir
      if ($pids.Count -and [ClaudeProfilesNative]::BrandWindows($pids, $AppId, $IconPath, "powershell.exe $LaunchArgs", "Claude ($Name)") -gt 0) { break }
    }
    Start-Sleep -Seconds 6                        # again, in case the main window replaced a splash
    if ($pids.Count) { [void][ClaudeProfilesNative]::BrandWindows($pids, $AppId, $IconPath, "powershell.exe $LaunchArgs", "Claude ($Name)") }
  }

  'list' {
    Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue |
      Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'icon.ico') } |
      ForEach-Object {
        if ((Get-ProfileProcessIds (Join-Path $env:APPDATA "Claude-$($_.Name)")).Count) { "$($_.Name)  (running)" } else { $_.Name }
      }
  }

  'uninstall' {
    if ($Option) { throw "Unknown option '$Option'." }
    if ((Get-ProfileProcessIds $DataDir).Count) { throw "Quit Claude ($Name) first, including its tray icon." }
    foreach ($l in $Links) { Remove-Item -LiteralPath $l -Force -ErrorAction SilentlyContinue }
    Remove-Item -LiteralPath $ProfileDir -Recurse -Force -ErrorAction SilentlyContinue
    if ($RemoveData) {
      $targets = @($DataDir)
      $pkg = (Get-Claude).Package
      if ($pkg) {
        $cache = Join-Path $env:LOCALAPPDATA "Packages\$($pkg.PackageFamilyName)\LocalCache"
        $targets += (Join-Path $cache "Roaming\Claude-$Name"), (Join-Path $cache "Local\Claude-$Name")
      }
      foreach ($t in $targets) { if (Test-Path -LiteralPath $t) { Remove-Item -LiteralPath $t -Recurse -Force } }
      Write-Host "Removed '$Name' and its data."
    } else {
      Write-Host "Removed '$Name'. Its login and settings are kept."
    }
  }
}
