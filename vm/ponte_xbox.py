#!/usr/bin/env python3
"""Ponte KNUP -> Windows (roda dentro da VM knup-controle).

Lê o controle Xbox (evdev, criado pelo xone) e envia o estado ao Windows por UDP.
Recebe do Windows os pedidos de vibração e repassa ao controle (force feedback).
Só usa a biblioteca padrão do Python.

Pacote de estado (VM -> Windows, porta 28700 no host 10.0.2.2):
  '<4sBHBBhhhhI' = b'KNUP', conectado(0/1), botoes, lt, rt, lx, ly, rx, ry, seq
Pacote de vibração (Windows -> VM, porta 28701):
  '<4sBB' = b'RMBL', motor_forte(0-255), motor_fraco(0-255)
Comandos (Windows -> VM, porta 28701):
  b'PAREAR' liga o pareamento do adaptador por 60 s (responde b'PAREANDO' ou b'SEMADAPTADOR')
  b'SAIR'   apaga o firmware do chip antes de devolver o adaptador ao Windows (responde b'LIBERADO')
"""
import ctypes
import fcntl
import os
import select
import socket
import struct
import time

HOST = ("10.0.2.2", 28700)
PORTA_VIBRA = 28701
NOME = "Microsoft Xbox Controller"

# bits dos botões (mesma ordem usada no receptor do Windows)
BOTOES = {
    304: 0x0001,  # A
    305: 0x0002,  # B
    307: 0x0004,  # X  (BTN_NORTH)
    308: 0x0008,  # Y  (BTN_WEST)
    310: 0x0010,  # LB
    311: 0x0020,  # RB
    314: 0x0040,  # View / Back
    315: 0x0080,  # Menu / Start
    316: 0x0100,  # Xbox (Guide)
    317: 0x0200,  # LS
    318: 0x0400,  # RS
}
DPAD_CIMA, DPAD_BAIXO, DPAD_ESQ, DPAD_DIR = 0x0800, 0x1000, 0x2000, 0x4000

EV_SYN, EV_KEY, EV_ABS, EV_FF = 0x00, 0x01, 0x03, 0x15
EVENTO = struct.Struct("<qqHHi")          # struct input_event (x86_64)
FF_RUMBLE = 0x50
EVIOCSFF = 0x40304580                    # _IOW('E', 0x80, struct ff_effect), 48 bytes


USBDEVFS_CONTROL = 0xC0185500           # _IOWR('U', 0, struct usbdevfs_ctrltransfer) (24 bytes)


def _controle_usb(fd, tipo, req, valor, indice, dados=b""):
    buf = ctypes.create_string_buffer(dados, len(dados)) if dados else None
    ptr = ctypes.addressof(buf) if buf is not None else 0
    pedido = struct.pack("<BBHHHI4xQ", tipo, req, valor, indice, len(dados), 500, ptr)   # 24 bytes, ponteiro alinhado em 16
    fcntl.ioctl(fd, USBDEVFS_CONTROL, pedido)


def liberar_knup():
    """Antes de devolver o KNUP ao Windows: tira o driver Xbox e volta o chip para a ROM,
    apagando o firmware da Microsoft, para o driver Wi-Fi do Windows começar do zero."""
    base = "/sys/bus/usb/devices"
    for nome in os.listdir(base):
        p = os.path.join(base, nome)
        try:
            vid = open(os.path.join(p, "idVendor")).read().strip()
            pid = open(os.path.join(p, "idProduct")).read().strip()
        except OSError:
            continue
        if (vid, pid) != ("0e8d", "7612"):
            continue
        intf = nome + ":1.0"
        try:
            with open("/sys/bus/usb/drivers/xone-dongle/unbind", "w") as f:
                f.write(intf)
        except OSError:
            pass
        bus = int(open(os.path.join(p, "busnum")).read())
        dev = int(open(os.path.join(p, "devnum")).read())
        fd = os.open(f"/dev/bus/usb/{bus:03d}/{dev:03d}", os.O_RDWR)
        try:
            _controle_usb(fd, 0x40, 0x01, 0x0001, 0)                  # MCU de volta para a ROM
            time.sleep(0.02)
            _controle_usb(fd, 0x40, 0x46, 0, 0x0230, b"\0\0\0\0")      # FCE_DMA_ADDR (CFG) = 0
            _controle_usb(fd, 0x40, 0x06, 0, 0x0730, b"\0\0\0\0")      # MCU_COM_REG0 = 0
        finally:
            if fd >= 0:
                os.close(fd)
        print("KNUP liberado (firmware Microsoft apagado da RAM)", flush=True)
        return True
    return False


def ligar_pareamento():
    """Liga o modo de pareamento do adaptador (o xone desliga sozinho depois de 60 s)."""
    base = "/sys/bus/usb/drivers/xone-dongle"
    try:
        for nome in os.listdir(base):
            arquivo = os.path.join(base, nome, "pairing")
            if os.path.exists(arquivo):
                with open(arquivo, "w") as f:
                    f.write("1")
                print("pareamento ligado", flush=True)
                return True
    except OSError:
        pass
    return False


def achar_controle():
    try:
        texto = open("/proc/bus/input/devices").read()
    except OSError:
        return None
    for bloco in texto.split("\n\n"):
        if f'Name="{NOME}"' in bloco:
            for linha in bloco.splitlines():
                if linha.startswith("H: Handlers="):
                    for h in linha.split("=", 1)[1].split():
                        if h.startswith("event"):
                            return "/dev/input/" + h
    return None


class Vibracao:
    def __init__(self, fd):
        self.fd = fd
        self.id = -1

    def aplicar(self, forte, fraco):
        # struct ff_effect: type, id, direction, trigger{button,interval},
        # replay{length,delay}, [pad até 16], union{rumble: strong, weak}, resto zerado
        efeito = bytearray(48)
        struct.pack_into("<HhHHHHH", efeito, 0, FF_RUMBLE, self.id, 0, 0, 0, 0, 0)
        struct.pack_into("<HH", efeito, 16, forte * 257, fraco * 257)
        try:
            fcntl.ioctl(self.fd, EVIOCSFF, efeito, True)
            self.id = struct.unpack_from("<h", efeito, 2)[0]
            os.write(self.fd, EVENTO.pack(0, 0, EV_FF, self.id, 1 if (forte or fraco) else 0))
        except OSError:
            pass


def main():
    saida = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    vibra = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    vibra.bind(("0.0.0.0", PORTA_VIBRA))
    vibra.setblocking(False)
    seq = 0

    def enviar(conectado, b, lt, rt, lx, ly, rx, ry):
        nonlocal seq
        seq = (seq + 1) & 0xFFFFFFFF
        try:
            saida.sendto(struct.pack("<4sBHBBhhhhI", b"KNUP", conectado, b, lt, rt,
                                     lx, ly, rx, ry, seq), HOST)
        except OSError:
            pass   # a rede da VM pisca ao salvar/retomar; o próximo envio resolve

    while True:
        caminho = achar_controle()
        if not caminho:
            enviar(0, 0, 0, 0, 0, 0, 0, 0)
            prontos, _, _ = select.select([vibra], [], [], 0.5)
            if prontos:
                try:
                    dados, _ = vibra.recvfrom(16)
                    if dados == b"SAIR":
                        liberar_knup()
                        saida.sendto(b"LIBERADO", HOST)
                    elif dados == b"PAREAR":
                        saida.sendto(b"PAREANDO" if ligar_pareamento() else b"SEMADAPTADOR", HOST)
                except BlockingIOError:
                    pass
            continue
        try:
            fd = os.open(caminho, os.O_RDWR | os.O_NONBLOCK)
        except OSError:
            time.sleep(0.5)
            continue
        print(f"controle em {caminho}", flush=True)
        motor = Vibracao(fd)
        botoes, lt, rt = 0, 0, 0
        lx = ly = rx = ry = 0
        hatx = haty = 0
        ultimo_envio = 0.0
        try:
            while True:
                prontos, _, _ = select.select([fd, vibra], [], [], 0.1)
                if vibra in prontos:
                    try:
                        dados, _ = vibra.recvfrom(16)
                        if len(dados) == 6 and dados[:4] == b"RMBL":
                            motor.aplicar(dados[4], dados[5])
                        elif dados == b"PAREAR":
                            saida.sendto(b"PAREANDO" if ligar_pareamento() else b"SEMADAPTADOR", HOST)
                        elif dados == b"SAIR":
                            os.close(fd)
                            fd = -1
                            liberar_knup()
                            saida.sendto(b"LIBERADO", HOST)
                            raise OSError("liberado")
                    except BlockingIOError:
                        pass
                mudou = False
                if fd in prontos:
                    dados = os.read(fd, EVENTO.size * 64)
                    for i in range(0, len(dados) - EVENTO.size + 1, EVENTO.size):
                        _, _, tipo, cod, val = EVENTO.unpack_from(dados, i)
                        if tipo == EV_KEY and cod in BOTOES:
                            botoes = botoes | BOTOES[cod] if val else botoes & ~BOTOES[cod]
                        elif tipo == EV_ABS:
                            if cod == 0: lx = val
                            elif cod == 1: ly = -max(-32767, val)     # no XInput, cima é positivo
                            elif cod == 3: rx = val
                            elif cod == 4: ry = -max(-32767, val)
                            elif cod == 2: lt = min(255, val >> 2)    # 0..1023 -> 0..255
                            elif cod == 5: rt = min(255, val >> 2)
                            elif cod == 16: hatx = val
                            elif cod == 17: haty = val
                        elif tipo == EV_SYN:
                            mudou = True
                agora = time.monotonic()
                if mudou or agora - ultimo_envio > 0.1:
                    b = botoes & 0x07FF
                    if haty < 0: b |= DPAD_CIMA
                    if haty > 0: b |= DPAD_BAIXO
                    if hatx < 0: b |= DPAD_ESQ
                    if hatx > 0: b |= DPAD_DIR
                    enviar(1, b, lt, rt, lx, ly, rx, ry)
                    ultimo_envio = agora
        except OSError:
            print("controle desconectou", flush=True)
            enviar(0, 0, 0, 0, 0, 0, 0, 0)
        finally:
            if fd >= 0:
                os.close(fd)


if __name__ == "__main__":
    main()
