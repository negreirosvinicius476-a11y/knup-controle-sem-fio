#!/usr/bin/env python3
"""Som do fone ligado no controle Xbox (roda dentro da VM knup-controle).

Windows -> fone:   UDP 28702 (vem do Windows pelo NAT), PCM S16 48 kHz estéreo
Microfone -> Windows: UDP para 10.0.2.2:28703, PCM S16 24 kHz mono

Cada pacote: b'AUD0' + seq (uint32) + PCM. Pedaços de 8 ms (o período do fone).
A saída é puxada pelo relógio do fone. Uma reserva de ~40 ms absorve a variação
da rede; a diferença entre o relógio do PC e o do fone é corrigida aos poucos,
tirando ou repetindo 1 amostra por bloco de 8 ms (inaudível), em vez de cortar
ou inserir blocos inteiros. Se a reserva esvaziar, toca silêncio e espera
encher de novo antes de voltar a tocar.
Usa a libasound pelo ctypes (só biblioteca padrão do Python).
"""
import array
import ctypes
import ctypes.util
import socket
import struct
import threading
import time

PLACA = b"hw:CARD=Headset,DEV=0"
PORTA_SAIDA = 28702
DESTINO_MIC = ("10.0.2.2", 28703)

SAIDA_TAXA, SAIDA_CANAIS = 48000, 2
MIC_TAXA, MIC_CANAIS = 24000, 1
PERIODO_MS = 8
SAIDA_QUADROS = SAIDA_TAXA * PERIODO_MS // 1000        # 384
MIC_QUADROS = MIC_TAXA * PERIODO_MS // 1000            # 192

LATENCIA_SAIDA_US = 24000      # buffer do ALSA (3 períodos)
LATENCIA_MIC_US = 24000
QUADRO_BYTES = 2 * SAIDA_CANAIS                        # 4 bytes por quadro estéreo
BLOCO_BYTES = SAIDA_QUADROS * QUADRO_BYTES             # 8 ms
RESERVA_ALVO = 5 * BLOCO_BYTES   # ~40 ms guardados contra variação da rede
RESERVA_FOLGA = BLOCO_BYTES      # dentro de alvo ± folga não corrige nada
RESERVA_MAX = 12 * BLOCO_BYTES   # acima disso (rajada grande) volta direto ao alvo
MEDIA_PESO = 0.02                # média móvel do nível da reserva (~0,4 s)

CAB = struct.Struct("<4sI")

asound = ctypes.CDLL(ctypes.util.find_library("asound") or "libasound.so.2")
_vp, _ul, _sl = ctypes.c_void_p, ctypes.c_ulong, ctypes.c_long
asound.snd_pcm_open.argtypes = [ctypes.POINTER(_vp), ctypes.c_char_p, ctypes.c_int, ctypes.c_int]
asound.snd_pcm_set_params.argtypes = [_vp, ctypes.c_int, ctypes.c_int, ctypes.c_uint, ctypes.c_uint,
                                      ctypes.c_int, ctypes.c_uint]
asound.snd_pcm_writei.argtypes = [_vp, ctypes.c_char_p, _ul]
asound.snd_pcm_writei.restype = _sl
asound.snd_pcm_readi.argtypes = [_vp, ctypes.c_void_p, _ul]
asound.snd_pcm_readi.restype = _sl
asound.snd_pcm_recover.argtypes = [_vp, ctypes.c_int, ctypes.c_int]
asound.snd_pcm_close.argtypes = [_vp]
asound.snd_pcm_start.argtypes = [_vp]
asound.snd_strerror.argtypes = [ctypes.c_int]
asound.snd_strerror.restype = ctypes.c_char_p
FORMATO_S16_LE, ACESSO_RW_INTERLEAVED = 2, 3
PLAYBACK, CAPTURE = 0, 1


def log(*a):
    print(time.strftime("%H:%M:%S"), *a, flush=True)


class Pcm:
    def __init__(self, direcao, taxa, canais, latencia_us):
        self.h = ctypes.c_void_p()
        self.canais = canais
        err = asound.snd_pcm_open(ctypes.byref(self.h), PLACA, direcao, 0)
        if err < 0:
            raise OSError(asound.snd_strerror(err).decode())
        err = asound.snd_pcm_set_params(self.h, FORMATO_S16_LE, ACESSO_RW_INTERLEAVED,
                                        canais, taxa, 0, latencia_us)
        if err < 0:
            asound.snd_pcm_close(self.h)
            raise OSError(asound.snd_strerror(err).decode())
        if direcao == CAPTURE:
            # snd_pcm_set_params só começa a gravar com o buffer cheio; começa já
            asound.snd_pcm_start(self.h)

    def _recuperar(self, n):
        if n < 0:
            n = asound.snd_pcm_recover(self.h, int(n), 1)
            if n < 0:
                raise OSError(asound.snd_strerror(n).decode())
        return n

    def escrever(self, dados):
        quadros = len(dados) // (2 * self.canais)
        n = asound.snd_pcm_writei(self.h, dados, quadros)
        if n < 0:
            self._recuperar(n)          # underrun: prepara de novo e segue
            n = asound.snd_pcm_writei(self.h, dados, quadros)
            self._recuperar(n)

    def ler(self, quadros):
        buf = ctypes.create_string_buffer(quadros * 2 * self.canais)
        n = asound.snd_pcm_readi(self.h, buf, quadros)
        if n < 0:
            self._recuperar(n)
            asound.snd_pcm_start(self.h)
            return b""
        return buf.raw[: n * 2 * self.canais]

    def fechar(self):
        try:
            asound.snd_pcm_close(self.h)
        except Exception:
            pass


def fone_presente():
    try:
        return "Headset" in open("/proc/asound/cards").read()
    except OSError:
        return False


reserva = bytearray()          # PCM recebido, ainda não tocado (quadros inteiros)
trava = threading.Lock()
recebidos = descartados = silencios = 0
amostras_tiradas = amostras_repetidas = esvaziou = 0
mic_pico = 0


def receber():
    """Recebe o som do Windows e guarda na reserva."""
    global recebidos, descartados
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 64 * 1024)
    s.bind(("0.0.0.0", PORTA_SAIDA))
    while True:
        dados = s.recv(4096)
        if len(dados) <= CAB.size or dados[:4] != b"AUD0":
            continue
        pcm = dados[CAB.size:]
        pcm = pcm[: len(pcm) - len(pcm) % QUADRO_BYTES]
        with trava:
            reserva.extend(pcm)
            recebidos += 1
            if len(reserva) > RESERVA_MAX:   # rajada grande: volta ao alvo de uma vez (raro)
                excesso = len(reserva) - RESERVA_ALVO
                del reserva[:excesso]
                descartados += excesso // BLOCO_BYTES


def tocar():
    """Toca a reserva no fone, no ritmo do próprio fone."""
    global silencios, amostras_tiradas, amostras_repetidas, esvaziou
    silencio = bytes(BLOCO_BYTES)
    meio = (SAIDA_QUADROS // 2) * QUADRO_BYTES
    while True:
        if not fone_presente():
            time.sleep(1)
            continue
        try:
            pcm = Pcm(PLAYBACK, SAIDA_TAXA, SAIDA_CANAIS, LATENCIA_SAIDA_US)
        except OSError as e:
            log("fone (saída) não abriu:", e)
            time.sleep(1)
            continue
        log("fone: saída de som ligada")
        with trava:
            reserva.clear()
        enchendo = True                # só toca depois que a reserva chega ao alvo
        nivel = float(RESERVA_ALVO)    # média móvel do tamanho da reserva
        try:
            while True:
                with trava:
                    tamanho = len(reserva)
                    if enchendo and tamanho >= RESERVA_ALVO:
                        enchendo = False
                        nivel = float(tamanho)
                    if enchendo:
                        bloco = None
                    elif tamanho < BLOCO_BYTES + QUADRO_BYTES:
                        bloco = None           # acabou o som (ou a rede atrasou): espera encher
                        enchendo = True
                        if tamanho:
                            esvaziou += 1
                    else:
                        nivel += MEDIA_PESO * (tamanho - nivel)
                        if nivel > RESERVA_ALVO + RESERVA_FOLGA:
                            # PC mais rápido que o fone: tira 1 amostra do meio do bloco
                            pedaco = bytes(reserva[:BLOCO_BYTES + QUADRO_BYTES])
                            del reserva[:BLOCO_BYTES + QUADRO_BYTES]
                            bloco = pedaco[:meio] + pedaco[meio + QUADRO_BYTES:]
                            amostras_tiradas += 1
                        elif nivel < RESERVA_ALVO - RESERVA_FOLGA:
                            # fone mais rápido que o PC: repete 1 amostra do meio do bloco
                            pedaco = bytes(reserva[:BLOCO_BYTES - QUADRO_BYTES])
                            del reserva[:BLOCO_BYTES - QUADRO_BYTES]
                            bloco = pedaco[:meio] + pedaco[meio - QUADRO_BYTES:]
                            amostras_repetidas += 1
                        else:
                            bloco = bytes(reserva[:BLOCO_BYTES])
                            del reserva[:BLOCO_BYTES]
                if bloco is None:
                    bloco = silencio
                    silencios += 1
                pcm.escrever(bloco)        # bloqueia até caber: o relógio do fone manda
        except OSError as e:
            log("fone (saída) caiu:", e)
        finally:
            pcm.fechar()
        time.sleep(0.5)


def microfone():
    """Lê o microfone do fone e manda para o Windows."""
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    seq = 0
    while True:
        if not fone_presente():
            time.sleep(1)
            continue
        try:
            pcm = Pcm(CAPTURE, MIC_TAXA, MIC_CANAIS, LATENCIA_MIC_US)
        except OSError as e:
            log("fone (microfone) não abriu:", e)
            time.sleep(1)
            continue
        log("fone: microfone ligado")
        try:
            while True:
                dados = pcm.ler(MIC_QUADROS)
                if not dados:
                    if not fone_presente():
                        raise OSError("fone sumiu")
                    continue
                global mic_pico
                amostras = array.array("h", dados)
                mic_pico = max(mic_pico, max(amostras), -min(amostras))
                seq = (seq + 1) & 0xFFFFFFFF
                try:
                    s.sendto(CAB.pack(b"AUD0", seq) + dados, DESTINO_MIC)
                except OSError:
                    pass
        except OSError as e:
            log("fone (microfone) caiu:", e)
        finally:
            pcm.fechar()
        time.sleep(0.5)


def relatorio():
    global mic_pico
    n = 0
    while True:
        time.sleep(2)
        p, mic_pico = mic_pico, 0
        print(f"MIC {p}", flush=True)
        n += 1
        if n % 30 == 0:
            with trava:
                r, d, z = recebidos, descartados, silencios
                t, rp, e = amostras_tiradas, amostras_repetidas, esvaziou
            log(f"som: {r} pacotes recebidos, {d} blocos descartados (rajada), {z} blocos de silêncio, "
                f"{e} vezes esvaziou no meio do som, ajuste de relógio: -{t}/+{rp} amostras; "
                f"pico do microfone (2 s): {p}")


if __name__ == "__main__":
    for alvo in (receber, tocar, microfone, relatorio):
        threading.Thread(target=alvo, daemon=True).start()
    while True:
        time.sleep(3600)
