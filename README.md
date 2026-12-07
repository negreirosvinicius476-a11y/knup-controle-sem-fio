# KNUP controle sem fio

**Português** | [English](README.en.md)

Usa um adaptador Wi-Fi USB comum com o chip **MediaTek MT7612U** (por exemplo, o **KNUP**, USB `0e8d:7612`) como **receptor de controle Xbox sem fio** no Windows, no lugar do adaptador oficial da Microsoft.

O controle aparece para os jogos como um controle Xbox 360 normal. A vibração funciona. O fone ligado no controle também funciona: o som do PC vai para o fone e o microfone vai para o Windows.

> **Projeto experimental**, mas funcionando: testado com um adaptador KNUP e um controle Xbox One (modelo 1708), um controle por vez. Outros adaptadores MT7612U devem funcionar, mas não foram testados.

## Adaptador testado

| | |
|---|---|
| Modelo | **KNUP**, adaptador Wi-Fi USB dual band 802.11ac (AC1200) |
| Chip | MediaTek **MT7612U** (revisão ASIC 76120044) |
| ID USB | `0e8d:7612` (rev. 0100) |
| Nome no Windows | "802.11ac Wireless LAN Card" (o USB informa "802.11ac WLAN") |
| Padrões | 802.11a/b/g/n/ac, 2,4 GHz e 5 GHz |
| Interface | USB 3.0. Este projeto o deixa em **USB 2.0** no Windows, porque em USB 3.0 ele cai e volta |
| Driver Wi-Fi no Windows | MediaTek `netr28ux` 5.1.26.0 (2016) |
| Como receptor Xbox | firmware do adaptador oficial modelo 02fe (Microsoft, 2017), carregado só na memória do chip |
| Controle testado | Xbox One sem fio, modelo 1708 |

Outros adaptadores com o mesmo chip (`0e8d:7612`) devem funcionar sem mudança nenhuma. Para outros chips, veja [CONTRIBUTING.md](CONTRIBUTING.md): o projeto está aberto para adaptações.

## Instalar

Abra o **PowerShell** e cole:

```powershell
irm https://raw.githubusercontent.com/negreirosvinicius476-a11y/knup-controle-sem-fio/main/instalar.ps1 | iex
```

O instalador pede permissão de administrador e faz tudo sozinho. Leva de 10 a 30 minutos, conforme a internet, e precisa de uns 6 GB livres.

Na primeira vez:
1. Abra **KNUP Controle** na Área de Trabalho e espere aparecer **"Linux pronto"**.
2. Aperte **P** na janela e segure o botão de parear do controle (o pequeno, perto do USB) até a luz Xbox piscar rápido.
3. Pronto. Das próximas vezes é só ligar o controle no botão Xbox.

Para sair, feche a janela. O adaptador volta a ser Wi-Fi do Windows. Se ele não reconectar sozinho, tire e coloque o adaptador de volta.

## Desinstalar

Pelo menu Iniciar (**Desinstalar KNUP Controle**), por **Configurações > Aplicativos**, ou pelo PowerShell:

```powershell
irm https://raw.githubusercontent.com/negreirosvinicius476-a11y/knup-controle-sem-fio/main/desinstalar.ps1 | iex
```

Remove a VM, o programa, os atalhos e devolve as configurações originais do adaptador. O VirtualBox, o ViGEmBus e o VB-Cable só são removidos se tiverem sido instalados por este projeto, e o VirtualBox nunca é removido se tiver outras VMs.

## Como funciona

O Windows não tem driver para usar um chip Wi-Fi como receptor de controle Xbox. O Linux tem: o driver [xone/xonedo](https://github.com/jeanbottein/xonedo). Então o programa:

```
controle Xbox ))) adaptador MT7612U ──USB──> VM Linux (VirtualBox, sem tela)
                                               driver xone + firmware do adaptador Xbox
                                               ponte_xbox.py / ponte_audio.py
                                                    │ UDP (rede interna da VM)
                                                    ▼
                                             KnupControle.exe no Windows
                                               ViGEmBus → controle Xbox 360 virtual para os jogos
                                               som do PC → fone / microfone → VB-Cable
```

- Ao abrir, o programa liga a VM e passa o adaptador para ela. Enquanto isso, ele **não funciona como Wi-Fi**.
- Dentro da VM, o driver xone carrega no chip o firmware do adaptador Xbox oficial (modelo 02fe). O firmware é **baixado direto da Microsoft** (Windows Update) durante a instalação. Ele não está neste repositório.
- Ao fechar, o programa apaga o firmware da memória do chip, devolve o adaptador ao Windows e salva a VM.

### O que o instalador muda no seu PC

| O quê | Por quê |
|---|---|
| [VirtualBox](https://www.virtualbox.org/) (se faltar) | Roda o Linux com o driver xone |
| [ViGEmBus](https://github.com/nefarius/ViGEmBus) (se faltar) | Cria o controle virtual que os jogos enxergam |
| [VB-Cable](https://vb-audio.com/Cable/) (se faltar) | Leva o microfone do fone para o Windows. Use `CABLE Output` como microfone nos programas. Dá para pular com `-SemVBCable` |
| VM `knup-controle` (~3 GB) em `%LOCALAPPDATA%\KnupControle` | Ubuntu 26.04 oficial para nuvem, sem senha, acesso só por chave SSH local |
| Driver Wi-Fi do MT7612U: **Max USB Speed = USB 2.0** e **Selective Suspend desligado** | No modo USB 3.0 o adaptador cai da USB e volta a cada poucos segundos, inclusive como Wi-Fi |

Tudo fica anotado em `estado.json`, para o desinstalador desfazer.

## Requisitos

- Windows 10 ou 11 de 64 bits, com conta de administrador
- Virtualização ligada na BIOS (VT-x/AMD-V). Funciona junto com o Hyper-V/WSL, só um pouco mais lento
- Adaptador USB com chip MT7612U (`0e8d:7612`)
- Controle Xbox One ou Xbox Series **sem fio**

## Problemas comuns

- **"o adaptador KNUP não foi encontrado"**: ele está plugado? Tire e coloque de volta e abra o programa de novo.
- **O controle não conecta**: aperte P e pareie de novo. Controles pareados com um console ou com outro adaptador precisam ser pareados de novo aqui.
- **O som do fone picota**: feche programas pesados. A VM precisa de um pouco de CPU livre.
- **O Wi-Fi não volta depois de fechar**: tire e coloque o adaptador. Com internet por cabo (ou celular no USB) ligada, o Windows não reconecta o Wi-Fi sozinho; clique na rede.
- Log da instalação: `%LOCALAPPDATA%\KnupControle\instalacao.log`.

## Para desenvolvedores

| Pasta | Conteúdo |
|---|---|
| `windows/` | Programa do Windows (`knup_controle.py`) |
| `vm/` | Pontes que rodam na VM e o script que prepara a VM (`provisionar.sh`) |
| `driver/` | Driver [xonedo](https://github.com/jeanbottein/xonedo) (commit `cf543d9`) com uma linha a mais: o ID `0e8d:7612` no `xone_dongle` |
| `ferramentas/` | `gerar_exe.ps1` (PyInstaller) e `empacotar.ps1` (zip das Releases) |

Para instalar a partir de uma cópia local: `.\instalar.ps1 -Pacote caminho\knup-controle-sem-fio.zip`.

## Créditos e licença

- Driver xone: [medusalix/xone](https://github.com/medusalix/xone), [dlundqvist/xone](https://github.com/dlundqvist/xone) e [jeanbottein/xonedo](https://github.com/jeanbottein/xonedo), GPL-2.0.
- [ViGEmBus](https://github.com/nefarius/ViGEmBus) e [vgamepad](https://github.com/yannbouteiller/vgamepad); [PyAudioWPatch](https://github.com/s0d3s/PyAudioWPatch); [VB-Cable](https://vb-audio.com/Cable/) (donationware da VB-Audio).
- O firmware do adaptador Xbox pertence à Microsoft e segue os [termos de uso dela](https://www.microsoft.com/en-us/legal/terms-of-use). Ele não é distribuído aqui.

Este projeto é licenciado sob a **GPL-2.0** (veja [LICENSE](LICENSE)). Não é afiliado à Microsoft, à Xbox, à MediaTek nem à KNUP. "Xbox" é marca da Microsoft e é citada só para descrever a compatibilidade.
