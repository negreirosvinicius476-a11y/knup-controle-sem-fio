"""Controle sem fio pelo adaptador KNUP (MT7612U) - lado Windows.

Liga a VM do adaptador (VirtualBox), recebe o estado do controle enviado pela ponte
que roda no Linux da VM e o entrega aos jogos como um controle Xbox 360 virtual
(ViGEmBus). A vibração pedida pelos jogos volta para o controle.
Ao fechar, salva a VM; o adaptador KNUP volta a ser Wi-Fi do Windows.
"""
import ctypes
import json
import msvcrt
import os
import socket
import struct
import subprocess
import sys
import threading
import time

def _pasta_do_programa():
    if getattr(sys, "frozen", False):
        return os.path.dirname(sys.executable)
    return os.path.dirname(os.path.abspath(__file__))


def _vboxmanage_padrao():
    base = (os.environ.get("VBOX_MSI_INSTALL_PATH") or os.environ.get("VBOX_INSTALL_PATH")
            or r"C:\Program Files\Oracle\VirtualBox")
    return os.path.join(base, "VBoxManage.exe")


def _config():
    """config.json ao lado do programa (gravado pelo instalador)."""
    try:
        with open(os.path.join(_pasta_do_programa(), "config.json"), encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


CONFIG = _config()
VM = CONFIG.get("vm", "knup-controle")
VBOX = CONFIG.get("vboxmanage") or _vboxmanage_padrao()
PORTA_ESTADO = 28700
PORTA_VIBRA = 28701
PACOTE = struct.Struct("<4sBHBBhhhhI")

# bits enviados pela ponte (ponte_xbox.py) -> bits XUSB do Xbox 360
MAPA = [
    (0x0001, 0x1000),  # A
    (0x0002, 0x2000),  # B
    (0x0004, 0x4000),  # X
    (0x0008, 0x8000),  # Y
    (0x0010, 0x0100),  # LB
    (0x0020, 0x0200),  # RB
    (0x0040, 0x0020),  # View -> Back
    (0x0080, 0x0010),  # Menu -> Start
    (0x0100, 0x0400),  # Xbox -> Guide
    (0x0200, 0x0040),  # LS
    (0x0400, 0x0080),  # RS
    (0x0800, 0x0001),  # D-pad cima
    (0x1000, 0x0002),  # D-pad baixo
    (0x2000, 0x0004),  # D-pad esquerda
    (0x4000, 0x0008),  # D-pad direita
]

SEM_JANELA = 0x08000000  # CREATE_NO_WINDOW


def vbox(*args, timeout=120):
    r = subprocess.run([VBOX, *args], capture_output=True, text=True,
                       timeout=timeout, creationflags=SEM_JANELA)
    return r.returncode, (r.stdout or "") + (r.stderr or "")


def estado_vm():
    _, saida = vbox("showvminfo", VM, "--machinereadable")
    for linha in saida.splitlines():
        if linha.startswith("VMState="):
            return linha.split("=", 1)[1].strip('"')
    return "desconhecido"


def achar_knup():
    """Devolve (uuid, estado) do adaptador KNUP (0e8d:7612) na lista USB do VirtualBox."""
    _, saida = vbox("list", "usbhost")
    for bloco in saida.replace("\r", "").split("\n\n"):
        if "0x0e8d" in bloco.lower() and "0x7612" in bloco.lower():
            uuid = estado = ""
            for linha in bloco.splitlines():
                chave, _, valor = linha.partition(":")
                if chave.strip() == "UUID":
                    uuid = valor.strip()
                elif chave.strip() == "Current State":
                    estado = valor.strip()
            return uuid, estado
    return "", ""


def knup_na_vm():
    _, saida = vbox("showvminfo", VM)
    trecho = saida.split("Currently attached USB devices:", 1)[-1]
    return "0x0e8d" in trecho.lower()


def anexar_knup():
    for _ in range(20):
        if knup_na_vm():
            return True
        uuid, _ = achar_knup()
        if uuid:
            vbox("controlvm", VM, "usbattach", uuid)
        time.sleep(1.5)
    return knup_na_vm()


def soltar_knup():
    uuid, _ = achar_knup()
    if uuid:
        vbox("controlvm", VM, "usbdetach", uuid)
        for _ in range(10):
            if not knup_na_vm():
                return True
            time.sleep(0.5)
    return not knup_na_vm()


def wifi_knup_conectado():
    """O adaptador está em uso como Wi-Fi agora? (vale para Windows em qualquer idioma)"""
    comando = ("$a = Get-NetAdapter -Physical -ErrorAction SilentlyContinue | "
               "Where-Object { $_.PnPDeviceID -like '*VID_0E8D&PID_7612*' -and $_.Status -eq 'Up' }; "
               "if ($a) { 'SIM' }")
    try:
        r = subprocess.run(["powershell", "-NoProfile", "-Command", comando], capture_output=True,
                           text=True, timeout=15, creationflags=SEM_JANELA)
        return "SIM" in r.stdout
    except Exception:
        return False


def msg(texto):
    print(time.strftime("%H:%M:%S"), texto, flush=True)


class Ponte:
    def __init__(self):
        import vgamepad
        self.vg = vgamepad
        self.pad = None
        self.ultimo_conectado = 0.0
        self.ultimo_pacote = 0.0
        self.saida_vibra = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.vibra_atual = (0, 0)
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.bind(("127.0.0.1", PORTA_ESTADO))
        self.sock.settimeout(0.5)
        self.rodando = True

    def ao_vibrar(self, client, target, large_motor, small_motor, led_number, user_data):
        par = (int(large_motor), int(small_motor))
        if par != self.vibra_atual:
            self.vibra_atual = par
            self.saida_vibra.sendto(struct.pack("<4sBB", b"RMBL", *par), ("127.0.0.1", PORTA_VIBRA))

    def criar_pad(self):
        self.pad = self.vg.VX360Gamepad()
        self.pad.register_notification(callback_function=self.ao_vibrar)
        msg("CONTROLE CONECTADO - os jogos já enxergam um controle Xbox.")

    def remover_pad(self):
        if self.pad is not None:
            try:
                self.pad.unregister_notification()
            except Exception:
                pass
            del self.pad
            self.pad = None
            msg("Controle desligou ou perdeu o sinal. Aperte o botão Xbox para reconectar.")

    def laco(self):
        avisou_linux = False
        while self.rodando:
            try:
                dados, _ = self.sock.recvfrom(64)
            except socket.timeout:
                dados = None
            agora = time.monotonic()
            if dados == b"PAREANDO":
                msg("PAREAMENTO LIGADO por 60 s: segure o botão de parear do controle (perto do USB)"
                    " até a luz Xbox piscar rápido.")
                continue
            if dados == b"SEMADAPTADOR":
                msg("Não deu para parear: o Linux ainda não está com o adaptador. Tente de novo em alguns segundos.")
                continue
            if dados and len(dados) == PACOTE.size:
                magia, conectado, b, lt, rt, lx, ly, rx, ry, _ = PACOTE.unpack(dados)
                if magia != b"KNUP":
                    continue
                self.ultimo_pacote = agora
                if not avisou_linux:
                    msg("Linux pronto. Ligue o controle no botão Xbox.")
                    msg("Primeira vez com este controle? Aperte P nesta janela para parear.")
                    avisou_linux = True
                if conectado:
                    self.ultimo_conectado = agora
                    if self.pad is None:
                        self.criar_pad()
                    xusb = 0
                    for bit_ponte, bit_xusb in MAPA:
                        if b & bit_ponte:
                            xusb |= bit_xusb
                    r = self.pad.report
                    r.wButtons = xusb
                    r.bLeftTrigger, r.bRightTrigger = lt, rt
                    r.sThumbLX, r.sThumbLY, r.sThumbRX, r.sThumbRY = lx, ly, rx, ry
                    self.pad.update()
            if self.pad is not None and agora - self.ultimo_conectado > 2.0:
                self.remover_pad()
            if avisou_linux and agora - self.ultimo_pacote > 5.0:
                msg("A ponte no Linux parou de responder; aguardando...")
                avisou_linux = False
        self.remover_pad()


PORTA_SOM = 28702        # Windows -> fone (VM)
PORTA_MIC = 28703        # microfone do fone (VM) -> Windows
CAB_SOM = struct.Struct("<4sI")
CABO_MIC = "CABLE Input (VB-Audio Virtual Cable)"
QUADROS = 384            # 8 ms a 48 kHz, o período do fone
FILA_MIC_MAX = 3


class Som:
    """Som do PC para o fone do controle e microfone do fone para o Windows.

    Saída: grava o que o Windows toca no dispositivo padrão (loopback WASAPI) e
    manda para a VM em pedaços de 8 ms. Entrada: recebe o microfone (24 kHz mono)
    e toca no cabo virtual VB-Cable; os programas usam "CABLE Output" como microfone.
    """

    def __init__(self):
        import numpy as np
        import pyaudiowpatch as pa
        self.np, self.pa = np, pa
        self.audio = pa.PyAudio()
        self.envio = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.seq = 0
        self.loop = None
        self.loop_nome = ""
        self.loop_taxa = 48000
        self.loop_canais = 2
        self.mic_saida = None
        self.fila_mic = []
        self.trava = threading.Lock()
        self.ultimo_mic = 0.0       # último valor (continuidade da interpolação)
        self.rodando = True
        self.sock_mic = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock_mic.bind(("127.0.0.1", PORTA_MIC))
        self.sock_mic.settimeout(0.5)

    # ---------- PC -> fone ----------
    def _wasapi(self):
        return self.audio.get_host_api_info_by_type(self.pa.paWASAPI)

    def _loopback_padrao(self):
        padrao = self.audio.get_device_info_by_index(self._wasapi()["defaultOutputDevice"])
        if padrao.get("isLoopbackDevice"):
            return padrao
        for d in self.audio.get_loopback_device_info_generator():
            if padrao["name"] in d["name"]:
                return d
        return None

    def _ao_gravar(self, dados, quadros, tempo, status):
        np = self.np
        a = np.frombuffer(dados, dtype=np.int16)
        if self.loop_canais != 2:
            a = a.reshape(-1, self.loop_canais)
            a = a[:, :2] if self.loop_canais > 2 else np.repeat(a, 2, axis=1)
            a = a.reshape(-1)
        if self.loop_taxa != 48000:
            n = len(a) // 2
            m = int(round(n * 48000 / self.loop_taxa))
            x = np.linspace(0, n - 1, m)
            est = a.reshape(-1, 2).astype(np.float32)
            a = np.stack([np.interp(x, np.arange(n), est[:, c]) for c in (0, 1)], 1)
            a = a.astype(np.int16).reshape(-1)
        bruto = a.tobytes()
        passo = QUADROS * 4
        for i in range(0, len(bruto), passo):
            self.seq = (self.seq + 1) & 0xFFFFFFFF
            try:
                self.envio.sendto(CAB_SOM.pack(b"AUD0", self.seq) + bruto[i:i + passo],
                                  ("127.0.0.1", PORTA_SOM))
            except OSError:
                pass
        return (None, self.pa.paContinue)

    def _abrir_loopback(self):
        d = self._loopback_padrao()
        if d is None:
            return
        if self.loop is not None and d["name"] == self.loop_nome:
            return
        self._fechar_loopback()
        self.loop_taxa = int(d["defaultSampleRate"])
        self.loop_canais = max(1, int(d["maxInputChannels"]))
        quadros = int(self.loop_taxa * 8 / 1000)
        self.loop = self.audio.open(format=self.pa.paInt16, channels=self.loop_canais,
                                    rate=self.loop_taxa, input=True,
                                    input_device_index=d["index"],
                                    frames_per_buffer=quadros,
                                    stream_callback=self._ao_gravar)
        self.loop_nome = d["name"]
        msg("Som do PC indo para o fone (" + d["name"].replace(" [Loopback]", "") + ").")

    def _fechar_loopback(self):
        if self.loop is not None:
            try:
                self.loop.stop_stream()
                self.loop.close()
            except Exception:
                pass
            self.loop = None
            self.loop_nome = ""

    # ---------- fone -> Windows (microfone) ----------
    def _cabo(self):
        for d in self.audio.get_device_info_generator_by_host_api(host_api_index=self._wasapi()["index"]):
            if d["name"] == CABO_MIC and d["maxOutputChannels"] > 0:
                return d
        return None

    def _ao_tocar_mic(self, dados, quadros, tempo, status):
        with self.trava:
            bloco = self.fila_mic.pop(0) if self.fila_mic else None
        if bloco is None or len(bloco) != quadros * 4:
            bloco = bytes(quadros * 4)
        return (bloco, self.pa.paContinue)

    def _abrir_mic(self):
        if self.mic_saida is not None:
            return
        d = self._cabo()
        if d is None:
            msg("Aviso: o VB-Cable não foi encontrado; o microfone do fone não vai chegar ao Windows.")
            return
        self.mic_saida = self.audio.open(format=self.pa.paInt16, channels=2, rate=48000,
                                         output=True, output_device_index=d["index"],
                                         frames_per_buffer=QUADROS,
                                         stream_callback=self._ao_tocar_mic)
        msg('Microfone do fone disponível no Windows como "CABLE Output".')

    def _laco_mic(self):
        np = self.np
        while self.rodando:
            try:
                dados = self.sock_mic.recv(4096)
            except socket.timeout:
                continue
            except OSError:
                break
            if len(dados) <= CAB_SOM.size or dados[:4] != b"AUD0":
                continue
            m = np.frombuffer(dados[CAB_SOM.size:], dtype=np.int16).astype(np.float32)
            # 24 kHz -> 48 kHz por interpolação linear, mantendo a emenda entre pacotes
            ant = np.concatenate(([self.ultimo_mic], m[:-1]))
            meio = (ant + m) / 2
            up = np.empty(len(m) * 2, dtype=np.float32)
            up[0::2] = meio
            up[1::2] = m
            self.ultimo_mic = float(m[-1])
            est = np.repeat(up.astype(np.int16), 2).tobytes()     # mono -> estéreo
            passo = QUADROS * 4
            with self.trava:
                for i in range(0, len(est), passo):
                    self.fila_mic.append(est[i:i + passo])
                while len(self.fila_mic) > FILA_MIC_MAX:            # atraso não acumula
                    self.fila_mic.pop(0)

    # ---------- geral ----------
    def iniciar(self):
        threading.Thread(target=self._laco_mic, daemon=True).start()
        threading.Thread(target=self._vigiar, daemon=True).start()

    def _vigiar(self):
        """Reabre o som se o dispositivo padrão do Windows mudar ou algo cair."""
        ctypes.windll.ole32.CoInitializeEx(None, 0)    # WASAPI fora da thread principal precisa de COM
        while self.rodando:
            try:
                self._abrir_loopback()
                if self.loop is not None and not self.loop.is_active():
                    self._fechar_loopback()
            except Exception as e:
                self._fechar_loopback()
                msg(f"Som do PC: tentando de novo ({e})")
            try:
                self._abrir_mic()
                if self.mic_saida is not None and not self.mic_saida.is_active():
                    self.mic_saida.close()
                    self.mic_saida = None
            except Exception as e:
                self.mic_saida = None
                msg(f"Microfone: tentando de novo ({e})")
            time.sleep(2)

    def parar(self):
        self.rodando = False
        self._fechar_loopback()
        if self.mic_saida is not None:
            try:
                self.mic_saida.stop_stream()
                self.mic_saida.close()
            except Exception:
                pass
        try:
            self.audio.terminate()
        except Exception:
            pass


def pedir_pareamento():
    try:
        socket.socket(socket.AF_INET, socket.SOCK_DGRAM).sendto(b"PAREAR", ("127.0.0.1", PORTA_VIBRA))
        msg("Pedindo ao Linux para ligar o pareamento...")
    except OSError:
        pass


def ler_teclado(encerrado):
    """Tecla P: pareia um controle novo."""
    while not encerrado.is_set():
        if msvcrt.kbhit():
            tecla = msvcrt.getwch()
            if tecla in ("p", "P"):
                pedir_pareamento()
        time.sleep(0.1)


def liberar_adaptador(sock_estado):
    """Pede à ponte no Linux para apagar o firmware Microsoft do chip antes de devolvê-lo."""
    msg("Limpando o adaptador para voltar a ser Wi-Fi...")
    envio = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    fim = time.monotonic() + 3.0
    sock_estado.settimeout(0.3)
    while time.monotonic() < fim:
        envio.sendto(b"SAIR", ("127.0.0.1", PORTA_VIBRA))
        try:
            dados, _ = sock_estado.recvfrom(64)
            if dados == b"LIBERADO":
                msg("Adaptador limpo.")
                return True
        except (socket.timeout, OSError):
            pass
    msg("A ponte não confirmou a limpeza; o Wi-Fi pode precisar de tirar e colocar o adaptador.")
    return False


def encerrar_vm():
    msg("Devolvendo o adaptador KNUP ao Windows...")
    if soltar_knup():
        msg("Adaptador devolvido.")
    else:
        msg("Não consegui soltar o adaptador da VM.")
    msg("Salvando a VM (a próxima abertura fica mais rápida)...")
    vbox("controlvm", VM, "savestate", timeout=90)
    msg("Pronto. O Wi-Fi do KNUP deve voltar em alguns segundos.")


def main():
    os.system("title KNUP - controle sem fio")
    print("=" * 64)
    print("  Controle Xbox sem fio pelo adaptador KNUP (MT7612U)")
    print("  P = parear um controle novo")
    print("  Para sair: feche esta janela ou aperte Ctrl+C")
    print("=" * 64, flush=True)

    if not os.path.exists(VBOX):
        msg("ERRO: VirtualBox não encontrado em " + VBOX)
        input("Enter para sair")
        return
    estado = estado_vm()
    if estado == "desconhecido":
        msg(f"ERRO: a máquina virtual '{VM}' não existe no VirtualBox. Rode o instalador de novo.")
        input("Enter para sair")
        return

    if wifi_knup_conectado():
        msg("Atenção: o Wi-Fi do KNUP vai cair enquanto o controle estiver em uso.")

    try:
        ponte = Ponte()
    except OSError:
        msg("ERRO: o programa já está aberto em outra janela.")
        input("Enter para sair")
        return
    except Exception as e:
        msg(f"ERRO ao iniciar o controle virtual (ViGEmBus instalado?): {e}")
        input("Enter para sair")
        return

    if estado != "running":
        msg(f"Ligando o Linux do adaptador (VM {VM})...")
        cod, saida = vbox("startvm", VM, "--type", "headless")
        if cod != 0:
            msg("ERRO ao ligar a VM: " + saida.strip())
            input("Enter para sair")
            return
    else:
        msg("A VM já estava ligada.")

    msg("Conectando o adaptador KNUP ao Linux...")
    if not anexar_knup():
        uuid, estado = achar_knup()
        if not uuid:
            msg("ERRO: o adaptador KNUP não foi encontrado. Ele está plugado?")
        else:
            msg(f"ERRO: o adaptador está preso ({estado}). Tire e coloque o KNUP e abra de novo.")
        vbox("controlvm", VM, "savestate", timeout=90)
        input("Enter para sair")
        return

    # porta do som (Windows -> VM); se já existir, o VirtualBox só reclama e segue
    vbox("controlvm", VM, "natpf1", f"audio,udp,127.0.0.1,{PORTA_SOM},,{PORTA_SOM}")
    som = None
    try:
        som = Som()
        som.iniciar()
    except Exception as e:
        msg(f"Aviso: som do fone desligado ({e}). O controle funciona normalmente.")

    encerrado = threading.Event()
    concluido = threading.Event()
    threading.Thread(target=ler_teclado, args=(encerrado,), daemon=True).start()

    def fechar(*_):
        if encerrado.is_set():
            concluido.wait(60)
            return True
        encerrado.set()
        ponte.rodando = False
        if som is not None:
            som.parar()
        time.sleep(0.6)          # deixa o laço soltar o socket
        liberar_adaptador(ponte.sock)
        encerrar_vm()
        concluido.set()
        return True

    # fechar a janela no X também salva a VM (o Windows dá alguns segundos)
    TRATADOR = ctypes.WINFUNCTYPE(ctypes.c_bool, ctypes.c_uint)
    tratador = TRATADOR(lambda tipo: fechar() if tipo in (0, 1, 2, 5, 6) else False)
    ctypes.windll.kernel32.SetConsoleCtrlHandler(tratador, True)

    try:
        ponte.laco()
    except KeyboardInterrupt:
        pass
    finally:
        fechar()


if __name__ == "__main__":
    main()
