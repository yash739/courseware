# Builds Courseware on this PC, puts it in your Start menu and opens it. Run it again at any time: your notes aren't touched.
#   powershell -ExecutionPolicy Bypass -File install.ps1
param([switch]$Update, [switch]$Tex)
$ErrorActionPreference = "Stop"
$code = $PSScriptRoot
$app = Join-Path $env:LOCALAPPDATA "Programs\Courseware"
function Stop-Here($why) { Write-Host ""; Write-Host $why -ForegroundColor Red; Read-Host "Press Enter to close"; exit 1 }
function Refresh-Path { $env:Path = [Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [Environment]::GetEnvironmentVariable("Path", "User") }
function Has($command, $arguments) { try { & $command @arguments *> $null; return $LASTEXITCODE -eq 0 } catch { return $false } }

if ([Environment]::OSVersion.Version.Build -lt 17763) { Stop-Here "Courseware needs Windows 10 (version 1809) or later." }

# What's needed to build it and to add courses. All free; nothing is installed without asking.
$need = @()
if (-not (Has git @("--version"))) { $need += @{ id = "Git.Git"; name = "Git" } }
if (-not ((Has dotnet @("--list-sdks")) -and ((dotnet --list-sdks) -match "^10\."))) { $need += @{ id = "Microsoft.DotNet.SDK.10"; name = ".NET 10 SDK" } }
if (-not ((Has py @("-3", "--version")) -or (Has python @("--version")))) { $need += @{ id = "Python.Python.3.13"; name = "Python 3" } }
if ($need.Count) {
    Write-Host "Courseware needs these first: $(($need | ForEach-Object { $_.name }) -join ', ')."
    if (-not (Has winget @("--version"))) { Stop-Here "Install them, then run this again." }
    if ((Read-Host "Install them now with winget? (y/n)") -ne "y") { Stop-Here "Nothing was installed." }
    foreach ($n in $need) { winget install --exact --id $n.id }
    Refresh-Path
}

if ($Update) {
    Write-Host "Closing Courseware and fetching the new version."
    Get-Process Courseware -ErrorAction SilentlyContinue | Wait-Process -Timeout 30 -ErrorAction SilentlyContinue
    git -C $code merge --ff-only "@{upstream}"
    if ($LASTEXITCODE) { Stop-Here "You've changed the code on this PC, so it can't be updated by itself. Merge the changes in $code, then run this again." }
}

# someone with a password: a second, windowless copy locks their folder after the app closes
if ($Update) { Wait-Process -Name Courseware -Timeout 120 -ErrorAction SilentlyContinue }
if (Get-Process Courseware -ErrorAction SilentlyContinue) { Stop-Here "Close Courseware, then run this again." }
Write-Host "Building Courseware. The first time takes a few minutes."
$arch = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "ARM64" } else { "x64" }
$new = "$app.new"
if (Test-Path $new) { Remove-Item $new -Recurse -Force }
dotnet publish "$code\windows\Courseware\Courseware.csproj" -c Release -p:Platform=$arch -r "win-$($arch.ToLower())" --self-contained false -o $new
if ($LASTEXITCODE) { Stop-Here "The build failed, so any version you had is still there." }
Set-Content -Path "$new\source.txt" -Value $code -Encoding utf8
if (Test-Path $app) { Remove-Item $app -Recurse -Force }
Move-Item $new $app

# LaTeX notes become PDFs with two free tools, kept beside your courses so updates don't fetch them again.
$tools = Join-Path $env:USERPROFILE "Courseware\tools\handwriting"
if (-not (Test-Path "$tools\tectonic.exe") -or -not (Test-Path "$tools\pandoc.exe")) {
    $want = [bool]$Tex
    if (-not $want -and -not $Update) {
        try { $want = (Read-Host "Add Tectonic and Pandoc, so LaTeX notes can become PDFs? About 50 MB, free (y/n)") -eq "y" } catch { $want = $false }
    }
    if ($want) {
        $ProgressPreference = "SilentlyContinue"
        New-Item -ItemType Directory -Force $tools | Out-Null
        $temp = Join-Path $env:TEMP "courseware-tools"
        if (Test-Path $temp) { Remove-Item $temp -Recurse -Force }
        New-Item -ItemType Directory -Force $temp | Out-Null
        try {
            Invoke-WebRequest -UseBasicParsing "https://github.com/tectonic-typesetting/tectonic/releases/download/tectonic%400.17.0/tectonic-0.17.0-x86_64-pc-windows-msvc.zip" -OutFile "$temp\tectonic.zip"
            Invoke-WebRequest -UseBasicParsing "https://github.com/jgm/pandoc/releases/download/3.15/pandoc-3.15-windows-x86_64.zip" -OutFile "$temp\pandoc.zip"
            Expand-Archive "$temp\tectonic.zip" "$temp\tectonic" -Force
            Expand-Archive "$temp\pandoc.zip" "$temp\pandoc" -Force
            foreach ($n in "tectonic.exe", "pandoc.exe") { Copy-Item (Get-ChildItem $temp -Recurse -Filter $n | Select-Object -First 1).FullName "$tools\$n" -Force }
        } catch { Write-Host "They couldn't be downloaded, so LaTeX notes won't make PDFs yet. Run this again to retry." }
        Remove-Item $temp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

$link = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\Courseware.lnk"))
$link.TargetPath = "$app\Courseware.exe"
$link.WorkingDirectory = $app
$link.Save()
Start-Process "$app\Courseware.exe"
Write-Host "Done. Courseware is in your Start menu."
