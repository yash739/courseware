# One-time setup for reading pages on Windows: a private Python, PyTorch, the GLM-OCR and PP-DocLayoutV3 models, Pandoc and
# Tectonic, all inside tools\handwriting in your Courseware folder. The Mac's version is setup.sh.
#   powershell -ExecutionPolicy Bypass -File setup.ps1            asks before downloading anything
#   ... -Yes          doesn't ask
#   ... -Root <dir>   your Courseware folder (default: %USERPROFILE%\Courseware)
#   ... -Cpu          the processor version, even with an NVIDIA graphics card
# Prints the lines the app reads: "status ...", "progress 0.4", "error ..." and "done".
param([string]$Root = (Join-Path $env:USERPROFILE "Courseware"), [switch]$Yes, [switch]$Cpu)
$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
function Say($line) { [Console]::Out.WriteLine($line); [Console]::Out.Flush() }
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.IO.Compression.FileSystem

# A program's own messages go to its error stream, which mustn't count as this script failing.
function Run($what, $program, [string[]]$with) {
    $ErrorActionPreference = "Continue"
    & $program @with | ForEach-Object { Say "$_" }
    if ($LASTEXITCODE -ne 0) { throw "$what didn't work (code $LASTEXITCODE). Check your connection and try again." }
}

# Fetches a zip, makes sure it's the file it should be, and takes one program out of it.
function Get-Program($name, $url, $hash, $to) {
    $temp = Join-Path $env:TEMP ("courseware-" + [Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Force $temp | Out-Null
    try {
        $zip = Join-Path $temp "download.zip"
        Invoke-WebRequest -UseBasicParsing $url -OutFile $zip
        $sha = [System.Security.Cryptography.SHA256]::Create()
        $stream = [System.IO.File]::OpenRead($zip)
        try { $got = [BitConverter]::ToString($sha.ComputeHash($stream)).Replace("-", "").ToLower() } finally { $stream.Dispose() }
        if ($got -ne $hash) { throw "The download of $name wasn't the expected file, so it wasn't used." }
        $out = Join-Path $temp "out"
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zip, $out)
        $found = Get-ChildItem -LiteralPath $out -Recurse -Filter $name | Select-Object -First 1
        if (-not $found) { throw "$name wasn't in the download." }
        Copy-Item -LiteralPath $found.FullName -Destination $to -Force
    }
    finally { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }
}

try {
    $here = [System.IO.Path]::GetFullPath((Join-Path $Root "tools\handwriting"))

    # An NVIDIA card with enough memory gets the PyTorch made for its driver.
    $torch = "cpu"
    if (-not $Cpu) {
        $smi = Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue
        if ($smi) {
            try {
                $card = @(& $smi.Source "--query-gpu=driver_version,memory.total,compute_cap" "--format=csv,noheader,nounits")[0].Split(",")
                $driver = [int]($card[0].Trim().Split(".")[0])
                $memory = [int]$card[1].Trim()
                $newer = [double]::Parse($card[2].Trim(), [Globalization.CultureInfo]::InvariantCulture) -ge 7.5
                if ($memory -ge 5500) {
                    if ($driver -ge 580 -and $newer) { $torch = "cu130" } elseif ($driver -ge 561) { $torch = "cu126" }
                }
            }
            catch { $torch = "cpu" }
        }
    }
    $size = @{ cpu = "3.2 GB"; cu130 = "5 GB"; cu126 = "5.7 GB" }[$torch]
    $room = @{ cpu = 7; cu130 = 11; cu126 = 13 }[$torch]
    $whose = if ($torch -eq "cpu") { "your processor" } else { "your NVIDIA graphics card" }

    if (-not $Yes) {
        Say "The page reader downloads about $size from python.org builds, PyPI, PyTorch, Hugging Face and GitHub, for $whose,"
        Say "into $here. It needs about $room GB of free space."
        $answer = ""
        try { $answer = Read-Host "Download it now? (y/n)" } catch { }
        if ($answer -ne "y") { Say "error Nothing was downloaded."; exit 1 }
    }

    New-Item -ItemType Directory -Force $here | Out-Null
    $free = 0
    try { $free = (New-Object System.IO.DriveInfo ([System.IO.Path]::GetPathRoot($here))).AvailableFreeSpace } catch { }
    if ($free -and $free -lt ($room * 0.8GB) -and -not (Test-Path -LiteralPath "$here\ready")) {
        throw "There isn't enough free space: the reader needs about $room GB."
    }
    Remove-Item -LiteralPath "$here\ready" -Force -ErrorAction SilentlyContinue
    foreach ($f in "transcribe.py", "backend_torch.py") {
        $from = Join-Path $PSScriptRoot $f
        if ([System.IO.Path]::GetFullPath($from) -ne "$here\$f") { Copy-Item -LiteralPath $from -Destination "$here\$f" -Force }
    }

    $env:UV_PYTHON_INSTALL_DIR = "$here\python"
    $env:UV_CACHE_DIR = "$here\.cache"
    $env:UV_NO_CONFIG = "1"
    $env:UV_PYTHON_INSTALL_REGISTRY = "0"   # this Python is the reader's own; the rest of the PC needn't hear of it
    $env:UV_PYTHON_INSTALL_BIN = "0"
    $env:UV_HTTP_TIMEOUT = "300"
    $env:PYTHONUTF8 = "1"
    $env:PYTHONDONTWRITEBYTECODE = "1"

    Say "status Downloading the installer"
    if (-not (Test-Path -LiteralPath "$here\uv.exe")) {
        Get-Program "uv.exe" "https://github.com/astral-sh/uv/releases/download/0.14.0/uv-x86_64-pc-windows-msvc.zip" `
            "4599e5fcab7f4eb1c1524c2ead0a95f825971b5d32015cdc22477193b4b7e27f" "$here\uv.exe"
    }

    Say "status Installing Python"
    if (Test-Path -LiteralPath "$here\env") { Remove-Item -LiteralPath "$here\env" -Recurse -Force }
    # the 64-bit Intel build on every PC, Arm ones included, since that's what all the parts are made for
    Run "Installing Python" "$here\uv.exe" @("venv", "--quiet", "--python", "cpython-3.12-windows-x86_64-none",
        "--python-preference", "only-managed", "$here\env")
    $python = "$here\env\Scripts\python.exe"

    Say "status Downloading PyTorch and the reader's parts"
    Run "Installing the reader" "$here\uv.exe" @("pip", "install", "--quiet", "--python", $python, "--torch-backend", $torch,
        "torch==2.13.0", "torchvision==0.28.0", "transformers==5.27.1", "huggingface-hub==2.9.0", "tokenizers==0.23.3",
        "numpy==2.6.0", "pillow==13.0.0", "pypdfium2==5.16.1", "opencv-python-headless==5.1.0.95")
    $ErrorActionPreference = "Continue"
    & $python -c "import torch, torchvision, cv2"
    $code = $LASTEXITCODE
    $ErrorActionPreference = "Stop"
    if ($code -ne 0) {
        throw "PyTorch wouldn't start. Install Microsoft's Visual C++ Redistributable (winget install Microsoft.VCRedist.2015+.x64), then try again."
    }

    Say "status Downloading the open-source models (2.8 GB)"
    Run "Downloading the models" $python @("$here\backend_torch.py", "fetch")

    if (-not (Test-Path -LiteralPath "$here\pandoc.exe")) {
        Say "status Downloading Pandoc"
        Get-Program "pandoc.exe" "https://github.com/jgm/pandoc/releases/download/3.15/pandoc-3.15-windows-x86_64.zip" `
            "e2a4ef90759932b574f4e4afcf624b7f8b9b14cbba8744e86266a9096d351247" "$here\pandoc.exe"
    }
    if (-not (Test-Path -LiteralPath "$here\tectonic.exe")) {
        Say "status Downloading Tectonic"
        Get-Program "tectonic.exe" "https://github.com/tectonic-typesetting/tectonic/releases/download/tectonic%400.17.0/tectonic-0.17.0-x86_64-pc-windows-msvc.zip" `
            "f61ce51f0b0ade1015b7de7ef368541c5424e9756ecbd0d7af97d6d48030845f" "$here\tectonic.exe"
    }

    Remove-Item -LiteralPath "$here\.cache", "$here\models\.hub", "$here\uv.exe" -Recurse -Force -ErrorAction SilentlyContinue
    Set-Content -LiteralPath "$here\ready" -Value $torch -Encoding ascii
    Say "done"
    exit 0
}
catch {
    Say ("error " + ($_.Exception.Message -replace "\s+", " "))
    exit 1
}
