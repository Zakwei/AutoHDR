# Podpis Authenticode certyfikatem firmy „DDnet Dawid Wasiczek” (Azure Artifact Signing), wzór: Statusnik
# instalator/buduj.ps1, krok 4. Użycie: podpisz.ps1 <plik> [<plik>...]. Konto usługi z rolą „Artifact Signing
# Certificate Profile Signer” w zmiennych AZURE_TENANT_ID, AZURE_CLIENT_ID, AZURE_CLIENT_SECRET (sekrety CI).
# Klient Microsoft.ArtifactSigning.Client z NuGet w przypiętej wersji i z SHA-256. Każdy plik po podpisie musi mieć
# stan Valid, wydawcę O=DDnet Dawid Wasiczek i znacznik czasu (certyfikat żyje 3 dni, ważność daje znacznik).
param([Parameter(Mandatory = $true, ValueFromRemainingArguments = $true)][string[]]$Pliki)
$ErrorActionPreference = 'Stop'
$wersja = '1.0.151'
$sha256 = '35375a4bc4e1102da729fc3d8d9925f774c3baae6b8b7ff6398d948ca9ab0d8a'
$wydawca = 'DDnet Dawid Wasiczek'

foreach ($z in 'AZURE_TENANT_ID', 'AZURE_CLIENT_ID', 'AZURE_CLIENT_SECRET') {
	if (-not [Environment]::GetEnvironmentVariable($z)) { throw "brak zmiennej $z (konto usługi Artifact Signing)" }
}
$Pliki = @($Pliki | ForEach-Object { (Resolve-Path -LiteralPath $_).Path })
$signtool = Get-ChildItem -Path "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\x64\signtool.exe" -ErrorAction SilentlyContinue |
	Sort-Object { [version]$_.Directory.Parent.Name } | Select-Object -Last 1
if (-not $signtool) { throw 'brak signtool.exe (Windows SDK, x64)' }

$tmp = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { $env:TEMP }
$klient = Join-Path $tmp "artifactsigning-$wersja"
$dlib = Join-Path $klient 'bin\x64\Azure.CodeSigning.Dlib.dll'
if (-not (Test-Path -LiteralPath $dlib)) {
	$pkg = "$klient.$PID.zip"
	[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
	Invoke-WebRequest -UseBasicParsing -OutFile $pkg -Uri "https://api.nuget.org/v3-flatcontainer/microsoft.artifactsigning.client/$wersja/microsoft.artifactsigning.client.$wersja.nupkg"
	$h = (Get-FileHash -Algorithm SHA256 -LiteralPath $pkg).Hash.ToLower()
	if ($h -ne $sha256) { Remove-Item -LiteralPath $pkg; throw "klient Artifact Signing $($wersja): SHA-256 $h zamiast $sha256" }
	Expand-Archive -LiteralPath $pkg -DestinationPath $klient -Force
	Remove-Item -LiteralPath $pkg
}
$metadane = Join-Path $tmp "podpis-metadane-$PID.json"
@{ Endpoint = 'https://plc.codesigning.azure.net/'; CodeSigningAccountName = 'statusnikpodpis'; CertificateProfileName = 'statusnik' } |
	ConvertTo-Json | Set-Content -LiteralPath $metadane -Encoding ASCII

& $signtool.FullName sign /fd SHA256 /tr http://timestamp.acs.microsoft.com /td SHA256 /dlib $dlib /dmdf $metadane $Pliki | Out-Host
if ($LASTEXITCODE -ne 0) { throw "signtool zakończył się kodem $LASTEXITCODE" }
foreach ($p in $Pliki) {
	$s = Get-AuthenticodeSignature -LiteralPath $p
	if ($s.Status -ne 'Valid' -or $s.SignerCertificate.Subject -notmatch ('(^|, )O=' + [regex]::Escape($wydawca) + '(,|$)') -or -not $s.TimeStamperCertificate) {
		throw "$p po podpisie: stan $($s.Status), podpisujący '$($s.SignerCertificate.Subject)', znacznik czasu $([bool]$s.TimeStamperCertificate)"
	}
	"podpisano $(Split-Path -Leaf $p): $($s.SignerCertificate.Subject)"
}
