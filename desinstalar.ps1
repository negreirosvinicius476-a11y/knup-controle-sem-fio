# KNUP controle sem fio - desinstalador
#
# Uso (PowerShell):
#   irm https://raw.githubusercontent.com/negreirosvinicius476-a11y/knup-controle-sem-fio/main/desinstalar.ps1 | iex
# ou pelo menu Iniciar: "Desinstalar KNUP Controle".
#
# Remove a VM, o programa, os atalhos e devolve o adaptador às configurações de antes.
# VirtualBox, ViGEmBus e VB-Cable só são removidos se FORAM INSTALADOS por este projeto
# (está anotado em estado.json). O VirtualBox nunca é removido se existir outra VM nele.

[CmdletBinding()]
param(
    [string]$Pasta = (Join-Path $env:LOCALAPPDATA 'KnupControle'),
    [switch]$ManterProgramas,      # não remove VirtualBox, ViGEmBus nem VB-Cable
    [switch]$Sim                   # não pergunta nada
)

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$Repo = 'negreirosvinicius476-a11y/knup-controle-sem-fio'
$UrlScript = "https://raw.githubusercontent.com/$Repo/main/desinstalar.ps1"

function Escrever([string]$texto, [string]$cor = 'Gray') { Write-Host $texto -ForegroundColor $cor }
function Etapa([string]$texto) { Write-Host ''; Write-Host ">> $texto" -ForegroundColor Cyan }
function Perguntar([string]$texto) {
    if ($Sim) { return $true }
    $r = Read-Host "$texto [S/n]"
    return ($r -eq '' -or $r -match '^[sSyY]')
}

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) {
    Escrever 'O desinstalador precisa de permissão de administrador. Vai aparecer uma janela do Windows pedindo.' Yellow
    $arquivo = $PSCommandPath
    if (-not $arquivo -or $arquivo.StartsWith($Pasta, [StringComparison]::OrdinalIgnoreCase)) {
        # roda de uma cópia: o original fica dentro da pasta que vai ser apagada
        $copia = Join-Path $env:TEMP 'knup-desinstalar.ps1'
        if ($arquivo) { Copy-Item $arquivo $copia -Force }
        else { [IO.File]::WriteAllText($copia, (Invoke-RestMethod $UrlScript), (New-Object Text.UTF8Encoding $true)) }
        $arquivo = $copia
    }
    $argumentos = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$arquivo`"", '-Pasta', "`"$Pasta`"")
    if ($ManterProgramas) { $argumentos += '-ManterProgramas' }
    if ($Sim) { $argumentos += '-Sim' }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argumentos
    return
}

Clear-Host
Escrever '================================================================' Green
Escrever '  KNUP controle sem fio - desinstalador' Green
Escrever '================================================================' Green

$ArquivoEstado = Join-Path $Pasta 'estado.json'
if (-not (Test-Path $ArquivoEstado)) {
    Escrever "Não achei uma instalação em $Pasta." Yellow
    if ($Host.Name -eq 'ConsoleHost' -and -not $Sim) { Read-Host 'Enter para fechar' | Out-Null }
    return
}
$Estado = Get-Content $ArquivoEstado -Raw | ConvertFrom-Json
$NomeVM = $Estado.vm
Escrever "Instalação encontrada em $Pasta (VM '$NomeVM')."
if (-not (Perguntar 'Desinstalar tudo?')) { Escrever 'Cancelado.'; return }

function AcharVBoxManage {
    foreach ($base in @($env:VBOX_MSI_INSTALL_PATH, [Environment]::GetEnvironmentVariable('VBOX_MSI_INSTALL_PATH', 'Machine'),
                        "$env:ProgramFiles\Oracle\VirtualBox")) {
        if ($base -and (Test-Path (Join-Path $base 'VBoxManage.exe'))) { return (Join-Path $base 'VBoxManage.exe') }
    }
    return $null
}
$VBox = AcharVBoxManage

# ---------------------------------------------------------------- programa aberto
Get-Process KnupControle -ErrorAction SilentlyContinue | Stop-Process -Force

# ---------------------------------------------------------------- VM
Etapa 'Removendo a VM'
if ($VBox -and ((& $VBox list vms 2>$null | Out-String) -match ('"' + [regex]::Escape($NomeVM) + '"'))) {
    $estadoVM = ((& $VBox showvminfo $NomeVM --machinereadable 2>$null | Select-String '^VMState=').Line -split '=')[1].Trim('"')
    if ($estadoVM -eq 'running' -or $estadoVM -eq 'paused') {
        # solta o adaptador antes de desligar, para ele voltar ao Windows
        $usb = (& $VBox showvminfo $NomeVM 2>$null | Out-String)
        foreach ($m in [regex]::Matches($usb, 'UUID:\s+([0-9a-f-]{36})[\s\S]{0,200}?0x0e8d')) {
            & $VBox controlvm $NomeVM usbdetach $m.Groups[1].Value 2>$null | Out-Null
        }
        & $VBox controlvm $NomeVM poweroff 2>$null | Out-Null
        Start-Sleep 3
    } elseif ($estadoVM -eq 'saved') {
        & $VBox discardstate $NomeVM 2>$null | Out-Null
    }
    & $VBox unregistervm $NomeVM --delete 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0) { Escrever 'VM removida.' } else { Escrever 'Não consegui remover a VM pelo VirtualBox; apago a pasta dela a seguir.' Yellow }
} else {
    Escrever 'A VM não estava registrada no VirtualBox.'
}
# discos que tenham ficado registrados no VirtualBox (imagem do Ubuntu da instalação)
if ($VBox) {
    foreach ($bloco in ((& $VBox list hdds 2>$null | Out-String) -split '(?:\r?\n){2,}')) {
        if ($bloco -match '(?m)^Location:\s+(.+)$' -and $Matches[1].Trim().StartsWith($Pasta, [StringComparison]::OrdinalIgnoreCase) `
            -and $bloco -match '(?m)^UUID:\s+(\S+)') {
            & $VBox closemedium disk $Matches[1] 2>$null | Out-Null
        }
    }
}

# ---------------------------------------------------------------- adaptador
Etapa 'Devolvendo as configurações do adaptador'
$classe = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}'
foreach ($r in @($Estado.usbAnterior)) {
    if (-not $r -or -not $r.chave) { continue }
    $k = Join-Path $classe $r.chave
    if (-not (Test-Path $k)) { continue }
    foreach ($nome in 'MaxUserUsbSpeed', '*SelectiveSuspend') {
        $antes = $r.$nome
        if ($null -eq $antes -or $antes -eq '') { Remove-ItemProperty $k -Name $nome -ErrorAction SilentlyContinue }
        else { Set-ItemProperty $k -Name $nome -Value "$antes" -Type String }
    }
    Escrever "Adaptador ($($r.chave)) com as configurações de antes da instalação."
}

# ---------------------------------------------------------------- atalhos e registro
Etapa 'Removendo atalhos'
Remove-Item (Join-Path ([Environment]::GetFolderPath('Desktop')) 'KNUP Controle.lnk') -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path ([Environment]::GetFolderPath('Programs')) 'KNUP Controle') -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\KnupControle' -Recurse -Force -ErrorAction SilentlyContinue

# ---------------------------------------------------------------- programas instalados pelo projeto
if (-not $ManterProgramas) {
    $winget = Get-Command winget -ErrorAction SilentlyContinue
    if ($Estado.instalouVBCable) {
        $setup = Join-Path $Pasta 'vbcable\VBCABLE_Setup_x64.exe'
        if ((Test-Path $setup) -and (Perguntar 'Remover o VB-Cable (instalado por este projeto)?')) {
            Etapa 'Removendo o VB-Cable'
            Start-Process $setup -ArgumentList '-u', '-h' -Wait
        }
    }
    if ($Estado.instalouViGEm -and $winget -and (Perguntar 'Remover o ViGEmBus (instalado por este projeto)?')) {
        Etapa 'Removendo o ViGEmBus'
        & winget uninstall --id ViGEm.ViGEmBus -e --silent --disable-interactivity | Out-Host
    }
    if ($Estado.instalouVirtualBox -and $VBox -and $winget) {
        $outras = (& $VBox list vms 2>$null | Out-String).Trim()
        if ($outras) {
            Escrever 'O VirtualBox fica: existem outras VMs nele.' Yellow
        } elseif (Perguntar 'Remover o VirtualBox (instalado por este projeto)?') {
            Etapa 'Removendo o VirtualBox'
            & winget uninstall --id Oracle.VirtualBox -e --silent --disable-interactivity | Out-Host
        }
    }
    if ($Estado.instalouOpenSSH) {
        Remove-WindowsCapability -Online -Name 'OpenSSH.Client~~~~0.0.1.0' -ErrorAction SilentlyContinue | Out-Null
    }
}

# ---------------------------------------------------------------- pasta
Etapa 'Apagando a pasta do programa'
Start-Sleep 2
Remove-Item $Pasta -Recurse -Force -ErrorAction SilentlyContinue
if (Test-Path $Pasta) { Escrever "Alguns arquivos ficaram em $Pasta (em uso). Pode apagar a pasta depois de reiniciar." Yellow }

Escrever ''
Escrever 'Desinstalado. Se o adaptador for o seu Wi-Fi, tire e coloque ele de volta.' Green
if ($Host.Name -eq 'ConsoleHost' -and -not $Sim) { Read-Host 'Enter para fechar' | Out-Null }
