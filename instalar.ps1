# KNUP controle sem fio - instalador para Windows 10/11
#
# Uso (PowerShell):
#   irm https://raw.githubusercontent.com/negreirosvinicius476-a11y/knup-controle-sem-fio/main/instalar.ps1 | iex
#
# O que ele faz:
#   1. Instala o que falta: VirtualBox, ViGEmBus (controle virtual) e VB-Cable (microfone do fone).
#   2. Cria uma VM Linux pequena, sem tela, e instala nela o driver xone e as pontes.
#   3. Baixa o firmware do adaptador Xbox direto da Microsoft (dentro da VM).
#   4. Deixa o adaptador MT7612U em modo USB 2.0 (no USB 3.0 ele cai e volta sem parar).
#   5. Cria os atalhos do programa e do desinstalador.
# Tudo o que ele instala fica anotado em estado.json, para o desinstalar.ps1 desfazer.

[CmdletBinding()]
param(
    [string]$Pacote = '',                                   # zip ou pasta local (para testes); vazio = baixa do GitHub
    [string]$NomeVM = 'knup-controle',
    [string]$Pasta = (Join-Path $env:LOCALAPPDATA 'KnupControle'),
    [int]$PortaSSH = 28722,
    [switch]$SemVBCable,                                    # não instala o VB-Cable (sem microfone do fone)
    [switch]$Sim                                            # aceita tudo sem perguntar
)

# 'Continue': no PowerShell 5.1, 'Stop' transforma qualquer texto no stderr de um programa externo em erro fatal.
# Os erros de verdade são tratados com -ErrorAction Stop e com o código de saída dos programas.
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Repo = 'negreirosvinicius476-a11y/knup-controle-sem-fio'
$UrlScript = "https://raw.githubusercontent.com/$Repo/main/instalar.ps1"
$UrlPacote = "https://github.com/$Repo/releases/latest/download/knup-controle-sem-fio.zip"
$UrlUbuntu = 'https://cloud-images.ubuntu.com/releases/26.04/release'
$ImagemUbuntu = 'ubuntu-26.04-server-cloudimg-amd64.vmdk'
$UrlVBCable = 'https://download.vb-audio.com/Download_CABLE/VBCABLE_Driver_Pack46.zip'
$PortaVibra = 28701
$PortaSom = 28702

function Escrever([string]$texto, [string]$cor = 'Gray') { Write-Host $texto -ForegroundColor $cor }
function Etapa([string]$texto) { Write-Host ''; Write-Host ">> $texto" -ForegroundColor Cyan }
function Falhar([string]$texto) {
    Write-Host ''
    Write-Host "ERRO: $texto" -ForegroundColor Red
    Write-Host 'Rode o mesmo comando de novo depois de resolver; ele continua de onde parou.' -ForegroundColor Yellow
    throw $texto
}
function Perguntar([string]$texto) {
    if ($Sim) { return $true }
    $r = Read-Host "$texto [S/n]"
    return ($r -eq '' -or $r -match '^[sSyY]')
}

# Download que não trava: limite de tempo, retomada e novas tentativas.
# Usa o curl.exe do Windows 10/11; se não existir, cai no Invoke-WebRequest com tempo limite.
function Baixar([string]$url, [string]$destino, [switch]$Retomar) {
    $curl = Join-Path $env:WINDIR 'System32\curl.exe'
    for ($tentativa = 1; $tentativa -le 4; $tentativa++) {
        if (Test-Path $curl) {
            $opcoes = @('-L', '--fail', '-sS', '--connect-timeout', '30', '--speed-time', '60', '--speed-limit', '1024', '-o', $destino)
            if ($Retomar -and (Test-Path $destino)) { $opcoes += @('-C', '-') }
            & $curl @opcoes $url
            if ($LASTEXITCODE -eq 0) { return }
            if ($LASTEXITCODE -eq 33 -or $LASTEXITCODE -eq 22) { Remove-Item $destino -Force -ErrorAction SilentlyContinue }  # retomada recusada
        } else {
            try { Invoke-WebRequest $url -OutFile $destino -UseBasicParsing -TimeoutSec 900 -ErrorAction Stop; return } catch { }
        }
        Escrever "Download interrompido; tentando de novo ($tentativa/4)..." Yellow
        Start-Sleep 5
    }
    Falhar "Não consegui baixar $url. Confira a internet e rode de novo."
}

# ---------------------------------------------------------------- administrador
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) {
    Escrever 'O instalador precisa de permissão de administrador. Vai aparecer uma janela do Windows pedindo.' Yellow
    $arquivo = $PSCommandPath
    if (-not $arquivo) {
        $arquivo = Join-Path $env:TEMP 'knup-instalar.ps1'
        $texto = Invoke-RestMethod $UrlScript
        [IO.File]::WriteAllText($arquivo, $texto, (New-Object Text.UTF8Encoding $true))
    }
    $argumentos = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$arquivo`"")
    foreach ($p in $PSBoundParameters.GetEnumerator()) {
        if ($p.Value -is [switch]) { if ($p.Value) { $argumentos += "-$($p.Key)" } }
        else { $argumentos += "-$($p.Key)"; $argumentos += "`"$($p.Value)`"" }
    }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argumentos
    return
}

Clear-Host
Escrever '================================================================' Green
Escrever '  KNUP controle sem fio - instalador' Green
Escrever '  Adaptador MT7612U (USB 0e8d:7612) como receptor de controle Xbox' Green
Escrever '================================================================' Green
Escrever ''
Escrever 'Vai instalar: VirtualBox, ViGEmBus, VB-Cable (se faltarem) e uma VM Linux de ~3 GB.'
Escrever 'Leva de 10 a 30 minutos, dependendo da internet. Precisa de uns 6 GB livres.'
Escrever ''
Escrever 'O firmware do adaptador Xbox é da Microsoft e segue os termos de uso dela:' Yellow
Escrever '  https://www.microsoft.com/en-us/legal/terms-of-use' Yellow
Escrever 'Ele é baixado direto do Windows Update, não vem deste projeto.' Yellow
if (-not (Perguntar 'Continuar e aceitar esses termos?')) { Escrever 'Cancelado.'; return }

New-Item -ItemType Directory -Force -Path $Pasta | Out-Null
$Log = Join-Path $Pasta 'instalacao.log'
Start-Transcript -Path $Log -Append | Out-Null

$Falhou = $false
try {
# ---------------------------------------------------------------- estado
$ArquivoEstado = Join-Path $Pasta 'estado.json'
$Estado = [ordered]@{
    vm = $NomeVM; pasta = $Pasta; portaSSH = $PortaSSH
    instalouVirtualBox = $false; instalouViGEm = $false; instalouVBCable = $false; instalouOpenSSH = $false
    usbAnterior = @()
}
if (Test-Path $ArquivoEstado) {
    $velho = Get-Content $ArquivoEstado -Raw | ConvertFrom-Json
    foreach ($k in 'instalouVirtualBox', 'instalouViGEm', 'instalouVBCable', 'instalouOpenSSH') {
        if ($velho.$k) { $Estado[$k] = $true }
    }
    if ($velho.usbAnterior) { $Estado.usbAnterior = @($velho.usbAnterior) }
}
function SalvarEstado { $Estado | ConvertTo-Json -Depth 5 | Set-Content -Path $ArquivoEstado -Encoding UTF8 }
SalvarEstado

# ---------------------------------------------------------------- pré-requisitos
Etapa 'Conferindo o Windows'
if (-not [Environment]::Is64BitOperatingSystem) { Falhar 'É preciso Windows de 64 bits.' }
$winget = Get-Command winget -ErrorAction SilentlyContinue
function InstalarWinget([string]$id, [string]$nome) {
    if (-not $winget) { Falhar "O winget não foi encontrado. Instale o '$nome' manualmente ou atualize o 'Instalador de Aplicativo' na Microsoft Store." }
    Escrever "Instalando $nome (winget)..."
    & winget install --id $id -e --silent --accept-package-agreements --accept-source-agreements --disable-interactivity | Out-Host
    if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne -1978335189) { Falhar "O winget não conseguiu instalar $nome (código $LASTEXITCODE)." }
}

function AcharVBoxManage {
    foreach ($base in @($env:VBOX_MSI_INSTALL_PATH, $env:VBOX_INSTALL_PATH,
                        [Environment]::GetEnvironmentVariable('VBOX_MSI_INSTALL_PATH', 'Machine'),
                        "$env:ProgramFiles\Oracle\VirtualBox")) {
        if ($base -and (Test-Path (Join-Path $base 'VBoxManage.exe'))) { return (Join-Path $base 'VBoxManage.exe') }
    }
    return $null
}

Etapa 'VirtualBox'
$VBox = AcharVBoxManage
if (-not $VBox) {
    InstalarWinget 'Oracle.VirtualBox' 'VirtualBox'
    $Estado.instalouVirtualBox = $true; SalvarEstado
    $VBox = AcharVBoxManage
    if (-not $VBox) { Falhar 'O VirtualBox foi instalado, mas o VBoxManage.exe não foi encontrado. Reinicie o PC e rode de novo.' }
}
Escrever "VirtualBox: $(& $VBox --version)"
function VB { param([Parameter(ValueFromRemainingArguments = $true)][string[]]$a)
    $saida = & $VBox @a 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) { Falhar "VBoxManage $($a -join ' '): $saida" }
    return $saida
}

Etapa 'ViGEmBus (controle virtual para os jogos)'
if (Get-Service ViGEmBus -ErrorAction SilentlyContinue) { Escrever 'ViGEmBus: já instalado.' }
else {
    InstalarWinget 'ViGEm.ViGEmBus' 'ViGEmBus'
    $Estado.instalouViGEm = $true; SalvarEstado
}

Etapa 'VB-Cable (microfone do fone do controle)'
$temCabo = Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.FriendlyName -like '*VB-Audio Virtual Cable*' }
if ($temCabo) { Escrever 'VB-Cable: já instalado.' }
elseif ($SemVBCable) { Escrever 'VB-Cable: pulado (-SemVBCable). O fone toca o som, mas o microfone não chega ao Windows.' }
else {
    $dirCabo = Join-Path $Pasta 'vbcable'
    New-Item -ItemType Directory -Force -Path $dirCabo | Out-Null
    $zipCabo = Join-Path $dirCabo 'vbcable.zip'
    Escrever 'Baixando o VB-Cable (vb-audio.com)...'
    Baixar $UrlVBCable $zipCabo
    Expand-Archive $zipCabo -DestinationPath $dirCabo -Force -ErrorAction Stop
    Escrever 'Instalando o VB-Cable. Se o Windows perguntar se confia no driver da VB-Audio, clique em Instalar.' Yellow
    $p = Start-Process (Join-Path $dirCabo 'VBCABLE_Setup_x64.exe') -ArgumentList '-i', '-h' -Wait -PassThru
    $Estado.instalouVBCable = $true; SalvarEstado
}

Etapa 'Cliente SSH do Windows'
if (-not (Get-Command ssh.exe -ErrorAction SilentlyContinue)) {
    Add-WindowsCapability -Online -Name 'OpenSSH.Client~~~~0.0.1.0' | Out-Null
    $Estado.instalouOpenSSH = $true; SalvarEstado
}
$Ssh = (Get-Command ssh.exe -ErrorAction SilentlyContinue).Source
if (-not $Ssh) { $Ssh = "$env:WINDIR\System32\OpenSSH\ssh.exe" }
$Scp = Join-Path (Split-Path $Ssh) 'scp.exe'
$SshKeygen = Join-Path (Split-Path $Ssh) 'ssh-keygen.exe'
if (-not (Test-Path $Ssh)) { Falhar 'O cliente SSH do Windows (OpenSSH) não está disponível.' }

# ---------------------------------------------------------------- arquivos do projeto
Etapa 'Arquivos do programa'
$Fonte = Join-Path $Pasta 'pacote'
if (Test-Path $Fonte) { Remove-Item $Fonte -Recurse -Force }
if ($Pacote -and (Test-Path $Pacote -PathType Container)) {
    Copy-Item $Pacote $Fonte -Recurse -ErrorAction Stop
} else {
    $zip = Join-Path $env:TEMP 'knup-controle-sem-fio.zip'
    if ($Pacote) { Copy-Item $Pacote $zip -Force }
    else {
        Escrever 'Baixando a versão mais recente do GitHub...'
        Baixar $UrlPacote $zip
    }
    Expand-Archive $zip -DestinationPath $Fonte -Force -ErrorAction Stop
    Remove-Item $zip -Force -ErrorAction SilentlyContinue
}
foreach ($f in 'KnupControle.exe', 'vm\provisionar.sh', 'vm\user-data.tmpl', 'vm\ponte_xbox.py', 'vm\ponte_audio.py',
               'driver\dkms.conf', 'desinstalar.ps1') {
    if (-not (Test-Path (Join-Path $Fonte $f))) { Falhar "O pacote está incompleto: falta $f" }
}
Copy-Item (Join-Path $Fonte 'KnupControle.exe') (Join-Path $Pasta 'KnupControle.exe') -Force
# gravado com BOM: o PowerShell 5.1 só lê os acentos certo assim quando roda o arquivo direto
[IO.File]::WriteAllText((Join-Path $Pasta 'desinstalar.ps1'),
    [IO.File]::ReadAllText((Join-Path $Fonte 'desinstalar.ps1')).TrimStart([char]0xFEFF), (New-Object Text.UTF8Encoding $true))
@{ vm = $NomeVM; vboxmanage = $VBox } | ConvertTo-Json | Set-Content (Join-Path $Pasta 'config.json') -Encoding ASCII

# ---------------------------------------------------------------- VM
function VMExiste { (& $VBox list vms 2>$null | Out-String) -match ('"' + [regex]::Escape($NomeVM) + '"') }
function EstadoVM {
    $linha = (& $VBox showvminfo $NomeVM --machinereadable 2>$null | Select-String '^VMState=').Line
    if ($linha) { return $linha.Split('=')[1].Trim('"') } else { return '' }
}

$DirVM = Join-Path $Pasta 'vm'
$Chave = Join-Path $Pasta 'chave\id_knup'
$OpcoesSsh = @('-i', $Chave, '-p', "$PortaSSH", '-o', 'StrictHostKeyChecking=no', '-o', 'UserKnownHostsFile=NUL',
               '-o', 'ConnectTimeout=8', '-o', 'LogLevel=ERROR', '-o', 'BatchMode=yes')
function NaVM([string]$comando) { & $Ssh @OpcoesSsh knup@127.0.0.1 $comando }

if (VMExiste) {
    Escrever "A VM '$NomeVM' já existe; vou só atualizar os arquivos dentro dela."
    if ((EstadoVM) -eq 'saved') { VB discardstate $NomeVM | Out-Null }
} else {
    Etapa 'Baixando o Ubuntu 26.04 (imagem oficial para nuvem, ~600 MB)'
    $cache = Join-Path $Pasta 'cache'
    New-Item -ItemType Directory -Force -Path $cache | Out-Null
    $vmdk = Join-Path $cache $ImagemUbuntu
    $resposta = Invoke-WebRequest "$UrlUbuntu/SHA256SUMS" -UseBasicParsing -ErrorAction Stop
    $somas = $resposta.Content
    if ($somas -is [byte[]]) { $somas = [Text.Encoding]::ASCII.GetString($somas) }
    $esperado = ($somas -split "`n" | Where-Object { $_ -match [regex]::Escape("*$ImagemUbuntu") } | Select-Object -First 1)
    if (-not $esperado) { Falhar 'Não achei o checksum da imagem do Ubuntu.' }
    $esperado = $esperado.Split(' ')[0].ToLower()
    if (-not (Test-Path $vmdk) -or (Get-FileHash $vmdk -Algorithm SHA256).Hash.ToLower() -ne $esperado) {
        Baixar "$UrlUbuntu/$ImagemUbuntu" $vmdk -Retomar
        if ((Get-FileHash $vmdk -Algorithm SHA256).Hash.ToLower() -ne $esperado) {
            # a retomada pode ter emendado um pedaço velho: baixa inteiro de novo
            Remove-Item $vmdk -Force -ErrorAction SilentlyContinue
            Baixar "$UrlUbuntu/$ImagemUbuntu" $vmdk
            if ((Get-FileHash $vmdk -Algorithm SHA256).Hash.ToLower() -ne $esperado) { Falhar 'A imagem do Ubuntu veio corrompida (checksum diferente).' }
        }
    }
    Escrever 'Imagem conferida (SHA256 ok).'

    Etapa 'Criando a VM'
    New-Item -ItemType Directory -Force -Path $DirVM, (Split-Path $Chave) | Out-Null
    if (-not (Test-Path $Chave)) { & $SshKeygen -q -t ed25519 -N '""' -C knup-controle -f $Chave | Out-Null }
    if (-not (Test-Path $Chave)) { & $SshKeygen -q -t ed25519 -N '' -C knup-controle -f $Chave | Out-Null }
    # só o usuário pode ler a chave (o ssh do Windows recusa chave aberta)
    & icacls $Chave /inheritance:r /grant:r "$($env:USERNAME):(R,W)" /grant:r 'SYSTEM:(F)' /grant:r '*S-1-5-32-544:(F)' | Out-Null

    # disco de configuração da primeira partida (cloud-init NoCloud, rótulo "cidata")
    $publica = (Get-Content "$Chave.pub" -Raw).Trim()
    $userData = (Get-Content (Join-Path $Fonte 'vm\user-data.tmpl') -Raw).Replace('__CHAVE_PUBLICA__', $publica)
    $dirSeed = Join-Path $env:TEMP 'knup-seed'
    if (Test-Path $dirSeed) { Remove-Item $dirSeed -Recurse -Force }
    New-Item -ItemType Directory -Path $dirSeed | Out-Null
    $utf8 = New-Object Text.UTF8Encoding $false
    [IO.File]::WriteAllText((Join-Path $dirSeed 'user-data'), $userData.Replace("`r`n", "`n"), $utf8)
    [IO.File]::WriteAllText((Join-Path $dirSeed 'meta-data'), "instance-id: $NomeVM-1`nlocal-hostname: knup-controle`n", $utf8)
    $iso = Join-Path $DirVM 'seed.iso'
    $imagem = New-Object -ComObject IMAPI2FS.MsftFileSystemImage
    $imagem.FileSystemsToCreate = 3      # ISO9660 + Joliet
    $imagem.VolumeName = 'cidata'
    $imagem.Root.AddTree($dirSeed, $false)
    $fluxo = $imagem.CreateResultImage().ImageStream
    if (-not ('KnupIso' -as [type])) {
        Add-Type -TypeDefinition @'
using System; using System.IO; using System.Runtime.InteropServices; using System.Runtime.InteropServices.ComTypes;
public static class KnupIso {
    public static void Salvar(object fluxo, string caminho) {
        IStream s = (IStream)fluxo; System.Runtime.InteropServices.ComTypes.STATSTG st; s.Stat(out st, 1);
        byte[] buf = new byte[65536]; IntPtr lidos = Marshal.AllocHGlobal(4);
        using (FileStream f = File.Create(caminho)) {
            long falta = st.cbSize;
            while (falta > 0) {
                s.Read(buf, buf.Length, lidos); int n = Marshal.ReadInt32(lidos);
                if (n <= 0) break; f.Write(buf, 0, n); falta -= n;
            }
        }
        Marshal.FreeHGlobal(lidos);
    }
}
'@
    }
    [KnupIso]::Salvar($fluxo, $iso)
    Remove-Item $dirSeed -Recurse -Force

    $vdi = Join-Path $DirVM "$NomeVM.vdi"
    if (Test-Path $vdi) { & $VBox closemedium disk $vdi 2>$null | Out-Null; Remove-Item $vdi -Force }
    # um registro antigo da mesma imagem (de uma instalação anterior) faz o clone falhar
    & $VBox closemedium disk $vmdk 2>$null | Out-Null
    foreach ($bloco in ((& $VBox list hdds 2>$null | Out-String) -split '(?:\r?\n){2,}')) {
        if ($bloco -match ('(?m)^Location:.*' + [regex]::Escape($ImagemUbuntu)) -and $bloco -match '(?m)^UUID:\s+(\S+)') {
            & $VBox closemedium disk $Matches[1] 2>$null | Out-Null
        }
    }
    VB clonemedium disk $vmdk $vdi --format VDI | Out-Null
    & $VBox closemedium disk $vmdk 2>$null | Out-Null   # a imagem é só a origem; não fica registrada
    VB modifymedium disk $vdi --resize 12288 | Out-Null
    VB createvm --name $NomeVM --ostype Ubuntu_64 --basefolder $DirVM --register | Out-Null
    VB modifyvm $NomeVM --memory 1536 --cpus 2 --ioapic on --firmware bios --audio-enabled off `
        --graphicscontroller vmsvga --vram 16 --uart1 off --nic1 nat `
        --natpf1 "ssh,tcp,127.0.0.1,$PortaSSH,,22" `
        --natpf1 "vibra,udp,127.0.0.1,$PortaVibra,,$PortaVibra" `
        --natpf1 "audio,udp,127.0.0.1,$PortaSom,,$PortaSom" | Out-Null
    VB storagectl $NomeVM --name SATA --add sata --controller IntelAhci --portcount 2 | Out-Null
    VB storageattach $NomeVM --storagectl SATA --port 0 --device 0 --type hdd --medium $vdi | Out-Null
    VB storageattach $NomeVM --storagectl SATA --port 1 --device 0 --type dvddrive --medium $iso | Out-Null
    & $VBox modifyvm $NomeVM --usb-xhci=on 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) { VB modifyvm $NomeVM --usb-ehci=on | Out-Null }
}

Etapa 'Ligando a VM e esperando o Linux subir (primeira vez demora uns minutos)'
if ((EstadoVM) -ne 'running') { VB startvm $NomeVM --type headless | Out-Null }
$pronto = $false
for ($i = 0; $i -lt 100; $i++) {
    $r = NaVM 'test -f /var/log/knup-primeira-partida && echo OK' 2>$null
    if ($r -match 'OK') { $pronto = $true; break }
    Start-Sleep 5
}
if (-not $pronto) { Falhar 'O Linux da VM não respondeu em 8 minutos.' }
Escrever 'Linux da VM no ar.'

Etapa 'Instalando o driver, o firmware e as pontes dentro da VM (5 a 15 minutos)'
NaVM 'rm -rf /tmp/knup && mkdir -p /tmp/knup' | Out-Null
& $Scp -q -r -i $Chave -P "$PortaSSH" -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o LogLevel=ERROR `
    (Join-Path $Fonte 'driver') (Join-Path $Fonte 'vm\provisionar.sh') (Join-Path $Fonte 'vm\ponte_xbox.py') `
    (Join-Path $Fonte 'vm\ponte_audio.py') 'knup@127.0.0.1:/tmp/knup/'
if ($LASTEXITCODE -ne 0) { Falhar 'Não consegui copiar os arquivos para a VM.' }
$saida = NaVM "sed -i 's/\r$//' /tmp/knup/provisionar.sh && sudo bash /tmp/knup/provisionar.sh 2>&1" | Tee-Object -Variable linhas | ForEach-Object { Write-Host "   $_" }
if (-not (($linhas | Out-String) -match 'KNUP_PROVISIONADO_OK')) { Falhar "A preparação da VM falhou. Veja o log: $Log" }

Etapa 'Desligando a VM'
NaVM 'sudo systemctl poweroff' 2>$null | Out-Null
for ($i = 0; $i -lt 60 -and (EstadoVM) -ne 'poweroff'; $i++) { Start-Sleep 2 }
if ((EstadoVM) -ne 'poweroff') { VB controlvm $NomeVM poweroff | Out-Null; Start-Sleep 3 }
& $VBox storageattach $NomeVM --storagectl SATA --port 1 --device 0 --medium none 2>$null | Out-Null
$iso = Join-Path $DirVM 'seed.iso'
if (Test-Path $iso) { & $VBox closemedium dvd $iso 2>$null | Out-Null; Remove-Item $iso -Force -ErrorAction SilentlyContinue }

# ---------------------------------------------------------------- adaptador em USB 2.0
Etapa 'Ajustando o adaptador MT7612U no Windows'
$classe = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}'
$achou = $false
foreach ($k in Get-ChildItem $classe -ErrorAction SilentlyContinue) {
    $p = Get-ItemProperty $k.PSPath -ErrorAction SilentlyContinue
    if (-not $p -or $p.MatchingDeviceId -notmatch 'vid_0e8d&pid_7612') { continue }
    $achou = $true
    $registro = [ordered]@{ chave = $k.PSChildName }
    foreach ($nome in 'MaxUserUsbSpeed', '*SelectiveSuspend') {
        $registro[$nome] = $p.$nome
    }
    if (-not ($Estado.usbAnterior | Where-Object { $_.chave -eq $k.PSChildName })) { $Estado.usbAnterior += $registro; SalvarEstado }
    if (Test-Path "$($k.PSPath)\Ndi\Params\MaxUserUsbSpeed") { Set-ItemProperty $k.PSPath -Name MaxUserUsbSpeed -Value '2' -Type String }
    if (Test-Path "$($k.PSPath)\Ndi\Params\*SelectiveSuspend") { Set-ItemProperty $k.PSPath -Name '*SelectiveSuspend' -Value '0' -Type String }
    Escrever "Adaptador ajustado: USB 2.0 e sem economia de energia ($($k.PSChildName))."
}
if (-not $achou) {
    Escrever 'O driver Wi-Fi do adaptador MT7612U não está instalado neste Windows; nada para ajustar.' Yellow
    Escrever 'Se depois o adaptador cair e voltar sem parar como Wi-Fi, rode o instalador de novo.' Yellow
}

# ---------------------------------------------------------------- atalhos
Etapa 'Criando os atalhos'
$shell = New-Object -ComObject WScript.Shell
$exe = Join-Path $Pasta 'KnupControle.exe'
$menu = Join-Path ([Environment]::GetFolderPath('Programs')) 'KNUP Controle'
New-Item -ItemType Directory -Force -Path $menu | Out-Null
foreach ($destino in (Join-Path ([Environment]::GetFolderPath('Desktop')) 'KNUP Controle.lnk'), (Join-Path $menu 'KNUP Controle.lnk')) {
    $a = $shell.CreateShortcut($destino); $a.TargetPath = $exe; $a.WorkingDirectory = $Pasta
    $a.Description = 'Controle Xbox sem fio pelo adaptador KNUP'; $a.Save()
}
$d = $shell.CreateShortcut((Join-Path $menu 'Desinstalar KNUP Controle.lnk'))
$d.TargetPath = 'powershell.exe'
$d.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $Pasta 'desinstalar.ps1')`""
$d.Save()

$chaveApp = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\KnupControle'
New-Item -Path $chaveApp -Force | Out-Null
Set-ItemProperty $chaveApp -Name DisplayName -Value 'KNUP controle sem fio'
Set-ItemProperty $chaveApp -Name Publisher -Value 'knup-controle-sem-fio (GitHub)'
Set-ItemProperty $chaveApp -Name InstallLocation -Value $Pasta
Set-ItemProperty $chaveApp -Name DisplayIcon -Value $exe
Set-ItemProperty $chaveApp -Name UninstallString -Value "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $Pasta 'desinstalar.ps1')`""
Set-ItemProperty $chaveApp -Name NoModify -Value 1 -Type DWord
Set-ItemProperty $chaveApp -Name NoRepair -Value 1 -Type DWord

Remove-Item $Fonte -Recurse -Force -ErrorAction SilentlyContinue
# a imagem do Ubuntu só serve para criar a VM; são ~600 MB
Remove-Item (Join-Path $Pasta 'cache') -Recurse -Force -ErrorAction SilentlyContinue
SalvarEstado

Escrever ''
Escrever '================================================================' Green
Escrever '  Pronto!' Green
Escrever '================================================================' Green
Escrever 'Abra "KNUP Controle" na Área de Trabalho. Na primeira vez:'
Escrever '  1. Espere aparecer "Linux pronto".'
Escrever '  2. Aperte P na janela e segure o botão de parear do controle até a luz piscar rápido.'
Escrever 'Enquanto o programa estiver aberto, o adaptador deixa de ser Wi-Fi.'
Escrever 'Se o adaptador era o seu Wi-Fi, tire e coloque ele de volta agora para valer o modo USB 2.0.' Yellow
Escrever "Log da instalação: $Log"
} catch {
    $Falhou = $true
    Write-Host ''
    Write-Host "A instalação não terminou: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "Log completo: $Log" -ForegroundColor Yellow
} finally {
    Stop-Transcript | Out-Null
}
if ($Host.Name -eq 'ConsoleHost' -and -not $Sim) { Read-Host 'Enter para fechar' | Out-Null }
if ($Falhou -and $PSCommandPath) { exit 1 }   # no 'irm | iex' não fecha o terminal da pessoa
