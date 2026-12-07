# Gera o KnupControle.exe (PyInstaller) a partir de windows\knup_controle.py.
# Uso: .\ferramentas\gerar_exe.ps1   (precisa do Python 3.12 instalado)
# Observação: instalar o pacote vgamepad pelo pip também instala o ViGEmBus, se ele ainda não existir.
param([string]$Saida = (Join-Path $PSScriptRoot '..\dist'))
$ErrorActionPreference = 'Stop'
$raiz = Resolve-Path (Join-Path $PSScriptRoot '..')
$trabalho = Join-Path $env:TEMP 'knup-build'
New-Item -ItemType Directory -Force -Path $trabalho, $Saida | Out-Null

if (-not (Test-Path "$trabalho\venv\Scripts\python.exe")) { py -3.12 -m venv "$trabalho\venv" }
& "$trabalho\venv\Scripts\python.exe" -m pip install --quiet --upgrade pip
& "$trabalho\venv\Scripts\python.exe" -m pip install --quiet -r "$raiz\windows\requirements.txt" pyinstaller

$spec = @"
# -*- mode: python ; coding: utf-8 -*-
from PyInstaller.utils.hooks import collect_data_files, collect_dynamic_libs
datas = collect_data_files('vgamepad')
binaries = collect_dynamic_libs('vgamepad') + collect_dynamic_libs('pyaudiowpatch')
a = Analysis([r'$raiz\windows\knup_controle.py'], binaries=binaries, datas=datas,
             hiddenimports=['pyaudiowpatch', 'numpy'])
pyz = PYZ(a.pure)
exe = EXE(pyz, a.scripts, a.binaries, a.datas, [], name='KnupControle', console=True, upx=False)
"@
Set-Content "$trabalho\KnupControle.spec" $spec -Encoding UTF8
Push-Location $trabalho
try { & "$trabalho\venv\Scripts\pyinstaller.exe" --noconfirm --distpath (Resolve-Path $Saida) --workpath "$trabalho\work" KnupControle.spec }
finally { Pop-Location }
Write-Host "Pronto: $(Join-Path (Resolve-Path $Saida) 'KnupControle.exe')"
