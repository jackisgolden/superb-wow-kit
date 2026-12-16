# Superb WoW Kit installer, for Windows PowerShell 5.1.
#
# Run by SuperbWoWKit.exe or Install.bat. Downloads the newest Forever build of each addon in addons.tsv from its
# author's release, and replaces only those addon folders. It never touches
# WTF, where settings live. The pinned file in addons.tsv, which the daily audit has
# downloaded, covers a failed lookup or a newest build its host will not serve.
# A row's folders column limits which folders of that addon's zip are installed.
# A row with hold set installs its pinned file and skips the lookup.
# A github row's file carries its pin's version, and the lookup matches any version.
#
# Every kit file comes from one commit of master. A full install records that
# commit, the date and the folders it installed in !ForeverKit/Installed.lua.
# The exe compares the commit with master, and the next install removes only
# folders on that list that the kit no longer ships. Nothing else is touched.
#
# A row with optional set installs only when chosen, and needs its folders column.
# The exe passes the chosen names in WOW_KIT_OPTIONAL, or none. Without it, a
# console run asks, and any other run keeps what the kit already installed.
#
# WOW_KIT_ADDONS overrides the target AddOns folder, and WOW_KIT_SHA the commit.

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = 'Tls12'
Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -AssemblyName System.Windows.Forms

$Agent = 'superb-wow-kit'
$Sha = $env:WOW_KIT_SHA
if (-not $Sha) {
    $Sha = Invoke-RestMethod -UseBasicParsing -UserAgent $Agent -Headers @{ Accept = 'application/vnd.github.sha' } `
        'https://api.github.com/repos/jackisgolden/superb-wow-kit/commits/master'
}
$Raw = "https://raw.githubusercontent.com/jackisgolden/superb-wow-kit/$Sha"
$Flavor = '1.60.1'

function Say($text, $color = 'Gray') { Write-Host $text -ForegroundColor $color }

function Find-Forever {
    $bases = New-Object System.Collections.ArrayList
    $key = 'HKLM:\SOFTWARE\WOW6432Node\Blizzard Entertainment\World of Warcraft'
    $reg = (Get-ItemProperty $key -ErrorAction SilentlyContinue).InstallPath
    if ($reg) {
        $reg = $reg.TrimEnd('\')
        if ((Split-Path $reg -Leaf) -like '_*_') { $reg = Split-Path $reg -Parent }
        [void]$bases.Add($reg)
    }
    foreach ($drive in (Get-PSDrive -PSProvider FileSystem).Root) {
        foreach ($sub in 'Program Files (x86)', 'Program Files', 'Games', '') {
            [void]$bases.Add((Join-Path (Join-Path $drive $sub) 'World of Warcraft'))
        }
    }
    foreach ($base in $bases) {
        $dir = Join-Path $base '_forever_'
        if (Test-Path $dir) { return $dir }
    }
    Say 'Could not find WoW Forever. Pick your "World of Warcraft" folder in the window that opened.' Yellow
    $picker = New-Object System.Windows.Forms.FolderBrowserDialog
    $picker.Description = 'Pick your World of Warcraft folder'
    if ($picker.ShowDialog() -eq 'OK') {
        $dir = Join-Path $picker.SelectedPath '_forever_'
        if (Test-Path $dir) { return $dir }
    }
    return $null
}

function Get-CurseFile($row) {
    try {
        $project = Invoke-RestMethod -UseBasicParsing -UserAgent $Agent -TimeoutSec 60 "https://api.cfwidget.com/$($row.id)"
        $file = $project.files |
            Where-Object { $_.type -eq 'release' -and $_.versions -contains $Flavor } |
            Sort-Object uploaded_at -Descending |
            Select-Object -First 1
        if ($file) { return @{ id = [string]$file.id; name = $file.name } }
    } catch { }
}

function Get-CurseUrl($file) {
    $head = $file.id.Substring(0, 4)
    $tail = [int]$file.id.Substring(4)
    return "https://mediafilez.forgecdn.net/files/$head/$tail/$([uri]::EscapeDataString($file.name))"
}

# Every address worth trying, best first.
function Get-Urls($row) {
    if ($row.source -eq 'github') {
        try {
            $rel = Invoke-RestMethod -UseBasicParsing -UserAgent $Agent -TimeoutSec 60 "https://api.github.com/repos/$($row.id)/releases/latest"
            $pattern = $row.file.Replace($row.pin.TrimStart('v'), '*')
            $asset = $rel.assets | Where-Object { $_.name -like $pattern } | Select-Object -First 1
            if ($asset) { $asset.browser_download_url }
        } catch { }
        return "https://github.com/$($row.id)/releases/download/$($row.pin)/$($row.file)"
    }
    if (-not $row.hold) {
        $file = Get-CurseFile $row
        if ($file) { Get-CurseUrl $file }
    }
    Get-CurseUrl @{ id = $row.pin; name = $row.file }
}

Say ''
Say 'Superb WoW Kit' Cyan
Say ''

$addons = $env:WOW_KIT_ADDONS
if (-not $addons) {
    $game = Find-Forever
    if (-not $game) {
        Say 'WoW Forever was not found, so nothing changed. Install it from Battle.net and run this again.' Red
        return
    }
    $addons = Join-Path $game 'Interface\AddOns'
    while (Get-Process -Name Wow -ErrorAction SilentlyContinue) {
        Say 'WoW is open. Close it completely, then press Enter here.' Yellow
        [void](Read-Host)
    }
}
Say "Installing to $addons"
Say ''

try {
    New-Item -ItemType Directory -Force -Path $addons | Out-Null
    $probe = Join-Path $addons '.kit-write-test'
    Set-Content -Path $probe -Value 'ok'
    Remove-Item $probe
} catch {
    Say 'Windows would not let me write to that folder. Right-click SuperbWoWKit.exe and pick "Run as administrator".' Red
    return
}

$list = (Invoke-WebRequest -UseBasicParsing -UserAgent $Agent "$Raw/addons.tsv").Content
$rows = @($list | ConvertFrom-Csv -Delimiter "`t")

$stamp = Join-Path $addons '!ForeverKit\Installed.lua'
$previous = @()
if ((Test-Path $stamp) -and ((Get-Content -Raw $stamp) -match 'folders = "([^"]*)"')) { $previous = $Matches[1] -split ',' }

function Test-Chosen($row) {
    if (-not $row.optional) { return $true }
    if ($env:WOW_KIT_OPTIONAL) { return ($env:WOW_KIT_OPTIONAL -split ',') -contains $row.name }
    $had = $previous -contains ($row.folders -split ',')[0]
    if ($env:WOW_KIT_ADDONS) { return $had }
    $keep = if ($had) { 'Y' } else { 'N' }
    $answer = Read-Host "Include $($row.name)? Optional. y or n, Enter for $keep"
    if (-not $answer) { return $had }
    return $answer -like 'y*'
}
$rows = @($rows | Where-Object { Test-Chosen $_ })

$work = Join-Path $env:TEMP ("superb-wow-kit-" + [guid]::NewGuid())
New-Item -ItemType Directory -Path $work | Out-Null
$owned = New-Object System.Collections.ArrayList
$failed = New-Object System.Collections.ArrayList
$n = 0
try {
    foreach ($row in $rows) {
        $n++
        Write-Host ("[{0}/{1}] {2} ... " -f $n, $rows.Count, $row.name) -NoNewline
        try {
            $zip = Join-Path $work "$n.zip"
            $out = Join-Path $work "$n"
            foreach ($url in @(Get-Urls $row | Select-Object -Unique)) {
                try { Invoke-WebRequest -UseBasicParsing -UserAgent $Agent -TimeoutSec 300 -Uri $url -OutFile $zip; break } catch { }
            }
            [IO.Compression.ZipFile]::ExtractToDirectory($zip, $out)
            $wanted = if ($row.folders) { $row.folders -split ',' } else { $null }
            foreach ($dir in Get-ChildItem -Path $out -Directory) {
                if ($wanted -and $wanted -notcontains $dir.Name) { continue }
                $dest = Join-Path $addons $dir.Name
                if (Test-Path $dest) { Remove-Item -Recurse -Force $dest }
                Copy-Item -Recurse -Path $dir.FullName -Destination $dest
                [void]$owned.Add($dir.Name)
            }
            Say 'done' Green
        } catch {
            Say 'FAILED' Red
            [void]$failed.Add($row.name)
        }
    }
    $kit = Join-Path $addons '!ForeverKit'
    New-Item -ItemType Directory -Force -Path $kit | Out-Null
    foreach ($name in '!ForeverKit.toc', 'Layout.lua', 'Config.lua', 'ForeverKit.lua') {
        Invoke-WebRequest -UseBasicParsing -UserAgent $Agent -Uri "$Raw/!ForeverKit/$name" -OutFile (Join-Path $kit $name)
    }
    $personal = Join-Path $kit 'Personal.lua'
    if (-not (Test-Path $personal)) { Set-Content -Path $personal -Value '-- Your own overrides.' }
} finally {
    Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
}

Say ''
if ($failed.Count) {
    Say ("{0} of {1} installed. These failed: {2}" -f ($rows.Count - $failed.Count), $rows.Count, ($failed -join ', ')) Yellow
    Say 'Run this again. A second try usually gets them.' Yellow
} else {
    foreach ($name in $previous | Where-Object { $_ -and $owned -notcontains $_ }) {
        Remove-Item -Recurse -Force (Join-Path $addons $name) -ErrorAction SilentlyContinue
    }
    $date = Get-Date -Format 'yyyy-MM-dd'
    Set-Content -Path $stamp -Value "ForeverKitInstall = { commit = `"$Sha`", date = `"$date`", folders = `"$($owned -join ',')`" }"
    Say "All $($rows.Count) installed. Start WoW." Green
}
