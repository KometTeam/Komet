param(
  [Parameter(Mandatory = $true)] [string]$AppVersion,
  [Parameter(Mandatory = $true)] [int]$BuildNumber,
  [string]$SourceDir = "build\windows\x64\runner\Release",
  [string]$OutputPath = "dist\Komet-windows-x64.msi"
)

$ErrorActionPreference = "Stop"
$repo = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$source = (Resolve-Path (Join-Path $repo $SourceDir)).Path
$productWxs = Join-Path $repo "windows\installer\Product.wxs"
$obj = Join-Path $repo "build\windows\installer"
$output = Join-Path $repo $OutputPath

$parts = $AppVersion.Split(".")
if ($parts.Count -ne 3) { throw "AppVersion must be major.minor.patch" }
$major = [int]$parts[0]
$minor = [int]$parts[1]
$patch = [int]$parts[2]
if ($major -gt 255 -or $minor -gt 255) { throw "MSI major/minor must be <= 255" }
if ($BuildNumber -lt 0 -or $BuildNumber -gt 999) { throw "BuildNumber must be 0..999" }
$encoded = ($patch * 1000) + $BuildNumber
if ($encoded -gt 65535) { throw "Encoded MSI patch/build exceeds 65535" }
$msiVersion = "$major.$minor.$encoded"

$wixBin = Join-Path ${env:WIX} "bin"
$heat = Join-Path $wixBin "heat.exe"
$candle = Join-Path $wixBin "candle.exe"
$light = Join-Path $wixBin "light.exe"
foreach ($tool in @($heat, $candle, $light)) {
  if (!(Test-Path $tool)) { throw "Required WiX tool not found: $tool" }
}

Remove-Item $obj -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $obj | Out-Null
New-Item -ItemType Directory -Force -Path (Split-Path $output) | Out-Null
$filesWxs = Join-Path $obj "Files.wxs"

& $heat dir $source -nologo -ag -sfrag -srd -sreg -scom `
  -cg AppFiles -dr INSTALLFOLDER -var var.SourceDir -out $filesWxs
if ($LASTEXITCODE -ne 0) { throw "heat.exe failed" }

& $candle -nologo -arch x64 `
  "-dSourceDir=$source" "-dProjectDir=$repo" "-dMsiVersion=$msiVersion" `
  "-out" "$obj\" $productWxs $filesWxs
if ($LASTEXITCODE -ne 0) { throw "candle.exe failed" }

& $light -nologo -out $output `
  (Join-Path $obj "Product.wixobj") (Join-Path $obj "Files.wixobj")
if ($LASTEXITCODE -ne 0) { throw "light.exe failed" }

Write-Host "Created $output"
Write-Host "App version $AppVersion+$BuildNumber; MSI version $msiVersion"
