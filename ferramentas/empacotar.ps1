# Monta o knup-controle-sem-fio.zip que vai para a página de Releases do GitHub.
# Uso: .\ferramentas\empacotar.ps1 -Exe caminho\KnupControle.exe [-Saida pasta]
# O .exe é gerado com ferramentas\gerar_exe.ps1.
param(
    [Parameter(Mandatory = $true)][string]$Exe,
    [string]$Saida = (Join-Path $PSScriptRoot '..\dist')
)
$ErrorActionPreference = 'Stop'
$raiz = Resolve-Path (Join-Path $PSScriptRoot '..')
$tmp = Join-Path $env:TEMP 'knup-pacote'
if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
New-Item -ItemType Directory -Path $tmp, "$tmp\vm" | Out-Null

Copy-Item $Exe "$tmp\KnupControle.exe"
Copy-Item "$raiz\instalar.ps1", "$raiz\desinstalar.ps1", "$raiz\LICENSE", "$raiz\README.md" $tmp
Copy-Item "$raiz\vm\provisionar.sh", "$raiz\vm\user-data.tmpl", "$raiz\vm\ponte_xbox.py", "$raiz\vm\ponte_audio.py" "$tmp\vm"
Copy-Item "$raiz\driver" "$tmp\driver" -Recurse
Get-ChildItem $tmp -Recurse -Directory -Filter '.git*' | Remove-Item -Recurse -Force

New-Item -ItemType Directory -Force -Path $Saida | Out-Null
$zip = Join-Path (Resolve-Path $Saida) 'knup-controle-sem-fio.zip'
if (Test-Path $zip) { Remove-Item $zip -Force }
Compress-Archive -Path "$tmp\*" -DestinationPath $zip
Remove-Item $tmp -Recurse -Force
$hash = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
Write-Host "Pacote: $zip"
Write-Host "SHA256: $hash"
