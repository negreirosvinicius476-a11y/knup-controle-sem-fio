#!/bin/bash
# Prepara o Linux da VM para usar o adaptador KNUP (MT7612U) como receptor de controle Xbox.
# Roda como root dentro da VM, chamado pelo instalar.ps1. Os arquivos chegam em /tmp/knup.
#  - driver xone (com o ID 0e8d:7612) instalado pelo DKMS (recompila sozinho se o kernel mudar)
#  - firmware do adaptador Xbox baixado da Microsoft (Windows Update)
#  - mt76x2u bloqueado, para o driver Wi-Fi do Linux não disputar o adaptador
#  - pontes do controle e do som como serviços do systemd
set -euo pipefail
ORIGEM=/tmp/knup
VERSAO=0.0.0-knup1
export DEBIAN_FRONTEND=noninteractive
APT="apt-get -o Acquire::ForceIPv4=true -o Dpkg::Options::=--force-confold -y -q"

passo() { echo; echo ">>> $*"; }

passo "Esperando o cloud-init terminar"
cloud-init status --wait >/dev/null 2>&1 || true

passo "Instalando pacotes (compilador, cabeçalhos do kernel, DKMS, som)"
$APT update
KERNEL=$(uname -r)
EXTRA=""
# em kernels mais novos os módulos de som já vêm no linux-modules; o -extra nem existe
if apt-cache show "linux-modules-extra-$KERNEL" >/dev/null 2>&1; then EXTRA="linux-modules-extra-$KERNEL"; fi
$APT install build-essential dkms curl libarchive-tools python3 alsa-utils usbutils kmod \
    "linux-headers-$KERNEL" $EXTRA
modinfo snd-pcm >/dev/null || { echo "faltam os módulos de som do kernel"; exit 1; }
# o kernel fica fixo: assim uma atualização automática não deixa a VM sem os módulos de som
apt-mark hold linux-virtual linux-image-virtual linux-headers-virtual \
    "linux-image-$KERNEL" "linux-modules-$KERNEL" "linux-modules-extra-$KERNEL" "linux-headers-$KERNEL" >/dev/null 2>&1 || true

passo "Compilando e instalando o driver xone (DKMS)"
if dkms status -m xone 2>/dev/null | grep -q .; then
    for v in $(dkms status -m xone | sed -E 's/^xone\/([^,:]+).*/\1/' | sort -u); do
        dkms remove -m xone -v "$v" --all || true
    done
fi
rm -rf "/usr/src/xone-$VERSAO"
cp -r "$ORIGEM/driver" "/usr/src/xone-$VERSAO"
find "/usr/src/xone-$VERSAO" -type f \( -name '*.sh' -o -name 'Kbuild' -o -name 'Makefile' -o -name 'dkms.conf' \) -exec sed -i 's/\r$//' {} +
find "/usr/src/xone-$VERSAO" -type f \( -name dkms.conf -o -name '*.c' \) -exec sed -i "s/#VERSION#/$VERSAO/" {} +
dkms install -m xone -v "$VERSAO" --force
install -D -m 644 "/usr/src/xone-$VERSAO/install/modprobe.conf" /etc/modprobe.d/xone-blacklist.conf

passo "Baixando o firmware do adaptador Xbox (Microsoft)"
cd /tmp
bash "/usr/src/xone-$VERSAO/install/firmware.sh" --skip-disclaimer
test -f /lib/firmware/xone_dongle_02fe.bin

passo "Configurando os módulos"
cat > /etc/modprobe.d/knup-controle.conf <<'EOF'
# Adaptador MT7612U (0e8d:7612) como adaptador Xbox: usa o firmware do adaptador oficial 02fe
options xone_dongle fw_override=0x02fe
# o driver Wi-Fi do Linux não pode pegar o adaptador
blacklist mt76x2u
# o modo experimental do xonedo não é usado
blacklist xone_mtnet
EOF
printf 'ff-memless\nccm\necdh_generic\nled-class\n' > /etc/modules-load.d/knup-controle.conf
echo 'kernel.printk = 1 4 1 3' > /etc/sysctl.d/90-knup-console.conf
depmod -a

passo "Instalando as pontes (controle e som)"
install -m 755 "$ORIGEM/ponte_xbox.py" /usr/local/bin/ponte_xbox.py
install -m 755 "$ORIGEM/ponte_audio.py" /usr/local/bin/ponte_audio.py
sed -i 's/\r$//' /usr/local/bin/ponte_xbox.py /usr/local/bin/ponte_audio.py

cat > /etc/systemd/system/ponte-xbox.service <<'EOF'
[Unit]
Description=Ponte do controle (adaptador KNUP) para o Windows
After=network-online.target

[Service]
ExecStart=/usr/bin/python3 -u /usr/local/bin/ponte_xbox.py
Restart=always
RestartSec=1

[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/ponte-audio.service <<'EOF'
[Unit]
Description=Som do fone do controle (adaptador KNUP) para o Windows
After=network-online.target

[Service]
ExecStart=/usr/bin/python3 -u /usr/local/bin/ponte_audio.py
Restart=always
RestartSec=1
Nice=-10
CPUSchedulingPolicy=fifo
CPUSchedulingPriority=50

[Install]
WantedBy=multi-user.target
EOF

# serviços que não servem para nada aqui e deixam a VM mais lenta para ligar
systemctl disable --now snapd.service snapd.socket snapd.seeded.service unattended-upgrades.service \
    ModemManager.service multipathd.service open-iscsi.service iscsid.socket >/dev/null 2>&1 || true

systemctl daemon-reload
systemctl enable --now ponte-xbox.service ponte-audio.service
# cloud-init não precisa rodar de novo nas próximas vezes
touch /etc/cloud/cloud-init.disabled

passo "Conferindo"
modinfo -F alias xone_dongle | grep -qi 'v0E8Dp7612' && echo "driver: ok (reconhece 0e8d:7612)"
systemctl is-active ponte-xbox.service ponte-audio.service
echo KNUP_PROVISIONADO_OK
