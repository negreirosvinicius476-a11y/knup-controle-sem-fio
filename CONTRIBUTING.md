# Adaptar para outros adaptadores / Adapting to other adapters

**Português** abaixo · [English below](#english)

O projeto é aberto justamente para isso: se você tem outro adaptador e quer fazê-lo funcionar, abra uma [issue](https://github.com/negreirosvinicius476-a11y/knup-controle-sem-fio/issues) contando o modelo e o resultado, ou mande um pull request.

## Por que o MT7612U funciona

O adaptador oficial **Xbox Wireless Adapter** da Microsoft é, por dentro, um chip **MediaTek da família MT76x2** ligado por USB. O MT7612U é da mesma família. Então o firmware do adaptador oficial (`xone_dongle_02fe.bin`) roda no MT7612U, e o driver xone conversa com ele do mesmo jeito.

Por isso:

| Chip | Chance de funcionar | Observação |
|---|---|---|
| **MT7612U** (`0e8d:7612`, também vendido como 802.11ac AC1200 USB) | **Funciona** (testado) | É o deste projeto |
| Outros MT76x2U (ex.: MT7662U) | Provável | Mesma família; só testando |
| MT7610U / MT7601U / MT7921AU | Improvável | Família ou arquitetura diferente; o firmware 02fe não serve |
| Realtek, Intel, Broadcom, Atheros etc. | Não | Firmware e chip completamente diferentes |

Para descobrir o chip de um adaptador: Gerenciador de Dispositivos > o adaptador > Propriedades > Detalhes > **IDs de hardware** (`USB\VID_xxxx&PID_yyyy`).

## Onde o ID do adaptador aparece no código

Para testar outro adaptador da família MT76x2U, troque `0e8d:7612` pelo VID:PID dele nestes lugares:

| Arquivo | O quê |
|---|---|
| `driver/transport/dongle.c` (tabela `xone_dongle_id_table`) | Faz o driver xone aceitar o adaptador. **É o principal.** |
| `vm/provisionar.sh` (`modinfo ... v0E8Dp7612`) | Conferência no fim da instalação |
| `vm/ponte_xbox.py` (`liberar_knup`) | Apaga o firmware do chip antes de devolver o adaptador ao Windows |
| `windows/knup_controle.py` (`achar_knup`, `knup_na_vm`, `wifi_knup_conectado`) | Acha o adaptador para passar para a VM e devolver |
| `instalar.ps1` (`vid_0e8d&pid_7612`) | Ajuste de USB 2.0 no driver Wi-Fi do Windows |
| `desinstalar.ps1` (`0x0e8d`) | Solta o adaptador da VM ao desinstalar |

Também pode ser preciso trocar `fw_override=0x02fe` em `vm/provisionar.sh` por outro firmware da Microsoft (`02e6`, `02f9` ou `091e`, todos baixados pelo `driver/install/firmware.sh`).

## Testando rápido, sem reinstalar tudo

Com o projeto instalado, dá para entrar na VM:

```powershell
$c = "$env:LOCALAPPDATA\KnupControle\chave\id_knup"
ssh -i $c -p 28722 knup@127.0.0.1
```

Dentro dela, com o adaptador passado para a VM (abra o KNUP Controle e deixe aberto):

```bash
lsusb                                   # o adaptador aparece?
sudo dmesg -w | grep -i -E 'xone|dongle|firmware'   # o firmware carregou?
cat /sys/bus/usb/drivers/xone-dongle/*/active_clients
```

Para adicionar um ID sem recompilar: `echo 'VVVV PPPP' | sudo tee /sys/bus/usb/drivers/xone-dongle/new_id`.

## O que ainda dá para melhorar

- Mais de um controle ao mesmo tempo (o xone aceita até 16; hoje a ponte usa só o primeiro).
- Fone para mais de um controle.
- Interface gráfica no lugar da janela de console.
- Reconectar o Wi-Fi do Windows sozinho depois de fechar.

---

## English

The project is open precisely for this: if you have another adapter and want to make it work, open an [issue](https://github.com/negreirosvinicius476-a11y/knup-controle-sem-fio/issues) with the model and what happened, or send a pull request.

### Why the MT7612U works

Microsoft's official **Xbox Wireless Adapter** is, inside, a **MediaTek MT76x2-family** chip on USB. The MT7612U belongs to the same family, so the official adapter firmware (`xone_dongle_02fe.bin`) runs on it and the xone driver talks to it the same way.

| Chip | Likelihood | Notes |
|---|---|---|
| **MT7612U** (`0e8d:7612`, also sold as 802.11ac AC1200 USB) | **Works** (tested) | The one this project uses |
| Other MT76x2U (e.g. MT7662U) | Likely | Same family; needs testing |
| MT7610U / MT7601U / MT7921AU | Unlikely | Different family or architecture; firmware 02fe won't fit |
| Realtek, Intel, Broadcom, Atheros, etc. | No | Completely different chip and firmware |

To find an adapter's chip: Device Manager > the adapter > Properties > Details > **Hardware Ids** (`USB\VID_xxxx&PID_yyyy`).

### Where the adapter ID appears in the code

To try another MT76x2U adapter, replace `0e8d:7612` with its VID:PID in: `driver/transport/dongle.c` (the `xone_dongle_id_table`, the key change), `vm/provisionar.sh`, `vm/ponte_xbox.py` (`liberar_knup`), `windows/knup_controle.py` (`achar_knup`, `knup_na_vm`, `wifi_knup_conectado`), `instalar.ps1` and `desinstalar.ps1`. You may also need a different `fw_override` in `vm/provisionar.sh` (`02e6`, `02f9` or `091e`).

### Quick testing

SSH into the VM with `ssh -i "$env:LOCALAPPDATA\KnupControle\chave\id_knup" -p 28722 knup@127.0.0.1`, keep KNUP Controle open so the adapter is attached, then check `lsusb`, `dmesg` and `/sys/bus/usb/drivers/xone-dongle/*/active_clients`. You can add an ID without rebuilding: `echo 'VVVV PPPP' | sudo tee /sys/bus/usb/drivers/xone-dongle/new_id`.

### Ideas for improvement

Multiple controllers at once (xone supports up to 16; the bridge uses only the first), headset for more than one controller, a graphical UI instead of the console window, and reconnecting Windows Wi-Fi automatically after closing.
